#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: eval11_nofdb_recovery_worker.sh --plan <tsv> --run-dir <dir>
                                      --node-name <name> --node-index <idx>
                                      --data-device <dev> --data-bdf <bdf>
                                      --system-bdf <bdf>
USAGE
}

plan_file=""
run_dir=""
node_name=""
node_index=""
data_device=""
data_bdf=""
system_bdf=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --plan) plan_file="$2"; shift 2 ;;
    --run-dir) run_dir="$2"; shift 2 ;;
    --node-name) node_name="$2"; shift 2 ;;
    --node-index) node_index="$2"; shift 2 ;;
    --data-device) data_device="$2"; shift 2 ;;
    --data-bdf) data_bdf="$2"; shift 2 ;;
    --system-bdf) system_bdf="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

[[ -f "$plan_file" ]] || { echo "missing plan file: $plan_file" >&2; exit 10; }
[[ -n "$run_dir" && -n "$node_name" && -n "$node_index" ]] || { usage >&2; exit 11; }
[[ -n "$data_device" && -n "$data_bdf" && -n "$system_bdf" ]] || { usage >&2; exit 12; }
[[ "$data_bdf" != "$system_bdf" ]] || { echo "data BDF equals system BDF: $data_bdf" >&2; exit 13; }

repo="${NOFDB_EVAL_REMOTE_REPO:-/users/${USER}/setups/NoFDB}"
spdk_root="${NOFDB_EVAL_SPDK_ROOT:-$repo/deps/spdk-nofdb}"
local_owner_ycsb="${NOFDB_EVAL11_NOFDB_LOCAL_OWNER_BINARY:-$repo/build/deps/ycsb-eval11-local-owner/ycsb_nofdb_local_owner}"
field_count="${NOFDB_EVAL11_FIELD_COUNT:-1}"
field_length="${NOFDB_EVAL11_FIELD_LENGTH:-1000}"
threads="${NOFDB_EVAL11_THREADS:-16}"
rocksdb_sync="${NOFDB_EVAL11_ROCKSDB_SYNC:-true}"
async_iodepth="${NOFDB_EVAL11_NOFDB_ASYNC_IODEPTH:-1}"
owner_count="${NOFDB_EVAL11_NOFDB_OWNER_COUNT:-1}"
nofdb_whoami="${NOFDB_EVAL11_NOFDB_WHOAMI:-0}"
memtable_target_size_bytes="${NOFDB_EVAL11_NOFDB_MEMTABLE_TARGET_SIZE_BYTES:-67108864}"
spdk_core_mask="${NOFDB_EVAL11_SPDK_CORE_MASK:-0x4}"
spdk_mem_mb="${NOFDB_EVAL11_SPDK_MEM_MB:-4096}"

node_dir="$run_dir/$node_name/nofdb"
mkdir -p "$node_dir"
summary_file="$node_dir/summary.tsv"
timeline_file="$node_dir/timeline.log"

if [[ ! -f "$summary_file" ]]; then
  printf 'method\trecord_count\tfieldlength\tthreads\tload_wall_seconds\trecovery_open_ms\ttotal_open_ms\tstorage_runtime_open_ms\tmetadata_recovery_ms\twal_replay_ms\tother_open_ms\trecovery_open_tsv\tstatus\n' >"$summary_file"
fi

log() {
  printf '[eval11:%s] %s %s\n' "$node_name" "$(date -Is)" "$*" | tee -a "$timeline_file"
}

spdk_ld_path() {
  printf '%s/build/lib:%s/dpdk/build/lib:%s/dpdk/build-tmp/lib:%s/isa-l/.libs:%s/isa-l-crypto/.libs:/usr/local/lib:%s\n' \
    "$spdk_root" "$spdk_root" "$spdk_root" "$spdk_root" "$spdk_root" "${LD_LIBRARY_PATH:-}"
}

device_tree_nodes() {
  local dev="$1"
  if [[ -b "$dev" ]]; then
    lsblk -nrpo NAME "$dev" 2>/dev/null || printf '%s\n' "$dev"
  else
    printf '%s\n' "$dev"
  fi
}

device_mount_entries() {
  local dev="$1" node target
  while IFS= read -r node; do
    [[ -n "$node" ]] || continue
    while IFS= read -r target; do
      [[ -n "$target" ]] || continue
      printf '%s\t%s\n' "$node" "$target"
    done < <(findmnt -rn -S "$node" -o TARGET 2>/dev/null || true)
  done < <(device_tree_nodes "$dev")
}

ensure_not_system_mount() {
  local node target swapdev
  while IFS=$'\t' read -r node target; do
    case "$target" in
      /|/users|/boot|/boot/*)
        echo "refuse to use system-mounted data_device=$data_device node=$node target=$target" >&2
        exit 30
        ;;
    esac
  done < <(device_mount_entries "$data_device")
  while IFS= read -r swapdev; do
    [[ -n "$swapdev" ]] || continue
    while IFS= read -r node; do
      if [[ "$node" == "$swapdev" ]]; then
        echo "refuse to use swap-backed data_device=$data_device node=$node" >&2
        exit 31
      fi
    done < <(device_tree_nodes "$data_device")
  done < <(swapon --noheadings --raw --show=NAME 2>/dev/null || true)
}

unmount_device_tree() {
  local dev="$1" node target
  while IFS=$'\t' read -r node target; do
    case "$target" in
      /|/users|/boot|/boot/*) ;;
      *) sudo umount -f "$target" >/dev/null 2>&1 || true ;;
    esac
  done < <(device_mount_entries "$dev")
}

kill_spdk_processes_and_locks() {
  sudo pkill -TERM -x spdk_tgt >/dev/null 2>&1 || true
  for _ in $(seq 1 40); do
    if ! pgrep -x spdk_tgt >/dev/null 2>&1; then
      break
    fi
    sleep 0.25
  done
  sudo pkill -KILL -x spdk_tgt >/dev/null 2>&1 || true
  if ! pgrep -x spdk_tgt >/dev/null 2>&1; then
    sudo rm -f /var/tmp/spdk_cpu_lock_* /var/tmp/spdk_pci_lock_* >/dev/null 2>&1 || true
    sudo rm -rf /var/run/dpdk/spdk* /dev/hugepages/spdk*map_* /dev/hugepages/rtemap_* >/dev/null 2>&1 || true
  fi
}

cleanup_common() {
  unmount_device_tree "$data_device"
  kill_spdk_processes_and_locks
}

verify_data_bdf_bound_for_spdk() {
  local driver_path driver_name
  driver_path="$(readlink -f "/sys/bus/pci/devices/$data_bdf/driver" 2>/dev/null || true)"
  driver_name="$(basename "$driver_path" 2>/dev/null || true)"
  case "$driver_name" in
    vfio-pci|uio_pci_generic|igb_uio)
      return 0
      ;;
  esac
  {
    echo "data BDF was not bound for SPDK after setup: bdf=$data_bdf driver=${driver_name:-none}"
    echo "This usually means the namespace still has a filesystem signature or active block-device user."
    echo "--- lsblk ---"
    lsblk -o NAME,KNAME,TYPE,SIZE,FSTYPE,LABEL,MOUNTPOINT "$data_device" 2>/dev/null || true
    echo "--- setup status ---"
    sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME "$spdk_root/scripts/setup.sh" status 2>&1 || true
  } >&2
  exit 34
}

bind_data_device_to_spdk() {
  cleanup_common
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME "$spdk_root/scripts/setup.sh" reset >/dev/null 2>&1 || true
  sleep 0.5
  ensure_not_system_mount
  sudo wipefs -a "$data_device" >/dev/null 2>&1 || true
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME HUGEMEM="$spdk_mem_mb" "$spdk_root/scripts/setup.sh" >/dev/null
  verify_data_bdf_bound_for_spdk
}

reset_data_device_to_kernel() {
  cleanup_common
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME "$spdk_root/scripts/setup.sh" reset >/dev/null 2>&1 || true
}

wall_seconds_from_time_file() {
  awk '/^real / {print $2}' "$1" 2>/dev/null || true
}

parse_recovery_open_tsv() {
  local tsv="$1"
  python3 - "$tsv" <<'PY'
import csv
import sys

path = sys.argv[1]
with open(path, newline="", encoding="utf-8") as fh:
    rows = list(csv.DictReader(fh, delimiter="\t"))
if not rows:
    raise SystemExit("empty recovery open tsv")
row = rows[0]
def us(name):
    raw = row.get(name, "0") or "0"
    return float(raw) / 1000.0
total_open_ms = us("open_total_us") or us("open_wall_us")
storage_runtime_ms = us("init_nof_us")
db_recovery_ms = us("init_db_us") + us("recover_total_us")
if db_recovery_ms <= 0 and total_open_ms > 0:
    db_recovery_ms = max(total_open_ms - storage_runtime_ms, 0.0)
metadata_ms = us("manifest_recover_us") or us("version_manifest_recover_us")
wal_ms = us("wal_replay_us")
other_ms = max(db_recovery_ms - metadata_ms - wal_ms, 0.0)
print(f"{db_recovery_ms:.6f}\t{total_open_ms:.6f}\t{storage_runtime_ms:.6f}\t{metadata_ms:.6f}\t{wal_ms:.6f}\t{other_ms:.6f}")
PY
}

run_one_scale() {
  local record_count="$1"
  local point_dir="$node_dir/records_${record_count}"
  local db_path="$point_dir/db"
  local load_export="$point_dir/load.export"
  local recovery_export="$point_dir/recovery_open.tsv"
  local load_time="$point_dir/load.time"
  local recovery_time="$point_dir/recovery.time"
  local server_addr="0,trtype:PCIe traddr:${data_bdf}"
  mkdir -p "$point_dir"
  rm -rf "$db_path"

  log "start nofdb record_count=$record_count"
  bind_data_device_to_spdk

  /usr/bin/time -p -o "$load_time" sudo env \
    LD_LIBRARY_PATH="$(spdk_ld_path)" \
    NOFDB_SERVER_ADDRS="$server_addr" \
    NOFDB_FOREGROUND_SERVER_ADDRS="$server_addr" \
    NOFDB_BACKGROUND_SERVER_ADDRS="$server_addr" \
    NOFDB_SPDK_IOVA_MODE=va \
    NOFDB_SPDK_CORE_MASK="$spdk_core_mask" \
    NOFDB_SPDK_MEM_MB="$spdk_mem_mb" \
    NOFDB_SPDK_SHM_ID="$((20290 + node_index))" \
    YCSB_NOFDB_LOCAL_OWNER_GRACEFUL_EXIT=1 \
    "$local_owner_ycsb" -db nofdb_local_owner \
      -threads "$threads" -async_iodepth "$async_iodepth" \
      -fieldcount "$field_count" -fieldlength "$field_length" \
      -recordcount "$record_count" -operationcount "$record_count" \
      -load_only true -skip_load false -sync "$rocksdb_sync" \
      -nofdb_thread_num "$owner_count" -nofdb_whoami "$nofdb_whoami" \
      -nofdb_force_fresh true \
      -nofdb_memtable_target_size_bytes "$memtable_target_size_bytes" \
      -nofdb_db_path "$db_path" -quiet true -exportfile "$load_export" \
      >"$point_dir/load.stdout.log" 2>"$point_dir/load.stderr.log"

  /usr/bin/time -p -o "$recovery_time" sudo env \
    LD_LIBRARY_PATH="$(spdk_ld_path)" \
    NOFDB_SERVER_ADDRS="$server_addr" \
    NOFDB_FOREGROUND_SERVER_ADDRS="$server_addr" \
    NOFDB_BACKGROUND_SERVER_ADDRS="$server_addr" \
    NOFDB_SPDK_IOVA_MODE=va \
    NOFDB_SPDK_CORE_MASK="$spdk_core_mask" \
    NOFDB_SPDK_MEM_MB="$spdk_mem_mb" \
    NOFDB_SPDK_SHM_ID="$((20390 + node_index))" \
    YCSB_NOFDB_LOCAL_OWNER_GRACEFUL_EXIT=1 \
    "$local_owner_ycsb" -db nofdb_local_owner \
      -threads 1 -async_iodepth 1 \
      -fieldcount "$field_count" -fieldlength "$field_length" \
      -recordcount "$record_count" -operationcount 0 \
      -load_only false -skip_load true -sync "$rocksdb_sync" \
      -nofdb_thread_num "$owner_count" -nofdb_whoami "$nofdb_whoami" \
      -nofdb_force_fresh false \
      -nofdb_memtable_target_size_bytes "$memtable_target_size_bytes" \
      -nofdb_db_path "$db_path" -quiet true \
      -nofdb_recovery_open_export "$recovery_export" \
      >"$point_dir/recovery.stdout.log" 2>"$point_dir/recovery.stderr.log"

  IFS=$'\t' read -r recovery_open_ms total_open_ms storage_runtime_ms metadata_ms wal_ms other_ms \
    <<<"$(parse_recovery_open_tsv "$recovery_export")"
  printf 'nofdb\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\tok\n' \
    "$record_count" "$field_length" "$threads" \
    "$(wall_seconds_from_time_file "$load_time")" \
    "$recovery_open_ms" "$total_open_ms" "$storage_runtime_ms" \
    "$metadata_ms" "$wal_ms" "$other_ms" "$recovery_export" \
    >>"$summary_file"
  log "done nofdb record_count=$record_count db_recovery_ms=$recovery_open_ms total_open_ms=$total_open_ms"
}

trap reset_data_device_to_kernel EXIT

tail -n +2 "$plan_file" | while IFS=$'\t' read -r record_count; do
  [[ -n "$record_count" ]] || continue
  run_one_scale "$record_count"
done

reset_data_device_to_kernel

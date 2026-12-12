#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: eval09_node_worker.sh --plan <tsv> --run-dir <dir> --node-name <name>
                            --node-index <idx> --data-device <dev>
                            --data-bdf <bdf> --system-bdf <bdf>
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
direct_ycsb="${NOFDB_EVAL09_DIRECT_YCSB_BINARY:-$repo/build/deps/ycsb-eval09-direct/ycsb}"
local_owner_ycsb="${NOFDB_EVAL09_NOFDB_LOCAL_OWNER_BINARY:-$repo/build/deps/ycsb-eval09-local-owner/ycsb_nofdb_local_owner}"
mode="${NOFDB_EVAL09_MODE:-smoke}"
scale="${NOFDB_EVAL09_SCALE:-10000}"
field_count="${NOFDB_EVAL09_FIELD_COUNT:-1}"
key_size_bytes="${NOFDB_EVAL09_KEY_SIZE_BYTES:-24}"
async_iodepth="${NOFDB_EVAL09_ASYNC_IODEPTH:-1}"
rocksdb_sync="${NOFDB_EVAL09_ROCKSDB_SYNC:-true}"
rocksdb_block_cache_mb="${NOFDB_EVAL09_ROCKSDB_BLOCK_CACHE_MB:-1}"
rocksdb_use_direct_reads="${NOFDB_EVAL09_ROCKSDB_USE_DIRECT_READS:-true}"
blobfs_cache_mb="${NOFDB_EVAL09_BLOBFS_CACHE_MB:-2048}"
nofdb_read_cache_entries="${NOFDB_EVAL09_NOFDB_READ_CACHE_ENTRIES:-1000}"
nofdb_update_cache_entries="${NOFDB_EVAL09_NOFDB_UPDATE_CACHE_ENTRIES:-1000}"
nofdb_owner_count="${NOFDB_EVAL09_NOFDB_OWNER_COUNT:-1}"
nofdb_whoami="${NOFDB_EVAL09_NOFDB_WHOAMI:-0}"
nofdb_force_fresh="${NOFDB_EVAL09_NOFDB_FORCE_FRESH:-true}"
nofdb_memtable_target_size_bytes="${NOFDB_EVAL09_NOFDB_MEMTABLE_TARGET_SIZE_BYTES:-0}"
trace_sample_start="${NOFDB_EVAL09_TRACE_SAMPLE_START_OP:-10000}"
trace_sample_limit="${NOFDB_EVAL09_TRACE_SAMPLE_LIMIT:-10000}"
trace_sample_stride="${NOFDB_EVAL09_TRACE_SAMPLE_STRIDE:-1}"
spdk_core_mask="${NOFDB_EVAL09_SPDK_CORE_MASK:-0x4}"
spdk_mem_mb="${NOFDB_EVAL09_SPDK_MEM_MB:-4096}"
spdk_perf_core_mask="${NOFDB_EVAL09_SPDK_PERF_CORE_MASK:-0x8}"
spdk_perf_mem_mb="${NOFDB_EVAL09_SPDK_PERF_MEM_MB:-1024}"
spdk_perf_qd_unit="${NOFDB_EVAL09_SPDK_PERF_QD:-1}"
ext4_nbd_device="${NOFDB_EVAL09_EXT4_NBD_DEVICE:-/dev/nbd7}"

node_dir="$run_dir/$node_name"
mkdir -p "$node_dir"
summary_file="$node_dir/summary.tsv"
manifest_file="$node_dir/run_manifest.tsv"
timeline_file="$node_dir/timeline.log"

summary_header=$'method\tbatch\tworkload\tphase\tnode_name\thost\tmode\ttotal_kv_size_bytes\tkey_size_bytes\tvalue_size_bytes\tthreads\trecord_count\toperation_count\truntime_seconds\toperations\tthroughput_kops\tavg_latency_us\tp99_latency_us\twall_seconds\tstatus\tsampled_requests\tfailed_requests\tavg_kv_e2e_us\tavg_lsm_internal_us\tavg_storage_fg_us\tstorage_fg_ops_per_request\tstorage_fg_bytes_per_request\tresidual_us\tresidual_ratio\texport_path\ttrace_summary_path\tsamples_path\tioengine_path\tperf_output_path'
manifest_header=$'timestamp\tmethod\tbatch\tworkload\tphase\tnode_name\tnode_index\tdata_device\tdata_bdf\ttotal_kv_size_bytes\tvalue_size_bytes\tthreads\tstatus\tpath'

if [[ ! -f "$summary_file" ]]; then
  printf '%s\n' "$summary_header" >"$summary_file"
fi
if [[ ! -f "$manifest_file" ]]; then
  printf '%s\n' "$manifest_header" >"$manifest_file"
fi

log() {
  printf '[eval09:%s] %s %s\n' "$node_name" "$(date -Is)" "$*" | tee -a "$timeline_file"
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
  local entry node target swapdev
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
  local dev="$1" entry node target
  while IFS=$'\t' read -r node target; do
    case "$target" in
      /|/users|/boot|/boot/*)
        ;;
      *)
        sudo umount -f "$target" >/dev/null 2>&1 || true
        ;;
    esac
  done < <(device_mount_entries "$dev")
}

kill_spdk_processes_and_locks() {
  sudo pkill -TERM -x spdk_tgt >/dev/null 2>&1 || true
  sudo pkill -TERM -x spdk_nvme_perf >/dev/null 2>&1 || true
  for _ in $(seq 1 40); do
    if ! pgrep -x spdk_tgt >/dev/null 2>&1 &&
       ! pgrep -x spdk_nvme_perf >/dev/null 2>&1; then
      break
    fi
    sleep 0.25
  done
  sudo pkill -KILL -x spdk_tgt >/dev/null 2>&1 || true
  sudo pkill -KILL -x spdk_nvme_perf >/dev/null 2>&1 || true
  if ! pgrep -x spdk_tgt >/dev/null 2>&1 &&
     ! pgrep -x spdk_nvme_perf >/dev/null 2>&1; then
    sudo rm -f /var/tmp/spdk_cpu_lock_* /var/tmp/spdk_pci_lock_* >/dev/null 2>&1 || true
    sudo rm -rf /var/run/dpdk/spdk* /dev/hugepages/spdk*map_* /dev/hugepages/rtemap_* >/dev/null 2>&1 || true
  fi
}

cleanup_common() {
  local target
  for target in "$data_device" "$ext4_nbd_device"; do
    unmount_device_tree "$target"
  done
  sudo umount -f "$node_dir"/mnt_* >/dev/null 2>&1 || true
  if command -v fuser >/dev/null 2>&1; then
    sudo fuser -km "$ext4_nbd_device" >/dev/null 2>&1 || true
  fi
  sudo "$spdk_root/scripts/rpc.py" -s "$node_dir/spdk.sock" nbd_stop_disk "$ext4_nbd_device" >/dev/null 2>&1 || true
  kill_spdk_processes_and_locks
  rm -f "$node_dir/spdk.sock"
}

reset_data_device_to_kernel() {
  cleanup_common
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME "$spdk_root/scripts/setup.sh" reset >/dev/null 2>&1 || true
}

wipe_data_device_signatures_if_present() {
  if [[ -b "$data_device" ]]; then
    ensure_not_system_mount
    local node
    while IFS= read -r node; do
      [[ -b "$node" ]] || continue
      sudo wipefs -a "$node" >/dev/null 2>&1 || true
    done < <(device_tree_nodes "$data_device")
  fi
}

bind_data_device_to_spdk_preserve_contents() {
  cleanup_common
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME "$spdk_root/scripts/setup.sh" reset >/dev/null 2>&1 || true
  sleep 0.5
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME HUGEMEM="$spdk_mem_mb" "$spdk_root/scripts/setup.sh" >/dev/null
}

bind_data_device_to_spdk() {
  cleanup_common
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME "$spdk_root/scripts/setup.sh" reset >/dev/null 2>&1 || true
  sleep 0.5
  wipe_data_device_signatures_if_present
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME HUGEMEM="$spdk_mem_mb" "$spdk_root/scripts/setup.sh" >/dev/null
}

write_direct_profiles() {
  local method="$1" point_dir="$2" db_path="$3" value_size="$4" record_count="$5" operation_count="$6" total_size="$7"
  local extra="$8"
  local load_profile="$point_dir/load.properties"
  local run_profile="$point_dir/run.properties"
  cat >"$load_profile" <<EOF
recordcount=${record_count}
operationcount=${operation_count}
fieldcount=${field_count}
fieldlength=${value_size}
readproportion=0
updateproportion=0
insertproportion=1
scanproportion=0
requestdistribution=uniform
insertorder=hashed
load_only=true
skip_load=false
rocksdb_path=${db_path}
db_path=${db_path}
rocksdb_sync=${rocksdb_sync}
rocksdb_disable_wal=false
rocksdb_use_direct_reads=${rocksdb_use_direct_reads}
rocksdb_use_direct_io_for_flush_and_compaction=true
rocksdb_block_cache_size_mb=${rocksdb_block_cache_mb}
rocksdb_env_latency_monitor=true
eval09_trace_enabled=true
eval09_trace_method=${method}
eval09_trace_phase=load
eval09_trace_sample_start_op=${trace_sample_start}
eval09_trace_sample_limit=${trace_sample_limit}
eval09_trace_sample_stride=${trace_sample_stride}
eval09_total_kv_size_bytes=${total_size}
${extra}
EOF
  cat >"$run_profile" <<EOF
recordcount=${record_count}
operationcount=${operation_count}
fieldcount=${field_count}
fieldlength=${value_size}
readproportion=1
updateproportion=0
insertproportion=0
scanproportion=0
requestdistribution=uniform
insertorder=hashed
load_only=false
skip_load=true
rocksdb_path=${db_path}
db_path=${db_path}
rocksdb_sync=${rocksdb_sync}
rocksdb_disable_wal=false
rocksdb_use_direct_reads=${rocksdb_use_direct_reads}
rocksdb_use_direct_io_for_flush_and_compaction=true
rocksdb_block_cache_size_mb=${rocksdb_block_cache_mb}
rocksdb_env_latency_monitor=true
eval09_trace_enabled=true
eval09_trace_method=${method}
eval09_trace_phase=run
eval09_trace_sample_start_op=${trace_sample_start}
eval09_trace_sample_limit=${trace_sample_limit}
eval09_trace_sample_stride=${trace_sample_stride}
eval09_total_kv_size_bytes=${total_size}
${extra}
EOF
}

write_nofdb_profiles() {
  local method="$1" point_dir="$2" db_path="$3" value_size="$4" record_count="$5" operation_count="$6" total_size="$7"
  local load_profile="$point_dir/load.properties"
  local run_profile="$point_dir/run.properties"
  cat >"$load_profile" <<EOF
dbname=nofdb_local_owner
recordcount=${record_count}
operationcount=${operation_count}
fieldcount=${field_count}
fieldlength=${value_size}
readproportion=0
updateproportion=0
insertproportion=1
scanproportion=0
requestdistribution=uniform
insertorder=hashed
load_only=true
skip_load=false
db_path=${db_path}
nofdb_db_path=${db_path}
rocksdb_sync=${rocksdb_sync}
sync=${rocksdb_sync}
async_iodepth=${async_iodepth}
nofdb_thread_num=${nofdb_owner_count}
nofdb_whoami=${nofdb_whoami}
nofdb_force_fresh=${nofdb_force_fresh}
nofdb_memtable_target_size_bytes=${nofdb_memtable_target_size_bytes}
nofdb_read_cache_entries=${nofdb_read_cache_entries}
nofdb_update_cache_entries=${nofdb_update_cache_entries}
eval09_trace_enabled=true
eval09_trace_method=${method}
eval09_trace_phase=load
eval09_trace_sample_start_op=${trace_sample_start}
eval09_trace_sample_limit=${trace_sample_limit}
eval09_trace_sample_stride=${trace_sample_stride}
eval09_total_kv_size_bytes=${total_size}
EOF
  cat >"$run_profile" <<EOF
dbname=nofdb_local_owner
recordcount=${record_count}
operationcount=${operation_count}
fieldcount=${field_count}
fieldlength=${value_size}
readproportion=1
updateproportion=0
insertproportion=0
scanproportion=0
requestdistribution=uniform
insertorder=hashed
load_only=false
skip_load=true
db_path=${db_path}
nofdb_db_path=${db_path}
rocksdb_sync=${rocksdb_sync}
sync=${rocksdb_sync}
async_iodepth=${async_iodepth}
nofdb_thread_num=${nofdb_owner_count}
nofdb_whoami=${nofdb_whoami}
nofdb_force_fresh=false
nofdb_memtable_target_size_bytes=${nofdb_memtable_target_size_bytes}
nofdb_read_cache_entries=${nofdb_read_cache_entries}
nofdb_update_cache_entries=${nofdb_update_cache_entries}
eval09_trace_enabled=true
eval09_trace_method=${method}
eval09_trace_phase=run
eval09_trace_sample_start_op=${trace_sample_start}
eval09_trace_sample_limit=${trace_sample_limit}
eval09_trace_sample_stride=${trace_sample_stride}
eval09_total_kv_size_bytes=${total_size}
EOF
}

parse_ycsb_export() {
  local export_file="$1" phase="$2"
  python3 - "$export_file" "$phase" <<'PY'
import re, sys
path, phase = sys.argv[1], sys.argv[2]
text = open(path, errors="replace").read()
if phase == "load":
    labels = ["Load"]
else:
    labels = ["Run read", "Run"]

def find_float(pattern):
    m = re.search(pattern, text)
    return m.group(1) if m else ""

duration = operations = throughput = ""
for label in labels:
    duration = find_float(rf"# {re.escape(label)} duration \(sec\):\s*([0-9.eE+-]+)")
    operations = find_float(rf"# {re.escape(label)}(?:ing records| operations):\s*([0-9.eE+-]+)")
    throughput = find_float(rf"# {re.escape(label)} throughput \(KOPS\):\s*([0-9.eE+-]+)")
    if duration or operations or throughput:
        break

if phase == "load":
    marker = "# Load throughput"
else:
    marker = "# Run read throughput" if "# Run read throughput" in text else "# Run throughput"
idx = text.find(marker)
chunk = text[idx:] if idx >= 0 else text
avg = find_float(r"Count:\s*[0-9.]+\s+Average:\s*([0-9.eE+-]+)")
p99 = find_float(r"Percentiles\(us\):.*?P99:\s*([0-9.eE+-]+)")
if idx >= 0:
    m = re.search(r"Count:\s*[0-9.]+\s+Average:\s*([0-9.eE+-]+).*?Percentiles\(us\):.*?P99:\s*([0-9.eE+-]+)", chunk, re.S)
    if m:
        avg, p99 = m.group(1), m.group(2)
print("\t".join([duration, operations, throughput, avg, p99]))
PY
}

trace_fields_lines() {
  local trace_file="$1" phase="$2"
  if [[ ! -s "$trace_file" ]]; then
    for _ in $(seq 1 9); do
      printf '\n'
    done
    return 0
  fi
  python3 - "$trace_file" "$phase" <<'PY'
import csv, sys
path, phase = sys.argv[1], sys.argv[2]
fields = [
    "sampled_requests",
    "failed_requests",
    "avg_kv_e2e_us",
    "avg_lsm_internal_us",
    "avg_storage_fg_us",
    "storage_fg_ops_per_request",
    "storage_fg_bytes_per_request",
    "residual_us",
    "residual_ratio",
]
row = None
with open(path, newline="") as fh:
    reader = csv.DictReader(fh, delimiter="\t")
    for r in reader:
        if r.get("phase") == phase:
            row = r
if row is None:
    print("\n".join([""] * len(fields)))
else:
    print("\n".join(row.get(f, "") for f in fields))
PY
}

append_summary_row() {
  local method="$1" batch="$2" workload="$3" phase="$4" total_size="$5" value_size="$6" threads="$7"
  local record_count="$8" operation_count="$9" runtime_seconds="${10}" export_file="${11}" trace_file="${12}" samples_file="${13}" ioengine_file="${14}" perf_file="${15}" status="${16}" wall_seconds="${17}"
  local parsed duration operations throughput avg p99
  local -a trace_values
  if [[ "$method" == "local_spdk_bdev" ]]; then
    parsed="$(parse_spdk_perf "$perf_file")"
  else
    parsed="$(parse_ycsb_export "$export_file" "$phase")"
  fi
  IFS=$'\t' read -r duration operations throughput avg p99 <<<"$parsed"
  mapfile -t trace_values < <(trace_fields_lines "$trace_file" "$phase")
  while [[ "${#trace_values[@]}" -lt 9 ]]; do
    trace_values+=("")
  done
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$method" "$batch" "$workload" "$phase" "$node_name" "$(hostname -f 2>/dev/null || hostname)" "$mode" \
    "$total_size" "$key_size_bytes" "$value_size" "$threads" "$record_count" "$operation_count" "$runtime_seconds" \
    "$operations" "$throughput" "$avg" "$p99" "$wall_seconds" "$status" \
    "${trace_values[@]:0:9}" "$export_file" "$trace_file" "$samples_file" "$ioengine_file" "$perf_file" >>"$summary_file"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$(date -Is)" "$method" "$batch" "$workload" "$phase" "$node_name" "$node_index" "$data_device" "$data_bdf" \
    "$total_size" "$value_size" "$threads" "$status" "$export_file" >>"$manifest_file"
}

parse_spdk_perf() {
  local perf_file="$1"
  python3 - "$perf_file" <<'PY'
import re, sys
text = open(sys.argv[1], errors="replace").read() if sys.argv[1] else ""
throughput = avg = p99 = ""
operations = "0"
runtime = "0"
for line in text.splitlines():
    total = re.search(
        r"^\s*Total\s*:\s*([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)\s+([0-9.eE+-]+)",
        line,
    )
    if total:
        throughput = str(float(total.group(1)) / 1000.0)
        avg = total.group(3)
        continue
    percentile = re.search(r"^\s*99\.00000%\s*:\s*([0-9.eE+-]+)\s*us\s*$", line)
    if percentile:
        p99 = percentile.group(1)
m = re.search(r"IOPS\s*[:=]\s*([0-9.eE+-]+)", text, re.I)
if m and not throughput:
    throughput = str(float(m.group(1)) / 1000.0)
m = re.search(r"(?:avg|average).*?([0-9.eE+-]+)\s*us", text, re.I)
if m and not avg:
    avg = m.group(1)
m = re.search(r"(?:p99|99\.00000%|99\.000%|99%).*?([0-9.eE+-]+)\s*us", text, re.I)
if m and not p99:
    p99 = m.group(1)
print("\t".join([runtime, operations, throughput, avg, p99]))
PY
}

run_cmd_timed() {
  local out_time_file="$1"
  shift
  /usr/bin/time -p -o "$out_time_file" "$@"
}

wait_block_device_size() {
  local device="$1" log_file="$2"
  local size=""
  for _ in $(seq 1 40); do
    size="$(sudo blockdev --getsize64 "$device" 2>/dev/null || true)"
    if [[ -n "$size" && "$size" -gt 0 ]]; then
      printf 'device=%s size_bytes=%s\n' "$device" "$size" >"$log_file"
      return 0
    fi
    sleep 0.5
  done
  printf 'device=%s size_bytes=%s\n' "$device" "${size:-}" >"$log_file"
  return 1
}

wall_seconds_from_time_file() {
  local file="$1"
  awk '/^real / {print $2}' "$file" 2>/dev/null || true
}

start_spdk_tgt_and_attach() {
  local point_dir="$1" sock="$2" shm_id="$3" bdev_name="$4"
  bind_data_device_to_spdk
  sudo env LD_LIBRARY_PATH="$(spdk_ld_path)" "$spdk_root/build/bin/spdk_tgt" \
    -r "$sock" -m "$spdk_core_mask" -s "$spdk_mem_mb" -i "$shm_id" --iova-mode va \
    --huge-unlink \
    >"$point_dir/spdk_tgt.stdout.log" 2>"$point_dir/spdk_tgt.stderr.log" &
  echo "$!" >"$point_dir/spdk_tgt.pid"
  for _ in $(seq 1 40); do
    if sudo "$spdk_root/scripts/rpc.py" -s "$sock" framework_get_subsystems >"$point_dir/rpc_ready.log" 2>&1; then
      break
    fi
    sleep 0.5
  done
  sudo "$spdk_root/scripts/rpc.py" -s "$sock" framework_get_subsystems >/dev/null
  sudo "$spdk_root/scripts/rpc.py" -s "$sock" bdev_nvme_attach_controller \
    -b "$bdev_name" -t PCIe -a "$data_bdf" >"$point_dir/attach_controller.log"
}

run_direct_pair() {
  local method="$1" size_label="$2" total_size="$3" value_size="$4" threads="$5" record_count="$6" operation_count="$7"
  local batch="${size_label}_t${threads}"
  local point_dir="$node_dir/$method/$batch"
  local db_path="$point_dir/db" extra="" dbname="rocksdb"
  mkdir -p "$point_dir"
  rm -rf "$db_path"
  log "start $method $batch"
  reset_data_device_to_kernel
  ensure_not_system_mount

  case "$method" in
    rocksdb_native)
      local mount_dir="$point_dir/mnt_native"
      mkdir -p "$mount_dir"
      sudo mkfs.ext4 -F "$data_device" >"$point_dir/mkfs_ext4.log" 2>&1
      sudo mount -o noatime,nodiratime "$data_device" "$mount_dir"
      sudo chown "$(id -u)":"$(id -g)" "$mount_dir"
      db_path="$mount_dir/rocksdb"
      ;;
    rocksdb_ext4_spdk)
      local mount_dir="$point_dir/mnt_ext4_spdk" sock="$node_dir/spdk.sock" shm_id="$((19090 + node_index))" bdev_name="Eval09Ext4"
      mkdir -p "$mount_dir"
      start_spdk_tgt_and_attach "$point_dir" "$sock" "$shm_id" "$bdev_name"
      sudo modprobe nbd max_part=8 || true
      sudo "$spdk_root/scripts/rpc.py" -s "$sock" nbd_start_disk "${bdev_name}n1" "$ext4_nbd_device" >"$point_dir/nbd_start.log"
      wait_block_device_size "$ext4_nbd_device" "$point_dir/nbd_ready.log"
      sudo mkfs.ext4 -F "$ext4_nbd_device" >"$point_dir/mkfs_ext4_spdk.log" 2>&1
      sudo mount -o noatime,nodiratime "$ext4_nbd_device" "$mount_dir"
      sudo chown "$(id -u)":"$(id -g)" "$mount_dir"
      db_path="$mount_dir/rocksdb"
      ;;
    rocksdb_blobfs_spdk)
      local config_json="$point_dir/blobfs_spdk.json" shm_id="$((19190 + node_index))" bdev_name="Eval09Blobfs0n1"
      cat >"$config_json" <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "Eval09Blobfs0",
            "trtype": "PCIe",
            "traddr": "${data_bdf}"
          }
        }
      ]
    }
  ]
}
JSON
      bind_data_device_to_spdk
      sudo env LD_LIBRARY_PATH="$(spdk_ld_path)" "$spdk_root/test/blobfs/mkfs/mkfs" \
        "$config_json" "$bdev_name" -i "$shm_id" --iova-mode va -m "$spdk_core_mask" -s "$spdk_mem_mb" --huge-unlink \
        >"$point_dir/blobfs_mkfs.stdout.log" 2>"$point_dir/blobfs_mkfs.stderr.log"
      grep -Fq "Initializing filesystem on bdev ${bdev_name}...done." "$point_dir/blobfs_mkfs.stdout.log"
      bind_data_device_to_spdk_preserve_contents
      extra=$'rocksdb_blobfs_spdk_json='"$config_json"$'\nrocksdb_blobfs_bdev='"$bdev_name"$'\nrocksdb_blobfs_cache_size_mb='"$blobfs_cache_mb"$'\nrocksdb_blobfs_sst_read_storage_probe=true\nrocksdb_blobfs_env_latency_monitor=true'
      dbname="rocksdb_blobfs"
      db_path="/rocksdb"
      ;;
    *)
      echo "unsupported direct method: $method" >&2
      exit 40
      ;;
  esac

  write_direct_profiles "$method" "$point_dir" "$db_path" "$value_size" "$record_count" "$operation_count" "$total_size" "$extra"

  local load_export="$point_dir/load.export"
  local run_export="$point_dir/run.export"
  local load_trace="$point_dir/load_trace_summary.tsv"
  local run_trace="$point_dir/run_trace_summary.tsv"
  local load_samples="$point_dir/load_trace_samples.tsv"
  local run_samples="$point_dir/run_trace_samples.tsv"
  local load_time="$point_dir/load.time"
  local run_time="$point_dir/run.time"
  local -a ycsb_env_cmd=(env)
  if [[ "$method" == "rocksdb_blobfs_spdk" ]]; then
    ycsb_env_cmd=(sudo env)
  fi

  run_cmd_timed "$load_time" "${ycsb_env_cmd[@]}" LD_LIBRARY_PATH="$(spdk_ld_path)" \
    NOFDB_SPDK_IOVA_MODE=va \
    NOFDB_SPDK_CORE_MASK="$spdk_core_mask" \
    NOFDB_SPDK_MEM_MB="$spdk_mem_mb" \
    NOFDB_SPDK_SHM_ID="$((19490 + node_index))" \
    "$direct_ycsb" -db "$dbname" -P "$point_dir/load.properties" -threads "$threads" \
    -exportfile "$load_export" -histogram_export_file "$point_dir/load_histogram.csv" \
    -eval09_trace_samples_output "$load_samples" -eval09_trace_summary_output "$load_trace" \
    >"$point_dir/load.stdout.log" 2>"$point_dir/load.stderr.log"
  append_summary_row "$method" "$batch" "random_write" "load" "$total_size" "$value_size" "$threads" \
    "$record_count" "$operation_count" "" "$load_export" "$load_trace" "$load_samples" "" "" "ok" "$(wall_seconds_from_time_file "$load_time")"

  run_cmd_timed "$run_time" "${ycsb_env_cmd[@]}" LD_LIBRARY_PATH="$(spdk_ld_path)" \
    NOFDB_SPDK_IOVA_MODE=va \
    NOFDB_SPDK_CORE_MASK="$spdk_core_mask" \
    NOFDB_SPDK_MEM_MB="$spdk_mem_mb" \
    NOFDB_SPDK_SHM_ID="$((19490 + node_index))" \
    "$direct_ycsb" -db "$dbname" -P "$point_dir/run.properties" -threads "$threads" \
    -exportfile "$run_export" -histogram_export_file "$point_dir/run_histogram.csv" \
    -eval09_trace_samples_output "$run_samples" -eval09_trace_summary_output "$run_trace" \
    >"$point_dir/run.stdout.log" 2>"$point_dir/run.stderr.log"
  append_summary_row "$method" "$batch" "random_read" "run" "$total_size" "$value_size" "$threads" \
    "$record_count" "$operation_count" "" "$run_export" "$run_trace" "$run_samples" "" "" "ok" "$(wall_seconds_from_time_file "$run_time")"

  cleanup_common
  if [[ "$method" != "rocksdb_native" ]]; then
    reset_data_device_to_kernel
  fi
  log "done $method $batch"
}

run_nofdb_local_owner_pair() {
  local method="$1" size_label="$2" total_size="$3" value_size="$4" threads="$5" record_count="$6" operation_count="$7"
  local batch="${size_label}_t${threads}"
  local point_dir="$node_dir/$method/$batch"
  local db_path="$point_dir/db" manifest="$point_dir/batch_manifest.tsv"
  mkdir -p "$point_dir"
  rm -rf "$db_path"
  log "start $method $batch"
  bind_data_device_to_spdk
  write_nofdb_profiles "$method" "$point_dir" "$db_path" "$value_size" "$record_count" "$operation_count" "$total_size"
  local load_export="$point_dir/load.export"
  local run_export="$point_dir/run.export"
  local trace_summary="$point_dir/trace_summary.tsv"
  local trace_samples="$point_dir/trace_samples.tsv"
  local load_io="$point_dir/load_ioengine.csv"
  local run_io="$point_dir/run_ioengine.csv"
  local time_file="$point_dir/nofdb_local_owner.time"
  printf 'random_write\tload\t%s\t%s\t%s\n' "$point_dir/load.properties" "$load_export" "$load_io" >"$manifest"
  printf 'random_read\trun\t%s\t%s\t%s\n' "$point_dir/run.properties" "$run_export" "$run_io" >>"$manifest"
  local server_addr="0,trtype:PCIe traddr:${data_bdf}"
  run_cmd_timed "$time_file" sudo env \
    LD_LIBRARY_PATH="$(spdk_ld_path)" \
    NOFDB_SERVER_ADDRS="$server_addr" \
    NOFDB_FOREGROUND_SERVER_ADDRS="$server_addr" \
    NOFDB_BACKGROUND_SERVER_ADDRS="$server_addr" \
    NOFDB_SPDK_IOVA_MODE=va \
    NOFDB_SPDK_CORE_MASK="$spdk_core_mask" \
    NOFDB_SPDK_MEM_MB="$spdk_mem_mb" \
    NOFDB_SPDK_SHM_ID="$((19290 + node_index))" \
    YCSB_NOFDB_LOCAL_OWNER_GRACEFUL_EXIT=1 \
    "$local_owner_ycsb" -db nofdb_local_owner -P "$point_dir/load.properties" -threads "$threads" \
      -eval09_batch_manifest "$manifest" \
      -eval09_trace_samples_output "$trace_samples" -eval09_trace_summary_output "$trace_summary" \
      >"$point_dir/nofdb_local_owner.stdout.log" 2>"$point_dir/nofdb_local_owner.stderr.log"
  append_summary_row "$method" "$batch" "random_write" "load" "$total_size" "$value_size" "$threads" \
    "$record_count" "$operation_count" "" "$load_export" "$trace_summary" "$trace_samples" "$load_io" "" "ok" "$(wall_seconds_from_time_file "$time_file")"
  append_summary_row "$method" "$batch" "random_read" "run" "$total_size" "$value_size" "$threads" \
    "$record_count" "$operation_count" "" "$run_export" "$trace_summary" "$trace_samples" "$run_io" "" "ok" "$(wall_seconds_from_time_file "$time_file")"
  reset_data_device_to_kernel
  log "done $method $batch"
}

run_local_spdk_bdev() {
  local method="$1" size_label="$2" total_size="$3" value_size="$4" threads="$5" record_count="$6" operation_count="$7" runtime_seconds="$8"
  local workload rw batch point_dir perf_file time_file qd
  qd=$((threads * spdk_perf_qd_unit))
  for workload in random_write random_read; do
    rw="randread"
    [[ "$workload" == "random_write" ]] && rw="randwrite"
    batch="${size_label}_t${threads}_${workload}"
    point_dir="$node_dir/$method/$batch"
    mkdir -p "$point_dir"
    perf_file="$point_dir/spdk_nvme_perf.out"
    time_file="$point_dir/spdk_nvme_perf.time"
    log "start $method $batch qd=$qd"
    bind_data_device_to_spdk
    run_cmd_timed "$time_file" timeout --kill-after=5s "$((runtime_seconds + 120))s" \
      sudo env LD_LIBRARY_PATH="$(spdk_ld_path)" "$spdk_root/build/bin/spdk_nvme_perf" \
        -q "$qd" -o "$total_size" -w "$rw" -t "$runtime_seconds" -P 1 \
        --io-queue-size 1024 -s "$spdk_perf_mem_mb" -i "$((19390 + node_index))" \
        -c "$spdk_perf_core_mask" -L -r "trtype:PCIe traddr:${data_bdf}" \
        >"$perf_file" 2>"$point_dir/spdk_nvme_perf.err"
    append_summary_row "$method" "$batch" "$workload" "perf" "$total_size" "$value_size" "$threads" \
      "$record_count" "$operation_count" "$runtime_seconds" "" "" "" "" "$perf_file" "ok" "$(wall_seconds_from_time_file "$time_file")"
    reset_data_device_to_kernel
    log "done $method $batch"
  done
}

trap cleanup_common EXIT

while IFS=$'\t' read -r method size_label total_size value_size threads record_count operation_count spdk_runtime_seconds; do
  [[ -n "${method:-}" ]] || continue
  [[ "$method" == "method" ]] && continue
  case "$method" in
    rocksdb_native|rocksdb_ext4_spdk|rocksdb_blobfs_spdk)
      run_direct_pair "$method" "$size_label" "$total_size" "$value_size" "$threads" "$record_count" "$operation_count"
      ;;
    nofdb_local_owner)
      run_nofdb_local_owner_pair "$method" "$size_label" "$total_size" "$value_size" "$threads" "$record_count" "$operation_count"
      ;;
    local_spdk_bdev)
      run_local_spdk_bdev "$method" "$size_label" "$total_size" "$value_size" "$threads" "$record_count" "$operation_count" "$spdk_runtime_seconds"
      ;;
    *)
      echo "unknown Eval09 method in plan: $method" >&2
      exit 50
      ;;
  esac
done <"$plan_file"

log "worker complete"

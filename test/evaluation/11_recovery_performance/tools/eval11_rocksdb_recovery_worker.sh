#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: eval11_rocksdb_recovery_worker.sh --method <rocksdb_ext4|rocksdb_blobfs>
                                        --plan <tsv> --run-dir <dir>
                                        --node-name <name> --node-index <idx>
                                        --data-device <dev> --data-bdf <bdf>
                                        --system-bdf <bdf>
USAGE
}

method=""
plan_file=""
run_dir=""
node_name=""
node_index=""
data_device=""
data_bdf=""
system_bdf=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --method) method="$2"; shift 2 ;;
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

case "$method" in
  rocksdb_ext4|rocksdb_blobfs) ;;
  *) echo "unsupported method: $method" >&2; usage >&2; exit 9 ;;
esac
[[ -f "$plan_file" ]] || { echo "missing plan file: $plan_file" >&2; exit 10; }
[[ -n "$run_dir" && -n "$node_name" && -n "$node_index" ]] || { usage >&2; exit 11; }
[[ -n "$data_device" && -n "$data_bdf" && -n "$system_bdf" ]] || { usage >&2; exit 12; }
[[ "$data_bdf" != "$system_bdf" ]] || { echo "data BDF equals system BDF: $data_bdf" >&2; exit 13; }

repo="${NOFDB_EVAL_REMOTE_REPO:-/users/${USER}/setups/NoFDB}"
spdk_root="${NOFDB_EVAL_SPDK_ROOT:-$repo/deps/spdk-nofdb}"
direct_ycsb="${NOFDB_EVAL11_DIRECT_YCSB_BINARY:-$repo/build/deps/ycsb-eval11-direct/ycsb}"
rocksdb_prefix="${NOFDB_EVAL_ROCKSDB_PREFIX:-$repo/build/prefix/rocksdb-7.0.1}"
field_count="${NOFDB_EVAL11_FIELD_COUNT:-1}"
field_length="${NOFDB_EVAL11_FIELD_LENGTH:-1000}"
key_size_bytes="${NOFDB_EVAL11_KEY_SIZE_BYTES:-24}"
threads="${NOFDB_EVAL11_THREADS:-16}"
rocksdb_sync="${NOFDB_EVAL11_ROCKSDB_SYNC:-true}"
rocksdb_block_cache_mb="${NOFDB_EVAL11_ROCKSDB_BLOCK_CACHE_MB:-1}"
rocksdb_use_direct_reads="${NOFDB_EVAL11_ROCKSDB_USE_DIRECT_READS:-true}"
blobfs_cache_mb="${NOFDB_EVAL11_BLOBFS_CACHE_MB:-2048}"
ext4_nbd_device="${NOFDB_EVAL11_EXT4_NBD_DEVICE:-/dev/nbd7}"
spdk_core_mask="${NOFDB_EVAL11_SPDK_CORE_MASK:-0x4}"
spdk_mem_mb="${NOFDB_EVAL11_SPDK_MEM_MB:-4096}"
nofile_limit="${NOFDB_EVAL11_NOFILE_LIMIT:-1048576}"

raise_nofile_limit() {
  local requested="$1"
  [[ "$requested" =~ ^[0-9]+$ ]] || return 0
  local hard_limit
  hard_limit="$(ulimit -Hn 2>/dev/null || true)"
  if [[ "$hard_limit" =~ ^[0-9]+$ && "$requested" -gt "$hard_limit" ]]; then
    requested="$hard_limit"
  fi
  if ! ulimit -n "$requested" >/dev/null 2>&1; then
    echo "failed to raise open-file limit to $requested; current soft limit is $(ulimit -Sn)" >&2
    return 1
  fi
}

raise_nofile_limit "$nofile_limit"

node_dir="$run_dir/$node_name/$method"
mkdir -p "$node_dir"
summary_file="$node_dir/summary.tsv"
timeline_file="$node_dir/timeline.log"
checkers_dir="$node_dir/checkers"
mkdir -p "$checkers_dir"

if [[ ! -f "$summary_file" ]]; then
  printf 'method\trecord_count\tfieldlength\tthreads\tload_wall_seconds\trecovery_open_ms\tstorage_runtime_open_ms\tfilesystem_open_ms\trocksdb_open_ms\trecovery_meta\tstatus\n' >"$summary_file"
fi

log() {
  printf '[eval11:%s:%s] %s %s\n' "$node_name" "$method" "$(date -Is)" "$*" | tee -a "$timeline_file"
}

spdk_ld_path() {
  printf '%s/build/lib:%s/dpdk/build/lib:%s/dpdk/build-tmp/lib:%s/isa-l/.libs:%s/isa-l-crypto/.libs:%s/lib:%s/lib64:/usr/local/lib:%s\n' \
    "$spdk_root" "$spdk_root" "$spdk_root" "$spdk_root" "$spdk_root" "$rocksdb_prefix" "$rocksdb_prefix" "${LD_LIBRARY_PATH:-}"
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

ensure_no_data_mounts() {
  local node target found=0
  while IFS=$'\t' read -r node target; do
    [[ -n "$node" && -n "$target" ]] || continue
    echo "data device still mounted before SPDK bind: node=$node target=$target" >&2
    found=1
  done < <(device_mount_entries "$data_device")
  [[ "$found" -eq 0 ]] || exit 35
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
  if [[ -n "$ext4_nbd_device" && -b "$ext4_nbd_device" ]]; then
    unmount_device_tree "$ext4_nbd_device"
  fi
  sudo umount -f "$node_dir"/records_*/mnt_ext4 >/dev/null 2>&1 || true
  kill_spdk_processes_and_locks
}

reset_data_device_to_kernel() {
  cleanup_common
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME "$spdk_root/scripts/setup.sh" reset >/dev/null 2>&1 || true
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

bind_data_device_to_spdk_preserve_contents() {
  cleanup_common
  sudo env PCI_ALLOWED="$data_bdf" DEV_TYPE=NVME "$spdk_root/scripts/setup.sh" reset >/dev/null 2>&1 || true
  sleep 0.5
  ensure_not_system_mount
  ensure_no_data_mounts
  sudo env PCI_ALLOWED=none DEV_TYPE=NVME HUGEMEM="$spdk_mem_mb" "$spdk_root/scripts/setup.sh" >/dev/null
  sudo modprobe vfio-pci >/dev/null 2>&1 || true
  sudo modprobe vfio_iommu_type1 >/dev/null 2>&1 || true

  local pci_path driver_path driver_name
  pci_path="/sys/bus/pci/devices/$data_bdf"
  [[ -d "$pci_path" ]] || { echo "missing data PCI path: $pci_path" >&2; exit 36; }
  driver_path="$(readlink -f "$pci_path/driver" 2>/dev/null || true)"
  driver_name="$(basename "$driver_path" 2>/dev/null || true)"
  if [[ "$driver_name" != "vfio-pci" ]]; then
    if [[ -n "$driver_path" && -e "$driver_path/unbind" ]]; then
      sudo sh -c "printf '%s' '$data_bdf' > '$driver_path/unbind'"
    fi
    sudo sh -c "printf '%s' vfio-pci > '$pci_path/driver_override'"
    sudo sh -c "printf '%s' '$data_bdf' > /sys/bus/pci/drivers_probe"
    sudo sh -c "printf '%s' '' > '$pci_path/driver_override'" || true
  fi
  sleep 0.5
  verify_data_bdf_bound_for_spdk
}

spdk_rpc() {
  local sock="$1"
  shift
  sudo env LD_LIBRARY_PATH="$(spdk_ld_path)" "$spdk_root/scripts/rpc.py" -s "$sock" "$@"
}

start_spdk_tgt() {
  local sock="$1"
  local log_dir="$2"
  mkdir -p "$log_dir"
  spdk_rpc "$sock" spdk_kill_instance SIGINT >"$log_dir/pre_kill_instance.log" 2>&1 || true
  sudo pkill -f "$spdk_root/build/bin/spdk_tgt.*$sock" >/dev/null 2>&1 || true
  sleep 0.5
  sudo env LD_LIBRARY_PATH="$(spdk_ld_path)" \
    "$spdk_root/build/bin/spdk_tgt" -m "$spdk_core_mask" -s "$spdk_mem_mb" -r "$sock" \
    < /dev/null >"$log_dir/spdk_tgt.log" 2>&1 &
  local pid="$!"
  printf '%s\n' "$pid" >"$log_dir/spdk_tgt.pid"

  local ready=0
  for _ in $(seq 1 60); do
    if spdk_rpc "$sock" framework_get_subsystems >"$log_dir/rpc_ready.log" 2>&1; then
      ready=1
      break
    fi
    sleep 0.5
  done
  if [[ "$ready" != "1" ]]; then
    cat "$log_dir/spdk_tgt.log" >&2 || true
    cat "$log_dir/rpc_ready.log" >&2 || true
    exit 50
  fi

  spdk_rpc "$sock" rpc_get_methods >"$log_dir/rpc_methods.log" 2>&1
  grep -q 'nbd_start_disk' "$log_dir/rpc_methods.log" || {
    echo "SPDK target does not expose nbd_start_disk" >&2
    cat "$log_dir/rpc_methods.log" >&2 || true
    exit 51
  }
}

stop_spdk_nbd() {
  local sock="$1"
  local log_dir="$2"
  mkdir -p "$log_dir"
  sync || true
  if [[ -b "$ext4_nbd_device" ]]; then
    unmount_device_tree "$ext4_nbd_device"
  fi
  spdk_rpc "$sock" nbd_stop_disk "$ext4_nbd_device" >"$log_dir/nbd_stop.log" 2>&1 || true
  spdk_rpc "$sock" spdk_kill_instance SIGINT >"$log_dir/spdk_stop.log" 2>&1 || true
  sudo pkill -f "$spdk_root/build/bin/spdk_tgt.*$sock" >/dev/null 2>&1 || true
}

start_ext4_spdk_nbd() {
  local point_dir="$1"
  local sock="$2"
  local bdev_prefix="$3"
  local phase="${4:-active}"
  local log_dir="$point_dir/ext4_spdk_nbd_${phase}"
  mkdir -p "$log_dir"
  sudo modprobe nbd max_part=0 >"$log_dir/modprobe_nbd.log" 2>&1
  if [[ -b "$ext4_nbd_device" ]]; then
    unmount_device_tree "$ext4_nbd_device"
  fi
  start_spdk_tgt "$sock" "$log_dir"

  local attach_output nvme_bdev
  if ! attach_output="$(spdk_rpc "$sock" bdev_nvme_attach_controller \
      -b "$bdev_prefix" -t PCIe -a "$data_bdf" 2>&1)"; then
    printf '%s\n' "$attach_output" >"$log_dir/attach_controller.log"
    cat "$log_dir/attach_controller.log" >&2 || true
    stop_spdk_nbd "$sock" "$log_dir/failure_cleanup"
    exit 52
  fi
  printf '%s\n' "$attach_output" >"$log_dir/attach_controller.log"
  nvme_bdev="$(printf '%s\n' "$attach_output" | tail -n 1 | tr -d '[:space:]')"
  [[ -n "$nvme_bdev" ]] || {
    echo "empty SPDK NVMe bdev name" >&2
    cat "$log_dir/attach_controller.log" >&2 || true
    stop_spdk_nbd "$sock" "$log_dir/failure_cleanup"
    exit 53
  }
  spdk_rpc "$sock" bdev_wait_for_examine >"$log_dir/bdev_wait_for_examine.log" 2>&1 || true
  spdk_rpc "$sock" bdev_get_bdevs >"$log_dir/bdevs_after_attach.json" 2>&1
  grep -q "$nvme_bdev" "$log_dir/bdevs_after_attach.json" || {
    echo "attached bdev not found in bdev_get_bdevs: $nvme_bdev" >&2
    cat "$log_dir/bdevs_after_attach.json" >&2 || true
    stop_spdk_nbd "$sock" "$log_dir/failure_cleanup"
    exit 54
  }

  if ! spdk_rpc "$sock" nbd_start_disk "$nvme_bdev" "$ext4_nbd_device" \
      >"$log_dir/nbd_start.log" 2>&1; then
    cat "$log_dir/nbd_start.log" >&2 || true
    stop_spdk_nbd "$sock" "$log_dir/failure_cleanup"
    exit 55
  fi
  for _ in $(seq 1 40); do
    if [[ -b "$ext4_nbd_device" ]]; then
      break
    fi
    sleep 0.25
  done
  [[ -b "$ext4_nbd_device" ]] || {
    echo "NBD device did not appear: $ext4_nbd_device" >&2
    stop_spdk_nbd "$sock" "$log_dir/failure_cleanup"
    exit 56
  }
  {
    printf 'sock=%s\n' "$sock"
    printf 'data_bdf=%s\n' "$data_bdf"
    printf 'spdk_bdev=%s\n' "$nvme_bdev"
    printf 'nbd_device=%s\n' "$ext4_nbd_device"
  } >"$log_dir/ext4_spdk_nbd.meta"
}

wall_seconds_from_time_file() {
  awk '/^real / {print $2}' "$1" 2>/dev/null || true
}

ms_since_ns() {
  python3 - "$1" "$2" <<'PY'
import sys
start = int(sys.argv[1])
end = int(sys.argv[2])
print(f"{(end - start) / 1_000_000.0:.6f}")
PY
}

drop_caches() {
  sync
  echo 3 | sudo tee /proc/sys/vm/drop_caches >/dev/null 2>&1 || true
}

write_rocksdb_load_profile() {
  local point_dir="$1" db_path="$2" record_count="$3" extra="$4"
  cat >"$point_dir/load.properties" <<EOF
recordcount=${record_count}
operationcount=${record_count}
fieldcount=${field_count}
fieldlength=${field_length}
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
rocksdb_create_if_missing=true
phase_pause_seconds=0
${extra}
EOF
}

compile_ext4_checker() {
  local checker_src="$checkers_dir/rocksdb_open_check.cc"
  local checker_bin="$checkers_dir/rocksdb_open_check"
  [[ -x "$checker_bin" ]] && return 0
  cat >"$checker_src" <<'CPP'
#include <rocksdb/db.h>
#include <rocksdb/options.h>

#include <chrono>
#include <iomanip>
#include <iostream>
#include <memory>
#include <string>

namespace {
using Clock = std::chrono::steady_clock;
double ElapsedMs(Clock::time_point start, Clock::time_point end) {
  return std::chrono::duration<double, std::milli>(end - start).count();
}
}  // namespace

int main(int argc, char** argv) {
  if (argc != 2) {
    std::cerr << "usage: " << argv[0] << " DB_PATH\n";
    return 64;
  }
  rocksdb::Options options;
  options.create_if_missing = false;
  options.use_direct_reads = true;
  options.use_direct_io_for_flush_and_compaction = true;
  options.max_open_files = -1;
  rocksdb::DB* raw_db = nullptr;
  const auto start = Clock::now();
  rocksdb::Status status = rocksdb::DB::OpenForReadOnly(options, argv[1], &raw_db);
  const auto end = Clock::now();
  if (!status.ok()) {
    std::cerr << "rocksdb_open_status=" << status.ToString() << "\n";
    return 65;
  }
  std::unique_ptr<rocksdb::DB> db(raw_db);
  std::cout << std::fixed << std::setprecision(6);
  std::cout << "rocksdb_open_status=OK\n";
  std::cout << "db_open_ms=" << ElapsedMs(start, end) << "\n";
  return 0;
}
CPP
  local compile_rc=0
  if PKG_CONFIG_PATH="$rocksdb_prefix/lib/pkgconfig:$rocksdb_prefix/lib64/pkgconfig:${PKG_CONFIG_PATH:-}" \
      pkg-config --exists rocksdb; then
    local cflags libs
    cflags="$(PKG_CONFIG_PATH="$rocksdb_prefix/lib/pkgconfig:$rocksdb_prefix/lib64/pkgconfig:${PKG_CONFIG_PATH:-}" pkg-config --cflags rocksdb)"
    libs="$(PKG_CONFIG_PATH="$rocksdb_prefix/lib/pkgconfig:$rocksdb_prefix/lib64/pkgconfig:${PKG_CONFIG_PATH:-}" pkg-config --libs rocksdb)"
    g++ -std=c++17 -O2 -fno-rtti $cflags "$checker_src" $libs \
      -Wl,-rpath,"$rocksdb_prefix/lib" -Wl,-rpath,"$rocksdb_prefix/lib64" \
      -o "$checker_bin" >"$checkers_dir/compile_ext4_checker.log" 2>&1 || compile_rc="$?"
  else
    g++ -std=c++17 -O2 -fno-rtti -I"$rocksdb_prefix/include" "$checker_src" \
      -L"$rocksdb_prefix/lib" -L"$rocksdb_prefix/lib64" \
      -Wl,-rpath,"$rocksdb_prefix/lib" -Wl,-rpath,"$rocksdb_prefix/lib64" \
      -lrocksdb -lsnappy -lz -lbz2 -llz4 -lzstd -ltbb -lpthread -ldl \
      -o "$checker_bin" >"$checkers_dir/compile_ext4_checker.log" 2>&1 || compile_rc="$?"
  fi
  if [[ "$compile_rc" != "0" ]]; then
    cat "$checkers_dir/compile_ext4_checker.log" >&2 || true
    exit 41
  fi
}

compile_blobfs_checker() {
  local checker_src="$checkers_dir/blobfs_recovery_check.cc"
  local checker_bin="$checkers_dir/blobfs_recovery_check"
  local instrumented_env="$checkers_dir/env_spdk_recovery_timing.cc"
  [[ -x "$checker_bin" ]] && return 0
  cp "$spdk_root/lib/rocksdb/env_spdk.cc" "$instrumented_env"
  python3 - "$instrumented_env" <<'PY'
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
text = text.replace(
    '#include <stdexcept>\n',
    '#include <stdexcept>\n#include <chrono>\n#include <cstdlib>\n#include <cstdio>\n',
    1,
)
text = text.replace(
    'volatile bool g_spdk_start_failure = false;\n',
    '''volatile bool g_spdk_start_failure = false;

using NofdbRecoveryClock = std::chrono::steady_clock;
static NofdbRecoveryClock::time_point g_nofdb_recovery_env_open_start;
static NofdbRecoveryClock::time_point g_nofdb_recovery_rocksdb_run_start;
static NofdbRecoveryClock::time_point g_nofdb_recovery_blobfs_load_start;

static double nofdb_recovery_elapsed_ms(NofdbRecoveryClock::time_point start,
                                        NofdbRecoveryClock::time_point end)
{
        return std::chrono::duration<double, std::milli>(end - start).count();
}

static bool nofdb_recovery_timing_enabled(void)
{
        return std::getenv("NOFDB_BLOBFS_RECOVERY_TIMING") != NULL;
}

static void nofdb_recovery_emit_timing(const char *key, double value)
{
        if (!nofdb_recovery_timing_enabled()) {
                return;
        }
        std::printf("%s=%.6f\\n", key, value);
        std::fflush(stdout);
}
''',
    1,
)
text = text.replace(
    '''{
\tif (fserrno == 0) {
\t\tg_fs = fs;
\t}
\tg_spdk_ready = true;
}''',
    '''{
\tconst auto nofdb_recovery_blobfs_load_end = NofdbRecoveryClock::now();
\tnofdb_recovery_emit_timing(
\t\t"blobfs_load_ms",
\t\tnofdb_recovery_elapsed_ms(g_nofdb_recovery_blobfs_load_start,
\t\t\t\t\t\t  nofdb_recovery_blobfs_load_end));
\tif (fserrno == 0) {
\t\tg_fs = fs;
\t}
\tg_spdk_ready = true;
}''',
    1,
)
text = text.replace(
    '''static void
rocksdb_run(__attribute__((unused)) void *arg1)
{
\tint rc;
''',
    '''static void
rocksdb_run(__attribute__((unused)) void *arg1)
{
\tint rc;
\tg_nofdb_recovery_rocksdb_run_start = NofdbRecoveryClock::now();
\tnofdb_recovery_emit_timing(
\t\t"spdk_runtime_open_ms",
\t\tnofdb_recovery_elapsed_ms(g_nofdb_recovery_env_open_start,
\t\t\t\t\t\t  g_nofdb_recovery_rocksdb_run_start));
''',
    1,
)
text = text.replace(
    '''\trc = spdk_bdev_create_bs_dev_ext(g_bdev_name.c_str(), base_bdev_event_cb, NULL,
\t\t\t\t\t &g_bs_dev);
''',
    '''
\tconst auto nofdb_recovery_bsdev_start = NofdbRecoveryClock::now();
\trc = spdk_bdev_create_bs_dev_ext(g_bdev_name.c_str(), base_bdev_event_cb, NULL,
\t\t\t\t\t &g_bs_dev);
\tconst auto nofdb_recovery_bsdev_end = NofdbRecoveryClock::now();
\tnofdb_recovery_emit_timing(
\t\t"blobstore_bdev_create_ms",
\t\tnofdb_recovery_elapsed_ms(nofdb_recovery_bsdev_start,
\t\t\t\t\t\t  nofdb_recovery_bsdev_end));
''',
    1,
)
text = text.replace(
    '''\tspdk_fs_load(g_bs_dev, __send_request, fs_load_cb, NULL);
''',
    '''
\tg_nofdb_recovery_blobfs_load_start = NofdbRecoveryClock::now();
\tspdk_fs_load(g_bs_dev, __send_request, fs_load_cb, NULL);
''',
    1,
)
text = text.replace(
    '''{
\tstruct spdk_app_opts *opts = new struct spdk_app_opts;
''',
    '''{
\tg_nofdb_recovery_env_open_start = NofdbRecoveryClock::now();
\tstruct spdk_app_opts *opts = new struct spdk_app_opts;
''',
    1,
)
text = text.replace(
    '''\tspdk_app_fini();
}''',
    '''\tspdk_app_fini();
}''',
    1,
)
text = text.replace(
    '''\tSpdkInitializeThread();
}''',
    '''\tconst auto nofdb_recovery_before_thread_ctx = NofdbRecoveryClock::now();
\tSpdkInitializeThread();
\tconst auto nofdb_recovery_env_open_end = NofdbRecoveryClock::now();
\tnofdb_recovery_emit_timing(
\t\t"spdk_thread_ctx_open_ms",
\t\tnofdb_recovery_elapsed_ms(nofdb_recovery_before_thread_ctx,
\t\t\t\t\t\t  nofdb_recovery_env_open_end));
\tnofdb_recovery_emit_timing(
\t\t"blobfs_env_open_total_ms",
\t\tnofdb_recovery_elapsed_ms(g_nofdb_recovery_env_open_start,
\t\t\t\t\t\t  nofdb_recovery_env_open_end));
}''',
    1,
)
missing = [m for m in [
    "spdk_runtime_open_ms",
    "blobstore_bdev_create_ms",
    "blobfs_load_ms",
    "spdk_thread_ctx_open_ms",
    "blobfs_env_open_total_ms",
] if m not in text]
if missing:
    raise SystemExit("instrumented env_spdk.cc missing markers: " + ",".join(missing))
path.write_text(text, encoding="utf-8")
PY
  cat >"$checker_src" <<'CPP'
#include <rocksdb/db.h>
#include <rocksdb/env.h>
#include <rocksdb/options.h>

#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <iomanip>
#include <iostream>
#include <memory>
#include <string>

namespace rocksdb {
Env* NewSpdkEnv(Env* base_env, const std::string& dir,
                const std::string& conf, const std::string& bdev,
                std::uint64_t cache_size_in_mb,
                bool enable_read_storage_probe);
}  // namespace rocksdb

namespace {
using Clock = std::chrono::steady_clock;
double ElapsedMs(Clock::time_point start, Clock::time_point end) {
  return std::chrono::duration<double, std::milli>(end - start).count();
}
}  // namespace

int main(int argc, char** argv) {
  if (argc != 5) {
    std::cerr << "usage: " << argv[0] << " DB_PATH SPDK_JSON BDEV CACHE_MB\n";
    return 64;
  }
  const std::string db_path = argv[1];
  const std::string spdk_json = argv[2];
  const std::string blobfs_bdev = argv[3];
  const std::uint64_t cache_mb = std::strtoull(argv[4], nullptr, 10);
  const auto fs_open_start = Clock::now();
  std::unique_ptr<rocksdb::Env> spdk_env(
      rocksdb::NewSpdkEnv(rocksdb::Env::Default(), db_path, spdk_json,
                          blobfs_bdev, cache_mb, true));
  const auto fs_open_end = Clock::now();
  if (spdk_env == nullptr) {
    std::cerr << "blobfs_env_open_status=FAIL\n";
    return 65;
  }
  rocksdb::Options options;
  options.create_if_missing = false;
  options.use_direct_reads = true;
  options.use_direct_io_for_flush_and_compaction = true;
  options.max_open_files = -1;
  options.env = spdk_env.get();
  rocksdb::DB* raw_db = nullptr;
  const auto db_open_start = Clock::now();
  rocksdb::Status status = rocksdb::DB::OpenForReadOnly(options, db_path, &raw_db);
  const auto db_open_end = Clock::now();
  if (!status.ok()) {
    std::cerr << "rocksdb_open_status=" << status.ToString() << "\n";
    return 66;
  }
  std::unique_ptr<rocksdb::DB> db(raw_db);
  std::cout << std::fixed << std::setprecision(6);
  std::cout << "blobfs_env_open_status=OK\n";
  std::cout << "rocksdb_open_status=OK\n";
  std::cout << "fs_open_phase=blobfs_env_open\n";
  std::cout << "fs_open_ms=" << ElapsedMs(fs_open_start, fs_open_end) << "\n";
  std::cout << "db_open_ms=" << ElapsedMs(db_open_start, db_open_end) << "\n";
  std::cout << "recovery_open_ms="
            << ElapsedMs(fs_open_start, fs_open_end) + ElapsedMs(db_open_start, db_open_end)
            << "\n";
  return 0;
}
CPP
  export PKG_CONFIG_PATH="$spdk_root/build/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
  local spdk_cflags spdk_libs spdk_syslibs compile_rc=0
  spdk_cflags="$(pkg-config --cflags spdk_event spdk_event_bdev spdk_env_dpdk)"
  spdk_libs="$(pkg-config --libs spdk_event spdk_event_bdev spdk_env_dpdk)"
  spdk_syslibs="$(pkg-config --libs --static spdk_syslibs)"
  g++ -std=c++17 -O2 -fno-rtti \
    $spdk_cflags \
    -I"$rocksdb_prefix/include" \
    "$checker_src" "$instrumented_env" \
    -L"$rocksdb_prefix/lib" -L"$rocksdb_prefix/lib64" \
    -Wl,-rpath,"$rocksdb_prefix/lib" -Wl,-rpath,"$rocksdb_prefix/lib64" \
    -lrocksdb -lsnappy -lz -lbz2 -llz4 -lzstd -ltbb \
    -Wl,--whole-archive -Wl,-Bstatic $spdk_libs -Wl,-Bdynamic -Wl,--no-whole-archive \
    $spdk_syslibs -lpthread -ldl -lrt \
    -o "$checker_bin" >"$checkers_dir/compile_blobfs_checker.log" 2>&1 || compile_rc="$?"
  if [[ "$compile_rc" != "0" ]]; then
    cat "$checkers_dir/compile_blobfs_checker.log" >&2 || true
    exit 42
  fi
}

meta_value() {
  local key="$1" file="$2"
  awk -F= -v k="$key" '$1 == k {print $2; found=1; exit} END {if (!found) print ""}' "$file"
}

run_ext4_scale() {
  local record_count="$1"
  local point_dir="$node_dir/records_${record_count}"
  local mount_dir="$point_dir/mnt_ext4"
  local db_path="$mount_dir/rocksdb"
  local load_time="$point_dir/load.time"
  local recovery_meta="$point_dir/recovery.meta"
  local load_sock="/var/tmp/nofdb_eval11_${node_name}_${method}_${record_count}_load.sock"
  local recovery_sock="/var/tmp/nofdb_eval11_${node_name}_${method}_${record_count}_recovery.sock"
  mkdir -p "$mount_dir"
  rm -rf "$point_dir/db_placeholder" "$mount_dir/rocksdb"
  log "start ext4 record_count=$record_count"

  bind_data_device_to_spdk
  start_ext4_spdk_nbd "$point_dir" "$load_sock" "Eval11Ext4Load${node_index}" "load"
  sudo wipefs -a "$ext4_nbd_device" >"$point_dir/wipefs_ext4_nbd.log" 2>&1 || true
  sudo mkfs.ext4 -F "$ext4_nbd_device" >"$point_dir/mkfs_ext4.log" 2>&1
  sudo mount -o noatime,nodiratime "$ext4_nbd_device" "$mount_dir"
  sudo chown "$(id -u)":"$(id -g)" "$mount_dir"
  write_rocksdb_load_profile "$point_dir" "$db_path" "$record_count" ""
  /usr/bin/time -p -o "$load_time" env LD_LIBRARY_PATH="$(spdk_ld_path)" \
    "$direct_ycsb" -db rocksdb -P "$point_dir/load.properties" -threads "$threads" \
    -exportfile "$point_dir/load.export" \
    >"$point_dir/load.stdout.log" 2>"$point_dir/load.stderr.log"
  sync
  sudo umount "$mount_dir"
  stop_spdk_nbd "$load_sock" "$point_dir/ext4_spdk_nbd_load_cleanup"
  drop_caches

  bind_data_device_to_spdk_preserve_contents
  local storage_start storage_end storage_runtime_ms mount_start mount_end mount_ms
  storage_start="$(date +%s%N)"
  start_ext4_spdk_nbd "$point_dir" "$recovery_sock" "Eval11Ext4Recovery${node_index}" "recovery"
  storage_end="$(date +%s%N)"
  storage_runtime_ms="$(ms_since_ns "$storage_start" "$storage_end")"
  drop_caches
  mount_start="$(date +%s%N)"
  sudo mount -o noatime,nodiratime "$ext4_nbd_device" "$mount_dir"
  mount_end="$(date +%s%N)"
  mount_ms="$(ms_since_ns "$mount_start" "$mount_end")"
  sudo chown "$(id -u)":"$(id -g)" "$mount_dir"
  compile_ext4_checker
  LD_LIBRARY_PATH="$rocksdb_prefix/lib:$rocksdb_prefix/lib64:${LD_LIBRARY_PATH:-}" \
    "$checkers_dir/rocksdb_open_check" "$db_path" \
    >"$point_dir/rocksdb_open_check.meta" 2>"$point_dir/rocksdb_open_check.stderr"
  local db_open_ms total_ms
  db_open_ms="$(meta_value db_open_ms "$point_dir/rocksdb_open_check.meta")"
  total_ms="$(python3 - "$mount_ms" "$db_open_ms" <<'PY'
import sys
print(f"{float(sys.argv[1]) + float(sys.argv[2]):.6f}")
PY
)"
  {
    printf 'method=%s\n' "$method"
    printf 'record_count=%s\n' "$record_count"
    printf 'filesystem_open_ms=%s\n' "$mount_ms"
    printf 'storage_runtime_open_ms=%s\n' "$storage_runtime_ms"
    printf 'db_open_ms=%s\n' "$db_open_ms"
    printf 'recovery_open_ms=%s\n' "$total_ms"
    printf 'spdk_ext4_path=%s\n' "spdk_bdev_nbd_ext4"
    printf 'nbd_device=%s\n' "$ext4_nbd_device"
    printf 'rocksdb_open_status=%s\n' "$(meta_value rocksdb_open_status "$point_dir/rocksdb_open_check.meta")"
    printf 'status=%s\n' "ok"
  } >"$recovery_meta"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\tok\n' \
    "$method" "$record_count" "$field_length" "$threads" \
    "$(wall_seconds_from_time_file "$load_time")" "$total_ms" "$storage_runtime_ms" \
    "$mount_ms" "$db_open_ms" "$recovery_meta" >>"$summary_file"
  sudo umount "$mount_dir" >/dev/null 2>&1 || true
  stop_spdk_nbd "$recovery_sock" "$point_dir/ext4_spdk_nbd_recovery_cleanup"
  log "done ext4 record_count=$record_count recovery_ms=$total_ms"
}

run_blobfs_scale() {
  local record_count="$1"
  local point_dir="$node_dir/records_${record_count}"
  local config_json="$point_dir/blobfs_spdk.json"
  local bdev_name="Eval11Blobfs0n1"
  local db_path="/rocksdb"
  local load_time="$point_dir/load.time"
  local recovery_meta="$point_dir/recovery.meta"
  mkdir -p "$point_dir"
  log "start blobfs record_count=$record_count"
  cat >"$config_json" <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "Eval11Blobfs0",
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
    "$config_json" "$bdev_name" -i "$((21190 + node_index))" --iova-mode va \
    -m "$spdk_core_mask" -s "$spdk_mem_mb" --huge-unlink \
    >"$point_dir/blobfs_mkfs.stdout.log" 2>"$point_dir/blobfs_mkfs.stderr.log"
  grep -Fq "Initializing filesystem on bdev ${bdev_name}...done." "$point_dir/blobfs_mkfs.stdout.log"
  bind_data_device_to_spdk_preserve_contents
  write_rocksdb_load_profile "$point_dir" "$db_path" "$record_count" \
    $'rocksdb_blobfs_spdk_json='"$config_json"$'\nrocksdb_blobfs_bdev='"$bdev_name"$'\nrocksdb_blobfs_cache_size_mb='"$blobfs_cache_mb"$'\nrocksdb_blobfs_sst_read_storage_probe=true'
  /usr/bin/time -p -o "$load_time" sudo env LD_LIBRARY_PATH="$(spdk_ld_path)" \
    NOFDB_SPDK_IOVA_MODE=va \
    NOFDB_SPDK_CORE_MASK="$spdk_core_mask" \
    NOFDB_SPDK_MEM_MB="$spdk_mem_mb" \
    NOFDB_SPDK_SHM_ID="$((21290 + node_index))" \
    "$direct_ycsb" -db rocksdb_blobfs -P "$point_dir/load.properties" -threads "$threads" \
    -exportfile "$point_dir/load.export" \
    >"$point_dir/load.stdout.log" 2>"$point_dir/load.stderr.log"
  bind_data_device_to_spdk_preserve_contents
  drop_caches
  compile_blobfs_checker
  sudo -E env \
    LD_LIBRARY_PATH="$(spdk_ld_path)" \
    NOFDB_BLOBFS_RECOVERY_TIMING=1 \
    NOFDB_SPDK_IOVA_MODE=va \
    NOFDB_SPDK_CORE_MASK="$spdk_core_mask" \
    NOFDB_SPDK_MEM_MB="$spdk_mem_mb" \
    NOFDB_SPDK_SHM_ID="$((21390 + node_index))" \
    "$checkers_dir/blobfs_recovery_check" "$db_path" "$config_json" "$bdev_name" "$blobfs_cache_mb" \
    >"$point_dir/blobfs_recovery_check.meta" 2>"$point_dir/blobfs_recovery_check.stderr"
  local fs_open_ms blobfs_load_ms storage_runtime_ms db_open_ms total_ms
  fs_open_ms="$(meta_value fs_open_ms "$point_dir/blobfs_recovery_check.meta")"
  blobfs_load_ms="$(meta_value blobfs_load_ms "$point_dir/blobfs_recovery_check.meta")"
  [[ -n "$blobfs_load_ms" ]] || blobfs_load_ms="$fs_open_ms"
  storage_runtime_ms="$(python3 - "$fs_open_ms" "$blobfs_load_ms" <<'PY'
import sys
v = float(sys.argv[1]) - float(sys.argv[2])
print(f"{max(v, 0.0):.6f}")
PY
)"
  db_open_ms="$(meta_value db_open_ms "$point_dir/blobfs_recovery_check.meta")"
  total_ms="$(meta_value recovery_open_ms "$point_dir/blobfs_recovery_check.meta")"
  {
    printf 'method=%s\n' "$method"
    printf 'record_count=%s\n' "$record_count"
    printf 'filesystem_open_ms=%s\n' "$blobfs_load_ms"
    printf 'storage_runtime_open_ms=%s\n' "$storage_runtime_ms"
    printf 'db_open_ms=%s\n' "$db_open_ms"
    printf 'recovery_open_ms=%s\n' "$total_ms"
    printf 'rocksdb_open_status=%s\n' "$(meta_value rocksdb_open_status "$point_dir/blobfs_recovery_check.meta")"
    printf 'blobfs_env_open_status=%s\n' "$(meta_value blobfs_env_open_status "$point_dir/blobfs_recovery_check.meta")"
    printf 'status=%s\n' "ok"
  } >"$recovery_meta"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\tok\n' \
    "$method" "$record_count" "$field_length" "$threads" \
    "$(wall_seconds_from_time_file "$load_time")" "$total_ms" "$storage_runtime_ms" \
    "$blobfs_load_ms" "$db_open_ms" "$recovery_meta" >>"$summary_file"
  log "done blobfs record_count=$record_count recovery_ms=$total_ms"
}

trap reset_data_device_to_kernel EXIT

tail -n +2 "$plan_file" | while IFS=$'\t' read -r record_count; do
  [[ -n "$record_count" ]] || continue
  case "$method" in
    rocksdb_ext4) run_ext4_scale "$record_count" ;;
    rocksdb_blobfs) run_blobfs_scale "$record_count" ;;
  esac
done

reset_data_device_to_kernel
log "worker complete"

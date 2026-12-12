#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/setup/revision/config.cloudlab"

EXPERIMENT_ID="01_replicated_bdev_feasibility_validation"
ITERATION_ID="${1:-$(date +%Y%m%d)_r73_ext4_replica_recovery_smoke}"
MODE="${2:-ext4-r1-smoke}"
RECOVERY_REPLICA_ALIAS="${NOFDB_REVISION_RECOVERY_REPLICA_ALIAS:-rev-node-b}"
CLIENT_ALIAS="${NOFDB_REVISION_CLIENT_ALIAS}"
CLIENT_HOST="${NOFDB_REVISION_CLIENT_HOST}"
CLIENT_IP="${NOFDB_REVISION_CLIENT_IP}"
TRANSPORT="${NOFDB_REVISION_NVMF_TRANSPORT}"
PORT="${NOFDB_REVISION_NVMF_PORT}"
NQN_BASE="nqn.2026-06.io.nofdb.revision.recovery.blobfs"
ROCKSDB_NUM="${NOFDB_REVISION_ROCKSDB_RECORD_COUNT:-10000}"
ROCKSDB_VALUE_SIZE="${NOFDB_REVISION_ROCKSDB_VALUE_SIZE:-1000}"
ROCKSDB_KEY_SIZE="${NOFDB_REVISION_ROCKSDB_KEY_SIZE:-24}"
ROCKSDB_THREADS="${NOFDB_REVISION_ROCKSDB_THREADS:-1}"
ROCKSDB_SYNC="${NOFDB_REVISION_ROCKSDB_SYNC:-true}"
ROCKSDB_USE_FSYNC="${NOFDB_REVISION_ROCKSDB_USE_FSYNC:-false}"
ROCKSDB_DISABLE_WAL="${NOFDB_REVISION_ROCKSDB_DISABLE_WAL:-false}"
ROCKSDB_COMPRESSION_TYPE="${NOFDB_REVISION_ROCKSDB_COMPRESSION_TYPE:-lz4}"
ROCKSDB_MAX_BACKGROUND_JOBS="${NOFDB_REVISION_ROCKSDB_MAX_BACKGROUND_JOBS:-8}"
ROCKSDB_WRITE_BUFFER_SIZE="${NOFDB_REVISION_ROCKSDB_WRITE_BUFFER_SIZE:-134217728}"
ROCKSDB_MAX_WRITE_BUFFER_NUMBER="${NOFDB_REVISION_ROCKSDB_MAX_WRITE_BUFFER_NUMBER:-6}"
ROCKSDB_MIN_WRITE_BUFFER_NUMBER_TO_MERGE="${NOFDB_REVISION_ROCKSDB_MIN_WRITE_BUFFER_NUMBER_TO_MERGE:-2}"
ROCKSDB_LEVEL0_FILE_NUM_COMPACTION_TRIGGER="${NOFDB_REVISION_ROCKSDB_LEVEL0_FILE_NUM_COMPACTION_TRIGGER:-2}"
ROCKSDB_LEVEL0_SLOWDOWN_WRITES_TRIGGER="${NOFDB_REVISION_ROCKSDB_LEVEL0_SLOWDOWN_WRITES_TRIGGER:-20}"
ROCKSDB_LEVEL0_STOP_WRITES_TRIGGER="${NOFDB_REVISION_ROCKSDB_LEVEL0_STOP_WRITES_TRIGGER:-36}"
ROCKSDB_TARGET_FILE_SIZE_BASE="${NOFDB_REVISION_ROCKSDB_TARGET_FILE_SIZE_BASE:-67108864}"
ROCKSDB_TARGET_FILE_SIZE_MULTIPLIER="${NOFDB_REVISION_ROCKSDB_TARGET_FILE_SIZE_MULTIPLIER:-1}"
ROCKSDB_MAX_BYTES_FOR_LEVEL_BASE="${NOFDB_REVISION_ROCKSDB_MAX_BYTES_FOR_LEVEL_BASE:-536870912}"
ROCKSDB_MAX_BYTES_FOR_LEVEL_MULTIPLIER="${NOFDB_REVISION_ROCKSDB_MAX_BYTES_FOR_LEVEL_MULTIPLIER:-10}"
ROCKSDB_LEVEL_COMPACTION_DYNAMIC_LEVEL_BYTES="${NOFDB_REVISION_ROCKSDB_LEVEL_COMPACTION_DYNAMIC_LEVEL_BYTES:-false}"
ROCKSDB_NUM_LEVELS="${NOFDB_REVISION_ROCKSDB_NUM_LEVELS:-7}"
ROCKSDB_USE_DIRECT_READS="${NOFDB_REVISION_ROCKSDB_USE_DIRECT_READS:-true}"
ROCKSDB_USE_DIRECT_IO_FOR_FLUSH_AND_COMPACTION="${NOFDB_REVISION_ROCKSDB_USE_DIRECT_IO_FOR_FLUSH_AND_COMPACTION:-true}"
ROCKSDB_BYTES_PER_SYNC="${NOFDB_REVISION_ROCKSDB_BYTES_PER_SYNC:-0}"
ROCKSDB_WAL_BYTES_PER_SYNC="${NOFDB_REVISION_ROCKSDB_WAL_BYTES_PER_SYNC:-0}"
ROCKSDB_OPEN_FILES="${NOFDB_REVISION_ROCKSDB_OPEN_FILES:--1}"
BLOBFS_CACHE_SIZE_MB="${NOFDB_REVISION_BLOBFS_CACHE_SIZE_MB:-128}"
BLOBFS_RECOVERY_CACHE_SIZE_MB="${NOFDB_REVISION_BLOBFS_RECOVERY_CACHE_SIZE_MB:-${BLOBFS_CACHE_SIZE_MB}}"
BLOBFS_SOURCE_PHASE_PAUSE_SECONDS="${NOFDB_REVISION_BLOBFS_PHASE_PAUSE_SECONDS:-3}"
BLOBFS_TARGET_CPU_MASK="${NOFDB_REVISION_BLOBFS_TARGET_CPU_MASK:-0x2}"
BLOBFS_TARGET_MEM_MB="${NOFDB_REVISION_BLOBFS_TARGET_MEM_MB:-2048}"
BLOBFS_MKFS_CPU_MASK="${NOFDB_REVISION_BLOBFS_MKFS_CPU_MASK:-0x4}"
BLOBFS_MKFS_MEM_MB="${NOFDB_REVISION_BLOBFS_MKFS_MEM_MB:-2048}"
BLOBFS_RECOVERY_CPU_MASK="${NOFDB_REVISION_BLOBFS_RECOVERY_CPU_MASK:-0x8}"
BLOBFS_RECOVERY_MEM_MB="${NOFDB_REVISION_BLOBFS_RECOVERY_MEM_MB:-2048}"
BLOBFS_SOURCE_CLIENT_DIR="blobfs_direct_replicated_smoke"
EXT4_PRE_MOUNT_FSCK="${NOFDB_REVISION_EXT4_PRE_MOUNT_FSCK:-none}"
EXT4_DROP_CACHES_BEFORE_MOUNT="${NOFDB_REVISION_EXT4_DROP_CACHES_BEFORE_MOUNT:-true}"
EXT4_REPAIR_ON_MOUNT_FAILURE="${NOFDB_REVISION_EXT4_REPAIR_ON_MOUNT_FAILURE:-false}"
EXT4_POST_FSCK_DIAG="${NOFDB_REVISION_EXT4_POST_FSCK_DIAG:-false}"
RECOVERY_PREFILL_MODE="${NOFDB_REVISION_RECOVERY_PREFILL_MODE:-false}"
RECOVERY_PREFILL_COMPACT="${NOFDB_REVISION_RECOVERY_PREFILL_COMPACT:-false}"

is_truthy() {
  case "${1:-}" in
    1|true|TRUE|yes|YES|on|ON)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

LOCAL_ITER_DIR="${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"
REMOTE_ITER_DIR="${NOFDB_REVISION_OUTPUT_ROOT}/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"
FILESYSTEM=""

case "${MODE}" in
  ext4-r1-smoke|r1-ext4-smoke|ext4-smoke)
    MODE="ext4-r1-smoke"
    FILESYSTEM="ext4"
    ;;
  ext4-scale|ext4-record-scale|ext4-prefill-scale)
    MODE="ext4-record-scale"
    FILESYSTEM="ext4"
    RECOVERY_PREFILL_MODE="true"
    ;;
  blobfs-r1-smoke|r1-blobfs-smoke|blobfs-smoke)
    MODE="blobfs-r1-smoke"
    FILESYSTEM="blobfs"
    ;;
  blobfs-scale|blobfs-record-scale|blobfs-prefill-scale)
    MODE="blobfs-record-scale"
    FILESYSTEM="blobfs"
    RECOVERY_PREFILL_MODE="true"
    ;;
  *)
    echo "ERROR: unsupported recovery mode: ${MODE}" >&2
    echo "Supported modes: ext4-r1-smoke, blobfs-r1-smoke, ext4-scale, blobfs-scale" >&2
    exit 2
    ;;
esac

if [[ "${RECOVERY_PREFILL_MODE}" == "true" && -z "${NOFDB_REVISION_ROCKSDB_SYNC+x}" ]]; then
  ROCKSDB_SYNC="false"
fi
if [[ "${RECOVERY_PREFILL_MODE}" == "true" && -z "${NOFDB_REVISION_BLOBFS_CACHE_SIZE_MB+x}" ]]; then
  BLOBFS_CACHE_SIZE_MB="2048"
fi
if [[ "${RECOVERY_PREFILL_MODE}" == "true" && -z "${NOFDB_REVISION_BLOBFS_RECOVERY_CACHE_SIZE_MB+x}" ]]; then
  BLOBFS_RECOVERY_CACHE_SIZE_MB="256"
fi
if [[ "${RECOVERY_PREFILL_MODE}" == "true" && -z "${NOFDB_REVISION_BLOBFS_RECOVERY_MEM_MB+x}" ]]; then
  BLOBFS_RECOVERY_MEM_MB="6144"
fi

if [[ "${ROCKSDB_SYNC}" != "true" && "${RECOVERY_PREFILL_MODE}" != "true" ]]; then
  echo "ERROR: R1 source workload must use ROCKSDB_SYNC=true outside recovery prefill mode." >&2
  exit 2
fi

remote_for_host() {
  local host="$1"
  printf '%s@%s\n' "${NOFDB_REVISION_USER}" "${host}"
}

remote_ssh() {
  local attempt
  local rc
  for attempt in 1 2 3; do
    ssh ${NOFDB_REVISION_SSH_OPTS:-} "$@"
    rc="$?"
    if [[ "${rc}" != "255" ]]; then
      return "${rc}"
    fi
    echo "WARN: SSH control-plane failure rc=255 attempt=${attempt}/3 remote=$1" >&2
    sleep "$((attempt * 5))"
  done
  return 255
}

host_for_alias() {
  local alias="$1"
  local idx
  for idx in "${!NOFDB_REVISION_ACTIVE_NODE_ALIASES[@]}"; do
    if [[ "${NOFDB_REVISION_ACTIVE_NODE_ALIASES[$idx]}" == "${alias}" ]]; then
      printf '%s\n' "${NOFDB_REVISION_ACTIVE_NODE_LOGIN_HOSTS[$idx]}"
      return 0
    fi
  done
  return 1
}

remote_collect_results() {
  local host="$1"
  local remote
  local attempt
  local rc
  remote="$(remote_for_host "${host}")"
  for attempt in 1 2 3; do
    rsync -az --timeout=60 \
      --exclude 'raw/recovery/blobfs/*/blobfs_recovery_check' \
      --exclude 'raw/recovery/blobfs/*/.blobfs_recovery_check.*' \
      "${remote}:${REMOTE_ITER_DIR}/" "${LOCAL_ITER_DIR}/"
    rc="$?"
    if [[ "${rc}" == "0" ]]; then
      return 0
    fi
    echo "WARN: rsync control-plane failure rc=${rc} attempt=${attempt}/3 remote=${remote}" >&2
    sleep "$((attempt * 5))"
  done
  return 1
}

build_rocksdb_common_flags() {
  local zero_padding
  zero_padding="$((ROCKSDB_KEY_SIZE > 4 ? ROCKSDB_KEY_SIZE - 4 : 0))"
  cat <<EOF
recordcount=${ROCKSDB_NUM}
operationcount=${ROCKSDB_NUM}
workload=com.yahoo.ycsb.workloads.CoreWorkload
readallfields=true
fieldcount=1
fieldlength=${ROCKSDB_VALUE_SIZE}
zero_padding=${zero_padding}
readproportion=1
updateproportion=0
scanproportion=0
insertproportion=0
requestdistribution=uniform
rocksdb_create_if_missing=false
rocksdb_optimize_level_style_compaction=true
rocksdb_parallelism=${ROCKSDB_MAX_BACKGROUND_JOBS}
rocksdb_max_background_jobs=${ROCKSDB_MAX_BACKGROUND_JOBS}
rocksdb_write_buffer_size=${ROCKSDB_WRITE_BUFFER_SIZE}
rocksdb_max_write_buffer_number=${ROCKSDB_MAX_WRITE_BUFFER_NUMBER}
rocksdb_min_write_buffer_number_to_merge=${ROCKSDB_MIN_WRITE_BUFFER_NUMBER_TO_MERGE}
rocksdb_level0_file_num_compaction_trigger=${ROCKSDB_LEVEL0_FILE_NUM_COMPACTION_TRIGGER}
rocksdb_level0_slowdown_writes_trigger=${ROCKSDB_LEVEL0_SLOWDOWN_WRITES_TRIGGER}
rocksdb_level0_stop_writes_trigger=${ROCKSDB_LEVEL0_STOP_WRITES_TRIGGER}
rocksdb_target_file_size_base=${ROCKSDB_TARGET_FILE_SIZE_BASE}
rocksdb_target_file_size_multiplier=${ROCKSDB_TARGET_FILE_SIZE_MULTIPLIER}
rocksdb_max_bytes_for_level_base=${ROCKSDB_MAX_BYTES_FOR_LEVEL_BASE}
rocksdb_max_bytes_for_level_multiplier=${ROCKSDB_MAX_BYTES_FOR_LEVEL_MULTIPLIER}
rocksdb_level_compaction_dynamic_level_bytes=${ROCKSDB_LEVEL_COMPACTION_DYNAMIC_LEVEL_BYTES}
rocksdb_num_levels=${ROCKSDB_NUM_LEVELS}
rocksdb_compaction_style=level
rocksdb_use_direct_reads=${ROCKSDB_USE_DIRECT_READS}
rocksdb_use_direct_io_for_flush_and_compaction=${ROCKSDB_USE_DIRECT_IO_FOR_FLUSH_AND_COMPACTION}
rocksdb_disable_wal=${ROCKSDB_DISABLE_WAL}
rocksdb_sync=${ROCKSDB_SYNC}
rocksdb_use_fsync=${ROCKSDB_USE_FSYNC}
rocksdb_compression=${ROCKSDB_COMPRESSION_TYPE}
rocksdb_bytes_per_sync=${ROCKSDB_BYTES_PER_SYNC}
rocksdb_wal_bytes_per_sync=${ROCKSDB_WAL_BYTES_PER_SYNC}
rocksdb_max_open_files=${ROCKSDB_OPEN_FILES}
skip_load=true
load_only=false
phase_pause_seconds=0
EOF
}

run_source_ext4_smoke() {
  echo "R1_SOURCE_START iteration=${ITERATION_ID}"
  env \
    NOFDB_REVISION_ROCKSDB_RECORD_COUNT="${ROCKSDB_NUM}" \
    NOFDB_REVISION_ROCKSDB_VALUE_SIZE="${ROCKSDB_VALUE_SIZE}" \
    NOFDB_REVISION_ROCKSDB_KEY_SIZE="${ROCKSDB_KEY_SIZE}" \
    NOFDB_REVISION_ROCKSDB_THREADS="${ROCKSDB_THREADS}" \
    NOFDB_REVISION_ROCKSDB_SYNC="${ROCKSDB_SYNC}" \
    NOFDB_REVISION_ROCKSDB_USE_FSYNC="${ROCKSDB_USE_FSYNC}" \
    NOFDB_REVISION_RECOVERY_PREFILL_MODE="${RECOVERY_PREFILL_MODE}" \
    NOFDB_REVISION_RECOVERY_PREFILL_COMPACT="${RECOVERY_PREFILL_COMPACT}" \
    NOFDB_REVISION_EXT4_FORMAL_DATA_TEST=NO \
    NOFDB_REVISION_EXT4_TRACE=0 \
    "${SCRIPT_DIR}/04_ext4_rocksdb_smoke.sh" "${ITERATION_ID}"
  echo "R1_SOURCE_PASS iteration=${ITERATION_ID}"
}

run_source_blobfs_smoke() {
  echo "R1_BLOBFS_SOURCE_START iteration=${ITERATION_ID}"
  env \
    NOFDB_REVISION_BLOBFS_RUN_KIND=smoke \
    NOFDB_REVISION_BLOBFS_RECORD_COUNT="${ROCKSDB_NUM}" \
    NOFDB_REVISION_ROCKSDB_VALUE_SIZE="${ROCKSDB_VALUE_SIZE}" \
    NOFDB_REVISION_ROCKSDB_KEY_SIZE="${ROCKSDB_KEY_SIZE}" \
    NOFDB_REVISION_ROCKSDB_THREADS="${ROCKSDB_THREADS}" \
    NOFDB_REVISION_ROCKSDB_SYNC="${ROCKSDB_SYNC}" \
    NOFDB_REVISION_RECOVERY_PREFILL_MODE="${RECOVERY_PREFILL_MODE}" \
    NOFDB_REVISION_RECOVERY_PREFILL_COMPACT="${RECOVERY_PREFILL_COMPACT}" \
    NOFDB_REVISION_BLOBFS_PHASE_PAUSE_SECONDS="${BLOBFS_SOURCE_PHASE_PAUSE_SECONDS}" \
    NOFDB_REVISION_BLOBFS_CACHE_SIZE_MB="${BLOBFS_CACHE_SIZE_MB}" \
    NOFDB_REVISION_BLOBFS_TARGET_CPU_MASK="${BLOBFS_TARGET_CPU_MASK}" \
    NOFDB_REVISION_BLOBFS_TARGET_MEM_MB="${BLOBFS_TARGET_MEM_MB}" \
    NOFDB_REVISION_BLOBFS_MKFS_CPU_MASK="${BLOBFS_MKFS_CPU_MASK}" \
    NOFDB_REVISION_BLOBFS_MKFS_MEM_MB="${BLOBFS_MKFS_MEM_MB}" \
    "${SCRIPT_DIR}/05_blobfs_rocksdb_direct_smoke.sh" "${ITERATION_ID}" replicated
  echo "R1_BLOBFS_SOURCE_PASS iteration=${ITERATION_ID}"
}

build_blobfs_recovery_json() {
  local data_bdf="$1"
  cat <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "BlobfsRecoveryNvme0",
            "trtype": "PCIe",
            "traddr": "${data_bdf}"
          }
        },
        {
          "method": "bdev_wait_for_examine"
        }
      ]
    }
  ]
}
JSON
}

remote_native_rocksdb_gate() {
  local alias="$1"
  local host="$2"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${NOFDB_REVISION_REMOTE_REPO}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_NATIVE_ROCKSDB'
set -euo pipefail
alias="$1"
remote_repo="$2"
iter_dir="$3"
gate_dir="${iter_dir}/raw/recovery/ext4/${alias}/build/native_rocksdb_gate"
mkdir -p "${gate_dir}"

prefix_root="${NOFDB_PREFIX_ROOT:-${remote_repo}/build/prefix}"
build_root="${NOFDB_BUILD_ROOT:-${remote_repo}/build/deps}"
src_root="${NOFDB_NATIVE_ROCKSDB_SOURCE:-${remote_repo}/build/src/rocksdb-7.0.1}"
build_dir="${build_root}/rocksdb-7.0.1"
prefix="${NOFDB_NATIVE_ROCKSDB_PREFIX:-${prefix_root}/rocksdb-7.0.1}"
jobs="${NOFDB_BUILD_JOBS:-$(nproc)}"

sudo DEBIAN_FRONTEND=noninteractive apt-get update -y >"${gate_dir}/apt_update.log" 2>&1 || {
  cat "${gate_dir}/apt_update.log" >&2
  exit 20
}
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  git build-essential cmake ninja-build pkg-config libtbb-dev libprotobuf-dev protobuf-compiler \
  libgflags-dev libsnappy-dev zlib1g-dev libbz2-dev liblz4-dev libzstd-dev \
  >"${gate_dir}/apt_install.log" 2>&1 || {
    cat "${gate_dir}/apt_install.log" >&2
    exit 21
  }

mkdir -p "$(dirname "${src_root}")" "${build_root}" "${prefix_root}"
if [[ ! -d "${src_root}/.git" && ! -f "${src_root}/CMakeLists.txt" ]]; then
  git clone --depth 1 --branch v7.0.1 https://github.com/facebook/rocksdb.git "${src_root}" \
    >"${gate_dir}/rocksdb_clone.log" 2>&1 || {
      cat "${gate_dir}/rocksdb_clone.log" >&2
      exit 22
    }
fi
if [[ ! -d "${src_root}/.git" ]]; then
  echo "native RocksDB source is not a git checkout: ${src_root}" >&2
  exit 23
fi
tag="$(git -C "${src_root}" describe --tags --exact-match 2>/dev/null || true)"
if [[ "${tag}" != "v7.0.1" ]]; then
  echo "native RocksDB source is not tag v7.0.1: ${src_root} tag=${tag}" >&2
  exit 24
fi

cmake -S "${src_root}" -B "${build_dir}" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="${prefix}" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DWITH_TESTS=OFF \
  -DWITH_BENCHMARK_TOOLS=OFF \
  -DWITH_TOOLS=OFF \
  -DWITH_GFLAGS=OFF \
  -DWITH_LZ4=ON \
  -DFAIL_ON_WARNINGS=OFF >"${gate_dir}/cmake_configure.log" 2>&1 || {
    cat "${gate_dir}/cmake_configure.log" >&2
    exit 25
  }
cmake --build "${build_dir}" --target install -j "${jobs}" \
  >"${gate_dir}/cmake_install.log" 2>&1 || {
    tail -n 200 "${gate_dir}/cmake_install.log" >&2 || true
    exit 27
  }

ycsb_build_dir="${remote_repo}/build/revision/ycsb-direct-rocksdb"
cmake -S "${remote_repo}/deps/ycsb-nofdb" -B "${ycsb_build_dir}" \
  -DNOFDB_ROOT="${remote_repo}" \
  -DNOFDB_DEPS_PREFIX="${prefix}" \
  -DCMAKE_PREFIX_PATH="${prefix}" \
  -DYCSB_DIRECT_ROCKSDB_BACKEND=ON \
  -DYCSB_BRPC_ROCKSDB_BASELINE=OFF \
  -DYCSB_NOFDB_BACKEND=OFF \
  -DYCSB_USE_GLOG=OFF \
  >"${gate_dir}/ycsb_cmake_configure.log" 2>&1 || {
    cat "${gate_dir}/ycsb_cmake_configure.log" >&2
    exit 30
  }
cmake --build "${ycsb_build_dir}" --target ycsb -j "${jobs}" \
  >"${gate_dir}/ycsb_cmake_build.log" 2>&1 || {
    tail -n 200 "${gate_dir}/ycsb_cmake_build.log" >&2 || true
    exit 31
  }
ycsb_bin="${ycsb_build_dir}/ycsb"
if [[ ! -x "${ycsb_bin}" ]]; then
  echo "YCSB binary was not built: ${ycsb_bin}" >&2
  exit 32
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'rocksdb_source=%s\n' "${src_root}"
  printf 'rocksdb_tag=%s\n' "${tag}"
  printf 'rocksdb_commit=%s\n' "$(git -C "${src_root}" rev-parse HEAD)"
  printf 'rocksdb_build=%s\n' "${build_dir}"
  printf 'rocksdb_prefix=%s\n' "${prefix}"
  printf 'ycsb_bin=%s\n' "${ycsb_bin}"
  printf 'ycsb_source=%s\n' "${remote_repo}/deps/ycsb-nofdb"
  printf 'ycsb_commit=%s\n' "$(git -C "${remote_repo}/deps/ycsb-nofdb" rev-parse HEAD)"
  printf 'ycsb_direct_rocksdb_backend=%s\n' 'ON'
  printf 'recovery_gate=%s\n' 'ext4_r1'
} >"${gate_dir}/native_rocksdb_gate.meta"

echo "RECOVERY_NATIVE_ROCKSDB_YCSB_GATE_PASS alias=${alias} ycsb=${ycsb_bin}"
REMOTE_NATIVE_ROCKSDB
}

remote_run_ext4_recovery() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local rocksdb_common_flags_b64
  local remote
  rocksdb_common_flags_b64="$(build_rocksdb_common_flags | base64 | tr -d '\n')"
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}' \
    '${ROCKSDB_NUM}' \
    '${ROCKSDB_VALUE_SIZE}' \
    '${ROCKSDB_KEY_SIZE}' \
    '${ROCKSDB_THREADS}' \
    '${rocksdb_common_flags_b64}' \
    '${EXT4_PRE_MOUNT_FSCK}' \
    '${EXT4_DROP_CACHES_BEFORE_MOUNT}' \
    '${EXT4_REPAIR_ON_MOUNT_FAILURE}' \
    '${EXT4_POST_FSCK_DIAG}'" <<'REMOTE_EXT4_RECOVERY'
set -euo pipefail
alias="$1"
data_bdf="$2"
spdk_root="$3"
iter_dir="$4"
expected_records="$5"
rocksdb_value_size="$6"
rocksdb_key_size="$7"
rocksdb_threads="$8"
rocksdb_common_flags_b64="$9"
ext4_pre_mount_fsck="${10}"
ext4_drop_caches_before_mount="${11}"
ext4_repair_on_mount_failure="${12}"
ext4_post_fsck_diag="${13}"

recovery_dir="${iter_dir}/raw/recovery/ext4/${alias}"
gate_dir="${recovery_dir}/build/native_rocksdb_gate"
mount_point="/mnt/nofdb_revision_ext4_recovery_${alias}"
mkdir -p "${recovery_dir}" "${recovery_dir}/rocksdb_config"

is_truthy() {
  case "$1" in
    1|true|TRUE|yes|YES|on|ON)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

elapsed_ms() {
  awk -v start="$1" -v end="$2" 'BEGIN {printf "%.6f", (end - start) / 1000000.0}'
}

run_timed_e2fsck() {
  local label="$1"
  local flags="$2"
  local log_path="${recovery_dir}/e2fsck_${label}.log"
  local meta_path="${recovery_dir}/e2fsck_${label}_timing.meta"
  local start_ns
  local end_ns
  local rc
  local errexit_was_set=0
  case "$-" in
    *e*) errexit_was_set=1 ;;
  esac
  start_ns="$(date +%s%N)"
  set +e
  sudo e2fsck ${flags} "${data_block}" >"${log_path}" 2>&1
  rc="$?"
  if [[ "${errexit_was_set}" == "1" ]]; then
    set -e
  else
    set +e
  fi
  end_ns="$(date +%s%N)"
  {
    printf 'phase=e2fsck_%s\n' "${label}"
    printf 'flags=%s\n' "${flags}"
    printf 'start_ns=%s\n' "${start_ns}"
    printf 'end_ns=%s\n' "${end_ns}"
    printf 'duration_ms=%s\n' "$(elapsed_ms "${start_ns}" "${end_ns}")"
    printf 'rc=%s\n' "${rc}"
    printf 'included_in_recovery_open=%s\n' 'no'
  } >"${meta_path}"
  return "${rc}"
}

prepare_ext4_mount_cache_state() {
  local label="$1"
  local log_path="${recovery_dir}/cache_prepare_${label}.log"
  local meta_path="${recovery_dir}/cache_prepare_${label}.meta"
  local start_ns
  local end_ns
  local rc
  local errexit_was_set=0
  case "$-" in
    *e*) errexit_was_set=1 ;;
  esac
  start_ns="$(date +%s%N)"
  set +e
  {
    echo "sync"
    sync
    echo "blockdev --flushbufs ${data_block}"
    sudo blockdev --flushbufs "${data_block}"
    echo "drop_caches=3"
    sudo sh -c 'echo 3 > /proc/sys/vm/drop_caches'
  } >"${log_path}" 2>&1
  rc="$?"
  if [[ "${errexit_was_set}" == "1" ]]; then
    set -e
  else
    set +e
  fi
  end_ns="$(date +%s%N)"
  {
    printf 'phase=%s\n' "cache_prepare_${label}"
    printf 'start_ns=%s\n' "${start_ns}"
    printf 'end_ns=%s\n' "${end_ns}"
    printf 'duration_ms=%s\n' "$(elapsed_ms "${start_ns}" "${end_ns}")"
    printf 'rc=%s\n' "${rc}"
    printf 'included_in_recovery_open=%s\n' 'no'
  } >"${meta_path}"
  return "${rc}"
}

cleanup() {
  set +e
  sync
  if findmnt -rno TARGET "${mount_point}" >/dev/null 2>&1; then
    sudo umount "${mount_point}" >"${recovery_dir}/cleanup_umount.log" 2>&1 || true
  fi
  sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault' | tail -n 80 \
    >"${recovery_dir}/dmesg_rdma_tail_after_recovery.log" 2>&1 || true
}
trap cleanup EXIT

sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault' | tail -n 80 \
  >"${recovery_dir}/dmesg_rdma_tail_before_recovery.log" 2>&1 || true
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${recovery_dir}/setup_reset_before_recovery.log" 2>&1 || true
sleep 2

if ! lspci -D -s "${data_bdf}" >"${recovery_dir}/lspci_data_bdf.log" 2>&1; then
  cat "${recovery_dir}/lspci_data_bdf.log" >&2 || true
  exit 50
fi

data_block=""
for ns_path in /sys/bus/pci/devices/"${data_bdf}"/nvme/nvme*/nvme*n1; do
  [[ -e "${ns_path}" ]] || continue
  data_block="/dev/$(basename "${ns_path}")"
  break
done
if [[ -z "${data_block}" || ! -b "${data_block}" ]]; then
  echo "RECOVERY_UNSAFE alias=${alias} bdf=${data_bdf} reason=no_kernel_nvme_device" >&2
  exit 51
fi

root_sources="$(for p in / /users /users/cooliang /users/cooliang/setups; do findmnt -n -o SOURCE -T "$p" 2>/dev/null || true; done | sort -u)"
swap_sources="$(swapon --noheadings --raw --show=NAME 2>/dev/null || true)"
{
  printf 'alias=%s\n' "${alias}"
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'data_block=%s\n' "${data_block}"
  printf 'root_sources=%s\n' "${root_sources//$'\n'/,}"
  printf 'swap_sources=%s\n' "${swap_sources//$'\n'/,}"
  printf 'active_mounts_for_device=\n'
  lsblk -nrpo NAME,FSTYPE,SIZE,MOUNTPOINT "${data_block}" || true
} >"${recovery_dir}/block_safety_before_recovery.log"

if printf '%s\n' "${root_sources}" | grep -Eq "^${data_block}(p?[0-9]+)?$"; then
  echo "RECOVERY_UNSAFE alias=${alias} bdf=${data_bdf} reason=root_or_user_device dev=${data_block}" >&2
  exit 52
fi
if printf '%s\n' "${swap_sources}" | grep -Eq "^${data_block}(p?[0-9]+)?$"; then
  echo "RECOVERY_UNSAFE alias=${alias} bdf=${data_bdf} reason=swap_device dev=${data_block}" >&2
  exit 52
fi
if lsblk -nrpo MOUNTPOINT "${data_block}" 2>/dev/null | awk 'NF {bad=1} END {exit bad?0:1}'; then
  lsblk -o NAME,TYPE,FSTYPE,SIZE,MOUNTPOINT "${data_block}" >&2 || true
  echo "RECOVERY_UNSAFE alias=${alias} bdf=${data_bdf} reason=mounted_device dev=${data_block}" >&2
  exit 52
fi

sudo wipefs -n "${data_block}" >"${recovery_dir}/wipefs_probe_before_recovery.log" 2>&1 || true
sudo blkid "${data_block}" >"${recovery_dir}/blkid_before_recovery.log" 2>&1 || true
if ! grep -Eq 'TYPE="?ext[234]"?' "${recovery_dir}/blkid_before_recovery.log" \
    "${recovery_dir}/wipefs_probe_before_recovery.log"; then
  cat "${recovery_dir}/blkid_before_recovery.log" >&2 || true
  cat "${recovery_dir}/wipefs_probe_before_recovery.log" >&2 || true
  echo "RECOVERY_FAIL alias=${alias} reason=replica_device_has_no_ext_filesystem dev=${data_block}" >&2
  exit 53
fi

dry_rc="SKIPPED"
repair_rc="SKIPPED"
post_fsck_diag_rc="SKIPPED"
dry_ms="0.000000"
repair_ms="0.000000"
post_fsck_diag_ms="0.000000"
mount_attempts="1"
mount_retry_after_repair="false"
{
  printf 'ext4_pre_mount_fsck=%s\n' "${ext4_pre_mount_fsck}"
  printf 'ext4_drop_caches_before_mount=%s\n' "${ext4_drop_caches_before_mount}"
  printf 'ext4_repair_on_mount_failure=%s\n' "${ext4_repair_on_mount_failure}"
  printf 'ext4_post_fsck_diag=%s\n' "${ext4_post_fsck_diag}"
} >"${recovery_dir}/ext4_recovery_policy.meta"

case "${ext4_pre_mount_fsck}" in
  none|skip|false|FALSE|0)
    printf 'SKIPPED: ext4_pre_mount_fsck=%s\n' "${ext4_pre_mount_fsck}" \
      >"${recovery_dir}/e2fsck_dry_run.log"
    printf 'SKIPPED: ext4_pre_mount_fsck=%s\n' "${ext4_pre_mount_fsck}" \
      >"${recovery_dir}/e2fsck_repair.log"
    {
      printf 'phase=%s\n' 'e2fsck_dry_run'
      printf 'status=%s\n' 'SKIPPED'
      printf 'duration_ms=%s\n' "${dry_ms}"
      printf 'rc=%s\n' "${dry_rc}"
      printf 'included_in_recovery_open=%s\n' 'no'
    } >"${recovery_dir}/e2fsck_dry_run_timing.meta"
    {
      printf 'phase=%s\n' 'e2fsck_repair'
      printf 'status=%s\n' 'SKIPPED'
      printf 'duration_ms=%s\n' "${repair_ms}"
      printf 'rc=%s\n' "${repair_rc}"
      printf 'included_in_recovery_open=%s\n' 'no'
    } >"${recovery_dir}/e2fsck_repair_timing.meta"
    ;;
  dry-run|dry_run|audit)
    set +e
    run_timed_e2fsck "dry_run" "-f -n"
    dry_rc="$?"
    set -e
    dry_ms="$(awk -F= '/^duration_ms=/ {print $2}' "${recovery_dir}/e2fsck_dry_run_timing.meta")"
    if [[ "${dry_rc}" != "0" && "${dry_rc}" != "1" ]]; then
      cat "${recovery_dir}/e2fsck_dry_run.log" >&2 || true
      echo "RECOVERY_FAIL alias=${alias} reason=e2fsck_dry_run_failed rc=${dry_rc}" >&2
      exit 54
    fi
    printf 'SKIPPED: ext4_pre_mount_fsck=%s\n' "${ext4_pre_mount_fsck}" \
      >"${recovery_dir}/e2fsck_repair.log"
    {
      printf 'phase=%s\n' 'e2fsck_repair'
      printf 'status=%s\n' 'SKIPPED'
      printf 'duration_ms=%s\n' "${repair_ms}"
      printf 'rc=%s\n' "${repair_rc}"
      printf 'included_in_recovery_open=%s\n' 'no'
    } >"${recovery_dir}/e2fsck_repair_timing.meta"
    ;;
  repair|force-repair|force_repair)
    set +e
    run_timed_e2fsck "dry_run" "-f -n"
    dry_rc="$?"
    set -e
    dry_ms="$(awk -F= '/^duration_ms=/ {print $2}' "${recovery_dir}/e2fsck_dry_run_timing.meta")"
    if [[ "${dry_rc}" != "0" && "${dry_rc}" != "1" ]]; then
      cat "${recovery_dir}/e2fsck_dry_run.log" >&2 || true
      echo "RECOVERY_FAIL alias=${alias} reason=e2fsck_dry_run_failed rc=${dry_rc}" >&2
      exit 54
    fi
    set +e
    run_timed_e2fsck "repair" "-f -y"
    repair_rc="$?"
    set -e
    repair_ms="$(awk -F= '/^duration_ms=/ {print $2}' "${recovery_dir}/e2fsck_repair_timing.meta")"
    if [[ "${repair_rc}" != "0" && "${repair_rc}" != "1" ]]; then
      cat "${recovery_dir}/e2fsck_repair.log" >&2 || true
      echo "RECOVERY_FAIL alias=${alias} reason=e2fsck_repair_failed rc=${repair_rc}" >&2
      exit 55
    fi
    ;;
  *)
    echo "RECOVERY_FAIL alias=${alias} reason=invalid_ext4_pre_mount_fsck value=${ext4_pre_mount_fsck}" >&2
    exit 54
    ;;
esac

if findmnt -rno TARGET "${mount_point}" >/dev/null 2>&1; then
  sudo umount "${mount_point}" >"${recovery_dir}/pre_umount_recovery.log" 2>&1
fi
sudo mkdir -p "${mount_point}"
if is_truthy "${ext4_drop_caches_before_mount}"; then
  if ! prepare_ext4_mount_cache_state "before_mount"; then
    cat "${recovery_dir}/cache_prepare_before_mount.log" >&2 || true
    echo "RECOVERY_FAIL alias=${alias} reason=cache_prepare_before_mount_failed" >&2
    exit 55
  fi
else
  {
    printf 'phase=%s\n' 'cache_prepare_before_mount'
    printf 'status=%s\n' 'SKIPPED'
    printf 'included_in_recovery_open=%s\n' 'no'
  } >"${recovery_dir}/cache_prepare_before_mount.meta"
fi
mount_start_ns="$(date +%s%N)"
set +e
sudo mount -o noatime "${data_block}" "${mount_point}" >"${recovery_dir}/mount_recovered_ext4.log" 2>&1
mount_rc="$?"
set -e
if [[ "${mount_rc}" != "0" ]]; then
  mount_fail_end_ns="$(date +%s%N)"
  {
    printf 'phase=%s\n' 'fs_mount_failed_first_attempt'
    printf 'start_ns=%s\n' "${mount_start_ns}"
    printf 'end_ns=%s\n' "${mount_fail_end_ns}"
    printf 'duration_ms=%s\n' "$(elapsed_ms "${mount_start_ns}" "${mount_fail_end_ns}")"
    printf 'rc=%s\n' "${mount_rc}"
    printf 'included_in_recovery_open=%s\n' 'no'
  } >"${recovery_dir}/mount_first_failure_timing.meta"
  if ! is_truthy "${ext4_repair_on_mount_failure}"; then
    cat "${recovery_dir}/mount_recovered_ext4.log" >&2 || true
    exit 56
  fi
  mount_retry_after_repair="true"
  mount_attempts="2"
  set +e
  run_timed_e2fsck "repair_on_mount_failure" "-f -y"
  repair_rc="$?"
  set -e
  repair_ms="$(awk -F= '/^duration_ms=/ {print $2}' "${recovery_dir}/e2fsck_repair_on_mount_failure_timing.meta")"
  if [[ "${repair_rc}" != "0" && "${repair_rc}" != "1" ]]; then
    cat "${recovery_dir}/e2fsck_repair_on_mount_failure.log" >&2 || true
    echo "RECOVERY_FAIL alias=${alias} reason=e2fsck_repair_on_mount_failure_failed rc=${repair_rc}" >&2
    exit 55
  fi
  if is_truthy "${ext4_drop_caches_before_mount}"; then
    if ! prepare_ext4_mount_cache_state "before_mount_retry"; then
      cat "${recovery_dir}/cache_prepare_before_mount_retry.log" >&2 || true
      echo "RECOVERY_FAIL alias=${alias} reason=cache_prepare_before_mount_retry_failed" >&2
      exit 55
    fi
  fi
  mount_start_ns="$(date +%s%N)"
  set +e
  sudo mount -o noatime "${data_block}" "${mount_point}" \
    >"${recovery_dir}/mount_recovered_ext4_retry.log" 2>&1
  mount_rc="$?"
  set -e
fi
if [[ "${mount_rc}" != "0" ]]; then
  cat "${recovery_dir}/mount_recovered_ext4.log" >&2 || true
  cat "${recovery_dir}/mount_recovered_ext4_retry.log" >&2 || true
  exit 56
fi
mount_end_ns="$(date +%s%N)"
mount_ms="$(elapsed_ms "${mount_start_ns}" "${mount_end_ns}")"
{
  printf 'phase=%s\n' 'fs_mount'
  printf 'start_ns=%s\n' "${mount_start_ns}"
  printf 'end_ns=%s\n' "${mount_end_ns}"
  printf 'duration_ms=%s\n' "${mount_ms}"
  printf 'rc=%s\n' "${mount_rc}"
  printf 'mount_attempts=%s\n' "${mount_attempts}"
  printf 'mount_retry_after_repair=%s\n' "${mount_retry_after_repair}"
  printf 'cache_prepare_before_mount=%s\n' "${ext4_drop_caches_before_mount}"
  printf 'included_in_recovery_open=%s\n' 'yes'
} >"${recovery_dir}/mount_timing.meta"
sudo chown "$(id -u):$(id -g)" "${mount_point}"
findmnt -no SOURCE,TARGET,FSTYPE,OPTIONS "${mount_point}" \
  >"${recovery_dir}/mount_options_recovered_ext4.log" 2>&1 || true
df -h "${mount_point}" >"${recovery_dir}/df_recovered_ext4.log" 2>&1 || true

db_path="${mount_point}/rocksdb_smoke"
if [[ ! -d "${db_path}" ]]; then
  find "${mount_point}" -maxdepth 2 -mindepth 1 -printf '%p %y %s\n' \
    >"${recovery_dir}/mount_tree_on_missing_db_path.log" 2>&1 || true
  echo "RECOVERY_FAIL alias=${alias} reason=missing_rocksdb_path db_path=${db_path}" >&2
  exit 57
fi
find "${db_path}" -maxdepth 1 -type f -printf '%f %s\n' \
  >"${recovery_dir}/rocksdb_files_recovered.log" 2>&1 || true
find "${db_path}" -maxdepth 1 \( -name 'OPTIONS-*' -o -name 'LOG*' -o -name 'CURRENT' -o -name 'MANIFEST-*' \) \
  -type f -print0 | xargs -0 -r cp -t "${recovery_dir}/rocksdb_config" \
  2>"${recovery_dir}/rocksdb_config/copy_options_and_logs.stderr" || true

rocksdb_prefix="$(awk -F= '/^rocksdb_prefix=/ {print $2}' "${gate_dir}/native_rocksdb_gate.meta")"

checker_src="${recovery_dir}/rocksdb_open_check.cc"
checker_bin="${recovery_dir}/rocksdb_open_check"
cat >"${checker_src}" <<'CPP'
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
  const std::string db_path = argv[1];

  rocksdb::Options options;
  options.create_if_missing = false;
  options.use_direct_reads = true;
  options.use_direct_io_for_flush_and_compaction = true;
  options.max_open_files = -1;

  rocksdb::DB* raw_db = nullptr;
  const auto db_open_start = Clock::now();
  rocksdb::Status status = rocksdb::DB::OpenForReadOnly(options, db_path, &raw_db);
  const auto db_open_end = Clock::now();
  const double db_open_ms = ElapsedMs(db_open_start, db_open_end);
  if (!status.ok()) {
    std::cerr << "open_status=" << status.ToString() << "\n";
    return 65;
  }
  std::unique_ptr<rocksdb::DB> db(raw_db);

  std::cout << std::fixed << std::setprecision(6);
  std::cout << "rocksdb_open_status=OK\n";
  std::cout << "db_open_ms=" << db_open_ms << "\n";
  std::cout << "validation_mode=disabled\n";
  std::cout << "validation_exact_scan_ms=0.000000\n";
  std::cout << "validation_ycsb_read_ms=0.000000\n";
  std::cout << "rocksdb_count_status=SKIPPED\n";
  std::cout << "exact_key_check_status=SKIPPED\n";
  return 0;
}
CPP

compile_rc=0
if PKG_CONFIG_PATH="${rocksdb_prefix}/lib/pkgconfig:${rocksdb_prefix}/lib64/pkgconfig:${PKG_CONFIG_PATH:-}" \
    pkg-config --exists rocksdb; then
  cflags="$(PKG_CONFIG_PATH="${rocksdb_prefix}/lib/pkgconfig:${rocksdb_prefix}/lib64/pkgconfig:${PKG_CONFIG_PATH:-}" pkg-config --cflags rocksdb)"
  libs="$(PKG_CONFIG_PATH="${rocksdb_prefix}/lib/pkgconfig:${rocksdb_prefix}/lib64/pkgconfig:${PKG_CONFIG_PATH:-}" pkg-config --libs rocksdb)"
  g++ -std=c++17 -O2 -fno-rtti ${cflags} "${checker_src}" ${libs} \
    -Wl,-rpath,"${rocksdb_prefix}/lib" -Wl,-rpath,"${rocksdb_prefix}/lib64" \
    -o "${checker_bin}" >"${recovery_dir}/compile_open_checker.log" 2>&1 || compile_rc="$?"
else
  g++ -std=c++17 -O2 -fno-rtti -I"${rocksdb_prefix}/include" "${checker_src}" \
    -L"${rocksdb_prefix}/lib" -L"${rocksdb_prefix}/lib64" \
    -Wl,-rpath,"${rocksdb_prefix}/lib" -Wl,-rpath,"${rocksdb_prefix}/lib64" \
    -lrocksdb -lsnappy -lz -lbz2 -llz4 -lzstd -ltbb -lpthread -ldl \
    -o "${checker_bin}" >"${recovery_dir}/compile_open_checker.log" 2>&1 || compile_rc="$?"
fi
if [[ "${compile_rc}" != "0" ]]; then
  cat "${recovery_dir}/compile_open_checker.log" >&2 || true
  exit 59
fi

LD_LIBRARY_PATH="${rocksdb_prefix}/lib:${rocksdb_prefix}/lib64:${LD_LIBRARY_PATH:-}" \
  "${checker_bin}" "${db_path}" \
  >"${recovery_dir}/rocksdb_open_check.meta" \
  2>"${recovery_dir}/rocksdb_open_check.stderr" || {
    cat "${recovery_dir}/rocksdb_open_check.meta" >&2 || true
    cat "${recovery_dir}/rocksdb_open_check.stderr" >&2 || true
    exit 60
  }
{
  printf 'phase=%s\n' 'validation_disabled'
  printf 'status=%s\n' 'SKIPPED'
  printf 'duration_ms=%s\n' '0.000000'
  printf 'included_in_recovery_open=%s\n' 'no'
} >"${recovery_dir}/ycsb_validation_timing.meta"

sync
if is_truthy "${ext4_post_fsck_diag}"; then
  if findmnt -rno TARGET "${mount_point}" >/dev/null 2>&1; then
    sudo umount "${mount_point}" >"${recovery_dir}/post_fsck_diag_umount.log" 2>&1
  fi
  set +e
  run_timed_e2fsck "post_recovery_dry_run" "-f -n"
  post_fsck_diag_rc="$?"
  set -e
  post_fsck_diag_ms="$(awk -F= '/^duration_ms=/ {print $2}' "${recovery_dir}/e2fsck_post_recovery_dry_run_timing.meta")"
  if [[ "${post_fsck_diag_rc}" != "0" && "${post_fsck_diag_rc}" != "1" ]]; then
    cat "${recovery_dir}/e2fsck_post_recovery_dry_run.log" >&2 || true
    echo "RECOVERY_FAIL alias=${alias} reason=e2fsck_post_recovery_dry_run_failed rc=${post_fsck_diag_rc}" >&2
    exit 64
  fi
else
  printf 'SKIPPED: ext4_post_fsck_diag=%s\n' "${ext4_post_fsck_diag}" \
    >"${recovery_dir}/e2fsck_post_recovery_dry_run.log"
  {
    printf 'phase=%s\n' 'e2fsck_post_recovery_dry_run'
    printf 'status=%s\n' 'SKIPPED'
    printf 'duration_ms=%s\n' "${post_fsck_diag_ms}"
    printf 'rc=%s\n' "${post_fsck_diag_rc}"
    printf 'included_in_recovery_open=%s\n' 'no'
  } >"${recovery_dir}/e2fsck_post_recovery_dry_run_timing.meta"
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'filesystem=%s\n' 'ext4'
  printf 'mode=%s\n' 'ext4-r1-smoke'
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'data_block=%s\n' "${data_block}"
  printf 'mount_point=%s\n' "${mount_point}"
  printf 'db_path=%s\n' "${db_path}"
  printf 'ext4_pre_mount_fsck=%s\n' "${ext4_pre_mount_fsck}"
  printf 'ext4_drop_caches_before_mount=%s\n' "${ext4_drop_caches_before_mount}"
  printf 'ext4_repair_on_mount_failure=%s\n' "${ext4_repair_on_mount_failure}"
  printf 'ext4_post_fsck_diag=%s\n' "${ext4_post_fsck_diag}"
  printf 'e2fsck_dry_run_rc=%s\n' "${dry_rc}"
  printf 'e2fsck_repair_rc=%s\n' "${repair_rc}"
  printf 'e2fsck_post_diag_rc=%s\n' "${post_fsck_diag_rc}"
  printf 'e2fsck_dry_run_ms=%s\n' "${dry_ms}"
  printf 'e2fsck_repair_ms=%s\n' "${repair_ms}"
  printf 'e2fsck_post_diag_ms=%s\n' "${post_fsck_diag_ms}"
  printf 'expected_records=%s\n' "${expected_records}"
  printf 'validation_mode=%s\n' 'disabled'
  printf 'rocksdb_open_status=%s\n' "$(awk -F= '/^rocksdb_open_status=/ {print $2}' "${recovery_dir}/rocksdb_open_check.meta")"
  printf 'rocksdb_count=%s\n' 'SKIPPED'
  printf 'rocksdb_count_status=%s\n' 'SKIPPED'
  printf 'fs_open_phase=%s\n' 'fs_mount'
  printf 'mount_attempts=%s\n' "${mount_attempts}"
  printf 'mount_retry_after_repair=%s\n' "${mount_retry_after_repair}"
  printf 'fs_mount_ms=%s\n' "${mount_ms}"
  printf 'filesystem_open_ms=%s\n' "${mount_ms}"
  printf 'storage_runtime_open_ms=%s\n' '0.000000'
  printf 'db_open_ms=%s\n' "$(awk -F= '/^db_open_ms=/ {print $2}' "${recovery_dir}/rocksdb_open_check.meta")"
  printf 'validation_exact_scan_ms=%s\n' '0.000000'
  printf 'validation_ycsb_read_ms=%s\n' '0.000000'
  printf 'exact_key_check_status=%s\n' 'SKIPPED'
  printf 'missing_keys=%s\n' 'SKIPPED'
  printf 'value_length_mismatch=%s\n' 'SKIPPED'
  printf 'read_errors=%s\n' 'SKIPPED'
  printf 'ycsb_run_ops=%s\n' 'SKIPPED'
  printf 'rocksdb_value_size=%s\n' "${rocksdb_value_size}"
  printf 'rocksdb_key_size=%s\n' "${rocksdb_key_size}"
  printf 'rocksdb_threads=%s\n' "${rocksdb_threads}"
  printf 'rocksdb_prefix=%s\n' "${rocksdb_prefix}"
  printf 'status=%s\n' 'PASS'
} >"${recovery_dir}/recovery.meta"

echo "EXT4_RECOVERY_R1_PASS alias=${alias} dev=${data_block} validation=disabled expected_records=${expected_records}"
REMOTE_EXT4_RECOVERY
}

remote_blobfs_recovery_build_gate() {
  local alias="$1"
  local host="$2"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${NOFDB_REVISION_REMOTE_REPO}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_BLOBFS_RECOVERY_BUILD'
set -euo pipefail
alias="$1"
remote_repo="$2"
spdk_root="$3"
iter_dir="$4"
gate_dir="${iter_dir}/raw/recovery/blobfs/${alias}/build/blobfs_recovery_gate"
mkdir -p "${gate_dir}"

prefix_root="${NOFDB_PREFIX_ROOT:-${remote_repo}/build/prefix}"
build_root="${NOFDB_BUILD_ROOT:-${remote_repo}/build/deps}"
rocksdb_src="${NOFDB_NATIVE_ROCKSDB_SOURCE:-${remote_repo}/build/src/rocksdb-7.0.1}"
rocksdb_build="${build_root}/rocksdb-7.0.1"
rocksdb_prefix="${NOFDB_NATIVE_ROCKSDB_PREFIX:-${prefix_root}/rocksdb-7.0.1}"
jobs="${NOFDB_BUILD_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)}"

sudo DEBIAN_FRONTEND=noninteractive apt-get update -y >"${gate_dir}/apt_update.log" 2>&1 || {
  cat "${gate_dir}/apt_update.log" >&2
  exit 20
}
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  git build-essential cmake ninja-build pkg-config libtbb-dev libprotobuf-dev protobuf-compiler \
  libgflags-dev libsnappy-dev zlib1g-dev libbz2-dev liblz4-dev libzstd-dev \
  >"${gate_dir}/apt_install.log" 2>&1 || {
    cat "${gate_dir}/apt_install.log" >&2
    exit 21
  }

if [[ ! -d "${spdk_root}" ]]; then
  echo "missing SPDK root ${spdk_root}" >&2
  exit 22
fi
cd "${spdk_root}"
if [[ -d "${spdk_root}/dpdk/.git" || -f "${spdk_root}/dpdk/meson.build" ]]; then
  :
else
  git submodule update --init --recursive --depth 1 \
    >"${gate_dir}/spdk_submodules.log" 2>&1 || {
      cat "${gate_dir}/spdk_submodules.log" >&2
      exit 23
    }
fi
if [[ ! -d "${spdk_root}/build/lib/pkgconfig" ]] || \
   [[ ! -x "${spdk_root}/test/blobfs/mkfs/mkfs" ]]; then
  if [[ ! -f "${spdk_root}/mk/config.mk" ]] || \
     ! grep -q '^CONFIG_RDMA?=y' "${spdk_root}/mk/config.mk" 2>/dev/null; then
    ./configure --with-rdma >"${gate_dir}/configure_spdk.log" 2>&1 || {
      tail -n 200 "${gate_dir}/configure_spdk.log" >&2 || true
      exit 24
    }
  fi
  make build_dir include/spdk/config.h >"${gate_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${gate_dir}/make_spdk.log" >&2 || true
    exit 24
  }
  make -C dpdkbuild -j "${jobs}" >>"${gate_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${gate_dir}/make_spdk.log" >&2 || true
    exit 24
  }
  make -C isalbuild -j "${jobs}" >>"${gate_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${gate_dir}/make_spdk.log" >&2 || true
    exit 24
  }
  make -C isalcryptobuild -j "${jobs}" >>"${gate_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${gate_dir}/make_spdk.log" >&2 || true
    exit 24
  }
  make -C lib all -j "${jobs}" >>"${gate_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${gate_dir}/make_spdk.log" >&2 || true
    exit 24
  }
  make -C module all -j "${jobs}" >>"${gate_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${gate_dir}/make_spdk.log" >&2 || true
    exit 24
  }
  make -C examples/nvmf all -j "${jobs}" >>"${gate_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${gate_dir}/make_spdk.log" >&2 || true
    exit 24
  }
  make -C test/blobfs/mkfs all -j "${jobs}" >>"${gate_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${gate_dir}/make_spdk.log" >&2 || true
    exit 25
  }
fi

if [[ ! -f "${rocksdb_prefix}/lib/librocksdb.a" ]]; then
  mkdir -p "$(dirname "${rocksdb_src}")" "${build_root}" "${prefix_root}"
  if [[ ! -d "${rocksdb_src}/.git" ]]; then
    git clone --depth 1 --branch v7.0.1 https://github.com/facebook/rocksdb.git "${rocksdb_src}" \
      >"${gate_dir}/rocksdb_clone.log" 2>&1 || {
        cat "${gate_dir}/rocksdb_clone.log" >&2
        exit 26
      }
  fi
  cmake -S "${rocksdb_src}" -B "${rocksdb_build}" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="${rocksdb_prefix}" \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DWITH_TESTS=OFF \
    -DWITH_BENCHMARK_TOOLS=OFF \
    -DWITH_TOOLS=OFF \
    -DWITH_GFLAGS=OFF \
    -DWITH_LZ4=ON \
    -DFAIL_ON_WARNINGS=OFF >"${gate_dir}/rocksdb_cmake_configure.log" 2>&1 || {
      cat "${gate_dir}/rocksdb_cmake_configure.log" >&2
      exit 27
    }
  cmake --build "${rocksdb_build}" --target install -j "${jobs}" \
    >"${gate_dir}/rocksdb_cmake_install.log" 2>&1 || {
      tail -n 200 "${gate_dir}/rocksdb_cmake_install.log" >&2 || true
      exit 28
    }
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'spdk_root=%s\n' "${spdk_root}"
  printf 'spdk_commit=%s\n' "$(git -C "${spdk_root}" rev-parse HEAD)"
  printf 'rocksdb_source=%s\n' "${rocksdb_src}"
  printf 'rocksdb_tag=%s\n' "$(git -C "${rocksdb_src}" describe --tags --exact-match 2>/dev/null || true)"
  printf 'rocksdb_commit=%s\n' "$(git -C "${rocksdb_src}" rev-parse HEAD)"
  printf 'rocksdb_prefix=%s\n' "${rocksdb_prefix}"
  printf 'blobfs_recovery_checker=%s\n' 'standalone_new_spdk_env_with_recovery_local_env_spdk_timing'
} >"${gate_dir}/blobfs_recovery_gate.meta"

echo "BLOBFS_RECOVERY_BUILD_GATE_PASS alias=${alias}"
REMOTE_BLOBFS_RECOVERY_BUILD
}

remote_run_blobfs_recovery() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local recovery_json_b64
  local remote
  recovery_json_b64="$(build_blobfs_recovery_json "${data_bdf}" | base64 | tr -d '\n')"
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${NOFDB_REVISION_REMOTE_REPO}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}' \
    '${ROCKSDB_NUM}' \
    '${ROCKSDB_VALUE_SIZE}' \
    '${ROCKSDB_KEY_SIZE}' \
    '${BLOBFS_RECOVERY_CACHE_SIZE_MB}' \
    '${BLOBFS_RECOVERY_MEM_MB}' \
    '${recovery_json_b64}'" <<'REMOTE_BLOBFS_RECOVERY'
set -euo pipefail
alias="$1"
data_bdf="$2"
remote_repo="$3"
spdk_root="$4"
iter_dir="$5"
expected_records="$6"
rocksdb_value_size="$7"
rocksdb_key_size="$8"
blobfs_cache_size_mb="$9"
recovery_mem_mb="${10}"
recovery_json_b64="${11}"

recovery_dir="${iter_dir}/raw/recovery/blobfs/${alias}"
gate_dir="${recovery_dir}/build/blobfs_recovery_gate"
mkdir -p "${recovery_dir}" "${recovery_dir}/rocksdb_config"

cleanup() {
  set +e
  sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault|fw_fatal' | tail -n 120 \
    >"${recovery_dir}/dmesg_rdma_tail_after_recovery.log" 2>&1 || true
  sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
    >"${recovery_dir}/setup_reset_after_recovery.log" 2>&1 || true
}
trap cleanup EXIT

sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault|fw_fatal' | tail -n 120 \
  >"${recovery_dir}/dmesg_rdma_tail_before_recovery.log" 2>&1 || true
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${recovery_dir}/setup_reset_before_recovery.log" 2>&1 || true
sleep 2

if ! lspci -D -s "${data_bdf}" >"${recovery_dir}/lspci_data_bdf.log" 2>&1; then
  cat "${recovery_dir}/lspci_data_bdf.log" >&2 || true
  exit 50
fi

data_block=""
for ns_path in /sys/bus/pci/devices/"${data_bdf}"/nvme/nvme*/nvme*n1; do
  [[ -e "${ns_path}" ]] || continue
  data_block="/dev/$(basename "${ns_path}")"
  break
done
if [[ -z "${data_block}" || ! -b "${data_block}" ]]; then
  echo "RECOVERY_UNSAFE alias=${alias} bdf=${data_bdf} reason=no_kernel_nvme_device" >&2
  exit 51
fi

root_sources="$(for p in / /users /users/cooliang /users/cooliang/setups; do findmnt -n -o SOURCE -T "$p" 2>/dev/null || true; done | sort -u)"
swap_sources="$(swapon --noheadings --raw --show=NAME 2>/dev/null || true)"
{
  printf 'alias=%s\n' "${alias}"
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'data_block=%s\n' "${data_block}"
  printf 'root_sources=%s\n' "${root_sources//$'\n'/,}"
  printf 'swap_sources=%s\n' "${swap_sources//$'\n'/,}"
  printf 'active_mounts_for_device=\n'
  lsblk -nrpo NAME,FSTYPE,SIZE,MOUNTPOINT "${data_block}" || true
} >"${recovery_dir}/block_safety_before_recovery.log"

if printf '%s\n' "${root_sources}" | grep -Eq "^${data_block}(p?[0-9]+)?$"; then
  echo "RECOVERY_UNSAFE alias=${alias} bdf=${data_bdf} reason=root_or_user_device dev=${data_block}" >&2
  exit 52
fi
if printf '%s\n' "${swap_sources}" | grep -Eq "^${data_block}(p?[0-9]+)?$"; then
  echo "RECOVERY_UNSAFE alias=${alias} bdf=${data_bdf} reason=swap_device dev=${data_block}" >&2
  exit 52
fi
if lsblk -nrpo MOUNTPOINT "${data_block}" 2>/dev/null | awk 'NF {bad=1} END {exit bad?0:1}'; then
  lsblk -o NAME,TYPE,FSTYPE,SIZE,MOUNTPOINT "${data_block}" >&2 || true
  echo "RECOVERY_UNSAFE alias=${alias} bdf=${data_bdf} reason=mounted_device dev=${data_block}" >&2
  exit 52
fi

sudo wipefs -n "${data_block}" >"${recovery_dir}/wipefs_probe_before_recovery.log" 2>&1 || true
sudo blkid "${data_block}" >"${recovery_dir}/blkid_before_recovery.log" 2>&1 || true

pages=$((recovery_mem_mb / 2))
sudo env CLEAR_HUGE=yes HUGE_EVEN_ALLOC=yes HUGEMEM="${recovery_mem_mb}" PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME \
  "${spdk_root}/scripts/setup.sh" >"${recovery_dir}/setup_bind_recovery.log" 2>&1
{
  awk '/HugePages_Total|HugePages_Free|HugePages_Rsvd/ {print}' /proc/meminfo
  grep . /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages 2>/dev/null || true
} >"${recovery_dir}/hugepages_setup.log"
actual_pages="$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
if [[ "${actual_pages}" != "${pages}" ]]; then
  cat "${recovery_dir}/hugepages_setup.log" >&2
  echo "hugepage normalization failed on ${alias}: expected ${pages}, got ${actual_pages}" >&2
  exit 53
fi
sudo "${spdk_root}/scripts/setup.sh" status >"${recovery_dir}/setup_status_recovery.log" 2>&1 || true
if ! grep -F "${data_bdf}" "${recovery_dir}/setup_status_recovery.log" | grep -Eq 'vfio-pci|uio_pci_generic'; then
  cat "${recovery_dir}/setup_status_recovery.log" >&2
  echo "SPDK did not bind expected BDF ${data_bdf}" >&2
  exit 54
fi

config_json="${recovery_dir}/blobfs_recovery.json"
printf '%s' "${recovery_json_b64}" | base64 -d >"${config_json}"

prefix_root="${NOFDB_PREFIX_ROOT:-${remote_repo}/build/prefix}"
rocksdb_prefix="${NOFDB_NATIVE_ROCKSDB_PREFIX:-${prefix_root}/rocksdb-7.0.1}"
checker_src="${recovery_dir}/blobfs_recovery_check.cc"
checker_bin="${recovery_dir}/blobfs_recovery_check"
instrumented_env_spdk="${recovery_dir}/env_spdk_recovery_timing.cc"
cp "${spdk_root}/lib/rocksdb/env_spdk.cc" "${instrumented_env_spdk}"
python3 - "${instrumented_env_spdk}" <<'PY'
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
    '''\tpthread_create(&mSpdkTid, NULL, &initialize_spdk, opts);
\twhile (!g_spdk_ready && !g_spdk_start_failure)
\t\t;
\tif (g_spdk_start_failure) {
\t\tdelete opts;
\t\tthrow SpdkAppStartException("spdk_app_start() unable to start rocksdb_run()");
\t}

\tSpdkInitializeThread();
}''',
    '''\tpthread_create(&mSpdkTid, NULL, &initialize_spdk, opts);
\twhile (!g_spdk_ready && !g_spdk_start_failure)
\t\t;
\tif (g_spdk_start_failure) {
\t\tdelete opts;
\t\tthrow SpdkAppStartException("spdk_app_start() unable to start rocksdb_run()");
\t}

\tconst auto nofdb_recovery_before_thread_ctx = NofdbRecoveryClock::now();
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

required_markers = [
    "spdk_runtime_open_ms",
    "blobstore_bdev_create_ms",
    "blobfs_load_ms",
    "spdk_thread_ctx_open_ms",
    "blobfs_env_open_total_ms",
]
missing = [marker for marker in required_markers if marker not in text]
if missing:
    raise SystemExit("instrumented env_spdk.cc missing markers: " + ",".join(missing))

path.write_text(text, encoding="utf-8")
PY
cat >"${checker_src}" <<'CPP'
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
                std::uint64_t cache_size_in_mb);
}  // namespace rocksdb

namespace {

using Clock = std::chrono::steady_clock;

double ElapsedMs(Clock::time_point start, Clock::time_point end) {
  return std::chrono::duration<double, std::milli>(end - start).count();
}

}  // namespace

int main(int argc, char** argv) {
  if (argc != 8) {
    std::cerr << "usage: " << argv[0]
              << " DB_PATH EXPECTED_COUNT ZERO_PADDING EXPECTED_VALUE_SIZE SPDK_JSON BDEV CACHE_MB\n";
    return 64;
  }
  const std::string db_path = argv[1];
  const unsigned long long expected = std::strtoull(argv[2], nullptr, 10);
  const std::string spdk_json = argv[5];
  const std::string blobfs_bdev = argv[6];
  const std::uint64_t cache_mb = std::strtoull(argv[7], nullptr, 10);

  const auto fs_open_start = Clock::now();
  std::unique_ptr<rocksdb::Env> spdk_env(
      rocksdb::NewSpdkEnv(rocksdb::Env::Default(), db_path, spdk_json, blobfs_bdev, cache_mb));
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
  std::cout << "expected_records=" << expected << "\n";
  std::cout << "validation_mode=disabled\n";
  std::cout << "fs_open_phase=blobfs_env_open\n";
  std::cout << "fs_open_ms=" << ElapsedMs(fs_open_start, fs_open_end) << "\n";
  std::cout << "db_open_ms=" << ElapsedMs(db_open_start, db_open_end) << "\n";
  std::cout << "recovery_open_ms="
            << ElapsedMs(fs_open_start, fs_open_end) + ElapsedMs(db_open_start, db_open_end)
            << "\n";
  std::cout << "validation_exact_scan_ms=0.000000\n";
  std::cout << "exact_key_check_status=SKIPPED\n";
  std::cout << "missing_keys=SKIPPED\n";
  std::cout << "value_length_mismatch=SKIPPED\n";
  std::cout << "read_errors=SKIPPED\n";
  return 0;
}
CPP

export PKG_CONFIG_PATH="${spdk_root}/build/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
spdk_cflags="$(pkg-config --cflags spdk_event spdk_event_bdev spdk_env_dpdk)"
spdk_libs="$(pkg-config --libs spdk_event spdk_event_bdev spdk_env_dpdk)"
spdk_syslibs="$(pkg-config --libs --static spdk_syslibs)"

compile_rc=0
g++ -std=c++17 -O2 -fno-rtti \
  ${spdk_cflags} \
  -I"${rocksdb_prefix}/include" \
  "${checker_src}" "${instrumented_env_spdk}" \
  -L"${rocksdb_prefix}/lib" -L"${rocksdb_prefix}/lib64" \
  -Wl,-rpath,"${rocksdb_prefix}/lib" -Wl,-rpath,"${rocksdb_prefix}/lib64" \
  -lrocksdb -lsnappy -lz -lbz2 -llz4 -lzstd -ltbb \
  -Wl,--whole-archive -Wl,-Bstatic ${spdk_libs} -Wl,-Bdynamic -Wl,--no-whole-archive \
  ${spdk_syslibs} -lpthread -ldl -lrt \
  -o "${checker_bin}" >"${recovery_dir}/compile_blobfs_checker.log" 2>&1 || compile_rc="$?"
if [[ "${compile_rc}" != "0" ]]; then
  cat "${recovery_dir}/compile_blobfs_checker.log" >&2 || true
  exit 55
fi

db_path="/tmp/nofdb_revision_blobfs_direct_smoke_${USER}"
LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:${rocksdb_prefix}/lib:${rocksdb_prefix}/lib64:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
  sudo -E env NOFDB_BLOBFS_RECOVERY_TIMING=1 \
  "${checker_bin}" "${db_path}" "${expected_records}" "$((rocksdb_key_size - 4))" \
    "${rocksdb_value_size}" "${config_json}" "BlobfsRecoveryNvme0n1" "${blobfs_cache_size_mb}" \
  >"${recovery_dir}/blobfs_recovery_check.meta" \
  2>"${recovery_dir}/blobfs_recovery_check.stderr" || {
    cat "${recovery_dir}/blobfs_recovery_check.meta" >&2 || true
    cat "${recovery_dir}/blobfs_recovery_check.stderr" >&2 || true
    exit 56
  }

blobfs_fs_open_ms="$(awk -F= '/^fs_open_ms=/ {print $2}' "${recovery_dir}/blobfs_recovery_check.meta")"
blobfs_filesystem_open_ms="$(awk -F= '/^blobfs_load_ms=/ {print $2}' "${recovery_dir}/blobfs_recovery_check.meta")"
blobfs_storage_runtime_open_ms="$(awk -v total="${blobfs_fs_open_ms:-0}" -v fs="${blobfs_filesystem_open_ms:-0}" 'BEGIN {v = total - fs; if (v < 0) v = 0; printf "%.6f", v}')"
{
  printf 'node_alias=%s\n' "${alias}"
  printf 'filesystem=%s\n' 'blobfs'
  printf 'mode=%s\n' 'blobfs-r1-smoke'
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'data_block=%s\n' "${data_block}"
  printf 'db_path=%s\n' "${db_path}"
  printf 'blobfs_bdev=%s\n' 'BlobfsRecoveryNvme0n1'
  printf 'expected_records=%s\n' "${expected_records}"
  printf 'validation_mode=%s\n' 'disabled'
  printf 'rocksdb_open_status=%s\n' "$(awk -F= '/^rocksdb_open_status=/ {print $2}' "${recovery_dir}/blobfs_recovery_check.meta")"
  printf 'fs_open_phase=%s\n' "$(awk -F= '/^fs_open_phase=/ {print $2}' "${recovery_dir}/blobfs_recovery_check.meta")"
  printf 'fs_open_ms=%s\n' "${blobfs_fs_open_ms}"
  printf 'storage_runtime_open_ms=%s\n' "${blobfs_storage_runtime_open_ms}"
  printf 'spdk_runtime_open_ms=%s\n' "$(awk -F= '/^spdk_runtime_open_ms=/ {print $2}' "${recovery_dir}/blobfs_recovery_check.meta")"
  printf 'blobstore_bdev_create_ms=%s\n' "$(awk -F= '/^blobstore_bdev_create_ms=/ {print $2}' "${recovery_dir}/blobfs_recovery_check.meta")"
  printf 'filesystem_open_ms=%s\n' "${blobfs_filesystem_open_ms}"
  printf 'blobfs_load_ms=%s\n' "${blobfs_filesystem_open_ms}"
  printf 'spdk_thread_ctx_open_ms=%s\n' "$(awk -F= '/^spdk_thread_ctx_open_ms=/ {print $2}' "${recovery_dir}/blobfs_recovery_check.meta")"
  printf 'blobfs_env_open_total_ms=%s\n' "$(awk -F= '/^blobfs_env_open_total_ms=/ {print $2}' "${recovery_dir}/blobfs_recovery_check.meta")"
  printf 'db_open_ms=%s\n' "$(awk -F= '/^db_open_ms=/ {print $2}' "${recovery_dir}/blobfs_recovery_check.meta")"
  printf 'validation_exact_scan_ms=%s\n' '0.000000'
  printf 'validation_ycsb_read_ms=%s\n' '0.000000'
  printf 'exact_key_check_status=%s\n' 'SKIPPED'
  printf 'missing_keys=%s\n' 'SKIPPED'
  printf 'value_length_mismatch=%s\n' 'SKIPPED'
  printf 'read_errors=%s\n' 'SKIPPED'
  printf 'rocksdb_value_size=%s\n' "${rocksdb_value_size}"
  printf 'rocksdb_key_size=%s\n' "${rocksdb_key_size}"
  printf 'rocksdb_prefix=%s\n' "${rocksdb_prefix}"
  printf 'blobfs_cache_size_mb=%s\n' "${blobfs_cache_size_mb}"
  printf 'blobfs_recovery_cache_size_mb=%s\n' "${blobfs_cache_size_mb}"
  printf 'status=%s\n' 'PASS'
} >"${recovery_dir}/recovery.meta"

echo "BLOBFS_RECOVERY_R1_PASS alias=${alias} dev=${data_block} records=${expected_records}"
REMOTE_BLOBFS_RECOVERY
}

write_local_summary() {
  mkdir -p "${LOCAL_ITER_DIR}/metrics"
  python3 - "${LOCAL_ITER_DIR}" "${ITERATION_ID}" "${MODE}" "${RECOVERY_REPLICA_ALIAS}" "${FILESYSTEM}" "${BLOBFS_SOURCE_CLIENT_DIR}" <<'PY'
import csv
import pathlib
import sys

iter_dir = pathlib.Path(sys.argv[1])
iteration_id = sys.argv[2]
mode = sys.argv[3]
alias = sys.argv[4]
filesystem = sys.argv[5]
blobfs_source_client_dir = sys.argv[6]

def parse_meta(path):
    data = {}
    if not path.exists():
        return data
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            data[key] = value
    return data

if filesystem == "ext4":
    source_meta_path = iter_dir / "raw/client/ext4_smoke/ext4_smoke.meta"
    source_export_path = "raw/client/ext4_smoke/ext4_ycsb_export.txt"
    recovery_root = iter_dir / f"raw/recovery/ext4/{alias}"
    count_meta_path = recovery_root / "rocksdb_open_check.meta"
    fs_timing_meta_path = recovery_root / "mount_timing.meta"
    ycsb_validation_meta_path = recovery_root / "ycsb_validation_timing.meta"
    fs_open_source_name = "mount_timing.meta"
    fs_open_notes = "ext4 mount time; e2fsck, cache preparation, and post-open validation are excluded"
    filesystem_open_notes = "ext4 mount time; e2fsck, cache preparation, and post-open validation are excluded"
else:
    source_meta_path = iter_dir / f"raw/client/{blobfs_source_client_dir}/smoke.meta"
    source_export_path = f"raw/client/{blobfs_source_client_dir}/blobfs_ycsb_export.txt"
    recovery_root = iter_dir / f"raw/recovery/blobfs/{alias}"
    count_meta_path = recovery_root / "blobfs_recovery_check.meta"
    fs_timing_meta_path = recovery_root / "blobfs_recovery_check.meta"
    ycsb_validation_meta_path = recovery_root / "missing_ycsb_validation_timing.meta"
    fs_open_source_name = "blobfs_recovery_check.meta"
    fs_open_notes = "BlobFS Env open total through SPDK NewSpdkEnv; mkfs and post-open validation are excluded"
    filesystem_open_notes = "BlobFS filesystem open time measured around spdk_fs_load callback; SPDK runtime and bdev preparation are excluded"

source_meta = parse_meta(source_meta_path)
recovery_meta = parse_meta(recovery_root / "recovery.meta")
count_meta = parse_meta(count_meta_path)
fs_timing_meta = parse_meta(fs_timing_meta_path)
ycsb_validation_meta = parse_meta(ycsb_validation_meta_path)

def fnum(value):
    try:
        return float(value or 0.0)
    except ValueError:
        return 0.0

summary_path = iter_dir / "metrics/recovery_summary.csv"
with summary_path.open("w", newline="", encoding="utf-8") as handle:
    writer = csv.DictWriter(handle, fieldnames=[
        "iteration_id",
        "mode",
        "source_status",
        "source_records",
        "source_db_path",
        "source_prefill_mode",
        "source_prefill_method",
        "source_prefill_compact",
        "recovery_alias",
        "filesystem",
        "data_bdf",
        "data_block",
        "ext4_pre_mount_fsck",
        "ext4_drop_caches_before_mount",
        "ext4_repair_on_mount_failure",
        "ext4_post_fsck_diag",
        "e2fsck_dry_run_rc",
        "e2fsck_repair_rc",
        "e2fsck_post_diag_rc",
        "e2fsck_dry_run_ms",
        "e2fsck_repair_ms",
        "e2fsck_post_diag_ms",
        "mount_attempts",
        "mount_retry_after_repair",
        "expected_records",
        "validation_mode",
        "rocksdb_open_status",
        "rocksdb_count",
        "rocksdb_count_status",
        "exact_key_check_status",
        "missing_keys",
        "value_length_mismatch",
        "read_errors",
        "ycsb_run_ops",
        "status",
    ])
    writer.writeheader()
    writer.writerow({
        "iteration_id": iteration_id,
        "mode": mode,
        "source_status": source_meta.get("smoke_status", "PASS" if source_meta else ""),
        "source_records": source_meta.get("rocksdb_num", source_meta.get("recordcount", "")),
        "source_db_path": source_meta.get("db_path", ""),
        "source_prefill_mode": source_meta.get("recovery_prefill_mode", ""),
        "source_prefill_method": source_meta.get("recovery_prefill_method", ""),
        "source_prefill_compact": source_meta.get("recovery_prefill_compact", ""),
        "recovery_alias": alias,
        "filesystem": recovery_meta.get("filesystem", ""),
        "data_bdf": recovery_meta.get("data_bdf", ""),
        "data_block": recovery_meta.get("data_block", ""),
        "ext4_pre_mount_fsck": recovery_meta.get("ext4_pre_mount_fsck", ""),
        "ext4_drop_caches_before_mount": recovery_meta.get("ext4_drop_caches_before_mount", ""),
        "ext4_repair_on_mount_failure": recovery_meta.get("ext4_repair_on_mount_failure", ""),
        "ext4_post_fsck_diag": recovery_meta.get("ext4_post_fsck_diag", ""),
        "e2fsck_dry_run_rc": recovery_meta.get("e2fsck_dry_run_rc", ""),
        "e2fsck_repair_rc": recovery_meta.get("e2fsck_repair_rc", ""),
        "e2fsck_post_diag_rc": recovery_meta.get("e2fsck_post_diag_rc", ""),
        "e2fsck_dry_run_ms": recovery_meta.get("e2fsck_dry_run_ms", ""),
        "e2fsck_repair_ms": recovery_meta.get("e2fsck_repair_ms", ""),
        "e2fsck_post_diag_ms": recovery_meta.get("e2fsck_post_diag_ms", ""),
        "mount_attempts": recovery_meta.get("mount_attempts", ""),
        "mount_retry_after_repair": recovery_meta.get("mount_retry_after_repair", ""),
        "expected_records": recovery_meta.get("expected_records", ""),
        "validation_mode": recovery_meta.get("validation_mode", count_meta.get("validation_mode", "")),
        "rocksdb_open_status": recovery_meta.get("rocksdb_open_status", count_meta.get("rocksdb_open_status", "")),
        "rocksdb_count": recovery_meta.get("rocksdb_count", count_meta.get("record_count", "")),
        "rocksdb_count_status": recovery_meta.get("rocksdb_count_status", count_meta.get("count_status", "")),
        "exact_key_check_status": recovery_meta.get("exact_key_check_status", count_meta.get("exact_key_check_status", "")),
        "missing_keys": recovery_meta.get("missing_keys", count_meta.get("missing_keys", "")),
        "value_length_mismatch": recovery_meta.get("value_length_mismatch", count_meta.get("value_length_mismatch", "")),
        "read_errors": recovery_meta.get("read_errors", count_meta.get("read_errors", "")),
        "ycsb_run_ops": recovery_meta.get("ycsb_run_ops", ""),
        "status": recovery_meta.get("status", "FAIL"),
    })

fs_open_ms = fnum(
    recovery_meta.get("fs_open_ms", recovery_meta.get("fs_mount_ms", fs_timing_meta.get("duration_ms", "")))
)
filesystem_open_ms = fnum(recovery_meta.get("filesystem_open_ms", ""))
if filesystem_open_ms <= 0:
    filesystem_open_ms = fs_open_ms
storage_runtime_open_ms = fnum(recovery_meta.get("storage_runtime_open_ms", ""))
if filesystem == "blobfs" and storage_runtime_open_ms <= 0 and fs_open_ms > filesystem_open_ms:
    storage_runtime_open_ms = max(0.0, fs_open_ms - filesystem_open_ms)
db_open_ms = fnum(recovery_meta.get("db_open_ms", count_meta.get("db_open_ms", "")))
validation_exact_scan_ms = fnum(
    recovery_meta.get("validation_exact_scan_ms", count_meta.get("validation_exact_scan_ms", ""))
)
validation_ycsb_read_ms = fnum(
    recovery_meta.get("validation_ycsb_read_ms", ycsb_validation_meta.get("duration_ms", ""))
)
expected_records = int(fnum(recovery_meta.get("expected_records", "")))
value_size = int(fnum(recovery_meta.get("rocksdb_value_size", "")))
key_size = int(fnum(recovery_meta.get("rocksdb_key_size", "")))
logical_kv_bytes = expected_records * (value_size + key_size)
plotted_recovery_open_ms = filesystem_open_ms + db_open_ms
db_open_summary_path = iter_dir / "metrics/db_recovery_open_summary.csv"
with db_open_summary_path.open("w", newline="", encoding="utf-8") as handle:
    writer = csv.DictWriter(handle, fieldnames=[
        "iteration_id",
        "stack",
        "replica_alias",
        "record_count",
        "logical_kv_bytes",
        "prefill_mode",
        "prefill_method",
        "prefill_compact",
        "source_blobfs_cache_size_mb",
        "recovery_blobfs_cache_size_mb",
        "fs_open_phase",
        "fs_open_ms",
        "storage_runtime_open_ms",
        "filesystem_open_ms",
        "db_open_ms",
        "recovery_open_ms",
        "plotted_recovery_open_ms",
        "validation_mode",
        "validation_exact_scan_ms",
        "validation_ycsb_read_ms",
        "status",
    ])
    writer.writeheader()
    writer.writerow({
        "iteration_id": iteration_id,
        "stack": filesystem,
        "replica_alias": alias,
        "record_count": str(expected_records),
        "logical_kv_bytes": str(logical_kv_bytes),
        "prefill_mode": source_meta.get("recovery_prefill_mode", ""),
        "prefill_method": source_meta.get("recovery_prefill_method", ""),
        "prefill_compact": source_meta.get("recovery_prefill_compact", ""),
        "source_blobfs_cache_size_mb": source_meta.get("blobfs_cache_size_mb", ""),
        "recovery_blobfs_cache_size_mb": recovery_meta.get(
            "blobfs_recovery_cache_size_mb", recovery_meta.get("blobfs_cache_size_mb", "")
        ),
        "fs_open_phase": recovery_meta.get("fs_open_phase", "fs_mount" if filesystem == "ext4" else "blobfs_env_open"),
        "fs_open_ms": f"{fs_open_ms:.6f}",
        "storage_runtime_open_ms": f"{storage_runtime_open_ms:.6f}",
        "filesystem_open_ms": f"{filesystem_open_ms:.6f}",
        "db_open_ms": f"{db_open_ms:.6f}",
        "recovery_open_ms": f"{(fs_open_ms + db_open_ms):.6f}",
        "plotted_recovery_open_ms": f"{plotted_recovery_open_ms:.6f}",
        "validation_mode": recovery_meta.get("validation_mode", count_meta.get("validation_mode", "")),
        "validation_exact_scan_ms": f"{validation_exact_scan_ms:.6f}",
        "validation_ycsb_read_ms": f"{validation_ycsb_read_ms:.6f}",
        "status": recovery_meta.get("status", "FAIL"),
    })

if fs_open_ms <= 0:
    raise SystemExit("fs_open_ms was not recorded")
if db_open_ms <= 0:
    raise SystemExit("db_open_ms was not recorded")

attribution_path = iter_dir / "metrics/recovery_open_attribution.csv"
with attribution_path.open("w", newline="", encoding="utf-8") as handle:
    fieldnames = [
        "iteration_id",
        "stack",
        "replica_alias",
        "segment",
        "duration_ms",
        "attribution_type",
        "source",
        "notes",
    ]
    writer = csv.DictWriter(handle, fieldnames=fieldnames)
    writer.writeheader()

    def write_segment(segment, duration_ms, attribution_type, source, notes):
        if duration_ms <= 0:
            return
        writer.writerow({
            "iteration_id": iteration_id,
            "stack": filesystem,
            "replica_alias": alias,
            "segment": segment,
            "duration_ms": f"{duration_ms:.6f}",
            "attribution_type": attribution_type,
            "source": source,
            "notes": notes,
        })

    write_segment(
        "storage_runtime_open",
        storage_runtime_open_ms,
        "measured",
        fs_open_source_name,
        "SPDK/DPDK runtime and bdev preparation cost before BlobFS load; zero for ext4 kernel-visible block device",
    )
    write_segment(
        "filesystem_open",
        filesystem_open_ms,
        "measured",
        fs_open_source_name,
        filesystem_open_notes,
    )
    write_segment(
        "db_open",
        db_open_ms,
        "measured",
        count_meta_path.name,
        "RocksDB DB::Open wall-clock time; no internal DB phase split",
    )

manifest_path = iter_dir / "metrics/recovery_artifact_manifest.csv"
with manifest_path.open("w", newline="", encoding="utf-8") as handle:
    writer = csv.DictWriter(handle, fieldnames=["artifact", "exists", "size_bytes"])
    writer.writeheader()
    if filesystem == "ext4":
        artifacts = [
            "raw/client/ext4_smoke/ext4_smoke.meta",
            source_export_path,
            f"raw/recovery/ext4/{alias}/block_safety_before_recovery.log",
            f"raw/recovery/ext4/{alias}/wipefs_probe_before_recovery.log",
            f"raw/recovery/ext4/{alias}/blkid_before_recovery.log",
            f"raw/recovery/ext4/{alias}/ext4_recovery_policy.meta",
            f"raw/recovery/ext4/{alias}/e2fsck_dry_run.log",
            f"raw/recovery/ext4/{alias}/e2fsck_dry_run_timing.meta",
            f"raw/recovery/ext4/{alias}/e2fsck_repair.log",
            f"raw/recovery/ext4/{alias}/e2fsck_repair_timing.meta",
            f"raw/recovery/ext4/{alias}/e2fsck_post_recovery_dry_run.log",
            f"raw/recovery/ext4/{alias}/e2fsck_post_recovery_dry_run_timing.meta",
            f"raw/recovery/ext4/{alias}/cache_prepare_before_mount.log",
            f"raw/recovery/ext4/{alias}/cache_prepare_before_mount.meta",
            f"raw/recovery/ext4/{alias}/mount_timing.meta",
            f"raw/recovery/ext4/{alias}/mount_first_failure_timing.meta",
            f"raw/recovery/ext4/{alias}/mount_options_recovered_ext4.log",
            f"raw/recovery/ext4/{alias}/rocksdb_files_recovered.log",
            f"raw/recovery/ext4/{alias}/rocksdb_open_check.meta",
            f"raw/recovery/ext4/{alias}/ycsb_validation_timing.meta",
            f"raw/recovery/ext4/{alias}/recovery.meta",
            "metrics/recovery_open_attribution.csv",
        ]
    else:
        artifacts = [
            f"raw/client/{blobfs_source_client_dir}/smoke.meta",
            source_export_path,
            f"raw/recovery/blobfs/{alias}/block_safety_before_recovery.log",
            f"raw/recovery/blobfs/{alias}/wipefs_probe_before_recovery.log",
            f"raw/recovery/blobfs/{alias}/blkid_before_recovery.log",
            f"raw/recovery/blobfs/{alias}/setup_bind_recovery.log",
            f"raw/recovery/blobfs/{alias}/setup_status_recovery.log",
            f"raw/recovery/blobfs/{alias}/blobfs_recovery.json",
            f"raw/recovery/blobfs/{alias}/env_spdk_recovery_timing.cc",
            f"raw/recovery/blobfs/{alias}/blobfs_recovery_check.meta",
            f"raw/recovery/blobfs/{alias}/recovery.meta",
            "metrics/recovery_open_attribution.csv",
        ]
    for rel in artifacts:
        path = iter_dir / rel
        writer.writerow({
            "artifact": rel,
            "exists": "yes" if path.exists() else "no",
            "size_bytes": path.stat().st_size if path.exists() else 0,
        })

if recovery_meta.get("status") != "PASS":
    raise SystemExit("recovery meta did not report PASS")
if recovery_meta.get("rocksdb_open_status") != "OK":
    raise SystemExit("rocksdb open check did not report OK")
PY
}

main() {
  nofdb_revision_require_all_configured_test_ips
  nofdb_revision_require_all_configured_data_bdfs
  nofdb_revision_require_nvmf_rdma_transport

  local recovery_host
  local recovery_bdf
  local upper_filesystem
  recovery_host="$(host_for_alias "${RECOVERY_REPLICA_ALIAS}")"
  recovery_bdf="$(nofdb_revision_data_bdf_for_alias "${RECOVERY_REPLICA_ALIAS}")"
  upper_filesystem="$(printf '%s' "${FILESYSTEM}" | tr '[:lower:]' '[:upper:]')"
  nofdb_revision_require_node_data_bdf "R1 recovery replica" "${RECOVERY_REPLICA_ALIAS}" "${recovery_bdf}"

  if [[ "${FILESYSTEM}" == "ext4" ]]; then
    run_source_ext4_smoke

    mkdir -p "${LOCAL_ITER_DIR}/raw/recovery/ext4/${RECOVERY_REPLICA_ALIAS}" \
      "${LOCAL_ITER_DIR}/metrics"

    echo "R1_RECOVERY_BUILD_START filesystem=ext4 alias=${RECOVERY_REPLICA_ALIAS}"
    remote_native_rocksdb_gate "${RECOVERY_REPLICA_ALIAS}" "${recovery_host}"
    echo "R1_RECOVERY_BUILD_PASS filesystem=ext4 alias=${RECOVERY_REPLICA_ALIAS}"

    echo "R1_RECOVERY_START filesystem=ext4 alias=${RECOVERY_REPLICA_ALIAS} bdf=${recovery_bdf}"
    remote_run_ext4_recovery "${RECOVERY_REPLICA_ALIAS}" "${recovery_host}" "${recovery_bdf}"
    echo "R1_RECOVERY_PASS filesystem=ext4 alias=${RECOVERY_REPLICA_ALIAS} bdf=${recovery_bdf}"
  else
    run_source_blobfs_smoke

    mkdir -p "${LOCAL_ITER_DIR}/raw/recovery/blobfs/${RECOVERY_REPLICA_ALIAS}" \
      "${LOCAL_ITER_DIR}/metrics"

    echo "R1_RECOVERY_BUILD_START filesystem=blobfs alias=${RECOVERY_REPLICA_ALIAS}"
    remote_blobfs_recovery_build_gate "${RECOVERY_REPLICA_ALIAS}" "${recovery_host}"
    echo "R1_RECOVERY_BUILD_PASS filesystem=blobfs alias=${RECOVERY_REPLICA_ALIAS}"

    echo "R1_RECOVERY_START filesystem=blobfs alias=${RECOVERY_REPLICA_ALIAS} bdf=${recovery_bdf}"
    remote_run_blobfs_recovery "${RECOVERY_REPLICA_ALIAS}" "${recovery_host}" "${recovery_bdf}"
    echo "R1_RECOVERY_PASS filesystem=blobfs alias=${RECOVERY_REPLICA_ALIAS} bdf=${recovery_bdf}"
  fi

  remote_collect_results "${recovery_host}"
  write_local_summary

  echo "R1_${upper_filesystem}_REPLICA_RECOVERY_PASS iteration=${ITERATION_ID} alias=${RECOVERY_REPLICA_ALIAS}"
  echo "R1_SUMMARY ${LOCAL_ITER_DIR}/metrics/recovery_summary.csv"
}

if is_truthy "${NOFDB_REVISION_RECOVERY_GATE_COLLECT_ONLY:-false}"; then
  recovery_host="$(host_for_alias "${RECOVERY_REPLICA_ALIAS}")"
  remote_collect_results "${recovery_host}"
  write_local_summary
  echo "R1_COLLECT_ONLY_PASS iteration=${ITERATION_ID} filesystem=${FILESYSTEM} alias=${RECOVERY_REPLICA_ALIAS}"
  echo "R1_SUMMARY ${LOCAL_ITER_DIR}/metrics/recovery_summary.csv"
  exit 0
fi

if is_truthy "${NOFDB_REVISION_RECOVERY_GATE_NORMALIZE_ONLY:-false}"; then
  write_local_summary
  echo "R1_NORMALIZE_ONLY_PASS iteration=${ITERATION_ID} filesystem=${FILESYSTEM} alias=${RECOVERY_REPLICA_ALIAS}"
  echo "R1_SUMMARY ${LOCAL_ITER_DIR}/metrics/recovery_summary.csv"
  exit 0
fi

main "$@"

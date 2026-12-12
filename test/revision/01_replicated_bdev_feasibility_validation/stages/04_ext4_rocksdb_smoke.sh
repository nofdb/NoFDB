#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/setup/revision/config.cloudlab"
source "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/lib/shared_nof_targets.sh"

EXPERIMENT_ID="${NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE:-01_replicated_bdev_feasibility_validation}"
ITERATION_ID="${1:-$(date +%Y%m%d)_r42_native_rocksdb_ext4_smoke}"
TRANSPORT="${NOFDB_REVISION_NVMF_TRANSPORT}"
PORT="${NOFDB_REVISION_NVMF_PORT}"
NQN_BASE="nqn.2026-06.io.nofdb.revision.ext4"
TARGET_CPU_MASK="${NOFDB_REVISION_BDEV_GATE_TARGET_CPU_MASK:-0x1}"
TARGET_MEM_MB="${NOFDB_REVISION_BDEV_GATE_TARGET_MEM_MB:-2048}"
CLIENT_SPDK_CPU_MASK="${NOFDB_REVISION_EXT4_CLIENT_SPDK_CPU_MASK:-0x4}"
CLIENT_SPDK_MEM_MB="${NOFDB_REVISION_EXT4_CLIENT_SPDK_MEM_MB:-2048}"
SPDK_IOVA_MODE="${NOFDB_REVISION_SPDK_IOVA_MODE:-va}"
USE_SHARED_NOF_TARGETS="${NOFDB_REVISION_USE_SHARED_NOF_TARGETS:-1}"
SHARED_NOF_TARGET_LOG_ROOT=""
SHARED_NOF_TARGET_COUNT="${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"
SHARED_NOF_SPDK_SHM_ID="${NOFDB_REVISION_SHARED_NOF_SPDK_SHM_ID:-230}"
NBD_DEVICE="${NOFDB_REVISION_EXT4_NBD_DEVICE:-/dev/nbd0}"
MOUNT_POINT="${NOFDB_REVISION_EXT4_MOUNT_POINT:-/mnt/nofdb_revision_ext4}"
ROCKSDB_NUM="${NOFDB_REVISION_ROCKSDB_RECORD_COUNT:-${NOFDB_REVISION_EXT4_ROCKSDB_NUM:-10000}}"
ROCKSDB_VALUE_SIZE="${NOFDB_REVISION_ROCKSDB_VALUE_SIZE:-${NOFDB_REVISION_EXT4_ROCKSDB_VALUE_SIZE:-1000}}"
ROCKSDB_KEY_SIZE="${NOFDB_REVISION_ROCKSDB_KEY_SIZE:-${NOFDB_REVISION_EXT4_ROCKSDB_KEY_SIZE:-24}}"
ROCKSDB_THREADS="${NOFDB_REVISION_ROCKSDB_THREADS:-${NOFDB_REVISION_EXT4_ROCKSDB_THREADS:-1}}"
ROCKSDB_LOAD_SECONDS="${NOFDB_REVISION_ROCKSDB_LOAD_SECONDS:-0}"
ROCKSDB_LOAD_ONLY="${NOFDB_REVISION_ROCKSDB_LOAD_ONLY:-${NOFDB_REVISION_EXT4_LOAD_ONLY:-false}}"
ROCKSDB_SYNC="${NOFDB_REVISION_ROCKSDB_SYNC:-true}"
ROCKSDB_USE_FSYNC="${NOFDB_REVISION_ROCKSDB_USE_FSYNC:-false}"
ROCKSDB_DISABLE_WAL="${NOFDB_REVISION_ROCKSDB_DISABLE_WAL:-false}"
ROCKSDB_CONFIG_PROFILE="${NOFDB_REVISION_ROCKSDB_CONFIG_PROFILE:-}"
ROCKSDB_COMPRESSION_TYPE="${NOFDB_REVISION_ROCKSDB_COMPRESSION_TYPE:-lz4}"
ROCKSDB_MIN_LEVEL_TO_COMPRESS="${NOFDB_REVISION_ROCKSDB_MIN_LEVEL_TO_COMPRESS:-2}"
ROCKSDB_MAX_BACKGROUND_JOBS="${NOFDB_REVISION_ROCKSDB_MAX_BACKGROUND_JOBS:-8}"
ROCKSDB_NUM_LOW_PRI_THREADS="${NOFDB_REVISION_ROCKSDB_NUM_LOW_PRI_THREADS:-8}"
ROCKSDB_NUM_HIGH_PRI_THREADS="${NOFDB_REVISION_ROCKSDB_NUM_HIGH_PRI_THREADS:-1}"
ROCKSDB_NUM_BOTTOM_PRI_THREADS="${NOFDB_REVISION_ROCKSDB_NUM_BOTTOM_PRI_THREADS:-0}"
ROCKSDB_MEMTABLE_MEMORY_BUDGET="${NOFDB_REVISION_ROCKSDB_MEMTABLE_MEMORY_BUDGET:-536870912}"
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
ROCKSDB_COMPACTION_STYLE="${NOFDB_REVISION_ROCKSDB_COMPACTION_STYLE:-0}"
ROCKSDB_USE_DIRECT_READS="${NOFDB_REVISION_ROCKSDB_USE_DIRECT_READS:-true}"
ROCKSDB_USE_DIRECT_IO_FOR_FLUSH_AND_COMPACTION="${NOFDB_REVISION_ROCKSDB_USE_DIRECT_IO_FOR_FLUSH_AND_COMPACTION:-true}"
ROCKSDB_CACHE_SIZE="${NOFDB_REVISION_ROCKSDB_CACHE_SIZE:-8388608}"
ROCKSDB_BLOCK_SIZE="${NOFDB_REVISION_ROCKSDB_BLOCK_SIZE:-4096}"
ROCKSDB_BLOOM_BITS="${NOFDB_REVISION_ROCKSDB_BLOOM_BITS:--1}"
ROCKSDB_ROW_CACHE_SIZE="${NOFDB_REVISION_ROCKSDB_ROW_CACHE_SIZE:-0}"
ROCKSDB_COMPRESSED_CACHE_SIZE="${NOFDB_REVISION_ROCKSDB_COMPRESSED_CACHE_SIZE:--1}"
ROCKSDB_BYTES_PER_SYNC="${NOFDB_REVISION_ROCKSDB_BYTES_PER_SYNC:-0}"
ROCKSDB_WAL_BYTES_PER_SYNC="${NOFDB_REVISION_ROCKSDB_WAL_BYTES_PER_SYNC:-0}"
ROCKSDB_OPEN_FILES="${NOFDB_REVISION_ROCKSDB_OPEN_FILES:--1}"
ROCKSDB_STATS_LEVEL="${NOFDB_REVISION_ROCKSDB_STATS_LEVEL:-1}"
TRACE_ENABLED="${NOFDB_REVISION_EXT4_TRACE:-0}"
TRACE_SAMPLE_RATE="${NOFDB_REVISION_EXT4_TRACE_SAMPLE_RATE:-1}"
TRACE_MAX_EVENTS="${NOFDB_REVISION_EXT4_TRACE_MAX_EVENTS:-200000}"
EXT4_FS_TRACE_ENABLED="${NOFDB_REVISION_EXT4_FS_TRACE:-0}"
EXT4_FS_TRACE_EXPORT_RAW="${NOFDB_REVISION_EXT4_FS_TRACE_EXPORT_RAW:-0}"
EXT4_SYNC_WINDOW_TRACE="${NOFDB_REVISION_EXT4_SYNC_WINDOW_TRACE:-0}"
FORMAL_DATA_TEST="${NOFDB_REVISION_EXT4_FORMAL_DATA_TEST:-NO}"
RECOVERY_PREFILL_MODE="${NOFDB_REVISION_RECOVERY_PREFILL_MODE:-false}"
RECOVERY_PREFILL_COMPACT="${NOFDB_REVISION_RECOVERY_PREFILL_COMPACT:-false}"
SPDK_COMMIT="$(git -C "${REPO_ROOT}/deps/spdk-nofdb" rev-parse HEAD 2>/dev/null || echo unavailable)"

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

if [[ -z "${ROCKSDB_CONFIG_PROFILE}" ]]; then
  if is_truthy "${ROCKSDB_SYNC}" && is_truthy "${ROCKSDB_USE_FSYNC}"; then
    ROCKSDB_CONFIG_PROFILE="historical_sync_fsync_diagnostic_1k_kv"
  elif is_truthy "${ROCKSDB_SYNC}"; then
    ROCKSDB_CONFIG_PROFILE="sync_fdatasync_ycsb_1k_kv"
  else
    ROCKSDB_CONFIG_PROFILE="historical_evaluation03_async_write_1k_kv"
  fi
fi

if ! is_truthy "${ROCKSDB_SYNC}" && ! is_truthy "${RECOVERY_PREFILL_MODE}"; then
  echo "ERROR: revision filesystem/RocksDB baseline forbids ROCKSDB_SYNC=false." >&2
  echo "Use sync=true,use_fsync=false for all ext4 formal/smoke runs." >&2
  exit 2
fi

case "${TRACE_ENABLED}" in
  1|true|TRUE|yes|YES|on|ON)
    TRACE_ENABLED="1"
    TRACE_JSON_BOOL="true"
    ;;
  *)
    TRACE_ENABLED="0"
    TRACE_JSON_BOOL="false"
    ;;
esac

case "${EXT4_FS_TRACE_ENABLED}" in
  1|true|TRUE|yes|YES|on|ON)
    EXT4_FS_TRACE_ENABLED="1"
    ;;
  *)
    EXT4_FS_TRACE_ENABLED="0"
    ;;
esac

case "${EXT4_FS_TRACE_EXPORT_RAW}" in
  1|true|TRUE|yes|YES|on|ON)
    EXT4_FS_TRACE_EXPORT_RAW="1"
    ;;
  *)
    EXT4_FS_TRACE_EXPORT_RAW="0"
    ;;
esac

case "${EXT4_SYNC_WINDOW_TRACE}" in
  1|true|TRUE|yes|YES|on|ON)
    EXT4_SYNC_WINDOW_TRACE="1"
    ;;
  *)
    EXT4_SYNC_WINDOW_TRACE="0"
    ;;
esac

case "${FORMAL_DATA_TEST}" in
  1|true|TRUE|yes|YES|on|ON|formal|FORMAL)
    FORMAL_DATA_TEST="YES"
    ;;
  *)
    FORMAL_DATA_TEST="NO"
    ;;
esac

LOCAL_ITER_DIR="${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"
REMOTE_ITER_DIR="${NOFDB_REVISION_OUTPUT_ROOT}/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"

rm -rf "${LOCAL_ITER_DIR}"
mkdir -p "${LOCAL_ITER_DIR}/raw/build" "${LOCAL_ITER_DIR}/raw/client" "${LOCAL_ITER_DIR}/raw/targets"

nofdb_revision_require_all_configured_test_ips
nofdb_revision_require_all_configured_data_bdfs
nofdb_revision_require_all_configured_internal_rdma_devs
nofdb_revision_require_nvmf_rdma_transport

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

remote_prepare_iteration_dir() {
  local host="$1"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" \
    "rm -rf '${REMOTE_ITER_DIR}' && mkdir -p '${REMOTE_ITER_DIR}/raw/build' '${REMOTE_ITER_DIR}/raw/client' '${REMOTE_ITER_DIR}/raw/targets'"
}

remote_collect_results() {
  local host="$1"
  local remote
  local attempt
  local rc
  remote="$(remote_for_host "${host}")"
  for attempt in 1 2 3; do
    rsync -az \
      --exclude '*/filesystem_trace/trace.log' \
      --exclude '*/filesystem_trace/trace_cat.stderr' \
      "${remote}:${REMOTE_ITER_DIR}/" "${LOCAL_ITER_DIR}/"
    rc="$?"
    if [[ "${rc}" == "0" ]]; then
      return 0
    fi
    echo "WARN: rsync control-plane failure rc=${rc} attempt=${attempt}/3 remote=${remote}" >&2
    sleep "$((attempt * 5))"
  done
  return 0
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
rocksdb_prefill_flush_wal_on_close=${RECOVERY_PREFILL_MODE}
rocksdb_prefill_flush_on_close=${RECOVERY_PREFILL_MODE}
rocksdb_prefill_compact_on_close=${RECOVERY_PREFILL_COMPACT}
load_seconds=${ROCKSDB_LOAD_SECONDS}
load_only=${ROCKSDB_LOAD_ONLY}
skip_load=false
EOF
}

remote_native_rocksdb_gate() {
  local alias="$1"
  local host="$2"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${NOFDB_REVISION_REMOTE_REPO}' \
    '${REMOTE_ITER_DIR}' \
    '${FORMAL_DATA_TEST}'" <<'REMOTE_NATIVE_ROCKSDB'
set -euo pipefail
alias="$1"
remote_repo="$2"
iter_dir="$3"
formal_data_test="$4"
gate_dir="${iter_dir}/raw/build/native_rocksdb_gate"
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
  git build-essential cmake ninja-build libtbb-dev libprotobuf-dev protobuf-compiler \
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

if grep -R "deps/rocksdb-nofdb" "${gate_dir}/cmake_configure.log" \
    "${gate_dir}/cmake_install.log" >/dev/null 2>&1; then
  echo "native RocksDB gate failed: build logs reference deps/rocksdb-nofdb" >&2
  exit 29
fi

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
ldd "${ycsb_bin}" >"${gate_dir}/ycsb_ldd.log" 2>&1 || true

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
  printf 'ycsb_uses_rocksdb_nofdb=%s\n' 'no'
  printf 'rocksdb_with_lz4=%s\n' 'ON'
  printf 'formal_data_test=%s\n' "${formal_data_test}"
} >"${gate_dir}/native_rocksdb_gate.meta"

echo "NATIVE_ROCKSDB_YCSB_GATE_PASS alias=${alias} ycsb=${ycsb_bin}"
REMOTE_NATIVE_ROCKSDB
}

remote_check_spdk_ext4_build() {
  local alias="$1"
  local host="$2"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${SPDK_COMMIT}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_CHECK_SPDK'
set -euo pipefail
alias="$1"
spdk_root="$2"
spdk_commit="$3"
iter_dir="$4"
build_dir="${iter_dir}/raw/build/${alias}_spdk_ext4_gate"
build_marker="${spdk_root}/build/.nofdb_revision_spdk_commit"
mkdir -p "${build_dir}"

replicated_symbol_source() {
  local symbol="$1"
  local path
  for path in \
    "${spdk_root}/build/bin/spdk_tgt" \
    "${spdk_root}/build/lib/libspdk_bdev_replicated.so" \
    "${spdk_root}/build/lib/libspdk_bdev_replicated.a"; do
    if [[ -e "${path}" ]] && grep -a -q "${symbol}" "${path}" 2>/dev/null; then
      printf '%s\n' "${path}"
      return 0
    fi
  done
  return 1
}

has_replicated_symbol() {
  replicated_symbol_source "$1" >/dev/null
}

if [[ ! -d "${spdk_root}" ]]; then
  echo "missing SPDK root ${spdk_root}" >&2
  exit 30
fi
if [[ "$(git -C "${spdk_root}" rev-parse HEAD 2>/dev/null || true)" != "${spdk_commit}" ]]; then
  echo "SPDK root commit mismatch: expected ${spdk_commit}, got $(git -C "${spdk_root}" rev-parse HEAD 2>/dev/null || echo unavailable)" >&2
  exit 31
fi
if [[ -d "${spdk_root}/dpdk/.git" || -f "${spdk_root}/dpdk/meson.build" ]]; then
  :
else
  git -C "${spdk_root}" submodule update --init --recursive --depth 1 \
    >"${build_dir}/spdk_submodules.log" 2>&1 || {
      cat "${build_dir}/spdk_submodules.log" >&2
      exit 32
    }
fi

cd "${spdk_root}"
if [[ ! -x "${spdk_root}/build/bin/spdk_tgt" ]] || \
    [[ ! -x "${spdk_root}/build/examples/nvmf" ]] || \
    [[ "$(cat "${build_marker}" 2>/dev/null || true)" != "${spdk_commit}" ]] || \
    ! has_replicated_symbol 'bdev_replicated_get_monitor'; then
  jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)"
  rm -f "${spdk_root}/build/lib/libspdk_bdev_replicated.a" \
    "${spdk_root}/build/bin/spdk_tgt" \
    "${spdk_root}/build/examples/nvmf"
  {
    make -C module/bdev/replicated -j "${jobs}" all &&
      make -C app/spdk_tgt -j "${jobs}" all &&
      make -C examples/nvmf -j "${jobs}" all
  } >"${build_dir}/make_spdk_tgt.log" 2>&1 || {
    {
      for dir in dpdkbuild ipsecbuild isalbuild isalcryptobuild vfiouserbuild xnvmebuild lib module; do
        if [[ -f "${spdk_root}/${dir}/Makefile" ]]; then
          make -C "${dir}" -j "${jobs}" all
        fi
      done
      make -C app/spdk_tgt -j "${jobs}" all
      make -C examples/nvmf -j "${jobs}" all
    } >>"${build_dir}/make_spdk_tgt.log" 2>&1 || {
      tail -n 200 "${build_dir}/make_spdk_tgt.log" >&2 || true
      exit 33
    }
  }
  printf '%s\n' "${spdk_commit}" >"${build_marker}"
fi

test -x "${spdk_root}/build/bin/spdk_tgt"
test -x "${spdk_root}/build/examples/nvmf"
grep -q '^CONFIG_RDMA?=y' "${spdk_root}/mk/config.mk"
for symbol in \
  bdev_replicated_create \
  bdev_replicated_get_monitor \
  bdev_replicated_reset_monitor \
  bdev_replicated_get_trace \
  bdev_replicated_reset_trace; do
  has_replicated_symbol "${symbol}" || {
    echo "missing replicated bdev RPC symbol ${symbol} in spdk_tgt/shared/static outputs" >&2
    exit 34
  }
done

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'spdk_root=%s\n' "${spdk_root}"
  printf 'spdk_expected_commit=%s\n' "${spdk_commit}"
  printf 'spdk_source_commit=%s\n' "$(git -C "${spdk_root}" rev-parse HEAD)"
  printf 'spdk_build_marker=%s\n' "$(cat "${build_marker}" 2>/dev/null || echo missing)"
  printf 'spdk_tgt=%s\n' "${spdk_root}/build/bin/spdk_tgt"
  printf 'nvmf_example=%s\n' "${spdk_root}/build/examples/nvmf"
  printf 'spdk_tgt_has_bdev_replicated_create=%s\n' 'yes'
  printf 'spdk_tgt_has_bdev_replicated_monitor=%s\n' 'yes'
  printf 'spdk_tgt_has_bdev_replicated_trace=%s\n' 'yes'
  printf 'replicated_rpc_symbol_source_create=%s\n' "$(replicated_symbol_source bdev_replicated_create)"
  printf 'replicated_rpc_symbol_source_get_monitor=%s\n' "$(replicated_symbol_source bdev_replicated_get_monitor)"
  printf 'replicated_rpc_symbol_source_get_trace=%s\n' "$(replicated_symbol_source bdev_replicated_get_trace)"
  grep '^CONFIG_FIO\|^CONFIG_RDMA' "${spdk_root}/mk/config.mk" 2>/dev/null || true
} >"${build_dir}/spdk_ext4_gate.meta"

echo "SPDK_EXT4_GATE_PASS alias=${alias}"
REMOTE_CHECK_SPDK
}

remote_preflight_rdma_device() {
  local alias="$1"
  local host="$2"
  local ip="$3"
  local netdev
  local rdma_bdf
  local remote
  netdev="$(nofdb_revision_internal_netdev_for_alias "${alias}")"
  rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${alias}")"
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${ip}' \
    '${netdev}' \
    '${rdma_bdf}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_PREFLIGHT_RDMA'
set -euo pipefail
alias="$1"
ip="$2"
netdev="$3"
rdma_bdf="$4"
iter_dir="$5"
preflight_dir="${iter_dir}/raw/targets/${alias}_rdma_preflight"
mkdir -p "${preflight_dir}"
rdma_dev=""
rdma_link_status=0
rdma_dev_netdevs=""
ibv_devinfo_available=0

ip -br addr >"${preflight_dir}/ip_addr.log"
rdma link show >"${preflight_dir}/rdma_link.log" 2>&1 || rdma_link_status="$?"
if command -v ibv_devinfo >/dev/null 2>&1; then
  ibv_devinfo_available=1
  ibv_devinfo -l >"${preflight_dir}/ibv_devinfo.log" 2>&1 || true
else
  printf 'ibv_devinfo command missing; falling back to sysfs and rdma link validation\n' \
    >"${preflight_dir}/ibv_devinfo.log"
fi
for ib_path in /sys/class/infiniband/*; do
  [[ -e "${ib_path}" ]] || continue
  if [[ "$(basename "$(readlink -f "${ib_path}/device")")" == "${rdma_bdf}" ]]; then
    rdma_dev="$(basename "${ib_path}")"
    rdma_dev_netdevs="$(ls "${ib_path}/device/net" 2>/dev/null | tr '\n' ' ' || true)"
    break
  fi
done
if [[ -n "${rdma_dev}" ]]; then
  if [[ "${ibv_devinfo_available}" == "1" ]]; then
    ibv_devinfo -d "${rdma_dev}" >"${preflight_dir}/ibv_devinfo_${rdma_dev}.log" 2>&1 || true
  else
    {
      printf 'ibv_devinfo command missing\n'
      for state_path in /sys/class/infiniband/"${rdma_dev}"/ports/*/state; do
        [[ -e "${state_path}" ]] || continue
        printf '%s: ' "${state_path}"
        cat "${state_path}" || true
      done
      for phys_path in /sys/class/infiniband/"${rdma_dev}"/ports/*/phys_state; do
        [[ -e "${phys_path}" ]] || continue
        printf '%s: ' "${phys_path}"
        cat "${phys_path}" || true
      done
    } >"${preflight_dir}/ibv_devinfo_${rdma_dev}.log"
  fi
fi
sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault' | tail -n 80 \
  >"${preflight_dir}/dmesg_rdma_tail_before.log" 2>&1 || true

if ! ip -o -4 addr show dev "${netdev}" | grep -Fq "${ip}/"; then
  cat "${preflight_dir}/ip_addr.log" >&2
  exit 40
fi
if [[ -z "${rdma_dev}" ]]; then
  cat "${preflight_dir}/ibv_devinfo.log" >&2 || true
  exit 41
fi
if ! printf '%s\n' "${rdma_dev_netdevs}" | tr ' ' '\n' | grep -Fxq "${netdev}"; then
  printf 'RDMA device %s at %s is not bound to netdev %s; netdevs=%s\n' \
    "${rdma_dev}" "${rdma_bdf}" "${netdev}" "${rdma_dev_netdevs}" >&2
  exit 42
fi
if [[ "${ibv_devinfo_available}" == "1" ]]; then
  if ! grep -Eq 'state:[[:space:]]+PORT_ACTIVE' "${preflight_dir}/ibv_devinfo_${rdma_dev}.log"; then
    cat "${preflight_dir}/ibv_devinfo_${rdma_dev}.log" >&2 || true
    exit 43
  fi
else
  if ! grep -Eq 'ACTIVE|LinkUp' "${preflight_dir}/ibv_devinfo_${rdma_dev}.log"; then
    cat "${preflight_dir}/ibv_devinfo_${rdma_dev}.log" >&2 || true
    exit 43
  fi
fi
if [[ "${rdma_link_status}" == "0" ]] && grep -Fq "link ${rdma_dev}/" "${preflight_dir}/rdma_link.log"; then
  if ! grep -F "link ${rdma_dev}/" "${preflight_dir}/rdma_link.log" | grep -Fq "state ACTIVE"; then
    cat "${preflight_dir}/rdma_link.log" >&2
    exit 44
  fi
  if ! grep -F "link ${rdma_dev}/" "${preflight_dir}/rdma_link.log" | grep -Fq "netdev ${netdev}"; then
    cat "${preflight_dir}/rdma_link.log" >&2
    exit 45
  fi
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'internal_ip=%s\n' "${ip}"
  printf 'internal_netdev=%s\n' "${netdev}"
  printf 'internal_rdma_dev=%s\n' "${rdma_dev}"
  printf 'internal_rdma_bdf=%s\n' "${rdma_bdf}"
  printf 'internal_rdma_dev_netdevs=%s\n' "${rdma_dev_netdevs}"
  printf 'ibv_devinfo_available=%s\n' "${ibv_devinfo_available}"
  printf 'rdma_link_status=%s\n' "${rdma_link_status}"
  printf 'rdma_validation=%s\n' 'bdf_sysfs_netdev_and_ibv_devinfo_or_sysfs_port_state'
  printf 'spdk_rdma_allowed_devices=%s\n' "${rdma_dev}"
  printf 'spdk_rdma_bdf_reference=%s\n' "${rdma_bdf}"
} >"${preflight_dir}/rdma_preflight.meta"

echo "RDMA_PREFLIGHT_PASS alias=${alias} ip=${ip} netdev=${netdev} rdma_dev=${rdma_dev} rdma_bdf=${rdma_bdf}"
REMOTE_PREFLIGHT_RDMA
}

remote_prepare_data_bdf_for_spdk() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local lane="$4"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${lane}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${NOFDB_REVISION_SPDK_HUGEMEM_MB}' \
    '${FORMAL_DATA_TEST}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_PREP_BDF'
set -euo pipefail
alias="$1"
data_bdf="$2"
lane="$3"
spdk_root="$4"
hugemem_mb="$5"
formal_data_test="$6"
iter_dir="$7"
prep_dir="${iter_dir}/raw/targets/${alias}_${lane}"
mkdir -p "${prep_dir}"

cd "${spdk_root}"
data_block=""
for block_path in /sys/block/nvme*n1; do
  [[ -e "${block_path}" ]] || continue
  if [[ "$(basename "$(readlink -f "${block_path}/device/device")")" == "${data_bdf}" ]]; then
    data_block="/dev/$(basename "${block_path}")"
    break
  fi
done
if [[ -n "${data_block}" ]]; then
  root_source="$(findmnt -n -o SOURCE / 2>/dev/null || true)"
  root_parent="$(lsblk -no PKNAME "${root_source}" 2>/dev/null | head -n 1 || true)"
  if [[ "${root_source}" == "${data_block}"* || ( -n "${root_parent}" && "/dev/${root_parent}" == "${data_block}" ) ]]; then
    echo "refusing to wipe root/system disk candidate ${data_block} for ${data_bdf}" >&2
    exit 50
  fi
  if lsblk -nr -o MOUNTPOINT "${data_block}" | grep -q '[^[:space:]]'; then
    lsblk -o NAME,TYPE,FSTYPE,MOUNTPOINT "${data_block}" >&2 || true
    echo "refusing to wipe mounted data disk candidate ${data_block} for ${data_bdf}" >&2
    exit 51
  fi
  {
    printf 'data_bdf=%s\n' "${data_bdf}"
    printf 'data_block=%s\n' "${data_block}"
    printf 'root_source=%s\n' "${root_source}"
    lsblk -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINT "${data_block}" || true
  } >"${prep_dir}/block_safety_before_wipe.log"
  sudo wipefs -a "${data_block}" >"${prep_dir}/wipefs_before_bind.log" 2>&1 || {
    cat "${prep_dir}/wipefs_before_bind.log" >&2 || true
    exit 52
  }
fi
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${prep_dir}/setup_reset_before.log" 2>&1 || true
sleep 2

if ! lspci -D -s "${data_bdf}" >"${prep_dir}/lspci.log" 2>&1; then
  cat "${prep_dir}/lspci.log" >&2
  exit 50
fi

root_sources="$(for p in / /users /users/cooliang /users/cooliang/setups; do findmnt -n -o SOURCE -T "$p" 2>/dev/null || true; done | sort -u)"
swap_sources="$(swapon --noheadings --raw --show=NAME 2>/dev/null || true)"
target_devices=""
for ns_path in /sys/bus/pci/devices/"${data_bdf}"/nvme/nvme*/nvme*n1; do
  [[ -e "${ns_path}" ]] || continue
  dev="$(basename "${ns_path}")"
  target_devices="${target_devices}${target_devices:+;} /dev/${dev}"
  if printf '%s\n' "${root_sources}" | grep -Eq "^/dev/${dev}([p0-9]|$)"; then
    echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=root_or_user_device dev=/dev/${dev}" >&2
    exit 51
  fi
  if printf '%s\n' "${swap_sources}" | grep -Eq "^/dev/${dev}([p0-9]|$)"; then
    echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=swap_device dev=/dev/${dev}" >&2
    exit 51
  fi
  if lsblk -nrpo MOUNTPOINT "/dev/${dev}" 2>/dev/null | awk 'NF {bad=1} END {exit bad?0:1}'; then
    echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=mounted_device dev=/dev/${dev}" >&2
    lsblk "/dev/${dev}" >&2 || true
    exit 51
  fi
done
if [[ -z "${target_devices}" ]]; then
  echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=no_kernel_nvme_device_after_reset" >&2
  exit 51
fi

pages=$((hugemem_mb / 2))
sudo env CLEAR_HUGE=yes HUGE_EVEN_ALLOC=yes HUGEMEM="${hugemem_mb}" PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME \
  "${spdk_root}/scripts/setup.sh" >"${prep_dir}/setup_bind.log" 2>&1
{
  awk '/HugePages_Total|HugePages_Free|HugePages_Rsvd/ {print}' /proc/meminfo
  grep . /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages 2>/dev/null || true
} >"${prep_dir}/hugepages_setup.log"
actual_pages="$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
if [[ "${actual_pages}" != "${pages}" ]]; then
  cat "${prep_dir}/hugepages_setup.log" >&2
  echo "hugepage normalization failed on ${alias}: expected ${pages}, got ${actual_pages}" >&2
  exit 53
fi
sudo "${spdk_root}/scripts/setup.sh" status >"${prep_dir}/setup_status.log" 2>&1 || true
if ! grep -F "${data_bdf}" "${prep_dir}/setup_status.log" | grep -Eq 'vfio-pci|uio_pci_generic'; then
  cat "${prep_dir}/setup_status.log" >&2
  echo "SPDK did not bind expected BDF ${data_bdf}" >&2
  exit 52
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'lane=%s\n' "${lane}"
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'target_devices=%s\n' "${target_devices}"
  printf 'hugepages_total=%s\n' "$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
  printf 'formal_data_test=%s\n' "${formal_data_test}"
} >"${prep_dir}/bdf_prepare.meta"

echo "BDF_READY alias=${alias} lane=${lane} bdf=${data_bdf}"
REMOTE_PREP_BDF
}

remote_reset_data_bdf_to_kernel() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local lane="$4"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${lane}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_RESET_BDF'
set -euo pipefail
alias="$1"
data_bdf="$2"
lane="$3"
spdk_root="$4"
iter_dir="$5"
reset_dir="${iter_dir}/raw/targets/${alias}_${lane}"
mkdir -p "${reset_dir}"
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${reset_dir}/setup_reset_after.log" 2>&1 || true
sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault' | tail -n 80 \
  >"${reset_dir}/dmesg_rdma_tail_after.log" 2>&1 || true
echo "BDF_RESET alias=${alias} lane=${lane} bdf=${data_bdf}"
REMOTE_RESET_BDF
}

remote_start_nvmf_target() {
  local alias="$1"
  local host="$2"
  local ip="$3"
  local data_bdf="$4"
  local idx="$5"
  local nqn="${NQN_BASE}:${alias}"
  local rdma_bdf
  local remote
  rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${alias}")"
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${ip}' \
    '${data_bdf}' \
    '${idx}' \
    '${nqn}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${TARGET_MEM_MB}' \
    '${TRANSPORT}' \
    '${PORT}' \
    '${TARGET_CPU_MASK}' \
    '${rdma_bdf}' \
    '${SPDK_IOVA_MODE}' \
    '${FORMAL_DATA_TEST}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_START_TARGET'
set -euo pipefail
alias="$1"
target_ip="$2"
data_bdf="$3"
idx="$4"
nqn="$5"
spdk_root="$6"
target_mem_mb="$7"
transport="$8"
port="$9"
cpu_mask="${10}"
rdma_bdf="${11}"
spdk_iova_mode="${12}"
formal_data_test="${13}"
iter_dir="${14}"
sock="/var/tmp/nofdb_revision_${alias}_ext4_nvmf.sock"
target_dir="${iter_dir}/raw/targets/${alias}_nvmf"
target_perf_dir="${target_dir}/performance_breakdown"
mkdir -p "${target_dir}"
mkdir -p "${target_perf_dir}"
rdma_dev="$(basename "$(find "/sys/bus/pci/devices/${rdma_bdf}/infiniband" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1)" 2>/dev/null || true)"
if [[ -z "${rdma_dev}" ]]; then
  echo "ERROR: unable to resolve RDMA device for bdf=${rdma_bdf}" >&2
  exit 59
fi

cd "${spdk_root}"
cleanup_kernel_nvmf_state() {
  sudo timeout 15 nvme disconnect-all >/dev/null 2>&1 || true
  if [[ -d /sys/kernel/config/nvmet ]]; then
    sudo find /sys/kernel/config/nvmet/ports -mindepth 2 -maxdepth 2 -path '*/subsystems/*' -type l -delete \
      >/dev/null 2>&1 || true
    local ns
    for ns in /sys/kernel/config/nvmet/subsystems/*/namespaces/*; do
      [[ -d "${ns}" ]] || continue
      echo 0 | sudo tee "${ns}/enable" >/dev/null 2>&1 || true
      sudo rmdir "${ns}" >/dev/null 2>&1 || true
    done
    sudo find /sys/kernel/config/nvmet/ports -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
    sudo find /sys/kernel/config/nvmet/subsystems -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
  fi
  sudo modprobe -r nvmet_rdma nvmet_tcp nvmet nvme_rdma nvme_tcp >/dev/null 2>&1 || true
}
cleanup_kernel_nvmf_state
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT >/dev/null 2>&1 || true
sudo pkill -f "${spdk_root}/build/bin/spdk_tgt.*${sock}" >/dev/null 2>&1 || true
sudo pkill -f "${spdk_root}/build/examples/nvmf.*${sock}" >/dev/null 2>&1 || true
sleep 1

sudo prlimit --memlock=unlimited:unlimited --nofile=1048576:1048576 -- \
  env NOFDB_SPDK_IOVA_MODE="${spdk_iova_mode}" SPDK_RDMA_ALLOWED_DEVICES="${rdma_dev}" \
  LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
  "${spdk_root}/build/bin/spdk_tgt" -m "${cpu_mask}" -s "${target_mem_mb}" -r "${sock}" \
  --iova-mode "${spdk_iova_mode}" \
  < /dev/null >"${target_dir}/nvmf_tgt.log" 2>&1 &
pid=$!
echo "${pid}" >"${target_dir}/nvmf_tgt.pid"

rpc_ready="0"
for _ in $(seq 1 30); do
  if sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" framework_get_subsystems \
      >"${target_dir}/rpc_ready.log" 2>&1; then
    rpc_ready="1"
    break
  fi
  sleep 1
done
if [[ "${rpc_ready}" != "1" ]]; then
  cat "${target_dir}/nvmf_tgt.log" >&2 || true
  cat "${target_dir}/rpc_ready.log" >&2 || true
  exit 60
fi

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_transport -t "${transport}" \
  -u 8192 -n 1024 >"${target_dir}/create_transport.log" 2>&1
nvme_ctlr="$(sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_nvme_attach_controller \
  -b "Ext4NvmeTarget${idx}" -t PCIe -a "${data_bdf}" 2>&1 | tee "${target_dir}/attach_controller.log" | tail -n 1)"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_subsystem "${nqn}" \
  -a -s "EXT4${idx}00000000001" -d "NoFDB Revision Ext4 ${alias}" >"${target_dir}/create_subsystem.log" 2>&1
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_subsystem_add_ns "${nqn}" "${nvme_ctlr}" \
  >"${target_dir}/add_ns.log" 2>&1
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_subsystem_add_listener "${nqn}" \
  -t "${transport}" -a "${target_ip}" -s "${port}" >"${target_dir}/add_listener.log" 2>&1
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_get_subsystems \
  >"${target_dir}/subsystems.json" 2>&1

netdev=""
for net_path in /sys/class/net/*; do
  [[ -e "${net_path}/device" ]] || continue
  if [[ "$(basename "$(readlink -f "${net_path}/device")")" == "${rdma_bdf}" ]]; then
    netdev="$(basename "${net_path}")"
    break
  fi
done
if [[ -n "${netdev}" ]]; then
  {
    printf 'netdev=%s\n' "${netdev}"
    for stat in rx_bytes tx_bytes rx_packets tx_packets rx_errors tx_errors; do
      printf '%s=%s\n' "${stat}" "$(cat "/sys/class/net/${netdev}/statistics/${stat}" 2>/dev/null || echo unavailable)"
    done
  } >"${target_perf_dir}/target_netdev_stats_before.log"
else
  echo "unable to resolve target internal netdev for rdma_bdf=${rdma_bdf}" \
    >"${target_perf_dir}/target_netdev_stats_before.log"
fi
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_reset_iostat -b "${nvme_ctlr}" -m all \
  >"${target_perf_dir}/target_bdev_reset_iostat.log" 2>&1 || true
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_enable_histogram "${nvme_ctlr}" \
  >"${target_perf_dir}/target_bdev_enable_histogram.log" 2>&1 || true
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_iostat -b "${nvme_ctlr}" \
  >"${target_perf_dir}/target_bdev_iostat_before.json" 2>&1 || true
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_get_stats \
  >"${target_perf_dir}/nvmf_stats_before.json" 2>&1 || true

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'target_ip=%s\n' "${target_ip}"
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'transport=%s\n' "${transport}"
  printf 'port=%s\n' "${port}"
  printf 'nqn=%s\n' "${nqn}"
  printf 'nvme_ctlr=%s\n' "${nvme_ctlr}"
  printf 'pid=%s\n' "${pid}"
  printf 'target_app=%s\n' "${spdk_root}/build/bin/spdk_tgt"
  printf 'target_mem_mb=%s\n' "${target_mem_mb}"
  printf 'target_cpu_mask=%s\n' "${cpu_mask}"
  printf 'spdk_iova_mode=%s\n' "${spdk_iova_mode}"
  printf 'spdk_rdma_allowed_devices=%s\n' "${rdma_dev}"
  printf 'spdk_rdma_bdf_reference=%s\n' "${rdma_bdf}"
  printf 'target_breakdown_dir=%s\n' "${target_perf_dir}"
  printf 'target_netdev=%s\n' "${netdev:-unresolved}"
  printf 'formal_data_test=%s\n' "${formal_data_test}"
} >"${target_dir}/target.meta"

echo "TARGET_READY alias=${alias} ip=${target_ip} nqn=${nqn} bdev=${nvme_ctlr} data_bdf=${data_bdf}"
REMOTE_START_TARGET
}

remote_stop_nvmf_target() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_STOP_TARGET'
set -euo pipefail
alias="$1"
data_bdf="$2"
spdk_root="$3"
iter_dir="$4"
sock="/var/tmp/nofdb_revision_${alias}_ext4_nvmf.sock"
target_dir="${iter_dir}/raw/targets/${alias}_nvmf"
mkdir -p "${target_dir}"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT \
  >"${target_dir}/stop_rpc.log" 2>&1 || true
sudo pkill -f "${spdk_root}/build/bin/spdk_tgt.*${sock}" >/dev/null 2>&1 || true
sudo pkill -f "${spdk_root}/build/examples/nvmf.*${sock}" >/dev/null 2>&1 || true
sleep 2
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${target_dir}/setup_reset_after.log" 2>&1 || true
sudo timeout 15 nvme disconnect-all >/dev/null 2>&1 || true
sudo modprobe -r nvmet_rdma nvmet_tcp nvmet nvme_rdma nvme_tcp >/dev/null 2>&1 || true
sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault' | tail -n 80 \
  >"${target_dir}/dmesg_rdma_tail_after_stop.log" 2>&1 || true
echo "TARGET_STOPPED alias=${alias} data_bdf=${data_bdf}"
REMOTE_STOP_TARGET
}

remote_reset_target_breakdown_metrics() {
  local alias="$1"
  local host="$2"
  local workload="$3"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}' \
    '${workload}'" <<'REMOTE_RESET_TARGET_BREAKDOWN'
set -euo pipefail
alias="$1"
spdk_root="$2"
iter_dir="$3"
workload="$4"
sock="/var/tmp/nofdb_revision_${alias}_ext4_nvmf.sock"
target_dir="${iter_dir}/raw/targets/${alias}_nvmf"
target_perf_dir="${target_dir}/performance_breakdown/workloads/${workload}"
mkdir -p "${target_perf_dir}"

nvme_ctlr="$(awk -F= '/^nvme_ctlr=/ {print $2}' "${target_dir}/target.meta" 2>/dev/null || true)"
netdev="$(awk -F= '/^target_netdev=/ {print $2}' "${target_dir}/target.meta" 2>/dev/null || true)"
if [[ -z "${nvme_ctlr}" ]]; then
  echo "missing nvme_ctlr in ${target_dir}/target.meta" >&2
  exit 91
fi

if [[ -n "${netdev}" && "${netdev}" != "unresolved" && -d "/sys/class/net/${netdev}" ]]; then
  {
    printf 'netdev=%s\n' "${netdev}"
    for stat in rx_bytes tx_bytes rx_packets tx_packets rx_errors tx_errors; do
      printf '%s=%s\n' "${stat}" "$(cat "/sys/class/net/${netdev}/statistics/${stat}" 2>/dev/null || echo unavailable)"
    done
    printf 'collector_semantics=%s\n' 'sysfs_netdev_counter_not_reliable_for_rdma_traffic'
  } >"${target_perf_dir}/target_netdev_stats_before.log"
else
  echo "target netdev unavailable: ${netdev:-missing}" \
    >"${target_perf_dir}/target_netdev_stats_before.log"
fi
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_reset_iostat -b "${nvme_ctlr}" -m all \
  >"${target_perf_dir}/target_bdev_reset_iostat.log" 2>&1 || true
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_enable_histogram "${nvme_ctlr}" \
  >"${target_perf_dir}/target_bdev_enable_histogram.log" 2>&1 || true
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_iostat -b "${nvme_ctlr}" \
  >"${target_perf_dir}/target_bdev_iostat_before.json" 2>&1 || true
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_get_stats \
  >"${target_perf_dir}/nvmf_stats_before.json" 2>&1 || true
{
  printf 'workload=%s\n' "${workload}"
  printf 'collection_window=%s\n' 'workload_only_after_ext4_mount_before_cleanup_sync'
  printf 'nvme_ctlr=%s\n' "${nvme_ctlr}"
  printf 'target_netdev=%s\n' "${netdev:-unresolved}"
  printf 'netdev_counter_policy=%s\n' 'annotation_only_not_rdma_traffic_evidence'
} >"${target_perf_dir}/window.meta"

echo "TARGET_BREAKDOWN_RESET alias=${alias} workload=${workload} bdev=${nvme_ctlr}"
REMOTE_RESET_TARGET_BREAKDOWN
}

remote_collect_target_breakdown_metrics() {
  local alias="$1"
  local host="$2"
  local workload="${3:-}"
  local remote
  local attempt
  local rc
  remote="$(remote_for_host "${host}")"
  for attempt in 1 2 3; do
    rc=0
    remote_ssh "${remote}" "bash -s -- \
      '${alias}' \
      '${NOFDB_REVISION_SPDK_ROOT}' \
      '${REMOTE_ITER_DIR}' \
      '${workload}'" <<'REMOTE_COLLECT_TARGET_BREAKDOWN' || rc="$?"
set -euo pipefail
alias="$1"
spdk_root="$2"
iter_dir="$3"
workload="$4"
sock="/var/tmp/nofdb_revision_${alias}_ext4_nvmf.sock"
target_dir="${iter_dir}/raw/targets/${alias}_nvmf"
target_perf_dir="${target_dir}/performance_breakdown"
if [[ -n "${workload}" ]]; then
  target_perf_dir="${target_perf_dir}/workloads/${workload}"
fi
mkdir -p "${target_perf_dir}"

nvme_ctlr="$(awk -F= '/^nvme_ctlr=/ {print $2}' "${target_dir}/target.meta" 2>/dev/null || true)"
netdev="$(awk -F= '/^target_netdev=/ {print $2}' "${target_dir}/target.meta" 2>/dev/null || true)"
if [[ -z "${nvme_ctlr}" ]]; then
  echo "missing nvme_ctlr in ${target_dir}/target.meta" >&2
  exit 90
fi

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_iostat -b "${nvme_ctlr}" \
  >"${target_perf_dir}/target_bdev_iostat_after.json" 2>&1
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_histogram "${nvme_ctlr}" \
  >"${target_perf_dir}/target_bdev_histogram_after.json" 2>&1 || true
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_get_stats \
  >"${target_perf_dir}/nvmf_stats_after.json" 2>&1 || true
if [[ -n "${netdev}" && "${netdev}" != "unresolved" && -d "/sys/class/net/${netdev}" ]]; then
  {
    printf 'netdev=%s\n' "${netdev}"
    for stat in rx_bytes tx_bytes rx_packets tx_packets rx_errors tx_errors; do
      printf '%s=%s\n' "${stat}" "$(cat "/sys/class/net/${netdev}/statistics/${stat}" 2>/dev/null || echo unavailable)"
    done
    printf 'collector_semantics=%s\n' 'sysfs_netdev_counter_not_reliable_for_rdma_traffic'
  } >"${target_perf_dir}/target_netdev_stats_after.log"
else
  echo "target netdev unavailable: ${netdev:-missing}" \
    >"${target_perf_dir}/target_netdev_stats_after.log"
fi

echo "TARGET_BREAKDOWN_COLLECTED alias=${alias} workload=${workload:-legacy} bdev=${nvme_ctlr}"
REMOTE_COLLECT_TARGET_BREAKDOWN
    if [[ "${rc}" == "0" ]]; then
      return 0
    fi
    if [[ "${rc}" != "255" || "${attempt}" == "3" ]]; then
      return "${rc}"
    fi
    echo "TARGET_BREAKDOWN_RETRY alias=${alias} attempt=${attempt} rc=${rc}" >&2
    sleep "$((attempt * 5))"
  done
}

build_client_bdev_config() {
  local client_ip="$1"
  local target_idx
  local controller_name
  local target_ip
  local nqn
  local host_svcid
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
    local local_idx
    local_idx="$(revision_primary_baseline_index)"
    revision_build_shared_replicated_bdev_json \
      "Ext4" \
      "${client_ip}" \
      "${local_idx}" \
      "${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}" \
      "${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}" \
      "${TRACE_JSON_BOOL}" \
      "${TRACE_SAMPLE_RATE}" \
      "${TRACE_MAX_EVENTS}"
    return 0
  fi
  cat <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
JSON
  for target_idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    controller_name="Ext4RepNvmf$((target_idx + 1))"
    target_alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$target_idx]}"
    target_ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$target_idx]}"
    target_bdf="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_DATA_BDFS[$target_idx]}"
    nqn="${NQN_BASE}:${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$target_idx]}"
    host_svcid="$((NOFDB_REVISION_NVMF_HOST_PORT_BASE + 20 + target_idx + 1))"
    if [[ "${target_alias}" == "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" ]]; then
      cat <<JSON
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "PCIe",
            "traddr": "${target_bdf}"
          }
        },
JSON
      continue
    fi
    cat <<JSON
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "${TRANSPORT}",
            "adrfam": "IPv4",
            "traddr": "${target_ip}",
            "trsvcid": "${PORT}",
            "subnqn": "${nqn}",
            "hostaddr": "${client_ip}",
            "hostsvcid": "${host_svcid}"
          }
        },
JSON
  done
  cat <<JSON
        {
          "method": "bdev_replicated_create",
          "params": {
            "name": "ReplicatedBdev0",
            "base_bdevs": ["Ext4RepNvmf1n1", "Ext4RepNvmf2n1", "Ext4RepNvmf3n1"],
            "preferred_read_replica": "Ext4RepNvmf1n1",
            "enable_metrics": true,
            "enable_attribution_monitor": true,
            "collect_latency": true,
            "enable_trace": ${TRACE_JSON_BOOL},
            "trace_sample_rate": ${TRACE_SAMPLE_RATE},
            "trace_max_events": ${TRACE_MAX_EVENTS}
          }
        }
      ]
    }
  ]
}
JSON
}

remote_run_client_ext4_smoke() {
  local alias="$1"
  local host="$2"
  local client_ip="$3"
  local rdma_bdf
  local config_json_b64
  local rocksdb_common_flags_b64
  local shared_mode
  local shared_local_idx
  local shared_bdevs_csv
  local remote
  rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${alias}")"
  config_json_b64="$(build_client_bdev_config "${client_ip}" | base64 | tr -d '\n')"
  rocksdb_common_flags_b64="$(build_rocksdb_common_flags | base64 | tr -d '\n')"
  shared_mode="0"
  shared_local_idx="0"
  shared_bdevs_csv="ReplicatedBdev0,Ext4RepNvmf1n1,Ext4RepNvmf2n1,Ext4RepNvmf3n1"
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
    shared_mode="1"
    shared_local_idx="$(revision_primary_baseline_index)"
    shared_bdevs_csv="$(revision_shared_bdev_names_csv "Ext4" "${shared_local_idx}" \
      "${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}" \
      "${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}")"
  fi
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${client_ip}' \
    '${rdma_bdf}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${CLIENT_SPDK_CPU_MASK}' \
    '${CLIENT_SPDK_MEM_MB}' \
    '${NBD_DEVICE}' \
    '${MOUNT_POINT}' \
    '${ROCKSDB_NUM}' \
    '${ROCKSDB_VALUE_SIZE}' \
    '${ROCKSDB_KEY_SIZE}' \
    '${ROCKSDB_THREADS}' \
    '${REMOTE_ITER_DIR}' \
    '${config_json_b64}' \
    '${rocksdb_common_flags_b64}' \
    '${ROCKSDB_MEMTABLE_MEMORY_BUDGET}' \
	    '${TRACE_ENABLED}' \
	    '${TRACE_SAMPLE_RATE}' \
	    '${TRACE_MAX_EVENTS}' \
	    '${EXT4_FS_TRACE_ENABLED}' \
	    '${EXT4_FS_TRACE_EXPORT_RAW}' \
	    '${FORMAL_DATA_TEST}' \
	    '${ROCKSDB_CONFIG_PROFILE}' \
	    '${RECOVERY_PREFILL_MODE}' \
	    '${RECOVERY_PREFILL_COMPACT}' \
	    '${ROCKSDB_LOAD_SECONDS}' \
	    '${ROCKSDB_LOAD_ONLY}' \
	    '${SPDK_IOVA_MODE}' \
	    '${EXT4_SYNC_WINDOW_TRACE}' \
	    '${shared_mode}' \
	    '${shared_local_idx}' \
	    '${SHARED_NOF_SPDK_SHM_ID}' \
	    '${shared_bdevs_csv}'" <<'REMOTE_CLIENT_EXT4'
set -euo pipefail
alias="$1"
client_ip="$2"
rdma_bdf="$3"
spdk_root="$4"
client_cpu_mask="$5"
client_mem_mb="$6"
nbd_device="$7"
mount_point="$8"
rocksdb_num="$9"
rocksdb_value_size="${10}"
rocksdb_key_size="${11}"
rocksdb_threads="${12}"
iter_dir="${13}"
config_json_b64="${14}"
rocksdb_common_flags_b64="${15}"
rocksdb_memtable_memory_budget="${16}"
trace_enabled="${17}"
	trace_sample_rate="${18}"
	trace_max_events="${19}"
	ext4_fs_trace_enabled="${20}"
	ext4_fs_trace_export_raw="${21}"
	formal_data_test="${22}"
	rocksdb_config_profile="${23}"
	recovery_prefill_mode="${24}"
recovery_prefill_compact="${25}"
rocksdb_load_seconds="${26}"
rocksdb_load_only="${27}"
spdk_iova_mode="${28}"
ext4_sync_window_trace="${29}"
use_shared_nof_targets="${30}"
shared_local_idx="${31}"
shared_nof_shm_id="${32}"
client_bdevs_csv="${33}"

client_dir="${iter_dir}/raw/client/ext4_smoke"
gate_dir="${iter_dir}/raw/build/native_rocksdb_gate"
mkdir -p "${client_dir}"
if [[ "${use_shared_nof_targets}" == "1" ]]; then
  sock="/var/tmp/nofdb-smoke-spdk-${shared_local_idx}.sock"
else
  sock="/var/tmp/nofdb_revision_${alias}_ext4_client.sock"
fi
db_path="${mount_point}/rocksdb_smoke"
rocksdb_config_dir="${client_dir}/rocksdb_config"
client_perf_dir="${client_dir}/performance_breakdown"
trace_dir="${client_dir}/per_request_trace"
monitor_dir="${client_perf_dir}/replicated_bdev_monitor"
mkdir -p "${rocksdb_config_dir}"
mkdir -p "${client_perf_dir}"
mkdir -p "${monitor_dir}"
rdma_dev="$(basename "$(find "/sys/bus/pci/devices/${rdma_bdf}/infiniband" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1)" 2>/dev/null || true)"
if [[ -z "${rdma_dev}" ]]; then
  echo "ERROR: unable to resolve RDMA device for bdf=${rdma_bdf}" >&2
  exit 74
fi
if [[ "${trace_enabled}" == "1" ]]; then
  mkdir -p "${trace_dir}"
fi

cleanup_kernel_nvmf_state() {
  sudo timeout 15 nvme disconnect-all >/dev/null 2>&1 || true
  if [[ -d /sys/kernel/config/nvmet ]]; then
    sudo find /sys/kernel/config/nvmet/ports -mindepth 2 -maxdepth 2 -path '*/subsystems/*' -type l -delete \
      >/dev/null 2>&1 || true
    local ns
    for ns in /sys/kernel/config/nvmet/subsystems/*/namespaces/*; do
      [[ -d "${ns}" ]] || continue
      echo 0 | sudo tee "${ns}/enable" >/dev/null 2>&1 || true
      sudo rmdir "${ns}" >/dev/null 2>&1 || true
    done
    sudo find /sys/kernel/config/nvmet/ports -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
    sudo find /sys/kernel/config/nvmet/subsystems -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
  fi
  sudo modprobe -r nvmet_rdma nvmet_tcp nvmet nvme_rdma nvme_tcp >/dev/null 2>&1 || true
}

cleanup() {
  set +e
  sync
  if findmnt -rno TARGET "${mount_point}" >/dev/null 2>&1; then
    sudo umount "${mount_point}" >"${client_dir}/cleanup_umount.log" 2>&1 || true
  fi
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nbd_stop_disk "${nbd_device}" \
    >"${client_dir}/cleanup_nbd_stop.log" 2>&1 || true
  if [[ "${use_shared_nof_targets}" == "1" ]]; then
    sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_replicated_delete ReplicatedBdev0 \
      >"${client_dir}/cleanup_replicated_delete.log" 2>&1 || true
  else
    sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT \
      >"${client_dir}/cleanup_spdk_stop.log" 2>&1 || true
    sudo pkill -f "${spdk_root}/build/bin/spdk_tgt.*${sock}" >/dev/null 2>&1 || true
  fi
  sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault' | tail -n 80 \
    >"${client_dir}/dmesg_rdma_tail_after_cleanup.log" 2>&1 || true
}
trap cleanup EXIT

ycsb_bin="$(awk -F= '/^ycsb_bin=/ {print $2}' "${gate_dir}/native_rocksdb_gate.meta")"
rocksdb_source="$(awk -F= '/^rocksdb_source=/ {print $2}' "${gate_dir}/native_rocksdb_gate.meta")"
rocksdb_prefix="$(awk -F= '/^rocksdb_prefix=/ {print $2}' "${gate_dir}/native_rocksdb_gate.meta")"
if [[ ! -x "${ycsb_bin}" ]]; then
  echo "missing YCSB binary ${ycsb_bin}" >&2
  exit 70
fi
if [[ "${ycsb_bin}" == *"deps/rocksdb-nofdb"* || "${rocksdb_source}" == *"deps/rocksdb-nofdb"* || "${rocksdb_prefix}" == *"deps/rocksdb-nofdb"* ]]; then
  echo "native RocksDB gate failed: path references deps/rocksdb-nofdb" >&2
  exit 71
fi

sudo modprobe nbd max_part=0 >"${client_dir}/modprobe_nbd.log" 2>&1
if findmnt -rno TARGET "${mount_point}" >/dev/null 2>&1; then
  sudo umount "${mount_point}" >"${client_dir}/pre_umount.log" 2>&1 || {
    cat "${client_dir}/pre_umount.log" >&2
    exit 72
  }
fi
if lsblk -nrpo MOUNTPOINT "${nbd_device}" 2>/dev/null | awk 'NF {bad=1} END {exit bad?0:1}'; then
  echo "${nbd_device} is already mounted before this run" >&2
  lsblk "${nbd_device}" >&2 || true
  exit 73
fi

if [[ "${use_shared_nof_targets}" == "1" ]]; then
  shared_run_dir="/var/run/dpdk/spdk${shared_nof_shm_id}"
  rpc_ready="0"
  for _ in $(seq 1 45); do
    if sudo test -d "${shared_run_dir}" && \
       sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" framework_get_subsystems \
        >"${client_dir}/rpc_ready.log" 2>&1; then
      rpc_ready="1"
      break
    fi
    sleep 1
  done
  if [[ "${rpc_ready}" != "1" ]]; then
    echo "shared NoF SPDK target is not ready: sock=${sock} run_dir=${shared_run_dir}" >&2
    cat "${client_dir}/rpc_ready.log" >&2 || true
    exit 74
  fi
else
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT >/dev/null 2>&1 || true
  sudo pkill -f "${spdk_root}/build/bin/spdk_tgt.*${sock}" >/dev/null 2>&1 || true
  cleanup_kernel_nvmf_state
  sleep 1

  sudo prlimit --memlock=unlimited:unlimited --nofile=1048576:1048576 -- \
    env NOFDB_SPDK_IOVA_MODE="${spdk_iova_mode}" SPDK_RDMA_ALLOWED_DEVICES="${rdma_dev}" \
    LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
    "${spdk_root}/build/bin/spdk_tgt" -m "${client_cpu_mask}" -s "${client_mem_mb}" -r "${sock}" \
    --iova-mode "${spdk_iova_mode}" \
    < /dev/null >"${client_dir}/spdk_tgt.log" 2>&1 &
  spdk_pid=$!
  echo "${spdk_pid}" >"${client_dir}/spdk_tgt.pid"

  rpc_ready="0"
  for _ in $(seq 1 30); do
    if sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" framework_get_subsystems \
        >"${client_dir}/rpc_ready.log" 2>&1; then
      rpc_ready="1"
      break
    fi
    sleep 1
  done
  if [[ "${rpc_ready}" != "1" ]]; then
    cat "${client_dir}/spdk_tgt.log" >&2 || true
    cat "${client_dir}/rpc_ready.log" >&2 || true
    exit 74
  fi
fi

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" rpc_get_methods \
  >"${client_dir}/rpc_methods.log" 2>&1
grep -q 'bdev_replicated_create' "${client_dir}/rpc_methods.log"
grep -q 'bdev_replicated_get_monitor' "${client_dir}/rpc_methods.log"
grep -q 'bdev_replicated_reset_monitor' "${client_dir}/rpc_methods.log"
grep -q 'nbd_start_disk' "${client_dir}/rpc_methods.log"

config_json="${client_dir}/client_bdev_config.json"
printf '%s' "${config_json_b64}" | base64 -d >"${config_json}"
sudo env NOFDB_SPDK_IOVA_MODE="${spdk_iova_mode}" SPDK_RDMA_ALLOWED_DEVICES="${rdma_dev}" \
  "${spdk_root}/scripts/rpc.py" -s "${sock}" load_config -j "${config_json}" \
  >"${client_dir}/load_config.log" 2>&1 || {
    cat "${client_dir}/load_config.log" >&2
    exit 75
  }
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_wait_for_examine \
  >"${client_dir}/bdev_wait_for_examine.log" 2>&1 || true
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_bdevs \
  >"${client_dir}/bdevs_after_create.json" 2>&1
grep -q 'ReplicatedBdev0' "${client_dir}/bdevs_after_create.json"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_replicated_reset_monitor ReplicatedBdev0 \
  >"${monitor_dir}/reset_monitor_after_create.log" 2>&1 || {
    cat "${monitor_dir}/reset_monitor_after_create.log" >&2
    exit 81
  }
if [[ "${trace_enabled}" == "1" ]]; then
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_replicated_reset_trace ReplicatedBdev0 \
    >"${trace_dir}/reset_trace.log" 2>&1 || {
      cat "${trace_dir}/reset_trace.log" >&2
      exit 82
    }
fi

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nbd_start_disk ReplicatedBdev0 "${nbd_device}" \
  >"${client_dir}/nbd_start.log" 2>&1 || {
    cat "${client_dir}/nbd_start.log" >&2
    exit 76
  }
for _ in $(seq 1 20); do
  if [[ -b "${nbd_device}" ]]; then
    break
  fi
  sleep 1
done
[[ -b "${nbd_device}" ]] || {
  echo "NBD device did not appear: ${nbd_device}" >&2
  exit 77
}

sudo wipefs -a "${nbd_device}" >"${client_dir}/wipefs.log" 2>&1
sudo mkfs.ext4 -F "${nbd_device}" >"${client_dir}/mkfs_ext4.log" 2>&1
sudo mkdir -p "${mount_point}"
sudo mount -o noatime "${nbd_device}" "${mount_point}" >"${client_dir}/mount.log" 2>&1
sudo chown "$(id -u):$(id -g)" "${mount_point}"
rm -rf "${db_path}"

nbd_name="$(basename "${nbd_device}")"
findmnt -no SOURCE,TARGET,FSTYPE,OPTIONS "${mount_point}" \
  >"${client_perf_dir}/mount_options.log" 2>&1 || true
client_netdev=""
for net_path in /sys/class/net/*; do
  [[ -e "${net_path}/device" ]] || continue
  if [[ "$(basename "$(readlink -f "${net_path}/device")")" == "${rdma_bdf}" ]]; then
    client_netdev="$(basename "${net_path}")"
    break
  fi
done
IFS=',' read -r -a client_bdevs <<< "${client_bdevs_csv}"
workload_control_dir="${client_dir}/workload_control"
mkdir -p "${client_perf_dir}/workloads" "${workload_control_dir}"

capture_client_netdev_stats() {
  local output_path="$1"
  if [[ -n "${client_netdev}" ]]; then
    {
      printf 'netdev=%s\n' "${client_netdev}"
      for stat in rx_bytes tx_bytes rx_packets tx_packets rx_errors tx_errors; do
        printf '%s=%s\n' "${stat}" "$(cat "/sys/class/net/${client_netdev}/statistics/${stat}" 2>/dev/null || echo unavailable)"
      done
      printf 'collector_semantics=%s\n' 'sysfs_netdev_counter_not_reliable_for_rdma_traffic'
    } >"${output_path}"
  else
    echo "client netdev unavailable" >"${output_path}"
  fi
}

write_monitor_summary() {
  local monitor_json="$1"
  local summary_tsv="$2"
  python3 - "${monitor_json}" "${summary_tsv}" <<'PY'
import json
import sys

monitor_path = sys.argv[1]
summary_path = sys.argv[2]
with open(monitor_path, "r", encoding="utf-8") as handle:
    monitor = json.load(handle)
with open(summary_path, "w", encoding="utf-8") as handle:
    handle.write("scope\top\treplica_index\tfield\tvalue\n")
    handle.write(f"global\tall\tall\tattribution_enabled\t{monitor.get('attribution_enabled')}\n")
    handle.write(f"global\tall\tall\treplica_count\t{monitor.get('replica_count')}\n")
    handle.write(f"global\tall\tall\ttrace_event_count\t{monitor.get('trace_event_count')}\n")
    handle.write(f"global\tall\tall\ttrace_dropped_events\t{monitor.get('trace_dropped_events')}\n")
    for operation in monitor.get("operations", []):
        op = operation.get("op")
        for field in ("parent_ops", "parent_failed_ops", "user_bytes", "replicated_bytes"):
            handle.write(f"operation\t{op}\tall\t{field}\t{operation.get(field)}\n")
        for histogram_name in (
            "parent_latency",
            "critical_child_latency",
            "replicated_overhead_latency",
            "pre_child_latency",
            "post_child_latency",
            "fanout_spread_latency",
        ):
            histogram = operation.get(histogram_name, {})
            handle.write(
                f"histogram\t{op}\tall\t{histogram_name}.total_count\t"
                f"{histogram.get('total_count')}\n"
            )
            handle.write(
                f"histogram\t{op}\tall\t{histogram_name}.max_ns\t"
                f"{histogram.get('max_ns')}\n"
            )
    for replica in monitor.get("replica_operations", []):
        op = replica.get("op")
        replica_index = replica.get("replica_index")
        for field in (
            "child_ops",
            "child_bytes",
            "child_submit_failures",
            "child_completion_failures",
            "read_selected_count",
            "read_retry_count",
        ):
            handle.write(
                f"replica\t{op}\t{replica_index}\t{field}\t"
                f"{replica.get(field)}\n"
            )
if not monitor.get("attribution_enabled"):
    raise SystemExit("replicated bdev attribution monitor is not enabled")
if not monitor.get("operations"):
    raise SystemExit("replicated bdev monitor did not return operation data")
PY
}

tracefs_root() {
  if [[ -d /sys/kernel/tracing ]]; then
    printf '%s\n' /sys/kernel/tracing
  elif [[ -d /sys/kernel/debug/tracing ]]; then
    printf '%s\n' /sys/kernel/debug/tracing
  else
    return 1
  fi
}

tracefs_enable_event() {
  local trace_root="$1"
  local relative_event="$2"
  local output_file="$3"
  local enable_path="${trace_root}/events/${relative_event}/enable"
  if sudo test -e "${enable_path}"; then
    if sudo sh -c "echo 1 > '${enable_path}'" 2>>"${output_file}.stderr"; then
      printf '%s\n' "${relative_event}" >>"${output_file}"
    fi
  fi
}

tracefs_enable_matching_events() {
  local trace_root="$1"
  local group="$2"
  local regex="$3"
  local output_file="$4"
  local event_dir
  sudo test -d "${trace_root}/events/${group}" || return 0
  while IFS= read -r event_dir; do
    local event_name
    event_name="$(basename "${event_dir}")"
    if [[ "${event_name}" =~ ${regex} ]]; then
      tracefs_enable_event "${trace_root}" "${group}/${event_name}" "${output_file}"
    fi
  done < <(sudo find "${trace_root}/events/${group}" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort)
}

start_ext4_filesystem_trace() {
  local workload="$1"
  local fs_trace_dir="${client_perf_dir}/workloads/${workload}/filesystem_trace"
  mkdir -p "${fs_trace_dir}"

  if [[ "${ext4_fs_trace_enabled}" != "1" ]]; then
    printf 'enabled=false\nreason=NOFDB_REVISION_EXT4_FS_TRACE_disabled\n' \
      >"${fs_trace_dir}/tracefs.meta"
    return 0
  fi

  local trace_root
  if ! trace_root="$(tracefs_root)"; then
    printf 'enabled=false\nreason=tracefs_not_mounted\n' \
      >"${fs_trace_dir}/tracefs.meta"
    return 0
  fi

  printf '%s\n' "${trace_root}" >"${fs_trace_dir}/tracefs_root.txt"
  if [[ "${ext4_sync_window_trace}" == "1" ]]; then
    if sudo test -e "${trace_root}/trace_marker"; then
      sync_marker_pipe="${fs_trace_dir}/trace_marker.pipe"
      rm -f "${sync_marker_pipe}"
      mkfifo "${sync_marker_pipe}"
      sudo stat -c '%a' "${trace_root}/trace_marker" \
        >"${fs_trace_dir}/trace_marker_mode_before.txt" 2>/dev/null || true
      sudo chmod a+w "${trace_root}/trace_marker" \
        >"${fs_trace_dir}/trace_marker_chmod.log" 2>&1 || true
      sudo sh -c "cat '${sync_marker_pipe}' > '${trace_root}/trace_marker'" \
        >"${fs_trace_dir}/trace_marker_relay.stdout" \
        2>"${fs_trace_dir}/trace_marker_relay.stderr" &
      printf '%s\n' "$!" >"${fs_trace_dir}/trace_marker_relay.pid"
      printf '%s\n' "${trace_root}/trace_marker" \
        >"${fs_trace_dir}/trace_marker_relay_target.txt"
      printf '%s\n' "${sync_marker_pipe}" \
        >"${fs_trace_dir}/trace_marker_path.txt"
    else
      printf 'trace_marker_missing\n' >"${fs_trace_dir}/trace_marker_path.txt"
    fi
  fi
  cat "/sys/block/${nbd_name}/dev" >"${fs_trace_dir}/nbd_dev.txt" 2>/dev/null || true
  sudo find "${trace_root}/events" -mindepth 2 -maxdepth 2 -type d \
    | sed "s#${trace_root}/events/##" \
    | sort >"${fs_trace_dir}/available_events.txt" 2>/dev/null || true

  sudo sh -c "echo 0 > '${trace_root}/tracing_on'" \
    >"${fs_trace_dir}/tracefs_reset.log" 2>&1 || true
  sudo sh -c "echo nop > '${trace_root}/current_tracer'" \
    >>"${fs_trace_dir}/tracefs_reset.log" 2>&1 || true
  sudo sh -c "echo 0 > '${trace_root}/events/enable'" \
    >>"${fs_trace_dir}/tracefs_reset.log" 2>&1 || true
  sudo sh -c "echo > '${trace_root}/trace'" \
    >>"${fs_trace_dir}/tracefs_reset.log" 2>&1 || true
  sudo sh -c "echo 65536 > '${trace_root}/buffer_size_kb'" \
    >>"${fs_trace_dir}/tracefs_reset.log" 2>&1 || true

  : >"${fs_trace_dir}/enabled_events.txt"
  tracefs_enable_event "${trace_root}" "syscalls/sys_enter_fdatasync" "${fs_trace_dir}/enabled_events.txt"
  tracefs_enable_event "${trace_root}" "syscalls/sys_exit_fdatasync" "${fs_trace_dir}/enabled_events.txt"
  tracefs_enable_event "${trace_root}" "syscalls/sys_enter_fsync" "${fs_trace_dir}/enabled_events.txt"
  tracefs_enable_event "${trace_root}" "syscalls/sys_exit_fsync" "${fs_trace_dir}/enabled_events.txt"
  tracefs_enable_event "${trace_root}" "block/block_rq_issue" "${fs_trace_dir}/enabled_events.txt"
  tracefs_enable_event "${trace_root}" "block/block_rq_complete" "${fs_trace_dir}/enabled_events.txt"
  tracefs_enable_matching_events "${trace_root}" "ext4" \
    '(sync|fsync|writepage|writepages|da_write|map_blocks|allocate|alloc|ext_map|journal|dirty)' \
    "${fs_trace_dir}/enabled_events.txt"
  tracefs_enable_matching_events "${trace_root}" "jbd2" \
    '(commit|checkpoint|start|end)' \
    "${fs_trace_dir}/enabled_events.txt"

  {
    printf 'enabled=true\n'
    printf 'tracefs_root=%s\n' "${trace_root}"
    printf 'workload=%s\n' "${workload}"
    printf 'nbd_device=%s\n' "${nbd_device}"
    printf 'nbd_name=%s\n' "${nbd_name}"
    printf 'nbd_dev=%s\n' "$(cat "/sys/block/${nbd_name}/dev" 2>/dev/null || echo unavailable)"
    printf 'enabled_event_count=%s\n' "$(wc -l <"${fs_trace_dir}/enabled_events.txt" 2>/dev/null || echo 0)"
    printf 'raw_trace_export_enabled=%s\n' "${ext4_fs_trace_export_raw}"
    printf 'sync_window_trace_enabled=%s\n' "${ext4_sync_window_trace}"
    printf 'trace_marker_path=%s\n' "$(cat "${fs_trace_dir}/trace_marker_path.txt" 2>/dev/null || echo disabled)"
    printf 'trace_marker_relay_target=%s\n' "$(cat "${fs_trace_dir}/trace_marker_relay_target.txt" 2>/dev/null || echo disabled)"
    printf 'raw_trace_policy=%s\n' 'disabled_by_default_do_not_download_large_trace'
    printf 'trace_semantics=%s\n' 'diagnostic_foreground_window_tracefs_not_low_overhead_formal'
  } >"${fs_trace_dir}/tracefs.meta"

  date +%s.%N >"${fs_trace_dir}/trace_start_wall_time.txt"
  sudo sh -c "echo 1 > '${trace_root}/tracing_on'" \
    >"${fs_trace_dir}/tracefs_start.log" 2>&1 || true
}

stop_ext4_filesystem_trace() {
  local workload="$1"
  local fs_trace_dir="${client_perf_dir}/workloads/${workload}/filesystem_trace"
  [[ -d "${fs_trace_dir}" ]] || return 0
  if [[ ! -s "${fs_trace_dir}/tracefs_root.txt" ]]; then
    return 0
  fi

  local trace_root
  trace_root="$(cat "${fs_trace_dir}/tracefs_root.txt")"
  date +%s.%N >"${fs_trace_dir}/trace_stop_wall_time.txt"
  sudo sh -c "echo 0 > '${trace_root}/tracing_on'" \
    >"${fs_trace_dir}/tracefs_stop.log" 2>&1 || true
  sudo cat "${trace_root}/set_event" >"${fs_trace_dir}/set_event_after.log" 2>/dev/null || true

  local trace_summarizer="${fs_trace_dir}/summarize_trace_stream.py"
  cat >"${trace_summarizer}" <<'PY'
import re
import sys

summary_path, sample_path, sync_window_path = sys.argv[1], sys.argv[2], sys.argv[3]
classes = {
    "sys_fdatasync": re.compile(r"sys_(enter|exit)_fdatasync"),
    "sys_fsync": re.compile(r"sys_(enter|exit)_fsync"),
    "ext4": re.compile(r":\s+ext4_"),
    "jbd2": re.compile(r":\s+jbd2_"),
    "ext4_sync_file_enter": re.compile(r":\s+ext4_sync_file_enter:"),
    "ext4_sync_file_exit": re.compile(r":\s+ext4_sync_file_exit:"),
    "jbd2_commit": re.compile(r":\s+jbd2_commit_"),
    "block_issue": re.compile(r"block_rq_issue"),
    "block_complete": re.compile(r"block_rq_complete"),
    "block_write_like": re.compile(r"block_rq_(issue|complete):\s+\S+\s+(W|WS|WSM|F|FF|FLUSH|WRITE)\b"),
}
counts = {name: 0 for name in classes}
first_ts = None
last_ts = None
line_count = 0
sample_limit = 80
marker_re = re.compile(r"nofdb_env_sync_(enter|exit)\s+id=(\d+)\s+file_type=(\S+)\s+op=(\S+)\s+ok=(\d+)")
active = {}
sync_totals = {
    "sync_count": 0,
    "sync_total_us_sum": 0.0,
    "block_write_span_us_sum": 0.0,
    "block_flush_span_us_sum": 0.0,
    "jbd2_span_us_sum": 0.0,
    "residual_us_sum": 0.0,
    "block_write_events": 0,
    "block_flush_events": 0,
    "jbd2_events": 0,
}

def new_window(ts):
    return {
        "start": ts,
        "block_write_first": None,
        "block_write_last": None,
        "block_flush_first": None,
        "block_flush_last": None,
        "jbd2_first": None,
        "jbd2_last": None,
        "block_write_events": 0,
        "block_flush_events": 0,
        "jbd2_events": 0,
    }

def note_span(window, prefix, ts):
    first_key = f"{prefix}_first"
    last_key = f"{prefix}_last"
    if window[first_key] is None:
        window[first_key] = ts
    window[last_key] = ts

def span_us(window, prefix):
    first = window.get(f"{prefix}_first")
    last = window.get(f"{prefix}_last")
    if first is None or last is None or last < first:
        return 0.0
    return (last - first) * 1_000_000.0

def finish_window(window, end_ts):
    total_us = max((end_ts - window["start"]) * 1_000_000.0, 0.0)
    block_write_us = span_us(window, "block_write")
    block_flush_us = span_us(window, "block_flush")
    jbd2_us = span_us(window, "jbd2")
    residual_us = max(total_us - block_write_us - block_flush_us - jbd2_us, 0.0)
    sync_totals["sync_count"] += 1
    sync_totals["sync_total_us_sum"] += total_us
    sync_totals["block_write_span_us_sum"] += block_write_us
    sync_totals["block_flush_span_us_sum"] += block_flush_us
    sync_totals["jbd2_span_us_sum"] += jbd2_us
    sync_totals["residual_us_sum"] += residual_us
    sync_totals["block_write_events"] += window["block_write_events"]
    sync_totals["block_flush_events"] += window["block_flush_events"]
    sync_totals["jbd2_events"] += window["jbd2_events"]

with open(sample_path, "w", encoding="utf-8") as sample:
    for raw_line in sys.stdin.buffer:
        line = raw_line.decode("utf-8", errors="replace")
        line_count += 1
        if line_count <= sample_limit:
            sample.write(line)
        m = re.search(r"\s(\d+\.\d+):\s", line)
        if m:
            ts = float(m.group(1))
            if first_ts is None:
                first_ts = ts
            last_ts = ts
        else:
            ts = None
        marker = marker_re.search(line)
        if marker and ts is not None:
            phase, sync_id, file_type, op, ok = marker.groups()
            if file_type == "wal" and op in {"writable_sync", "writable_fsync"}:
                if phase == "enter":
                    active[sync_id] = new_window(ts)
                elif phase == "exit":
                    window = active.pop(sync_id, None)
                    if window is not None:
                        finish_window(window, ts)
            continue
        for name, pattern in classes.items():
            if pattern.search(line):
                counts[name] += 1
        if ts is not None and active:
            is_block = "block_rq_issue" in line or "block_rq_complete" in line
            is_flush = bool(re.search(r"\b(F|FF|FLUSH|PREFLUSH|FUA)\b", line))
            is_write = bool(re.search(r"\b(W|WS|WSM|WRITE)\b", line))
            is_jbd2 = bool(re.search(r":\s+jbd2_.*(commit|checkpoint)", line))
            for window in active.values():
                if is_block and is_write:
                    window["block_write_events"] += 1
                    note_span(window, "block_write", ts)
                if is_block and is_flush:
                    window["block_flush_events"] += 1
                    note_span(window, "block_flush", ts)
                if is_jbd2:
                    window["jbd2_events"] += 1
                    note_span(window, "jbd2", ts)
with open(summary_path, "w", encoding="utf-8") as out:
    out.write("field\tvalue\n")
    out.write(f"trace_line_count\t{line_count}\n")
    out.write(f"trace_duration_sec\t{(last_ts - first_ts) if first_ts is not None and last_ts is not None else 0.0:.9f}\n")
    for name, value in counts.items():
        out.write(f"{name}_events\t{value}\n")
with open(sync_window_path, "w", encoding="utf-8") as out:
    out.write("field\tvalue\n")
    count = sync_totals["sync_count"]
    out.write(f"sync_count\t{count}\n")
    out.write(f"unclosed_sync_windows\t{len(active)}\n")
    for field in (
        "sync_total_us",
        "block_write_span_us",
        "block_flush_span_us",
        "jbd2_span_us",
        "residual_us",
    ):
        total = sync_totals[f"{field}_sum"]
        out.write(f"{field}_sum\t{total:.6f}\n")
        out.write(f"{field}_avg\t{(total / count) if count else 0.0:.6f}\n")
    for field in ("block_write_events", "block_flush_events", "jbd2_events"):
        value = sync_totals[field]
        out.write(f"{field}\t{value}\n")
        out.write(f"{field}_per_sync\t{(value / count) if count else 0.0:.6f}\n")
PY

  if [[ "${ext4_fs_trace_export_raw}" == "1" ]]; then
    sudo cat "${trace_root}/trace" >"${fs_trace_dir}/trace.log" \
      2>"${fs_trace_dir}/trace_cat.stderr" || true
    python3 "${trace_summarizer}" \
      "${fs_trace_dir}/trace_summary.tsv" \
      "${fs_trace_dir}/trace_sample.log" \
      "${fs_trace_dir}/sync_window_summary.tsv" \
      <"${fs_trace_dir}/trace.log" \
      >"${fs_trace_dir}/trace_summarize.stdout" \
      2>"${fs_trace_dir}/trace_summarize.stderr" || true
  else
    {
      sudo cat "${trace_root}/trace" \
        | python3 "${trace_summarizer}" \
            "${fs_trace_dir}/trace_summary.tsv" \
            "${fs_trace_dir}/trace_sample.log" \
            "${fs_trace_dir}/sync_window_summary.tsv"
    } >"${fs_trace_dir}/trace_summarize.stdout" \
      2>"${fs_trace_dir}/trace_summarize.stderr" || true
  fi

  if [[ -s "${fs_trace_dir}/trace_marker_mode_before.txt" ]]; then
    old_mode="$(cat "${fs_trace_dir}/trace_marker_mode_before.txt" 2>/dev/null || true)"
    if [[ -n "${old_mode}" ]]; then
      sudo chmod "${old_mode}" "${trace_root}/trace_marker" \
        >>"${fs_trace_dir}/tracefs_stop.log" 2>&1 || true
    fi
  fi
  if [[ -s "${fs_trace_dir}/trace_marker_relay.pid" ]]; then
    relay_pid="$(cat "${fs_trace_dir}/trace_marker_relay.pid" 2>/dev/null || true)"
    if [[ -n "${relay_pid}" ]]; then
      sleep 0.2
      if kill -0 "${relay_pid}" >/dev/null 2>&1; then
        kill "${relay_pid}" >/dev/null 2>&1 || true
      fi
      wait "${relay_pid}" >>"${fs_trace_dir}/trace_marker_relay_wait.log" 2>&1 || true
    fi
  fi
  rm -f "${fs_trace_dir}/trace_marker.pipe" 2>/dev/null || true

  sudo sh -c "echo 0 > '${trace_root}/events/enable'" \
    >>"${fs_trace_dir}/tracefs_stop.log" 2>&1 || true
  sudo sh -c "echo > '${trace_root}/trace'" \
    >>"${fs_trace_dir}/tracefs_stop.log" 2>&1 || true
}

reset_client_workload_collectors() {
  local workload="$1"
  local window_dir="${client_perf_dir}/workloads/${workload}"
  local window_monitor_dir="${window_dir}/replicated_bdev_monitor"
  mkdir -p "${window_dir}" "${window_monitor_dir}"

  cat "/sys/block/${nbd_name}/stat" >"${window_dir}/nbd_stat_before.log" 2>&1 || true
  cat /proc/diskstats >"${window_dir}/proc_diskstats_before.log" 2>&1 || true
  capture_client_netdev_stats "${window_dir}/client_netdev_stats_before.log"
  for bdev_name in "${client_bdevs[@]}"; do
    safe_bdev="${bdev_name//[^A-Za-z0-9_.-]/_}"
    sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_reset_iostat -b "${bdev_name}" -m all \
      >"${window_dir}/client_bdev_${safe_bdev}_reset_iostat.log" 2>&1 || true
    sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_enable_histogram "${bdev_name}" \
      >"${window_dir}/client_bdev_${safe_bdev}_enable_histogram.log" 2>&1 || true
    sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_iostat -b "${bdev_name}" \
      >"${window_dir}/client_bdev_${safe_bdev}_iostat_before.json" 2>&1 || true
  done
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_iostat \
    >"${window_dir}/client_bdev_iostat_before.json" 2>&1 || true
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_replicated_reset_monitor ReplicatedBdev0 \
    >"${window_monitor_dir}/reset_monitor_before_workload.log" 2>&1 || {
      cat "${window_monitor_dir}/reset_monitor_before_workload.log" >&2
      exit 83
    }
  if [[ "${trace_enabled}" == "1" ]]; then
    local trace_window_dir="${trace_dir}/${workload}"
    mkdir -p "${trace_window_dir}"
    sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_replicated_reset_trace ReplicatedBdev0 \
      >"${trace_window_dir}/reset_trace_before_workload.log" 2>&1 || {
        cat "${trace_window_dir}/reset_trace_before_workload.log" >&2
        exit 84
      }
  fi
  start_ext4_filesystem_trace "${workload}"
  {
    printf 'workload=%s\n' "${workload}"
    printf 'collection_window=%s\n' 'workload_only_after_ext4_mount_before_cleanup_sync'
    printf 'client_bdevs=%s\n' "${client_bdevs[*]}"
    printf 'netdev_counter_policy=%s\n' 'annotation_only_not_rdma_traffic_evidence'
  } >"${window_dir}/window.meta"
}

export_client_workload_collectors() {
  local workload="$1"
  local window_dir="${client_perf_dir}/workloads/${workload}"
  local window_monitor_dir="${window_dir}/replicated_bdev_monitor"
  mkdir -p "${window_dir}" "${window_monitor_dir}"

  stop_ext4_filesystem_trace "${workload}"
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_iostat \
    >"${window_dir}/client_bdev_iostat_after.json" 2>&1 || true
  for bdev_name in "${client_bdevs[@]}"; do
    safe_bdev="${bdev_name//[^A-Za-z0-9_.-]/_}"
    sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_iostat -b "${bdev_name}" \
      >"${window_dir}/client_bdev_${safe_bdev}_iostat_after.json" 2>&1 || true
    sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_histogram "${bdev_name}" \
      >"${window_dir}/client_bdev_${safe_bdev}_histogram_after.json" 2>&1 || true
  done
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_replicated_get_monitor ReplicatedBdev0 \
    >"${window_monitor_dir}/replicated_bdev_monitor_after.json" 2>"${window_monitor_dir}/get_monitor.stderr" || {
      cat "${window_monitor_dir}/get_monitor.stderr" >&2 || true
      exit 85
    }
  write_monitor_summary \
    "${window_monitor_dir}/replicated_bdev_monitor_after.json" \
    "${window_monitor_dir}/monitor_summary.tsv"
  if [[ "${trace_enabled}" == "1" ]]; then
    local trace_window_dir="${trace_dir}/${workload}"
    mkdir -p "${trace_window_dir}"
    sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_replicated_get_trace ReplicatedBdev0 \
      >"${trace_window_dir}/replicated_bdev_trace.json" 2>"${trace_window_dir}/get_trace.stderr" || {
        cat "${trace_window_dir}/get_trace.stderr" >&2 || true
        exit 86
      }
    python3 - "${trace_window_dir}/replicated_bdev_trace.json" "${trace_window_dir}/trace_summary.tsv" <<'PY'
import json
import sys

trace_path = sys.argv[1]
summary_path = sys.argv[2]
with open(trace_path, "r", encoding="utf-8") as handle:
    trace = json.load(handle)
events = trace.get("events", [])
trace_ids = {event.get("trace_id") for event in events if event.get("trace_id")}
with open(summary_path, "w", encoding="utf-8") as handle:
    handle.write("field\tvalue\n")
    handle.write(f"enabled\t{trace.get('enabled')}\n")
    handle.write(f"sample_rate\t{trace.get('sample_rate')}\n")
    handle.write(f"max_events\t{trace.get('max_events')}\n")
    handle.write(f"dropped_events\t{trace.get('dropped_events')}\n")
    handle.write(f"event_count\t{len(events)}\n")
    handle.write(f"request_count\t{len(trace_ids)}\n")
if not trace.get("enabled") or len(events) == 0:
    raise SystemExit("trace was enabled but no events were collected")
PY
  fi
  cat "/sys/block/${nbd_name}/stat" >"${window_dir}/nbd_stat_after.log" 2>&1 || true
  cat /proc/diskstats >"${window_dir}/proc_diskstats_after.log" 2>&1 || true
  capture_client_netdev_stats "${window_dir}/client_netdev_stats_after.log"
  {
    printf 'collector\tstatus\trequired\tnote\n'
    required_files=(
      "${window_dir}/client_bdev_iostat_before.json" \
      "${window_dir}/client_bdev_iostat_after.json" \
      "${window_dir}/client_bdev_ReplicatedBdev0_histogram_after.json" \
      "${window_monitor_dir}/replicated_bdev_monitor_after.json" \
      "${window_monitor_dir}/monitor_summary.tsv" \
      "${window_dir}/nbd_stat_before.log" \
      "${window_dir}/nbd_stat_after.log" \
      "${window_dir}/client_netdev_stats_before.log" \
      "${window_dir}/client_netdev_stats_after.log" \
      "${window_dir}/filesystem_trace/tracefs.meta"
    )
    if [[ "${trace_enabled}" == "1" ]]; then
      required_files+=("${trace_dir}/${workload}/replicated_bdev_trace.json")
      required_files+=("${trace_dir}/${workload}/trace_summary.tsv")
    fi
    for required_file in "${required_files[@]}"; do
      if [[ -s "${required_file}" ]]; then
        printf '%s\tPASS\tyes\t%s\n' "$(basename "${required_file}")" "${required_file}"
      else
        printf '%s\tFAIL\tyes\tmissing_or_empty\n' "$(basename "${required_file}")"
      fi
    done
  } >"${window_dir}/collector_validation.tsv"
}

client_workload_barrier() {
  local marker="$1"
  local ready_path="${workload_control_dir}/${marker}.ready"
  local release_path="${workload_control_dir}/${marker}.release"
  : >"${ready_path}"
  for _ in $(seq 1 900); do
    if [[ -e "${release_path}" ]]; then
      rm -f "${release_path}"
      return 0
    fi
    sleep 1
  done
  echo "timed out waiting for workload barrier release: ${marker}" >&2
  exit 87
}

if [[ -n "${client_netdev}" ]]; then
  {
    printf 'netdev=%s\n' "${client_netdev}"
    for stat in rx_bytes tx_bytes rx_packets tx_packets rx_errors tx_errors; do
      printf '%s=%s\n' "${stat}" "$(cat "/sys/class/net/${client_netdev}/statistics/${stat}" 2>/dev/null || echo unavailable)"
    done
    printf 'collector_semantics=%s\n' 'sysfs_netdev_counter_not_reliable_for_rdma_traffic'
  } >"${client_perf_dir}/client_netdev_stats_mount_ready.log"
else
  echo "unable to resolve client internal netdev for rdma_bdf=${rdma_bdf}" \
    >"${client_perf_dir}/client_netdev_stats_mount_ready.log"
fi

ycsb_workload_file="${rocksdb_config_dir}/ycsb_readonly_workload.properties"
printf '%s' "${rocksdb_common_flags_b64}" | base64 -d >"${ycsb_workload_file}"
cat >>"${ycsb_workload_file}" <<EOF
rocksdb_env_latency_monitor=true
rocksdb_env_load_monitor_output=${client_dir}/rocksdb_env_monitor_load.json
rocksdb_env_run_monitor_output=${client_dir}/rocksdb_env_monitor_run.json
rocksdb_env_reset_monitor_after_load=true
EOF

ycsb_args_file="${rocksdb_config_dir}/ext4_ycsb.args"
{
  printf '%s\n' "${ycsb_bin}"
  printf '%s\n' '-db rocksdb'
  printf '%s\n' "-db_path ${db_path}"
  printf '%s\n' "-threads ${rocksdb_threads}"
  printf '%s\n' "-P ${ycsb_workload_file}"
  printf '%s\n' "-fieldcount 1"
  printf '%s\n' "-fieldlength ${rocksdb_value_size}"
  printf '%s\n' "-recordcount ${rocksdb_num}"
  printf '%s\n' "-operationcount ${rocksdb_num}"
  printf '%s\n' "-load_seconds ${rocksdb_load_seconds}"
  printf '%s\n' "-load_only ${rocksdb_load_only}"
  printf '%s\n' '-requestdistribution uniform'
  printf '%s\n' "-exportfile ${client_dir}/ext4_ycsb_export.txt"
  printf '%s\n' "-histogram_export_file ${client_dir}/kv_write_latency_histogram.csv"
} >"${ycsb_args_file}"

client_workload_barrier "ycsb_before"
reset_client_workload_collectors "ycsb"
sync_trace_marker_path=""
if [[ "${ext4_sync_window_trace}" == "1" ]]; then
  sync_trace_marker_path_file="${client_perf_dir}/workloads/ycsb/filesystem_trace/trace_marker_path.txt"
  if [[ -s "${sync_trace_marker_path_file}" ]]; then
    sync_trace_marker_path="$(cat "${sync_trace_marker_path_file}")"
    if [[ "${sync_trace_marker_path}" == trace_marker_missing ]]; then
      sync_trace_marker_path=""
    fi
  fi
fi
NOFDB_ENV_TRACE_MARKER_PATH="${sync_trace_marker_path}" \
LD_LIBRARY_PATH="${rocksdb_prefix}/lib:${rocksdb_prefix}/lib64:${LD_LIBRARY_PATH:-}" \
  "${ycsb_bin}" \
  -db rocksdb \
  -db_path "${db_path}" \
  -threads "${rocksdb_threads}" \
  -P "${ycsb_workload_file}" \
  -fieldcount 1 \
  -fieldlength "${rocksdb_value_size}" \
  -recordcount "${rocksdb_num}" \
  -operationcount "${rocksdb_num}" \
  -load_seconds "${rocksdb_load_seconds}" \
  -load_only "${rocksdb_load_only}" \
  -requestdistribution uniform \
  -exportfile "${client_dir}/ext4_ycsb_export.txt" \
  -histogram_export_file "${client_dir}/kv_write_latency_histogram.csv" \
  >"${client_dir}/ext4_ycsb.stdout" 2>"${client_dir}/ext4_ycsb.stderr"
export_client_workload_collectors "ycsb"
client_workload_barrier "ycsb_after"

if grep -q 'Unknown database name rocksdb' "${client_dir}/ext4_ycsb.stdout" "${client_dir}/ext4_ycsb.stderr"; then
  echo "YCSB direct RocksDB backend was not selected" >&2
  exit 78
fi
if ! grep -q '# Loading records:' "${client_dir}/ext4_ycsb_export.txt"; then
  echo "YCSB export did not contain load statistics" >&2
  exit 79
fi
if [[ "${rocksdb_load_only}" == "true" || "${rocksdb_load_only}" == "1" ]]; then
  test -s "${client_dir}/kv_write_latency_histogram.csv"
  test -s "${client_dir}/rocksdb_env_monitor_load.json"
fi
if [[ "${recovery_prefill_mode}" == "true" ]]; then
  grep -q 'RocksDB prefill FlushWAL: OK' "${client_dir}/ext4_ycsb.stdout"
  grep -q 'RocksDB prefill Flush: OK' "${client_dir}/ext4_ycsb.stdout"
elif [[ "${rocksdb_load_only}" != "true" && "${rocksdb_load_only}" != "1" ]]; then
  if ! grep -q '# Run operations:' "${client_dir}/ext4_ycsb_export.txt"; then
    echo "YCSB export did not contain run statistics" >&2
    exit 80
  fi
fi

ycsb_window_dir="${client_perf_dir}/workloads/ycsb"
mkdir -p "${monitor_dir}"
for compatibility_file in \
  client_bdev_iostat_before.json \
  client_bdev_iostat_after.json \
  nbd_stat_before.log \
  nbd_stat_after.log \
  proc_diskstats_before.log \
  proc_diskstats_after.log \
  client_netdev_stats_before.log \
  client_netdev_stats_after.log; do
  cp "${ycsb_window_dir}/${compatibility_file}" \
    "${client_perf_dir}/${compatibility_file}" 2>/dev/null || true
done
cp "${ycsb_window_dir}/client_bdev_iostat_after.json" \
  "${client_dir}/bdev_iostat_after_rocksdb.json" 2>/dev/null || true
for bdev_name in "${client_bdevs[@]}"; do
  safe_bdev="${bdev_name//[^A-Za-z0-9_.-]/_}"
  for compatibility_file in \
    "client_bdev_${safe_bdev}_iostat_before.json" \
    "client_bdev_${safe_bdev}_iostat_after.json" \
    "client_bdev_${safe_bdev}_histogram_after.json"; do
    cp "${ycsb_window_dir}/${compatibility_file}" \
      "${client_perf_dir}/${compatibility_file}" 2>/dev/null || true
  done
done
cp "${ycsb_window_dir}/replicated_bdev_monitor/replicated_bdev_monitor_after.json" \
  "${monitor_dir}/replicated_bdev_monitor_after.json" 2>/dev/null || true
cp "${ycsb_window_dir}/replicated_bdev_monitor/monitor_summary.tsv" \
  "${monitor_dir}/monitor_summary.tsv" 2>/dev/null || true
if [[ "${trace_enabled}" == "1" ]]; then
  cp "${trace_dir}/ycsb/replicated_bdev_trace.json" \
    "${trace_dir}/replicated_bdev_trace.json" 2>/dev/null || true
  cp "${trace_dir}/ycsb/trace_summary.tsv" \
    "${trace_dir}/trace_summary.tsv" 2>/dev/null || true
fi
{
  printf 'collector\tstatus\trequired\tnote\n'
  for workload in ycsb; do
    validation_file="${client_perf_dir}/workloads/${workload}/collector_validation.tsv"
    if [[ -s "${validation_file}" ]]; then
      tail -n +2 "${validation_file}" | awk -v workload="${workload}" -F'\t' 'BEGIN {OFS="\t"} {print workload "/" $1, $2, $3, $4}'
    else
      printf '%s\tFAIL\tyes\tmissing_or_empty\n' "${workload}/collector_validation.tsv"
    fi
  done
} >"${client_perf_dir}/collector_validation.tsv"
sync
df -h "${mount_point}" >"${client_dir}/df_after_rocksdb.log" 2>&1 || true
find "${db_path}" -maxdepth 1 -type f -printf '%f %s\n' \
  >"${client_dir}/rocksdb_files.log" 2>&1 || true
find "${db_path}" -maxdepth 1 \( -name 'OPTIONS-*' -o -name 'LOG*' -o -name 'CURRENT' -o -name 'MANIFEST-*' \) \
  -type f -print0 | xargs -0 -r cp -t "${rocksdb_config_dir}" 2>"${rocksdb_config_dir}/copy_options_and_logs.stderr" || true
{
  printf 'evaluation03_alignment=%s\n' 'native_rocksdb_options_intent'
  printf 'reference_code=%s\n' 'deps/ycsb-nofdb/baseline_brpc/brpc_rocksdb/rocksdb_server_brpc.cc'
  printf 'rocksdb_source=%s\n' "${rocksdb_source}"
  printf 'rocksdb_prefix=%s\n' "${rocksdb_prefix}"
  printf 'ycsb_bin=%s\n' "${ycsb_bin}"
  printf 'key_size=%s\n' "${rocksdb_key_size}"
  printf 'value_size=%s\n' "${rocksdb_value_size}"
  printf 'total_kv_size=%s\n' "$((rocksdb_key_size + rocksdb_value_size))"
  printf 'threads=%s\n' "${rocksdb_threads}"
  printf 'record_count=%s\n' "${rocksdb_num}"
  printf 'memtable_memory_budget_reference=%s\n' "${rocksdb_memtable_memory_budget}"
  printf 'config_source=%s\n' 'NOFDB_REVISION_ROCKSDB_* with evaluation03-compatible defaults'
  printf 'ycsb_workload_file=%s\n' "${ycsb_workload_file}"
  printf 'ycsb_args_file=%s\n' "${ycsb_args_file}"
  printf 'options_log_copy_policy=%s\n' 'copy OPTIONS-*, LOG*, CURRENT, MANIFEST-* from db_path after run'
  printf 'replicated_bdev_monitor_enabled=%s\n' 'true'
  printf 'replicated_bdev_monitor_dir=%s\n' "${monitor_dir}"
  printf 'per_request_trace_enabled=%s\n' "${trace_enabled}"
  printf 'per_request_trace_sample_rate=%s\n' "${trace_sample_rate}"
  printf 'per_request_trace_max_events=%s\n' "${trace_max_events}"
  printf 'ext4_filesystem_trace_enabled=%s\n' "${ext4_fs_trace_enabled}"
  printf 'recovery_prefill_mode=%s\n' "${recovery_prefill_mode}"
  printf 'recovery_prefill_method=%s\n' 'ycsb_load_only_sync_false_flushwal_flush_on_close'
  printf 'recovery_prefill_compact=%s\n' "${recovery_prefill_compact}"
} >"${rocksdb_config_dir}/rocksdb_config_freeze.meta"

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'client_ip=%s\n' "${client_ip}"
  printf 'transport=%s\n' 'RDMA'
  printf 'replicated_bdev=%s\n' 'ReplicatedBdev0'
  printf 'nbd_device=%s\n' "${nbd_device}"
  printf 'mount_point=%s\n' "${mount_point}"
  printf 'db_path=%s\n' "${db_path}"
  printf 'rocksdb_num=%s\n' "${rocksdb_num}"
  printf 'rocksdb_value_size=%s\n' "${rocksdb_value_size}"
  printf 'rocksdb_key_size=%s\n' "${rocksdb_key_size}"
  printf 'rocksdb_threads=%s\n' "${rocksdb_threads}"
  printf 'rocksdb_total_kv_size=%s\n' "$((rocksdb_key_size + rocksdb_value_size))"
  printf 'rocksdb_config_profile=%s\n' "${rocksdb_config_profile}"
  printf 'ycsb_workload_file=%s\n' "${ycsb_workload_file}"
  printf 'rocksdb_config_freeze_meta=%s\n' "${rocksdb_config_dir}/rocksdb_config_freeze.meta"
  printf 'performance_breakdown_dir=%s\n' "${client_perf_dir}"
  printf 'replicated_bdev_monitor_enabled=%s\n' 'true'
  printf 'replicated_bdev_monitor_dir=%s\n' "${monitor_dir}"
  printf 'per_request_trace_enabled=%s\n' "${trace_enabled}"
  printf 'per_request_trace_dir=%s\n' "${trace_dir}"
  printf 'per_request_trace_sample_rate=%s\n' "${trace_sample_rate}"
  printf 'per_request_trace_max_events=%s\n' "${trace_max_events}"
  printf 'ext4_filesystem_trace_enabled=%s\n' "${ext4_fs_trace_enabled}"
  printf 'client_netdev=%s\n' "${client_netdev:-unresolved}"
  printf 'ycsb_bin=%s\n' "${ycsb_bin}"
  printf 'rocksdb_source=%s\n' "${rocksdb_source}"
  printf 'rocksdb_prefix=%s\n' "${rocksdb_prefix}"
  printf 'formal_data_test=%s\n' "${formal_data_test}"
  printf 'recovery_prefill_mode=%s\n' "${recovery_prefill_mode}"
  printf 'recovery_prefill_method=%s\n' 'ycsb_load_only_sync_false_flushwal_flush_on_close'
  printf 'recovery_prefill_compact=%s\n' "${recovery_prefill_compact}"
  printf 'smoke_status=%s\n' 'PASS'
} >"${client_dir}/ext4_smoke.meta"

echo "EXT4_SMOKE_PASS alias=${alias} db_path=${db_path}"
REMOTE_CLIENT_EXT4
}

NVMF_STARTED_ALIASES=()
NVMF_STARTED_HOSTS=()
NVMF_STARTED_BDFS=()

cleanup_nvmf_targets() {
  local idx attempt stopped
  for idx in "${!NVMF_STARTED_ALIASES[@]}"; do
    stopped="0"
    for attempt in 1 2 3; do
      if remote_stop_nvmf_target "${NVMF_STARTED_ALIASES[$idx]}" \
          "${NVMF_STARTED_HOSTS[$idx]}" \
          "${NVMF_STARTED_BDFS[$idx]}"; then
        stopped="1"
        break
      fi
      sleep 5
    done
    if [[ "${stopped}" != "1" ]]; then
      echo "WARN: failed to stop NVMf target alias=${NVMF_STARTED_ALIASES[$idx]} after retries" >&2
    fi
  done
}

cleanup_revision_storage_targets() {
  cleanup_nvmf_targets
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}" && [[ -n "${SHARED_NOF_TARGET_LOG_ROOT}" ]]; then
    revision_stop_shared_nof_targets "${SHARED_NOF_TARGET_LOG_ROOT}" "${SHARED_NOF_TARGET_COUNT}"
  fi
}

collect_all_results() {
  local host
  for host in "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[@]}"; do
    remote_collect_results "${host}"
  done
}

remote_wait_client_workload_barrier() {
  local host="$1"
  local marker="$2"
  local client_pid="$3"
  local remote
  local ready_path
  remote="$(remote_for_host "${host}")"
  ready_path="${REMOTE_ITER_DIR}/raw/client/ext4_smoke/workload_control/${marker}.ready"
  for _ in $(seq 1 900); do
    if remote_ssh "${remote}" "test -e '${ready_path}'" >/dev/null 2>&1; then
      echo "CLIENT_BARRIER_READY marker=${marker}"
      return 0
    fi
    if ! kill -0 "${client_pid}" >/dev/null 2>&1; then
      wait "${client_pid}"
      return "$?"
    fi
    sleep 1
  done
  echo "timed out waiting for client workload barrier: ${marker}" >&2
  return 88
}

remote_release_client_workload_barrier() {
  local host="$1"
  local marker="$2"
  local remote
  local release_path
  remote="$(remote_for_host "${host}")"
  release_path="${REMOTE_ITER_DIR}/raw/client/ext4_smoke/workload_control/${marker}.release"
  remote_ssh "${remote}" "mkdir -p '$(dirname "${release_path}")' && touch '${release_path}'"
  echo "CLIENT_BARRIER_RELEASED marker=${marker}"
}

reset_all_target_workload_collectors() {
  local workload="$1"
  local idx alias host
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
    echo "TARGET_BREAKDOWN_RESET_SKIPPED shared_nof_targets=1 workload=${workload}"
    return 0
  fi
  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    if [[ "${alias}" == "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" ]]; then
      continue
    fi
    host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
    remote_reset_target_breakdown_metrics "${alias}" "${host}" "${workload}"
  done
}

collect_all_target_workload_collectors() {
  local workload="$1"
  local idx alias host
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
    echo "TARGET_BREAKDOWN_COLLECT_SKIPPED shared_nof_targets=1 workload=${workload}"
    return 0
  fi
  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    if [[ "${alias}" == "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" ]]; then
      continue
    fi
    host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
    remote_collect_target_breakdown_metrics "${alias}" "${host}" "${workload}"
  done
}

run_client_ext4_with_target_workload_windows() {
  local client_alias="$1"
  local client_host="$2"
  local client_ip="$3"
  local client_pid
  local workload
  local before_marker
  local after_marker

  mkdir -p "${LOCAL_ITER_DIR}/raw/client/ext4_smoke"
  remote_run_client_ext4_smoke "${client_alias}" "${client_host}" "${client_ip}" \
    >"${LOCAL_ITER_DIR}/raw/client/ext4_smoke/remote_client_ext4.stdout" \
    2>"${LOCAL_ITER_DIR}/raw/client/ext4_smoke/remote_client_ext4.stderr" &
  client_pid=$!

  for workload in ycsb; do
    before_marker="${workload}_before"
    after_marker="${workload}_after"
    remote_wait_client_workload_barrier "${client_host}" "${before_marker}" "${client_pid}"
    reset_all_target_workload_collectors "${workload}"
    remote_release_client_workload_barrier "${client_host}" "${before_marker}"

    remote_wait_client_workload_barrier "${client_host}" "${after_marker}" "${client_pid}"
    collect_all_target_workload_collectors "${workload}"
    remote_release_client_workload_barrier "${client_host}" "${after_marker}"
  done

  wait "${client_pid}"
}

write_run_manifest() {
  cat >"${LOCAL_ITER_DIR}/run_manifest.meta" <<EOF
experiment_id=${EXPERIMENT_ID}
iteration_id=${ITERATION_ID}
stage=ext4_smoke
transport=${TRANSPORT}
formal_data_test=${FORMAL_DATA_TEST}
spdk_commit=${SPDK_COMMIT}
client_alias=${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}
client_spdk_cpu_mask=${CLIENT_SPDK_CPU_MASK}
target_cpu_mask=${TARGET_CPU_MASK}
target_mem_mb=${TARGET_MEM_MB}
use_shared_nof_targets=${USE_SHARED_NOF_TARGETS}
shared_nof_target_count=${SHARED_NOF_TARGET_COUNT}
shared_nof_spdk_shm_id=${SHARED_NOF_SPDK_SHM_ID}
shared_nof_topology=eval04_split_child_per_frontend
client_spdk_mem_mb=${CLIENT_SPDK_MEM_MB}
nbd_device=${NBD_DEVICE}
mount_point=${MOUNT_POINT}
rocksdb_num=${ROCKSDB_NUM}
rocksdb_value_size=${ROCKSDB_VALUE_SIZE}
rocksdb_key_size=${ROCKSDB_KEY_SIZE}
rocksdb_total_kv_size=$((ROCKSDB_KEY_SIZE + ROCKSDB_VALUE_SIZE))
rocksdb_threads=${ROCKSDB_THREADS}
rocksdb_load_seconds=${ROCKSDB_LOAD_SECONDS}
rocksdb_load_only=${ROCKSDB_LOAD_ONLY}
rocksdb_config_profile=${ROCKSDB_CONFIG_PROFILE}
rocksdb_sync=${ROCKSDB_SYNC}
rocksdb_use_fsync=${ROCKSDB_USE_FSYNC}
rocksdb_disable_wal=${ROCKSDB_DISABLE_WAL}
rocksdb_compression_type=${ROCKSDB_COMPRESSION_TYPE}
rocksdb_min_level_to_compress=${ROCKSDB_MIN_LEVEL_TO_COMPRESS}
rocksdb_max_background_jobs=${ROCKSDB_MAX_BACKGROUND_JOBS}
rocksdb_num_low_pri_threads=${ROCKSDB_NUM_LOW_PRI_THREADS}
rocksdb_num_high_pri_threads=${ROCKSDB_NUM_HIGH_PRI_THREADS}
rocksdb_num_bottom_pri_threads=${ROCKSDB_NUM_BOTTOM_PRI_THREADS}
rocksdb_memtable_memory_budget_reference=${ROCKSDB_MEMTABLE_MEMORY_BUDGET}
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
rocksdb_compaction_style=${ROCKSDB_COMPACTION_STYLE}
rocksdb_use_direct_reads=${ROCKSDB_USE_DIRECT_READS}
rocksdb_use_direct_io_for_flush_and_compaction=${ROCKSDB_USE_DIRECT_IO_FOR_FLUSH_AND_COMPACTION}
rocksdb_cache_size=${ROCKSDB_CACHE_SIZE}
rocksdb_block_size=${ROCKSDB_BLOCK_SIZE}
rocksdb_bloom_bits=${ROCKSDB_BLOOM_BITS}
rocksdb_row_cache_size=${ROCKSDB_ROW_CACHE_SIZE}
rocksdb_compressed_cache_size=${ROCKSDB_COMPRESSED_CACHE_SIZE}
rocksdb_bytes_per_sync=${ROCKSDB_BYTES_PER_SYNC}
rocksdb_wal_bytes_per_sync=${ROCKSDB_WAL_BYTES_PER_SYNC}
rocksdb_open_files=${ROCKSDB_OPEN_FILES}
rocksdb_stats_level=${ROCKSDB_STATS_LEVEL}
recovery_prefill_mode=${RECOVERY_PREFILL_MODE}
recovery_prefill_method=ycsb_load_only_sync_false_flushwal_flush_on_close
recovery_prefill_compact=${RECOVERY_PREFILL_COMPACT}
rocksdb_source=native RocksDB v7.0.1 isolated source/prefix
rocksdb_forbidden_source=deps/rocksdb-nofdb
performance_breakdown_collectors=enabled
performance_breakdown_design=doc/revision/experiments/01_replicated_bdev_feasibility_validation/performance_breakdown_design.md
replicated_bdev_monitor_enabled=true
replicated_bdev_monitor_design=doc/revision/experiments/01_replicated_bdev_feasibility_validation/baseline_attribution_monitoring_design.md
per_request_trace_enabled=${TRACE_ENABLED}
per_request_trace_sample_rate=${TRACE_SAMPLE_RATE}
per_request_trace_max_events=${TRACE_MAX_EVENTS}
per_request_trace_design=doc/revision/experiments/01_replicated_bdev_feasibility_validation/per_request_trace_design.md
ext4_filesystem_trace_enabled=${EXT4_FS_TRACE_ENABLED}
ext4_filesystem_trace_semantics=diagnostic_tracefs_ext4_jbd2_block_events
EOF
}

trap 'cleanup_revision_storage_targets; collect_all_results; write_run_manifest' EXIT

echo "EXT4_SMOKE iteration=${ITERATION_ID}"
echo "EXT4_SMOKE local_data=${LOCAL_ITER_DIR}"
echo "EXT4_SMOKE remote_data=${REMOTE_ITER_DIR}"

for host in "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[@]}"; do
  remote_prepare_iteration_dir "${host}"
done

client_alias="${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}"
client_host="${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[0]}"
client_ip="$(nofdb_revision_internal_ip_for_alias "${client_alias}")"

remote_native_rocksdb_gate "${client_alias}" "${client_host}"
remote_check_spdk_ext4_build "${client_alias}" "${client_host}"

for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
  alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
  host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
  ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$idx]}"
  bdf="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_DATA_BDFS[$idx]}"
  nofdb_revision_require_node_data_bdf "ext4_target" "${alias}" "${bdf}"
  remote_preflight_rdma_device "${alias}" "${host}" "${ip}"
  remote_check_spdk_ext4_build "${alias}" "${host}"
  remote_prepare_data_bdf_for_spdk "${alias}" "${host}" "${bdf}" "ext4"
done

if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
  SHARED_NOF_TARGET_LOG_ROOT="${REMOTE_ITER_DIR}/raw/shared_nof_targets"
  revision_start_shared_nof_targets "${SHARED_NOF_TARGET_LOG_ROOT}" "${SHARED_NOF_TARGET_COUNT}"
else
  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    if [[ "${alias}" == "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" ]]; then
      continue
    fi
    host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
    ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$idx]}"
    bdf="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_DATA_BDFS[$idx]}"
    target_idx="$((idx + 1))"
    NVMF_STARTED_ALIASES+=("${alias}")
    NVMF_STARTED_HOSTS+=("${host}")
    NVMF_STARTED_BDFS+=("${bdf}")
    remote_start_nvmf_target "${alias}" "${host}" "${ip}" "${bdf}" "${target_idx}"
  done
fi

run_client_ext4_with_target_workload_windows "${client_alias}" "${client_host}" "${client_ip}"

for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
  alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
  if [[ "${alias}" == "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" ]]; then
    continue
  fi
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
    continue
  fi
  host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
  remote_collect_target_breakdown_metrics "${alias}" "${host}"
done

cleanup_revision_storage_targets
NVMF_STARTED_ALIASES=()
NVMF_STARTED_HOSTS=()
NVMF_STARTED_BDFS=()
SHARED_NOF_TARGET_LOG_ROOT=""
trap - EXIT

collect_all_results
write_run_manifest

echo "EXT4_SMOKE_PASS iteration=${ITERATION_ID}"
echo "EXT4_SMOKE_DATA ${LOCAL_ITER_DIR}"

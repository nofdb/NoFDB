#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/setup/revision/config.cloudlab"

EXPERIMENT_ID="02_rocksdb_replicated_block_motivation"
ITERATION_PREFIX="${1:-$(date +%Y%m%d)_m1_filesystem_diagnostic}"
RUNTIME_SEC="${NOFDB_REVISION_M1_DIAGNOSTIC_RUNTIME_SEC:-5}"
RECORD_COUNT="${NOFDB_REVISION_M1_RECORD_COUNT:-1000000}"
KEY_SIZE="${NOFDB_REVISION_M1_KEY_SIZE:-24}"
VALUE_SIZE="${NOFDB_REVISION_M1_VALUE_SIZE:-4072}"

LOCAL_GROUP_DIR="${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/iterations/${ITERATION_PREFIX}"

remote_for_host() {
  local host="$1"
  printf '%s@%s\n' "${NOFDB_REVISION_USER}" "${host}"
}

sync_code_to_nodes() {
  local host remote
  for host in "${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[@]}"; do
    remote="$(remote_for_host "${host}")"
    ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" \
      "cd '${NOFDB_REVISION_REMOTE_REPO}' && \
       git fetch origin main && \
       git checkout main && \
       git pull --ff-only origin main && \
       git submodule update --init --recursive deps/spdk-nofdb deps/ycsb-nofdb"
  done
  return 0

  for host in "${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[@]}"; do
    remote="$(remote_for_host "${host}")"
    ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" \
      "mkdir -p \
        '${NOFDB_REVISION_REMOTE_REPO}/deps' \
        '${NOFDB_REVISION_REMOTE_REPO}/deps/spdk-nofdb/include/spdk' \
        '${NOFDB_REVISION_REMOTE_REPO}/deps/spdk-nofdb/lib/blobfs' \
        '${NOFDB_REVISION_REMOTE_REPO}/deps/spdk-nofdb/doc' \
        '${NOFDB_REVISION_REMOTE_REPO}/src/storage' \
        '${NOFDB_REVISION_REMOTE_REPO}/test/revision'"
    rsync -az --delete --exclude '.git' \
      "${REPO_ROOT}/deps/ycsb-nofdb/" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/deps/ycsb-nofdb/"
    rsync -az \
      "${REPO_ROOT}/deps/spdk-nofdb/include/spdk/blobfs.h" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/deps/spdk-nofdb/include/spdk/blobfs.h"
    rsync -az \
      "${REPO_ROOT}/deps/spdk-nofdb/lib/blobfs/blobfs.c" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/deps/spdk-nofdb/lib/blobfs/blobfs.c"
    rsync -az \
      "${REPO_ROOT}/deps/spdk-nofdb/lib/blobfs/spdk_blobfs.map" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/deps/spdk-nofdb/lib/blobfs/spdk_blobfs.map"
    rsync -az \
      "${REPO_ROOT}/deps/spdk-nofdb/doc/nofdb_extensions.md" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/deps/spdk-nofdb/doc/nofdb_extensions.md"
    rsync -az --delete \
      "${REPO_ROOT}/src/storage/rocksdb_env_monitor/" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/src/storage/rocksdb_env_monitor/"
    rsync -az --delete \
      "${REPO_ROOT}/src/storage/blobfs_rocksdb/" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/src/storage/blobfs_rocksdb/"
    rsync -az --delete \
      "${REPO_ROOT}/src/storage/replicated_bdev/" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/src/storage/replicated_bdev/"
    rsync -az \
      "${REPO_ROOT}/src/storage/README.md" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/src/storage/README.md"
    rsync -az --delete \
      "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/" \
      "${remote}:${NOFDB_REVISION_REMOTE_REPO}/test/revision/01_replicated_bdev_feasibility_validation/"
  done
}

run_ext4_diagnostic() {
  NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE="${EXPERIMENT_ID}" \
  NOFDB_REVISION_ROCKSDB_RECORD_COUNT="${RECORD_COUNT}" \
  NOFDB_REVISION_ROCKSDB_KEY_SIZE="${KEY_SIZE}" \
  NOFDB_REVISION_ROCKSDB_VALUE_SIZE="${VALUE_SIZE}" \
  NOFDB_REVISION_ROCKSDB_THREADS="1" \
  NOFDB_REVISION_ROCKSDB_LOAD_SECONDS="${RUNTIME_SEC}" \
  NOFDB_REVISION_ROCKSDB_LOAD_ONLY="true" \
  NOFDB_REVISION_ROCKSDB_SYNC="true" \
  NOFDB_REVISION_ROCKSDB_USE_FSYNC="false" \
  NOFDB_REVISION_EXT4_FORMAL_DATA_TEST="YES" \
  NOFDB_REVISION_EXT4_TRACE="0" \
  NOFDB_REVISION_EXT4_FS_TRACE="1" \
  NOFDB_REVISION_EXT4_SYNC_WINDOW_TRACE="${NOFDB_REVISION_M1_EXT4_SYNC_WINDOW_TRACE:-1}" \
    "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/stages/04_ext4_rocksdb_smoke.sh" \
      "${ITERATION_PREFIX}_ext4"
}

run_blobfs_diagnostic() {
  NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE="${EXPERIMENT_ID}" \
  NOFDB_REVISION_BLOBFS_RUN_KIND="formal" \
  NOFDB_REVISION_BLOBFS_M1_LOAD_ONLY="true" \
  NOFDB_REVISION_ROCKSDB_RECORD_COUNT="${RECORD_COUNT}" \
  NOFDB_REVISION_BLOBFS_RECORD_COUNT="${RECORD_COUNT}" \
  NOFDB_REVISION_ROCKSDB_KEY_SIZE="${KEY_SIZE}" \
  NOFDB_REVISION_ROCKSDB_VALUE_SIZE="${VALUE_SIZE}" \
  NOFDB_REVISION_ROCKSDB_THREADS="1" \
  NOFDB_REVISION_ROCKSDB_LOAD_SECONDS="${RUNTIME_SEC}" \
  NOFDB_REVISION_ROCKSDB_SYNC="true" \
  NOFDB_REVISION_BLOBFS_FORCE_SPDK_REBUILD="1" \
  NOFDB_REVISION_BLOBFS_LOAD_PROCESS_TIMEOUT_SECONDS="$((RUNTIME_SEC + 180))" \
    "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/stages/05_blobfs_rocksdb_direct_smoke.sh" \
      "${ITERATION_PREFIX}_blobfs" replicated
}

normalize_diagnostic() {
  mkdir -p "${LOCAL_GROUP_DIR}/metrics"
  python3 "${REPO_ROOT}/test/revision/${EXPERIMENT_ID}/tools/normalize_m1_filesystem_diagnostic.py" \
    --repo-root "${REPO_ROOT}" \
    --iteration-prefix "${ITERATION_PREFIX}"
}

mkdir -p "${LOCAL_GROUP_DIR}"
{
  printf 'experiment_id=%s\n' "${EXPERIMENT_ID}"
  printf 'iteration_prefix=%s\n' "${ITERATION_PREFIX}"
  printf 'runtime_sec=%s\n' "${RUNTIME_SEC}"
  printf 'record_count=%s\n' "${RECORD_COUNT}"
  printf 'key_size=%s\n' "${KEY_SIZE}"
  printf 'value_size=%s\n' "${VALUE_SIZE}"
  printf 'kv_size=%s\n' "$((KEY_SIZE + VALUE_SIZE))"
  printf 'diagnostic_scope=%s\n' 'ext4_blobfs_foreground_filesystem_path'
  printf 'paper_current_eligible=%s\n' 'no'
} >"${LOCAL_GROUP_DIR}/diagnostic_run.meta"

sync_code_to_nodes
run_ext4_diagnostic
run_blobfs_diagnostic
normalize_diagnostic

echo "M1_FILESYSTEM_DIAGNOSTIC_DONE ${LOCAL_GROUP_DIR}"

#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/setup/revision/config.cloudlab"

EXPERIMENT_ID="02_rocksdb_replicated_block_motivation"
ITERATION_PREFIX="${1:-$(date +%Y%m%d)_m1_latency_breakdown_formal}"
RUNTIME_SEC="${NOFDB_REVISION_M1_RUNTIME_SEC:-20}"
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

run_bdev_write() {
  NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE="${EXPERIMENT_ID}" \
  NOFDB_REVISION_BDEV_GATE_JOBS="1" \
  NOFDB_REVISION_BDEV_GATE_WORKLOADS="write" \
  NOFDB_REVISION_BDEV_GATE_RUNTIME_SEC="${RUNTIME_SEC}" \
  NOFDB_REVISION_BDEV_GATE_RAMP_SEC="0" \
  NOFDB_REVISION_BDEV_GATE_FIO_EXTRA_GLOBAL="" \
    "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/stages/03_bdev_performance_gate.sh" \
      "${ITERATION_PREFIX}_bdev_write" replicated-full
}

run_bdev_durable() {
  NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE="${EXPERIMENT_ID}" \
  NOFDB_REVISION_BDEV_GATE_JOBS="1" \
  NOFDB_REVISION_BDEV_GATE_WORKLOADS="write" \
  NOFDB_REVISION_BDEV_GATE_RUNTIME_SEC="${RUNTIME_SEC}" \
  NOFDB_REVISION_BDEV_GATE_RAMP_SEC="0" \
  NOFDB_REVISION_BDEV_GATE_FIO_EXTRA_GLOBAL="fsync=1" \
    "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/stages/03_bdev_performance_gate.sh" \
      "${ITERATION_PREFIX}_bdev_durable" replicated-full
}

run_ext4() {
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
  NOFDB_REVISION_EXT4_FS_TRACE="1" \
  NOFDB_REVISION_EXT4_SYNC_WINDOW_TRACE="${NOFDB_REVISION_M1_EXT4_SYNC_WINDOW_TRACE:-1}" \
    "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/stages/04_ext4_rocksdb_smoke.sh" \
      "${ITERATION_PREFIX}_ext4"
}

run_blobfs() {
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

normalize_and_plot() {
  mkdir -p "${LOCAL_GROUP_DIR}/metrics" \
    "${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/paper_current" \
    "${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/paper_current/figures" \
    "${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/paper_current/scratch_svg" \
    "${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/paper_current/tables"

  python3 "${REPO_ROOT}/test/revision/${EXPERIMENT_ID}/tools/normalize_m1_latency_breakdown.py" \
    --repo-root "${REPO_ROOT}" \
    --iteration-prefix "${ITERATION_PREFIX}"
  python3 "${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/scripts/plot_m1_latency_breakdown.py" \
    --repo-root "${REPO_ROOT}" \
    --iteration-prefix "${ITERATION_PREFIX}"
}

mkdir -p "${LOCAL_GROUP_DIR}"
sync_code_to_nodes
run_bdev_write
run_bdev_durable
run_ext4
run_blobfs
normalize_and_plot

echo "M1_LATENCY_BREAKDOWN_FORMAL_DONE ${LOCAL_GROUP_DIR}"

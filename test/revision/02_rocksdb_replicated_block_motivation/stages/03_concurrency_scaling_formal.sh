#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/setup/revision/config.cloudlab"

EXPERIMENT_ID="02_rocksdb_replicated_block_motivation"
ITERATION_PREFIX="${1:-$(date +%Y%m%d)_m2_concurrency_scaling_formal}"
THREADS="${NOFDB_REVISION_M2_THREADS:-1 2 3 4 5 6 7 8}"
RUNTIME_SEC="${NOFDB_REVISION_M2_RUNTIME_SEC:-20}"
RECORD_COUNT="${NOFDB_REVISION_M2_RECORD_COUNT:-10000000}"
KEY_SIZE="${NOFDB_REVISION_M2_KEY_SIZE:-24}"
VALUE_SIZE="${NOFDB_REVISION_M2_VALUE_SIZE:-4072}"
SKIP_REP_BDEV="${NOFDB_REVISION_M2_SKIP_REP_BDEV:-0}"
SKIP_EXT4="${NOFDB_REVISION_M2_SKIP_EXT4:-0}"
SKIP_BLOBFS="${NOFDB_REVISION_M2_SKIP_BLOBFS:-0}"
RECOVER_RDMA_BEFORE_EACH_RUN="${NOFDB_REVISION_M2_RECOVER_RDMA_BEFORE_EACH_RUN:-1}"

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

run_rep_bdev() {
  recover_internal_hcas
  NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE="${EXPERIMENT_ID}" \
  NOFDB_REVISION_BDEV_GATE_JOBS="${THREADS}" \
  NOFDB_REVISION_BDEV_GATE_WORKLOADS="write" \
  NOFDB_REVISION_BDEV_GATE_RUNTIME_SEC="${RUNTIME_SEC}" \
  NOFDB_REVISION_BDEV_GATE_RAMP_SEC="0" \
  NOFDB_REVISION_BDEV_GATE_FIO_EXTRA_GLOBAL="" \
    "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/stages/03_bdev_performance_gate.sh" \
      "${ITERATION_PREFIX}_rep_bdev" replicated-full
}

run_ext4_thread() {
  local threads="$1"
  recover_internal_hcas
  NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE="${EXPERIMENT_ID}" \
  NOFDB_REVISION_ROCKSDB_RECORD_COUNT="${RECORD_COUNT}" \
  NOFDB_REVISION_ROCKSDB_KEY_SIZE="${KEY_SIZE}" \
  NOFDB_REVISION_ROCKSDB_VALUE_SIZE="${VALUE_SIZE}" \
  NOFDB_REVISION_ROCKSDB_THREADS="${threads}" \
  NOFDB_REVISION_ROCKSDB_LOAD_SECONDS="${RUNTIME_SEC}" \
  NOFDB_REVISION_ROCKSDB_LOAD_ONLY="true" \
  NOFDB_REVISION_ROCKSDB_SYNC="true" \
  NOFDB_REVISION_ROCKSDB_USE_FSYNC="false" \
  NOFDB_REVISION_EXT4_FORMAL_DATA_TEST="YES" \
  NOFDB_REVISION_EXT4_FS_TRACE="0" \
  NOFDB_REVISION_EXT4_SYNC_WINDOW_TRACE="0" \
    "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/stages/04_ext4_rocksdb_smoke.sh" \
      "${ITERATION_PREFIX}_ext4_t${threads}"
}

run_blobfs_thread() {
  local threads="$1"
  recover_internal_hcas
  NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE="${EXPERIMENT_ID}" \
  NOFDB_REVISION_BLOBFS_RUN_KIND="formal" \
  NOFDB_REVISION_BLOBFS_M1_LOAD_ONLY="true" \
  NOFDB_REVISION_ROCKSDB_RECORD_COUNT="${RECORD_COUNT}" \
  NOFDB_REVISION_BLOBFS_RECORD_COUNT="${RECORD_COUNT}" \
  NOFDB_REVISION_ROCKSDB_KEY_SIZE="${KEY_SIZE}" \
  NOFDB_REVISION_ROCKSDB_VALUE_SIZE="${VALUE_SIZE}" \
  NOFDB_REVISION_ROCKSDB_THREADS="${threads}" \
  NOFDB_REVISION_ROCKSDB_LOAD_SECONDS="${RUNTIME_SEC}" \
  NOFDB_REVISION_ROCKSDB_SYNC="true" \
  NOFDB_REVISION_BLOBFS_FORCE_SPDK_REBUILD="${NOFDB_REVISION_M2_BLOBFS_FORCE_SPDK_REBUILD:-0}" \
  NOFDB_REVISION_BLOBFS_LOAD_PROCESS_TIMEOUT_SECONDS="$((RUNTIME_SEC + 180))" \
    "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/stages/05_blobfs_rocksdb_direct_smoke.sh" \
      "${ITERATION_PREFIX}_blobfs_t${threads}" replicated
}

normalize_and_plot() {
  mkdir -p "${LOCAL_GROUP_DIR}/metrics" \
    "${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/paper_current" \
    "${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/paper_current/figures" \
    "${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/paper_current/scratch_svg" \
    "${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/paper_current/tables"

  python3 "${REPO_ROOT}/test/revision/${EXPERIMENT_ID}/tools/normalize_m2_concurrency_scaling.py" \
    --repo-root "${REPO_ROOT}" \
    --iteration-prefix "${ITERATION_PREFIX}"
  python3 "${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/scripts/plot_m2_concurrency_scaling.py" \
    --repo-root "${REPO_ROOT}" \
    --iteration-prefix "${ITERATION_PREFIX}"
}

recover_internal_hca() {
  local alias="$1"
  local host="$2"
  local ip="$3"
  local rdma_dev="$4"
  local rdma_bdf="$5"
  local remote
  remote="$(remote_for_host "${host}")"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${ip}' \
    '${rdma_dev}' \
    '${rdma_bdf}'" <<'REMOTE_RECOVER_RDMA'
set -euo pipefail
alias="$1"
ip="$2"
rdma_dev="$3"
rdma_bdf="$4"

sudo devlink health recover "pci/${rdma_bdf}" reporter fw_fatal >/tmp/nofdb_revision_devlink_recover.log 2>&1 || true
sleep 2

if ! ibv_devinfo -d "${rdma_dev}" >/tmp/nofdb_revision_ibv_before.log 2>&1; then
  if [[ -e "/sys/bus/pci/devices/${rdma_bdf}/driver/unbind" ]]; then
    echo "${rdma_bdf}" | sudo tee "/sys/bus/pci/devices/${rdma_bdf}/driver/unbind" >/dev/null
    sleep 3
  fi
  sudo modprobe mlx5_core || true
  sudo modprobe mlx5_ib || true
  echo "${rdma_bdf}" | sudo tee /sys/bus/pci/drivers/mlx5_core/bind >/dev/null
  sleep 6
fi

netdev="$(ls "/sys/bus/pci/devices/${rdma_bdf}/net" | head -1)"
sudo ip link set dev "${netdev}" up
sudo ip addr flush dev "${netdev}"
sudo ip addr add "${ip}/24" dev "${netdev}"
sleep 2

rdma link show > /tmp/nofdb_revision_rdma_link_after.log 2>&1
ibv_devinfo -d "${rdma_dev}" > /tmp/nofdb_revision_ibv_after.log 2>&1
grep -q 'PORT_ACTIVE' /tmp/nofdb_revision_ibv_after.log
printf 'M2_RDMA_RECOVERY_PASS alias=%s ip=%s rdma_dev=%s rdma_bdf=%s netdev=%s\n' \
  "${alias}" "${ip}" "${rdma_dev}" "${rdma_bdf}" "${netdev}"
REMOTE_RECOVER_RDMA
}

recover_internal_hcas() {
  local idx alias host ip rdma_dev rdma_bdf
  if [[ "${RECOVER_RDMA_BEFORE_EACH_RUN}" != "1" ]]; then
    return 0
  fi
  for idx in "${!NOFDB_REVISION_BDEV_GATE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NODE_ALIASES[$idx]}"
    host="${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[$idx]}"
    ip="${NOFDB_REVISION_BDEV_GATE_NODE_IPS[$idx]}"
    rdma_dev="$(nofdb_revision_internal_rdma_dev_for_alias "${alias}")"
    rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${alias}")"
    recover_internal_hca "${alias}" "${host}" "${ip}" "${rdma_dev}" "${rdma_bdf}"
  done
}

mkdir -p "${LOCAL_GROUP_DIR}"
{
  printf 'experiment_id=%s\n' "${EXPERIMENT_ID}"
  printf 'iteration_prefix=%s\n' "${ITERATION_PREFIX}"
  printf 'stage=m2_concurrency_scaling_formal\n'
  printf 'threads=%s\n' "${THREADS}"
  printf 'runtime_sec=%s\n' "${RUNTIME_SEC}"
  printf 'record_count=%s\n' "${RECORD_COUNT}"
  printf 'key_size=%s\n' "${KEY_SIZE}"
  printf 'value_size=%s\n' "${VALUE_SIZE}"
  printf 'rep_bdev_flush=false\n'
  printf 'y_axis=throughput_kops\n'
  printf 'skip_rep_bdev=%s\n' "${SKIP_REP_BDEV}"
  printf 'skip_ext4=%s\n' "${SKIP_EXT4}"
  printf 'skip_blobfs=%s\n' "${SKIP_BLOBFS}"
  printf 'recover_rdma_before_each_run=%s\n' "${RECOVER_RDMA_BEFORE_EACH_RUN}"
} >"${LOCAL_GROUP_DIR}/scaling_run.meta"

sync_code_to_nodes
if [[ "${SKIP_REP_BDEV}" != "1" ]]; then
  run_rep_bdev
else
  echo "M2_SKIP rep_bdev"
fi
if [[ "${SKIP_EXT4}" != "1" ]]; then
  for threads in ${THREADS}; do
    run_ext4_thread "${threads}"
  done
else
  echo "M2_SKIP ext4"
fi
if [[ "${SKIP_BLOBFS}" != "1" ]]; then
  for threads in ${THREADS}; do
    run_blobfs_thread "${threads}"
  done
else
  echo "M2_SKIP blobfs"
fi
normalize_and_plot

echo "M2_CONCURRENCY_SCALING_FORMAL_DONE ${LOCAL_GROUP_DIR}"

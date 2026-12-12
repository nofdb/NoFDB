#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

usage() {
  cat <<'USAGE'
Usage:
  run_topology_fixed_four_methods.sh [RUN_PREFIX]

Retest the topology-fixed Evaluation 04 methods:
  - NoFDB TCP
  - NoFDB RDMA
  - bRPC+RocksDB+BlobFS+rep-bdev RDMA
  - bRPC+RocksDB+ext4+rep-bdev RDMA

The driver intentionally excludes RubbleDB and bRPC+RocksDB RPC-rep.
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi
if [[ "${1:-}" == -* ]]; then
  usage >&2
  printf 'ERROR: unknown option or invalid RUN_PREFIX: %s\n' "$1" >&2
  exit 2
fi

RUN_PREFIX="${1:-$(date -u +%Y%m%d_eval04_topology_fixed_four_methods)}"
DRIVER_DIR="$SCRIPT_DIR/../../../data/evaluation/04_overall_performance/drivers/$RUN_PREFIX"
mkdir -p "$DRIVER_DIR"

ts() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

run_eval() {
  local label="$1"
  local config="$2"
  local run_id="$3"
  local log="$DRIVER_DIR/${run_id}.driver.log"
  printf '[%s] start %s config=%s run_id=%s log=%s\n' "$(ts)" "$label" "$config" "$run_id" "$log"
  (
    cd "$SCRIPT_DIR"
    ./run.sh --config "$config" --run-id "$run_id"
  ) >"$log" 2>&1
  printf '[%s] done %s run_id=%s\n' "$(ts)" "$label" "$run_id"
}

run_prewrite() {
  local label="$1"
  local config="$2"
  local round_id="$3"
  local log="$DRIVER_DIR/${round_id}.prewrite.log"
  printf '[%s] prewrite start %s config=%s round_id=%s log=%s\n' "$(ts)" "$label" "$config" "$round_id" "$log"
  (
    cd "$SCRIPT_DIR/../../.."
    NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME \
      ./setup/evaluation/prewrite_devices.sh --config "$config" --round-id "$round_id"
  ) >"$log" 2>&1
  printf '[%s] prewrite done %s round_id=%s\n' "$(ts)" "$label" "$round_id"
}

run_mount_prewrite() {
  local label="$1"
  local config="$2"
  local round_id="$3"
  local log="$DRIVER_DIR/${round_id}.mount_prewrite.log"
  printf '[%s] mount-prewrite start %s config=%s log=%s\n' "$(ts)" "$label" "$config" "$log"
  (
    cd "$SCRIPT_DIR/../../.."
    NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME \
      ./setup/evaluation/mount_prewrite_devices.sh --config "$config"
  ) >"$log" 2>&1
  printf '[%s] mount-prewrite done %s\n' "$(ts)" "$label"
}

run_tcp_pool() {
  run_prewrite "tcp-pool" \
    "$SCRIPT_DIR/config.nofdb_full_rpc_tcp_matrix.cloudlab" \
    "${RUN_PREFIX}_tcp_pool"

  run_eval "tcp-pool/nofdb-tcp" \
    "$SCRIPT_DIR/config.nofdb_full_rpc_tcp_matrix.cloudlab" \
    "${RUN_PREFIX}_nofdb_tcp_r01"
}

run_rdma_pool() {
  run_prewrite "rdma-pool" \
    "$SCRIPT_DIR/config.nofdb_full_rpc_rdma_matrix.cloudlab" \
    "${RUN_PREFIX}_rdma_pool"

  run_eval "rdma-pool/nofdb-rdma" \
    "$SCRIPT_DIR/config.nofdb_full_rpc_rdma_matrix.cloudlab" \
    "${RUN_PREFIX}_nofdb_rdma_r01"

  run_mount_prewrite "rdma-pool-storage" \
    "$SCRIPT_DIR/config.brpc_rocksdb_storage_stack_pool_matrix.cloudlab" \
    "${RUN_PREFIX}_rdma_pool_storage"

  run_eval "rdma-pool/brpc-storage-rep-bdev-rdma" \
    "$SCRIPT_DIR/config.brpc_rocksdb_storage_stack_pool_matrix.cloudlab" \
    "${RUN_PREFIX}_storage_r01"
}

{
  printf 'run_prefix=%s\n' "$RUN_PREFIX"
  printf 'driver_dir=%s\n' "$DRIVER_DIR"
  printf 'purpose=eval04_topology_fixed_four_methods\n'
  printf 'tcp_pool=node0-node3:nofdb_tcp\n'
  printf 'rdma_pool=node4-node7:nofdb_rdma,brpc_rocksdb_blobfs_rep_bdev_rdma,brpc_rocksdb_ext4_rep_bdev_rdma\n'
  printf 'excluded_methods=rubbledb,brpc_rocksdb_rdma_rpc_rep\n'
  printf 'topology_rule=NoFDB and storage-replicated bRPC baselines use fixed three frontends; RF controls storage replica count only\n'
  printf 'execution_order=prewrite once per pool; run NoFDB before storage baselines\n'
  printf 'started_at=%s\n' "$(ts)"
} >"$DRIVER_DIR/driver.meta"

run_tcp_pool >"$DRIVER_DIR/tcp_pool.log" 2>&1 &
tcp_pid=$!
run_rdma_pool >"$DRIVER_DIR/rdma_pool.log" 2>&1 &
rdma_pid=$!

printf '%s\n' "$tcp_pid" >"$DRIVER_DIR/tcp_pool.pid"
printf '%s\n' "$rdma_pid" >"$DRIVER_DIR/rdma_pool.pid"

rc=0
wait "$tcp_pid" || rc=$?
wait "$rdma_pid" || rc=$?

{
  printf 'finished_at=%s\n' "$(ts)"
  printf 'exit_code=%s\n' "$rc"
} >>"$DRIVER_DIR/driver.meta"

exit "$rc"

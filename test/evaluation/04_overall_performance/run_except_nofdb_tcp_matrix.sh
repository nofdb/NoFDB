#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RUN_PREFIX="${1:-$(date -u +%Y%m%d_eval04_except_nofdb_tcp_matrix)}"
TRIALS="${NOFDB_EVAL_EXCEPT_TCP_TRIALS:-3}"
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
  local trial run_id
  run_prewrite "tcp-pool" \
    "$SCRIPT_DIR/config.baselines_fixed1m_power2_cd_only.cloudlab" \
    "${RUN_PREFIX}_tcp_pool"
  for trial in $(seq 1 "$TRIALS"); do
    run_mount_prewrite "tcp-pool-trial$(printf '%02d' "$trial")" \
      "$SCRIPT_DIR/config.baselines_fixed1m_power2_cd_only.cloudlab" \
      "${RUN_PREFIX}_tcp_pool_t$(printf '%02d' "$trial")"

    run_id="${RUN_PREFIX}_cassandra_depart_r$(printf '%02d' "$trial")"
    run_eval "tcp-pool/cassandra-depart" \
      "$SCRIPT_DIR/config.baselines_fixed1m_power2_cd_only.cloudlab" "$run_id"

    run_id="${RUN_PREFIX}_rubbledb_r$(printf '%02d' "$trial")"
    run_eval "tcp-pool/rubbledb" \
      "$SCRIPT_DIR/config.baselines_fixed1m_power2_rubbledb_only.cloudlab" "$run_id"
  done
}

run_rdma_pool() {
  local trial run_id
  run_prewrite "rdma-pool" \
    "$SCRIPT_DIR/config.nofdb_full_rpc_rdma_matrix.cloudlab" \
    "${RUN_PREFIX}_rdma_pool"
  for trial in $(seq 1 "$TRIALS"); do
    run_mount_prewrite "rdma-pool-trial$(printf '%02d' "$trial")" \
      "$SCRIPT_DIR/config.brpc_rocksdb_rpc_rep_rdma_pool.cloudlab" \
      "${RUN_PREFIX}_rdma_pool_t$(printf '%02d' "$trial")"

    run_id="${RUN_PREFIX}_nofdb_rdma_r$(printf '%02d' "$trial")"
    run_eval "rdma-pool/nofdb-rdma" \
      "$SCRIPT_DIR/config.nofdb_full_rpc_rdma_matrix.cloudlab" "$run_id"

    run_id="${RUN_PREFIX}_brpc_rpc_rep_r$(printf '%02d' "$trial")"
    run_eval "rdma-pool/brpc-rpc-rep-rdma" \
      "$SCRIPT_DIR/config.brpc_rocksdb_rpc_rep_baseline_pool_matrix.cloudlab" "$run_id"

    run_id="${RUN_PREFIX}_storage_r$(printf '%02d' "$trial")"
    run_eval "rdma-pool/brpc-storage-rep-bdev-rdma" \
      "$SCRIPT_DIR/config.brpc_rocksdb_storage_stack_pool_matrix.cloudlab" "$run_id"
  done
}

{
  printf 'run_prefix=%s\n' "$RUN_PREFIX"
  printf 'trials=%s\n' "$TRIALS"
  printf 'driver_dir=%s\n' "$DRIVER_DIR"
  printf 'excluded_method=nofdb_tcp\n'
  printf 'tcp_pool=node0-node3:cassandra,depart,rubbledb\n'
  printf 'rdma_pool=node4-node7:nofdb_rdma,brpc_rpc_rep_rdma,brpc_storage_rep_bdev_rdma\n'
  printf 'execution_order=run NoFDB first in each pool, then run same-pool baselines\n'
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

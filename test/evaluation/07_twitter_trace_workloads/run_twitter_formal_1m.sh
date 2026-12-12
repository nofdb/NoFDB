#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
RUN_PREFIX="${1:-$(date -u +%Y%m%d_eval07_twitter_formal_1m)}"
POOL_FILTER="${2:-both}"
DRIVER_DIR="$SCRIPT_DIR/../../../data/evaluation/07_twitter_trace_workloads/drivers/$RUN_PREFIX"
mkdir -p "$DRIVER_DIR"

case "$POOL_FILTER" in
  tcp|rdma|both)
    ;;
  *)
    echo "usage: $0 [RUN_PREFIX] [tcp|rdma|both]" >&2
    exit 2
    ;;
esac

ts() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

run_twitter_eval() {
  local label="$1"
  local config="$2"
  local run_id="$3"
  local log="$DRIVER_DIR/${run_id}.driver.log"
  printf '[%s] start %s config=%s run_id=%s log=%s\n' "$(ts)" "$label" "$config" "$run_id" "$log"
  (
    cd "$SCRIPT_DIR"
    ./run_twitter.sh --config "$config" --run-id "$run_id"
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
    cd "$REPO_ROOT"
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
    cd "$REPO_ROOT"
    NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME \
      ./setup/evaluation/mount_prewrite_devices.sh --config "$config"
  ) >"$log" 2>&1
  printf '[%s] mount-prewrite done %s\n' "$(ts)" "$label"
}

prepare_output_root() (
  local config="$1"
  local label="$2"
  local host seen
  local -a hosts=()

  source "$config"
  export NOFDB_EVAL_REPO_ROOT="$REPO_ROOT"
  source "$REPO_ROOT/test/evaluation/common/cloudlab_common.sh"

  [[ -n "${NOFDB_EVAL_OUTPUT_ROOT:-}" ]] || {
    echo "missing NOFDB_EVAL_OUTPUT_ROOT in $config" >&2
    exit 2
  }
  hosts=("$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}")

  printf '[%s] prepare-output-root %s root=%s hosts=%s\n' \
    "$(ts)" "$label" "$NOFDB_EVAL_OUTPUT_ROOT" "${hosts[*]}"

  mkdir -p "$NOFDB_EVAL_OUTPUT_ROOT"
  chmod 1777 "$NOFDB_EVAL_OUTPUT_ROOT" 2>/dev/null || true

  seen=""
  for host in "${hosts[@]}"; do
    case " $seen " in
      *" $host "*) continue ;;
    esac
    seen+=" $host"
    cloudlab_ssh_root_bash "$host" "
set -euo pipefail
mkdir -p $(cloudlab_q "$NOFDB_EVAL_OUTPUT_ROOT")
chmod 1777 $(cloudlab_q "$NOFDB_EVAL_OUTPUT_ROOT") 2>/dev/null || true
"
  done
)

run_tcp_pool() {
  run_prewrite "tcp-pool" \
    "$SCRIPT_DIR/config.formal_1m_tcp_nofdb.cloudlab" \
    "${RUN_PREFIX}_tcp_pool_prewrite"

  run_twitter_eval "tcp-pool/nofdb-tcp" \
    "$SCRIPT_DIR/config.formal_1m_tcp_nofdb.cloudlab" \
    "${RUN_PREFIX}_nofdb_tcp_r01"

  run_twitter_eval "tcp-pool/tcp-baselines" \
    "$SCRIPT_DIR/config.formal_1m_tcp_baselines.cloudlab" \
    "${RUN_PREFIX}_tcp_baselines_r01"
}

run_rdma_pool() {
  run_prewrite "rdma-pool" \
    "$SCRIPT_DIR/config.formal_1m_rdma_nofdb.cloudlab" \
    "${RUN_PREFIX}_rdma_pool_prewrite"

  run_twitter_eval "rdma-pool/nofdb-rdma" \
    "$SCRIPT_DIR/config.formal_1m_rdma_nofdb.cloudlab" \
    "${RUN_PREFIX}_nofdb_rdma_r01"

  run_mount_prewrite "rdma-pool-brpc-baselines" \
    "$SCRIPT_DIR/config.formal_1m_rdma_baselines.cloudlab" \
    "${RUN_PREFIX}_rdma_pool_brpc_mount"

  run_twitter_eval "rdma-pool/brpc-baselines" \
    "$SCRIPT_DIR/config.formal_1m_rdma_baselines.cloudlab" \
    "${RUN_PREFIX}_rdma_baselines_r01"
}

{
  printf 'run_prefix=%s\n' "$RUN_PREFIX"
  printf 'driver_dir=%s\n' "$DRIVER_DIR"
  printf 'purpose=eval07_twitter_formal_1m\n'
  printf 'pool_filter=%s\n' "$POOL_FILTER"
  printf 'tcp_pool=node0-node3:cassandra_depart_rubbledb_nofdb_tcp\n'
  printf 'rdma_pool=node4-node7:nofdb_rdma_rpc_rep_ext4_blobfs\n'
  printf 'threads=16\n'
  printf 'records=1000000\n'
  printf 'operations=1000000\n'
  printf 'replication_factors=2,3\n'
  printf 'traces=cluster12.sort.sample100,cluster15.sort.sample100,cluster19.sort.sample100,cluster27.sort.sample100,cluster31.sort.sample100\n'
  printf 'sequence=load_once_then_run_twitter_trace_per_trace_per_rf\n'
  printf 'execution_order=prewrite once per pool; run NoFDB before same-pool baselines; mount filesystem pool once before bRPC storage baselines\n'
  printf 'trace_root=shared fixed root with flock-protected prepare stage\n'
  printf 'started_at=%s\n' "$(ts)"
} >"$DRIVER_DIR/driver.meta"

rc=0
tcp_pid=""
rdma_pid=""

if [[ "$POOL_FILTER" == "tcp" || "$POOL_FILTER" == "both" ]]; then
  prepare_output_root "$SCRIPT_DIR/config.formal_1m_tcp_nofdb.cloudlab" tcp-nofdb \
    >"$DRIVER_DIR/prepare_tcp_nofdb_output_root.log" 2>&1
  prepare_output_root "$SCRIPT_DIR/config.formal_1m_tcp_baselines.cloudlab" tcp-baselines \
    >"$DRIVER_DIR/prepare_tcp_baselines_output_root.log" 2>&1

  run_tcp_pool >"$DRIVER_DIR/tcp_pool.log" 2>&1 &
  tcp_pid=$!
  printf '%s\n' "$tcp_pid" >"$DRIVER_DIR/tcp_pool.pid"
fi

if [[ "$POOL_FILTER" == "rdma" || "$POOL_FILTER" == "both" ]]; then
  prepare_output_root "$SCRIPT_DIR/config.formal_1m_rdma_nofdb.cloudlab" rdma-nofdb \
    >"$DRIVER_DIR/prepare_rdma_nofdb_output_root.log" 2>&1
  prepare_output_root "$SCRIPT_DIR/config.formal_1m_rdma_baselines.cloudlab" rdma-baselines \
    >"$DRIVER_DIR/prepare_rdma_baselines_output_root.log" 2>&1

  run_rdma_pool >"$DRIVER_DIR/rdma_pool.log" 2>&1 &
  rdma_pid=$!
  printf '%s\n' "$rdma_pid" >"$DRIVER_DIR/rdma_pool.pid"
fi

if [[ -n "$tcp_pid" ]]; then
  wait "$tcp_pid" || rc=$?
fi
if [[ -n "$rdma_pid" ]]; then
  wait "$rdma_pid" || rc=$?
fi

{
  printf 'finished_at=%s\n' "$(ts)"
  printf 'exit_code=%s\n' "$rc"
} >>"$DRIVER_DIR/driver.meta"

exit "$rc"

#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
RUN_PREFIX="${1:-$(date -u +%Y%m%d_eval06_ycsb_smoke_10k)}"
DRIVER_DIR="$SCRIPT_DIR/../../../data/evaluation/06_ycsb_twitter_workloads/drivers/$RUN_PREFIX"
mkdir -p "$DRIVER_DIR"

ts() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

prepare_output_root() (
  local config="$1"
  local label="$2"
  local host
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

  local seen=""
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

run_pool() {
  local label="$1"
  local config="$2"
  local run_id="$3"
  local log="$DRIVER_DIR/${run_id}.driver.log"
  printf '[%s] start %s config=%s run_id=%s log=%s\n' "$(ts)" "$label" "$config" "$run_id" "$log"
  (
    cd "$SCRIPT_DIR"
    ./run_ycsb.sh --config "$config" --run-id "$run_id"
  ) >"$log" 2>&1
  printf '[%s] done %s run_id=%s\n' "$(ts)" "$label" "$run_id"
}

{
  printf 'run_prefix=%s\n' "$RUN_PREFIX"
  printf 'driver_dir=%s\n' "$DRIVER_DIR"
  printf 'purpose=eval06_ycsb_10k_smoke\n'
  printf 'tcp_pool=node0-node3:cassandra,depart,rubbledb,nofdb_tcp\n'
  printf 'rdma_pool=node4-node7:nofdb_rdma,brpc_rpc_rep_rdma,brpc_ext4_rep_bdev_rdma,brpc_blobfs_rep_bdev_rdma\n'
  printf 'threads=16\n'
  printf 'records=10000\n'
  printf 'operations=10000\n'
  printf 'sequence=load_once_then_run_workloada_workloadb_workloadc_workloadd_workloadf\n'
  printf 'started_at=%s\n' "$(ts)"
} >"$DRIVER_DIR/driver.meta"

prepare_output_root "$SCRIPT_DIR/config.smoke_10k_tcp_pool.cloudlab" tcp-pool \
  >"$DRIVER_DIR/prepare_tcp_output_root.log" 2>&1
prepare_output_root "$SCRIPT_DIR/config.smoke_10k_rdma_pool.cloudlab" rdma-pool \
  >"$DRIVER_DIR/prepare_rdma_output_root.log" 2>&1

run_pool tcp-pool "$SCRIPT_DIR/config.smoke_10k_tcp_pool.cloudlab" "${RUN_PREFIX}_tcp_pool" \
  >"$DRIVER_DIR/tcp_pool.log" 2>&1 &
tcp_pid=$!
run_pool rdma-pool "$SCRIPT_DIR/config.smoke_10k_rdma_pool.cloudlab" "${RUN_PREFIX}_rdma_pool" \
  >"$DRIVER_DIR/rdma_pool.log" 2>&1 &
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

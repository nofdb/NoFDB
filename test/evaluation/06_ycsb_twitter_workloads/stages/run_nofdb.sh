#!/usr/bin/env bash

if [[ "${NOFDB_EVAL_RUN_NOFDB:-1}" == "0" ]]; then
  cloudlab_log "skip NoFDB YCSB sequence stage; NOFDB_EVAL_RUN_NOFDB=0"
  return 0
fi

runner="$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/nofdb_full_rpc/run_ycsb_tcp_rdma_load.sh"
case_filter="${NOFDB_EVAL_NOFDB_FULL_RPC_CASE:-both}"
config_path="${NOFDB_EVAL_NOFDB_FULL_RPC_CONFIG:-$NOFDB_EVAL_TEST_DIR/config.nofdb_full_rpc_ycsb_smoke_rdma.cloudlab}"

args=(
  --config "$config_path"
  --run-id "$NOFDB_EVAL_RUN_ID"
  --experiment-id "$NOFDB_EVAL_EXPERIMENT_ID"
  --case "$case_filter"
)

if [[ "${NOFDB_EVAL_REMOTE_GIT_UPDATED:-0}" == "1" ||
      "${NOFDB_EVAL_NOFDB_FULL_RPC_SKIP_PULL:-0}" == "1" ]]; then
  args+=(--skip-pull)
fi
if [[ "${NOFDB_EVAL_NOFDB_FULL_RPC_SKIP_BUILD:-0}" == "1" ]]; then
  args+=(--skip-build)
fi
if [[ "${NOFDB_EVAL_NOFDB_FULL_RPC_SKIP_PREPARE_NOF:-0}" == "1" ]]; then
  args+=(--skip-prepare-nof)
fi

"$runner" "${args[@]}"

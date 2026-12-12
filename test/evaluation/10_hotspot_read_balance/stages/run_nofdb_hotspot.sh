#!/usr/bin/env bash

if [[ "${NOFDB_EVAL_RUN_NOFDB:-1}" == "0" ]]; then
  cloudlab_log "skip Eval10 NoFDB hotspot stage; NOFDB_EVAL_RUN_NOFDB=0"
  return 0
fi

runner="$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/nofdb_full_rpc/run_ycsb_tcp_rdma_load.sh"
matrix_tool="$NOFDB_EVAL_TEST_DIR/tools/eval10_matrix.py"
case_filter="${NOFDB_EVAL_NOFDB_FULL_RPC_CASE:-rdma}"
config_path="${NOFDB_EVAL_NOFDB_FULL_RPC_CONFIG:-$NOFDB_EVAL_TEST_DIR/config.formal_rdma.cloudlab}"
cache_mode="${NOFDB_EVAL_EVAL10_CACHE_MODE:-cache_on}"

if [[ -n "${NOFDB_EVAL_EVAL10_POINT_PLAN:-}" ]]; then
  export NOFDB_FULL_RPC_ISOLATED_POINT_PLAN="$NOFDB_EVAL_EVAL10_POINT_PLAN"
else
  export NOFDB_FULL_RPC_ISOLATED_POINT_PLAN
  NOFDB_FULL_RPC_ISOLATED_POINT_PLAN="$(
    python3 "$matrix_tool" --format shell-plan --cache-mode "$cache_mode"
  )"
fi

args=(
  --config "$config_path"
  --run-id "$NOFDB_EVAL_RUN_ID"
  --experiment-id "$NOFDB_EVAL_EXPERIMENT_ID"
  --case "$case_filter"
)

if [[ "${NOFDB_EVAL_NOFDB_FULL_RPC_SKIP_PULL:-0}" == "1" ]]; then
  args+=(--skip-pull)
elif [[ "${NOFDB_EVAL_REMOTE_GIT_UPDATED:-0}" == "1" &&
        "${NOFDB_FULL_RPC_FORCE_SOURCE_SYNC:-0}" != "1" ]]; then
  args+=(--skip-pull)
fi
if [[ "${NOFDB_EVAL_NOFDB_FULL_RPC_SKIP_BUILD:-0}" == "1" ]]; then
  args+=(--skip-build)
fi
if [[ "${NOFDB_EVAL_NOFDB_FULL_RPC_SKIP_PREPARE_NOF:-0}" == "1" ]]; then
  args+=(--skip-prepare-nof)
fi

"$runner" "${args[@]}"

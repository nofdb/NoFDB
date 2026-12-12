#!/usr/bin/env bash

source "$NOFDB_EVAL_TEST_DIR/stages/twitter_trace_common.sh"

if [[ "${NOFDB_EVAL_RUN_NOFDB:-1}" == "0" ]]; then
  cloudlab_log "skip NoFDB Twitter stage; NOFDB_EVAL_RUN_NOFDB=0"
  return 0
fi

runner="$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/nofdb_full_rpc/run_ycsb_tcp_rdma_load.sh"
case_filter="${NOFDB_EVAL_NOFDB_FULL_RPC_CASE:-both}"
config_path="${NOFDB_EVAL_NOFDB_FULL_RPC_CONFIG:-$NOFDB_EVAL_TEST_DIR/config.nofdb_full_rpc_twitter_smoke_rdma.cloudlab}"

while IFS= read -r trace; do
  [[ -n "$trace" ]] || continue
  trace_file="$(eval07_trace_file "$trace")"
  trace_label="$(eval07_safe_label "$trace")"
  cloudlab_log "NoFDB Twitter trace=$trace_label case=$case_filter"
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
  NOFDB_FULL_RPC_TWITTER_TRACE=1 \
  NOFDB_FULL_RPC_TWITTER_TRACE_FILE="$trace_file" \
  NOFDB_FULL_RPC_TWITTER_TRACE_LABEL="$trace_label" \
    "$runner" "${args[@]}"
done < <(eval07_traces)

#!/usr/bin/env bash

source "$NOFDB_EVAL_TEST_DIR/stages/twitter_trace_common.sh"

if [[ "${NOFDB_EVAL_RUN_BRPC_ROCKSDB_VARIANTS:-0}" == "0" ]]; then
  cloudlab_log "skip bRPC/RocksDB Twitter variants; NOFDB_EVAL_RUN_BRPC_ROCKSDB_VARIANTS=0"
  return 0
fi

eval07_run_brpc_variant_trace() {
  local trace="$1"
  local trace_file trace_label

  trace_file="$(eval07_trace_file "$trace")"
  trace_label="$(eval07_safe_label "$trace")"
  cloudlab_log "bRPC/RocksDB Twitter trace=$trace_label"
  export NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE=ON
  export NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE_FILE="$trace_file"
  export NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE_LABEL="$trace_label"
  NOFDB_EVAL_YCSB_RUN_WORKLOADS=(twitter_trace)
  # shellcheck disable=SC1091
  source "$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/run_brpc_rocksdb_variants.sh"
}

if [[ "${NOFDB_EVAL_BRPC_ROCKSDB_GROUP_TRACES_BY_VARIANT:-1}" == "1" ]]; then
  if declare -p NOFDB_EVAL_BRPC_ROCKSDB_VARIANTS >/dev/null 2>&1; then
    cloudlab_set_array_from_config eval07_brpc_variants NOFDB_EVAL_BRPC_ROCKSDB_VARIANTS
  else
    eval07_brpc_variants=(brpc_rocksdb_rdma)
  fi
  eval07_first_invocation=1
  for eval07_variant in "${eval07_brpc_variants[@]}"; do
    NOFDB_EVAL_BRPC_ROCKSDB_VARIANTS=("$eval07_variant")
    cloudlab_log "bRPC/RocksDB Twitter variant group=$eval07_variant"
    while IFS= read -r trace; do
      [[ -n "$trace" ]] || continue
      if [[ "$eval07_first_invocation" -eq 0 ]]; then
        export NOFDB_EVAL_BRPC_ROCKSDB_FORCE_BUILD="${NOFDB_EVAL_BRPC_ROCKSDB_REBUILD_EACH_TRACE:-0}"
        export NOFDB_EVAL_BRPC_ROCKSDB_FORCE_SOURCE_SYNC="${NOFDB_EVAL_BRPC_ROCKSDB_RESYNC_EACH_TRACE:-0}"
      fi
      eval07_run_brpc_variant_trace "$trace"
      eval07_first_invocation=0
    done < <(eval07_traces)
  done
  NOFDB_EVAL_BRPC_ROCKSDB_VARIANTS=("${eval07_brpc_variants[@]}")
else
  first_trace=1
  while IFS= read -r trace; do
    [[ -n "$trace" ]] || continue
    if [[ "$first_trace" -eq 0 ]]; then
      export NOFDB_EVAL_BRPC_ROCKSDB_FORCE_BUILD="${NOFDB_EVAL_BRPC_ROCKSDB_REBUILD_EACH_TRACE:-0}"
      export NOFDB_EVAL_BRPC_ROCKSDB_FORCE_SOURCE_SYNC="${NOFDB_EVAL_BRPC_ROCKSDB_RESYNC_EACH_TRACE:-0}"
    fi
    eval07_run_brpc_variant_trace "$trace"
    first_trace=0
  done < <(eval07_traces)
fi

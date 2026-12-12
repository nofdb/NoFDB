#!/usr/bin/env bash

source "$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/rubbledb_common.sh"
source "$NOFDB_EVAL_TEST_DIR/stages/twitter_trace_common.sh"

if ! rubbledb_stage_enabled; then
  cloudlab_log "skip RubbleDB Twitter sequence; enable with NOFDB_EVAL_RUN_RUBBLEDB_BASELINE=1"
  return 0
fi

stage="rubbledb_twitter_trace_sequence"
export NOFDB_EVAL_RUBBLEDB_WORKLOAD_PROFILE_SET=twitter_trace
NOFDB_EVAL_RUBBLEDB_PHASES=(load run)

rubbledb_require_config
mkdir -p "$NOFDB_EVAL_RAW_DIR/$stage"
printf 'baseline\tstatus\tworkload\tphase\treplication_factor\tshard_num\tkv_size\tthreads\trecord_count\toperation_count\tsetup_seconds\trun_wall_seconds\tycsb_runtime_ms\tthroughput_ops_per_sec\toperation_section\toperations\treturn_ok_operations\tavg_latency_us\tp99_latency_us\n' \
  > "$NOFDB_EVAL_RAW_DIR/$stage/summary.tsv"
printf 'round\tp99_latency_us\n' > "$NOFDB_EVAL_RAW_DIR/$stage/p99_latency.tsv"

replication_factors=()
client_threads=()
kv_sizes=()
traces=()
if declare -p NOFDB_EVAL_RUBBLEDB_REPLICATION_FACTORS >/dev/null 2>&1; then
  cloudlab_set_array_from_config replication_factors NOFDB_EVAL_RUBBLEDB_REPLICATION_FACTORS
elif declare -p NOFDB_EVAL_REPLICATION_FACTORS >/dev/null 2>&1; then
  cloudlab_set_array_from_config replication_factors NOFDB_EVAL_REPLICATION_FACTORS
else
  replication_factors=(2 3)
fi
if declare -p NOFDB_EVAL_RUBBLEDB_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
  cloudlab_set_array_from_config client_threads NOFDB_EVAL_RUBBLEDB_CLIENT_THREAD_SWEEP
elif declare -p NOFDB_EVAL_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
  cloudlab_set_array_from_config client_threads NOFDB_EVAL_CLIENT_THREAD_SWEEP
else
  client_threads=(16)
fi
if declare -p NOFDB_EVAL_RUBBLEDB_KV_SIZES >/dev/null 2>&1; then
  cloudlab_set_array_from_config kv_sizes NOFDB_EVAL_RUBBLEDB_KV_SIZES
elif declare -p NOFDB_EVAL_KV_SIZES >/dev/null 2>&1; then
  cloudlab_set_array_from_config kv_sizes NOFDB_EVAL_KV_SIZES
else
  kv_sizes=("$(cloudlab_scalar NOFDB_EVAL_KV_SIZE 1024)")
fi
while IFS= read -r trace; do
  [[ -n "$trace" ]] && traces+=("$trace")
done < <(eval07_traces)

for rf in "${replication_factors[@]}"; do
  servers=()
  rubbledb_select_topology "$rf" servers __rubbledb_server_ips
  shard_num="$(rubbledb_shard_num_for_rf "$rf")"
  for trace in "${traces[@]}"; do
    trace_file="$(eval07_trace_file "$trace")"
    trace_label="$(eval07_safe_label "$trace")"
    export NOFDB_EVAL_TWITTER_ACTIVE_TRACE_FILE="$trace_file"
    export NOFDB_EVAL_TWITTER_ACTIVE_TRACE_LABEL="$trace_label"
    cloudlab_log "RubbleDB Twitter setup trace=$trace_label rf=$rf shard=$shard_num"
    setup_seconds="$(rubbledb_setup_rf "$stage" "$rf" "$shard_num" "${servers[@]}")" || {
      cloudlab_log "RubbleDB setup failed for rf=$rf trace=$trace_label"
      return 2
    }
    rubbledb_wait_ycsb_build "$NOFDB_EVAL_CLIENT" || return 31

    for kv_size in "${kv_sizes[@]}"; do
      for threads in "${client_threads[@]}"; do
        rubbledb_run_point "$stage" twitter_trace load "$rf" "$shard_num" "$kv_size" "$threads" "$setup_seconds" "${servers[@]}" || \
          cloudlab_fail "RubbleDB Twitter load failed: trace=$trace_label rf=$rf kv=$kv_size threads=$threads"
        rubbledb_run_point "$stage" twitter_trace run "$rf" "$shard_num" "$kv_size" "$threads" "$setup_seconds" "${servers[@]}" || \
          cloudlab_fail "RubbleDB Twitter run failed: trace=$trace_label rf=$rf kv=$kv_size threads=$threads"
        RUBBLEDB_CLEANUP_REASON="completed Twitter point" \
          rubbledb_cleanup_after_failure "$stage" "rubbledb_twitter_trace_cleanup" "rubbledb_twitter_trace_cleanup" "${servers[@]}" || true
      done
    done
  done
done

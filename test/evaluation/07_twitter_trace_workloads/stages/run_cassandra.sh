#!/usr/bin/env bash

source "$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/cassandra_depart_common.sh"
source "$NOFDB_EVAL_TEST_DIR/stages/twitter_trace_common.sh"

eval07_run_cassandra_depart_twitter_sequence() {
  local baseline="$1"
  local stage="${baseline}_twitter_trace_sequence"

  if ! cassandra_depart_stage_enabled "$baseline"; then
    cloudlab_log "skip $baseline Twitter sequence; enable with NOFDB_EVAL_RUN_$(cassandra_depart_upper "$baseline")_BASELINE=1"
    return 0
  fi

  cassandra_depart_require_config "$baseline"
  cassandra_depart_prepare_stage_dirs "$stage"
  eval07_prepare_java_ycsb_twitter "$stage" "$baseline"

  local -a replication_factors client_threads kv_sizes traces
  if declare -p NOFDB_EVAL_BASELINE_REPLICATION_FACTORS >/dev/null 2>&1; then
    cloudlab_set_array_from_config replication_factors NOFDB_EVAL_BASELINE_REPLICATION_FACTORS
  elif declare -p NOFDB_EVAL_REPLICATION_FACTORS >/dev/null 2>&1; then
    cloudlab_set_array_from_config replication_factors NOFDB_EVAL_REPLICATION_FACTORS
  else
    replication_factors=(2 3)
  fi
  if declare -p NOFDB_EVAL_BASELINE_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
    cloudlab_set_array_from_config client_threads NOFDB_EVAL_BASELINE_CLIENT_THREAD_SWEEP
  elif declare -p NOFDB_EVAL_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
    cloudlab_set_array_from_config client_threads NOFDB_EVAL_CLIENT_THREAD_SWEEP
  else
    client_threads=(16)
  fi
  if declare -p NOFDB_EVAL_BASELINE_KV_SIZES >/dev/null 2>&1; then
    cloudlab_set_array_from_config kv_sizes NOFDB_EVAL_BASELINE_KV_SIZES
  elif declare -p NOFDB_EVAL_KV_SIZES >/dev/null 2>&1; then
    cloudlab_set_array_from_config kv_sizes NOFDB_EVAL_KV_SIZES
  else
    kv_sizes=("$(cloudlab_scalar NOFDB_EVAL_KV_SIZE 1024)")
  fi
  while IFS= read -r trace; do
    [[ -n "$trace" ]] && traces+=("$trace")
  done < <(eval07_traces)
  cassandra_depart_validate_rf_matrix replication_factors

  cassandra_depart_prepare_ycsb "$stage"
  cassandra_depart_prepare_build "$stage" "$baseline"
  cassandra_depart_deploy_cluster "$stage" "$baseline"

  local rf kv_size threads trace trace_file trace_label round
  for rf in "${replication_factors[@]}"; do
    for kv_size in "${kv_sizes[@]}"; do
      for threads in "${client_threads[@]}"; do
        for trace in "${traces[@]}"; do
          trace_file="$(eval07_trace_file "$trace")"
          trace_label="$(eval07_safe_label "$trace")"
          export NOFDB_EVAL_TWITTER_ACTIVE_TRACE_FILE="$trace_file"
          export NOFDB_EVAL_TWITTER_ACTIVE_TRACE_LABEL="$trace_label"
          CASSANDRA_DEPART_PHASES=(load run)
          round="$(cassandra_depart_round_name "$baseline" twitter_trace "$rf" "$kv_size" "$threads")"
          cloudlab_log "$baseline Twitter trace=$trace_label rf=$rf kv=$kv_size threads=$threads"
          cassandra_depart_run_round "$stage" "$baseline" twitter_trace "$rf" "$kv_size" "$threads"
        done
      done
    done
  done

  cassandra_depart_collect_outputs "$stage"
}

eval07_run_cassandra_depart_twitter_sequence cassandra

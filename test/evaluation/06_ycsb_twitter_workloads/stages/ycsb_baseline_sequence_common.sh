#!/usr/bin/env bash

eval06_set_array_from_config() {
  local target_name="$1"
  local var_name="$2"
  shift 2
  if declare -p "$var_name" >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$target_name" "$var_name"
  else
    eval "$target_name=(\"\$@\")"
  fi
}

eval06_ycsb_run_workloads() {
  local -a workloads=()
  eval06_set_array_from_config workloads NOFDB_EVAL_YCSB_RUN_WORKLOADS workloada workloadb workloadc workloadd workloadf
  printf '%s\n' "${workloads[@]}"
}

eval06_run_cassandra_depart_sequence() {
  local baseline="$1"
  local stage="${baseline}_ycsb_sequence"

  if ! cassandra_depart_stage_enabled "$baseline"; then
    cloudlab_log "skip $baseline YCSB sequence; enable with NOFDB_EVAL_RUN_$(cassandra_depart_upper "$baseline")_BASELINE=1"
    return 0
  fi

  cassandra_depart_require_config "$baseline"
  cassandra_depart_prepare_stage_dirs "$stage"

  local -a replication_factors client_threads kv_sizes run_workloads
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
  while IFS= read -r workload; do
    [[ -n "$workload" ]] && run_workloads+=("$workload")
  done < <(eval06_ycsb_run_workloads)
  cassandra_depart_validate_rf_matrix replication_factors

  cassandra_depart_prepare_ycsb "$stage"
  cassandra_depart_prepare_build "$stage" "$baseline"
  cassandra_depart_deploy_cluster "$stage" "$baseline"

  local rf kv_size threads cluster_round round workload rc
  rc=0
  for rf in "${replication_factors[@]}"; do
    for kv_size in "${kv_sizes[@]}"; do
      for threads in "${client_threads[@]}"; do
        cluster_round="${baseline}_ycsb_sequence_rf-${rf}_kv-${kv_size}_threads-${threads}_cluster"
        cloudlab_log "$baseline YCSB sequence rf=$rf kv=$kv_size threads=$threads"
        cassandra_depart_kill_cluster "$baseline" || cloudlab_fail "$baseline failed to clean prior processes"
        cassandra_depart_clean_cluster_data "$baseline" || cloudlab_fail "$baseline failed to clean cluster data"
        cassandra_depart_start_cluster "$stage" "$baseline" "$cluster_round" || cloudlab_fail "$baseline failed to start cluster"
        if ! cassandra_depart_wait_ready "$stage" "$baseline" "$cluster_round"; then
          if cassandra_depart_status_log_ready "$stage" "$baseline" "$cluster_round"; then
            cloudlab_log "$baseline readiness accepted from status log: round=$cluster_round"
          else
            cassandra_depart_kill_cluster "$baseline" || true
            cloudlab_fail "$baseline readiness failed: round=$cluster_round"
          fi
        fi
        cassandra_depart_create_schema "$stage" "$baseline" "$cluster_round" "$rf" || {
          cassandra_depart_kill_cluster "$baseline" || true
          cloudlab_fail "$baseline schema creation failed: round=$cluster_round"
        }

        CASSANDRA_DEPART_PHASES=(load)
        round="$(cassandra_depart_round_name "$baseline" load "$rf" "$kv_size" "$threads")"
        cassandra_depart_attach_cluster_to_round "$stage" "$baseline" "$cluster_round" "$round"
        cassandra_depart_write_round_env "$stage" "$baseline" "$round" load "$rf" "$kv_size" "$threads" || cloudlab_fail "$baseline failed to write load round env"
        if ! cassandra_depart_run_round_phases "$stage" "$baseline" "$round" load "$kv_size" "$threads"; then
          cassandra_depart_kill_cluster "$baseline"
          cloudlab_fail "$baseline YCSB load failed: round=$round"
        fi

        CASSANDRA_DEPART_PHASES=(run)
        for workload in "${run_workloads[@]}"; do
          round="$(cassandra_depart_round_name "$baseline" "$workload" "$rf" "$kv_size" "$threads")"
          cassandra_depart_attach_cluster_to_round "$stage" "$baseline" "$cluster_round" "$round"
          cassandra_depart_write_round_env "$stage" "$baseline" "$round" "$workload" "$rf" "$kv_size" "$threads" || cloudlab_fail "$baseline failed to write run round env"
          if ! cassandra_depart_run_round_phases "$stage" "$baseline" "$round" "$workload" "$kv_size" "$threads"; then
            cassandra_depart_kill_cluster "$baseline"
            cloudlab_fail "$baseline YCSB run failed: workload=$workload round=$round"
          fi
        done

        cassandra_depart_kill_cluster "$baseline"
      done
    done
  done

  cassandra_depart_kill_cluster "$baseline"
  cassandra_depart_collect_outputs "$stage"
  [[ "$rc" -eq 0 ]] || cloudlab_fail "$baseline YCSB sequence failed"
}

eval06_run_rubbledb_sequence() {
  local stage="rubbledb_ycsb_sequence"
  if ! rubbledb_stage_enabled; then
    cloudlab_log "skip RubbleDB YCSB sequence; enable with NOFDB_EVAL_RUN_RUBBLEDB_BASELINE=1"
    return 0
  fi

  export NOFDB_EVAL_RUBBLEDB_WORKLOAD_PROFILE_SET="${NOFDB_EVAL_RUBBLEDB_WORKLOAD_PROFILE_SET:-standard_ycsb}"
  rubbledb_require_config
  mkdir -p "$NOFDB_EVAL_RAW_DIR/$stage"
  printf 'baseline\tstatus\tworkload\tphase\treplication_factor\tshard_num\tkv_size\tthreads\trecord_count\toperation_count\tsetup_seconds\trun_wall_seconds\tycsb_runtime_ms\tthroughput_ops_per_sec\toperation_section\toperations\treturn_ok_operations\tavg_latency_us\tp99_latency_us\n' \
    > "$NOFDB_EVAL_RAW_DIR/$stage/summary.tsv"
  printf 'round\tp99_latency_us\n' > "$NOFDB_EVAL_RAW_DIR/$stage/p99_latency.tsv"

  local -a replication_factors client_threads kv_sizes run_workloads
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
  while IFS= read -r workload; do
    [[ -n "$workload" ]] && run_workloads+=("$workload")
  done < <(eval06_ycsb_run_workloads)

  local rf shard_num setup_seconds kv_size threads workload
  local -a servers=()
  for rf in "${replication_factors[@]}"; do
    rubbledb_select_topology "$rf" servers __rubbledb_server_ips
    shard_num="$(rubbledb_shard_num_for_rf "$rf")"
    setup_seconds="$(rubbledb_setup_rf "$stage" "$rf" "$shard_num" "${servers[@]}")" || {
      cloudlab_log "RubbleDB setup failed for rf=$rf"
      return 2
    }
    rubbledb_wait_ycsb_build "$NOFDB_EVAL_CLIENT" || return 31

    for kv_size in "${kv_sizes[@]}"; do
      for threads in "${client_threads[@]}"; do
        if ! rubbledb_run_point "$stage" load load "$rf" "$shard_num" "$kv_size" "$threads" "$setup_seconds" "${servers[@]}"; then
          cloudlab_fail "RubbleDB YCSB load failed: rf=$rf kv=$kv_size threads=$threads"
        fi
        for workload in "${run_workloads[@]}"; do
          if ! rubbledb_run_point "$stage" "$workload" run "$rf" "$shard_num" "$kv_size" "$threads" "$setup_seconds" "${servers[@]}"; then
            cloudlab_fail "RubbleDB YCSB run failed: workload=$workload rf=$rf kv=$kv_size threads=$threads"
          fi
        done
        rubbledb_cleanup_after_failure "$stage" "rubbledb_ycsb_sequence_cleanup" "rubbledb_ycsb_sequence_cleanup" "${servers[@]}" || true
      done
    done
  done
}

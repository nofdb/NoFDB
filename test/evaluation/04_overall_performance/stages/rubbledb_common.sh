#!/usr/bin/env bash

rubbledb_bool_enabled() {
  case "${1:-}" in
    1|true|TRUE|True|yes|YES|Yes|on|ON|On) return 0 ;;
    *) return 1 ;;
  esac
}

rubbledb_upper() {
  printf '%s\n' "$1" | tr '[:lower:]-' '[:upper:]_'
}

rubbledb_scalar() {
  local suffix="$1"
  local default_value="$2"
  local value
  eval "value=\"\${NOFDB_EVAL_RUBBLEDB_${suffix}:-}\""
  if [[ -n "$value" ]]; then
    printf '%s\n' "$value"
    return 0
  fi
  cloudlab_scalar "NOFDB_EVAL_BASELINE_${suffix}" "$default_value"
}

rubbledb_stage_enabled() {
  local value
  value="$(cloudlab_scalar NOFDB_EVAL_RUN_RUBBLEDB_BASELINE 0)"
  rubbledb_bool_enabled "$value"
}

rubbledb_cpu_accounting_enabled() {
  local value
  value="$(rubbledb_scalar CPU_ACCOUNTING "$(cloudlab_scalar NOFDB_EVAL_CPU_ACCOUNTING 1)")"
  rubbledb_bool_enabled "$value"
}

rubbledb_full_stack_cpu_enabled() {
  local value
  value="$(rubbledb_scalar FULL_STACK_CPU_ACCOUNTING "$(cloudlab_scalar NOFDB_EVAL_FULL_STACK_CPU_ACCOUNTING "$(cloudlab_scalar NOFDB_EVAL_CPU_ACCOUNTING 1)")")"
  rubbledb_bool_enabled "$value"
}

rubbledb_prepare_cpu_accounting() {
  rubbledb_cpu_accounting_enabled || return 0

  local local_script server remote_script client_script
  local_script="$NOFDB_EVAL_REPO_ROOT/test/evaluation/common/process_cpu_accounting.sh"
  [[ -f "$local_script" ]] || cloudlab_fail "missing CPU accounting script: $local_script"
  remote_script="/mnt/data/rocksdb/rubble/process_cpu_accounting.sh"
  client_script="/root/YCSB/process_cpu_accounting.sh"
  cloudlab_scp_as_to root "$NOFDB_EVAL_CLIENT" "$local_script" "$client_script"
  cloudlab_ssh_root_bash "$NOFDB_EVAL_CLIENT" "chmod +x $(cloudlab_q "$client_script")"
  for server in "$@"; do
    cloudlab_scp_as_to root "$server" "$local_script" "$remote_script"
    cloudlab_ssh_root_bash "$server" "chmod +x $(cloudlab_q "$remote_script")"
  done
}

rubbledb_prepare_node_cpu_accounting() {
  rubbledb_full_stack_cpu_enabled || return 0

  local local_script server remote_script
  local_script="$NOFDB_EVAL_REPO_ROOT/test/evaluation/common/node_cpu_accounting.sh"
  [[ -f "$local_script" ]] || cloudlab_fail "missing node CPU accounting script: $local_script"
  remote_script="/mnt/data/rocksdb/rubble/node_cpu_accounting.sh"
  for server in "$@"; do
    cloudlab_scp_as_to root "$server" "$local_script" "$remote_script"
    cloudlab_ssh_root_bash "$server" "chmod +x $(cloudlab_q "$remote_script")"
  done
}

rubbledb_sync_eval_script() {
  local script_name local_script remote_script

  for script_name in eval.sh load.sh run.sh; do
    local_script="$NOFDB_EVAL_REPO_ROOT/deps/rubbledb-nofdb/YCSB/$script_name"
    remote_script="/root/YCSB/$script_name"
    [[ -f "$local_script" ]] || cloudlab_fail "missing RubbleDB YCSB script: $local_script"
    cloudlab_scp_as_to root "$NOFDB_EVAL_CLIENT" "$local_script" "$remote_script"
    cloudlab_ssh_root_bash "$NOFDB_EVAL_CLIENT" "chmod +x $(cloudlab_q "$remote_script")"
  done
}

rubbledb_join_csv() {
  local sep=""
  local value
  for value in "$@"; do
    printf '%s%s' "$sep" "$value"
    sep=","
  done
  printf '\n'
}

rubbledb_data_devices_csv() {
  local host
  local -a devices=()
  for host in "$@"; do
    devices+=("$(cloudlab_data_device_for_host "$host")")
  done
  rubbledb_join_csv "${devices[@]}"
}

rubbledb_set_matrix_arrays() {
  local workloads_name="$1"
  local rf_name="$2"
  local threads_name="$3"
  local kv_sizes_name="$4"
  local phases_name="$5"

  if declare -p NOFDB_EVAL_RUBBLEDB_WORKLOADS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$workloads_name" NOFDB_EVAL_RUBBLEDB_WORKLOADS
  elif declare -p NOFDB_EVAL_BASELINE_WORKLOADS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$workloads_name" NOFDB_EVAL_BASELINE_WORKLOADS
  elif declare -p NOFDB_EVAL_WORKLOADS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$workloads_name" NOFDB_EVAL_WORKLOADS
  else
    eval "$workloads_name=(random_read)"
  fi

  if declare -p NOFDB_EVAL_RUBBLEDB_REPLICATION_FACTORS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$rf_name" NOFDB_EVAL_RUBBLEDB_REPLICATION_FACTORS
  elif declare -p NOFDB_EVAL_BASELINE_REPLICATION_FACTORS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$rf_name" NOFDB_EVAL_BASELINE_REPLICATION_FACTORS
  elif declare -p NOFDB_EVAL_REPLICATION_FACTORS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$rf_name" NOFDB_EVAL_REPLICATION_FACTORS
  else
    eval "$rf_name=(2 3)"
  fi

  if declare -p NOFDB_EVAL_RUBBLEDB_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$threads_name" NOFDB_EVAL_RUBBLEDB_CLIENT_THREAD_SWEEP
  elif declare -p NOFDB_EVAL_BASELINE_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$threads_name" NOFDB_EVAL_BASELINE_CLIENT_THREAD_SWEEP
  elif declare -p NOFDB_EVAL_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$threads_name" NOFDB_EVAL_CLIENT_THREAD_SWEEP
  else
    eval "$threads_name=(1 2 4 8 16)"
  fi

  if declare -p NOFDB_EVAL_RUBBLEDB_KV_SIZES >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$kv_sizes_name" NOFDB_EVAL_RUBBLEDB_KV_SIZES
  elif declare -p NOFDB_EVAL_BASELINE_KV_SIZES >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$kv_sizes_name" NOFDB_EVAL_BASELINE_KV_SIZES
  elif declare -p NOFDB_EVAL_KV_SIZES >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$kv_sizes_name" NOFDB_EVAL_KV_SIZES
  else
    eval "$kv_sizes_name=(\"$(cloudlab_scalar NOFDB_EVAL_KV_SIZE 1024)\")"
  fi

  if declare -p NOFDB_EVAL_RUBBLEDB_PHASES >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$phases_name" NOFDB_EVAL_RUBBLEDB_PHASES
  else
    eval "$phases_name=(load run)"
  fi
}

rubbledb_validate_paper_policy() {
  local workloads_name="$1"
  local phases_name="$2"

  local -a policy_workloads policy_phases
  eval "policy_workloads=(\"\${${workloads_name}[@]}\")"
  eval "policy_phases=(\"\${${phases_name}[@]}\")"

  local allow_legacy_update
  allow_legacy_update="$(rubbledb_scalar ALLOW_LEGACY_UPDATE_RUN 0)"
  local allow_breakdown_load_only
  allow_breakdown_load_only="$(rubbledb_scalar ALLOW_BREAKDOWN_LOAD_ONLY 0)"
  local read_fill_cache
  read_fill_cache="$(rubbledb_scalar READ_FILL_CACHE 0)"

  if rubbledb_bool_enabled "$read_fill_cache"; then
    cloudlab_fail "RubbleDB experiment-04 no-cache policy requires NOFDB_EVAL_RUBBLEDB_READ_FILL_CACHE=0"
  fi

  local workload
  for workload in "${policy_workloads[@]}"; do
    case "$workload" in
      random_read|workloadc|c)
        ;;
      random_write|workloadg|g)
        if ! rubbledb_bool_enabled "$allow_legacy_update"; then
          cloudlab_fail "RubbleDB experiment-04 paper-current policy does not run $workload. Use random_read only: load supplies random_write/INSERT metrics, then the generated random_read run supplies random_read/READ metrics."
        fi
        ;;
      *)
        cloudlab_fail "unsupported RubbleDB experiment-04 workload: $workload"
        ;;
    esac
  done

  if ! rubbledb_bool_enabled "$allow_legacy_update"; then
    if rubbledb_bool_enabled "$allow_breakdown_load_only" && [[ "${#policy_phases[@]}" -eq 1 && "${policy_phases[0]}" == load ]]; then
      return 0
    fi
    if [[ "${#policy_phases[@]}" -ne 2 || "${policy_phases[0]}" != load || "${policy_phases[1]}" != run ]]; then
      cloudlab_fail "RubbleDB experiment-04 phases must be exactly: load run"
    fi
  fi
}

rubbledb_workload_letter() {
  local workload="$1"

  if declare -p NOFDB_EVAL_RUBBLEDB_WORKLOAD_MAP >/dev/null 2>&1; then
    local count i entry key value
    eval "count=\"\${#NOFDB_EVAL_RUBBLEDB_WORKLOAD_MAP[@]}\""
    i=0
    while [[ "$i" -lt "$count" ]]; do
      eval "entry=\"\${NOFDB_EVAL_RUBBLEDB_WORKLOAD_MAP[$i]}\""
      IFS='|' read -r key value <<< "$entry"
      if [[ "$key" == "$workload" ]]; then
        value="${value#workload}"
        printf '%s\n' "$value"
        return 0
      fi
      i=$((i + 1))
    done
  fi

  if declare -p NOFDB_EVAL_BASELINE_WORKLOAD_MAP >/dev/null 2>&1; then
    local count i entry key value
    eval "count=\"\${#NOFDB_EVAL_BASELINE_WORKLOAD_MAP[@]}\""
    i=0
    while [[ "$i" -lt "$count" ]]; do
      eval "entry=\"\${NOFDB_EVAL_BASELINE_WORKLOAD_MAP[$i]}\""
      IFS='|' read -r key value <<< "$entry"
      if [[ "$key" == "$workload" ]]; then
        value="${value#workload}"
        printf '%s\n' "$value"
        return 0
      fi
      i=$((i + 1))
    done
  fi

  case "$workload" in
    random_read) printf 'c\n' ;;
    random_write) printf 'g\n' ;;
    load) printf 'a\n' ;;
    workload?) printf '%s\n' "${workload#workload}" ;;
    twitter_trace|twitter|trace) printf 't\n' ;;
    ?) printf '%s\n' "$workload" ;;
    *) cloudlab_fail "unknown RubbleDB workload: $workload" ;;
  esac
}

rubbledb_workload_profile_set() {
  rubbledb_scalar WORKLOAD_PROFILE_SET "$(cloudlab_scalar NOFDB_EVAL_RUBBLEDB_WORKLOAD_PROFILE_SET legacy)"
}

rubbledb_workload_profile_remote_script() {
  local profile_set="$1"

  case "$profile_set" in
    legacy)
      return 0
      ;;
    standard_ycsb)
      cat <<'EOF'
mkdir -p "$workload_dir"
cat > "$workload_dir/workloada" <<'NOFDB_RUBBLE_WORKLOAD_A'
recordcount=40000000
operationcount=40000000
workload=site.ycsb.workloads.CoreWorkload
readallfields=true
readproportion=0.5
updateproportion=0.5
scanproportion=0
insertproportion=0
readmodifywriteproportion=0
requestdistribution=zipfian
NOFDB_RUBBLE_WORKLOAD_A
cat > "$workload_dir/workloadb" <<'NOFDB_RUBBLE_WORKLOAD_B'
recordcount=40000000
operationcount=40000000
workload=site.ycsb.workloads.CoreWorkload
readallfields=true
readproportion=0.95
updateproportion=0.05
scanproportion=0
insertproportion=0
readmodifywriteproportion=0
requestdistribution=zipfian
NOFDB_RUBBLE_WORKLOAD_B
cat > "$workload_dir/workloadc" <<'NOFDB_RUBBLE_WORKLOAD_C'
recordcount=40000000
operationcount=40000000
workload=site.ycsb.workloads.CoreWorkload
readallfields=true
readproportion=1
updateproportion=0
scanproportion=0
insertproportion=0
readmodifywriteproportion=0
requestdistribution=zipfian
NOFDB_RUBBLE_WORKLOAD_C
cat > "$workload_dir/workloadd" <<'NOFDB_RUBBLE_WORKLOAD_D'
recordcount=40000000
operationcount=40000000
workload=site.ycsb.workloads.CoreWorkload
readallfields=true
readproportion=0.95
updateproportion=0
scanproportion=0
insertproportion=0.05
readmodifywriteproportion=0
requestdistribution=latest
NOFDB_RUBBLE_WORKLOAD_D
cat > "$workload_dir/workloadf" <<'NOFDB_RUBBLE_WORKLOAD_F'
recordcount=40000000
operationcount=40000000
workload=site.ycsb.workloads.CoreWorkload
readallfields=true
readproportion=0.5
updateproportion=0
scanproportion=0
insertproportion=0
readmodifywriteproportion=0.5
requestdistribution=zipfian
NOFDB_RUBBLE_WORKLOAD_F
EOF
      ;;
    twitter_trace)
      local trace_file
      trace_file="$(cloudlab_scalar NOFDB_EVAL_TWITTER_ACTIVE_TRACE_FILE "")"
      [[ -n "$trace_file" ]] || cloudlab_fail "RubbleDB twitter_trace profile requires NOFDB_EVAL_TWITTER_ACTIVE_TRACE_FILE"
      cat <<EOF
mkdir -p "\$workload_dir"
cat > "\$workload_dir/workloadt" <<'NOFDB_RUBBLE_WORKLOAD_TWITTER'
recordcount=0
operationcount=0
workload=site.ycsb.workloads.CoreWorkload
readallfields=true
writeallfields=true
twittertrace=$trace_file
NOFDB_RUBBLE_WORKLOAD_TWITTER
EOF
      ;;
    *)
      cat <<EOF
echo "unknown RubbleDB workload profile set: $profile_set" >&2
exit 2
EOF
      ;;
  esac
}

rubbledb_count_for_threads() {
  local suffix="$1"
  local threads="$2"
  local default_value="$3"

  local per_thread
  per_thread="$(rubbledb_scalar "${suffix}_PER_THREAD" "")"
  if [[ -n "$per_thread" ]]; then
    [[ "$per_thread" =~ ^[0-9]+$ ]] || cloudlab_fail "RubbleDB ${suffix}_PER_THREAD must be an integer: $per_thread"
    [[ "$threads" =~ ^[0-9]+$ ]] || cloudlab_fail "RubbleDB threads must be an integer: $threads"
    printf '%s\n' "$((per_thread * threads))"
    return 0
  fi

  rubbledb_scalar "$suffix" "$default_value"
}

rubbledb_shard_num_for_rf() {
  local rf="$1"

  if declare -p NOFDB_EVAL_RUBBLEDB_SHARD_NUM_MAP >/dev/null 2>&1; then
    local count i entry key value
    eval "count=\"\${#NOFDB_EVAL_RUBBLEDB_SHARD_NUM_MAP[@]}\""
    i=0
    while [[ "$i" -lt "$count" ]]; do
      eval "entry=\"\${NOFDB_EVAL_RUBBLEDB_SHARD_NUM_MAP[$i]}\""
      IFS='|' read -r key value <<< "$entry"
      if [[ "$key" == "$rf" ]]; then
        printf '%s\n' "$value"
        return 0
      fi
      i=$((i + 1))
    done
  fi

  rubbledb_scalar SHARD_NUM "$rf"
}

rubbledb_target_rate() {
  local workload="$1"
  local rf="$2"

  if declare -p NOFDB_EVAL_RUBBLEDB_TARGET_RATE_MAP >/dev/null 2>&1; then
    local count i entry key_workload key_rf value
    eval "count=\"\${#NOFDB_EVAL_RUBBLEDB_TARGET_RATE_MAP[@]}\""
    i=0
    while [[ "$i" -lt "$count" ]]; do
      eval "entry=\"\${NOFDB_EVAL_RUBBLEDB_TARGET_RATE_MAP[$i]}\""
      IFS='|' read -r key_workload key_rf value <<< "$entry"
      if [[ "$key_workload" == "$workload" && "$key_rf" == "$rf" ]]; then
        printf '%s\n' "$value"
        return 0
      fi
      i=$((i + 1))
    done
  fi

  rubbledb_scalar TARGET_RATE 1000000
}

rubbledb_config_has_run_phase() {
  if declare -p NOFDB_EVAL_RUBBLEDB_PHASES >/dev/null 2>&1; then
    local phase
    eval 'for phase in "${NOFDB_EVAL_RUBBLEDB_PHASES[@]}"; do
      [[ "$phase" == run ]] && return 0
    done'
    return 1
  fi
  return 0
}

rubbledb_select_topology() {
  local rf="$1"
  local hosts_name="$2"
  local ips_name="$3"

  [[ "$rf" =~ ^[0-9]+$ ]] || cloudlab_fail "invalid RubbleDB RF: $rf"
  [[ "$rf" -le "${#NOFDB_EVAL_SERVERS[@]}" ]] || cloudlab_fail "RubbleDB RF $rf exceeds server count ${#NOFDB_EVAL_SERVERS[@]}"
  [[ "$rf" -le "${#NOFDB_EVAL_SERVER_IPS[@]}" ]] || cloudlab_fail "RubbleDB RF $rf exceeds server IP count ${#NOFDB_EVAL_SERVER_IPS[@]}"

  eval "$hosts_name=()"
  eval "$ips_name=()"
  local i=0
  while [[ "$i" -lt "$rf" ]]; do
    eval "$hosts_name+=(\"\${NOFDB_EVAL_SERVERS[$i]}\")"
    eval "$ips_name+=(\"\${NOFDB_EVAL_SERVER_IPS[$i]}\")"
    i=$((i + 1))
  done
}

rubbledb_require_config() {
  cloudlab_require_core_config
  cloudlab_require_array NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES
  cloudlab_require_var NOFDB_EVAL_CLIENT_IP
  cloudlab_require_internal_test_ip "$NOFDB_EVAL_CLIENT_IP" "RubbleDB client IP"

  local ip
  for ip in "${NOFDB_EVAL_SERVER_IPS[@]}"; do
    cloudlab_require_internal_test_ip "$ip" "RubbleDB server IP"
  done

  local host data_device
  for host in "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}"; do
    data_device="$(cloudlab_data_device_for_host "$host")"
    [[ "$data_device" == /* ]] || cloudlab_fail "RubbleDB data device for $host must be absolute: $data_device"
  done
  [[ -d "$NOFDB_EVAL_REPO_ROOT/deps/rubbledb-nofdb/rocksdb/rubble" ]] || cloudlab_fail "missing local RubbleDB submodule"
}

rubbledb_wait_ycsb_build() {
  local client="$1"
  local timeout_seconds java_home attempts retry_seconds attempt rc
  timeout_seconds="$(rubbledb_scalar BUILD_TIMEOUT_SECONDS 900)"
  java_home="$(rubbledb_scalar JAVA_HOME /usr/lib/jvm/java-11-openjdk-amd64)"
  attempts="$(rubbledb_scalar BUILD_CHECK_ATTEMPTS 5)"
  retry_seconds="$(rubbledb_scalar BUILD_CHECK_RETRY_SECONDS 10)"
  [[ "$attempts" =~ ^[0-9]+$ ]] || attempts=5
  [[ "$retry_seconds" =~ ^[0-9]+$ ]] || retry_seconds=10
  [[ "$attempts" -gt 0 ]] || attempts=1

  attempt=1
  while [[ "$attempt" -le "$attempts" ]]; do
    set +e
    cloudlab_ssh_root_bash "$client" "
set -euo pipefail
java_home=$(cloudlab_q "$java_home")
[[ -x \"\$java_home/bin/java\" ]] || { echo \"missing RubbleDB JAVA_HOME: \$java_home\" >&2; exit 32; }
timeout_seconds=$(cloudlab_q "$timeout_seconds")
deadline=\$((SECONDS + timeout_seconds))
while pgrep -f '(^|[ /])mvn([ ]|$)|(^|[ /])bash build[.]sh([ ]|$)' >/dev/null 2>&1; do
  if [[ \"\$SECONDS\" -ge \"\$deadline\" ]]; then
    echo 'RubbleDB YCSB build timed out' >&2
    exit 30
  fi
  sleep 5
done
[[ -x /root/YCSB/bin/ycsb.sh ]] || { echo 'missing /root/YCSB/bin/ycsb.sh' >&2; exit 31; }
"
    rc=$?
    set -e
    if [[ "$rc" -eq 0 ]]; then
      return 0
    fi
    cloudlab_log "RubbleDB YCSB build check failed on ${client} attempt=${attempt}/${attempts} rc=${rc}; retrying"
    sleep "$retry_seconds"
    attempt=$((attempt + 1))
  done

  return "$rc"
}

rubbledb_server_setup_done() {
  local server="$1"
  local remote_source_root="$2"
  local rf="$3"
  local server_ips_csv="$4"
  local shard_num="$5"
  local sst_pool_size="$6"
  local sst_file_size="$7"
  local remote_source_root_q
  remote_source_root_q="$(cloudlab_q "$remote_source_root")"

  cloudlab_ssh_root_bash "$server" "
set -euo pipefail
remote_source_root=$remote_source_root_q
rf=$(cloudlab_q "$rf")
shard_num=$(cloudlab_q "$shard_num")
sst_pool_size=$(cloudlab_q "$sst_pool_size")
sst_file_size=$(cloudlab_q "$sst_file_size")
export RUBBLE_NODE_IPS=$(cloudlab_q "$server_ips_csv")
if [[ -f \"\$remote_source_root/rocksdb/rubble/helper.sh\" ]]; then
  source \"\$remote_source_root/rocksdb/rubble/helper.sh\"
else
  source /root/helper.sh
fi
check_sst_pool() {
  local dir=\"\$1\"
  local label=\"\$2\"
  [[ -d \"\$dir\" ]] || {
    echo \"missing RubbleDB SST pool: label=\$label dir=\$dir\" >&2
    exit 3
  }
  local total_count
  local sized_count
  total_count=\$(find \"\$dir\" -maxdepth 1 -type f | wc -l | tr -d ' ')
  sized_count=\$(find \"\$dir\" -maxdepth 1 -type f -size \"\${sst_file_size}c\" | wc -l | tr -d ' ')
  if [[ \"\$sized_count\" -ne \"\$sst_pool_size\" ]]; then
    echo \"bad RubbleDB SST pool: label=\$label dir=\$dir total_files=\$total_count sized_files=\$sized_count expected_files=\$sst_pool_size expected_size=\$sst_file_size\" >&2
    exit 4
  fi
}
build_done=0
for log_file in \
  \"\$remote_source_root/rocksdb/rubble/rubble_build.log\" \
  /root/rubbledb-nofdb/rocksdb/rubble/rubble_build.log \
  /mnt/data/rocksdb/rubble/rubble_build.log; do
  [[ -f \"\$log_file\" ]] || continue
  if grep -Fxq 'Done!' \"\$log_file\"; then
    build_done=1
    break
  fi
done
[[ \"\$build_done\" == 1 ]] || exit 1
local_nid=\$(get_nid)
for (( remote_nid=1; remote_nid<=rf; remote_nid++ )); do
  [[ \"\$remote_nid\" -eq \"\$local_nid\" ]] && continue
  mount_point=\"/mnt/remote-sst/node-\${remote_nid}\"
  findmnt -rn \"\$mount_point\" >/dev/null || {
    echo \"missing remote SST mount: \$mount_point\" >&2
    exit 2
  }
  checked=0
  for (( sid=0; sid<shard_num; sid++ )); do
    local_head=\$(is_head \"\$local_nid\" \"\$sid\" \"\$rf\")
    remote_head=\$(is_head \"\$remote_nid\" \"\$sid\" \"\$rf\")
    if [[ \"\$local_head\" == true && \"\$remote_head\" == false ]]; then
      check_sst_pool \"\$mount_point/shard-\$sid\" \"server-node-\${local_nid} remote-node-\${remote_nid} shard-\${sid}\"
      checked=\$((checked + 1))
    fi
  done
  [[ \"\$checked\" -gt 0 ]] || {
    echo \"no expected remote SST pools for local_nid=\$local_nid remote_nid=\$remote_nid shard_num=\$shard_num rf=\$rf\" >&2
    exit 5
  }
done
"
}

rubbledb_wait_setup_done() {
  local setup_log="$1"
  local remote_source_root="$2"
  local rf="$3"
  local server_ips_csv="$4"
  local shard_num="$5"
  local sst_pool_size="$6"
  local sst_file_size="$7"
  shift 7
  local -a servers=("$@")

  local timeout_seconds poll_seconds deadline attempt
  timeout_seconds="$(rubbledb_scalar SETUP_DONE_TIMEOUT_SECONDS 600)"
  poll_seconds="$(rubbledb_scalar SETUP_DONE_POLL_SECONDS 10)"
  [[ "$timeout_seconds" =~ ^[0-9]+$ ]] || cloudlab_fail "RubbleDB SETUP_DONE_TIMEOUT_SECONDS must be an integer: $timeout_seconds"
  [[ "$poll_seconds" =~ ^[0-9]+$ ]] || cloudlab_fail "RubbleDB SETUP_DONE_POLL_SECONDS must be an integer: $poll_seconds"
  [[ "$poll_seconds" -gt 0 ]] || poll_seconds=1

  deadline=$((SECONDS + timeout_seconds))
  attempt=1
  while true; do
    local done_rc=0
    local server
    for server in "${servers[@]}"; do
      if rubbledb_server_setup_done "$server" "$remote_source_root" "$rf" "$server_ips_csv" "$shard_num" "$sst_pool_size" "$sst_file_size"; then
        printf 'setup_done_check attempt=%s server=%s status=done\n' "$attempt" "$server" >> "$setup_log"
      else
        printf 'setup_done_check attempt=%s server=%s status=pending_or_unreachable\n' "$attempt" "$server" >> "$setup_log"
        done_rc=1
      fi
    done

    if [[ "$done_rc" -eq 0 ]]; then
      return 0
    fi
    if [[ "$SECONDS" -ge "$deadline" ]]; then
      return 1
    fi
    sleep "$poll_seconds"
    attempt=$((attempt + 1))
  done
}

rubbledb_prepare_setup_identity_file() {
  local identity_file="$1"
  local key_dir cached_identity_file

  if [[ -n "$identity_file" && -f "$identity_file" ]]; then
    printf '%s\n' "$identity_file"
    return 0
  fi

  if [[ -n "$identity_file" ]]; then
    key_dir="${TMPDIR:-/tmp}/nofdb_rubbledb_setup_keys/${NOFDB_EVAL_RUN_ID:-manual}"
    mkdir -p "$key_dir"
    cached_identity_file="$key_dir/$(basename "$identity_file")"
    cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" \
      "cat $(cloudlab_q "$identity_file")" > "$cached_identity_file"
    if [[ -s "$cached_identity_file" ]]; then
      chmod 0600 "$cached_identity_file"
      printf '%s\n' "$cached_identity_file"
      return 0
    fi
  fi

  cloudlab_fail "RubbleDB setup private key is unavailable locally and could not be fetched from $NOFDB_EVAL_CLIENT: ${identity_file:-<empty>}"
}

rubbledb_prepare_setup_public_key() {
  local identity_file="$1"
  local public_key="$2"
  local key_dir cached_public_key

  if [[ -n "$public_key" && -f "$public_key" ]]; then
    printf '%s\n' "$public_key"
    return 0
  fi

  if [[ -n "$identity_file" && -f "$identity_file" ]]; then
    key_dir="${TMPDIR:-/tmp}/nofdb_rubbledb_setup_keys/${NOFDB_EVAL_RUN_ID:-manual}"
    mkdir -p "$key_dir"
    cached_public_key="$key_dir/$(basename "$identity_file").pub"
    ssh-keygen -y -f "$identity_file" > "$cached_public_key"
    chmod 0644 "$cached_public_key"
    printf '%s\n' "$cached_public_key"
    return 0
  fi

  if [[ -n "$public_key" ]]; then
    key_dir="${TMPDIR:-/tmp}/nofdb_rubbledb_setup_keys/${NOFDB_EVAL_RUN_ID:-manual}"
    mkdir -p "$key_dir"
    cached_public_key="$key_dir/$(basename "$public_key")"
    cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" \
      "cat $(cloudlab_q "$public_key")" > "$cached_public_key"
    if [[ -s "$cached_public_key" ]]; then
      chmod 0644 "$cached_public_key"
      printf '%s\n' "$cached_public_key"
      return 0
    fi
  fi

  cloudlab_fail "RubbleDB setup public key is unavailable locally and could not be fetched from $NOFDB_EVAL_CLIENT: ${public_key:-<empty>}"
}

rubbledb_setup_rf() {
  local stage="$1"
  local rf="$2"
  local shard_num="$3"
  shift 3
  local -a servers=("$@")

  local local_stage setup_log setup_rc setup_start setup_end setup_seconds
  local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"
  setup_log="$local_stage/setup_rf${rf}.local.log"

  if rubbledb_bool_enabled "$(rubbledb_scalar SKIP_SETUP 0)"; then
    printf 'RubbleDB setup skipped by NOFDB_EVAL_RUBBLEDB_SKIP_SETUP=1\n' > "$setup_log"
    printf '0\n'
    return 0
  fi

  local data_device data_devices_csv remote_source_root start_from_step skip_install_driver skip_misc skip_source_sync
  local sst_partition_budget_gib sst_pool_size sst_padding_bytes target_file_size_base max_num_mems_in_flush is_mlnx
  local rubble_ssh_identity_file rubble_ssh_public_key
  local sst_file_size
  local server_ips_csv
  local -a server_ips=()
  rubbledb_select_topology "$rf" __rubbledb_unused_hosts server_ips
  server_ips_csv="$(rubbledb_join_csv "${server_ips[@]}")"

  data_device="$(cloudlab_data_device_for_host "${servers[0]}")"
  data_devices_csv="$(rubbledb_data_devices_csv "${servers[@]}")"
  remote_source_root="$(rubbledb_scalar REMOTE_SOURCE_ROOT "$(cloudlab_remote_repo)/deps/rubbledb-nofdb")"
  start_from_step="$(rubbledb_scalar START_FROM_STEP 1)"
  skip_install_driver="$(rubbledb_scalar SKIP_INSTALL_DRIVER 1)"
  skip_misc="$(rubbledb_scalar SKIP_MISC 1)"
  skip_source_sync="$(rubbledb_scalar SKIP_SOURCE_SYNC 1)"
  sst_partition_budget_gib="$(rubbledb_scalar SST_PARTITION_BUDGET_GIB 300)"
  sst_pool_size="$(rubbledb_scalar SST_POOL_SIZE 4000)"
  sst_padding_bytes="$(rubbledb_scalar SST_SLOT_PADDING_BYTES 5242880)"
  target_file_size_base="$(rubbledb_scalar TARGET_FILE_SIZE_BASE 67108864)"
  max_num_mems_in_flush="$(rubbledb_scalar MAX_NUM_MEMS_IN_FLUSH 1)"
  is_mlnx="$(rubbledb_scalar IS_MLNX 0)"
  rubble_ssh_identity_file="$(rubbledb_scalar SSH_IDENTITY_FILE "/users/${NOFDB_EVAL_USER}/.ssh/nofdb_internal_ed25519")"
  rubble_ssh_public_key="$(rubbledb_scalar SSH_PUBLIC_KEY "${rubble_ssh_identity_file}.pub")"
  rubble_ssh_identity_file="$(rubbledb_prepare_setup_identity_file "$rubble_ssh_identity_file")"
  rubble_ssh_public_key="$(rubbledb_prepare_setup_public_key "$rubble_ssh_identity_file" "$rubble_ssh_public_key")"
  sst_file_size=$((target_file_size_base + sst_padding_bytes))

  setup_start="$(date +%s)"
  set +e
  (
    cd "$NOFDB_EVAL_REPO_ROOT/deps/rubbledb-nofdb/rocksdb/rubble"
    env \
      RUBBLE_REPO_ROOT="$NOFDB_EVAL_REPO_ROOT/deps/rubbledb-nofdb" \
      RUBBLE_REMOTE_SOURCE_ROOT="$remote_source_root" \
      RUBBLE_START_FROM_STEP="$start_from_step" \
      RUBBLE_SKIP_INSTALL_DRIVER="$skip_install_driver" \
      RUBBLE_SKIP_MISC="$skip_misc" \
      RUBBLE_SKIP_SOURCE_SYNC="$skip_source_sync" \
      RUBBLE_CLIENT_IP="$NOFDB_EVAL_CLIENT_IP" \
      RUBBLE_NODE_IPS="$server_ips_csv" \
      RUBBLE_RF="$rf" \
      RUBBLE_DATA_DEVICE="$data_device" \
      RUBBLE_APPROVED_DATA_DEVICE="$data_device" \
      RUBBLE_NODE_DATA_DEVICES="$data_devices_csv" \
      RUBBLE_NODE_APPROVED_DATA_DEVICES="$data_devices_csv" \
      RUBBLE_SST_PARTITION_BUDGET_GIB="$sst_partition_budget_gib" \
      RUBBLE_TARGET_FILE_SIZE_BASE="$target_file_size_base" \
      RUBBLE_MAX_NUM_MEMS_IN_FLUSH="$max_num_mems_in_flush" \
      RUBBLE_SST_POOL_SIZE="$sst_pool_size" \
      RUBBLE_SST_SLOT_PADDING_BYTES="$sst_padding_bytes" \
      RUBBLE_SSH_IDENTITY_FILE="$rubble_ssh_identity_file" \
      RUBBLE_SSH_PUBLIC_KEY="$rubble_ssh_public_key" \
      bash setup.sh "$NOFDB_EVAL_USER" "$is_mlnx" "$shard_num" "$NOFDB_EVAL_CLIENT" "${servers[@]}"
  ) > "$setup_log" 2>&1
  setup_rc=$?
  set -e
  if rubbledb_wait_setup_done "$setup_log" "$remote_source_root" "$rf" "$server_ips_csv" "$shard_num" "$sst_pool_size" "$sst_file_size" "${servers[@]}"; then
    if [[ "$setup_rc" -ne 0 ]]; then
      if ! grep -Fxq 'Done!' "$setup_log"; then
        {
          printf '\nNoFDB harness rejected RubbleDB setup despite existing remote Done! markers because this setup invocation did not reach its own Done! marker. setup_rc=%s\n' "$setup_rc"
          date '+rejected_at=%Y-%m-%dT%H:%M:%S%z'
        } >> "$setup_log"
        return 1
      fi
      {
        printf '\nNoFDB harness accepted RubbleDB setup despite setup_rc=%s because all selected servers logged Done! and have expected remote SST mounts.\\n' "$setup_rc"
        date '+accepted_at=%Y-%m-%dT%H:%M:%S%z'
      } >> "$setup_log"
      setup_rc=0
    fi
  else
    {
      printf '\nNoFDB harness rejected RubbleDB setup because build/mount validation did not pass. setup_rc=%s\\n' "$setup_rc"
      date '+rejected_at=%Y-%m-%dT%H:%M:%S%z'
    } >> "$setup_log"
    setup_rc=1
  fi
  setup_end="$(date +%s)"
  setup_seconds=$((setup_end - setup_start))
  printf '%s\n' "$setup_seconds"
  return "$setup_rc"
}

rubbledb_parse_ycsb_metric() {
  local root="$1"
  local op="$2"
  local metric="$3"
  local file value

  while IFS= read -r file; do
    value="$(awk -F, -v op="$op" -v metric="$metric" '
      {
        for (i = 1; i <= NF; i++) {
          gsub(/^[ \t]+|[ \t]+$/, "", $i)
        }
      }
      op == "" && $2 == metric { v = $3 }
      op != "" && $1 == "[" op "]" && $2 == metric { v = $3 }
      END { if (v != "") print v }
    ' "$file")"
    if [[ -n "$value" ]]; then
      printf '%s\n' "$value"
      return 0
    fi
  done < <(find "$root" -type f \( -name 'ycsb.out' -o -name 'ycsb-*.out' \) 2>/dev/null | sort)

  printf 'NA\n'
}

rubbledb_numeric_equal() {
  local left="$1"
  local right="$2"
  awk -v left="$left" -v right="$right" 'BEGIN { exit ((left + 0) == (right + 0)) ? 0 : 1 }'
}

rubbledb_metric_op_for_phase() {
  local phase="$1"
  local workload="$2"
  case "$phase:$workload" in
    load:*) printf 'INSERT\n' ;;
    run:workloada|run:a) printf 'MIXED\n' ;;
    run:workloadb|run:b) printf 'MIXED\n' ;;
    run:random_read|run:workloadc|run:c) printf 'READ\n' ;;
    run:workloadd|run:d) printf 'MIXED\n' ;;
    run:workloadf|run:f) printf 'MIXED\n' ;;
    run:twitter_trace|run:twitter|run:trace|run:workloadt|run:t) printf 'MIXED\n' ;;
    run:random_write|run:workloadg|run:g) printf 'UPDATE\n' ;;
    *) printf '' ;;
  esac
}

rubbledb_collect_root_dir_with_retry() {
  local host="$1"
  local remote_dir="$2"
  local local_dir="$3"
  local label="$4"
  local attempts delay attempt rc
  attempts="$(rubbledb_scalar COLLECT_RETRY_ATTEMPTS "$(cloudlab_scalar NOFDB_EVAL_COLLECT_RETRY_ATTEMPTS 6)")"
  delay="$(rubbledb_scalar COLLECT_RETRY_DELAY_SECONDS "$(cloudlab_scalar NOFDB_EVAL_COLLECT_RETRY_DELAY_SECONDS 10)")"
  [[ "$attempts" =~ ^[0-9]+$ ]] || attempts=6
  [[ "$delay" =~ ^[0-9]+$ ]] || delay=10
  [[ "$attempts" -gt 0 ]] || attempts=1

  attempt=1
  while [[ "$attempt" -le "$attempts" ]]; do
    if cloudlab_ssh_root_bash "$host" "[[ -d $(cloudlab_q "$remote_dir") ]]"; then
      if cloudlab_scp_root_from "$host" "$remote_dir/" "$local_dir"; then
        return 0
      else
        rc=$?
      fi
    else
      rc=$?
    fi
    cloudlab_log "RubbleDB collect retry $attempt/$attempts failed for $label on $host rc=$rc"
    [[ "$attempt" -lt "$attempts" ]] && sleep "$delay"
    attempt=$((attempt + 1))
  done

  cloudlab_log "warning: failed to collect RubbleDB $label from $host after $attempts attempts"
  return 1
}

rubbledb_collect_round() {
  local stage="$1"
  local round="$2"
  local suffix="$3"
  shift 3
  local -a servers=("$@")

  local remote_stage local_round client_round collect_top collect_log_tail_lines collect_server_logs collect_server_monitors collect_client_light collect_client_breakdown_light legacy_username legacy_output_dir
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local_round="$NOFDB_EVAL_RAW_DIR/$stage/$round"
  client_round="$remote_stage/$round/client"
  collect_top="$(rubbledb_scalar COLLECT_TOP 0)"
  collect_log_tail_lines="$(rubbledb_scalar COLLECT_LOG_TAIL_LINES 2000)"
  collect_server_logs="$(rubbledb_scalar COLLECT_SERVER_LOGS 1)"
  collect_server_monitors="$(rubbledb_scalar COLLECT_SERVER_MONITORS 1)"
  collect_client_light="$(rubbledb_scalar COLLECT_CLIENT_LIGHT 0)"
  collect_client_breakdown_light="$(rubbledb_scalar COLLECT_CLIENT_BREAKDOWN_LIGHT 0)"
  legacy_username="$(rubbledb_scalar LEGACY_USERNAME root)"
  legacy_output_dir="/users/${legacy_username}/outputs"
  mkdir -p "$local_round"

  if rubbledb_bool_enabled "$collect_client_light"; then
    local light_client_round="$remote_stage/$round/client_light_collect"
    cloudlab_ssh_root_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
src=$(cloudlab_q "$client_round")
dst=$(cloudlab_q "$light_client_round")
rm -rf \"\$dst\"
mkdir -p \"\$dst\"
for name in round.env harness.env java.version ycsb.out replicator.out load.stdout.log load.stderr.log run.stdout.log run.stderr.log load.time run.time; do
  [[ -f \"\$src/\$name\" ]] && cp -f \"\$src/\$name\" \"\$dst/\$name\" || true
done
cp -f \"\$src\"/*.rc \"\$src\"/*.workload \"\$dst\"/ 2>/dev/null || true
if [[ -d \"\$src/cpu_accounting\" ]]; then
  mkdir -p \"\$dst/cpu_accounting\"
  cp -a \"\$src/cpu_accounting/.\" \"\$dst/cpu_accounting/\" 2>/dev/null || true
fi
collect_breakdown=$(rubbledb_bool_enabled "$collect_client_breakdown_light" && printf 1 || printf 0)
if [[ \"\$collect_breakdown\" == 1 && -d \"\$src/breakdown\" ]]; then
  mkdir -p \"\$dst/breakdown\"
  for file in \"\$src\"/breakdown/*.tsv; do
    [[ -f \"\$file\" ]] || continue
    base=\"\$(basename \"\$file\")\"
    case \"\$base\" in
      ycsb_client_*.tsv)
        awk -F '\t' 'BEGIN {OFS=FS} NR == 1 || (\$1 == \"ycsb_client\" && (\$3 == \"client_operation\" || \$3 == \"client_send\" || \$3 == \"client_wait_reply\" || \$3 == \"client_reply\")) {print}' \"\$file\" > \"\$dst/breakdown/\$base\"
        ;;
    esac
  done
fi
"
    rubbledb_collect_root_dir_with_retry "$NOFDB_EVAL_CLIENT" "$light_client_round" "$local_round/client" "light client round $round" || true
  else
    rubbledb_collect_root_dir_with_retry "$NOFDB_EVAL_CLIENT" "$client_round" "$local_round/client" "client round $round" || true
  fi

  local idx=0
  local server remote_server_round local_server_round

  if ! rubbledb_bool_enabled "$collect_server_logs"; then
    if rubbledb_bool_enabled "$collect_server_monitors"; then
      for server in "${servers[@]}"; do
        local_server_round="$local_round/server_${idx}"
        mkdir -p "$local_server_round"
        for output_dir in "$legacy_output_dir" "/users/${NOFDB_EVAL_USER}/outputs" "/root/outputs"; do
          local remote_monitor="$output_dir/monitor-${suffix}.log"
          if cloudlab_ssh_root_bash "$server" "[[ -f $(cloudlab_q "$remote_monitor") ]]"; then
            cloudlab_scp_as_file_from root "$server" "$remote_monitor" "$local_server_round/$(basename "$remote_monitor")" || true
            break
          fi
        done
        for output_dir in "$legacy_output_dir" "/users/${NOFDB_EVAL_USER}/outputs" "/root/outputs"; do
          local remote_cpu_dir="$output_dir/cpu_accounting-$suffix"
          if cloudlab_ssh_root_bash "$server" "[[ -d $(cloudlab_q "$remote_cpu_dir") ]]"; then
            mkdir -p "$local_server_round/cpu_accounting"
            cloudlab_scp_as_from root "$server" "$remote_cpu_dir" "$local_server_round/cpu_accounting" || true
            break
          fi
        done
        for output_dir in "$legacy_output_dir" "/users/${NOFDB_EVAL_USER}/outputs" "/root/outputs"; do
          local remote_node_cpu_dir="$output_dir/node_cpu_accounting-$suffix"
          if cloudlab_ssh_root_bash "$server" "[[ -d $(cloudlab_q "$remote_node_cpu_dir") ]]"; then
            mkdir -p "$local_server_round/node_cpu_accounting"
            cloudlab_scp_as_from root "$server" "$remote_node_cpu_dir" "$local_server_round/node_cpu_accounting" || true
            break
          fi
        done
        idx=$((idx + 1))
      done
    fi
    return 0
  fi

  for server in "${servers[@]}"; do
    remote_server_round="$remote_stage/$round/server_${idx}"
    local_server_round="$local_round/server_${idx}"
    cloudlab_ssh_root_bash "$server" "
set -euo pipefail
dst=$(cloudlab_q "$remote_server_round")
suffix=$(cloudlab_q "$suffix")
collect_top=$(rubbledb_bool_enabled "$collect_top" && printf 1 || printf 0)
collect_log_tail_lines=$(cloudlab_q "$collect_log_tail_lines")
mkdir -p \"\$dst\"
for src in /mnt/data/rocksdb/rubble /root/rubbledb-nofdb/rocksdb/rubble; do
  [[ -d \"\$src\" ]] || continue
  cp -f \"\$src\"/rubble_build.log \"\$src\"/nvmeof.log \"\$src\"/pids.out \"\$src\"/nethogs.out \"\$dst\"/ 2>/dev/null || true
  cp -f \"\$src\"/db_nodes-*.out \"\$dst\"/ 2>/dev/null || true
  cp -f \"\$src\"/dstat-* \"\$src\"/iostat-* \"\$dst\"/ 2>/dev/null || true
  for log_file in \"\$src\"/shard-*.out \"\$src\"/LOG-shard-*; do
    [[ -f \"\$log_file\" ]] || continue
    tail -n \"\$collect_log_tail_lines\" \"\$log_file\" > \"\$dst\"/\"\$(basename \"\$log_file\")\" 2>/dev/null || true
  done
  if [[ \"\$collect_top\" == 1 ]]; then
    if [[ -f \"\$src\"/top.out ]]; then
      tail -n \"\$collect_log_tail_lines\" \"\$src\"/top.out > \"\$dst\"/top.out 2>/dev/null || true
    fi
  fi
done
for output_dir in $(cloudlab_q "$legacy_output_dir") /users/$(cloudlab_q "$NOFDB_EVAL_USER")/outputs /root/outputs; do
  [[ -d \"\$output_dir\" ]] || continue
  cp -f \"\$output_dir\"/monitor-\"\$suffix\".log \"\$dst\"/ 2>/dev/null || true
  if [[ -d \"\$output_dir\"/cpu_accounting-\"\$suffix\" ]]; then
    mkdir -p \"\$dst\"/cpu_accounting
    cp -a \"\$output_dir\"/cpu_accounting-\"\$suffix\"/. \"\$dst\"/cpu_accounting/ 2>/dev/null || true
  fi
  if [[ -d \"\$output_dir\"/node_cpu_accounting-\"\$suffix\" ]]; then
    mkdir -p \"\$dst\"/node_cpu_accounting
    cp -a \"\$output_dir\"/node_cpu_accounting-\"\$suffix\"/. \"\$dst\"/node_cpu_accounting/ 2>/dev/null || true
  fi
  if [[ -d \"\$output_dir\"/breakdown ]]; then
    mkdir -p \"\$dst\"/breakdown
    cp -a \"\$output_dir\"/breakdown/. \"\$dst\"/breakdown/ 2>/dev/null || true
  fi
done
	"
    rubbledb_collect_root_dir_with_retry "$server" "$remote_server_round" "$local_server_round" "server_${idx} round $round" || true
    idx=$((idx + 1))
  done
}

rubbledb_chown_remote_stage() {
  local stage="$1"
  local remote_stage user host
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  user="$NOFDB_EVAL_USER"
  for host in "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}"; do
    cloudlab_ssh_root_or_sudo_bash "$host" "
if [[ -d $(cloudlab_q "$remote_stage") ]]; then
  chown -R $(cloudlab_q "$user"):$(cloudlab_q "$user") $(cloudlab_q "$remote_stage") 2>/dev/null || true
fi
"
  done
}

rubbledb_cleanup_after_failure() {
  shift 3
  local -a servers=("$@")
  local reason="${RUBBLEDB_CLEANUP_REASON:-failed/timeout phase}"

  cloudlab_log "cleaning up RubbleDB processes after $reason"
  cloudlab_ssh_root_bash "$NOFDB_EVAL_CLIENT" "
sudo killall java timeout >/dev/null 2>&1 || true
pkill -f '[b]ash eval.sh' >/dev/null 2>&1 || true
pkill -f '[b]in/ycsb.sh' >/dev/null 2>&1 || true
" || true

  local server
  for server in "${servers[@]}"; do
    cloudlab_ssh_root_bash "$server" "
sudo killall db_node dstat iostat perf top python3 nethogs >/dev/null 2>&1 || true
pkill -f '[s]erver_start_monitor' >/dev/null 2>&1 || true
pkill -f '[s]erver_kill_monitor' >/dev/null 2>&1 || true
" || true
  done
}

rubbledb_write_round_env() {
  local stage="$1"
  local round="$2"
  local workload="$3"
  local phase="$4"
  local rf="$5"
  local shard_num="$6"
  local kv_size="$7"
  local threads="$8"
  local record_count="$9"
  local operation_count="${10}"
  shift 10
  local -a servers=("$@")

  local remote_stage server_ips_csv server_hosts_csv mode target_rate content
  local read_consistency write_consistency recovery_enabled reply_timeout_ms phase_timeout_seconds
  local durability_mode wal_sync read_fill_cache preserve_after_load preserve_after_run allow_concurrent_memtable_write latency_breakdown breakdown_sample_start_op breakdown_sample_limit time_sync_samples
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local -a server_ips=()
  rubbledb_select_topology "$rf" __rubbledb_unused_hosts server_ips
  server_ips_csv="$(rubbledb_join_csv "${server_ips[@]}")"
  server_hosts_csv="$(rubbledb_join_csv "${servers[@]}")"
  mode="$(rubbledb_scalar MODE rubble)"
  target_rate="$(rubbledb_target_rate "$workload" "$rf")"
  read_consistency="$(rubbledb_scalar READ_CL "$(cloudlab_scalar NOFDB_EVAL_BASELINE_READ_CL ONE)")"
  write_consistency="$(rubbledb_scalar WRITE_CL "$(cloudlab_scalar NOFDB_EVAL_BASELINE_WRITE_CL ALL)")"
  recovery_enabled="$(rubbledb_scalar RECOVERY_ENABLED false)"
  reply_timeout_ms="$(rubbledb_scalar REPLY_TIMEOUT_MS 120000)"
  phase_timeout_seconds="$(rubbledb_scalar PHASE_TIMEOUT_SECONDS 43200)"
  durability_mode="$(rubbledb_scalar DURABILITY_MODE wal_periodic)"
  wal_sync="$(rubbledb_scalar WAL_SYNC 0)"
  read_fill_cache="$(rubbledb_scalar READ_FILL_CACHE 0)"
  preserve_after_load="$(rubbledb_scalar PRESERVE_AFTER_LOAD "")"
  if [[ -z "$preserve_after_load" ]]; then
    preserve_after_load=0
    if [[ "$phase" == load ]] && rubbledb_config_has_run_phase; then
      preserve_after_load=1
    fi
  fi
  preserve_after_run="$(rubbledb_scalar PRESERVE_AFTER_RUN 0)"
  allow_concurrent_memtable_write="$(rubbledb_scalar ALLOW_CONCURRENT_MEMTABLE_WRITE 0)"
  latency_breakdown="$(rubbledb_scalar LATENCY_BREAKDOWN 0)"
  breakdown_sample_start_op="$(rubbledb_scalar BREAKDOWN_SAMPLE_START_OP 1)"
  breakdown_sample_limit="$(rubbledb_scalar BREAKDOWN_SAMPLE_LIMIT 0)"
  time_sync_samples="$(rubbledb_scalar TIME_SYNC_SAMPLES 9)"

  content="baseline=rubbledb
run_id=$NOFDB_EVAL_RUN_ID
workload=$workload
phase=$phase
replication_factor=$rf
shard_num=$shard_num
kv_size=$kv_size
threads=$threads
record_count=$record_count
operation_count=$operation_count
read_consistency=$read_consistency
write_consistency=$write_consistency
rubbledb_read_path=tail
rubbledb_write_ack_path=head_to_tail_ack
rubbledb_durability_mode=$durability_mode
rubbledb_wal_sync=$wal_sync
rubbledb_no_cache_policy=1
rubbledb_read_fill_cache=$read_fill_cache
rubbledb_preserve_after_load=$preserve_after_load
rubbledb_allow_concurrent_memtable_write=$allow_concurrent_memtable_write
rubbledb_latency_breakdown=$latency_breakdown
rubbledb_breakdown_sample_start_op=$breakdown_sample_start_op
rubbledb_breakdown_sample_limit=$breakdown_sample_limit
rubbledb_time_sync_samples=$time_sync_samples
rubbledb_recovery_enabled=$recovery_enabled
rubbledb_reply_timeout_ms=$reply_timeout_ms
rubbledb_phase_timeout_seconds=$phase_timeout_seconds
mode=$mode
target_rate=$target_rate
paper_random_write_source=load:INSERT
paper_random_read_source=run:READ
client_host=$NOFDB_EVAL_CLIENT
client_ip=$NOFDB_EVAL_CLIENT_IP
server_hosts=$server_hosts_csv
server_ips=$server_ips_csv
"
  cloudlab_ssh_root_bash "$NOFDB_EVAL_CLIENT" "mkdir -p $(cloudlab_q "$remote_stage/$round/client"); cat > $(cloudlab_q "$remote_stage/$round/client/round.env") <<'NOFDB_REMOTE_FILE'
$content
NOFDB_REMOTE_FILE"
}

rubbledb_run_point() {
  local stage="$1"
  local workload="$2"
  local phase="$3"
  local rf="$4"
  local shard_num="$5"
  local kv_size="$6"
  local threads="$7"
  local setup_seconds="$8"
  shift 8
  local -a servers=("$@")

  local workload_letter mode target_rate record_count operation_count round suffix remote_stage client_round
  local data_device sst_pool_size sst_padding_bytes target_file_size_base max_num_mems_in_flush rubble_ssh_opts legacy_username legacy_output_dir java_home recovery_enabled reply_timeout_ms phase_timeout_seconds
  local diag_enabled status_interval_ms slow_put_ms
  local durability_mode wal_sync read_fill_cache preserve_after_load preserve_after_run allow_concurrent_memtable_write latency_breakdown breakdown_sample_start_op breakdown_sample_limit time_sync_samples
  local workload_profile_set workload_dir key_overhead ycsb_field_count ycsb_field_length
  local server_ips_csv run_start run_end run_seconds eval_rc local_round op expected_ops runtime_ms throughput latency_avg latency_p99 operations return_ok status
  local -a server_ips=()

  rubbledb_select_topology "$rf" __rubbledb_unused_hosts server_ips
  server_ips_csv="$(rubbledb_join_csv "${server_ips[@]}")"
  workload_letter="$(rubbledb_workload_letter "$workload")"
  mode="$(rubbledb_scalar MODE rubble)"
  target_rate="$(rubbledb_target_rate "$workload" "$rf")"
  record_count="$(rubbledb_count_for_threads RECORD_COUNT "$threads" "$(cloudlab_scalar NOFDB_EVAL_RECORD_COUNT 100000000)")"
  operation_count="$(rubbledb_count_for_threads OPERATION_COUNT "$threads" "$(cloudlab_scalar NOFDB_EVAL_OPERATION_COUNT 100000000)")"
  data_device="$(cloudlab_data_device_for_host "$NOFDB_EVAL_CLIENT")"
  sst_pool_size="$(rubbledb_scalar SST_POOL_SIZE 4000)"
  sst_padding_bytes="$(rubbledb_scalar SST_SLOT_PADDING_BYTES 5242880)"
  target_file_size_base="$(rubbledb_scalar TARGET_FILE_SIZE_BASE 67108864)"
  max_num_mems_in_flush="$(rubbledb_scalar MAX_NUM_MEMS_IN_FLUSH 1)"
  rubble_ssh_opts="$(rubbledb_scalar SSH_OPTS "-o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=30 -o ServerAliveCountMax=6 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR")"
  legacy_username="$(rubbledb_scalar LEGACY_USERNAME root)"
  legacy_output_dir="/users/${legacy_username}/outputs"
  java_home="$(rubbledb_scalar JAVA_HOME /usr/lib/jvm/java-11-openjdk-amd64)"
  recovery_enabled="$(rubbledb_scalar RECOVERY_ENABLED false)"
  reply_timeout_ms="$(rubbledb_scalar REPLY_TIMEOUT_MS 120000)"
  phase_timeout_seconds="$(rubbledb_scalar PHASE_TIMEOUT_SECONDS 43200)"
  diag_enabled="$(rubbledb_scalar DIAG 0)"
  status_interval_ms="$(rubbledb_scalar STATUS_INTERVAL_MS 5000)"
  slow_put_ms="$(rubbledb_scalar SLOW_PUT_MS 5000)"
  durability_mode="$(rubbledb_scalar DURABILITY_MODE wal_periodic)"
  wal_sync="$(rubbledb_scalar WAL_SYNC 0)"
  read_fill_cache="$(rubbledb_scalar READ_FILL_CACHE 0)"
  preserve_after_load="$(rubbledb_scalar PRESERVE_AFTER_LOAD "")"
  if [[ -z "$preserve_after_load" ]]; then
    preserve_after_load=0
    if [[ "$phase" == load ]] && rubbledb_config_has_run_phase; then
      preserve_after_load=1
    fi
  fi
  preserve_after_run="$(rubbledb_scalar PRESERVE_AFTER_RUN 0)"
  allow_concurrent_memtable_write="$(rubbledb_scalar ALLOW_CONCURRENT_MEMTABLE_WRITE 0)"
  latency_breakdown="$(rubbledb_scalar LATENCY_BREAKDOWN 0)"
  breakdown_sample_start_op="$(rubbledb_scalar BREAKDOWN_SAMPLE_START_OP 1)"
  breakdown_sample_limit="$(rubbledb_scalar BREAKDOWN_SAMPLE_LIMIT 0)"
  time_sync_samples="$(rubbledb_scalar TIME_SYNC_SAMPLES 9)"
  workload_profile_set="$(rubbledb_workload_profile_set)"
  ycsb_field_count=""
  ycsb_field_length=""
  if [[ "$workload_profile_set" == twitter_trace ]]; then
    key_overhead="$(rubbledb_scalar KEY_OVERHEAD "$(cloudlab_scalar NOFDB_EVAL_KEY_OVERHEAD 24)")"
    ycsb_field_count=1
    ycsb_field_length=$((kv_size - key_overhead))
    if [[ "$ycsb_field_length" -lt 1 ]]; then
      cloudlab_fail "RubbleDB Twitter kv_size $kv_size too small for key overhead $key_overhead"
    fi
  fi
  [[ "$reply_timeout_ms" =~ ^[0-9]+$ ]] || cloudlab_fail "RubbleDB REPLY_TIMEOUT_MS must be an integer: $reply_timeout_ms"
  [[ "$phase_timeout_seconds" =~ ^[0-9]+$ ]] || cloudlab_fail "RubbleDB PHASE_TIMEOUT_SECONDS must be an integer: $phase_timeout_seconds"
  round="rubbledb_workload-${workload}_phase-${phase}_rf-${rf}_kv-${kv_size}_threads-${threads}"
  if [[ "$workload" == twitter_trace || "$workload" == twitter || "$workload" == trace ]]; then
    local trace_label
    trace_label="$(cloudlab_scalar NOFDB_EVAL_TWITTER_ACTIVE_TRACE_LABEL twitter)"
    trace_label="${trace_label//[^A-Za-z0-9_.-]/_}"
    round="rubbledb_workload-twitter_trace_trace-${trace_label}_phase-${phase}_rf-${rf}_kv-${kv_size}_threads-${threads}"
  fi
  suffix="${round}"
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  client_round="$remote_stage/$round/client"
  workload_dir="workloads"
  if [[ "$workload_profile_set" != legacy ]]; then
    workload_dir="$client_round/workloads"
  fi

  cloudlab_log "rubbledb round workload=$workload phase=$phase rf=$rf shard=$shard_num kv=$kv_size threads=$threads"
  rubbledb_write_round_env "$stage" "$round" "$workload" "$phase" "$rf" "$shard_num" "$kv_size" "$threads" "$record_count" "$operation_count" "${servers[@]}"
  rubbledb_sync_eval_script
  rubbledb_prepare_cpu_accounting "${servers[@]}"
  rubbledb_prepare_node_cpu_accounting "${servers[@]}"

  run_start="$(date +%s)"
  set +e
  cloudlab_ssh_root_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
remote_round=$(cloudlab_q "$client_round")
legacy_output_dir=$(cloudlab_q "$legacy_output_dir")
rm -rf \"\$legacy_output_dir\"
mkdir -p \"\$remote_round\"
cd /root/YCSB
export RUBBLE_CLIENT_IP=$(cloudlab_q "$NOFDB_EVAL_CLIENT_IP")
export RUBBLE_NODE_IPS=$(cloudlab_q "$server_ips_csv")
export RUBBLE_RF=$(cloudlab_q "$rf")
export RUBBLE_REPLICATOR_ADDR=$(cloudlab_q "${NOFDB_EVAL_CLIENT_IP}:50040")
export RUBBLE_YCSB_RECORD_COUNT=$(cloudlab_q "$record_count")
export RUBBLE_YCSB_OPERATION_COUNT=$(cloudlab_q "$operation_count")
export RUBBLE_YCSB_FIELD_COUNT=$(cloudlab_q "$ycsb_field_count")
export RUBBLE_YCSB_FIELD_LENGTH=$(cloudlab_q "$ycsb_field_length")
export RUBBLE_DATA_DEVICE=$(cloudlab_q "$data_device")
export RUBBLE_APPROVED_DATA_DEVICE=$(cloudlab_q "$data_device")
export RUBBLE_TARGET_FILE_SIZE_BASE=$(cloudlab_q "$target_file_size_base")
export RUBBLE_MAX_NUM_MEMS_IN_FLUSH=$(cloudlab_q "$max_num_mems_in_flush")
export RUBBLE_SST_POOL_SIZE=$(cloudlab_q "$sst_pool_size")
export RUBBLE_SST_SLOT_PADDING_BYTES=$(cloudlab_q "$sst_padding_bytes")
export RUBBLE_SSH_OPTS=$(cloudlab_q "$rubble_ssh_opts")
export RUBBLE_RECOVERY_ENABLED=$(cloudlab_q "$recovery_enabled")
export RUBBLE_REPLY_TIMEOUT_MS=$(cloudlab_q "$reply_timeout_ms")
export RUBBLE_DIAG=$(cloudlab_q "$diag_enabled")
export RUBBLE_STATUS_INTERVAL_MS=$(cloudlab_q "$status_interval_ms")
export RUBBLE_SLOW_PUT_MS=$(cloudlab_q "$slow_put_ms")
export RUBBLE_WAL_SYNC=$(cloudlab_q "$wal_sync")
export RUBBLE_READ_FILL_CACHE=$(cloudlab_q "$read_fill_cache")
export RUBBLE_MUTEX_DEBUG=$(cloudlab_q "$(rubbledb_scalar MUTEX_DEBUG 0)")
export RUBBLE_PRESERVE_AFTER_LOAD=$(cloudlab_q "$preserve_after_load")
export RUBBLE_PRESERVE_AFTER_RUN=$(cloudlab_q "$preserve_after_run")
export RUBBLE_ALLOW_CONCURRENT_MEMTABLE_WRITE=$(cloudlab_q "$allow_concurrent_memtable_write")
export RUBBLE_LATENCY_BREAKDOWN=$(cloudlab_q "$latency_breakdown")
export RUBBLE_CPU_ACCOUNTING=$(rubbledb_cpu_accounting_enabled && printf 1 || printf 0)
export RUBBLE_CPU_ACCOUNTING_SCRIPT=/mnt/data/rocksdb/rubble/process_cpu_accounting.sh
export RUBBLE_CPU_ACCOUNTING_DIR=$(cloudlab_q "$legacy_output_dir/cpu_accounting-$suffix")
export RUBBLE_REPLICATOR_CPU_ACCOUNTING=$(rubbledb_cpu_accounting_enabled && printf 1 || printf 0)
export RUBBLE_REPLICATOR_CPU_ACCOUNTING_SCRIPT=/root/YCSB/process_cpu_accounting.sh
export RUBBLE_NODE_CPU_ACCOUNTING=$(rubbledb_full_stack_cpu_enabled && printf 1 || printf 0)
export RUBBLE_NODE_CPU_ACCOUNTING_SCRIPT=/mnt/data/rocksdb/rubble/node_cpu_accounting.sh
export RUBBLE_NODE_CPU_ACCOUNTING_DIR=$(cloudlab_q "$legacy_output_dir/node_cpu_accounting-$suffix")
export RUBBLE_LEGACY_CPU_MONITOR=$(cloudlab_q "$(rubbledb_scalar LEGACY_CPU_MONITOR auto)")
export RUBBLE_LEGACY_SERVER_STATS=$(cloudlab_q "$(rubbledb_scalar LEGACY_SERVER_STATS auto)")
export RUBBLE_BREAKDOWN_SAMPLE_START_OP=$(cloudlab_q "$breakdown_sample_start_op")
export RUBBLE_BREAKDOWN_SAMPLE_LIMIT=$(cloudlab_q "$breakdown_sample_limit")
export RUBBLE_TIME_SYNC_SAMPLES=$(cloudlab_q "$time_sync_samples")
export RUBBLE_PHASE=$(cloudlab_q "$phase")
export RUBBLE_WORKLOAD_DIR=$(cloudlab_q "$workload_dir")
export RUBBLE_SKIP_LEGACY_POSTPROCESS=$(cloudlab_q "$(rubbledb_scalar SKIP_LEGACY_POSTPROCESS 1)")
export JAVA_HOME=$(cloudlab_q "$java_home")
export PATH=\"\$JAVA_HOME/bin:\$PATH\"
\"\$JAVA_HOME/bin/java\" -version > \"\$remote_round/java.version\" 2>&1
workload_dir=$(cloudlab_q "$workload_dir")
$(rubbledb_workload_profile_remote_script "$workload_profile_set")
phase_timeout_seconds=$(cloudlab_q "$phase_timeout_seconds")
echo \"phase_timeout_seconds=\$phase_timeout_seconds\" > \"\$remote_round/harness.env\"
echo \"reply_timeout_ms=\$RUBBLE_REPLY_TIMEOUT_MS\" >> \"\$remote_round/harness.env\"
echo \"rubble_ycsb_field_count=\$RUBBLE_YCSB_FIELD_COUNT\" >> \"\$remote_round/harness.env\"
echo \"rubble_ycsb_field_length=\$RUBBLE_YCSB_FIELD_LENGTH\" >> \"\$remote_round/harness.env\"
echo \"rubble_diag=\$RUBBLE_DIAG\" >> \"\$remote_round/harness.env\"
echo \"rubble_status_interval_ms=\$RUBBLE_STATUS_INTERVAL_MS\" >> \"\$remote_round/harness.env\"
echo \"rubble_slow_put_ms=\$RUBBLE_SLOW_PUT_MS\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_durability_mode=$durability_mode\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_wal_sync=\$RUBBLE_WAL_SYNC\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_no_cache_policy=1\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_read_fill_cache=\$RUBBLE_READ_FILL_CACHE\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_mutex_debug=\$RUBBLE_MUTEX_DEBUG\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_preserve_after_load=\$RUBBLE_PRESERVE_AFTER_LOAD\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_preserve_after_run=\$RUBBLE_PRESERVE_AFTER_RUN\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_allow_concurrent_memtable_write=\$RUBBLE_ALLOW_CONCURRENT_MEMTABLE_WRITE\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_latency_breakdown=\$RUBBLE_LATENCY_BREAKDOWN\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_cpu_accounting=\$RUBBLE_CPU_ACCOUNTING\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_cpu_accounting_dir=\$RUBBLE_CPU_ACCOUNTING_DIR\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_replicator_cpu_accounting=\$RUBBLE_REPLICATOR_CPU_ACCOUNTING\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_replicator_cpu_accounting_script=\$RUBBLE_REPLICATOR_CPU_ACCOUNTING_SCRIPT\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_node_cpu_accounting=\$RUBBLE_NODE_CPU_ACCOUNTING\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_node_cpu_accounting_dir=\$RUBBLE_NODE_CPU_ACCOUNTING_DIR\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_legacy_cpu_monitor=\$RUBBLE_LEGACY_CPU_MONITOR\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_legacy_server_stats=\$RUBBLE_LEGACY_SERVER_STATS\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_breakdown_sample_start_op=\$RUBBLE_BREAKDOWN_SAMPLE_START_OP\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_breakdown_sample_limit=\$RUBBLE_BREAKDOWN_SAMPLE_LIMIT\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_time_sync_samples=\$RUBBLE_TIME_SYNC_SAMPLES\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_workload_profile_set=$(cloudlab_q "$workload_profile_set")\" >> \"\$remote_round/harness.env\"
echo \"rubbledb_workload_dir=\$RUBBLE_WORKLOAD_DIR\" >> \"\$remote_round/harness.env\"
run_cmd=(bash eval.sh $(cloudlab_q "$phase") $(cloudlab_q "$workload_letter") $(cloudlab_q "$target_rate") $(cloudlab_q "$suffix") $(cloudlab_q "$threads") $(cloudlab_q "$mode") $(cloudlab_q "$shard_num") $(cloudlab_q "$rf") $(cloudlab_q "$legacy_username"))
set +e
if command -v timeout >/dev/null 2>&1; then
  /usr/bin/time -p -o \"\$remote_round/${phase}.time\" \
    timeout --kill-after=60s \"\${phase_timeout_seconds}s\" \"\${run_cmd[@]}\" \
    > \"\$remote_round/${phase}.stdout.log\" 2> \"\$remote_round/${phase}.stderr.log\"
else
  echo \"timeout command not found; running without phase timeout\" >> \"\$remote_round/harness.env\"
  /usr/bin/time -p -o \"\$remote_round/${phase}.time\" \
    \"\${run_cmd[@]}\" \
    > \"\$remote_round/${phase}.stdout.log\" 2> \"\$remote_round/${phase}.stderr.log\"
fi
phase_rc=\$?
set -e
cp -f ycsb.out replicator.out \"\$remote_round\"/ 2>/dev/null || true
if [[ -d \"\$legacy_output_dir/breakdown\" ]]; then
  mkdir -p \"\$remote_round/breakdown\"
  cp -a \"\$legacy_output_dir/breakdown/.\" \"\$remote_round/breakdown/\" 2>/dev/null || true
fi
if [[ -d \"\$legacy_output_dir/cpu_accounting-$suffix\" ]]; then
  mkdir -p \"\$remote_round/cpu_accounting\"
  cp -a \"\$legacy_output_dir/cpu_accounting-$suffix/.\" \"\$remote_round/cpu_accounting/\" 2>/dev/null || true
fi
exit \"\$phase_rc\"
"
  eval_rc=$?
  set -e
  run_end="$(date +%s)"
  run_seconds=$((run_end - run_start))

  local cleanup_done=0
  rubbledb_collect_round "$stage" "$round" "$suffix" "${servers[@]}"
  local_round="$NOFDB_EVAL_RAW_DIR/$stage/$round"
  op="$(rubbledb_metric_op_for_phase "$phase" "$workload")"
  if [[ "$phase" == load ]]; then
    expected_ops="$record_count"
  else
    expected_ops="$operation_count"
  fi
  runtime_ms="$(rubbledb_parse_ycsb_metric "$local_round" "" "RunTime(ms)")"
  throughput="$(rubbledb_parse_ycsb_metric "$local_round" "" "Throughput(ops/sec)")"
  if [[ "$op" == "MIXED" ]]; then
    operations="$expected_ops"
    return_ok="$expected_ops"
    latency_avg="NA"
    latency_p99="NA"
  else
    operations="$(rubbledb_parse_ycsb_metric "$local_round" "$op" "Operations")"
    return_ok="$(rubbledb_parse_ycsb_metric "$local_round" "$op" "Return=OK")"
    latency_avg="$(rubbledb_parse_ycsb_metric "$local_round" "$op" "AverageLatency(us)")"
    latency_p99="$(rubbledb_parse_ycsb_metric "$local_round" "$op" "99thPercentileLatency(us)")"
  fi

  status="ok"
  if [[ "$op" == "MIXED" && "$runtime_ms" != "NA" && "$throughput" != "NA" ]]; then
    if [[ "$eval_rc" -ne 0 ]]; then
      status="ok_mixed_overall_eval_rc:$eval_rc"
      eval_rc=0
    else
      status="ok_mixed_overall"
    fi
  elif [[ "$runtime_ms" == "NA" || "$throughput" == "NA" || "$operations" == "NA" || "$return_ok" == "NA" || "$latency_avg" == "NA" || "$latency_p99" == "NA" ]]; then
    if [[ "$eval_rc" -eq 124 ]]; then
      status="failed:phase_timeout"
    elif [[ "$eval_rc" -ne 0 ]]; then
      status="failed:eval_rc_${eval_rc}_missing_ycsb_metrics"
    else
      status="failed:missing_ycsb_metrics"
    fi
    eval_rc=32
  elif ! rubbledb_numeric_equal "$operations" "$expected_ops" || ! rubbledb_numeric_equal "$return_ok" "$expected_ops"; then
    status="failed:bad_ycsb_returns"
    eval_rc=33
  elif [[ "$eval_rc" -ne 0 ]]; then
    if [[ "$runtime_ms" != "NA" && "$throughput" != "NA" ]]; then
      status="ok_ycsb_metrics_eval_rc:$eval_rc"
      eval_rc=0
    else
      status="failed:$eval_rc"
    fi
  fi

  if [[ "$eval_rc" -ne 0 && "$cleanup_done" -eq 0 ]]; then
    rubbledb_cleanup_after_failure "$stage" "$round" "$suffix" "${servers[@]}"
    cleanup_done=1
  fi

  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    rubbledb "$status" "$workload" "$phase" "$rf" "$shard_num" "$kv_size" "$threads" \
    "$record_count" "$operation_count" "$setup_seconds" "$run_seconds" "$runtime_ms" "$throughput" "$op" "$operations" "$return_ok" "$latency_avg" "$latency_p99" \
    >> "$NOFDB_EVAL_RAW_DIR/$stage/summary.tsv"
  printf '%s\t%s\n' "$round" "$latency_p99" >> "$NOFDB_EVAL_RAW_DIR/$stage/p99_latency.tsv"

  return "$eval_rc"
}

cloudlab_run_rubbledb_baseline() {
  local stage="rubbledb_baseline"
  if ! rubbledb_stage_enabled; then
    cloudlab_log "skip RubbleDB baseline; enable with NOFDB_EVAL_RUN_RUBBLEDB_BASELINE=1"
    return 0
  fi

  rubbledb_require_config
  mkdir -p "$NOFDB_EVAL_RAW_DIR/$stage"
  printf 'baseline\tstatus\tworkload\tphase\treplication_factor\tshard_num\tkv_size\tthreads\trecord_count\toperation_count\tsetup_seconds\trun_wall_seconds\tycsb_runtime_ms\tthroughput_ops_per_sec\toperation_section\toperations\treturn_ok_operations\tavg_latency_us\tp99_latency_us\n' \
    > "$NOFDB_EVAL_RAW_DIR/$stage/summary.tsv"
  printf 'round\tp99_latency_us\n' > "$NOFDB_EVAL_RAW_DIR/$stage/p99_latency.tsv"

  local -a workloads replication_factors client_threads kv_sizes phases
  rubbledb_set_matrix_arrays workloads replication_factors client_threads kv_sizes phases
  rubbledb_validate_paper_policy workloads phases

  local rf shard_num setup_seconds workload phase kv_size threads rc
  local -a servers=()
  rc=0

  for rf in "${replication_factors[@]}"; do
    rubbledb_select_topology "$rf" servers __rubbledb_server_ips
    shard_num="$(rubbledb_shard_num_for_rf "$rf")"
    RUBBLEDB_CLEANUP_REASON="pre-run cleanup" \
      rubbledb_cleanup_after_failure "$stage" "pre_rf${rf}" "" "${servers[@]}"
    setup_seconds="$(rubbledb_setup_rf "$stage" "$rf" "$shard_num" "${servers[@]}")" || {
      cloudlab_log "RubbleDB setup failed for rf=$rf"
      return 2
    }
    rubbledb_wait_ycsb_build "$NOFDB_EVAL_CLIENT" || return 31

    for workload in "${workloads[@]}"; do
      for kv_size in "${kv_sizes[@]}"; do
        for threads in "${client_threads[@]}"; do
          for phase in "${phases[@]}"; do
            if ! rubbledb_run_point "$stage" "$workload" "$phase" "$rf" "$shard_num" "$kv_size" "$threads" "$setup_seconds" "${servers[@]}"; then
              rc=1
              break 4
            fi
          done
        done
      done
    done
    [[ "$rc" -eq 0 ]] || break
  done

  rubbledb_chown_remote_stage "$stage" || true
  [[ "$rc" -eq 0 ]] || cloudlab_fail "RubbleDB baseline failed"
}

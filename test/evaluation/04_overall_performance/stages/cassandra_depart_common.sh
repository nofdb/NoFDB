#!/usr/bin/env bash

cassandra_depart_bool_enabled() {
  case "${1:-}" in
    1|true|TRUE|True|yes|YES|Yes|on|ON|On) return 0 ;;
    *) return 1 ;;
  esac
}

cassandra_depart_upper() {
  printf '%s\n' "$1" | tr '[:lower:]-' '[:upper:]_'
}

cassandra_depart_scalar() {
  local baseline="$1"
  local suffix="$2"
  local default_value="$3"
  local upper value var_name
  upper="$(cassandra_depart_upper "$baseline")"
  var_name="NOFDB_EVAL_${upper}_${suffix}"
  eval "value=\"\${${var_name}:-}\""
  if [[ -n "$value" ]]; then
    printf '%s\n' "$value"
    return 0
  fi
  cloudlab_scalar "NOFDB_EVAL_BASELINE_${suffix}" "$default_value"
}

cassandra_depart_source_root() {
  local baseline="$1"
  case "$baseline" in
    cassandra)
      cassandra_depart_scalar "$baseline" SOURCE_ROOT ""
      ;;
    depart)
      cassandra_depart_scalar "$baseline" SOURCE_ROOT "$(cloudlab_remote_repo)/deps/depart-nofdb"
      ;;
    *)
      cloudlab_fail "unknown Cassandra-family baseline: $baseline"
      ;;
  esac
}

cassandra_depart_data_root() {
  local default_root
  default_root="$(cloudlab_scalar NOFDB_EVAL_PREWRITE_MOUNT_ROOT "")"
  [[ -n "$default_root" ]] || cloudlab_fail "NOFDB_EVAL_PREWRITE_MOUNT_ROOT is required for Cassandra/DEPART baselines"
  cloudlab_scalar NOFDB_EVAL_BASELINE_DATA_ROOT "${default_root%/}/04_overall_performance"
}

cassandra_depart_repair_data_root_enabled() {
  local baseline="$1"
  local value
  value="$(cassandra_depart_scalar "$baseline" REPAIR_DATA_ROOT "$(cloudlab_scalar NOFDB_EVAL_BASELINE_REPAIR_DATA_ROOT 0)")"
  cassandra_depart_bool_enabled "$value"
}

cassandra_depart_ensure_filesystem_data_root() {
  local host="$1"
  local baseline="$2"
  local data_root="$3"
  local data_device="$4"
  local mount_root owner

  mount_root="$(cloudlab_scalar NOFDB_EVAL_PREWRITE_MOUNT_ROOT "")"
  [[ -n "$mount_root" ]] || cloudlab_fail "NOFDB_EVAL_PREWRITE_MOUNT_ROOT is required to repair $baseline data root"
  case "$data_root" in
    "$mount_root"|"$mount_root"/*) ;;
    *) cloudlab_fail "refusing $baseline data-root repair outside prewrite mount root: data=$data_root mount=$mount_root" ;;
  esac

  owner="$(cloudlab_scalar NOFDB_EVAL_USER "")"
  [[ -n "$owner" ]] || cloudlab_fail "NOFDB_EVAL_USER is required to repair $baseline data root"

  cloudlab_log "$baseline ensure filesystem data root on $host: $data_root"
  cloudlab_ssh_root_or_sudo_bash "$host" "
set -euo pipefail
mount_root=$(cloudlab_q "$mount_root")
data_root=$(cloudlab_q "$data_root")
data_device=$(cloudlab_q "$data_device")
owner=$(cloudlab_q "$owner")

[[ \"\$data_device\" =~ ^/dev/nvme[0-9]+n[0-9]+$ ]] || {
  echo \"refusing non-whole-NVMe data device: \$data_device\" >&2
  exit 60
}
[[ -b \"\$data_device\" ]] || {
  echo \"missing data device: \$data_device\" >&2
  exit 61
}
id \"\$owner\" >/dev/null 2>&1 || {
  echo \"missing owner user: \$owner\" >&2
  exit 62
}

owner_group=\"\$(id -gn \"\$owner\" 2>/dev/null || true)\"
if [[ -n \"\$owner_group\" ]]; then
  owner_spec=\"\$owner:\$owner_group\"
else
  owner_spec=\"\$owner\"
fi

case \"\$data_root\" in
  \"\$mount_root\"|\"\$mount_root\"/*) ;;
  *) echo \"refusing repair outside mount root: data=\$data_root mount=\$mount_root\" >&2; exit 63 ;;
esac

source_uses_device() {
  local source=\"\$1\"
  local dev=\"\$2\"
  [[ \"\$source\" == \"\$dev\"* ]]
}

for active_path in / /users /users/$(cloudlab_q "$owner") /users/$(cloudlab_q "$owner")/setups; do
  active_src=\"\$(findmnt -n -T \"\$active_path\" -o SOURCE 2>/dev/null || true)\"
  if source_uses_device \"\$active_src\" \"\$data_device\"; then
    echo \"refusing active system/user device: device=\$data_device path=\$active_path source=\$active_src\" >&2
    exit 64
  fi
done

while read -r swap_src; do
  [[ -n \"\$swap_src\" ]] || continue
  if source_uses_device \"\$swap_src\" \"\$data_device\"; then
    echo \"refusing active swap device: device=\$data_device swap=\$swap_src\" >&2
    exit 65
  fi
done < <(swapon --show --noheadings --output NAME || true)

stop_rubble_processes() {
  pkill -f '[s]erver_start_monitor' >/dev/null 2>&1 || true
  pkill -f '[s]erver_kill_monitor' >/dev/null 2>&1 || true
  killall db_node dstat iostat perf top python3 nethogs >/dev/null 2>&1 || true
}

unmount_path() {
  local mountpoint=\"\$1\"
  [[ -n \"\$mountpoint\" ]] || return 0
  findmnt -rn --mountpoint \"\$mountpoint\" >/dev/null 2>&1 || return 0
  umount \"\$mountpoint\" >/dev/null 2>&1 && return 0
  fuser -km \"\$mountpoint\" >/dev/null 2>&1 || true
  sleep 1
  umount \"\$mountpoint\" >/dev/null 2>&1 && return 0
  umount -l \"\$mountpoint\" >/dev/null 2>&1 || true
}

unmount_data_device_tree() {
  local mountpoint
  while read -r mountpoint; do
    [[ -n \"\$mountpoint\" ]] || continue
    unmount_path \"\$mountpoint\"
  done < <(lsblk -nrpo MOUNTPOINT \"\$data_device\" 2>/dev/null | awk 'NF' | sort -r)
}

current_mount=\"\$(findmnt -rn --mountpoint \"\$mount_root\" -o SOURCE 2>/dev/null || true)\"
if [[ -n \"\$current_mount\" ]]; then
  current_real=\"\$(readlink -f \"\$current_mount\" 2>/dev/null || printf '%s' \"\$current_mount\")\"
  device_real=\"\$(readlink -f \"\$data_device\" 2>/dev/null || printf '%s' \"\$data_device\")\"
  if [[ \"\$current_real\" == \"\$device_real\" ]]; then
    chown \"\$owner_spec\" \"\$mount_root\"
    mkdir -p \"\$data_root\"
    chown \"\$owner_spec\" \"\$data_root\"
    chmod u+rwx \"\$mount_root\" \"\$data_root\"
    df -h \"\$mount_root\"
    exit 0
  fi
  if [[ \"\$current_real\" == \"\$device_real\"* ]]; then
    unmount_path \"\$mount_root\"
  else
    echo \"refusing to replace unrelated mount at \$mount_root: source=\$current_mount\" >&2
    exit 66
  fi
fi

stop_rubble_processes
unmount_data_device_tree
mkdir -p \"\$mount_root\"
wipefs -a \"\$data_device\" >/dev/null 2>&1 || true
blockdev --rereadpt \"\$data_device\" >/dev/null 2>&1 || true
mkfs.ext4 -F \"\$data_device\" >/dev/null
mount \"\$data_device\" \"\$mount_root\"
chown \"\$owner_spec\" \"\$mount_root\"
chmod u+rwx \"\$mount_root\"
mkdir -p \"\$data_root\"
chown \"\$owner_spec\" \"\$data_root\"
chmod u+rwx \"\$data_root\"
df -h \"\$mount_root\"
"
}

cassandra_depart_deploy_root() {
  local baseline="$1"
  local data_root
  data_root="$(cassandra_depart_data_root)"
  cassandra_depart_scalar "$baseline" DEPLOY_ROOT "${data_root%/}/${baseline}"
}

cassandra_depart_ycsb_root() {
  cloudlab_scalar NOFDB_EVAL_BASELINE_JAVA_YCSB_ROOT ""
}

cassandra_depart_ycsb_prebuild_dir() {
  local ycsb_root
  ycsb_root="$(cassandra_depart_ycsb_root)"
  cloudlab_scalar NOFDB_EVAL_BASELINE_YCSB_PREBUILD_DIR "${ycsb_root%/}/.nofdb-prebuilt/cassandra-cql"
}

cassandra_depart_ycsb_prebuild_runner() {
  printf '%s/ycsb-cassandra-cql\n' "$(cassandra_depart_ycsb_prebuild_dir)"
}

cassandra_depart_build_cache_dir() {
  local baseline="$1"
  cassandra_depart_scalar "$baseline" BUILD_CACHE_DIR "${NOFDB_EVAL_OUTPUT_ROOT%/}/build_cache/04_overall_performance/${baseline}"
}

cassandra_depart_join_csv() {
  local sep=""
  local value
  for value in "$@"; do
    printf '%s%s' "$sep" "$value"
    sep=","
  done
  printf '\n'
}

cassandra_depart_default_initial_tokens() {
  local count="$1"
  python3 - "$count" <<'PY'
import sys

count = int(sys.argv[1])
if count < 1:
    raise SystemExit("server count must be >= 1")
low = -(2**63)
span = 2**64
tokens = [low + ((2 * i + 1) * span) // (2 * count) for i in range(count)]
print(",".join(str(token) for token in tokens))
PY
}

cassandra_depart_write_remote_file() {
  local host="$1"
  local remote_path="$2"
  local content="$3"
  cloudlab_ssh_bash "$host" "mkdir -p $(cloudlab_q "$(dirname "$remote_path")"); cat > $(cloudlab_q "$remote_path") <<'NOFDB_REMOTE_FILE'
$content
NOFDB_REMOTE_FILE"
}

cassandra_depart_stage_enabled() {
  local baseline="$1"
  local upper value
  upper="$(cassandra_depart_upper "$baseline")"
  eval "value=\"\${NOFDB_EVAL_RUN_${upper}_BASELINE:-}\""
  if [[ -z "$value" ]]; then
    value="$(cloudlab_scalar NOFDB_EVAL_RUN_CASSANDRA_FAMILY_BASELINES 0)"
  fi
  cassandra_depart_bool_enabled "$value"
}

cassandra_depart_count_for_threads() {
  local baseline="$1"
  local suffix="$2"
  local threads="$3"
  local default_value="$4"

  local per_thread
  per_thread="$(cassandra_depart_scalar "$baseline" "${suffix}_PER_THREAD" "")"
  if [[ -n "$per_thread" ]]; then
    [[ "$per_thread" =~ ^[0-9]+$ ]] || cloudlab_fail "$baseline ${suffix}_PER_THREAD must be an integer: $per_thread"
    [[ "$threads" =~ ^[0-9]+$ ]] || cloudlab_fail "$baseline threads must be an integer: $threads"
    printf '%s\n' "$((per_thread * threads))"
    return 0
  fi

  cassandra_depart_scalar "$baseline" "$suffix" "$default_value"
}

cassandra_depart_phase_export_op() {
  local workload="$1"
  local phase="$2"

  if [[ "$phase" == load ]]; then
    printf 'INSERT\n'
    return 0
  fi

  case "$workload" in
    workloada)
      printf 'MIXED\n'
      ;;
    workloadb)
      printf 'MIXED\n'
      ;;
    random_read|workloadc)
      printf 'READ\n'
      ;;
    workloadd)
      printf 'MIXED\n'
      ;;
    workloadf)
      printf 'MIXED\n'
      ;;
    twitter_trace)
      printf 'MIXED\n'
      ;;
    random_write|workloadg)
      printf 'UPDATE\n'
      ;;
    *)
      cloudlab_fail "unknown Cassandra-family workload for export validation: $workload"
      ;;
  esac
}

cassandra_depart_export_validation_mode() {
  local baseline="$1"
  local workload="$2"
  local phase="$3"

  if [[ "$baseline" == depart && "$phase" == run ]] && [[ "$workload" == random_read || "$workload" == workloadc ]]; then
    printf 'allow_read_not_found\n'
    return 0
  fi
  if [[ "$phase" == run ]] && { cloudlab_ycsb_workload_is_mixed "$workload" || [[ "$workload" == twitter_trace ]]; }; then
    printf 'mixed_overall\n'
    return 0
  fi
  printf 'strict_ok\n'
}

cassandra_depart_remote_export_validator() {
  cat <<'EOF'
validate_ycsb_export() {
  local export_file="$1"
  local op_label="$2"
  local expected_ops="$3"
  local validation_mode="${4:-strict_ok}"

  awk -F, -v op_label="$op_label" -v expected_ops="$expected_ops" -v validation_mode="$validation_mode" '
    function trim(value) {
      gsub(/^[ \t]+|[ \t]+$/, "", value)
      return value
    }
    {
      metric = trim($1)
      key = trim($2)
      value = trim($3) + 0
      if (metric == "[" op_label "]" && key == "Operations") {
        ops = value
      }
      if (metric == "[" op_label "]" && key == "Return=OK") {
        ok = value
      }
      if (metric == "[" op_label "]" && key == "Return=NOT_FOUND") {
        not_found = value
      }
      if (metric == "[" op_label "-FAILED]" && key == "Operations") {
        failed_ops = value
      }
      if (metric == "[OVERALL]" && key == "RunTime(ms)") {
        runtime_ms = value
      }
      if (metric == "[OVERALL]" && key == "Throughput(ops/sec)") {
        throughput = value
      }
    }
    END {
      if (validation_mode == "mixed_overall") {
        if (runtime_ms > 0 && throughput > 0) {
          exit 0
        }
        printf("invalid mixed export: expected overall runtime/throughput file=%s runtime=%s throughput=%s\n",
               FILENAME, runtime_ms, throughput) > "/dev/stderr"
        exit 1
      }
      if (validation_mode == "allow_read_not_found" && op_label == "READ") {
        total = ok + not_found
        if (total == expected_ops && (failed_ops == 0 || failed_ops == not_found)) {
          exit 0
        }
        printf("invalid export: op=%s mode=%s expected=%s ok=%s not_found=%s failed_ops=%s file=%s\n",
               op_label, validation_mode, expected_ops, ok, not_found, failed_ops, FILENAME) > "/dev/stderr"
        exit 1
      }
      if (ops == expected_ops && ok == expected_ops) {
        exit 0
      }
      printf("invalid export: op=%s expected=%s ops=%s ok=%s file=%s\n",
             op_label, expected_ops, ops, ok, FILENAME) > "/dev/stderr"
      exit 1
    }
  ' "$export_file"
}
EOF
}

cassandra_depart_set_matrix_arrays() {
  local workloads_name="$1"
  local rf_name="$2"
  local threads_name="$3"
  local kv_sizes_name="$4"
  local phases_name="$5"

  if declare -p NOFDB_EVAL_BASELINE_WORKLOADS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$workloads_name" NOFDB_EVAL_BASELINE_WORKLOADS
  elif declare -p NOFDB_EVAL_WORKLOADS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$workloads_name" NOFDB_EVAL_WORKLOADS
  else
    eval "$workloads_name=(random_read)"
  fi

  if declare -p NOFDB_EVAL_BASELINE_REPLICATION_FACTORS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$rf_name" NOFDB_EVAL_BASELINE_REPLICATION_FACTORS
  elif declare -p NOFDB_EVAL_REPLICATION_FACTORS >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$rf_name" NOFDB_EVAL_REPLICATION_FACTORS
  else
    eval "$rf_name=(2 3)"
  fi

  if declare -p NOFDB_EVAL_BASELINE_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$threads_name" NOFDB_EVAL_BASELINE_CLIENT_THREAD_SWEEP
  elif declare -p NOFDB_EVAL_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$threads_name" NOFDB_EVAL_CLIENT_THREAD_SWEEP
  else
    eval "$threads_name=(1 2 4 8 16)"
  fi

  if declare -p NOFDB_EVAL_BASELINE_KV_SIZES >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$kv_sizes_name" NOFDB_EVAL_BASELINE_KV_SIZES
  elif declare -p NOFDB_EVAL_KV_SIZES >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$kv_sizes_name" NOFDB_EVAL_KV_SIZES
  else
    eval "$kv_sizes_name=(\"$(cloudlab_scalar NOFDB_EVAL_KV_SIZE 1024)\")"
  fi

  cloudlab_set_array_from_config "$phases_name" NOFDB_EVAL_BASELINE_PHASES load run
}

cassandra_depart_validate_paper_policy() {
  local baseline="$1"
  local workloads_name="$2"
  local phases_name="$3"

  local -a policy_workloads policy_phases
  eval "policy_workloads=(\"\${${workloads_name}[@]}\")"
  eval "policy_phases=(\"\${${phases_name}[@]}\")"

  local allow_legacy_update
  allow_legacy_update="$(cassandra_depart_scalar "$baseline" ALLOW_LEGACY_UPDATE_RUN 0)"

  local workload
  for workload in "${policy_workloads[@]}"; do
    case "$workload" in
      random_read|workloadc)
        ;;
      random_write|workloadg)
        if ! cassandra_depart_bool_enabled "$allow_legacy_update"; then
          cloudlab_fail "$baseline experiment-04 paper-current policy does not run $workload. Use random_read only: load supplies random_write/INSERT metrics, then the generated random_read run supplies random_read/READ metrics."
        fi
        ;;
      *)
        cloudlab_fail "$baseline unsupported experiment-04 workload: $workload"
        ;;
    esac
  done

  local allow_breakdown_load_only
  allow_breakdown_load_only="$(cassandra_depart_scalar "$baseline" LATENCY_BREAKDOWN "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_LATENCY_BREAKDOWN 0)")"

  if ! cassandra_depart_bool_enabled "$allow_legacy_update" && ! cassandra_depart_bool_enabled "$allow_breakdown_load_only"; then
    if [[ "${#policy_phases[@]}" -ne 2 || "${policy_phases[0]}" != load || "${policy_phases[1]}" != run ]]; then
      cloudlab_fail "$baseline experiment-04 phases must be exactly: load run"
    fi
  elif cassandra_depart_bool_enabled "$allow_breakdown_load_only"; then
    if [[ "${#policy_phases[@]}" -ne 1 || "${policy_phases[0]}" != load ]]; then
      cloudlab_fail "$baseline latency-breakdown policy must run exactly one phase: load"
    fi
  fi
}

cassandra_depart_java_workload_name() {
  local workload="$1"

  if declare -p NOFDB_EVAL_BASELINE_WORKLOAD_MAP >/dev/null 2>&1; then
    local count i entry key value
    eval "count=\"\${#NOFDB_EVAL_BASELINE_WORKLOAD_MAP[@]}\""
    i=0
    while [[ "$i" -lt "$count" ]]; do
      eval "entry=\"\${NOFDB_EVAL_BASELINE_WORKLOAD_MAP[$i]}\""
      IFS='|' read -r key value <<< "$entry"
      if [[ "$key" == "$workload" ]]; then
        printf '%s\n' "$value"
        return 0
      fi
      i=$((i + 1))
    done
  fi

  case "$workload" in
    random_read)
      # Paper-current random_read uses generated uniform content before this
      # fallback path is considered.
      printf 'workloadc\n'
      ;;
    random_write)
      printf 'workloadg\n'
      ;;
    load)
      printf 'workloada\n'
      ;;
    *)
      printf '%s\n' "$workload"
      ;;
  esac
}

cassandra_depart_java_workload_path() {
  local ycsb_root="$1"
  local workload="$2"
  local mapped
  mapped="$(cassandra_depart_java_workload_name "$workload")"
  if [[ "$mapped" == /* ]]; then
    printf '%s\n' "$mapped"
  else
    printf '%s/workloads/%s\n' "${ycsb_root%/}" "$mapped"
  fi
}

cassandra_depart_generated_workload_content() {
  local workload="$1"

  case "$workload" in
    random_read)
      cat <<'EOF'
workload=site.ycsb.workloads.CoreWorkload
recordcount=0
operationcount=0
readallfields=true
writeallfields=true
readproportion=1
updateproportion=0
insertproportion=0
scanproportion=0
readmodifywriteproportion=0
requestdistribution=uniform
EOF
      ;;
    random_write)
      cat <<'EOF'
workload=site.ycsb.workloads.CoreWorkload
recordcount=0
operationcount=0
readallfields=true
writeallfields=true
readproportion=0
updateproportion=1
insertproportion=0
scanproportion=0
readmodifywriteproportion=0
requestdistribution=uniform
EOF
      ;;
    twitter_trace)
      local trace_file
      trace_file="$(cloudlab_scalar NOFDB_EVAL_TWITTER_ACTIVE_TRACE_FILE "")"
      [[ -n "$trace_file" ]] || cloudlab_fail "twitter_trace workload requires NOFDB_EVAL_TWITTER_ACTIVE_TRACE_FILE"
      cat <<EOF
recordcount=0
operationcount=0
workload=site.ycsb.workloads.CoreWorkload
readallfields=true
writeallfields=true
tracefile=$trace_file
EOF
      ;;
    *)
      return 1
      ;;
  esac
}

cassandra_depart_round_name() {
  local baseline="$1"
  local workload="$2"
  local rf="$3"
  local kv_size="$4"
  local threads="$5"
  if [[ "$workload" == twitter_trace ]]; then
    local trace_label
    trace_label="$(cloudlab_scalar NOFDB_EVAL_TWITTER_ACTIVE_TRACE_LABEL twitter)"
    trace_label="${trace_label//[^A-Za-z0-9_.-]/_}"
    printf '%s_workload-%s_trace-%s_rf-%s_kv-%s_threads-%s\n' "$baseline" "$workload" "$trace_label" "$rf" "$kv_size" "$threads"
    return 0
  fi
  printf '%s_workload-%s_rf-%s_kv-%s_threads-%s\n' "$baseline" "$workload" "$rf" "$kv_size" "$threads"
}

cassandra_depart_allowed_prefix_args() {
  local prefix
  for prefix in "${NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES[@]}"; do
    printf ' --allowed-prefix %q' "$prefix"
  done
}

cassandra_depart_require_config() {
  local baseline="$1"
  cloudlab_require_core_config
  cloudlab_require_array NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES

  local source_root ycsb_root data_root
  source_root="$(cassandra_depart_source_root "$baseline")"
  ycsb_root="$(cassandra_depart_ycsb_root)"
  data_root="$(cassandra_depart_data_root)"

  [[ -n "$source_root" ]] || cloudlab_fail "missing source root for $baseline. Set NOFDB_EVAL_$(cassandra_depart_upper "$baseline")_SOURCE_ROOT."
  [[ -n "$ycsb_root" ]] || cloudlab_fail "missing Java YCSB root. Set NOFDB_EVAL_BASELINE_JAVA_YCSB_ROOT to a prebuilt YCSB with cassandra-cql."
  [[ "$data_root" == /* ]] || cloudlab_fail "baseline data root must be absolute: $data_root"

  local yaml_tool="$NOFDB_EVAL_REPO_ROOT/setup/evaluation/04_overall_performance/cassandra_yaml_configure.py"
  [[ -f "$yaml_tool" ]] || cloudlab_fail "missing YAML generator: $yaml_tool"
  local latency_patch_tool="$NOFDB_EVAL_REPO_ROOT/setup/evaluation/04_overall_performance/cassandra_family_latency_patch.py"
  [[ -f "$latency_patch_tool" ]] || cloudlab_fail "missing Cassandra-family latency patcher: $latency_patch_tool"
  local ycsb_latency_patch_tool="$NOFDB_EVAL_REPO_ROOT/setup/evaluation/04_overall_performance/cassandra_ycsb_latency_patch.py"
  [[ -f "$ycsb_latency_patch_tool" ]] || cloudlab_fail "missing YCSB Cassandra latency patcher: $ycsb_latency_patch_tool"
  local monitor_tool="$NOFDB_EVAL_REPO_ROOT/test/evaluation/common/process_cpu_monitor.sh"
  [[ -f "$monitor_tool" ]] || cloudlab_fail "missing process monitor: $monitor_tool"

  local server_count ip_count
  server_count="${#NOFDB_EVAL_SERVERS[@]}"
  ip_count=0
  if declare -p NOFDB_EVAL_SERVER_IPS >/dev/null 2>&1; then
    ip_count="${#NOFDB_EVAL_SERVER_IPS[@]}"
  fi
  [[ "$server_count" -eq "$ip_count" ]] || cloudlab_fail "NOFDB_EVAL_SERVERS and NOFDB_EVAL_SERVER_IPS must have the same length: servers=$server_count ips=$ip_count"
}

cassandra_depart_unique_hosts() {
  local -a seen=()
  local host exists
  for host in "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}"; do
    exists=0
    if [[ "${#seen[@]}" -gt 0 ]]; then
      local old
      for old in "${seen[@]}"; do
        if [[ "$old" == "$host" ]]; then
          exists=1
          break
        fi
      done
    fi
    if [[ "$exists" -eq 0 ]]; then
      seen+=("$host")
      printf '%s\n' "$host"
    fi
  done
}

cassandra_depart_host_internal_ip() {
  local host="$1"
  local idx value=""

  if idx="$(cloudlab_node_index_for_host "$host")" &&
     declare -p NOFDB_EVAL_NODE_INTERNAL_IPS >/dev/null 2>&1; then
    eval "value=\"\${NOFDB_EVAL_NODE_INTERNAL_IPS[$idx]:-}\""
  fi

  if [[ -z "$value" ]]; then
    idx=0
    local server
    for server in "${NOFDB_EVAL_SERVERS[@]}"; do
      if [[ "$server" == "$host" || "${server%%.*}" == "${host%%.*}" ]]; then
        if declare -p NOFDB_EVAL_SERVER_IPS >/dev/null 2>&1; then
          eval "value=\"\${NOFDB_EVAL_SERVER_IPS[$idx]:-}\""
        fi
        break
      fi
      idx=$((idx + 1))
    done
  fi

  [[ -n "$value" ]] || cloudlab_fail "missing internal IP for host $host"
  cloudlab_require_internal_test_ip "$value" "internal IP for $host"
  printf '%s\n' "$value"
}

cassandra_depart_prepare_stage_dirs() {
  local stage="$1"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local host
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "mkdir -p $(cloudlab_q "$remote_stage/tools")"
  done < <(cassandra_depart_unique_hosts)
}

cassandra_depart_collect_outputs_lite() {
  local stage="$1"
  local collect_server_stdout="$2"
  local remote_stage local_stage host archive remote_archive
  local collect_via_client cleanup_remote_archives proxy_host proxy_file proxy_dir safe_host internal_ip
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"
  collect_via_client="$(cloudlab_scalar NOFDB_EVAL_COLLECT_VIA_CLIENT 1)"
  cleanup_remote_archives="$(cloudlab_scalar NOFDB_EVAL_COLLECT_CLEANUP_REMOTE_ARCHIVES 0)"

  while IFS= read -r host; do
    if ! cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$remote_stage") ]]"; then
      continue
    fi

    archive="$local_stage/$host/lite_collection.tgz"
    remote_archive="$remote_stage/.nofdb_lite_collection.tgz"
    proxy_host="$host"
    proxy_file="$remote_archive"
    cloudlab_ssh_bash "$host" "
set -euo pipefail
remote_stage=$(cloudlab_q "$remote_stage")
remote_archive=$(cloudlab_q "$remote_archive")
collect_server_stdout=$(cloudlab_q "$collect_server_stdout")
cd \"\$remote_stage\"
mapfile -t files < <(
  find . -type f \
    \( -path './tools/*' \
    -o -path './deploy/*/cassandra.yaml' \
    -o -path './deploy/*/*.log' \
    -o -path './build/*' \
    -o -path './client/*' \
    -o -path './*/cluster_status.log' \
    -o -path './*/schema/*' \
	    -o -path './*/client/*' \
	    -o -path './*/server_*/round.env' \
	    -o -path './*/server_*/*.pid' \
	    -o -path './*/server_*/*_drop_caches.log' \
	    -o -path './*/server_*/breakdown/*.tsv' \
	    -o -path './*/server_*/*_cpu_*.tsv' \
	    -o -path './*/server_*/*_process_cpu.csv' \
	    -o -path './*/server_*/*_process_cpu.log' \)
	)
if [[ \"\$collect_server_stdout\" == 1 ]]; then
  while IFS= read -r file; do
    files+=(\"\$file\")
  done < <(find . -type f -path './*/server_*/cassandra.stdout.log')
fi
rm -f \"\$remote_archive\"
if [[ \"\${#files[@]}\" -gt 0 ]]; then
  LC_ALL=C tar -czf \"\$remote_archive\" \"\${files[@]}\"
else
  LC_ALL=C tar -czf \"\$remote_archive\" --files-from /dev/null
fi
"
    if [[ "$host" != "$NOFDB_EVAL_CLIENT" ]] && cloudlab_bool_enabled "$collect_via_client"; then
      safe_host="${host//[^A-Za-z0-9_.-]/_}"
      proxy_dir="$remote_stage/.nofdb_collect_proxy/$safe_host"
      proxy_file="$proxy_dir/lite_collection.tgz"
      internal_ip="$(cassandra_depart_host_internal_ip "$host")"
      cloudlab_copy_internal_file_to_client "$internal_ip" "$remote_archive" "$proxy_file"
      proxy_host="$NOFDB_EVAL_CLIENT"
    fi

    cloudlab_scp_file_from "$proxy_host" "$proxy_file" "$archive"
    LC_ALL=C tar -xzf "$archive" -C "$local_stage/$host"
    rm -f "$archive"
    if [[ "$proxy_host" == "$NOFDB_EVAL_CLIENT" && "$proxy_file" != "$remote_archive" ]] &&
       cloudlab_bool_enabled "$cleanup_remote_archives"; then
      cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "rm -f $(cloudlab_q "$proxy_file")" || true
    fi
    if cloudlab_bool_enabled "$cleanup_remote_archives"; then
      cloudlab_ssh_bash "$host" "rm -f $(cloudlab_q "$remote_archive")" || true
    fi
  done < <(cassandra_depart_unique_hosts)
}

cassandra_depart_collect_outputs() {
  local stage="$1"
  local mode="${2:-}"
  local collect_server_stdout
  if [[ -z "$mode" ]]; then
    mode="$(cloudlab_scalar NOFDB_EVAL_BASELINE_COLLECT_MODE lite)"
  fi
  collect_server_stdout="$(cloudlab_scalar NOFDB_EVAL_BASELINE_COLLECT_SERVER_STDOUT_ON_SUCCESS 0)"

  if [[ "$mode" == lite ]]; then
    cassandra_depart_collect_outputs_lite "$stage" "$collect_server_stdout"
    return 0
  fi

  local remote_stage local_stage host
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"

  while IFS= read -r host; do
    if cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$remote_stage") ]]"; then
      cloudlab_scp_from "$host" "$remote_stage/" "$local_stage/$host"
    fi
  done < <(cassandra_depart_unique_hosts)
}

cassandra_depart_remote_preflight() {
  local host="$1"
  local baseline="$2"
  local deploy_root="$3"
  local data_root="$4"
  local source_root="$5"
  local ycsb_root="$6"

  local data_device
  data_device="$(cloudlab_data_device_for_host "$host")"
  if cassandra_depart_repair_data_root_enabled "$baseline"; then
    cassandra_depart_ensure_filesystem_data_root "$host" "$baseline" "$data_root" "$data_device"
  fi
  cloudlab_ssh_bash "$host" "
set -euo pipefail
deploy_root=$(cloudlab_q "$deploy_root")
data_root=$(cloudlab_q "$data_root")
source_root=$(cloudlab_q "$source_root")
data_device=$(cloudlab_q "$data_device")

[[ -d \"\$source_root\" ]] || { echo \"missing $baseline source root: \$source_root\" >&2; exit 20; }
case \"\$deploy_root\" in
  \"\$data_root\"/*) ;;
  *) echo \"deploy root must be under data root: deploy=\$deploy_root data=\$data_root\" >&2; exit 23 ;;
esac
mkdir -p \"\$data_root\"
mount_src=\"\$(findmnt -n -T \"\$data_root\" -o SOURCE 2>/dev/null || true)\"
if [[ -z \"\$mount_src\" ]]; then
  echo \"data root is not on a mounted filesystem: \$data_root\" >&2
  exit 24
fi
if [[ \"\$(readlink -f \"\$mount_src\" 2>/dev/null || printf '%s' \"\$mount_src\")\" != \"\$(readlink -f \"\$data_device\" 2>/dev/null || printf '%s' \"\$data_device\")\"* ]]; then
  echo \"data root is not on approved data device: root=\$data_root source=\$mount_src device=\$data_device\" >&2
  exit 25
fi
"
}

cassandra_depart_deploy_server() {
  local stage="$1"
  local baseline="$2"
  local server_idx="$3"
  local server="$4"

  local remote_stage source_root deploy_root data_root ycsb_root listen_ip seed_ip yaml_tool_remote latency_patch_tool_remote page_cache_patch_tool_remote deploy_log_dir java_home
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  source_root="$(cassandra_depart_source_root "$baseline")"
  deploy_root="$(cassandra_depart_deploy_root "$baseline")"
  data_root="$(cassandra_depart_data_root)"
  ycsb_root="$(cassandra_depart_ycsb_root)"
  listen_ip="$(cloudlab_server_ip "$server_idx")"
  seed_ip="$(cloudlab_server_ip 0)"
  yaml_tool_remote="$remote_stage/tools/cassandra_yaml_configure.py"
  latency_patch_tool_remote="$remote_stage/tools/cassandra_family_latency_patch.py"
  page_cache_patch_tool_remote="$remote_stage/tools/cassandra_family_page_cache_patch.py"
  deploy_log_dir="$remote_stage/deploy/server_${server_idx}"
  java_home="$(cassandra_depart_scalar "$baseline" JAVA_HOME "")"

  cassandra_depart_remote_preflight "$server" "$baseline" "$deploy_root" "$data_root" "$source_root" "$ycsb_root"
  cloudlab_scp_to "$server" "$NOFDB_EVAL_REPO_ROOT/setup/evaluation/04_overall_performance/cassandra_yaml_configure.py" "$yaml_tool_remote"
  cloudlab_scp_to "$server" "$NOFDB_EVAL_REPO_ROOT/setup/evaluation/04_overall_performance/cassandra_family_latency_patch.py" "$latency_patch_tool_remote"
  cloudlab_scp_to "$server" "$NOFDB_EVAL_REPO_ROOT/setup/evaluation/common/cassandra_family_page_cache_patch.py" "$page_cache_patch_tool_remote"
  cloudlab_scp_to "$server" "$NOFDB_EVAL_REPO_ROOT/test/evaluation/common/process_cpu_monitor.sh" "$remote_stage/tools/process_cpu_monitor.sh"
  cloudlab_scp_to "$server" "$NOFDB_EVAL_REPO_ROOT/test/evaluation/common/process_cpu_accounting.sh" "$remote_stage/tools/process_cpu_accounting.sh"
  cloudlab_scp_to "$server" "$NOFDB_EVAL_REPO_ROOT/test/evaluation/common/node_cpu_accounting.sh" "$remote_stage/tools/node_cpu_accounting.sh"

  local build_on_deploy build_on_deploy_always build_command cluster_name native_port storage_port ssl_storage_port prefix_args consistent_range_movement
  local reuse_deploy force_deploy
  local num_tokens auto_bootstrap initial_tokens_csv initial_token yaml_extra_args
  local commitlog_sync commitlog_sync_batch_window_ms commitlog_sync_period_ms latency_breakdown sstable_read_drop_page_cache page_cache_patch
  build_on_deploy="$(cassandra_depart_scalar "$baseline" BUILD_ON_DEPLOY 1)"
  build_on_deploy_always="$(cassandra_depart_scalar "$baseline" BUILD_ON_DEPLOY_ALWAYS 0)"
  build_command="$(cassandra_depart_scalar "$baseline" BUILD_COMMAND ant)"
  reuse_deploy="$(cassandra_depart_scalar "$baseline" REUSE_DEPLOY 0)"
  force_deploy="$(cassandra_depart_scalar "$baseline" FORCE_DEPLOY 0)"
  cluster_name="$(cassandra_depart_scalar "$baseline" CLUSTER_NAME "NoFDB_${baseline}_${NOFDB_EVAL_RUN_ID}")"
  native_port="$(cassandra_depart_scalar "$baseline" NATIVE_TRANSPORT_PORT 9042)"
  storage_port="$(cassandra_depart_scalar "$baseline" STORAGE_PORT 6000)"
  ssl_storage_port="$(cassandra_depart_scalar "$baseline" SSL_STORAGE_PORT 7001)"
  prefix_args="$(cassandra_depart_allowed_prefix_args)"
  consistent_range_movement="$(cassandra_depart_scalar "$baseline" CONSISTENT_RANGE_MOVEMENT "")"
  num_tokens="$(cassandra_depart_scalar "$baseline" NUM_TOKENS "")"
  auto_bootstrap="$(cassandra_depart_scalar "$baseline" AUTO_BOOTSTRAP "")"
  initial_tokens_csv="$(cassandra_depart_scalar "$baseline" INITIAL_TOKENS "")"
  commitlog_sync="$(cassandra_depart_scalar "$baseline" COMMITLOG_SYNC "")"
  commitlog_sync_batch_window_ms="$(cassandra_depart_scalar "$baseline" COMMITLOG_SYNC_BATCH_WINDOW_MS "")"
  commitlog_sync_period_ms="$(cassandra_depart_scalar "$baseline" COMMITLOG_SYNC_PERIOD_MS "")"
  latency_breakdown="$(cassandra_depart_scalar "$baseline" LATENCY_BREAKDOWN "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_LATENCY_BREAKDOWN 0)")"
  sstable_read_drop_page_cache="$(cassandra_depart_scalar "$baseline" SSTABLE_READ_DROP_PAGE_CACHE "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_SSTABLE_READ_DROP_PAGE_CACHE 1)")"
  page_cache_patch="$(cassandra_depart_scalar "$baseline" PAGE_CACHE_PATCH "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_PAGE_CACHE_PATCH "$sstable_read_drop_page_cache")")"
  if cassandra_depart_bool_enabled "$latency_breakdown" || cassandra_depart_bool_enabled "$page_cache_patch"; then
    build_on_deploy=1
    build_on_deploy_always=1
    force_deploy=1
    reuse_deploy=0
  fi

  if [[ "$baseline" == depart ]]; then
    [[ -n "$num_tokens" ]] || num_tokens=1
    [[ -n "$auto_bootstrap" ]] || auto_bootstrap=false
    [[ -n "$initial_tokens_csv" ]] || initial_tokens_csv="$(cassandra_depart_default_initial_tokens "${#NOFDB_EVAL_SERVERS[@]}")"
  fi

  initial_token=""
  if [[ -n "$initial_tokens_csv" ]]; then
    [[ "$num_tokens" == "1" ]] || cloudlab_fail "$baseline initial token CSV currently expects one token per node; set NUM_TOKENS=1"
    local -a initial_tokens=()
    IFS=',' read -r -a initial_tokens <<< "$initial_tokens_csv"
    initial_token="${initial_tokens[$server_idx]:-}"
    [[ -n "$initial_token" ]] || cloudlab_fail "$baseline missing initial token for server index $server_idx"
  fi

  yaml_extra_args=""
  [[ -z "$num_tokens" ]] || yaml_extra_args+=" --num-tokens $(cloudlab_q "$num_tokens")"
  [[ -z "$initial_token" ]] || yaml_extra_args+=" --initial-token $(cloudlab_q "$initial_token")"
  [[ -z "$auto_bootstrap" ]] || yaml_extra_args+=" --auto-bootstrap $(cloudlab_q "$auto_bootstrap")"
  [[ -z "$commitlog_sync" ]] || yaml_extra_args+=" --commitlog-sync $(cloudlab_q "$commitlog_sync")"
  [[ -z "$commitlog_sync_batch_window_ms" ]] || yaml_extra_args+=" --commitlog-sync-batch-window-ms $(cloudlab_q "$commitlog_sync_batch_window_ms")"
  [[ -z "$commitlog_sync_period_ms" ]] || yaml_extra_args+=" --commitlog-sync-period-ms $(cloudlab_q "$commitlog_sync_period_ms")"

  cloudlab_log "$baseline deploy server$server_idx on $server"
  cloudlab_ssh_bash "$server" "
set -euo pipefail
source_root=$(cloudlab_q "$source_root")
deploy_root=$(cloudlab_q "$deploy_root")
baseline_data_root=$(cloudlab_q "$data_root")
yaml_tool=$(cloudlab_q "$yaml_tool_remote")
latency_patch_tool=$(cloudlab_q "$latency_patch_tool_remote")
page_cache_patch_tool=$(cloudlab_q "$page_cache_patch_tool_remote")
deploy_log_dir=$(cloudlab_q "$deploy_log_dir")
java_home=$(cloudlab_q "$java_home")
baseline_name=$(cloudlab_q "$baseline")
cluster_name=$(cloudlab_q "$cluster_name")
listen_ip=$(cloudlab_q "$listen_ip")
seed_ip=$(cloudlab_q "$seed_ip")
native_port=$(cloudlab_q "$native_port")
storage_port=$(cloudlab_q "$storage_port")
ssl_storage_port=$(cloudlab_q "$ssl_storage_port")
consistent_range_movement=$(cloudlab_q "$consistent_range_movement")
reuse_deploy=$(cassandra_depart_bool_enabled "$reuse_deploy" && printf 1 || printf 0)
force_deploy=$(cassandra_depart_bool_enabled "$force_deploy" && printf 1 || printf 0)
build_on_deploy=$(cassandra_depart_bool_enabled "$build_on_deploy" && printf 1 || printf 0)
build_on_deploy_always=$(cassandra_depart_bool_enabled "$build_on_deploy_always" && printf 1 || printf 0)
latency_breakdown=$(cassandra_depart_bool_enabled "$latency_breakdown" && printf 1 || printf 0)
page_cache_patch=$(cassandra_depart_bool_enabled "$page_cache_patch" && printf 1 || printf 0)

case \"\$deploy_root\" in
  \"\$baseline_data_root\"/*) ;;
  *) echo \"refusing deploy outside baseline data root: \$deploy_root\" >&2; exit 30 ;;
esac
mkdir -p \"\$deploy_log_dir\"
deploy_marker=\"\$deploy_root/.nofdb_deploy_complete\"
build_marker=\"\$deploy_root/.nofdb_build_complete\"
need_deploy=1
if [[ \"\$reuse_deploy\" == 1 && \"\$force_deploy\" != 1 && -f \"\$deploy_marker\" ]]; then
  need_deploy=0
fi
if [[ \"\$need_deploy\" == 1 ]]; then
  rm -rf \"\$deploy_root\"
  mkdir -p \"\$deploy_root\"
  (cd \"\$source_root\" && tar --exclude=.git -cf - .) | (cd \"\$deploy_root\" && tar -xf -)
  {
    printf 'baseline=%s\\n' $(cloudlab_q "$baseline")
    printf 'source_root=%s\\n' \"\$source_root\"
    printf 'build_command=%s\\n' $(cloudlab_q "$build_command")
    date '+deployed_at=%Y-%m-%dT%H:%M:%S%z'
  } > \"\$deploy_marker\"
else
  mkdir -p \"\$deploy_root\"
  {
    printf 'reuse_deploy=1\\n'
    printf 'source_root=%s\\n' \"\$source_root\"
    date '+reused_at=%Y-%m-%dT%H:%M:%S%z'
  } > \"\$deploy_log_dir/reuse.log\"
fi
mkdir -p \"\$deploy_root/data/cassandra\" \"\$deploy_root/logs\"
if [[ -n \"\$java_home\" ]]; then
  export JAVA_HOME=\"\$java_home\"
  export PATH=\"\${JAVA_HOME%/}/bin:\$PATH\"
fi
[[ -f \"\$deploy_root/conf/cassandra.yaml\" ]] || { echo \"missing deployed cassandra.yaml: \$deploy_root/conf/cassandra.yaml\" >&2; exit 32; }
python3 \"\$yaml_tool\" \
  --input \"\$deploy_root/conf/cassandra.yaml\" \
  --output \"\$deploy_root/conf/cassandra.yaml\" \
  --cluster-name \"\$cluster_name\" \
  --listen-ip \"\$listen_ip\" \
  --seed-ips \"\$seed_ip\" \
  --data-root \"\$deploy_root/data/cassandra\" \
  --storage-port \"\$storage_port\" \
  --ssl-storage-port \"\$ssl_storage_port\" \
  --native-port \"\$native_port\" \
  $prefix_args \
  $yaml_extra_args
if grep -Eq '100\\.0\\.0\\.8|10\\.0\\.0\\.23' \"\$deploy_root/conf/cassandra.yaml\"; then
  echo \"forbidden legacy address found in generated cassandra.yaml\" >&2
  exit 31
fi
if [[ -n \"\$consistent_range_movement\" ]]; then
  printf '\\nJVM_OPTS=\"\$JVM_OPTS -Dcassandra.consistent.rangemovement=%s\"\\n' \"\$consistent_range_movement\" >> \"\$deploy_root/conf/cassandra-env.sh\"
fi
if [[ \"\$page_cache_patch\" == 1 ]]; then
  python3 \"\$page_cache_patch_tool\" --root \"\$deploy_root\" --baseline \"\$baseline_name\" > \"\$deploy_log_dir/page_cache_patch.log\" 2>&1
fi
if [[ \"\$latency_breakdown\" == 1 ]]; then
  python3 \"\$latency_patch_tool\" --root \"\$deploy_root\" --baseline \"\$baseline_name\" > \"\$deploy_log_dir/latency_patch.log\" 2>&1
fi
if [[ \"\$build_on_deploy\" == 1 ]]; then
  if [[ \"\$need_deploy\" == 1 || \"\$build_on_deploy_always\" == 1 || ! -f \"\$build_marker\" ]]; then
    cd \"\$deploy_root\"
    $build_command > \"\$deploy_log_dir/build.log\" 2>&1
    {
      printf 'baseline=%s\\n' $(cloudlab_q "$baseline")
      printf 'build_command=%s\\n' $(cloudlab_q "$build_command")
      date '+built_at=%Y-%m-%dT%H:%M:%S%z'
    } > \"\$build_marker\"
  else
    printf 'build_on_deploy skipped because deploy root was reused\\n' > \"\$deploy_log_dir/build_skipped.log\"
  fi
fi
cp -f \"\$deploy_root/conf/cassandra.yaml\" \"\$deploy_log_dir/cassandra.yaml\"
"
}

cassandra_depart_validate_deployed_server_config() {
  local stage="$1"
  local baseline="$2"
  local server_idx="$3"
  local server="$4"

  local remote_stage deploy_root deploy_log_dir
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  deploy_root="$(cassandra_depart_deploy_root "$baseline")"
  deploy_log_dir="$remote_stage/deploy/server_${server_idx}"

  local expected_commitlog_sync expected_batch_window expected_period
  local read_cl write_cl page_cache_patch sstable_read_drop_page_cache
  expected_commitlog_sync="$(cassandra_depart_scalar "$baseline" COMMITLOG_SYNC "")"
  expected_batch_window="$(cassandra_depart_scalar "$baseline" COMMITLOG_SYNC_BATCH_WINDOW_MS "")"
  expected_period="$(cassandra_depart_scalar "$baseline" COMMITLOG_SYNC_PERIOD_MS "")"
  read_cl="$(cassandra_depart_scalar "$baseline" READ_CL ONE)"
  write_cl="$(cassandra_depart_scalar "$baseline" WRITE_CL ALL)"
  sstable_read_drop_page_cache="$(cassandra_depart_scalar "$baseline" SSTABLE_READ_DROP_PAGE_CACHE "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_SSTABLE_READ_DROP_PAGE_CACHE 1)")"
  page_cache_patch="$(cassandra_depart_scalar "$baseline" PAGE_CACHE_PATCH "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_PAGE_CACHE_PATCH "$sstable_read_drop_page_cache")")"

  if [[ "$expected_commitlog_sync" == batch ]]; then
    [[ -n "$expected_batch_window" ]] || expected_batch_window=1
    [[ -n "$expected_period" ]] || expected_period=0
  fi

  cloudlab_log "$baseline validate deployed config server_${server_idx} ($server)"
  cloudlab_ssh_bash "$server" "
set -euo pipefail
deploy_root=$(cloudlab_q "$deploy_root")
deploy_log_dir=$(cloudlab_q "$deploy_log_dir")
baseline=$(cloudlab_q "$baseline")
server_idx=$(cloudlab_q "$server_idx")
expected_commitlog_sync=$(cloudlab_q "$expected_commitlog_sync")
expected_batch_window=$(cloudlab_q "$expected_batch_window")
expected_period=$(cloudlab_q "$expected_period")
read_cl=$(cloudlab_q "$read_cl")
write_cl=$(cloudlab_q "$write_cl")
require_page_cache_patch=$(cassandra_depart_bool_enabled "$page_cache_patch" && printf 1 || printf 0)
yaml=\"\$deploy_root/conf/cassandra.yaml\"

yaml_value() {
  local key=\"\$1\"
  awk -F: -v key=\"\$key\" '
    \$1 == key {
      value = \$0
      sub(/^[^:]*:[[:space:]]*/, \"\", value)
      sub(/[[:space:]]*#.*/, \"\", value)
      gsub(/^[[:space:]]+|[[:space:]]+$/, \"\", value)
      print value
      found = 1
      exit
    }
    END { if (!found) exit 1 }
  ' \"\$yaml\"
}

normalize_yaml_scalar() {
  local value=\"\$1\"
  if [[ \${#value} -ge 2 ]]; then
    if [[ \"\$value\" == \\\"*\\\" && \"\$value\" == *\\\" ]]; then
      value=\"\${value:1:\${#value}-2}\"
    elif [[ \"\$value\" == \\'*\\' && \"\$value\" == *\\' ]]; then
      value=\"\${value:1:\${#value}-2}\"
    fi
  fi
  printf '%s\\n' \"\$value\"
}

yaml_scalar_value() {
  normalize_yaml_scalar \"\$(yaml_value \"\$1\")\"
}

check_yaml_equals() {
  local key=\"\$1\"
  local expected=\"\$2\"
  local actual
  actual=\"\$(yaml_scalar_value \"\$key\")\" || {
    echo \"\$baseline server_\$server_idx missing Cassandra config key: \$key\" >&2
    exit 81
  }
  if [[ \"\$actual\" != \"\$expected\" ]]; then
    echo \"\$baseline server_\$server_idx invalid \$key: expected=\$expected actual=\$actual\" >&2
    exit 82
  fi
}

[[ -s \"\$yaml\" ]] || {
  echo \"\$baseline server_\$server_idx missing deployed cassandra.yaml: \$yaml\" >&2
  exit 80
}

if [[ -n \"\$expected_commitlog_sync\" ]]; then
  check_yaml_equals commitlog_sync \"\$expected_commitlog_sync\"
fi
if [[ -n \"\$expected_batch_window\" ]]; then
  check_yaml_equals commitlog_sync_batch_window_in_ms \"\$expected_batch_window\"
fi
if [[ -n \"\$expected_period\" ]]; then
  check_yaml_equals commitlog_sync_period_in_ms \"\$expected_period\"
fi
check_yaml_equals disk_access_mode standard
check_yaml_equals key_cache_size_in_mb 0
check_yaml_equals row_cache_size_in_mb 0
check_yaml_equals counter_cache_size_in_mb 0
check_yaml_equals file_cache_size_in_mb 0
check_yaml_equals memtable_heap_space_in_mb 192
check_yaml_equals memtable_offheap_space_in_mb 0
check_yaml_equals memtable_allocation_type heap_buffers

if [[ \"\$require_page_cache_patch\" == 1 ]]; then
  patch_log=\"\$deploy_log_dir/page_cache_patch.log\"
  [[ -s \"\$patch_log\" ]] || {
    echo \"\$baseline server_\$server_idx missing page-cache patch log: \$patch_log\" >&2
    exit 83
  }
  grep -q 'patched .* SSTable page-cache behavior' \"\$patch_log\" || {
    echo \"\$baseline server_\$server_idx page-cache patch log does not confirm patch success\" >&2
    cat \"\$patch_log\" >&2 || true
    exit 84
  }
fi

{
  printf 'validated_at=%s\\n' \"\$(date '+%Y-%m-%dT%H:%M:%S%z')\"
  printf 'baseline=%s\\n' \"\$baseline\"
  printf 'server_idx=%s\\n' \"\$server_idx\"
  printf 'read_consistency=%s\\n' \"\$read_cl\"
  printf 'write_consistency=%s\\n' \"\$write_cl\"
  printf 'commitlog_sync=%s\\n' \"\$(yaml_scalar_value commitlog_sync)\"
  printf 'commitlog_sync_batch_window_in_ms=%s\\n' \"\$(yaml_scalar_value commitlog_sync_batch_window_in_ms)\"
  printf 'commitlog_sync_period_in_ms=%s\\n' \"\$(yaml_scalar_value commitlog_sync_period_in_ms)\"
  printf 'page_cache_patch_required=%s\\n' \"\$require_page_cache_patch\"
} > \"\$deploy_log_dir/config_validation.log\"
"
}

cassandra_depart_prepare_ycsb() {
  local stage="$1"
  local ycsb_root remote_stage build_ycsb build_command prebuild_ycsb force_prebuild prebuild_dir latency_breakdown ycsb_latency_patch_tool_remote
  ycsb_root="$(cassandra_depart_ycsb_root)"
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  build_ycsb="$(cloudlab_scalar NOFDB_EVAL_BASELINE_BUILD_YCSB 0)"
  build_command="$(cloudlab_scalar NOFDB_EVAL_BASELINE_YCSB_BUILD_COMMAND "mvn -pl site.ycsb:cassandra-binding -am package -DskipTests")"
  prebuild_ycsb="$(cloudlab_scalar NOFDB_EVAL_BASELINE_YCSB_PREBUILD 1)"
  force_prebuild="$(cloudlab_scalar NOFDB_EVAL_BASELINE_YCSB_FORCE_PREBUILD 0)"
  prebuild_dir="$(cassandra_depart_ycsb_prebuild_dir)"
  latency_breakdown="$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_LATENCY_BREAKDOWN 0)"
  ycsb_latency_patch_tool_remote="$remote_stage/tools/cassandra_ycsb_latency_patch.py"
  local prebuild_version=4

  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "mkdir -p $(cloudlab_q "$remote_stage/tools")"
  cloudlab_scp_to "$NOFDB_EVAL_CLIENT" "$NOFDB_EVAL_REPO_ROOT/setup/evaluation/04_overall_performance/cassandra_ycsb_latency_patch.py" "$ycsb_latency_patch_tool_remote"
  if cassandra_depart_bool_enabled "$latency_breakdown"; then
    force_prebuild=1
  fi

  cloudlab_log "check Java YCSB on $NOFDB_EVAL_CLIENT"
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
ycsb_root=$(cloudlab_q "$ycsb_root")
remote_stage=$(cloudlab_q "$remote_stage")
ycsb_latency_patch_tool=$(cloudlab_q "$ycsb_latency_patch_tool_remote")
prebuild_dir=$(cloudlab_q "$prebuild_dir")
prebuild_version=$(cloudlab_q "$prebuild_version")
prebuild_ycsb=$(cassandra_depart_bool_enabled "$prebuild_ycsb" && printf 1 || printf 0)
force_prebuild=$(cassandra_depart_bool_enabled "$force_prebuild" && printf 1 || printf 0)
latency_breakdown=$(cassandra_depart_bool_enabled "$latency_breakdown" && printf 1 || printf 0)
mkdir -p \"\$remote_stage/client\"
[[ -d \"\$ycsb_root\" ]] || { echo \"missing Java YCSB root: \$ycsb_root\" >&2; exit 40; }
[[ -x \"\$ycsb_root/bin/ycsb\" ]] || { echo \"missing YCSB executable: \$ycsb_root/bin/ycsb\" >&2; exit 41; }
if [[ \"\$latency_breakdown\" == 1 ]]; then
  python3 \"\$ycsb_latency_patch_tool\" --root \"\$ycsb_root\" > \"\$remote_stage/client/ycsb_latency_patch.log\" 2>&1
fi
if [[ ! -f \"\$ycsb_root/workloads/workloadg\" ]]; then
  cat > \"\$ycsb_root/workloads/workloadg\" <<'NOFDB_WORKLOAD_G'
# Generated by the NoFDB experiment 04 harness.
# Workload G: update only, matching the legacy C++ YCSB workloadg.spec.

recordcount=1000
operationcount=1000
workload=site.ycsb.workloads.CoreWorkload

readallfields=true

readproportion=0
updateproportion=1
scanproportion=0
insertproportion=0

requestdistribution=zipfian
NOFDB_WORKLOAD_G
  printf 'generated workloadg at %s\\n' \"\$ycsb_root/workloads/workloadg\" > \"\$remote_stage/client/generated_workloads.log\"
else
  printf 'workloadg already present at %s\\n' \"\$ycsb_root/workloads/workloadg\" > \"\$remote_stage/client/generated_workloads.log\"
fi
if $(cassandra_depart_bool_enabled "$build_ycsb" && printf true || printf false); then
  cd \"\$ycsb_root\"
  $build_command > \"\$remote_stage/client/ycsb_build.log\" 2>&1
fi
if [[ \"\$prebuild_ycsb\" == 1 ]]; then
  mkdir -p \"\$prebuild_dir\"
  wrapper=\"\$prebuild_dir/ycsb-cassandra-cql\"
  classpath_file=\"\$prebuild_dir/classpath\"
  if [[ \"\$force_prebuild\" == 1 || ! -x \"\$wrapper\" || ! -s \"\$classpath_file\" ]] || ! grep -qx \"prebuild_version=\$prebuild_version\" \"\$prebuild_dir/prebuild.env\" 2>/dev/null; then
    log_file=\"\$remote_stage/client/ycsb_prebuild.log\"
    if [[ -f \"\$ycsb_root/pom.xml\" ]]; then
      cd \"\$ycsb_root\"
      mvn -pl site.ycsb:cassandra-binding -am package -DskipTests \
        dependency:build-classpath -DincludeScope=compile \
        -Dmdep.outputFilterFile=true \
        -Dmdep.outputFile=\"\$prebuild_dir/maven.classpath\" \
        > \"\$log_file\" 2>&1
      binding_jar=\"\$(find \"\$ycsb_root/cassandra/target\" -name 'cassandra-binding*.jar' -type f | sort | tail -n 1)\"
      [[ -n \"\$binding_jar\" ]] || { echo \"missing cassandra-binding jar after YCSB build\" >&2; exit 42; }
      maven_cp=\"\$(cat \"\$prebuild_dir/maven.classpath\" 2>/dev/null || true)\"
      if [[ -z \"\$maven_cp\" ]]; then
        maven_cp=\"\$(grep -a '^classpath=' \"\$log_file\" | tail -n 1 | sed 's/^classpath=//')\"
      fi
      maven_cp=\"\${maven_cp#classpath=}\"
      [[ -n \"\$maven_cp\" ]] || { echo \"missing YCSB Maven classpath\" >&2; exit 43; }
      {
        printf '%s\\n' \"\$ycsb_root/conf\"
        printf '%s\\n' \"\$ycsb_root/core/conf\"
        printf '%s\\n' \"\$ycsb_root/cassandra/conf\"
        find \"\$ycsb_root/core/target\" \"\$ycsb_root/cassandra/target\" -name '*.jar' -type f 2>/dev/null | sort
        printf '%s\\n' \"\$maven_cp\" | tr ':' '\\n'
      } | awk 'NF && !seen[\$0]++' | paste -sd: - > \"\$classpath_file\"
    else
      {
        printf '%s\\n' \"\$ycsb_root/conf\"
        find \"\$ycsb_root/lib\" \"\$ycsb_root/cassandra-binding/lib\" -name '*.jar' -type f 2>/dev/null | sort
      } | paste -sd: - > \"\$classpath_file\"
      printf 'distribution classpath generated at %s\\n' \"\$classpath_file\" > \"\$log_file\"
    fi
    cat > \"\$wrapper\" <<'NOFDB_YCSB_WRAPPER'
#!/usr/bin/env bash
set -euo pipefail

if [[ \"\$#\" -lt 1 ]]; then
  echo \"usage: ycsb-cassandra-cql <load|run> [YCSB args...]\" >&2
  exit 64
fi

command=\"\$1\"
shift
case \"\$command\" in
  load) ycsb_mode=\"-load\" ;;
  run) ycsb_mode=\"-t\" ;;
  *) echo \"unsupported YCSB command for Cassandra CQL: \$command\" >&2; exit 65 ;;
esac

script_dir=\"\$(cd \"\$(dirname \"\${BASH_SOURCE[0]}\")\" && pwd)\"
classpath=\"\$(cat \"\$script_dir/classpath\")\"
java_bin=\"java\"
if [[ -n \"\${JAVA_HOME:-}\" ]]; then
  java_bin=\"\${JAVA_HOME%/}/bin/java\"
fi
jvm_args=()
if [[ -n \"\${NOFDB_EVAL_BASELINE_YCSB_JVM_ARGS:-}\" ]]; then
  # shellcheck disable=SC2206
  jvm_args=(\${NOFDB_EVAL_BASELINE_YCSB_JVM_ARGS})
fi
exec \"\$java_bin\" \"\${jvm_args[@]}\" -cp \"\$classpath\" site.ycsb.Client -db site.ycsb.db.CassandraCQLClient \"\$@\" \"\$ycsb_mode\"
NOFDB_YCSB_WRAPPER
    chmod +x \"\$wrapper\"
    {
      printf 'prebuild_version=%s\\n' \"\$prebuild_version\"
      printf 'ycsb_root=%s\\n' \"\$ycsb_root\"
      printf 'prebuild_dir=%s\\n' \"\$prebuild_dir\"
      date '+prepared_at=%Y-%m-%dT%H:%M:%S%z'
    } > \"\$prebuild_dir/prebuild.env\"
  else
    {
      printf 'YCSB prebuild reused: %s\\n' \"\$wrapper\"
      cat \"\$prebuild_dir/prebuild.env\" 2>/dev/null || true
    } > \"\$remote_stage/client/ycsb_prebuild_reused.log\"
  fi
fi
"
}

cassandra_depart_deploy_cluster() {
  local stage="$1"
  local baseline="$2"
  local idx=0
  local -a pids=()
  local -a deploy_servers=()
  local -a deploy_indices=()
  local server

  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    cassandra_depart_deploy_server "$stage" "$baseline" "$idx" "$server" &
    pids+=("$!")
    deploy_servers+=("$server")
    deploy_indices+=("$idx")
    idx=$((idx + 1))
  done

  local rc=0 pid wait_rc i
  i=0
  for pid in "${pids[@]}"; do
    if wait "$pid"; then
      wait_rc=0
    else
      wait_rc=$?
      cloudlab_log "$baseline deploy server${deploy_indices[$i]} on ${deploy_servers[$i]} failed rc=$wait_rc"
      rc=1
    fi
    i=$((i + 1))
  done
  [[ "$rc" -eq 0 ]] || cloudlab_fail "$baseline deploy failed on at least one server"

  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    cassandra_depart_validate_deployed_server_config "$stage" "$baseline" "$idx" "$server"
    idx=$((idx + 1))
  done
}

cassandra_depart_prepare_build() {
  local stage="$1"
  local baseline="$2"
  local build_on_prepare force_build build_command build_host source_root cache_dir remote_stage

  build_on_prepare="$(cassandra_depart_scalar "$baseline" BUILD_ON_PREPARE 0)"
  if ! cassandra_depart_bool_enabled "$build_on_prepare"; then
    return 0
  fi

  force_build="$(cassandra_depart_scalar "$baseline" FORCE_BUILD 0)"
  build_command="$(cassandra_depart_scalar "$baseline" BUILD_COMMAND ant)"
  build_host="$(cassandra_depart_scalar "$baseline" BUILD_HOST "$NOFDB_EVAL_CLIENT")"
  source_root="$(cassandra_depart_source_root "$baseline")"
  cache_dir="$(cassandra_depart_build_cache_dir "$baseline")"
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"

  cloudlab_log "$baseline prepare build on $build_host"
  cloudlab_ssh_bash "$build_host" "
set -euo pipefail
source_root=$(cloudlab_q "$source_root")
cache_dir=$(cloudlab_q "$cache_dir")
remote_stage=$(cloudlab_q "$remote_stage")
force_build=$(cassandra_depart_bool_enabled "$force_build" && printf 1 || printf 0)
build_command=$(cloudlab_q "$build_command")
marker=\"\$cache_dir/build.ok\"
mkdir -p \"\$cache_dir\" \"\$remote_stage/build\"
if [[ \"\$force_build\" != 1 && -f \"\$marker\" ]]; then
  {
    printf 'build_on_prepare skipped; existing marker: %s\\n' \"\$marker\"
    cat \"\$marker\"
  } > \"\$remote_stage/build/${baseline}_build_skipped.log\"
  exit 0
fi
[[ -d \"\$source_root\" ]] || { echo \"missing $baseline source root: \$source_root\" >&2; exit 44; }
cd \"\$source_root\"
$build_command > \"\$remote_stage/build/${baseline}_build.log\" 2>&1
{
  printf 'baseline=%s\\n' $(cloudlab_q "$baseline")
  printf 'source_root=%s\\n' \"\$source_root\"
  printf 'build_command=%s\\n' \"\$build_command\"
  date '+built_at=%Y-%m-%dT%H:%M:%S%z'
} > \"\$marker\"
"
}

cassandra_depart_kill_server() {
  local server="$1"
  local deploy_root="$2"
  local kill_grace="${3:-1}"
  local native_port="${4:-9042}"
  local storage_port="${5:-6000}"
  local ssl_storage_port="${6:-7001}"
  local jmx_port="${7:-7199}"
  local port_close_timeout="${8:-30}"
  local kill_by_port="${9:-1}"
  cloudlab_ssh_bash "$server" "
set -euo pipefail
deploy_root=$(cloudlab_q "$deploy_root")
kill_grace=$(cloudlab_q "$kill_grace")
native_port=$(cloudlab_q "$native_port")
storage_port=$(cloudlab_q "$storage_port")
ssl_storage_port=$(cloudlab_q "$ssl_storage_port")
jmx_port=$(cloudlab_q "$jmx_port")
port_close_timeout=$(cloudlab_q "$port_close_timeout")
kill_by_port=$(cassandra_depart_bool_enabled "$kill_by_port" && printf 1 || printf 0)
ports=(\"\$native_port\" \"\$storage_port\" \"\$ssl_storage_port\" \"\$jmx_port\")
daemon_class='org.apache.cassandra.service.Cassandra''Daemon'

kill_pid_files() {
  if [[ -d \"\$deploy_root\" ]]; then
    find \"\$deploy_root\" -name '*.pid' -type f \
      | while read -r pid_file; do
          if [[ -s \"\$pid_file\" ]]; then
            kill \"\$(cat \"\$pid_file\")\" >/dev/null 2>&1 || true
          fi
        done
  fi
}

kill_matching_cassandra() {
  local signal=\"\$1\"
  local old_pid old_args
  while read -r old_pid old_args; do
    [[ -n \"\${old_pid:-}\" ]] || continue
    [[ \"\$old_pid\" == \"\$\$\" || \"\$old_pid\" == \"\$BASHPID\" ]] && continue
    if [[ \"\$old_args\" == *\"\$deploy_root\"* && \"\$old_args\" == *\"\$daemon_class\"* ]]; then
      kill \"-\$signal\" \"\$old_pid\" >/dev/null 2>&1 || true
    fi
  done < <(ps -eo pid=,args=)
}

matching_cassandra_exists() {
  local old_pid old_args
  while read -r old_pid old_args; do
    [[ -n \"\${old_pid:-}\" ]] || continue
    [[ \"\$old_pid\" == \"\$\$\" || \"\$old_pid\" == \"\$BASHPID\" ]] && continue
    if [[ \"\$old_args\" == *\"\$deploy_root\"* && \"\$old_args\" == *\"\$daemon_class\"* ]]; then
      return 0
    fi
  done < <(ps -eo pid=,args=)
  return 1
}

port_in_use() {
  local port=\"\$1\"
  [[ -n \"\$port\" ]] || return 1
  if command -v ss >/dev/null 2>&1; then
    ss -ltn \"sport = :\$port\" 2>/dev/null | awk 'NR > 1 { found = 1 } END { exit(found ? 0 : 1) }'
    return \$?
  fi
  if command -v netstat >/dev/null 2>&1; then
    netstat -ltn 2>/dev/null | awk -v suffix=\":\$port\" '\$4 ~ suffix \"\$\" { found = 1 } END { exit(found ? 0 : 1) }'
    return \$?
  fi
  return 1
}

any_port_in_use() {
  local port
  for port in \"\${ports[@]}\"; do
    port_in_use \"\$port\" && return 0
  done
  return 1
}

kill_port_owners() {
  local signal=\"\$1\"
  local port
  [[ \"\$kill_by_port\" == 1 ]] || return 0
  command -v fuser >/dev/null 2>&1 || return 0
  for port in \"\${ports[@]}\"; do
    if port_in_use \"\$port\"; then
      fuser -k \"-\$signal\" -n tcp \"\$port\" >/dev/null 2>&1 || true
    fi
  done
}

print_cleanup_state() {
  echo \"Cassandra-family cleanup did not quiesce on \$(hostname): deploy_root=\$deploy_root\" >&2
  echo \"-- matching CassandraDaemon processes --\" >&2
  ps -eo pid=,etime=,pcpu=,pmem=,args= \
    | while read -r old_pid old_etime old_cpu old_mem old_args; do
        [[ \"\$old_pid\" == \"\$\$\" || \"\$old_pid\" == \"\$BASHPID\" ]] && continue
        if [[ \"\$old_args\" == *\"\$deploy_root\"* && \"\$old_args\" == *\"\$daemon_class\"* ]]; then
          printf '%s %s %s %s %s\\n' \"\$old_pid\" \"\$old_etime\" \"\$old_cpu\" \"\$old_mem\" \"\$old_args\" >&2
        fi
      done
  echo \"-- listened Cassandra-family ports --\" >&2
  if command -v ss >/dev/null 2>&1; then
    ss -ltnp 2>/dev/null | grep -E ':(9042|6000|7001|7199)\\b' >&2 || true
  elif command -v netstat >/dev/null 2>&1; then
    netstat -ltnp 2>/dev/null | grep -E ':(9042|6000|7001|7199)\\b' >&2 || true
  fi
}

kill_pid_files
kill_matching_cassandra TERM
sleep \"\$kill_grace\"
kill_matching_cassandra KILL
kill_port_owners TERM
sleep 1
kill_port_owners KILL

deadline=\$((SECONDS + port_close_timeout))
while matching_cassandra_exists || any_port_in_use; do
  if [[ \"\$SECONDS\" -ge \"\$deadline\" ]]; then
    print_cleanup_state
    exit 51
  fi
  kill_matching_cassandra KILL
  kill_port_owners KILL
  sleep 1
done
"
}

cassandra_depart_kill_cluster() {
  local baseline="$1"
  local deploy_root kill_grace native_port storage_port ssl_storage_port jmx_port port_close_timeout kill_by_port
  deploy_root="$(cassandra_depart_deploy_root "$baseline")"
  kill_grace="$(cassandra_depart_scalar "$baseline" KILL_GRACE_SECONDS 1)"
  native_port="$(cassandra_depart_scalar "$baseline" NATIVE_TRANSPORT_PORT 9042)"
  storage_port="$(cassandra_depart_scalar "$baseline" STORAGE_PORT 6000)"
  ssl_storage_port="$(cassandra_depart_scalar "$baseline" SSL_STORAGE_PORT 7001)"
  jmx_port="$(cassandra_depart_scalar "$baseline" JMX_PORT 7199)"
  port_close_timeout="$(cassandra_depart_scalar "$baseline" PORT_CLOSE_TIMEOUT_SECONDS 30)"
  kill_by_port="$(cassandra_depart_scalar "$baseline" KILL_BY_PORT 1)"
  local -a pids=()
  local server
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    cassandra_depart_kill_server "$server" "$deploy_root" "$kill_grace" "$native_port" "$storage_port" "$ssl_storage_port" "$jmx_port" "$port_close_timeout" "$kill_by_port" &
    pids+=("$!")
  done
  local rc=0 pid
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      rc=1
    fi
  done
  return "$rc"
}

cassandra_depart_clean_server_data() {
  local server="$1"
  local deploy_root="$2"
  local data_root
  data_root="$(cassandra_depart_data_root)"
  cloudlab_ssh_bash "$server" "
set -euo pipefail
deploy_root=$(cloudlab_q "$deploy_root")
data_root=$(cloudlab_q "$data_root")
case \"\$deploy_root\" in
  \"\$data_root\"/*) ;;
  *) echo \"refusing cleanup outside configured baseline data root: deploy=\$deploy_root data=\$data_root\" >&2; exit 50 ;;
esac
rm -rf \"\$deploy_root/data/cassandra\" \"\$deploy_root/data/replicatedData\" \"\$deploy_root/logs/runtime\"
mkdir -p \"\$deploy_root/data/cassandra\" \"\$deploy_root/logs/runtime\"
"
}

cassandra_depart_clean_cluster_data() {
  local baseline="$1"
  local deploy_root
  deploy_root="$(cassandra_depart_deploy_root "$baseline")"
  local -a pids=()
  local server
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    cassandra_depart_clean_server_data "$server" "$deploy_root" &
    pids+=("$!")
  done
  local rc=0 pid
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      rc=1
    fi
  done
  [[ "$rc" -eq 0 ]] || cloudlab_fail "failed to clean $baseline data on at least one server"
}

cassandra_depart_start_server() {
  local stage="$1"
  local baseline="$2"
  local server_idx="$3"
  local server="$4"
  local round="$5"

  local remote_stage deploy_root server_round pid_file log_file java_home latency_breakdown sample_start_op sample_limit sstable_read_drop_page_cache
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  deploy_root="$(cassandra_depart_deploy_root "$baseline")"
  server_round="$remote_stage/$round/server_${server_idx}"
  pid_file="$server_round/cassandra.pid"
  log_file="$server_round/cassandra.stdout.log"
  java_home="$(cassandra_depart_scalar "$baseline" JAVA_HOME "")"
  latency_breakdown="$(cassandra_depart_scalar "$baseline" LATENCY_BREAKDOWN "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_LATENCY_BREAKDOWN 0)")"
  sample_start_op="$(cassandra_depart_scalar "$baseline" LATENCY_BREAKDOWN_SAMPLE_START_OP "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_BREAKDOWN_SAMPLE_START_OP 1)")"
  sample_limit="$(cassandra_depart_scalar "$baseline" LATENCY_BREAKDOWN_SAMPLE_LIMIT "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_BREAKDOWN_SAMPLE_LIMIT 2000)")"
  sstable_read_drop_page_cache="$(cassandra_depart_scalar "$baseline" SSTABLE_READ_DROP_PAGE_CACHE "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_SSTABLE_READ_DROP_PAGE_CACHE 1)")"

  cloudlab_ssh_bash "$server" "
set -euo pipefail
deploy_root=$(cloudlab_q "$deploy_root")
server_round=$(cloudlab_q "$server_round")
pid_file=$(cloudlab_q "$pid_file")
log_file=$(cloudlab_q "$log_file")
java_home=$(cloudlab_q "$java_home")
latency_breakdown=$(cassandra_depart_bool_enabled "$latency_breakdown" && printf 1 || printf 0)
sample_start_op=$(cloudlab_q "$sample_start_op")
sample_limit=$(cloudlab_q "$sample_limit")
sstable_read_drop_page_cache=$(cassandra_depart_bool_enabled "$sstable_read_drop_page_cache" && printf 1 || printf 0)
mkdir -p \"\$server_round\"
cd \"\$deploy_root\"
ulimit -HSn 1048576 2>/dev/null || ulimit -n 1048576 2>/dev/null || true
if [[ -n \"\$java_home\" ]]; then
  export JAVA_HOME=\"\$java_home\"
  export PATH=\"\${JAVA_HOME%/}/bin:\$PATH\"
fi
export CASSANDRA_HOME=\"\$deploy_root\"
export CASSANDRA_CONF=\"\$deploy_root/conf\"
export NOFDB_CASSANDRA_FAMILY_SSTABLE_READ_DROP_PAGE_CACHE=\"\$sstable_read_drop_page_cache\"
if [[ \"\$latency_breakdown\" == 1 ]]; then
  export NOFDB_CASSANDRA_FAMILY_LATENCY_BREAKDOWN=1
  export NOFDB_CASSANDRA_FAMILY_REQUIRE_CLIENT_TRACE=1
  export NOFDB_CASSANDRA_FAMILY_BREAKDOWN_DIR=\"\$server_round/breakdown\"
  export NOFDB_CASSANDRA_FAMILY_BASELINE=$(cloudlab_q "$baseline")
  export NOFDB_CASSANDRA_FAMILY_RUN_ID=$(cloudlab_q "$NOFDB_EVAL_RUN_ID")
  export NOFDB_CASSANDRA_FAMILY_NODE_ID=$(cloudlab_q "server_${server_idx}")
  export NOFDB_CASSANDRA_FAMILY_SAMPLE_START_OP=\"\$sample_start_op\"
  export NOFDB_CASSANDRA_FAMILY_SAMPLE_LIMIT=\"\$sample_limit\"
  mkdir -p \"\$NOFDB_CASSANDRA_FAMILY_BREAKDOWN_DIR\"
fi
nohup \"\$deploy_root/bin/cassandra\" -f > \"\$log_file\" 2>&1 &
echo \$! > \"\$pid_file\"
mkdir -p \"\$deploy_root/logs/runtime\"
echo \$! > \"\$deploy_root/logs/runtime/cassandra.pid\"
"
}

cassandra_depart_start_cluster() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local idx=0
  local -a pids=()
  local server

  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    cassandra_depart_start_server "$stage" "$baseline" "$idx" "$server" "$round" &
    pids+=("$!")
    idx=$((idx + 1))
  done

  local rc=0 pid
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      rc=1
    fi
  done
  [[ "$rc" -eq 0 ]] || cloudlab_fail "failed to start $baseline on at least one server"
}

cassandra_depart_wait_ready() {
  local stage="$1"
  local baseline="$2"
  local round="$3"

  local seed_host seed_ip deploy_root remote_stage ready_timeout expected native_port server_ips_csv
  seed_host="${NOFDB_EVAL_SERVERS[0]}"
  seed_ip="$(cloudlab_server_ip 0)"
  deploy_root="$(cassandra_depart_deploy_root "$baseline")"
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  ready_timeout="$(cassandra_depart_scalar "$baseline" READY_TIMEOUT_SECONDS 180)"
  expected="${#NOFDB_EVAL_SERVERS[@]}"
  native_port="$(cassandra_depart_scalar "$baseline" NATIVE_TRANSPORT_PORT 9042)"
  server_ips_csv="$(cassandra_depart_join_csv "${NOFDB_EVAL_SERVER_IPS[@]}")"

  cloudlab_log "$baseline wait for cluster readiness"
  cloudlab_ssh_bash "$seed_host" "
set -euo pipefail
deploy_root=$(cloudlab_q "$deploy_root")
status_log=$(cloudlab_q "$remote_stage/$round/cluster_status.log")
seed_ip=$(cloudlab_q "$seed_ip")
native_port=$(cloudlab_q "$native_port")
server_ips_csv=$(cloudlab_q "$server_ips_csv")
ready_timeout=$(cloudlab_q "$ready_timeout")
deadline=\$((SECONDS + ready_timeout))
mkdir -p \"\$(dirname \"\$status_log\")\"
while [[ \"\$SECONDS\" -lt \"\$deadline\" ]]; do
  IFS=',' read -r -a server_ips <<< \"\$server_ips_csv\"
  up_count=0
  {
    date
    for ip in \"\${server_ips[@]}\"; do
      if timeout 3 bash -c \"</dev/tcp/\${ip}/\${native_port}\" >/dev/null 2>&1; then
        echo \"CQL \$ip:\$native_port open\"
        up_count=\$((up_count + 1))
      else
        echo \"CQL \$ip:\$native_port closed\"
      fi
    done
  } > \"\$status_log\"
  if [[ \"\$up_count\" -ge $(cloudlab_q "$expected") ]]; then
    set +e
    \"\$deploy_root/bin/cqlsh\" \"\$seed_ip\" \"\$native_port\" -e 'DESCRIBE KEYSPACES' --request-timeout=60 >> \"\$status_log\" 2>&1
    cqlsh_rc=\$?
    set -e
    if [[ \"\$cqlsh_rc\" -eq 0 ]]; then
      exit 0
    fi
    echo \"cqlsh returned \$cqlsh_rc after all CQL ports were open\" >> \"\$status_log\"
    if grep -qw 'system' \"\$status_log\" && grep -qw 'system_schema' \"\$status_log\"; then
      echo \"treating keyspace output as readiness success despite cqlsh return code\" >> \"\$status_log\"
      exit 0
    fi
  fi
  sleep 5
done
cat \"\$status_log\" >&2 || true
exit 60
"
}

cassandra_depart_status_log_ready() {
  local stage="$1"
  local baseline="$2"
  local round="$3"

  local seed_host remote_stage native_port server_ips_csv
  seed_host="${NOFDB_EVAL_SERVERS[0]}"
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  native_port="$(cassandra_depart_scalar "$baseline" NATIVE_TRANSPORT_PORT 9042)"
  server_ips_csv="$(cassandra_depart_join_csv "${NOFDB_EVAL_SERVER_IPS[@]}")"

  cloudlab_ssh_bash "$seed_host" "
set -euo pipefail
status_log=$(cloudlab_q "$remote_stage/$round/cluster_status.log")
native_port=$(cloudlab_q "$native_port")
server_ips_csv=$(cloudlab_q "$server_ips_csv")
[[ -s \"\$status_log\" ]] || exit 1
IFS=',' read -r -a server_ips <<< \"\$server_ips_csv\"
for ip in \"\${server_ips[@]}\"; do
  grep -q \"CQL \${ip}:\${native_port} open\" \"\$status_log\"
done
grep -qw 'system' \"\$status_log\"
grep -qw 'system_schema' \"\$status_log\"
"
}

cassandra_depart_schema_cql() {
  local rf="$1"
  cat <<EOF
DROP KEYSPACE IF EXISTS ycsb;
CREATE KEYSPACE ycsb WITH REPLICATION = {'class': 'SimpleStrategy', 'replication_factor': ${rf}};
CREATE TABLE ycsb.usertable (
  y_id varchar PRIMARY KEY,
  field0 varchar,
  field1 varchar,
  field2 varchar,
  field3 varchar,
  field4 varchar,
  field5 varchar,
  field6 varchar,
  field7 varchar,
  field8 varchar,
  field9 varchar
) WITH compaction = {'class': 'LeveledCompactionStrategy'};
EOF
}

cassandra_depart_create_schema() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local rf="$4"

  local seed_host seed_ip deploy_root remote_stage cql_file native_port
  seed_host="${NOFDB_EVAL_SERVERS[0]}"
  seed_ip="$(cloudlab_server_ip 0)"
  deploy_root="$(cassandra_depart_deploy_root "$baseline")"
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  cql_file="$remote_stage/$round/schema/create_ycsb_rf${rf}.cql"
  native_port="$(cassandra_depart_scalar "$baseline" NATIVE_TRANSPORT_PORT 9042)"

  cassandra_depart_write_remote_file "$seed_host" "$cql_file" "$(cassandra_depart_schema_cql "$rf")"
  cloudlab_ssh_bash "$seed_host" "
set -euo pipefail
$(cloudlab_q "$deploy_root/bin/cqlsh") $(cloudlab_q "$seed_ip") $(cloudlab_q "$native_port") -f $(cloudlab_q "$cql_file") --request-timeout=600
"
}

cassandra_depart_start_monitors() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local phase="$4"

  if cassandra_depart_full_stack_cpu_enabled "$baseline" &&
     ! cassandra_depart_bool_enabled "$(cassandra_depart_scalar "$baseline" LEGACY_CPU_MONITOR_WITH_FULL_STACK 0)"; then
    return 0
  fi

  local remote_stage max_seconds interval idx server server_round monitor_script
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  max_seconds="$(cassandra_depart_scalar "$baseline" CPU_MONITOR_MAX_SECONDS 86400)"
  interval="$(cassandra_depart_scalar "$baseline" CPU_MONITOR_INTERVAL_SECONDS 1)"
  monitor_script="$remote_stage/tools/process_cpu_monitor.sh"

  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_round=$(cloudlab_q "$server_round")
monitor_script=$(cloudlab_q "$monitor_script")
phase=$(cloudlab_q "$phase")
max_seconds=$(cloudlab_q "$max_seconds")
interval=$(cloudlab_q "$interval")
pid_file=\"\$server_round/cassandra.pid\"
monitor_pid_file=\"\$server_round/\${phase}.monitor.pid\"
csv_file=\"\$server_round/\${phase}_process_cpu.csv\"
log_file=\"\$server_round/\${phase}_process_cpu.log\"
[[ -s \"\$pid_file\" ]] || { echo \"missing Cassandra pid file: \$pid_file\" >&2; exit 70; }
nohup bash \"\$monitor_script\" \"\$csv_file\" \"\$max_seconds\" \"\$(cat \"\$pid_file\")\" \"\$interval\" > \"\$log_file\" 2>&1 &
echo \$! > \"\$monitor_pid_file\"
"
    idx=$((idx + 1))
  done
}

cassandra_depart_stop_monitors() {
  local stage="$1"
  local round="$2"
  local phase="$3"

  local remote_stage idx server server_round
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
monitor_pid_file=$(cloudlab_q "$server_round/${phase}.monitor.pid")
if [[ -s \"\$monitor_pid_file\" ]]; then
  kill \"\$(cat \"\$monitor_pid_file\")\" >/dev/null 2>&1 || true
  rm -f \"\$monitor_pid_file\"
fi
"
    idx=$((idx + 1))
  done
}

cassandra_depart_cpu_accounting_enabled() {
  local baseline="$1"
  local value
  value="$(cassandra_depart_scalar "$baseline" CPU_ACCOUNTING "$(cloudlab_scalar NOFDB_EVAL_CPU_ACCOUNTING 1)")"
  cassandra_depart_bool_enabled "$value"
}

cassandra_depart_full_stack_cpu_enabled() {
  local baseline="$1"
  local value
  value="$(cassandra_depart_scalar "$baseline" FULL_STACK_CPU_ACCOUNTING "$(cloudlab_scalar NOFDB_EVAL_FULL_STACK_CPU_ACCOUNTING "$(cloudlab_scalar NOFDB_EVAL_CPU_ACCOUNTING 1)")")"
  cassandra_depart_bool_enabled "$value"
}

cassandra_depart_cpu_accounting_snapshot() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local phase="$4"
  local point="$5"

  cassandra_depart_cpu_accounting_enabled "$baseline" || return 0

  local remote_stage idx server server_round accounting_script process_label
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  accounting_script="$remote_stage/tools/process_cpu_accounting.sh"
  process_label="${baseline}_jvm"
  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_round=$(cloudlab_q "$server_round")
accounting_script=$(cloudlab_q "$accounting_script")
phase=$(cloudlab_q "$phase")
point=$(cloudlab_q "$point")
system=$(cloudlab_q "$baseline")
stage=$(cloudlab_q "$stage")
round=$(cloudlab_q "$round")
server_index=$(cloudlab_q "$idx")
process_label=$(cloudlab_q "$process_label")
pid_file=\"\$server_round/cassandra.pid\"
snapshot_file=\"\$server_round/\${phase}_cpu_\${point}.tsv\"
[[ -s \"\$pid_file\" ]] || { echo \"missing Cassandra pid file: \$pid_file\" >&2; exit 70; }
host=\"\$(hostname -f 2>/dev/null || hostname)\"
bash \"\$accounting_script\" snapshot \"\$(cat \"\$pid_file\")\" \"\$snapshot_file\" \"\$system\" \"\$stage\" \"\$round\" \"\$phase\" \"\$host\" \"\$server_index\" \"\$process_label\"
"
    idx=$((idx + 1))
  done
}

cassandra_depart_cpu_accounting_diff() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local phase="$4"

  cassandra_depart_cpu_accounting_enabled "$baseline" || return 0

  local remote_stage idx server server_round accounting_script
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  accounting_script="$remote_stage/tools/process_cpu_accounting.sh"
  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_round=$(cloudlab_q "$server_round")
accounting_script=$(cloudlab_q "$accounting_script")
phase=$(cloudlab_q "$phase")
bash \"\$accounting_script\" diff \
  \"\$server_round/\${phase}_cpu_start.tsv\" \
  \"\$server_round/\${phase}_cpu_end.tsv\" \
  \"\$server_round/\${phase}_cpu_accounting.tsv\"
"
    idx=$((idx + 1))
  done
}

cassandra_depart_node_cpu_snapshot() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local phase="$4"
  local point="$5"

  cassandra_depart_full_stack_cpu_enabled "$baseline" || return 0

  local remote_stage idx server server_round accounting_script
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  accounting_script="$remote_stage/tools/node_cpu_accounting.sh"
  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_round=$(cloudlab_q "$server_round")
accounting_script=$(cloudlab_q "$accounting_script")
phase=$(cloudlab_q "$phase")
point=$(cloudlab_q "$point")
system=$(cloudlab_q "$baseline")
stage=$(cloudlab_q "$stage")
round=$(cloudlab_q "$round")
server_index=$(cloudlab_q "$idx")
mkdir -p \"\$server_round\"
host=\"\$(hostname -f 2>/dev/null || hostname)\"
bash \"\$accounting_script\" snapshot \"\$server_round/\${phase}_node_cpu_\${point}.tsv\" \"\$system\" \"\$stage\" \"\$round\" \"\$phase\" \"\$host\" \"\$server_index\" server \"\$point\"
"
    idx=$((idx + 1))
  done
}

cassandra_depart_node_cpu_diff() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local phase="$4"

  cassandra_depart_full_stack_cpu_enabled "$baseline" || return 0

  local remote_stage idx server server_round accounting_script
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  accounting_script="$remote_stage/tools/node_cpu_accounting.sh"
  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_round=$(cloudlab_q "$server_round")
accounting_script=$(cloudlab_q "$accounting_script")
phase=$(cloudlab_q "$phase")
bash \"\$accounting_script\" diff \
  \"\$server_round/\${phase}_node_cpu_start.tsv\" \
  \"\$server_round/\${phase}_node_cpu_end.tsv\" \
  \"\$server_round/\${phase}_node_cpu.tsv\"
"
    idx=$((idx + 1))
  done
}

cassandra_depart_ycsb_command() {
  local phase="$1"
  local ycsb_root="$2"
  local workload_file="$3"
  local hosts_csv="$4"
  local threads="$5"
  local record_count="$6"
  local operation_count="$7"
  local field_count="$8"
  local field_length="$9"
  local export_file="${10}"
  local baseline="${11}"
  local ycsb_runner="${12:-}"

  local native_port read_cl write_cl max_execution_time extra_props java_home prebuild_ycsb
  native_port="$(cassandra_depart_scalar "$baseline" NATIVE_TRANSPORT_PORT 9042)"
  read_cl="$(cassandra_depart_scalar "$baseline" READ_CL ONE)"
  write_cl="$(cassandra_depart_scalar "$baseline" WRITE_CL ALL)"
  max_execution_time="$(cassandra_depart_scalar "$baseline" MAX_EXECUTION_TIME_SECONDS "")"
  extra_props="$(cassandra_depart_scalar "$baseline" YCSB_EXTRA_PROPS "")"
  java_home="$(cassandra_depart_scalar "$baseline" JAVA_HOME "")"
  prebuild_ycsb="$(cloudlab_scalar NOFDB_EVAL_BASELINE_YCSB_PREBUILD 1)"

  if [[ -n "$java_home" ]]; then
    printf 'JAVA_HOME=%q PATH=%q:$PATH ' "$java_home" "${java_home%/}/bin"
  fi
  if cassandra_depart_bool_enabled "$prebuild_ycsb"; then
    [[ -n "$ycsb_runner" ]] || ycsb_runner="$(cassandra_depart_ycsb_prebuild_runner)"
    printf '%q %q -P %q -p hosts=%q -p port=%q -threads %q -p cassandra.keyspace=ycsb -p columnfamily=usertable -p recordcount=%q -p operationcount=%q -p fieldcount=%q -p fieldlength=%q -p cassandra.readconsistencylevel=%q -p cassandra.writeconsistencylevel=%q -s -p exportfile=%q' \
      "$ycsb_runner" "$phase" "$workload_file" "$hosts_csv" "$native_port" "$threads" "$record_count" "$operation_count" "$field_count" "$field_length" "$read_cl" "$write_cl" "$export_file"
  else
    printf '%q/bin/ycsb %q cassandra-cql -P %q -p hosts=%q -p port=%q -threads %q -p cassandra.keyspace=ycsb -p columnfamily=usertable -p recordcount=%q -p operationcount=%q -p fieldcount=%q -p fieldlength=%q -p cassandra.readconsistencylevel=%q -p cassandra.writeconsistencylevel=%q -s -p exportfile=%q' \
      "$ycsb_root" "$phase" "$workload_file" "$hosts_csv" "$native_port" "$threads" "$record_count" "$operation_count" "$field_count" "$field_length" "$read_cl" "$write_cl" "$export_file"
  fi
  if [[ -n "$max_execution_time" ]]; then
    printf ' -p maxexecutiontime=%q' "$max_execution_time"
  fi
  if [[ -n "$extra_props" ]]; then
    printf ' %s' "$extra_props"
  fi
}

cassandra_depart_run_ycsb_phase() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local workload="$4"
  local phase="$5"
  local threads="$6"
  local kv_size="$7"

  local remote_stage ycsb_root hosts_csv record_count operation_count key_overhead field_count field_length
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  ycsb_root="$(cassandra_depart_ycsb_root)"
  hosts_csv="$(cassandra_depart_join_csv "${NOFDB_EVAL_SERVER_IPS[@]}")"
  record_count="$(cassandra_depart_count_for_threads "$baseline" RECORD_COUNT "$threads" "$(cloudlab_scalar NOFDB_EVAL_RECORD_COUNT 100000000)")"
  operation_count="$(cassandra_depart_count_for_threads "$baseline" OPERATION_COUNT "$threads" "$(cloudlab_scalar NOFDB_EVAL_OPERATION_COUNT 100000000)")"
  key_overhead="$(cassandra_depart_scalar "$baseline" KEY_OVERHEAD 24)"
  field_count="$(cassandra_depart_scalar "$baseline" FIELD_COUNT 1)"
  field_length=$((kv_size - key_overhead))
  [[ "$field_length" -gt 0 ]] || cloudlab_fail "$baseline kv_size=$kv_size is too small for key_overhead=$key_overhead"

  local client_round stdout_log stderr_log export_file command ycsb_runner prebuild_ycsb
  local export_op expected_ops latency_breakdown sample_start_op sample_limit
  local validation_mode workload_file generated_workload_content generated_workload
  client_round="$remote_stage/$round/client"
  if generated_workload_content="$(cassandra_depart_generated_workload_content "$workload")"; then
    workload_file="$client_round/${workload}.workload"
    generated_workload=1
  else
    workload_file="$(cassandra_depart_java_workload_path "$ycsb_root" "$workload")"
    generated_workload=0
  fi
  stdout_log="$client_round/${phase}.stdout.log"
  stderr_log="$client_round/${phase}.stderr.log"
  export_file="$client_round/${phase}.export.log"
  ycsb_runner="$(cassandra_depart_ycsb_prebuild_runner)"
  prebuild_ycsb="$(cloudlab_scalar NOFDB_EVAL_BASELINE_YCSB_PREBUILD 1)"
  latency_breakdown="$(cassandra_depart_scalar "$baseline" LATENCY_BREAKDOWN "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_LATENCY_BREAKDOWN 0)")"
  sample_start_op="$(cassandra_depart_scalar "$baseline" LATENCY_BREAKDOWN_SAMPLE_START_OP "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_BREAKDOWN_SAMPLE_START_OP 1)")"
  sample_limit="$(cassandra_depart_scalar "$baseline" LATENCY_BREAKDOWN_SAMPLE_LIMIT "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_BREAKDOWN_SAMPLE_LIMIT 2000)")"
  command="$(cassandra_depart_ycsb_command "$phase" "$ycsb_root" "$workload_file" "$hosts_csv" "$threads" "$record_count" "$operation_count" "$field_count" "$field_length" "$export_file" "$baseline" "$ycsb_runner")"
  export_op="$(cassandra_depart_phase_export_op "$workload" "$phase")"
  if [[ "$phase" == load ]]; then
    expected_ops="$record_count"
  else
    expected_ops="$operation_count"
  fi
  validation_mode="$(cassandra_depart_export_validation_mode "$baseline" "$workload" "$phase")"

  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
client_round=$(cloudlab_q "$client_round")
workload_file=$(cloudlab_q "$workload_file")
ycsb_runner=$(cloudlab_q "$ycsb_runner")
prebuild_ycsb=$(cassandra_depart_bool_enabled "$prebuild_ycsb" && printf 1 || printf 0)
export_file=$(cloudlab_q "$export_file")
latency_breakdown=$(cassandra_depart_bool_enabled "$latency_breakdown" && printf 1 || printf 0)
sample_start_op=$(cloudlab_q "$sample_start_op")
sample_limit=$(cloudlab_q "$sample_limit")
phase=$(cloudlab_q "$phase")
export_op=$(cloudlab_q "$export_op")
expected_ops=$(cloudlab_q "$expected_ops")
validation_mode=$(cloudlab_q "$validation_mode")
generated_workload=$(cloudlab_q "$generated_workload")
mkdir -p \"\$client_round\"
if [[ \"\$generated_workload\" == 1 ]]; then
  cat > \"\$workload_file\" <<'NOFDB_GENERATED_YCSB_WORKLOAD'
$generated_workload_content
NOFDB_GENERATED_YCSB_WORKLOAD
fi
[[ -f \"\$workload_file\" ]] || { echo \"missing Java YCSB workload file: \$workload_file\" >&2; exit 80; }
if [[ \"\$prebuild_ycsb\" == 1 ]]; then
  [[ -x \"\$ycsb_runner\" ]] || { echo \"missing prebuilt YCSB runner: \$ycsb_runner\" >&2; exit 83; }
fi
$(cassandra_depart_remote_export_validator)
cd $(cloudlab_q "$ycsb_root")
echo $(cloudlab_q "$command") > $(cloudlab_q "$client_round/${phase}.command.txt")
if [[ \"\$latency_breakdown\" == 1 ]]; then
  export NOFDB_CASSANDRA_FAMILY_LATENCY_BREAKDOWN=1
  export NOFDB_CASSANDRA_FAMILY_CLIENT_LATENCY_BREAKDOWN=1
  export NOFDB_CASSANDRA_FAMILY_CLIENT_BREAKDOWN_DIR=\"\$client_round/breakdown\"
  export NOFDB_CASSANDRA_FAMILY_BASELINE=$(cloudlab_q "$baseline")
  export NOFDB_CASSANDRA_FAMILY_RUN_ID=$(cloudlab_q "$NOFDB_EVAL_RUN_ID")
  export NOFDB_CASSANDRA_FAMILY_CLIENT_NODE_ID=client
  export NOFDB_CASSANDRA_FAMILY_NODE_ID=client
  export NOFDB_CASSANDRA_FAMILY_SAMPLE_START_OP=\"\$sample_start_op\"
  export NOFDB_CASSANDRA_FAMILY_SAMPLE_LIMIT=\"\$sample_limit\"
  mkdir -p \"\$NOFDB_CASSANDRA_FAMILY_CLIENT_BREAKDOWN_DIR\"
fi
set +e
$command > $(cloudlab_q "$stdout_log") 2> $(cloudlab_q "$stderr_log")
ycsb_rc=\$?
set -e
printf '%s\n' \"\$ycsb_rc\" > \"\$client_round/\${phase}.rc\"
if ! validate_ycsb_export \"\$export_file\" \"\$export_op\" \"\$expected_ops\" \"\$validation_mode\"; then
  exit 82
fi
if [[ \"\$validation_mode\" == allow_read_not_found ]]; then
  not_found_count=\"\$(awk -F, '
    function trim(value) { gsub(/^[ \t]+|[ \t]+$/, \"\", value); return value }
    { if (trim(\$1) == \"[READ]\" && trim(\$2) == \"Return=NOT_FOUND\") print trim(\$3) + 0 }
  ' \"\$export_file\")\"
  if [[ \"\${not_found_count:-0}\" != 0 ]]; then
    {
      printf 'warning: accepting DEPART read NOT_FOUND results for performance comparison\\n'
      printf 'phase=%s\\n' \"\$phase\"
      printf 'not_found=%s\\n' \"\$not_found_count\"
      printf 'expected_ops=%s\\n' \"\$expected_ops\"
      printf 'export_file=%s\\n' \"\$export_file\"
    } >> \"\$client_round/\${phase}.warning.log\"
  fi
fi
if [[ \"\$ycsb_rc\" -ne 0 ]]; then
  {
    printf 'warning: YCSB command returned non-zero after producing a complete export\n'
    printf 'phase=%s\n' \"\$phase\"
    printf 'rc=%s\n' \"\$ycsb_rc\"
    printf 'export_file=%s\n' \"\$export_file\"
  } >> \"\$client_round/\${phase}.warning.log\"
fi
"
}

cassandra_depart_resume_completed_enabled() {
  local baseline="$1"
  local value
  value="$(cassandra_depart_scalar "$baseline" RESUME_COMPLETED "$(cloudlab_scalar NOFDB_EVAL_BASELINE_RESUME_COMPLETED 0)")"
  cassandra_depart_bool_enabled "$value"
}

cassandra_depart_round_complete() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local workload="$4"
  local kv_size="$5"
  local threads="$6"

  cassandra_depart_resume_completed_enabled "$baseline" || return 1

  local remote_stage client_round record_count operation_count phase phase_spec export_op expected_ops validation_mode accounting_required
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  client_round="$remote_stage/$round/client"
  record_count="$(cassandra_depart_count_for_threads "$baseline" RECORD_COUNT "$threads" "$(cloudlab_scalar NOFDB_EVAL_RECORD_COUNT 100000000)")"
  operation_count="$(cassandra_depart_count_for_threads "$baseline" OPERATION_COUNT "$threads" "$(cloudlab_scalar NOFDB_EVAL_OPERATION_COUNT 100000000)")"
  accounting_required=0
  if cassandra_depart_cpu_accounting_enabled "$baseline"; then
    accounting_required=1
  fi
  phase_spec=""
  for phase in "${CASSANDRA_DEPART_PHASES[@]}"; do
    export_op="$(cassandra_depart_phase_export_op "$workload" "$phase")"
    if [[ "$phase" == load ]]; then
      expected_ops="$record_count"
    else
      expected_ops="$operation_count"
    fi
    validation_mode="$(cassandra_depart_export_validation_mode "$baseline" "$workload" "$phase")"
    phase_spec+="${phase}|${export_op}|${expected_ops}|${validation_mode}"$'\n'
  done

  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
client_round=$(cloudlab_q "$client_round")
phase_spec=$(cloudlab_q "$phase_spec")
$(cassandra_depart_remote_export_validator)
while IFS='|' read -r phase export_op expected_ops validation_mode; do
  [[ -n \"\$phase\" ]] || continue
  validate_ycsb_export \"\$client_round/\${phase}.export.log\" \"\$export_op\" \"\$expected_ops\" \"\$validation_mode\"
done <<< \"\$phase_spec\"
" >/dev/null 2>&1 || return 1

  local idx=0
  local server server_round
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_round=$(cloudlab_q "$server_round")
phase_spec=$(cloudlab_q "$phase_spec")
accounting_required=$(cloudlab_q "$accounting_required")
while IFS='|' read -r phase _export_op _expected_ops _validation_mode; do
  [[ -n \"\$phase\" ]] || continue
  [[ -s \"\$server_round/\${phase}_process_cpu.csv\" ]]
  if [[ \"\$accounting_required\" == 1 ]]; then
    [[ -s \"\$server_round/\${phase}_cpu_accounting.tsv\" ]]
  fi
done <<< \"\$phase_spec\"
" >/dev/null 2>&1 || return 1
    idx=$((idx + 1))
  done

  return 0
}

cassandra_depart_write_round_env() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local workload="$4"
  local rf="$5"
  local kv_size="$6"
  local threads="$7"

  local remote_stage ycsb_root source_root deploy_root data_root hosts_csv read_cl write_cl phases_csv record_count operation_count
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  ycsb_root="$(cassandra_depart_ycsb_root)"
  source_root="$(cassandra_depart_source_root "$baseline")"
  deploy_root="$(cassandra_depart_deploy_root "$baseline")"
  data_root="$(cassandra_depart_data_root)"
  hosts_csv="$(cassandra_depart_join_csv "${NOFDB_EVAL_SERVER_IPS[@]}")"
  read_cl="$(cassandra_depart_scalar "$baseline" READ_CL ONE)"
  write_cl="$(cassandra_depart_scalar "$baseline" WRITE_CL ALL)"
  phases_csv="$(cassandra_depart_join_csv "${CASSANDRA_DEPART_PHASES[@]}")"
  record_count="$(cassandra_depart_count_for_threads "$baseline" RECORD_COUNT "$threads" "$(cloudlab_scalar NOFDB_EVAL_RECORD_COUNT 100000000)")"
  operation_count="$(cassandra_depart_count_for_threads "$baseline" OPERATION_COUNT "$threads" "$(cloudlab_scalar NOFDB_EVAL_OPERATION_COUNT 100000000)")"

  local content
  content="baseline=$baseline
run_id=$NOFDB_EVAL_RUN_ID
workload=$workload
replication_factor=$rf
kv_size=$kv_size
threads=$threads
phases=$phases_csv
source_root=$source_root
deploy_root=$deploy_root
data_root=$data_root
ycsb_root=$ycsb_root
server_hosts=$(cassandra_depart_join_csv "${NOFDB_EVAL_SERVERS[@]}")
server_ips=$hosts_csv
read_consistency=$read_cl
write_consistency=$write_cl
record_count=$record_count
operation_count=$operation_count
paper_random_write_source=load:INSERT
paper_random_read_source=run:READ
"
  cassandra_depart_write_remote_file "$NOFDB_EVAL_CLIENT" "$remote_stage/$round/client/round.env" "$content"

  local idx=0
  local server
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    cassandra_depart_write_remote_file "$server" "$remote_stage/$round/server_${idx}/round.env" "$content"
    idx=$((idx + 1))
  done
}

cassandra_depart_attach_cluster_to_round() {
  local stage="$1"
  local baseline="$2"
  local cluster_round="$3"
  local round="$4"

  local remote_stage deploy_root idx server server_round
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  deploy_root="$(cassandra_depart_deploy_root "$baseline")"

  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
deploy_root=$(cloudlab_q "$deploy_root")
server_round=$(cloudlab_q "$server_round")
mkdir -p \"\$server_round\"
[[ -s \"\$deploy_root/logs/runtime/cassandra.pid\" ]] || { echo \"missing active Cassandra pid: \$deploy_root/logs/runtime/cassandra.pid\" >&2; exit 90; }
cp -f \"\$deploy_root/logs/runtime/cassandra.pid\" \"\$server_round/cassandra.pid\"
printf 'reused_cluster_round=%s\\n' $(cloudlab_q "$cluster_round") > \"\$server_round/cluster_reuse.env\"
"
    idx=$((idx + 1))
  done

  local seed_host
  seed_host="${NOFDB_EVAL_SERVERS[0]}"
  cloudlab_ssh_bash "$seed_host" "
set -euo pipefail
remote_stage=$(cloudlab_q "$remote_stage")
cluster_round=$(cloudlab_q "$cluster_round")
round=$(cloudlab_q "$round")
mkdir -p \"\$remote_stage/\$round\"
{
  printf 'reused_cluster_round=%s\\n' \"\$cluster_round\"
  cat \"\$remote_stage/\$cluster_round/cluster_status.log\" 2>/dev/null || true
} > \"\$remote_stage/\$round/cluster_status.log\"
"
}

cassandra_depart_drop_page_cache_before_phase() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local workload="$4"
  local phase="$5"

  [[ "$phase" == run ]] || return 0

  local drop_page_cache
  drop_page_cache="$(cassandra_depart_scalar "$baseline" DROP_PAGE_CACHE_BEFORE_RUN "$(cloudlab_scalar NOFDB_EVAL_CASSANDRA_FAMILY_DROP_PAGE_CACHE_BEFORE_RUN 1)")"
  cassandra_depart_bool_enabled "$drop_page_cache" || return 0

  local remote_stage idx server server_round
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$remote_stage/$round/server_${idx}"
    cloudlab_log "$baseline drop Linux page cache before run phase on server_${idx} ($server), workload=$workload"
    cloudlab_ssh_root_or_sudo_bash "$server" "
set -euo pipefail
server_round=$(cloudlab_q "$server_round")
phase=$(cloudlab_q "$phase")
mkdir -p \"\$server_round\"
{
  date '+started_at=%Y-%m-%dT%H:%M:%S%z'
  echo 'sync'
} > \"\$server_round/\${phase}_drop_caches.log\"
sync
{
  echo 'echo 3 > /proc/sys/vm/drop_caches'
} >> \"\$server_round/\${phase}_drop_caches.log\"
echo 3 > /proc/sys/vm/drop_caches
{
  date '+finished_at=%Y-%m-%dT%H:%M:%S%z'
  awk '/MemFree|MemAvailable|Cached|Buffers|Dirty|Writeback/ {print}' /proc/meminfo
} >> \"\$server_round/\${phase}_drop_caches.log\"
"
    idx=$((idx + 1))
  done
}

cassandra_depart_run_round_phases() {
  local stage="$1"
  local baseline="$2"
  local round="$3"
  local workload="$4"
  local kv_size="$5"
  local threads="$6"

  local phase
  for phase in "${CASSANDRA_DEPART_PHASES[@]}"; do
    cloudlab_log "$baseline $round phase=$phase"
    cassandra_depart_drop_page_cache_before_phase "$stage" "$baseline" "$round" "$workload" "$phase"
    if ! cassandra_depart_node_cpu_snapshot "$stage" "$baseline" "$round" "$phase" start; then
      cloudlab_log "$baseline $round phase=$phase node CPU start snapshot failed"
      return 72
    fi
    if ! cassandra_depart_cpu_accounting_snapshot "$stage" "$baseline" "$round" "$phase" start; then
      cloudlab_log "$baseline $round phase=$phase CPU accounting start snapshot failed"
      return 71
    fi
    cassandra_depart_start_monitors "$stage" "$baseline" "$round" "$phase"
    set +e
    cassandra_depart_run_ycsb_phase "$stage" "$baseline" "$round" "$workload" "$phase" "$threads" "$kv_size"
    local ycsb_rc=$?
    set -e
    cassandra_depart_stop_monitors "$stage" "$round" "$phase"
    local accounting_rc=0
    cassandra_depart_cpu_accounting_snapshot "$stage" "$baseline" "$round" "$phase" end || accounting_rc=$?
    if [[ "$accounting_rc" -eq 0 ]]; then
      cassandra_depart_cpu_accounting_diff "$stage" "$baseline" "$round" "$phase" || accounting_rc=$?
    fi
    local node_accounting_rc=0
    cassandra_depart_node_cpu_snapshot "$stage" "$baseline" "$round" "$phase" end || node_accounting_rc=$?
    if [[ "$node_accounting_rc" -eq 0 ]]; then
      cassandra_depart_node_cpu_diff "$stage" "$baseline" "$round" "$phase" || node_accounting_rc=$?
    fi
    if [[ "$ycsb_rc" -ne 0 ]]; then
      return "$ycsb_rc"
    fi
    if [[ "$accounting_rc" -ne 0 ]]; then
      cloudlab_log "$baseline $round phase=$phase CPU accounting end/diff failed rc=$accounting_rc"
      return "$accounting_rc"
    fi
    if [[ "$node_accounting_rc" -ne 0 ]]; then
      cloudlab_log "$baseline $round phase=$phase node CPU accounting end/diff failed rc=$node_accounting_rc"
      return "$node_accounting_rc"
    fi
    local phase_pause
    phase_pause="$(cassandra_depart_scalar "$baseline" PHASE_PAUSE_SECONDS 2)"
    sleep "$phase_pause"
  done
}

cassandra_depart_run_round() {
  local stage="$1"
  local baseline="$2"
  local workload="$3"
  local rf="$4"
  local kv_size="$5"
  local threads="$6"

  local round
  round="$(cassandra_depart_round_name "$baseline" "$workload" "$rf" "$kv_size" "$threads")"
  if cassandra_depart_round_complete "$stage" "$baseline" "$round" "$workload" "$kv_size" "$threads"; then
    cloudlab_log "$baseline skip completed round workload=$workload rf=$rf kv=$kv_size threads=$threads"
    return 0
  fi
  cloudlab_log "$baseline round workload=$workload rf=$rf kv=$kv_size threads=$threads"

  cassandra_depart_kill_cluster "$baseline" || cloudlab_fail "$baseline failed to clean prior processes"
  cassandra_depart_clean_cluster_data "$baseline" || cloudlab_fail "$baseline failed to clean cluster data"
  cassandra_depart_start_cluster "$stage" "$baseline" "$round" || cloudlab_fail "$baseline failed to start cluster"
  if ! cassandra_depart_wait_ready "$stage" "$baseline" "$round"; then
    if cassandra_depart_status_log_ready "$stage" "$baseline" "$round"; then
      cloudlab_log "$baseline readiness accepted from status log: round=$round"
    else
      cassandra_depart_kill_cluster "$baseline" || true
      cloudlab_fail "$baseline readiness failed: round=$round"
    fi
  fi
  cassandra_depart_create_schema "$stage" "$baseline" "$round" "$rf" || {
    cassandra_depart_kill_cluster "$baseline" || true
    cloudlab_fail "$baseline schema creation failed: round=$round"
  }
  cassandra_depart_write_round_env "$stage" "$baseline" "$round" "$workload" "$rf" "$kv_size" "$threads" || cloudlab_fail "$baseline failed to write round env"
  if ! cassandra_depart_run_round_phases "$stage" "$baseline" "$round" "$workload" "$kv_size" "$threads"; then
    cassandra_depart_kill_cluster "$baseline"
    cloudlab_fail "$baseline YCSB phase failed: round=$round"
  fi

  cassandra_depart_kill_cluster "$baseline"
  local round_pause
  round_pause="$(cassandra_depart_scalar "$baseline" ROUND_PAUSE_SECONDS 5)"
  sleep "$round_pause"
}

cassandra_depart_run_reused_thread_group() {
  local stage="$1"
  local baseline="$2"
  local workload="$3"
  local rf="$4"
  local kv_size="$5"
  shift 5
  local -a client_threads=("$@")

  local cluster_round
  cluster_round="${baseline}_workload-${workload}_rf-${rf}_kv-${kv_size}_cluster"
  cloudlab_log "$baseline reused cluster group workload=$workload rf=$rf kv=$kv_size threads=${client_threads[*]}"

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

  local threads round round_pause
  for threads in "${client_threads[@]}"; do
    round="$(cassandra_depart_round_name "$baseline" "$workload" "$rf" "$kv_size" "$threads")"
    if cassandra_depart_round_complete "$stage" "$baseline" "$round" "$workload" "$kv_size" "$threads"; then
      cloudlab_log "$baseline skip completed round workload=$workload rf=$rf kv=$kv_size threads=$threads"
      continue
    fi
    cloudlab_log "$baseline round workload=$workload rf=$rf kv=$kv_size threads=$threads reuse_cluster=1"
    cassandra_depart_attach_cluster_to_round "$stage" "$baseline" "$cluster_round" "$round"
    cassandra_depart_create_schema "$stage" "$baseline" "$round" "$rf" || {
      cassandra_depart_kill_cluster "$baseline" || true
      cloudlab_fail "$baseline schema creation failed: round=$round"
    }
    cassandra_depart_write_round_env "$stage" "$baseline" "$round" "$workload" "$rf" "$kv_size" "$threads" || cloudlab_fail "$baseline failed to write round env"
    if ! cassandra_depart_run_round_phases "$stage" "$baseline" "$round" "$workload" "$kv_size" "$threads"; then
      cassandra_depart_kill_cluster "$baseline"
      cloudlab_fail "$baseline YCSB phase failed: round=$round"
    fi
    round_pause="$(cassandra_depart_scalar "$baseline" ROUND_PAUSE_SECONDS 5)"
    sleep "$round_pause"
  done

  cassandra_depart_kill_cluster "$baseline"
}

cassandra_depart_validate_rf_matrix() {
  local array_name="$1"
  local -a rf_values=()
  eval "rf_values=(\"\${${array_name}[@]}\")"
  local server_count="${#NOFDB_EVAL_SERVERS[@]}"
  local rf
  for rf in "${rf_values[@]}"; do
    [[ "$rf" =~ ^[0-9]+$ ]] || cloudlab_fail "invalid replication factor: $rf"
    [[ "$rf" -le "$server_count" ]] || cloudlab_fail "replication factor $rf exceeds server count $server_count"
  done
}

cloudlab_run_cassandra_depart_baseline() {
  local baseline="$1"
  local stage="${baseline}_baseline"

  if ! cassandra_depart_stage_enabled "$baseline"; then
    cloudlab_log "skip $baseline baseline; enable with NOFDB_EVAL_RUN_$(cassandra_depart_upper "$baseline")_BASELINE=1"
    return 0
  fi

  cassandra_depart_require_config "$baseline"
  cassandra_depart_prepare_stage_dirs "$stage"

  local -a workloads replication_factors client_threads kv_sizes
  CASSANDRA_DEPART_PHASES=()
  cassandra_depart_set_matrix_arrays workloads replication_factors client_threads kv_sizes CASSANDRA_DEPART_PHASES
  cassandra_depart_validate_paper_policy "$baseline" workloads CASSANDRA_DEPART_PHASES
  cassandra_depart_validate_rf_matrix replication_factors

  cassandra_depart_prepare_ycsb "$stage"
  cassandra_depart_prepare_build "$stage" "$baseline"
  cassandra_depart_deploy_cluster "$stage" "$baseline"

  local workload rf kv_size threads
  local rc=0
  local reuse_cluster
  reuse_cluster="$(cassandra_depart_scalar "$baseline" REUSE_CLUSTER 0)"
  if cassandra_depart_bool_enabled "$reuse_cluster"; then
    for workload in "${workloads[@]}"; do
      for rf in "${replication_factors[@]}"; do
        for kv_size in "${kv_sizes[@]}"; do
          if ! cassandra_depart_run_reused_thread_group "$stage" "$baseline" "$workload" "$rf" "$kv_size" "${client_threads[@]}"; then
            rc=1
            break 3
          fi
        done
      done
    done
  else
    for workload in "${workloads[@]}"; do
      for rf in "${replication_factors[@]}"; do
        for kv_size in "${kv_sizes[@]}"; do
          for threads in "${client_threads[@]}"; do
            if ! cassandra_depart_run_round "$stage" "$baseline" "$workload" "$rf" "$kv_size" "$threads"; then
              rc=1
              break 4
            fi
          done
        done
      done
    done
  fi

  cassandra_depart_kill_cluster "$baseline"
  cassandra_depart_collect_outputs "$stage"
  [[ "$rc" -eq 0 ]] || cloudlab_fail "$baseline baseline failed"
}

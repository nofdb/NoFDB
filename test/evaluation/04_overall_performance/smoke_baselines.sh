#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common/eval_common.sh"

usage() {
  cat <<'USAGE'
Usage: ./smoke_baselines.sh [--config <path>] [--run-id <id>] [--only <all|rubbledb|cassandra-depart>] [--dry-run]

Runs the 04 baseline smoke split:
  - node0-node3: RubbleDB
  - node4-node7: Cassandra then DEPART

The smoke run uses load only, one YCSB thread, and 0.1M records.
USAGE
}

config_path="$SCRIPT_DIR/config.smoke.cloudlab"
run_id="$(date +%Y%m%d_%H%M%S_smoke_baselines)"
dry_run=0
only="all"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      config_path="${2:-}"
      shift 2
      ;;
    --run-id)
      run_id="${2:-}"
      shift 2
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    --only)
      only="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
esac
done

case "$only" in
  all|rubbledb|cassandra-depart) ;;
  *)
    echo "invalid --only value: $only" >&2
    usage >&2
    exit 2
    ;;
esac

repo_root="$(eval_repo_root "$SCRIPT_DIR")"
if [[ ! -f "$config_path" ]]; then
  echo "Config not found: $config_path" >&2
  exit 2
fi

# shellcheck disable=SC1090
source "$config_path"

export NOFDB_EVAL_REPO_ROOT="$repo_root"
export NOFDB_EVAL_EXPERIMENT_ID="04_overall_performance"
export NOFDB_EVAL_RUN_ID="$run_id"
export NOFDB_EVAL_TEST_DIR="$repo_root/test/evaluation/04_overall_performance"
export NOFDB_EVAL_DATA_DIR="$repo_root/data/evaluation/04_overall_performance"
export NOFDB_EVAL_PLOT_DIR="$repo_root/plot/evaluation/04_overall_performance"
export NOFDB_EVAL_RAW_DIR="$NOFDB_EVAL_DATA_DIR/raw/$run_id"
export NOFDB_EVAL_NORMALIZED_DIR="$NOFDB_EVAL_DATA_DIR/normalized/$run_id"
export NOFDB_EVAL_METRICS_DIR="$NOFDB_EVAL_DATA_DIR/metrics/$run_id"
export NOFDB_EVAL_FIGURE_DIR="$NOFDB_EVAL_PLOT_DIR/figures/$run_id"
export NOFDB_EVAL_TABLE_DIR="$NOFDB_EVAL_PLOT_DIR/tables/$run_id"

# shellcheck disable=SC1091
source "$repo_root/test/evaluation/common/cloudlab_common.sh"
# shellcheck disable=SC1091
source "$SCRIPT_DIR/stages/cassandra_depart_common.sh"

smoke_join_csv() {
  local IFS=,
  printf '%s\n' "$*"
}

smoke_q() {
  printf '%q' "$1"
}

smoke_root_ssh_bash() {
  local host="$1"
  shift
  cloudlab_ssh_root_bash "$host" "$@"
}

smoke_root_scp_from() {
  local host="$1"
  local remote_path="$2"
  local local_path="$3"
  cloudlab_scp_root_from "$host" "$remote_path" "$local_path"
}

smoke_parse_ycsb_metric() {
  local root="$1"
  local metric="$2"
  local file value
  while IFS= read -r file; do
    value="$(awk -F, -v key="$metric" 'index($0, key) {v=$3; gsub(/^[ \t]+|[ \t]+$/, "", v)} END {if (v != "") print v}' "$file")"
    if [[ -n "$value" ]]; then
      printf '%s\n' "$value"
      return 0
    fi
  done < <(find "$root" -type f \( -name 'ycsb.out' -o -name 'load.stdout.log' -o -name 'load.export.log' \) 2>/dev/null | sort)
  printf 'NA\n'
}

smoke_write_summary_line() {
  local summary_file="$1"
  local baseline="$2"
  local status="$3"
  local setup_seconds="$4"
  local load_wall_seconds="$5"
  local runtime_ms="$6"
  local throughput="$7"
  local path="$8"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$baseline" "$status" "$setup_seconds" "$load_wall_seconds" "$runtime_ms" "$throughput" "$path" >> "$summary_file"
}

smoke_require_group() {
  cloudlab_require_array NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES
  cloudlab_require_array NOFDB_EVAL_SMOKE_RUBBLE_SERVERS
  cloudlab_require_array NOFDB_EVAL_SMOKE_RUBBLE_SERVER_IPS
  cloudlab_require_array NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_SERVERS
  cloudlab_require_array NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_SERVER_IPS

  cloudlab_require_internal_test_ip "$NOFDB_EVAL_SMOKE_RUBBLE_CLIENT_IP" "RubbleDB client IP"
  local ip
  for ip in "${NOFDB_EVAL_SMOKE_RUBBLE_SERVER_IPS[@]}"; do
    cloudlab_require_internal_test_ip "$ip" "RubbleDB server IP"
  done
  for ip in "${NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_SERVER_IPS[@]}"; do
    cloudlab_require_internal_test_ip "$ip" "Cassandra/DEPART server IP"
  done
}

smoke_collect_rubbledb_server_logs() {
  local remote_stage="$1"
  local local_stage="$2"
  shift 2
  local -a servers=("$@")
  local idx=0
  local server remote_server_stage local_server_stage

  for server in "${servers[@]}"; do
    remote_server_stage="$remote_stage/server_${idx}"
    local_server_stage="$local_stage/server_${idx}"
    smoke_root_ssh_bash "$server" "
set -euo pipefail
dst=$(smoke_q "$remote_server_stage")
mkdir -p \"\$dst\"
for src in /root/rubbledb-nofdb/rocksdb/rubble /mnt/data/rocksdb/rubble; do
  [[ -d \"\$src\" ]] || continue
  cp -f \"\$src\"/rubble_build.log \"\$src\"/nvmeof.log \"\$src\"/pids.out \"\$src\"/top.out \"\$src\"/nethogs.out \"\$dst\"/ 2>/dev/null || true
  cp -f \"\$src\"/shard-*.out \"\$src\"/LOG-shard-* \"\$src\"/dstat-* \"\$src\"/iostat-* \"\$dst\"/ 2>/dev/null || true
done
    " || true
    if smoke_root_ssh_bash "$server" "[[ -d $(smoke_q "$remote_server_stage") ]]"; then
      smoke_root_scp_from "$server" "$remote_server_stage/" "$local_server_stage" || true
    fi
    idx=$((idx + 1))
  done
}

smoke_cleanup_rubbledb_processes() {
  local client="$1"
  shift
  local -a servers=("$@")

  smoke_root_ssh_bash "$client" "
set +e
sudo killall java timeout >/dev/null 2>&1 || true
pkill -f '[b]ash eval.sh' >/dev/null 2>&1 || true
pkill -f '[y]csb.sh' >/dev/null 2>&1 || true
" || true

  local server
  for server in "${servers[@]}"; do
    smoke_root_ssh_bash "$server" "
set +e
sudo killall db_node dstat iostat perf top python3 nethogs >/dev/null 2>&1 || true
sudo pkill -f '[s]erver_start_monitor' >/dev/null 2>&1 || true
sudo pkill -f '[s]erver_kill_monitor' >/dev/null 2>&1 || true
" || true
  done
}

run_rubbledb_smoke() {
  local stage="rubbledb_smoke"
  local local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  local summary_file="$local_stage/summary.tsv"
  mkdir -p "$local_stage"
  : > "$summary_file"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"

  local client="$NOFDB_EVAL_SMOKE_RUBBLE_CLIENT"
  local client_ip="$NOFDB_EVAL_SMOKE_RUBBLE_CLIENT_IP"
  local -a servers=("${NOFDB_EVAL_SMOKE_RUBBLE_SERVERS[@]}")
  local -a server_ips=("${NOFDB_EVAL_SMOKE_RUBBLE_SERVER_IPS[@]}")
  local server_ips_csv
  server_ips_csv="$(smoke_join_csv "${server_ips[@]}")"
  local rf="${NOFDB_EVAL_SMOKE_RUBBLE_RF:-3}"
  local shard_num="${NOFDB_EVAL_SMOKE_RUBBLE_SHARD_NUM:-3}"
  local workload="${NOFDB_EVAL_SMOKE_RUBBLE_WORKLOAD:-a}"
  local mode="${NOFDB_EVAL_SMOKE_RUBBLE_MODE:-rubble}"
  local threads="${NOFDB_EVAL_SMOKE_THREADS:-1}"
  local rate="${NOFDB_EVAL_SMOKE_RUBBLE_TARGET_RATE:-1000000}"
  local record_count="${NOFDB_EVAL_SMOKE_RECORD_COUNT:-100000}"
  local operation_count="${NOFDB_EVAL_SMOKE_OPERATION_COUNT:-100000}"
  local sst_partition_budget_gib="${NOFDB_EVAL_SMOKE_RUBBLE_SST_PARTITION_BUDGET_GIB:-300}"
  local sst_pool_size="${NOFDB_EVAL_SMOKE_RUBBLE_SST_POOL_SIZE:-4000}"
  local sst_padding_bytes="${NOFDB_EVAL_SMOKE_RUBBLE_SST_SLOT_PADDING_BYTES:-5242880}"
  local target_file_size_base="${NOFDB_EVAL_SMOKE_RUBBLE_TARGET_FILE_SIZE_BASE:-67108864}"
  local max_num_mems_in_flush="${NOFDB_EVAL_SMOKE_RUBBLE_MAX_NUM_MEMS_IN_FLUSH:-1}"
  local rubble_ssh_opts="${NOFDB_EVAL_SMOKE_RUBBLE_SSH_OPTS:--o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=30 -o ServerAliveCountMax=6 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR}"
  local suffix="smoke-load-${record_count}-t${threads}"
  local data_device data_devices_csv
  data_device="$(cloudlab_data_device_for_host "${servers[0]}")"
  data_devices_csv="$(
    for host in "${servers[@]}"; do
      cloudlab_data_device_for_host "$host"
    done | paste -sd, -
  )"

  cloudlab_log "RubbleDB smoke client=$client($client_ip) servers=${servers[*]} server_ips=$server_ips_csv"
  for host in "$client" "${servers[@]}"; do
    cloudlab_ssh_bash "$host" "echo rubbledb-smoke-preflight"
  done

  local setup_start setup_end setup_seconds setup_rc
  setup_seconds=0
  if [[ "${NOFDB_EVAL_SMOKE_RUBBLE_SKIP_SETUP:-0}" == "1" ]]; then
    printf 'RubbleDB setup skipped by NOFDB_EVAL_SMOKE_RUBBLE_SKIP_SETUP=1\n' > "$local_stage/setup.local.log"
  else
    setup_start="$(date +%s)"
    set +e
    (
      cd "$repo_root/deps/rubbledb-nofdb/rocksdb/rubble"
      env \
        RUBBLE_REPO_ROOT="$repo_root/deps/rubbledb-nofdb" \
        RUBBLE_REMOTE_SOURCE_ROOT="${NOFDB_EVAL_SMOKE_RUBBLE_REMOTE_SOURCE_ROOT:-/root/rubbledb-nofdb}" \
        RUBBLE_START_FROM_STEP="${NOFDB_EVAL_SMOKE_RUBBLE_START_FROM_STEP:-1}" \
        RUBBLE_SKIP_INSTALL_DRIVER="${NOFDB_EVAL_SMOKE_RUBBLE_SKIP_INSTALL_DRIVER:-1}" \
        RUBBLE_SKIP_MISC="${NOFDB_EVAL_SMOKE_RUBBLE_SKIP_MISC:-1}" \
        RUBBLE_SKIP_SOURCE_SYNC="${NOFDB_EVAL_SMOKE_RUBBLE_SKIP_SOURCE_SYNC:-0}" \
        RUBBLE_CLIENT_IP="$client_ip" \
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
        bash setup.sh "$NOFDB_EVAL_USER" "${NOFDB_EVAL_SMOKE_RUBBLE_IS_MLNX:-0}" "$shard_num" "$client" "${servers[@]}"
    ) > "$local_stage/setup.local.log" 2>&1
    setup_rc=$?
    set -e
    setup_end="$(date +%s)"
    setup_seconds=$((setup_end - setup_start))
    if [[ "$setup_rc" -ne 0 ]]; then
      smoke_collect_rubbledb_server_logs "$remote_stage" "$local_stage" "${servers[@]}"
      smoke_write_summary_line "$summary_file" rubbledb "setup_failed:$setup_rc" "$setup_seconds" NA NA NA "$local_stage"
      return "$setup_rc"
    fi
  fi

  local server verify_rc=0
  if [[ "${NOFDB_EVAL_SMOKE_RUBBLE_SKIP_VERIFY:-0}" == "1" ]]; then
    verify_rc=0
  else
    for server in "${servers[@]}"; do
      if ! smoke_root_ssh_bash "$server" "
set -euo pipefail
[[ -x /mnt/data/rocksdb/rubble/db_node ]] || { echo 'missing RubbleDB db_node under /mnt/data/rocksdb/rubble' >&2; exit 28; }
"; then
        verify_rc=1
      fi
    done
  fi
  if [[ "$verify_rc" -ne 0 ]]; then
    smoke_collect_rubbledb_server_logs "$remote_stage" "$local_stage" "${servers[@]}"
    smoke_write_summary_line "$summary_file" rubbledb "setup_verify_failed" "$setup_seconds" NA NA NA "$local_stage"
    return 28
  fi

  local build_timeout="${NOFDB_EVAL_SMOKE_RUBBLE_BUILD_TIMEOUT_SECONDS:-900}"
  if [[ "${NOFDB_EVAL_SMOKE_RUBBLE_SKIP_YCSB_BUILD_WAIT:-0}" != "1" ]] && ! smoke_root_ssh_bash "$client" "
set -euo pipefail
deadline=\$((SECONDS + $(smoke_q "$build_timeout")))
while pgrep -f '(^|[ /])mvn([ ]|$)|(^|[ /])bash build[.]sh([ ]|$)' >/dev/null 2>&1; do
  if [[ \"\$SECONDS\" -ge \"\$deadline\" ]]; then
    echo 'RubbleDB YCSB build timed out' >&2
    exit 30
  fi
  sleep 5
done
[[ -x /root/YCSB/bin/ycsb.sh ]] || { echo 'missing /root/YCSB/bin/ycsb.sh' >&2; exit 31; }
"; then
    smoke_write_summary_line "$summary_file" rubbledb "ycsb_build_failed" "$setup_seconds" NA NA NA "$local_stage"
    return 31
  fi

  local load_start load_end load_seconds eval_rc
  load_start="$(date +%s)"
  set +e
  smoke_root_ssh_bash "$client" "
set -euo pipefail
remote_stage=$(smoke_q "$remote_stage")
rm -rf $(smoke_q "/users/${NOFDB_EVAL_USER}/outputs")
mkdir -p \"\$remote_stage\"
cd /root/YCSB
export RUBBLE_CLIENT_IP=$(smoke_q "$client_ip")
export RUBBLE_NODE_IPS=$(smoke_q "$server_ips_csv")
export RUBBLE_RF=$(smoke_q "$rf")
export RUBBLE_REPLICATOR_ADDR=$(smoke_q "${client_ip}:50040")
export RUBBLE_YCSB_RECORD_COUNT=$(smoke_q "$record_count")
export RUBBLE_YCSB_OPERATION_COUNT=$(smoke_q "$operation_count")
export RUBBLE_TARGET_FILE_SIZE_BASE=$(smoke_q "$target_file_size_base")
export RUBBLE_MAX_NUM_MEMS_IN_FLUSH=$(smoke_q "$max_num_mems_in_flush")
export RUBBLE_SST_POOL_SIZE=$(smoke_q "$sst_pool_size")
export RUBBLE_SST_SLOT_PADDING_BYTES=$(smoke_q "$sst_padding_bytes")
export RUBBLE_SSH_OPTS=$(smoke_q "$rubble_ssh_opts")
export RUBBLE_SKIP_LEGACY_POSTPROCESS=$(smoke_q "${NOFDB_EVAL_SMOKE_RUBBLE_SKIP_LEGACY_POSTPROCESS:-1}")
/usr/bin/time -p -o \"\$remote_stage/eval.time\" \
  bash eval.sh load $(smoke_q "$workload") $(smoke_q "$rate") $(smoke_q "$suffix") $(smoke_q "$threads") $(smoke_q "$mode") $(smoke_q "$shard_num") $(smoke_q "$rf") $(smoke_q "$NOFDB_EVAL_USER") \
  > \"\$remote_stage/eval.stdout.log\" 2> \"\$remote_stage/eval.stderr.log\"
cp -f ycsb.out replicator.out \"\$remote_stage\"/ 2>/dev/null || true
"
  eval_rc=$?
  set -e
  load_end="$(date +%s)"
  load_seconds=$((load_end - load_start))

  if smoke_root_ssh_bash "$client" "[[ -d $(smoke_q "$remote_stage") ]]"; then
    smoke_root_scp_from "$client" "$remote_stage/" "$local_stage/client_stage" || true
  fi
  smoke_collect_rubbledb_server_logs "$remote_stage" "$local_stage" "${servers[@]}"
  if [[ "${NOFDB_EVAL_SMOKE_RUBBLE_COLLECT_CLIENT_OUTPUTS:-0}" == "1" ]] && cloudlab_ssh_bash "$client" "[[ -d $(smoke_q "/users/${NOFDB_EVAL_USER}/outputs") ]]"; then
    cloudlab_scp_from "$client" "/users/${NOFDB_EVAL_USER}/outputs/" "$local_stage/client_outputs" || true
  fi
  smoke_cleanup_rubbledb_processes "$client" "${servers[@]}"

  local runtime_ms throughput status
  runtime_ms="$(smoke_parse_ycsb_metric "$local_stage" "RunTime(ms)")"
  throughput="$(smoke_parse_ycsb_metric "$local_stage" "Throughput(ops/sec)")"
  status="ok"
  if [[ "$eval_rc" -ne 0 ]]; then
    if [[ "$runtime_ms" != "NA" && "$throughput" != "NA" ]]; then
      status="ok_ycsb_metrics_eval_rc:$eval_rc"
      eval_rc=0
    else
      status="load_failed:$eval_rc"
    fi
  fi
  smoke_write_summary_line "$summary_file" rubbledb "$status" "$setup_seconds" "$load_seconds" "$runtime_ms" "$throughput" "$local_stage"
  return "$eval_rc"
}

run_cassandra_depart_one() {
  local baseline="$1"
  local group_stage="$NOFDB_EVAL_RAW_DIR/cassandra_depart_smoke_group"
  local summary_file="$group_stage/summary.tsv"
  mkdir -p "$group_stage"

  local start end seconds rc status runtime_ms throughput local_stage
  start="$(date +%s)"
  set +e
  ( set -euo pipefail; cloudlab_run_cassandra_depart_baseline "$baseline" )
  rc=$?
  set -e
  end="$(date +%s)"
  seconds=$((end - start))

  if [[ "$rc" -ne 0 ]]; then
    set +e
    cassandra_depart_kill_cluster "$baseline"
    cassandra_depart_collect_outputs "${baseline}_baseline" full
    set -e
  fi

  local_stage="$NOFDB_EVAL_RAW_DIR/${baseline}_baseline"
  runtime_ms="$(smoke_parse_ycsb_metric "$local_stage" "RunTime(ms)")"
  throughput="$(smoke_parse_ycsb_metric "$local_stage" "Throughput(ops/sec)")"
  status="ok"
  if [[ "$rc" -ne 0 ]]; then
    status="failed:$rc"
  fi
  smoke_write_summary_line "$summary_file" "$baseline" "$status" NA "$seconds" "$runtime_ms" "$throughput" "$local_stage"
  return "$rc"
}

run_cassandra_depart_smoke() {
  local group_stage="$NOFDB_EVAL_RAW_DIR/cassandra_depart_smoke_group"
  mkdir -p "$group_stage"
  : > "$group_stage/summary.tsv"

  NOFDB_EVAL_CLIENT="$NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_CLIENT"
  NOFDB_EVAL_SERVERS=("${NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_SERVERS[@]}")
  NOFDB_EVAL_SERVER_IPS=("${NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_SERVER_IPS[@]}")

  cloudlab_log "Cassandra/DEPART smoke client=$NOFDB_EVAL_CLIENT servers=${NOFDB_EVAL_SERVERS[*]} server_ips=${NOFDB_EVAL_SERVER_IPS[*]}"
  local host
  for host in "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}"; do
    cloudlab_ssh_bash "$host" "echo cassandra-depart-smoke-preflight"
  done

  local rc=0
  run_cassandra_depart_one cassandra || rc=1
  run_cassandra_depart_one depart || rc=1
  return "$rc"
}

smoke_require_group

echo "Experiment: $NOFDB_EVAL_EXPERIMENT_ID"
echo "Smoke Run ID: $NOFDB_EVAL_RUN_ID"
echo "Config: $config_path"
echo "Raw dir: $NOFDB_EVAL_RAW_DIR"
echo "Only: $only"
echo "RubbleDB group: $NOFDB_EVAL_SMOKE_RUBBLE_CLIENT -> ${NOFDB_EVAL_SMOKE_RUBBLE_SERVERS[*]}"
echo "Cassandra/DEPART group: $NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_CLIENT -> ${NOFDB_EVAL_SMOKE_CASSANDRA_DEPART_SERVERS[*]}"

if [[ "$dry_run" -eq 1 ]]; then
  exit 0
fi

if [[ "${NOFDB_EVAL_SKIP_GLOBAL_POLICY_CHECK:-0}" != "1" ]]; then
  global_policy_check="$repo_root/setup/evaluation/check_global_policy.sh"
  if [[ -x "$global_policy_check" ]]; then
    "$global_policy_check"
  fi
fi

mkdir -p "$NOFDB_EVAL_RAW_DIR" "$NOFDB_EVAL_NORMALIZED_DIR" "$NOFDB_EVAL_METRICS_DIR" \
         "$NOFDB_EVAL_FIGURE_DIR" "$NOFDB_EVAL_TABLE_DIR"

rc=0
case "$only" in
  all)
    run_rubbledb_smoke > "$NOFDB_EVAL_RAW_DIR/rubbledb_smoke.local.log" 2>&1 &
    rubble_pid=$!
    run_cassandra_depart_smoke > "$NOFDB_EVAL_RAW_DIR/cassandra_depart_smoke.local.log" 2>&1 &
    cassandra_depart_pid=$!
    if ! wait "$rubble_pid"; then
      rc=1
    fi
    if ! wait "$cassandra_depart_pid"; then
      rc=1
    fi
    ;;
  rubbledb)
    if ! run_rubbledb_smoke > "$NOFDB_EVAL_RAW_DIR/rubbledb_smoke.local.log" 2>&1; then
      rc=1
    fi
    ;;
  cassandra-depart)
    if ! run_cassandra_depart_smoke > "$NOFDB_EVAL_RAW_DIR/cassandra_depart_smoke.local.log" 2>&1; then
      rc=1
    fi
    ;;
esac

summary="$NOFDB_EVAL_RAW_DIR/smoke_summary.tsv"
printf 'baseline\tstatus\tsetup_seconds\tload_wall_seconds\tycsb_runtime_ms\tthroughput_ops_per_sec\tlocal_path\n' > "$summary"
for partial in "$NOFDB_EVAL_RAW_DIR/rubbledb_smoke/summary.tsv" "$NOFDB_EVAL_RAW_DIR/cassandra_depart_smoke_group/summary.tsv"; do
  if [[ -f "$partial" ]]; then
    cat "$partial" >> "$summary"
  fi
done

cat "$summary"
exit "$rc"

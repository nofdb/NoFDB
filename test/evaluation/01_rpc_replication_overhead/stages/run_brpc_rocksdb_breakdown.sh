#!/usr/bin/env bash

if [[ "${NOFDB_EVAL_RUN_BRPC_ROCKSDB_BASELINE:-0}" != "1" ]]; then
  cloudlab_log "skip bRPC+RocksDB baseline; enable with NOFDB_EVAL_RUN_BRPC_ROCKSDB_BASELINE=1"
  return 0
fi

cloudlab_require_core_config
cloudlab_prepare_stage "brpc_rocksdb_baseline"

brpc_stage_remote="$(cloudlab_remote_stage_dir "brpc_rocksdb_baseline")"
brpc_local_raw="$NOFDB_EVAL_RAW_DIR/brpc_rocksdb_baseline"
mkdir -p "$brpc_local_raw"

brpc_port="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_PORT 50051)"
brpc_rf="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RF 3)"
brpc_threads="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_THREADS 1)"
brpc_record_count="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RECORD_COUNT 10000)"
brpc_operation_count="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_OPERATION_COUNT 10000)"
brpc_record_count_per_thread="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RECORD_COUNT_PER_THREAD "")"
brpc_operation_count_per_thread="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_OPERATION_COUNT_PER_THREAD "")"
brpc_field_count="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_FIELD_COUNT 1)"
brpc_field_length="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_FIELD_LENGTH 1000)"
brpc_use_rdma="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_USE_RDMA 1)"
brpc_wal_enabled="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_WAL_ENABLED 1)"
brpc_sync_before_reply="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SYNC_BEFORE_REPLY 1)"
brpc_latency_breakdown="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_LATENCY_BREAKDOWN 1)"
brpc_sample_start="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BREAKDOWN_SAMPLE_START_OP 1)"
brpc_sample_limit="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BREAKDOWN_SAMPLE_LIMIT 2000)"
brpc_rdma_pool_initial_mb="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RDMA_POOL_INITIAL_MB 32)"
brpc_rdma_pool_increase_mb="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RDMA_POOL_INCREASE_MB 32)"
brpc_rdma_pool_max_regions="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RDMA_POOL_MAX_REGIONS 1)"
brpc_rdma_prepared_qp_cnt="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RDMA_PREPARED_QP_CNT 8)"
brpc_prlimit_memlock="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_PRLIMIT_MEMLOCK 1)"
brpc_stderr_line_limit="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_STDERR_LINE_LIMIT 20000)"
brpc_db_root="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_DB_ROOT "${NOFDB_EVAL_DATA_ROOT%/}/01_rpc_replication_overhead/brpc_rocksdb")"
brpc_build_dir="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BUILD_DIR "${NOFDB_EVAL_REMOTE_REPO}/build/deps/brpc-rocksdb-server")"
brpc_workload="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_WORKLOAD random_read)"
brpc_thread_values=()
if declare -p NOFDB_EVAL_BRPC_ROCKSDB_THREAD_SWEEP >/dev/null 2>&1; then
  eval 'brpc_thread_values=("${NOFDB_EVAL_BRPC_ROCKSDB_THREAD_SWEEP[@]}")'
else
  brpc_thread_values=("$brpc_threads")
fi
brpc_use_rdma_text=false
if cloudlab_bool_enabled "$brpc_use_rdma"; then
  brpc_use_rdma_text=true
fi

brpc_collect_stage_outputs_light() {
  local stage="brpc_rocksdb_baseline"
  local remote_stage local_stage host file_list_command
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"

  file_list_command="find . -type f \\( -name 'round.env' -o -name 'harness.env' -o -name '*.export.log' -o -name '*.rc' -o -name '*.command.txt' -o -name '*.workload' -o -name '*.meta' -o -path '*/breakdown/*.tsv' \\) -print0"

  for host in $(cloudlab_all_hosts); do
    if ! cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$remote_stage") ]]"; then
      continue
    fi
    cloudlab_tar_remote_selection_to_local "$host" "$remote_stage" "$local_stage/$host" ":" "$file_list_command"
  done
}

brpc_resolve_sample_start_op() {
  local configured="$1"
  local sample_limit="$2"
  local total_ops="$3"

  case "${configured,,}" in
    tail|end|late_window|late-window)
      [[ "$sample_limit" =~ ^[0-9]+$ ]] || cloudlab_fail "invalid bRPC+RocksDB sample limit: $sample_limit"
      [[ "$total_ops" =~ ^[0-9]+$ ]] || cloudlab_fail "invalid bRPC+RocksDB total ops: $total_ops"
      if [[ "$total_ops" -le "$sample_limit" ]]; then
        printf '1\n'
      else
        printf '%s\n' "$((total_ops - sample_limit + 1))"
      fi
      ;;
    *)
      printf '%s\n' "$configured"
      ;;
  esac
}

if [[ "$brpc_rf" -ne "${#NOFDB_EVAL_SERVERS[@]}" ]]; then
  cloudlab_fail "bRPC+RocksDB RF=$brpc_rf must match server count ${#NOFDB_EVAL_SERVERS[@]} for experiment 01"
fi

server_addresses=()
for ip in "${NOFDB_EVAL_SERVER_IPS[@]}"; do
  cloudlab_require_internal_test_ip "$ip" "bRPC+RocksDB server IP"
  server_addresses+=("${ip}:${brpc_port}")
done
server_csv="$(IFS=,; printf '%s' "${server_addresses[*]}")"

cloudlab_log "bRPC+RocksDB build server and YCSB backend"
cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
repo=$(cloudlab_q "$NOFDB_EVAL_REMOTE_REPO")
deps_prefix=$(cloudlab_q "${NOFDB_EVAL_DEPS_PREFIX:-}")
brpc_prefix=$(cloudlab_q "${NOFDB_EVAL_BRPC_PREFIX:-}")
rocksdb_prefix=$(cloudlab_q "${NOFDB_EVAL_ROCKSDB_PREFIX:-}")
server_build=$(cloudlab_q "$brpc_build_dir")
ycsb_build=$(cloudlab_q "$NOFDB_EVAL_REMOTE_YCSB_BUILD_DIR")
use_rdma=$(cloudlab_q "$brpc_use_rdma_text")
rm -rf "\$server_build" "\$ycsb_build"
mkdir -p \"\$server_build\" \"\$ycsb_build\"
cmake -S \"\$repo/deps/ycsb-nofdb/baseline_brpc/brpc_rocksdb\" -B \"\$server_build\" \
  -DNOFDB_DEPS_PREFIX=\"\$deps_prefix\" \
  -DNOFDB_BRPC_PREFIX=\"\$brpc_prefix\" \
  -DNOFDB_ROCKSDB_PREFIX=\"\$rocksdb_prefix\" \
  -DCMAKE_BUILD_TYPE=Release
cmake --build \"\$server_build\" --target rocksdb_server_brpc -j\$(nproc)
if ! grep -a -q 'ptp_realtime:brpc_rocksdb_server' \"\$server_build/rocksdb_server_brpc\"; then
  echo \"FATAL: bRPC/RocksDB server binary lacks ptp_realtime server trace domain\" >&2
  exit 91
fi
if [[ \"\$use_rdma\" == \"true\" ]] && ! grep -q 'BRPC_WITH_RDMA' \"\$server_build/CMakeFiles/rocksdb_server_brpc.dir/flags.make\"; then
  echo \"FATAL: bRPC/RocksDB RDMA server build lacks BRPC_WITH_RDMA\" >&2
  exit 92
fi
cmake -S \"\$repo/deps/ycsb-nofdb\" -B \"\$ycsb_build\" \
  -DNOFDB_ROOT=\"\$repo\" \
  -DNOFDB_DEPS_PREFIX=\"\$brpc_prefix\" \
  -DYCSB_BRPC_ROCKSDB_BASELINE=ON \
  -DYCSB_NOFDB_BACKEND=OFF \
  -DYCSB_NOFDB_LEGACY_BACKEND=OFF \
  -DYCSB_USE_GLOG=OFF \
  -DCMAKE_PREFIX_PATH=\"\$deps_prefix;\$brpc_prefix;\$rocksdb_prefix\" \
  -DCMAKE_BUILD_TYPE=Release
cmake --build \"\$ycsb_build\" --target ycsb -j\$(nproc)
"

cloudlab_log "bRPC+RocksDB distribute server runtime"
idx=0
for server in "${NOFDB_EVAL_SERVERS[@]}"; do
  server_tool_dir="$brpc_stage_remote/tools"
  server_binary="$server_tool_dir/rocksdb_server_brpc"
  server_lib_dir="$server_tool_dir/lib"
  cloudlab_ssh_bash "$server" "
set -euo pipefail
server_binary=$(cloudlab_q "$server_binary")
mapfile -t stale_pids < <(pgrep -f '[r]ocksdb_server_brpc' || true)
for stale_pid in \"\${stale_pids[@]}\"; do
  [[ \"\$stale_pid\" == \"\$\$\" || \"\$stale_pid\" == \"\$PPID\" ]] && continue
  sudo -n kill \"\$stale_pid\" >/dev/null 2>&1 || kill \"\$stale_pid\" >/dev/null 2>&1 || true
done
sleep 0.5
mapfile -t stale_pids < <(pgrep -f '[r]ocksdb_server_brpc' || true)
for stale_pid in \"\${stale_pids[@]}\"; do
  [[ \"\$stale_pid\" == \"\$\$\" || \"\$stale_pid\" == \"\$PPID\" ]] && continue
  sudo -n kill -KILL \"\$stale_pid\" >/dev/null 2>&1 || kill -KILL \"\$stale_pid\" >/dev/null 2>&1 || true
done
"
  cloudlab_scp_to "$server" "$brpc_build_dir/rocksdb_server_brpc" "$server_binary"
  cloudlab_scp_to "$server" "$NOFDB_EVAL_ROCKSDB_PREFIX/lib/librocksdb.so.7.0.1" "$server_lib_dir/librocksdb.so.7"
  idx=$((idx + 1))
done

brpc_stage_rc=0
for brpc_threads in "${brpc_thread_values[@]}"; do
  [[ "$brpc_threads" =~ ^[0-9]+$ ]] || cloudlab_fail "invalid bRPC+RocksDB thread count: $brpc_threads"
  if [[ -n "$brpc_record_count_per_thread" ]]; then
    brpc_record_count=$((brpc_threads * brpc_record_count_per_thread))
  fi
  if [[ -n "$brpc_operation_count_per_thread" ]]; then
    brpc_operation_count=$((brpc_threads * brpc_operation_count_per_thread))
  fi
  brpc_round_sample_start="$(
    brpc_resolve_sample_start_op "$brpc_sample_start" "$brpc_sample_limit" "$brpc_record_count"
  )"
  brpc_round="brpc_rocksdb_threads-${brpc_threads}"
  brpc_round_remote="$brpc_stage_remote/$brpc_round"

  cloudlab_log "bRPC+RocksDB start RF=$brpc_rf servers threads=$brpc_threads records=$brpc_record_count operations=$brpc_operation_count"
  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_addr="${server_addresses[$idx]}"
    server_round="$brpc_round_remote/server_${idx}"
    server_tool_dir="$brpc_stage_remote/tools"
    server_binary="$server_tool_dir/rocksdb_server_brpc"
    server_lib_dir="$server_tool_dir/lib"
    db_path="${brpc_db_root%/}/threads_${brpc_threads}/server_${idx}"
    node_id="server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_round=$(cloudlab_q "$server_round")
server_binary=$(cloudlab_q "$server_binary")
server_lib_dir=$(cloudlab_q "$server_lib_dir")
db_path=$(cloudlab_q "$db_path")
mapfile -t stale_pids < <(pgrep -f '[r]ocksdb_server_brpc' || true)
for stale_pid in \"\${stale_pids[@]}\"; do
  [[ \"\$stale_pid\" == \"\$\$\" || \"\$stale_pid\" == \"\$PPID\" ]] && continue
  sudo -n kill \"\$stale_pid\" >/dev/null 2>&1 || kill \"\$stale_pid\" >/dev/null 2>&1 || true
done
sleep 0.5
mapfile -t stale_pids < <(pgrep -f '[r]ocksdb_server_brpc' || true)
for stale_pid in \"\${stale_pids[@]}\"; do
  [[ \"\$stale_pid\" == \"\$\$\" || \"\$stale_pid\" == \"\$PPID\" ]] && continue
  sudo -n kill -KILL \"\$stale_pid\" >/dev/null 2>&1 || kill -KILL \"\$stale_pid\" >/dev/null 2>&1 || true
done
rm -rf \"\$server_round\"
mkdir -p \"\$server_round\"
chmod +x \"\$server_binary\"
rm -rf \"\$db_path\"
mkdir -p \"\$db_path\"
launcher=()
if [[ $(cloudlab_q "$brpc_prlimit_memlock") == "1" ]]; then
  launcher=(sudo -n prlimit --memlock=unlimited:unlimited -- sudo -u \"\$(id -un)\")
fi
nohup \"\${launcher[@]}\" env LD_LIBRARY_PATH=\"\$server_lib_dir:\${LD_LIBRARY_PATH:-}\" \"\$server_binary\" \
  --server_address=$(cloudlab_q "$server_addr") \
  --is_single=false \
  --db_path=\"\$db_path\" \
  --use_rdma=$(cloudlab_q "$brpc_use_rdma_text") \
  --rdma_device=$(cloudlab_q "$NOFDB_EVAL_MLX_DEVICE") \
  --wal_enabled=$(cloudlab_q "$brpc_wal_enabled") \
  --sync_before_reply=$(cloudlab_q "$brpc_sync_before_reply") \
  --latency_breakdown=$(cloudlab_q "$brpc_latency_breakdown") \
  --node_id=$(cloudlab_q "$node_id") \
  --rdma_memory_pool_initial_size_mb=$(cloudlab_q "$brpc_rdma_pool_initial_mb") \
  --rdma_memory_pool_increase_size_mb=$(cloudlab_q "$brpc_rdma_pool_increase_mb") \
  --rdma_memory_pool_max_regions=$(cloudlab_q "$brpc_rdma_pool_max_regions") \
  --rdma_prepared_qp_cnt=$(cloudlab_q "$brpc_rdma_prepared_qp_cnt") \
  < /dev/null \
  > \"\$server_round/server.stdout.log\" 2> \"\$server_round/server.stderr.log\" &
echo \$! > \"\$server_round/server.pid\"
server_pid=\$(cat \"\$server_round/server.pid\")
server_host=$(cloudlab_q "${server_addr%:*}")
server_port=$(cloudlab_q "${server_addr##*:}")
listen_ok=0
for _ in {1..50}; do
  if ! ps -p \"\$server_pid\" >/dev/null 2>&1; then
    {
      echo \"bRPC+RocksDB server process exited before listening: pid=\$server_pid endpoint=\$server_host:\$server_port\"
      tail -n 80 \"\$server_round/server.stderr.log\" 2>/dev/null || true
    } >&2
    exit 75
  fi
  if ss -ltn \"sport = :\$server_port\" 2>/dev/null | awk -v endpoint=\"\$server_host:\$server_port\" '\$0 ~ endpoint { found = 1 } END { exit found ? 0 : 1 }'; then
    printf 'listen_ok=1\\n' > \"\$server_round/listen.meta\"
    listen_ok=1
    break
  fi
  if grep -qE 'Fail to listen|FATAL: RunServer' \"\$server_round/server.stderr.log\" 2>/dev/null; then
    {
      echo \"bRPC+RocksDB server failed to listen: \$server_host:\$server_port\"
      tail -n 80 \"\$server_round/server.stderr.log\" 2>/dev/null || true
    } >&2
    exit 75
  fi
  sleep 0.2
done
if [[ \"\$listen_ok\" != 1 ]]; then
{
  echo \"bRPC+RocksDB server did not listen in time: \$server_host:\$server_port\"
  tail -n 80 \"\$server_round/server.stderr.log\" 2>/dev/null || true
} >&2
exit 75
fi
"
    idx=$((idx + 1))
  done

  sleep 3

  client_round="$brpc_round_remote/client"
  cloudlab_log "bRPC+RocksDB run YCSB load threads=$brpc_threads"
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
client_round=$(cloudlab_q "$client_round")
rm -rf \"\$client_round\"
mkdir -p \"\$client_round/breakdown\"
workload_file=\"\$client_round/workload_${brpc_workload}.spec\"
cat > \"\$workload_file\" <<'EOF_WORKLOAD'
recordcount=$(cloudlab_q "$brpc_record_count")
operationcount=$(cloudlab_q "$brpc_operation_count")
readproportion=0
updateproportion=1
insertproportion=0
requestdistribution=uniform
brpc_rocksdb_rf=$(cloudlab_q "$brpc_rf")
brpc_rocksdb_latency_breakdown=$(cloudlab_q "$brpc_latency_breakdown")
brpc_rocksdb_breakdown_dir=$client_round/breakdown
brpc_rocksdb_sample_start_op=$(cloudlab_q "$brpc_round_sample_start")
brpc_rocksdb_sample_limit=$(cloudlab_q "$brpc_sample_limit")
brpc_rocksdb_rdma_pool_initial_mb=$(cloudlab_q "$brpc_rdma_pool_initial_mb")
brpc_rocksdb_rdma_pool_increase_mb=$(cloudlab_q "$brpc_rdma_pool_increase_mb")
brpc_rocksdb_rdma_pool_max_regions=$(cloudlab_q "$brpc_rdma_pool_max_regions")
brpc_rocksdb_rdma_prepared_qp_cnt=$(cloudlab_q "$brpc_rdma_prepared_qp_cnt")
EOF_WORKLOAD
export NOFDB_EVAL_BRPC_ROCKSDB_LATENCY_BREAKDOWN=$(cloudlab_q "$brpc_latency_breakdown")
export NOFDB_BRPC_ROCKSDB_BREAKDOWN_DIR=\"\$client_round/breakdown\"
export NOFDB_BRPC_ROCKSDB_RUN_ID=$(cloudlab_q "$NOFDB_EVAL_RUN_ID")
export NOFDB_BRPC_ROCKSDB_SAMPLE_START_OP=$(cloudlab_q "$brpc_round_sample_start")
export NOFDB_BRPC_ROCKSDB_SAMPLE_LIMIT=$(cloudlab_q "$brpc_sample_limit")
cmd=(
  $(cloudlab_q "$NOFDB_EVAL_REMOTE_YCSB_BUILD_DIR/ycsb")
  -db brpc_rocksdb
  -P \"\$workload_file\"
  -threads $(cloudlab_q "$brpc_threads")
  -server $(cloudlab_q "$server_csv")
  -use_rdma $(cloudlab_q "$brpc_use_rdma_text")
  -rdma_device $(cloudlab_q "$NOFDB_EVAL_MLX_DEVICE")
  -fieldcount $(cloudlab_q "$brpc_field_count")
  -fieldlength $(cloudlab_q "$brpc_field_length")
  -recordcount $(cloudlab_q "$brpc_record_count")
  -operationcount $(cloudlab_q "$brpc_operation_count")
  -load_only true
  -phase_pause_seconds 0
  -exportfile \"\$client_round/load.export.log\"
)
if [[ $(cloudlab_q "$brpc_prlimit_memlock") == "1" ]]; then
  cmd=(
    sudo -n prlimit --memlock=unlimited:unlimited -- sudo -u \"\$(id -un)\" env
    NOFDB_EVAL_BRPC_ROCKSDB_LATENCY_BREAKDOWN=\"\$NOFDB_EVAL_BRPC_ROCKSDB_LATENCY_BREAKDOWN\"
    NOFDB_BRPC_ROCKSDB_BREAKDOWN_DIR=\"\$NOFDB_BRPC_ROCKSDB_BREAKDOWN_DIR\"
    NOFDB_BRPC_ROCKSDB_RUN_ID=\"\$NOFDB_BRPC_ROCKSDB_RUN_ID\"
    NOFDB_BRPC_ROCKSDB_SAMPLE_START_OP=\"\$NOFDB_BRPC_ROCKSDB_SAMPLE_START_OP\"
    NOFDB_BRPC_ROCKSDB_SAMPLE_LIMIT=\"\$NOFDB_BRPC_ROCKSDB_SAMPLE_LIMIT\"
    \"\${cmd[@]}\"
  )
fi
printf '%q ' \"\${cmd[@]}\" > \"\$client_round/load.command.txt\"
printf '\\n' >> \"\$client_round/load.command.txt\"
set +e
\"\${cmd[@]}\" > \"\$client_round/load.stdout.log\" 2> >(awk -v limit=$(cloudlab_q "$brpc_stderr_line_limit") 'NR <= limit { print } NR == limit + 1 { print \"[stderr truncated by Eval01 bRPC harness]\" }' > \"\$client_round/load.stderr.log\")
rc=\$?
set -e
if grep -q 'Unknown option' \"\$client_round/load.stdout.log\" \"\$client_round/load.stderr.log\" 2>/dev/null; then
  rc=64
fi
if [[ \"\$rc\" -eq 0 && ! -s \"\$client_round/load.export.log\" ]]; then
  rc=65
fi
printf '%s\\n' \"\$rc\" > \"\$client_round/load.rc\"
"
  brpc_ycsb_rc="$(cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "cat $(cloudlab_q "$client_round/load.rc") 2>/dev/null || printf '99\\n'")"
  [[ "$brpc_ycsb_rc" =~ ^[0-9]+$ ]] || brpc_ycsb_rc=99

  cloudlab_log "bRPC+RocksDB stop servers threads=$brpc_threads"
  idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    server_round="$brpc_round_remote/server_${idx}"
    node_id="server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
pid_file=$(cloudlab_q "$server_round/server.pid")
server_binary=$(cloudlab_q "$server_binary")
node_id=$(cloudlab_q "$node_id")
matching_server_pids() {
  local candidate args
  while IFS= read -r candidate; do
    [[ -n \"\$candidate\" ]] || continue
    [[ \"\$candidate\" == \"\$\$\" || \"\$candidate\" == \"\$PPID\" ]] && continue
    args=\"\$(ps -p \"\$candidate\" -o args= 2>/dev/null || true)\"
    [[ \"\$args\" == *\"\$server_binary\"* && \"\$args\" == *\"--node_id=\$node_id\"* ]] || continue
    printf '%s\\n' \"\$candidate\"
  done < <(pgrep -f \"\$server_binary\" || true)
}
if [[ -s \"\$pid_file\" ]]; then
  pid=\"\$(cat \"\$pid_file\")\"
  sudo -n kill \"\$pid\" >/dev/null 2>&1 || kill \"\$pid\" >/dev/null 2>&1 || true
  mapfile -t server_pids < <(matching_server_pids)
  for server_pid in \"\${server_pids[@]}\"; do
    sudo -n kill \"\$server_pid\" >/dev/null 2>&1 || kill \"\$server_pid\" >/dev/null 2>&1 || true
  done
  for _ in {1..20}; do
    mapfile -t server_pids < <(matching_server_pids)
    [[ \"\${#server_pids[@]}\" -eq 0 ]] && break
    sleep 0.2
  done
  sudo -n kill -KILL \"\$pid\" >/dev/null 2>&1 || kill -KILL \"\$pid\" >/dev/null 2>&1 || true
  mapfile -t server_pids < <(matching_server_pids)
  for server_pid in \"\${server_pids[@]}\"; do
    sudo -n kill -KILL \"\$server_pid\" >/dev/null 2>&1 || kill -KILL \"\$server_pid\" >/dev/null 2>&1 || true
  done
fi
"
    idx=$((idx + 1))
  done

  if [[ "$brpc_ycsb_rc" -ne 0 ]]; then
    brpc_stage_rc=1
    break
  fi
done

brpc_collect_mode="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_COLLECT_MODE "")"
case "${brpc_collect_mode,,}" in
  skip|none|off)
    cloudlab_log "skip local bRPC+RocksDB collection; raw traces remain on CloudLab for remote metrics aggregation"
    ;;
  lite|"")
    if cloudlab_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_COLLECT_LIGHT 0)"; then
      brpc_collect_stage_outputs_light
    else
      cloudlab_collect_stage_outputs "brpc_rocksdb_baseline"
    fi
    ;;
  *)
    cloudlab_fail "unsupported NOFDB_EVAL_BRPC_ROCKSDB_COLLECT_MODE=$brpc_collect_mode"
    ;;
esac
[[ "$brpc_stage_rc" -eq 0 ]] || cloudlab_fail "bRPC+RocksDB YCSB load failed"

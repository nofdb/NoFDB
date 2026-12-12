#!/usr/bin/env bash

brpc_rocksdb_require_config() {
  cloudlab_require_var NOFDB_EVAL_USER
  cloudlab_require_var NOFDB_EVAL_HOME
  cloudlab_require_var NOFDB_EVAL_OUTPUT_ROOT
  cloudlab_require_var NOFDB_EVAL_DATA_ROOT
  cloudlab_require_array NOFDB_EVAL_BRPC_ROCKSDB_PAIRS
}

brpc_rocksdb_unique_hosts() {
  local -a seen=()
  local pair pair_name client server server_ip server_port rdma_device db_path client_rdma_device host exists

  for pair in "${NOFDB_EVAL_BRPC_ROCKSDB_PAIRS[@]}"; do
    IFS='|' read -r pair_name client server server_ip server_port rdma_device db_path client_rdma_device <<< "$pair"
    for host in "$client" "$server"; do
      [[ -n "$host" ]] || continue
      exists=0
      if [[ "${#seen[@]}" -gt 0 ]]; then
        local seen_host
        for seen_host in "${seen[@]}"; do
          if [[ "$seen_host" == "$host" ]]; then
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
  done
}

brpc_rocksdb_prepare_stage() {
  local stage="$1"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local host
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "mkdir -p $(cloudlab_q "$remote_stage")"
  done < <(brpc_rocksdb_unique_hosts)
}

brpc_rocksdb_collect_outputs() {
  local stage="$1"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"

  local host
  while IFS= read -r host; do
    if cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$remote_stage") ]]"; then
      cloudlab_scp_from "$host" "$remote_stage/" "$local_stage/$host"
    fi
  done < <(brpc_rocksdb_unique_hosts)
}

brpc_rocksdb_ld_library_export() {
  local ld_path
  ld_path="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_LD_LIBRARY_PATH "")"
  if [[ -n "$ld_path" ]]; then
    printf 'export LD_LIBRARY_PATH=%q${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}; ' "$ld_path"
  fi
}

brpc_rocksdb_server_binary() {
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SERVER_BINARY "$(cloudlab_remote_repo)/build/deps/brpc-rocksdb-server/rocksdb_server_brpc")"
}

brpc_rocksdb_ycsb_binary() {
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_YCSB_BINARY "$(cloudlab_remote_ycsb_build_dir)/ycsb")"
}

brpc_rocksdb_workload_file() {
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_WORKLOAD_FILE "$(cloudlab_ycsb_workload_file random_write)")"
}

brpc_rocksdb_write_round_env() {
  local path="$1"
  local content="$2"
  cloudlab_ssh_bash "$3" "cat > $(cloudlab_q "$path") <<'EOF'
$content
EOF"
}

brpc_rocksdb_wait_for_server() {
  local host="$1"
  local pid_file="$2"
  local retries
  retries="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_READY_RETRIES 20)"

  local i=0
  while [[ "$i" -lt "$retries" ]]; do
    if cloudlab_ssh_bash "$host" "test -s $(cloudlab_q "$pid_file") && kill -0 \$(cat $(cloudlab_q "$pid_file")) >/dev/null 2>&1"; then
      return 0
    fi
    sleep 1
    i=$((i + 1))
  done

  cloudlab_fail "bRPC RocksDB server did not become ready on $host"
}

brpc_rocksdb_stop_server() {
  local host="$1"
  local pid_file="$2"
  cloudlab_ssh_bash "$host" "if [[ -s $(cloudlab_q "$pid_file") ]]; then kill \$(cat $(cloudlab_q "$pid_file")) >/dev/null 2>&1 || true; fi"
}

brpc_rocksdb_bool_enabled() {
  case "$1" in
    1|true|TRUE|True|yes|YES|Yes|on|ON|On) return 0 ;;
    *) return 1 ;;
  esac
}

brpc_rocksdb_run_round() {
  local stage="$1"
  local pair_index="$2"
  local pair_name="$3"
  local client="$4"
  local server="$5"
  local server_ip="$6"
  local server_port="$7"
  local server_rdma_device="$8"
  local client_rdma_device="$9"
  local db_path_base="${10}"
  local threads="${11}"

  local remote_stage remote_pair client_round server_round
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  remote_pair="$remote_stage/$pair_name"
  client_round="$remote_pair/client/threads_${threads}"
  server_round="$remote_pair/server/threads_${threads}"

  local server_binary ycsb_binary workload_file use_rdma load_only load_seconds runtime_seconds operation_count record_count
  local wal_enabled sync_before_reply
  server_binary="$(brpc_rocksdb_server_binary)"
  ycsb_binary="$(brpc_rocksdb_ycsb_binary)"
  workload_file="$(brpc_rocksdb_workload_file)"
  use_rdma="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_USE_RDMA true)"
  wal_enabled="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_WAL_ENABLED true)"
  sync_before_reply="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SYNC_BEFORE_REPLY false)"
  load_only="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_LOAD_ONLY true)"
  load_seconds="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_LOAD_SECONDS "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RUNTIME_SECONDS 60)")"
  runtime_seconds="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RUNTIME_SECONDS 0)"
  if brpc_rocksdb_bool_enabled "$load_only"; then
    runtime_seconds=0
  fi
  operation_count="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_OPERATION_COUNT 1000000000)"
  record_count="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RECORD_COUNT 1000000)"

  local kv_size key_overhead field_count field_length
  kv_size="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_KV_SIZE 1024)"
  key_overhead="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_KEY_OVERHEAD 24)"
  field_count="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_FIELD_COUNT 1)"
  field_length=$((kv_size - key_overhead))
  if [[ "$field_length" -lt 1 ]]; then
    cloudlab_fail "kv size $kv_size is too small for key overhead $key_overhead"
  fi

  local listen db_path pid_file server_log monitor_csv monitor_log remote_monitor
  listen="${server_ip}:${server_port}"
  db_path="${db_path_base%/}/${NOFDB_EVAL_RUN_ID}/${pair_name}/threads_${threads}"
  pid_file="$server_round/server.pid"
  server_log="$server_round/server.stdout.log"
  monitor_csv="$server_round/server_process_cpu.csv"
  monitor_log="$server_round/server_process_cpu.log"
  remote_monitor="$server_round/process_cpu_monitor.sh"

  local ycsb_export ycsb_stdout ycsb_stderr round_env client_ld server_ld
  ycsb_export="$client_round/ycsb.export.log"
  ycsb_stdout="$client_round/ycsb.stdout.log"
  ycsb_stderr="$client_round/ycsb.stderr.log"
  round_env="pair_index=$pair_index
pair_name=$pair_name
client=$client
server=$server
server_ip=$server_ip
server_port=$server_port
rdma_device=$server_rdma_device
server_rdma_device=$server_rdma_device
client_rdma_device=$client_rdma_device
use_rdma=$use_rdma
wal_enabled=$wal_enabled
sync_before_reply=$sync_before_reply
load_only=$load_only
load_seconds=$load_seconds
runtime_seconds=$runtime_seconds
threads=$threads
kv_size=$kv_size
field_count=$field_count
field_length=$field_length
record_count=$record_count
operation_count=$operation_count
workload_file=$workload_file
server_binary=$server_binary
ycsb_binary=$ycsb_binary
db_path=$db_path
run_id=$NOFDB_EVAL_RUN_ID
"
  client_ld="$(brpc_rocksdb_ld_library_export)"
  server_ld="$client_ld"

  cloudlab_ssh_bash "$client" "mkdir -p $(cloudlab_q "$client_round")"
  cloudlab_ssh_bash "$server" "mkdir -p $(cloudlab_q "$server_round")"
  brpc_rocksdb_write_round_env "$client_round/round.env" "$round_env" "$client"
  brpc_rocksdb_write_round_env "$server_round/round.env" "$round_env" "$server"

  cloudlab_scp_to "$server" "$NOFDB_EVAL_TEST_DIR/cpu_mon/process_cpu_monitor.sh" "$remote_monitor"

  cloudlab_log "pair=$pair_name threads=$threads start server on $server ($listen)"
  cloudlab_ssh_bash "$server" "
set -euo pipefail
${server_ld}
ps -eo pid=,comm=,args= \
  | while read -r old_pid old_comm old_args; do
      if [[ "\$old_comm" == "rocksdb_server_brpc" && "\$old_args" == *"--server_address=${listen}"* ]]; then
        kill "\$old_pid" >/dev/null 2>&1 || true
      fi
    done
rm -rf $(cloudlab_q "$db_path")
mkdir -p $(cloudlab_q "$(dirname "$db_path")")
sudo -n prlimit --pid \$\$ --memlock=unlimited:unlimited 2>/dev/null || true
sudo -n prlimit --pid \$\$ --nofile=1048576:1048576 2>/dev/null || true
ulimit -l unlimited 2>/dev/null || true
ulimit -n 1048576 2>/dev/null || true
nohup $(cloudlab_q "$server_binary") --server_address=$(cloudlab_q "$listen") --is_single=true --db_path=$(cloudlab_q "$db_path") --use_rdma=$(cloudlab_q "$use_rdma") --rdma_device=$(cloudlab_q "$server_rdma_device") --wal_enabled=$(cloudlab_q "$wal_enabled") --sync_before_reply=$(cloudlab_q "$sync_before_reply") > $(cloudlab_q "$server_log") 2>&1 &
echo \$! > $(cloudlab_q "$pid_file")
"
  brpc_rocksdb_wait_for_server "$server" "$pid_file"

  local monitor_interval monitor_warmup monitor_max_seconds
  monitor_interval="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_CPU_MONITOR_INTERVAL_SECONDS 1)"
  monitor_warmup="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_MONITOR_WARMUP_SECONDS 1)"
  local monitor_target_seconds="$runtime_seconds"
  if brpc_rocksdb_bool_enabled "$load_only"; then
    monitor_target_seconds="$load_seconds"
  fi
  monitor_max_seconds="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_CPU_MONITOR_MAX_SECONDS $((monitor_target_seconds + 60)))"
  cloudlab_ssh_bash "$server" \
    "timeout $((monitor_max_seconds + 30)) bash $(cloudlab_q "$remote_monitor") $(cloudlab_q "$monitor_csv") $(cloudlab_q "$monitor_max_seconds") \$(cat $(cloudlab_q "$pid_file")) $(cloudlab_q "$monitor_interval") > $(cloudlab_q "$monitor_log") 2>&1" &
  local monitor_pid=$!
  sleep "$monitor_warmup"

  cloudlab_log "pair=$pair_name threads=$threads run YCSB on $client"
  set +e
  cloudlab_ssh_bash "$client" "
set -euo pipefail
${client_ld}
sudo -n prlimit --pid \$\$ --memlock=unlimited:unlimited 2>/dev/null || true
sudo -n prlimit --pid \$\$ --nofile=1048576:1048576 2>/dev/null || true
ulimit -l unlimited 2>/dev/null || true
ulimit -n 1048576 2>/dev/null || true
cd $(cloudlab_q "$client_round")
$(cloudlab_q "$ycsb_binary") \
  -db brpc_rocksdb \
  -server $(cloudlab_q "$listen") \
  -threads $(cloudlab_q "$threads") \
  -P $(cloudlab_q "$workload_file") \
  -fieldcount $(cloudlab_q "$field_count") \
  -fieldlength $(cloudlab_q "$field_length") \
  -recordcount $(cloudlab_q "$record_count") \
  -operationcount $(cloudlab_q "$operation_count") \
  -load_seconds $(cloudlab_q "$load_seconds") \
  -load_only $(cloudlab_q "$load_only") \
  -runtime_seconds $(cloudlab_q "$runtime_seconds") \
  -rdma_device $(cloudlab_q "$client_rdma_device") \
  -use_rdma $(cloudlab_q "$use_rdma") \
  -exportfile $(cloudlab_q "$ycsb_export") \
  > $(cloudlab_q "$ycsb_stdout") 2> $(cloudlab_q "$ycsb_stderr")
"
  local ycsb_rc=$?

  local stop_delay
  stop_delay="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_LOAD_ONLY_STOP_DELAY_SECONDS 2)"
  if brpc_rocksdb_bool_enabled "$load_only"; then
    sleep "$stop_delay"
    brpc_rocksdb_stop_server "$server" "$pid_file"
  elif [[ "$ycsb_rc" -ne 0 ]]; then
    brpc_rocksdb_stop_server "$server" "$pid_file"
  fi

  wait "$monitor_pid"
  local monitor_rc=$?
  set -e

  if [[ "$ycsb_rc" -ne 0 ]]; then
    brpc_rocksdb_stop_server "$server" "$pid_file"
    cloudlab_fail "YCSB failed for pair=$pair_name threads=$threads"
  fi
  if [[ "$monitor_rc" -ne 0 ]]; then
    brpc_rocksdb_stop_server "$server" "$pid_file"
    cloudlab_fail "CPU monitor failed for pair=$pair_name threads=$threads"
  fi

  local round_pause
  round_pause="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_ROUND_PAUSE_SECONDS 10)"
  sleep "$round_pause"
}

brpc_rocksdb_threads_for_pair() {
  local dest="$1"
  local pair_index="$2"
  local pair_name="$3"

  if declare -p NOFDB_EVAL_BRPC_ROCKSDB_WORKER_ASSIGNMENTS >/dev/null 2>&1; then
    local count i entry key csv
    eval "count=\"\${#NOFDB_EVAL_BRPC_ROCKSDB_WORKER_ASSIGNMENTS[@]}\""
    i=0
    while [[ "$i" -lt "$count" ]]; do
      eval "entry=\"\${NOFDB_EVAL_BRPC_ROCKSDB_WORKER_ASSIGNMENTS[$i]}\""
      IFS='|' read -r key csv <<< "$entry"
      if [[ "$key" == "$pair_name" || "$key" == "pair${pair_index}" || "$key" == "$pair_index" ]]; then
        cloudlab_set_array_from_csv "$dest" "$csv"
        local assigned_count
        eval "assigned_count=\"\${#${dest}[@]}\""
        [[ "$assigned_count" -gt 0 ]] || cloudlab_fail "empty bRPC RocksDB worker assignment for $pair_name"
        return 0
      fi
      i=$((i + 1))
    done
    cloudlab_fail "missing bRPC RocksDB worker assignment for $pair_name"
  fi

  cloudlab_set_array_from_config "$dest" NOFDB_EVAL_THREAD_SWEEP 1 2 3 4 5 6 7 8
}

brpc_rocksdb_run_pair() {
  local stage="$1"
  local pair_index="$2"
  local pair="$3"

  local pair_name client server server_ip server_port server_rdma_device db_path_base client_rdma_device
  IFS='|' read -r pair_name client server server_ip server_port server_rdma_device db_path_base client_rdma_device <<< "$pair"

  if [[ -z "$pair_name" || -z "$client" || -z "$server" || -z "$server_ip" ]]; then
    cloudlab_fail "invalid bRPC RocksDB pair entry: $pair"
  fi
  if cloudlab_is_placeholder "$client" || cloudlab_is_placeholder "$server" || cloudlab_is_placeholder "$server_ip"; then
    cloudlab_fail "bRPC RocksDB pair contains placeholder: $pair"
  fi
  cloudlab_require_internal_test_ip "$server_ip" "bRPC RocksDB server_ip for $pair_name"

  if [[ -z "$server_port" ]]; then
    local base_port
    base_port="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_PORT_BASE 52060)"
    server_port="$((base_port + pair_index))"
  fi
  if [[ -z "$server_rdma_device" ]]; then
    server_rdma_device="$(cloudlab_scalar NOFDB_EVAL_MLX_DEVICE "")"
  fi
  if [[ -z "$client_rdma_device" ]]; then
    client_rdma_device="$server_rdma_device"
  fi
  if [[ -z "$db_path_base" ]]; then
    db_path_base="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_DB_PATH_ROOT /tmp/nofdb-brpc-rocksdb)"
  fi

  local -a thread_sweep
  brpc_rocksdb_threads_for_pair thread_sweep "$pair_index" "$pair_name"
  cloudlab_log "pair=$pair_name assigned worker counts=${thread_sweep[*]}"

  local threads
  for threads in "${thread_sweep[@]}"; do
    brpc_rocksdb_run_round "$stage" "$pair_index" "$pair_name" "$client" "$server" "$server_ip" "$server_port" "$server_rdma_device" "$client_rdma_device" "$db_path_base" "$threads"
  done
}

brpc_rocksdb_run_pairs() {
  local stage="$1"
  brpc_rocksdb_require_config
  brpc_rocksdb_prepare_stage "$stage"

  local -a pids=()
  local pair_index=0
  local pair
  for pair in "${NOFDB_EVAL_BRPC_ROCKSDB_PAIRS[@]}"; do
    brpc_rocksdb_run_pair "$stage" "$pair_index" "$pair" &
    pids+=("$!")
    pair_index=$((pair_index + 1))
  done

  local rc=0
  local pid
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      rc=1
    fi
  done

  brpc_rocksdb_collect_outputs "$stage"
  if [[ "$rc" -ne 0 ]]; then
    cloudlab_fail "one or more bRPC RocksDB pairs failed"
  fi
}

brpc_rocksdb_run_pairs "brpc_rocksdb_write"

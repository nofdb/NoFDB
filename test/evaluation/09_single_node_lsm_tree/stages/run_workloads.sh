#!/usr/bin/env bash

# shellcheck source=stages/local_lsm_common.sh
source "$NOFDB_EVAL_TEST_DIR/stages/local_lsm_common.sh"

eval09_require_config

stage="run_workloads"
remote_run_dir="$(eval09_remote_run_dir)"
local_plan_dir="$NOFDB_EVAL_RAW_DIR/job_plans"
rm -rf "$local_plan_dir"
mkdir -p "$local_plan_dir"

cloudlab_log "Eval09 run workloads: mode=$(eval09_mode) scale=$(eval09_scale) remote=$remote_run_dir"

eval09_plan_files=()
eval09_plan_hosts=()
eval09_plan_names=()
eval09_node_available=()

while IFS= read -r idx; do
  [[ -n "$idx" ]] || continue
  node_name="$(eval09_node_name_by_index "$idx")"
  host="$(eval09_node_host_by_index "$idx")"
  plan_file="$local_plan_dir/${node_name}.tsv"
  printf 'method\tsize_label\ttotal_kv_size_bytes\tvalue_size_bytes\tthreads\trecord_count\toperation_count\tspdk_runtime_seconds\n' >"$plan_file"
  eval09_plan_files["$idx"]="$plan_file"
  eval09_plan_hosts["$idx"]="$host"
  eval09_plan_names["$idx"]="$node_name"
  eval09_node_available["$idx"]=1
done < <(eval09_node_indices)

eval09_filter_lanes() {
  local candidate
  for candidate in "$@"; do
    if [[ -n "${eval09_node_available[$candidate]:-}" ]]; then
      printf '%s\n' "$candidate"
    fi
  done
}

eval09_method_lanes() {
  local method="$1"
  case "$method" in
    rocksdb_native)
      eval09_filter_lanes 0
      ;;
    rocksdb_ext4_spdk)
      eval09_filter_lanes 1
      ;;
    rocksdb_blobfs_spdk)
      eval09_filter_lanes 2
      ;;
    nofdb_local_owner)
      eval09_filter_lanes 3
      ;;
    local_spdk_bdev)
      eval09_filter_lanes 4
      ;;
    *)
      return 1
      ;;
  esac
}

scale="$(eval09_scale)"
spdk_runtime_seconds="$(eval09_spdk_runtime_seconds)"
methods=()
while IFS= read -r method; do
  [[ -n "$method" ]] && methods+=("$method")
done < <(eval09_methods)

for method in "${methods[@]}"; do
  lanes=()
  while IFS= read -r lane; do
    [[ -n "$lane" ]] && lanes+=("$lane")
  done < <(eval09_method_lanes "$method")
  [[ "${#lanes[@]}" -gt 0 ]] || cloudlab_fail "Eval09 no available lane for method $method"
  [[ "${#lanes[@]}" -eq 1 ]] || cloudlab_fail "Eval09 method $method must be pinned to exactly one node"

  lane="${lanes[0]}"
  while IFS=$'\t' read -r size_label total_size value_size; do
    while IFS= read -r threads; do
      [[ -n "$threads" ]] || continue
      printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$method" "$size_label" "$total_size" "$value_size" "$threads" \
        "$scale" "$scale" "$spdk_runtime_seconds" >>"${eval09_plan_files[$lane]}"
    done < <(eval09_thread_points)
  done < <(eval09_size_points)
done

eval09_worker_command() {
  local idx="$1" remote_plan="$2"
  local host node_name data_device data_bdf system_bdf repo spdk_root
  host="${eval09_plan_hosts[$idx]}"
  node_name="${eval09_plan_names[$idx]}"
  data_device="$(eval09_node_data_device_by_index "$idx")"
  data_bdf="$(eval09_node_data_bdf_by_index "$idx")"
  system_bdf="$(eval09_node_system_bdf_by_index "$idx")"
  repo="$(cloudlab_remote_repo)"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")"
  cat <<EOF
set -euo pipefail
export NOFDB_EVAL_REMOTE_REPO=$(cloudlab_q "$repo")
export NOFDB_EVAL_SPDK_ROOT=$(cloudlab_q "$spdk_root")
export NOFDB_EVAL09_MODE=$(cloudlab_q "$(eval09_mode)")
export NOFDB_EVAL09_SCALE=$(cloudlab_q "$scale")
export NOFDB_EVAL09_DIRECT_YCSB_BINARY=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_DIRECT_YCSB_BINARY "$(cloudlab_remote_repo)/build/deps/ycsb-eval09-direct/ycsb")")
export NOFDB_EVAL09_NOFDB_LOCAL_OWNER_BINARY=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_NOFDB_LOCAL_OWNER_BINARY "$(cloudlab_remote_repo)/build/deps/ycsb-eval09-local-owner/ycsb_nofdb_local_owner")")
export NOFDB_EVAL09_FIELD_COUNT=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_FIELD_COUNT 1)")
export NOFDB_EVAL09_KEY_SIZE_BYTES=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_KEY_SIZE_BYTES 24)")
export NOFDB_EVAL09_ASYNC_IODEPTH=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_ASYNC_IODEPTH 1)")
export NOFDB_EVAL09_ROCKSDB_SYNC=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_ROCKSDB_SYNC true)")
export NOFDB_EVAL09_ROCKSDB_BLOCK_CACHE_MB=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_ROCKSDB_BLOCK_CACHE_MB 1)")
export NOFDB_EVAL09_ROCKSDB_USE_DIRECT_READS=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_ROCKSDB_USE_DIRECT_READS true)")
export NOFDB_EVAL09_BLOBFS_CACHE_MB=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_BLOBFS_CACHE_MB 2048)")
export NOFDB_EVAL09_NOFDB_READ_CACHE_ENTRIES=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_NOFDB_READ_CACHE_ENTRIES 1000)")
export NOFDB_EVAL09_NOFDB_UPDATE_CACHE_ENTRIES=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_NOFDB_UPDATE_CACHE_ENTRIES 1000)")
export NOFDB_EVAL09_NOFDB_OWNER_COUNT=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_NOFDB_OWNER_COUNT 1)")
export NOFDB_EVAL09_NOFDB_WHOAMI=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_NOFDB_WHOAMI 0)")
export NOFDB_EVAL09_NOFDB_FORCE_FRESH=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_NOFDB_FORCE_FRESH true)")
export NOFDB_EVAL09_NOFDB_MEMTABLE_TARGET_SIZE_BYTES=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_NOFDB_MEMTABLE_TARGET_SIZE_BYTES 0)")
export NOFDB_EVAL09_TRACE_SAMPLE_START_OP=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_TRACE_SAMPLE_START_OP 10000)")
export NOFDB_EVAL09_TRACE_SAMPLE_LIMIT=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_TRACE_SAMPLE_LIMIT 10000)")
export NOFDB_EVAL09_TRACE_SAMPLE_STRIDE=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_TRACE_SAMPLE_STRIDE 1)")
export NOFDB_EVAL09_SPDK_CORE_MASK=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_SPDK_CORE_MASK 0x4)")
export NOFDB_EVAL09_SPDK_MEM_MB=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_SPDK_MEM_MB 4096)")
export NOFDB_EVAL09_SPDK_PERF_CORE_MASK=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_SPDK_PERF_CORE_MASK 0x8)")
export NOFDB_EVAL09_SPDK_PERF_MEM_MB=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_SPDK_PERF_MEM_MB 1024)")
export NOFDB_EVAL09_SPDK_PERF_QD=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_SPDK_PERF_QD 1)")
export NOFDB_EVAL09_EXT4_NBD_DEVICE=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL09_EXT4_NBD_DEVICE /dev/nbd7)")
bash "\$NOFDB_EVAL_REMOTE_REPO/test/evaluation/09_single_node_lsm_tree/tools/eval09_node_worker.sh" \
  --plan $(cloudlab_q "$remote_plan") \
  --run-dir $(cloudlab_q "$remote_run_dir") \
  --node-name $(cloudlab_q "$node_name") \
  --node-index $(cloudlab_q "$idx") \
  --data-device $(cloudlab_q "$data_device") \
  --data-bdf $(cloudlab_q "$data_bdf") \
  --system-bdf $(cloudlab_q "$system_bdf")
EOF
}

eval09_start_remote_worker() {
  local idx="$1" host="$2" node_name="$3" remote_plan="$4"
  local remote_stage label local_command remote_command
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  label="run_${node_name}"
  local_command="$local_plan_dir/${label}.command.sh"
  remote_command="$remote_stage/${label}.command.sh"

  eval09_worker_command "$idx" "$remote_plan" >"$local_command"
  cloudlab_ssh_bash "$host" "mkdir -p $(cloudlab_q "$remote_stage")"
  cloudlab_scp_to "$host" "$local_command" "$remote_command"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
remote_stage=$(cloudlab_q "$remote_stage")
label=$(cloudlab_q "$label")
remote_command=$(cloudlab_q "$remote_command")
rm -f \"\$remote_stage/\$label.pid\" \"\$remote_stage/\$label.rc\" \"\$remote_stage/\$label.rc.tmp\"
(
  set +e
  /usr/bin/time -p -o \"\$remote_stage/\$label.time\" \
    bash \"\$remote_command\" \
    > \"\$remote_stage/\$label.stdout.log\" 2> \"\$remote_stage/\$label.stderr.log\"
  rc=\$?
  printf '%s\n' \"\$rc\" > \"\$remote_stage/\$label.rc.tmp\"
  mv \"\$remote_stage/\$label.rc.tmp\" \"\$remote_stage/\$label.rc\"
) </dev/null >/dev/null 2>&1 &
printf '%s\n' \"\$!\" > \"\$remote_stage/\$label.pid\"
"
}

eval09_remote_worker_done() {
  local host="$1" node_name="$2"
  local remote_stage label
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  label="run_${node_name}"
  cloudlab_ssh_bash "$host" "test -f $(cloudlab_q "$remote_stage/$label.rc")"
}

eval09_remote_worker_alive() {
  local host="$1" node_name="$2"
  local remote_stage label
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  label="run_${node_name}"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
pid_file=$(cloudlab_q "$remote_stage/$label.pid")
test -s \"\$pid_file\"
kill -0 \"\$(cat \"\$pid_file\")\"
"
}

eval09_remote_worker_rc() {
  local host="$1" node_name="$2"
  local remote_stage label
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  label="run_${node_name}"
  cloudlab_ssh_bash "$host" "cat $(cloudlab_q "$remote_stage/$label.rc")"
}

worker_hosts=()
worker_nodes=()
node_indices=()
while IFS= read -r idx; do
  [[ -n "$idx" ]] && node_indices+=("$idx")
done < <(eval09_node_indices)

for idx in "${node_indices[@]}"; do
  plan_file="${eval09_plan_files[$idx]}"
  if [[ "$(wc -l <"$plan_file")" -le 1 ]]; then
    continue
  fi
  host="${eval09_plan_hosts[$idx]}"
  node_name="${eval09_plan_names[$idx]}"
  remote_plan="$remote_run_dir/plans/${node_name}.tsv"
  cloudlab_log "Eval09 upload plan for $node_name ($host): $(tail -n +2 "$plan_file" | wc -l | tr -d ' ') points"
  cloudlab_ssh_bash "$host" "mkdir -p $(cloudlab_q "$remote_run_dir/plans")"
  cloudlab_scp_to "$host" "$plan_file" "$remote_plan"
  eval09_start_remote_worker "$idx" "$host" "$node_name" "$remote_plan"
  worker_hosts+=("$host")
  worker_nodes+=("$node_name")
  cloudlab_log "Eval09 worker started: $node_name ($host)"
done

rc=0
poll_seconds="$(cloudlab_scalar NOFDB_EVAL09_WORKER_POLL_SECONDS 30)"
[[ "$poll_seconds" =~ ^[0-9]+$ ]] || poll_seconds=30
[[ "$poll_seconds" -ge 1 ]] || poll_seconds=30

worker_done=()
for _ in "${worker_nodes[@]}"; do
  worker_done+=(0)
done
remaining="${#worker_nodes[@]}"

while [[ "$remaining" -gt 0 ]]; do
  for i in "${!worker_nodes[@]}"; do
    [[ "${worker_done[$i]}" -eq 0 ]] || continue
    host="${worker_hosts[$i]}"
    node_name="${worker_nodes[$i]}"
    if eval09_remote_worker_done "$host" "$node_name"; then
      worker_done[$i]=1
      remaining=$((remaining - 1))
      worker_rc="$(eval09_remote_worker_rc "$host" "$node_name" | tail -n 1)"
      if [[ "$worker_rc" == "0" ]]; then
        cloudlab_log "Eval09 worker completed: $node_name ($host)"
      else
        cloudlab_log "Eval09 worker failed: $node_name ($host) rc=$worker_rc"
        rc=1
      fi
    elif ! eval09_remote_worker_alive "$host" "$node_name"; then
      worker_done[$i]=1
      remaining=$((remaining - 1))
      cloudlab_log "Eval09 worker disappeared without rc: $node_name ($host)"
      rc=1
    fi
  done
  [[ "$remaining" -eq 0 ]] && break
  sleep "$poll_seconds"
done

if [[ "$rc" -ne 0 ]]; then
  for i in "${!worker_nodes[@]}"; do
    host="${worker_hosts[$i]}"
    node_name="${worker_nodes[$i]}"
    cloudlab_log "Eval09 recent stderr for $node_name ($host):"
    cloudlab_ssh_bash "$host" \
      "tail -n 40 $(cloudlab_q "$(cloudlab_remote_stage_dir "$stage")/run_${node_name}.stderr.log") 2>/dev/null || true" >&2 || true
  done
fi

[[ "$rc" -eq 0 ]] || cloudlab_fail "Eval09 workload run failed; see $(cloudlab_remote_stage_dir "$stage")"

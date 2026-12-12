#!/usr/bin/env bash

# shellcheck source=stages/recovery_common.sh
source "$NOFDB_EVAL_TEST_DIR/stages/recovery_common.sh"

eval11_require_config

stage="run_recovery"
remote_run_dir="$(eval11_remote_run_dir)"
local_plan_dir="$NOFDB_EVAL_RAW_DIR/job_plans"
remote_stage="$(cloudlab_remote_stage_dir "$stage")"
rm -rf "$local_plan_dir"
mkdir -p "$local_plan_dir"

write_plan() {
  local method="$1" plan_file="$2"
  printf 'record_count\n' >"$plan_file"
  eval11_record_counts >>"$plan_file"
}

write_method_command() {
  local method="$1" command_file="$2" remote_plan="$3" node_name="$4" idx="$5" data_device="$6" data_bdf="$7" system_bdf="$8"
  case "$method" in
    rocksdb_ext4|rocksdb_blobfs)
      cat >"$command_file" <<EOF
set -euo pipefail
export NOFDB_EVAL_REMOTE_REPO=$(cloudlab_q "$(cloudlab_remote_repo)")
export NOFDB_EVAL_SPDK_ROOT=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")")
export NOFDB_EVAL_ROCKSDB_PREFIX=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_ROCKSDB_PREFIX "$(cloudlab_remote_repo)/build/prefix/rocksdb-7.0.1")")
export NOFDB_EVAL11_DIRECT_YCSB_BINARY=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_DIRECT_YCSB_BINARY "$(cloudlab_remote_repo)/build/deps/ycsb-eval11-direct/ycsb")")
export NOFDB_EVAL11_FIELD_COUNT=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_FIELD_COUNT 1)")
export NOFDB_EVAL11_FIELD_LENGTH=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_FIELD_LENGTH 1000)")
export NOFDB_EVAL11_KEY_SIZE_BYTES=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_KEY_SIZE_BYTES 24)")
export NOFDB_EVAL11_THREADS=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_THREADS 16)")
export NOFDB_EVAL11_ROCKSDB_SYNC=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_ROCKSDB_SYNC true)")
export NOFDB_EVAL11_ROCKSDB_BLOCK_CACHE_MB=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_ROCKSDB_BLOCK_CACHE_MB 1)")
export NOFDB_EVAL11_ROCKSDB_USE_DIRECT_READS=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_ROCKSDB_USE_DIRECT_READS true)")
export NOFDB_EVAL11_BLOBFS_CACHE_MB=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_BLOBFS_CACHE_MB 2048)")
export NOFDB_EVAL11_EXT4_NBD_DEVICE=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_EXT4_NBD_DEVICE /dev/nbd7)")
export NOFDB_EVAL11_SPDK_CORE_MASK=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_SPDK_CORE_MASK 0x4)")
export NOFDB_EVAL11_SPDK_MEM_MB=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_SPDK_MEM_MB 4096)")
bash "\$NOFDB_EVAL_REMOTE_REPO/test/evaluation/11_recovery_performance/tools/eval11_rocksdb_recovery_worker.sh" \
  --method $(cloudlab_q "$method") \
  --plan $(cloudlab_q "$remote_plan") \
  --run-dir $(cloudlab_q "$remote_run_dir") \
  --node-name $(cloudlab_q "$node_name") \
  --node-index $(cloudlab_q "$idx") \
  --data-device $(cloudlab_q "$data_device") \
  --data-bdf $(cloudlab_q "$data_bdf") \
  --system-bdf $(cloudlab_q "$system_bdf")
EOF
      ;;
    nofdb)
      cat >"$command_file" <<EOF
set -euo pipefail
export NOFDB_EVAL_REMOTE_REPO=$(cloudlab_q "$(cloudlab_remote_repo)")
export NOFDB_EVAL_SPDK_ROOT=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")")
export NOFDB_EVAL11_NOFDB_LOCAL_OWNER_BINARY=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_NOFDB_LOCAL_OWNER_BINARY "$(cloudlab_remote_repo)/build/deps/ycsb-eval11-local-owner/ycsb_nofdb_local_owner")")
export NOFDB_EVAL11_FIELD_COUNT=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_FIELD_COUNT 1)")
export NOFDB_EVAL11_FIELD_LENGTH=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_FIELD_LENGTH 1000)")
export NOFDB_EVAL11_THREADS=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_THREADS 16)")
export NOFDB_EVAL11_ROCKSDB_SYNC=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_ROCKSDB_SYNC true)")
export NOFDB_EVAL11_NOFDB_ASYNC_IODEPTH=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_NOFDB_ASYNC_IODEPTH 1)")
export NOFDB_EVAL11_NOFDB_OWNER_COUNT=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_NOFDB_OWNER_COUNT 1)")
export NOFDB_EVAL11_NOFDB_WHOAMI=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_NOFDB_WHOAMI 0)")
export NOFDB_EVAL11_NOFDB_MEMTABLE_TARGET_SIZE_BYTES=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_NOFDB_MEMTABLE_TARGET_SIZE_BYTES 67108864)")
export NOFDB_EVAL11_SPDK_CORE_MASK=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_SPDK_CORE_MASK 0x4)")
export NOFDB_EVAL11_SPDK_MEM_MB=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_SPDK_MEM_MB 4096)")
bash "\$NOFDB_EVAL_REMOTE_REPO/test/evaluation/11_recovery_performance/tools/eval11_nofdb_recovery_worker.sh" \
  --plan $(cloudlab_q "$remote_plan") \
  --run-dir $(cloudlab_q "$remote_run_dir") \
  --node-name $(cloudlab_q "$node_name") \
  --node-index $(cloudlab_q "$idx") \
  --data-device $(cloudlab_q "$data_device") \
  --data-bdf $(cloudlab_q "$data_bdf") \
  --system-bdf $(cloudlab_q "$system_bdf")
EOF
      ;;
    *)
      cloudlab_fail "unknown Eval11 method: $method"
      ;;
  esac
}

started_methods=()
eval11_method_list=()
while IFS= read -r method; do
  eval11_method_list+=("$method")
done < <(eval11_methods)
for method in "${eval11_method_list[@]}"; do
  [[ -n "$method" ]] || continue
  idx="$(eval11_method_node_index "$method")"
  host="$(eval11_node_host_by_index "$idx")"
  node_name="$(eval11_node_name_by_index "$idx")"
  data_device="$(eval11_node_data_device_by_index "$idx")"
  data_bdf="$(eval11_node_data_bdf_by_index "$idx")"
  system_bdf="$(eval11_node_system_bdf_by_index "$idx")"

  if eval11_method_skip_enabled "$method"; then
    cloudlab_log "Eval11 skipping $method worker; existing raw data is expected under $remote_run_dir/$node_name/$method"
    continue
  fi

  plan_file="$local_plan_dir/${node_name}_${method}.tsv"
  write_plan "$method" "$plan_file"
  remote_plan="$remote_run_dir/plans/${node_name}_${method}.tsv"
  command_file="$local_plan_dir/run_${node_name}_${method}.command.sh"
  write_method_command "$method" "$command_file" "$remote_plan" "$node_name" "$idx" "$data_device" "$data_bdf" "$system_bdf"

  cloudlab_log "Eval11 upload $method plan for $node_name ($host): $(tail -n +2 "$plan_file" | wc -l | tr -d ' ') points"
  cloudlab_ssh_bash "$host" "mkdir -p $(cloudlab_q "$remote_run_dir/plans") $(cloudlab_q "$remote_stage")"
  cloudlab_scp_to "$host" "$plan_file" "$remote_plan"
  remote_command="$remote_stage/run_${node_name}_${method}.command.sh"
  cloudlab_scp_to "$host" "$command_file" "$remote_command"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
remote_stage=$(cloudlab_q "$remote_stage")
method=$(cloudlab_q "$method")
node_name=$(cloudlab_q "$node_name")
prefix=\"\$remote_stage/\${node_name}_\${method}\"
rm -f \"\$prefix.pid\" \"\$prefix.rc\" \"\$prefix.rc.tmp\"
(
  set +e
  /usr/bin/time -p -o \"\$prefix.time\" \
    bash $(cloudlab_q "$remote_command") \
    > \"\$prefix.stdout.log\" 2> \"\$prefix.stderr.log\"
  rc=\$?
  printf '%s\n' \"\$rc\" > \"\$prefix.rc.tmp\"
  mv \"\$prefix.rc.tmp\" \"\$prefix.rc\"
) </dev/null >/dev/null 2>&1 &
printf '%s\n' \"\$!\" > \"\$prefix.pid\"
"
  started_methods+=("$method:$idx:$host:$node_name")
  cloudlab_log "Eval11 $method worker started on $node_name ($host)"
done

poll_seconds="$(cloudlab_scalar NOFDB_EVAL11_WORKER_POLL_SECONDS 30)"
[[ "$poll_seconds" =~ ^[0-9]+$ ]] || poll_seconds=30
[[ "$poll_seconds" -ge 1 ]] || poll_seconds=30

for item in "${started_methods[@]}"; do
  IFS=: read -r method idx host node_name <<<"$item"
  prefix="$remote_stage/${node_name}_${method}"
  while true; do
    if cloudlab_ssh_bash "$host" "test -f $(cloudlab_q "$prefix.rc")"; then
      rc="$(cloudlab_ssh_bash "$host" "cat $(cloudlab_q "$prefix.rc")" | tail -n 1)"
      if [[ "$rc" == "0" ]]; then
        cloudlab_log "Eval11 $method worker completed on $node_name"
        break
      fi
      cloudlab_log "Eval11 $method worker failed rc=$rc on $node_name"
      cloudlab_ssh_bash "$host" "tail -n 120 $(cloudlab_q "$prefix.stderr.log") 2>/dev/null || true" >&2 || true
      cloudlab_fail "Eval11 $method worker failed; see $prefix"
    fi
    if ! cloudlab_ssh_bash "$host" "test -s $(cloudlab_q "$prefix.pid") && kill -0 \$(cat $(cloudlab_q "$prefix.pid"))"; then
      cloudlab_fail "Eval11 $method worker disappeared without rc; see $prefix"
    fi
    cloudlab_log "Eval11 waiting for $method worker on $node_name..."
    sleep "$poll_seconds"
  done
done

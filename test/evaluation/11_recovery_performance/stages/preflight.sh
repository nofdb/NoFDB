#!/usr/bin/env bash

# shellcheck source=stages/recovery_common.sh
source "$NOFDB_EVAL_TEST_DIR/stages/recovery_common.sh"

eval11_require_config

stage="preflight"

cloudlab_log "Eval11 preflight: run_id=$NOFDB_EVAL_RUN_ID"
cloudlab_log "Eval11 remote raw dir: $(eval11_remote_run_dir)"

pids=()
eval11_node_index_list=()
while IFS= read -r idx; do
  eval11_node_index_list+=("$idx")
done < <(eval11_unique_node_indices)
for idx in "${eval11_node_index_list[@]}"; do
  [[ -n "$idx" ]] || continue
  node_name="$(eval11_node_name_by_index "$idx")"
  host="$(eval11_node_host_by_index "$idx")"
  data_device="$(eval11_node_data_device_by_index "$idx")"
  data_bdf="$(eval11_node_data_bdf_by_index "$idx")"
  system_bdf="$(eval11_node_system_bdf_by_index "$idx")"
  cloudlab_log "Eval11 preflight node: $node_name host=$host data=$data_device bdf=$data_bdf"
  cloudlab_run_remote_stage_command "$host" "$stage" "check_${node_name}" "
repo=$(cloudlab_q "$(cloudlab_remote_repo)")
spdk_root=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")")
remote_raw=$(cloudlab_q "$(eval11_remote_run_dir)")
data_device=$(cloudlab_q "$data_device")
data_bdf=$(cloudlab_q "$data_bdf")
system_bdf=$(cloudlab_q "$system_bdf")
node_name=$(cloudlab_q "$node_name")
echo \"node_name=\$node_name\"
echo \"data_device=\$data_device\"
echo \"data_bdf=\$data_bdf\"
echo \"system_bdf=\$system_bdf\"
[[ -d \"\$repo/.git\" ]] || { echo \"missing remote repo: \$repo\" >&2; exit 10; }
[[ -d \"\$repo/deps/ycsb-nofdb\" ]] || { echo \"missing ycsb-nofdb submodule\" >&2; exit 11; }
[[ -d \"\$repo/deps/rocksdb-nofdb\" ]] || { echo \"missing rocksdb-nofdb submodule\" >&2; exit 12; }
[[ -d \"\$spdk_root\" ]] || { echo \"missing spdk root: \$spdk_root\" >&2; exit 13; }
[[ -e \"/sys/bus/pci/devices/\$data_bdf\" ]] || { echo \"missing data BDF: \$data_bdf\" >&2; exit 14; }
[[ \"\$data_bdf\" != \"\$system_bdf\" ]] || { echo \"data BDF equals system BDF\" >&2; exit 15; }
mkdir -p \"\$remote_raw\"
" &
  pids+=("$!")
done

rc=0
for pid in "${pids[@]}"; do
  if ! wait "$pid"; then
    rc=1
  fi
done
[[ "$rc" -eq 0 ]] || cloudlab_fail "Eval11 preflight failed; see $(cloudlab_remote_stage_dir "$stage")"

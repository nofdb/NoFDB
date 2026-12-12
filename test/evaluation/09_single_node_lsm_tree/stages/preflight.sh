#!/usr/bin/env bash

# shellcheck source=stages/local_lsm_common.sh
source "$NOFDB_EVAL_TEST_DIR/stages/local_lsm_common.sh"

eval09_require_config

stage="preflight"
remote_stage="$(cloudlab_remote_stage_dir "$stage")"

cloudlab_log "Eval09 preflight: mode=$(eval09_mode) scale=$(eval09_scale)"
cloudlab_log "Eval09 remote raw dir: $(eval09_remote_run_dir)"

methods=()
while IFS= read -r method; do
  [[ -n "$method" ]] && methods+=("$method")
done < <(eval09_methods)

preflight_pids=()
while IFS= read -r idx; do
  [[ -n "$idx" ]] || continue
  node_name="$(eval09_node_name_by_index "$idx")"
  host="$(eval09_node_host_by_index "$idx")"
  data_device="$(eval09_node_data_device_by_index "$idx")"
  data_bdf="$(eval09_node_data_bdf_by_index "$idx")"
  system_bdf="$(eval09_node_system_bdf_by_index "$idx")"
  cloudlab_run_remote_stage_command "$host" "$stage" "check_${node_name}" "
repo=$(cloudlab_q "$(cloudlab_remote_repo)")
spdk_root=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")")
data_device=$(cloudlab_q "$data_device")
data_bdf=$(cloudlab_q "$data_bdf")
system_bdf=$(cloudlab_q "$system_bdf")
node_name=$(cloudlab_q "$node_name")
remote_raw=$(cloudlab_q "$(eval09_remote_run_dir)")
echo \"node_name=\$node_name\"
echo \"data_device=\$data_device\"
echo \"data_bdf=\$data_bdf\"
echo \"system_bdf=\$system_bdf\"
[[ -d \"\$repo/.git\" ]] || { echo \"missing remote repo: \$repo\" >&2; exit 10; }
[[ -d \"\$repo/deps/ycsb-nofdb\" ]] || { echo \"missing ycsb submodule\" >&2; exit 11; }
[[ -d \"\$repo/deps/rocksdb-nofdb\" ]] || { echo \"missing rocksdb-nofdb submodule\" >&2; exit 12; }
[[ -d \"\$spdk_root\" ]] || { echo \"missing spdk root: \$spdk_root\" >&2; exit 13; }
[[ -e \"/sys/bus/pci/devices/\$data_bdf\" ]] || { echo \"missing data BDF: \$data_bdf\" >&2; exit 14; }
[[ \"\$data_bdf\" != \"\$system_bdf\" ]] || { echo \"data BDF equals system BDF\" >&2; exit 15; }
mkdir -p \"\$remote_raw\"
if ps -eo args= | grep -E 'rocksdb_server_brpc|nofdb_full_server|nvmf_create_transport|nvmf_subsystem_add_listener' | grep -v grep; then
  echo \"WARN: forbidden Eval09 process/setup pattern is currently visible; cleanup before formal run\" >&2
fi
" &
  preflight_pids+=("$!")
done < <(eval09_node_indices)

rc=0
for pid in "${preflight_pids[@]}"; do
  if ! wait "$pid"; then
    rc=1
  fi
done

[[ "$rc" -eq 0 ]] || cloudlab_fail "Eval09 preflight failed; see $remote_stage"

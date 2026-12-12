#!/usr/bin/env bash

if [[ "${NOFDB_EVAL_RUN_NOFDB:-0}" != "1" ]]; then
  cloudlab_log "skip NoFDB latency-breakdown stage; NOFDB_EVAL_RUN_NOFDB=0"
  return 0
fi

eval05_nofdb_cleanup_kernel_nvme_clients() {
  [[ "${NOFDB_EVAL_NOFDB_CLEAN_KERNEL_NVMEOF_CLIENTS:-1}" == "1" ]] || return 0

  local -a cleanup_nodes=()
  if declare -p NOFDB_EVAL_INTERNAL_SSH_NODES >/dev/null 2>&1; then
    cleanup_nodes=("${NOFDB_EVAL_INTERNAL_SSH_NODES[@]}")
  else
    cleanup_nodes=("$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}")
  fi

  local node
  for node in "${cleanup_nodes[@]}"; do
    [[ -n "$node" ]] || continue
    cloudlab_log "clean stale kernel NVMe-oF clients before NoFDB on $node"
    cloudlab_ssh_bash "$node" '
set +e
for mp in /mnt/remote-sst/node-*; do
  [[ -e "$mp" ]] || continue
  if findmnt -rn --mountpoint "$mp" >/dev/null 2>&1; then
    sudo timeout 8 umount -fl "$mp" >/dev/null 2>&1 || true
  fi
done
sudo timeout 15 nvme disconnect-all >/dev/null 2>&1 || true
for dev in /sys/block/nvme*c*n1; do
  [[ -e "$dev" ]] || continue
  name="$(basename "$dev")"
  sudo timeout 8 nvme disconnect -d "/dev/$name" >/dev/null 2>&1 || true
done
'
  done
}

eval05_nofdb_cleanup_kernel_nvme_clients

runner="$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/nofdb_full_rpc/run_ycsb_tcp_rdma_load.sh"
case_filter="${NOFDB_EVAL_NOFDB_FULL_RPC_CASE:-both}"
config_path="${NOFDB_EVAL_NOFDB_FULL_RPC_CONFIG:-${NOFDB_EVAL_CONFIG_PATH:-}}"

[[ -x "$runner" || -f "$runner" ]] || cloudlab_fail "missing NoFDB full-RPC runner: $runner"
[[ -n "$config_path" && -f "$config_path" ]] || cloudlab_fail "missing NoFDB full-RPC config: $config_path"

args=(
  --config "$config_path"
  --run-id "$NOFDB_EVAL_RUN_ID"
  --experiment-id "$NOFDB_EVAL_EXPERIMENT_ID"
  --case "$case_filter"
)

if [[ "${NOFDB_EVAL_REMOTE_GIT_UPDATED:-0}" == "1" ||
      "${NOFDB_EVAL_NOFDB_FULL_RPC_SKIP_PULL:-0}" == "1" ]]; then
  args+=(--skip-pull)
fi
if [[ "${NOFDB_EVAL_NOFDB_FULL_RPC_SKIP_BUILD:-0}" == "1" ]]; then
  args+=(--skip-build)
fi
if [[ "${NOFDB_EVAL_NOFDB_FULL_RPC_SKIP_PREPARE_NOF:-0}" == "1" ]]; then
  args+=(--skip-prepare-nof)
fi

"$runner" "${args[@]}"

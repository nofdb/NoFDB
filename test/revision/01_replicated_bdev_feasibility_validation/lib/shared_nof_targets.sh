#!/usr/bin/env bash

# Shared NoF target helpers for revision filesystem-backed RocksDB tests.
# This mirrors the stable Eval04 storage topology: every frontend owns a local
# split child in the colocated SPDK target and attaches matching remote split
# children over NVMe-oF.

revision_bool_enabled() {
  case "${1:-}" in
    1|true|TRUE|yes|YES|on|ON)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

revision_shell_q() {
  printf '%q' "$1"
}

revision_join_csv() {
  local IFS=,
  printf '%s' "$*"
}

revision_eval_config_array_csv() {
  local array_name="$1"
  local repo_root="${REPO_ROOT:-}"
  local config_path
  if [[ -z "$repo_root" ]]; then
    repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
  fi
  config_path="${repo_root}/setup/evaluation/config.cloudlab"
  (
    set -euo pipefail
    # shellcheck source=/dev/null
    source "$config_path"
    eval 'values=("${'"$array_name"'[@]}")'
    IFS=,
    printf '%s\n' "${values[*]}"
  )
}

revision_active_node_index_for_alias() {
  local alias="$1"
  local idx
  for idx in "${!NOFDB_REVISION_ACTIVE_NODE_ALIASES[@]}"; do
    if [[ "${NOFDB_REVISION_ACTIVE_NODE_ALIASES[$idx]}" == "$alias" ]]; then
      printf '%s\n' "$idx"
      return 0
    fi
  done
  return 1
}

revision_manifest_node_index_for_alias() {
  local alias="$1"
  local active_idx node_name
  active_idx="$(revision_active_node_index_for_alias "$alias")" || return 1
  node_name="${NOFDB_REVISION_ACTIVE_NODE_NAMES[$active_idx]:-}"
  if [[ "$node_name" =~ ^node([0-9]+)$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi
  return 1
}

revision_baseline_manifest_node_indices_csv() {
  local idx alias node_idx
  local values=()
  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    node_idx="$(revision_manifest_node_index_for_alias "$alias")" || {
      echo "ERROR: cannot map ${alias} to manifest node index" >&2
      return 1
    }
    values+=("$node_idx")
  done
  revision_join_csv "${values[@]}"
}

revision_primary_baseline_index() {
  local idx alias
  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    if [[ "$alias" == "$NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS" ]]; then
      printf '%s\n' "$idx"
      return 0
    fi
  done
  return 1
}

revision_shared_target_sock() {
  local idx="$1"
  printf '/var/tmp/nofdb-smoke-spdk-%s.sock\n' "$idx"
}

revision_shared_target_local_bdev() {
  local idx="$1"
  printf 'NVMe%sn1p%s\n' "$idx" "$idx"
}

revision_controller_from_bdev() {
  local bdev="$1"
  if [[ "$bdev" =~ ^(.*)n[0-9]+(p[0-9]+)?$ ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
    return 0
  fi
  echo "ERROR: cannot derive controller name from bdev=${bdev}" >&2
  return 1
}

revision_shared_remote_nsid_for_split() {
  local target_idx="$1"
  local local_idx="$2"
  if [[ "$local_idx" -lt "$target_idx" ]]; then
    printf '%s\n' "$((local_idx + 1))"
  elif [[ "$local_idx" -gt "$target_idx" ]]; then
    printf '%s\n' "$local_idx"
  else
    echo "ERROR: local_idx=${local_idx} is not remote from target_idx=${target_idx}" >&2
    return 1
  fi
}

revision_shared_target_rdma_device() {
  local idx alias rdma_dev expected=""
  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    rdma_dev="$(nofdb_revision_internal_rdma_dev_for_alias "$alias")" || return 1
    if [[ -z "$expected" ]]; then
      expected="$rdma_dev"
    elif [[ "$rdma_dev" != "$expected" ]]; then
      echo "ERROR: shared NoF target mode requires a common RDMA device name; ${alias} has ${rdma_dev}, expected ${expected}" >&2
      return 1
    fi
  done
  printf '%s\n' "$expected"
}

revision_shared_prepare_env() {
  local target_log_root="$1"
  local target_count="$2"
  local server_hosts_csv server_ips_csv server_node_indices_csv rdma_device shm_id
  local node_data_devices_csv node_data_bdfs_csv
  server_hosts_csv="$(revision_join_csv "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[@]:0:target_count}")"
  server_ips_csv="$(revision_join_csv "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[@]:0:target_count}")"
  server_node_indices_csv="$(revision_baseline_manifest_node_indices_csv)"
  node_data_devices_csv="$(revision_eval_config_array_csv NOFDB_EVAL_NODE_DATA_DEVICES)"
  node_data_bdfs_csv="$(revision_eval_config_array_csv NOFDB_EVAL_NODE_DATA_BDFS)"
  rdma_device="$(revision_shared_target_rdma_device)"
  shm_id="${NOFDB_REVISION_SHARED_NOF_SPDK_SHM_ID:-230}"

  printf 'NOFDB_PREPARE_REMOTE_REPO_OVERRIDE=%s ' "$(revision_shell_q "$NOFDB_REVISION_REMOTE_REPO")"
  printf 'NOFDB_PREPARE_SETUP_BASE_OVERRIDE=%s ' "$(revision_shell_q "$NOFDB_REVISION_HOME")"
  printf 'NOFDB_PREPARE_OUTPUT_ROOT_OVERRIDE=%s ' "$(revision_shell_q "$NOFDB_REVISION_OUTPUT_ROOT")"
  printf 'NOFDB_PREPARE_SPDK_ROOT_OVERRIDE=%s ' "$(revision_shell_q "$NOFDB_REVISION_SPDK_ROOT")"
  printf 'NOFDB_PREPARE_SPDK_COMMON_SH_OVERRIDE=%s ' "$(revision_shell_q "${NOFDB_REVISION_REMOTE_REPO}/setup/evaluation/spdk/spdk_common.sh")"
  printf 'NOFDB_PREPARE_PREWRITE_MOUNT_ROOT_OVERRIDE=%s ' "$(revision_shell_q "${NOFDB_REVISION_PREWRITE_MOUNT_ROOT:-/users/${NOFDB_REVISION_USER}/prewrite_scratch}")"
  printf 'NOFDB_PREPARE_NODE_DATA_DEVICES_CSV=%s ' "$(revision_shell_q "$node_data_devices_csv")"
  printf 'NOFDB_PREPARE_NODE_DATA_BDFS_CSV=%s ' "$(revision_shell_q "$node_data_bdfs_csv")"
  printf 'NOFDB_PREPARE_CLIENT_OVERRIDE=%s ' "$(revision_shell_q "$NOFDB_REVISION_CLIENT_HOST")"
  printf 'NOFDB_PREPARE_SERVER_HOSTS_CSV=%s ' "$(revision_shell_q "$server_hosts_csv")"
  printf 'NOFDB_PREPARE_SERVER_IPS_CSV=%s ' "$(revision_shell_q "$server_ips_csv")"
  printf 'NOFDB_PREPARE_SERVER_NODE_INDICES_CSV=%s ' "$(revision_shell_q "$server_node_indices_csv")"
  printf 'NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE=%s ' "0"
  printf 'NOFDB_SMOKE_INTERNAL_KEY=%s ' "$(revision_shell_q "/users/${NOFDB_REVISION_USER}/.ssh/nofdb_internal_ed25519")"
  printf 'NOFDB_SMOKE_ALLOW_UNMOUNT_PREWRITE=%s ' "1"
  printf 'NOFDB_SMOKE_ALLOW_UNMOUNT_DATA_MOUNTS=%s ' "1"
  printf 'NOFDB_SMOKE_ALLOW_WIPE_SIGNATURES=%s ' "1"
  printf 'NOFDB_SMOKE_ALLOW_CLEAN_KERNEL_NVMET=%s ' "1"
  printf 'NOFDB_SMOKE_TARGET_APP=%s ' "spdk_tgt"
  printf 'NOFDB_SMOKE_SPDK_SHM_ID=%s ' "$(revision_shell_q "$shm_id")"
  printf 'NOFDB_SMOKE_NVMF_CPU_MASK=%s ' "$(revision_shell_q "${NOFDB_REVISION_SHARED_NOF_TARGET_CPU_MASK:-0x1}")"
  printf 'NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS=%s ' "$(revision_shell_q "${NOFDB_REVISION_SHARED_NOF_RESERVED_CORE_IDS:-}")"
  printf 'NOFDB_SMOKE_NVMF_TRANSPORT=%s ' "rdma"
  printf 'NOFDB_SMOKE_RDMA_ALLOWED_DEVICES=%s ' "$(revision_shell_q "$rdma_device")"
  printf 'NOFDB_SMOKE_NVMF_SPLIT_COUNT=%s ' "$(revision_shell_q "$target_count")"
  printf 'NOFDB_SMOKE_NVMF_SKIP_LOCAL_SPLIT_NS=%s ' "1"
  printf 'NOFDB_SMOKE_TARGET_LOG_ROOT=%s' "$(revision_shell_q "$target_log_root")"
}

revision_start_shared_nof_targets() {
  local target_log_root="$1"
  local target_count="${2:-${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}}"
  local control_host command
  control_host="${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[0]}"
  command="cd $(revision_shell_q "$NOFDB_REVISION_REMOTE_REPO") && env $(revision_shared_prepare_env "$target_log_root" "$target_count") bash $(revision_shell_q "$NOFDB_REVISION_REMOTE_REPO/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") start"
  remote_ssh "$(remote_for_host "$control_host")" "$command"
}

revision_force_kill_shared_nof_targets() {
  local target_count="${1:-${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}}"
  local idx host shm_id kill_command
  shm_id="${NOFDB_REVISION_SHARED_NOF_SPDK_SHM_ID:-230}"
  kill_command="sudo pkill -KILL -f $(revision_shell_q "[s]pdk_tgt -i ${shm_id}") || true; sudo rm -f /var/tmp/nofdb-smoke-spdk-*.sock /var/tmp/spdk*.sock 2>/dev/null || true"
  for ((idx = 0; idx < target_count; idx++)); do
    host="${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[$idx]}"
    timeout 30s ssh ${NOFDB_REVISION_SSH_OPTS:-} "$(remote_for_host "$host")" "$kill_command" || \
      echo "WARN: shared NoF force-kill fallback failed host=${host} shm_id=${shm_id}" >&2
  done
}

revision_wait_shared_nof_rdma_active() {
  local target_count="${1:-${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}}"
  local wait_seconds="${NOFDB_REVISION_SHARED_NOF_POST_CLEANUP_RDMA_WAIT_SECONDS:-45}"
  local idx host rdma_dev command
  for ((idx = 0; idx < target_count; idx++)); do
    host="${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[$idx]}"
    rdma_dev="${NOFDB_REVISION_ACTIVE_NODE_INTERNAL_RDMA_DEVS[$idx]}"
    [[ -n "$rdma_dev" ]] || continue
    command="wait_seconds=$(revision_shell_q "$wait_seconds"); rdma_dev=$(revision_shell_q "$rdma_dev"); deadline=\$((SECONDS + wait_seconds)); while (( SECONDS < deadline )); do state=\$(cat /sys/class/infiniband/\${rdma_dev}/ports/1/state 2>/dev/null || true); printf '%s\n' \"\$state\" | grep -Fq ACTIVE && exit 0; sleep 2; done; cat /sys/class/infiniband/\${rdma_dev}/ports/1/state 2>&1 || true; exit 1"
    timeout "$((wait_seconds + 10))s" ssh ${NOFDB_REVISION_SSH_OPTS:-} "$(remote_for_host "$host")" "$command" || \
      echo "WARN: shared NoF RDMA post-cleanup wait failed host=${host} rdma_dev=${rdma_dev}" >&2
  done
}

revision_stop_shared_nof_targets() {
  local target_log_root="$1"
  local target_count="${2:-${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}}"
  local control_host command ssh_timeout stop_mode
  [[ -n "$target_log_root" ]] || return 0
  stop_mode="${NOFDB_REVISION_SHARED_NOF_STOP_MODE:-prepare}"
  case "$stop_mode" in
    force_kill|kill)
      revision_force_kill_shared_nof_targets "$target_count"
      return 0
      ;;
  esac
  control_host="${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[0]}"
  ssh_timeout="${NOFDB_REVISION_SHARED_NOF_STOP_SSH_TIMEOUT_SECONDS:-180}"
  command="cd $(revision_shell_q "$NOFDB_REVISION_REMOTE_REPO") && timeout 120s env $(revision_shared_prepare_env "$target_log_root" "$target_count") bash $(revision_shell_q "$NOFDB_REVISION_REMOTE_REPO/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") stop"
  if ! timeout "${ssh_timeout}s" ssh ${NOFDB_REVISION_SSH_OPTS:-} "$(remote_for_host "$control_host")" "$command"; then
    echo "WARN: shared NoF target stop timed out or failed control_host=${control_host} timeout_seconds=${ssh_timeout}" >&2
    revision_force_kill_shared_nof_targets "$target_count"
  fi
}

revision_shared_bdev_names_csv() {
  local prefix="$1"
  local local_idx="$2"
  local rf="$3"
  local topology_count="$4"
  local replica_idx target_idx base_bdev controller_name
  local values=("ReplicatedBdev0")
  for ((replica_idx = 0; replica_idx < rf; replica_idx++)); do
    target_idx=$(((local_idx + replica_idx) % topology_count))
    if [[ "$target_idx" -eq "$local_idx" ]]; then
      base_bdev="$(revision_shared_target_local_bdev "$local_idx")"
    else
      controller_name="${prefix}RepNvmf$((target_idx + 1))"
      base_bdev="${controller_name}n$(revision_shared_remote_nsid_for_split "$target_idx" "$local_idx")"
    fi
    values+=("$base_bdev")
  done
  revision_join_csv "${values[@]}"
}

revision_build_shared_replicated_bdev_json() {
  local prefix="$1"
  local client_ip="$2"
  local local_idx="$3"
  local rf="${4:-${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}}"
  local topology_count="${5:-${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}}"
  local enable_trace="${6:-false}"
  local trace_sample_rate="${7:-1}"
  local trace_max_events="${8:-200000}"
  local local_bdf="${9:-}"
  local replica_idx target_idx controller_name target_ip nqn host_svcid base_bdev
  local controller_bdev split_count
  local base_bdevs="" preferred

  cat <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
JSON
  for ((replica_idx = 0; replica_idx < rf; replica_idx++)); do
    target_idx=$(((local_idx + replica_idx) % topology_count))
    if [[ "$target_idx" -eq "$local_idx" ]]; then
      base_bdev="$(revision_shared_target_local_bdev "$local_idx")"
      if [[ -n "$local_bdf" ]]; then
        controller_name="$(revision_controller_from_bdev "$base_bdev")"
        controller_bdev="${controller_name}n1"
        cat <<JSON
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "PCIe",
            "traddr": "${local_bdf}"
          }
        },
JSON
        if [[ "$topology_count" -gt 1 ]]; then
          split_count="$topology_count"
          cat <<JSON
        {
          "method": "bdev_split_create",
          "params": {
            "base_bdev": "${controller_bdev}",
            "split_count": ${split_count}
          }
        },
JSON
        fi
      fi
      preferred="$base_bdev"
      if [[ -n "$base_bdevs" ]]; then
        base_bdevs+=", "
      fi
      base_bdevs+="\"${base_bdev}\""
      continue
    fi
    controller_name="${prefix}RepNvmf$((target_idx + 1))"
    target_ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$target_idx]}"
    nqn="nqn.2024-12.io.spdk:${target_idx}"
    host_svcid="$((NOFDB_REVISION_NVMF_HOST_PORT_BASE + 80 + target_idx + 1))"
    base_bdev="${controller_name}n$(revision_shared_remote_nsid_for_split "$target_idx" "$local_idx")"
    if [[ -n "$base_bdevs" ]]; then
      base_bdevs+=", "
    fi
    base_bdevs+="\"${base_bdev}\""
    cat <<JSON
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "rdma",
            "adrfam": "IPv4",
            "traddr": "${target_ip}",
            "trsvcid": "4420",
            "subnqn": "${nqn}",
            "hostaddr": "${client_ip}",
            "hostsvcid": "${host_svcid}"
          }
        },
JSON
  done
  cat <<JSON
        {
          "method": "bdev_replicated_create",
          "params": {
            "name": "ReplicatedBdev0",
            "base_bdevs": [${base_bdevs}],
            "preferred_read_replica": "${preferred}",
            "enable_metrics": true,
            "enable_attribution_monitor": true,
            "collect_latency": true,
            "enable_trace": ${enable_trace},
            "trace_sample_rate": ${trace_sample_rate},
            "trace_max_events": ${trace_max_events}
          }
        },
        {
          "method": "bdev_wait_for_examine"
        }
      ]
    }
  ]
}
JSON
}

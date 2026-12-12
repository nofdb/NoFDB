#!/usr/bin/env bash

set -euo pipefail

MODE="${1:-start}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NOFDB_SMOKE_SPDK_SHM_ID_OVERRIDE="${NOFDB_SMOKE_SPDK_SHM_ID:-}"
NOFDB_SMOKE_NVMF_TRANSPORT_OVERRIDE="${NOFDB_SMOKE_NVMF_TRANSPORT:-}"
NOFDB_SMOKE_NVMF_EXTRA_PORTS_OVERRIDE="${NOFDB_SMOKE_NVMF_EXTRA_PORTS:-}"
source "$SCRIPT_DIR/config.cloudlab"
if [[ -n "$NOFDB_SMOKE_SPDK_SHM_ID_OVERRIDE" ]]; then
  NOFDB_SMOKE_SPDK_SHM_ID="$NOFDB_SMOKE_SPDK_SHM_ID_OVERRIDE"
fi
if [[ -n "$NOFDB_SMOKE_NVMF_TRANSPORT_OVERRIDE" ]]; then
  NOFDB_SMOKE_NVMF_TRANSPORT="$NOFDB_SMOKE_NVMF_TRANSPORT_OVERRIDE"
fi
if [[ -n "$NOFDB_SMOKE_NVMF_EXTRA_PORTS_OVERRIDE" ]]; then
  NOFDB_SMOKE_NVMF_EXTRA_PORTS="$NOFDB_SMOKE_NVMF_EXTRA_PORTS_OVERRIDE"
fi

if [[ -n "${NOFDB_PREPARE_CLIENT_OVERRIDE:-}" ]]; then
  NOFDB_EVAL_CLIENT="$NOFDB_PREPARE_CLIENT_OVERRIDE"
fi
if [[ -n "${NOFDB_PREPARE_REMOTE_REPO_OVERRIDE:-}" ]]; then
  NOFDB_EVAL_REMOTE_REPO="$NOFDB_PREPARE_REMOTE_REPO_OVERRIDE"
fi
if [[ -n "${NOFDB_PREPARE_SETUP_BASE_OVERRIDE:-}" ]]; then
  NOFDB_EVAL_SETUP_BASE="$NOFDB_PREPARE_SETUP_BASE_OVERRIDE"
  NOFDB_EVAL_HOME="$NOFDB_PREPARE_SETUP_BASE_OVERRIDE"
fi
if [[ -n "${NOFDB_PREPARE_OUTPUT_ROOT_OVERRIDE:-}" ]]; then
  NOFDB_EVAL_OUTPUT_ROOT="$NOFDB_PREPARE_OUTPUT_ROOT_OVERRIDE"
fi
if [[ -n "${NOFDB_PREPARE_SPDK_ROOT_OVERRIDE:-}" ]]; then
  NOFDB_EVAL_SPDK_ROOT="$NOFDB_PREPARE_SPDK_ROOT_OVERRIDE"
fi
if [[ -n "${NOFDB_PREPARE_SPDK_COMMON_SH_OVERRIDE:-}" ]]; then
  NOFDB_EVAL_SPDK_COMMON_SH="$NOFDB_PREPARE_SPDK_COMMON_SH_OVERRIDE"
fi
if [[ -n "${NOFDB_PREPARE_PREWRITE_MOUNT_ROOT_OVERRIDE:-}" ]]; then
  NOFDB_EVAL_PREWRITE_MOUNT_ROOT="$NOFDB_PREPARE_PREWRITE_MOUNT_ROOT_OVERRIDE"
fi
if [[ -n "${NOFDB_PREPARE_NODE_DATA_DEVICES_CSV:-}" ]]; then
  IFS=',' read -r -a NOFDB_EVAL_NODE_DATA_DEVICES <<< "$NOFDB_PREPARE_NODE_DATA_DEVICES_CSV"
fi
if [[ -n "${NOFDB_PREPARE_NODE_DATA_BDFS_CSV:-}" ]]; then
  IFS=',' read -r -a NOFDB_EVAL_NODE_DATA_BDFS <<< "$NOFDB_PREPARE_NODE_DATA_BDFS_CSV"
fi
if [[ -n "${NOFDB_PREPARE_SERVER_HOSTS_CSV:-}" ]]; then
  IFS=',' read -r -a NOFDB_EVAL_SERVERS <<< "$NOFDB_PREPARE_SERVER_HOSTS_CSV"
fi
if [[ -n "${NOFDB_PREPARE_SERVER_IPS_CSV:-}" ]]; then
  IFS=',' read -r -a NOFDB_EVAL_SERVER_IPS <<< "$NOFDB_PREPARE_SERVER_IPS_CSV"
fi
if [[ -n "${NOFDB_PREPARE_SERVER_NODE_INDICES_CSV:-}" ]]; then
  IFS=',' read -r -a NOFDB_SMOKE_SERVER_NODE_INDICES <<< "$NOFDB_PREPARE_SERVER_NODE_INDICES_CSV"
fi
if [[ -n "${NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE:-}" ]]; then
  NOFDB_SMOKE_SKIP_COLOCATED_TARGET_NVMF="$NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE"
fi

if [[ "$MODE" != "start" && "$MODE" != "stop" ]]; then
  echo "usage: prepare_nof_smoke_env.sh <start|stop>" >&2
  exit 2
fi

target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT:-${NOFDB_EVAL_OUTPUT_ROOT}/nofdb_verification_smoke/prepare_nof_targets}"
client_log_dir="${target_log_root}/client"
mkdir -p "$client_log_dir"

if [[ "$MODE" == "start" ]]; then
  client_is_target=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    if [[ "$server" == "$NOFDB_EVAL_CLIENT" ]]; then
      client_is_target=1
      break
    fi
  done

  if [[ "$client_is_target" == "1" ]]; then
    {
      echo "client ${NOFDB_EVAL_CLIENT} is colocated with a target;"
      echo "target preparation will apply NOFDB_EVAL_SPDK_HUGEPAGES."
    } >"${client_log_dir}/hugepages.log"
  else
    client_hugepages="${NOFDB_EVAL_CLIENT_SPDK_HUGEPAGES:-16384}"
    sudo sysctl -w "vm.nr_hugepages=${client_hugepages}" \
      >"${client_log_dir}/hugepages.log" 2>&1
    grep -H . /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages \
      >"${client_log_dir}/hugepages_status.log" 2>&1 || true
  fi
fi

exec bash "${SCRIPT_DIR}/prepare_nof_targets.sh" "$MODE"

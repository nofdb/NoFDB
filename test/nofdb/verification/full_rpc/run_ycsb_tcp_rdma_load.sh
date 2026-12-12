#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/../../../.." && pwd)"
config_path="$repo_root/test/nofdb/verification/smoke/config.cloudlab"
run_id="$(date -u +%Y%m%d_%H%M%S)_opt14_full_rpc"
case_filter="both"
skip_pull=0
skip_build=0
skip_prepare_nof=0

usage() {
  cat <<USAGE
usage: $0 [--run-id ID] [--case tcp|rdma|both] [--skip-pull] [--skip-build] [--skip-prepare-nof]

Runs the OPT-0014 full NoFDB RPC YCSB test on CloudLab.
The script never builds or runs NoFDB locally.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      config_path="$2"
      shift 2
      ;;
    --run-id)
      run_id="$2"
      shift 2
      ;;
    --case)
      case_filter="$2"
      shift 2
      ;;
    --skip-pull)
      skip_pull=1
      shift
      ;;
    --skip-build)
      skip_build=1
      shift
      ;;
    --skip-prepare-nof)
      skip_prepare_nof=1
      shift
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

case "$case_filter" in
  tcp|rdma|both)
    ;;
  *)
    echo "--case must be tcp, rdma, or both" >&2
    exit 2
    ;;
esac

source "$config_path"

export NOFDB_EVAL_REPO_ROOT="$repo_root"
export NOFDB_EVAL_EXPERIMENT_ID="nofdb_opt14_full_rpc"
export NOFDB_EVAL_RUN_ID="$run_id"
export NOFDB_EVAL_TEST_DIR="$repo_root/test/nofdb/verification/full_rpc"
export NOFDB_EVAL_DATA_DIR="$repo_root/data/nofdb/verification/full_rpc"
export NOFDB_EVAL_PLOT_DIR="$repo_root/plot/nofdb/verification/full_rpc"
export NOFDB_EVAL_RAW_DIR="$NOFDB_EVAL_DATA_DIR/raw/$run_id"
export NOFDB_EVAL_NORMALIZED_DIR="$NOFDB_EVAL_DATA_DIR/normalized/$run_id"
export NOFDB_EVAL_METRICS_DIR="$NOFDB_EVAL_DATA_DIR/metrics/$run_id"
export NOFDB_EVAL_FIGURE_DIR="$NOFDB_EVAL_PLOT_DIR/figures/$run_id"
export NOFDB_EVAL_TABLE_DIR="$NOFDB_EVAL_PLOT_DIR/tables/$run_id"

# Full-RPC topology: node0 is the YCSB client; node1-node3 each run one NoFDB
# full-RPC server process and one owner by default. The NoF targets also live
# on node1-node3. Transport is explicit per case: TCP means RPC TCP plus
# NVMe-oF TCP; RDMA means RPC RDMA plus NVMe-oF RDMA.
NOFDB_FULL_RPC_YCSB_CLIENT="${NOFDB_EVAL_NODES[0]}"
NOFDB_FULL_RPC_YCSB_CLIENT_IP="${NOFDB_EVAL_NODE_INTERNAL_IPS[0]}"
NOFDB_FULL_RPC_SERVER_HOSTS=("${NOFDB_EVAL_SERVERS[@]}")
NOFDB_FULL_RPC_SERVER_IPS=("${NOFDB_EVAL_SERVER_IPS[@]}")
NOFDB_FULL_RPC_SERVER_COUNT="${#NOFDB_FULL_RPC_SERVER_HOSTS[@]}"
NOFDB_FULL_RPC_OWNER_THREADS="${NOFDB_FULL_RPC_OWNER_THREADS:-1}"
NOFDB_FULL_RPC_ROUTE_OWNER_COUNT="$((NOFDB_FULL_RPC_SERVER_COUNT * NOFDB_FULL_RPC_OWNER_THREADS))"
NOFDB_FULL_RPC_CLIENT_THREADS="${NOFDB_FULL_RPC_CLIENT_THREADS:-1}"
NOFDB_FULL_RPC_CLIENT_THREADS_LIST="${NOFDB_FULL_RPC_CLIENT_THREADS_LIST:-1,16}"
NOFDB_FULL_RPC_STAGE="opt14_ycsb_tcp_rdma_load"
NOFDB_FULL_RPC_RECORD_COUNT="${NOFDB_FULL_RPC_RECORD_COUNT:-1000000}"
NOFDB_FULL_RPC_OPERATION_COUNT="${NOFDB_FULL_RPC_OPERATION_COUNT:-1000000}"
NOFDB_FULL_RPC_KV_SIZE="${NOFDB_FULL_RPC_KV_SIZE:-${NOFDB_EVAL_KV_SIZE:-1024}}"
NOFDB_FULL_RPC_KEY_OVERHEAD="${NOFDB_FULL_RPC_KEY_OVERHEAD:-${NOFDB_EVAL_KEY_OVERHEAD:-24}}"
NOFDB_FULL_RPC_FIELD_COUNT="${NOFDB_FULL_RPC_FIELD_COUNT:-${NOFDB_EVAL_FIELD_COUNT:-1}}"
NOFDB_FULL_RPC_LOAD_SECONDS="${NOFDB_FULL_RPC_LOAD_SECONDS:-0}"
NOFDB_FULL_RPC_RUNTIME_SECONDS="${NOFDB_FULL_RPC_RUNTIME_SECONDS:-0}"
NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS="${NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS:-0}"
NOFDB_FULL_RPC_LOAD_ONLY="${NOFDB_FULL_RPC_LOAD_ONLY:-false}"
NOFDB_FULL_RPC_SKIP_LOAD="${NOFDB_FULL_RPC_SKIP_LOAD:-false}"
NOFDB_FULL_RPC_READ_PROPORTION="${NOFDB_FULL_RPC_READ_PROPORTION:-1}"
NOFDB_FULL_RPC_UPDATE_PROPORTION="${NOFDB_FULL_RPC_UPDATE_PROPORTION:-0}"
NOFDB_FULL_RPC_SCAN_PROPORTION="${NOFDB_FULL_RPC_SCAN_PROPORTION:-0}"
NOFDB_FULL_RPC_INSERT_PROPORTION="${NOFDB_FULL_RPC_INSERT_PROPORTION:-0}"
NOFDB_FULL_RPC_REQUEST_DISTRIBUTION="${NOFDB_FULL_RPC_REQUEST_DISTRIBUTION:-uniform}"
NOFDB_FULL_RPC_TIMEOUT_SECONDS="${NOFDB_FULL_RPC_TIMEOUT_SECONDS:-900}"
NOFDB_FULL_RPC_TCP_TIMEOUT_MS="${NOFDB_FULL_RPC_TCP_TIMEOUT_MS:-10000}"
NOFDB_FULL_RPC_TCP_NODELAY="${NOFDB_FULL_RPC_TCP_NODELAY:-true}"
NOFDB_FULL_RPC_TCP_QUICKACK="${NOFDB_FULL_RPC_TCP_QUICKACK:-true}"
NOFDB_FULL_RPC_WAL_BUFFER_SIZE="${NOFDB_FULL_RPC_WAL_BUFFER_SIZE:-1073741824}"
NOFDB_FULL_RPC_RDMA_CQ_DEPTH="${NOFDB_FULL_RPC_RDMA_CQ_DEPTH:-128}"
NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH="${NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH:-64}"
NOFDB_FULL_RPC_RDMA_BUFFER_COUNT="${NOFDB_FULL_RPC_RDMA_BUFFER_COUNT:-64}"
NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE="${NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE:-}"
NOFDB_FULL_RPC_SERVER_RDMA_DEVICE="${NOFDB_FULL_RPC_SERVER_RDMA_DEVICE:-}"
NOFDB_FULL_RPC_SERVER_RDMA_DEVICES_CSV="${NOFDB_FULL_RPC_SERVER_RDMA_DEVICES:-}"
NOFDB_FULL_RPC_SERVER_RDMA_DEVICES=()
NOFDB_FULL_RPC_OWNER_CORE_IDS="${NOFDB_FULL_RPC_OWNER_CORE_IDS:-12}"
NOFDB_FULL_RPC_INITIATOR_CORE_IDS="${NOFDB_FULL_RPC_INITIATOR_CORE_IDS:-1,2,3}"
NOFDB_FULL_RPC_BACKGROUND_CORE_IDS="${NOFDB_FULL_RPC_BACKGROUND_CORE_IDS:-6}"
NOFDB_FULL_RPC_TARGET_RESERVED_CORE_IDS="${NOFDB_FULL_RPC_TARGET_RESERVED_CORE_IDS:-${NOFDB_FULL_RPC_INITIATOR_CORE_IDS},${NOFDB_FULL_RPC_BACKGROUND_CORE_IDS},${NOFDB_FULL_RPC_OWNER_CORE_IDS}}"
NOFDB_FULL_RPC_DB_ROOT="${NOFDB_FULL_RPC_DB_ROOT:-}"
NOFDB_FULL_RPC_CPU_MONITOR="${NOFDB_FULL_RPC_CPU_MONITOR:-0}"
NOFDB_FULL_RPC_CPU_MONITOR_INTERVAL_SECONDS="${NOFDB_FULL_RPC_CPU_MONITOR_INTERVAL_SECONDS:-1}"
NOFDB_FULL_RPC_CPU_MONITOR_MAX_SECONDS="${NOFDB_FULL_RPC_CPU_MONITOR_MAX_SECONDS:-120}"
NOFDB_FULL_RPC_THREAD_MONITOR="${NOFDB_FULL_RPC_THREAD_MONITOR:-0}"
NOFDB_FULL_RPC_THREAD_MONITOR_INTERVAL_SECONDS="${NOFDB_FULL_RPC_THREAD_MONITOR_INTERVAL_SECONDS:-1}"
NOFDB_FULL_RPC_THREAD_MONITOR_MAX_SECONDS="${NOFDB_FULL_RPC_THREAD_MONITOR_MAX_SECONDS:-120}"
NOFDB_FULL_RPC_LATENCY_BREAKDOWN="${NOFDB_FULL_RPC_LATENCY_BREAKDOWN:-0}"
NOFDB_FULL_RPC_LATENCY_SAMPLE_START_OP="${NOFDB_FULL_RPC_LATENCY_SAMPLE_START_OP:-5001}"
NOFDB_FULL_RPC_LATENCY_SAMPLE_COUNT="${NOFDB_FULL_RPC_LATENCY_SAMPLE_COUNT:-2000}"
NOFDB_FULL_RPC_LATENCY_SAMPLE_RATE="${NOFDB_FULL_RPC_LATENCY_SAMPLE_RATE:-1}"
NOFDB_FULL_RPC_SERVER_READY_TIMEOUT_SECONDS="${NOFDB_FULL_RPC_SERVER_READY_TIMEOUT_SECONDS:-180}"
NOFDB_FULL_RPC_FORCE_SOURCE_SYNC="${NOFDB_FULL_RPC_FORCE_SOURCE_SYNC:-0}"
NOFDB_FULL_RPC_CLEAN_BUILD="${NOFDB_FULL_RPC_CLEAN_BUILD:-0}"
NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH="${NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH:-1}"
NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID="${NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID:-100}"
NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE="${NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE:-0}"
NOFDB_FULL_RPC_RPC_REPLICATION_MODE="${NOFDB_FULL_RPC_RPC_REPLICATION_MODE:-0}"

if [[ "$NOFDB_FULL_RPC_SERVER_COUNT" -ne 3 ]]; then
  echo "[nofdb-full-rpc] ERROR: full RPC three-server topology requires exactly 3 servers; got $NOFDB_FULL_RPC_SERVER_COUNT" >&2
  exit 2
fi

NOFDB_EVAL_REMOTE_YCSB_BUILD_DIR="${NOFDB_EVAL_REMOTE_REPO}/build/deps/ycsb-nofdb-full-rpc"
NOFDB_EVAL_YCSB_BINARY="${NOFDB_EVAL_REMOTE_YCSB_BUILD_DIR}/ycsb"

source "$repo_root/test/nofdb/common/cloudlab_common.sh"

full_rpc_log() {
  printf '[nofdb-full-rpc] %s\n' "$*"
}

full_rpc_fail() {
  printf '[nofdb-full-rpc] ERROR: %s\n' "$*" >&2
  exit 2
}

full_rpc_bool_enabled() {
  cloudlab_bool_enabled "${1:-0}"
}

full_rpc_bool_disabled() {
  ! full_rpc_bool_enabled "${1:-0}"
}

full_rpc_cmake_bool() {
  if full_rpc_bool_enabled "${1:-0}"; then
    printf 'ON'
  else
    printf 'OFF'
  fi
}

if full_rpc_bool_enabled "$NOFDB_FULL_RPC_RPC_REPLICATION_MODE"; then
  NOFDB_FULL_RPC_REPLICATION_MODE="rpc_replication"
  NOFDB_FULL_RPC_STORAGE_REPLICA_MODE="local_nvme_only"
elif full_rpc_bool_enabled "$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE"; then
  NOFDB_FULL_RPC_REPLICATION_MODE="wal_buffered_nvmeof"
  NOFDB_FULL_RPC_STORAGE_REPLICA_MODE="wal_buffered_nof"
else
  NOFDB_FULL_RPC_REPLICATION_MODE="default_nvmeof"
  NOFDB_FULL_RPC_STORAGE_REPLICA_MODE="nof_replicated"
fi

full_rpc_client_thread_values() {
  local value
  for value in ${NOFDB_FULL_RPC_CLIENT_THREADS_LIST//,/ }; do
    [[ -n "$value" ]] || continue
    [[ "$value" =~ ^[1-9][0-9]*$ ]] || \
      full_rpc_fail "NOFDB_FULL_RPC_CLIENT_THREADS_LIST has invalid value: $value"
    printf '%s\n' "$value"
  done
}

full_rpc_mode_label() {
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOAD_ONLY"; then
    printf 'load'
  elif full_rpc_bool_enabled "$NOFDB_FULL_RPC_SKIP_LOAD"; then
    printf 'run'
  else
    printf 'load_run'
  fi
}

full_rpc_remote_stage() {
  cloudlab_remote_stage_dir "$NOFDB_FULL_RPC_STAGE"
}

full_rpc_cleanup_server_processes() {
  local host="$1"
  local cleanup_spdk_cmd="sudo -n rm -rf /var/run/dpdk/spdk100 >/dev/null 2>&1 || true"
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH"; then
    cleanup_spdk_cmd=":"
  fi
  cloudlab_ssh_bash "$host" "
set +e
sudo -n pkill -TERM -x nofdb_full_serv >/dev/null 2>&1 || true
pkill -TERM -x nofdb_full_serv >/dev/null 2>&1 || true
for _ in \$(seq 1 30); do
  pgrep -x nofdb_full_serv >/dev/null 2>&1 || break
  sleep 1
done
if pgrep -x nofdb_full_serv >/dev/null 2>&1; then
  echo \"warning: nofdb_full_serv did not exit after SIGTERM; using SIGKILL\" >&2
  sudo -n pkill -KILL -x nofdb_full_serv >/dev/null 2>&1 || true
  pkill -KILL -x nofdb_full_serv >/dev/null 2>&1 || true
fi
${cleanup_spdk_cmd}
"
}

full_rpc_cleanup_ycsb_processes() {
  cloudlab_ssh_bash "$NOFDB_FULL_RPC_YCSB_CLIENT" "
set +e
pkill -TERM -x ycsb >/dev/null 2>&1 || true
for _ in \$(seq 1 10); do
  pgrep -x ycsb >/dev/null 2>&1 || break
  sleep 1
done
if pgrep -x ycsb >/dev/null 2>&1; then
  pkill -KILL -x ycsb >/dev/null 2>&1 || true
fi
" >/dev/null 2>&1 || true
}

full_rpc_for_each_server_idx() {
  local idx
  for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    printf '%s\n' "$idx"
  done
}

full_rpc_owner_ports_for_server() {
  local server_idx="$1"
  cloudlab_server_ports "$server_idx" "$NOFDB_FULL_RPC_OWNER_THREADS"
}

if [[ -z "$NOFDB_FULL_RPC_DB_ROOT" ]]; then
  NOFDB_FULL_RPC_DB_ROOT="$(full_rpc_remote_stage)/db"
fi

full_rpc_owner_ports() {
  full_rpc_owner_ports_for_server 0
}

full_rpc_owner_addrs() {
  local idx ports port local_owner addrs=""
  for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    ports="$(full_rpc_owner_ports_for_server "$idx")"
    local -a __full_rpc_ports=()
    IFS=',' read -r -a __full_rpc_ports <<< "$ports"
    for local_owner in "${!__full_rpc_ports[@]}"; do
      port="${__full_rpc_ports[$local_owner]}"
      if [[ -n "$addrs" ]]; then
        addrs+=","
      fi
      addrs+="${NOFDB_FULL_RPC_SERVER_IPS[$idx]}:${port}"
    done
  done
  printf '%s\n' "$addrs"
}

full_rpc_nof_transport_for_case() {
  local case_name="$1"
  case "$case_name" in
    tcp)
      printf 'tcp\n'
      ;;
    rdma)
      printf 'rdma\n'
      ;;
    *)
      full_rpc_fail "unknown case for NoF transport: $case_name"
      ;;
  esac
}

full_rpc_server_node_index() {
  local server_idx="$1"
  if declare -p NOFDB_SMOKE_SERVER_NODE_INDICES >/dev/null 2>&1; then
    printf '%s\n' "${NOFDB_SMOKE_SERVER_NODE_INDICES[$server_idx]}"
    return 0
  fi

  local host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
  local idx
  for idx in "${!NOFDB_EVAL_NODES[@]}"; do
    if [[ "${NOFDB_EVAL_NODES[$idx]}" == "$host" ]]; then
      printf '%s\n' "$idx"
      return 0
    fi
  done
  full_rpc_fail "cannot map full RPC server[$server_idx]=$host to a CloudLab node index"
}

full_rpc_server_data_bdf() {
  local server_idx="$1"
  local node_idx
  node_idx="$(full_rpc_server_node_index "$server_idx")"
  local bdf="${NOFDB_EVAL_NODE_DATA_BDFS[$node_idx]:-${NOFDB_EVAL_DATA_SSD_BDF:-}}"
  if [[ -z "$bdf" || "$bdf" == "per-node" ]]; then
    full_rpc_fail "missing data BDF for server[$server_idx] node index $node_idx"
  fi
  printf '%s\n' "$bdf"
}

full_rpc_nof_server_addrs() {
  local nvmf_transport="${1:-rdma}"
  local local_server_idx="${2:-}"
  local idx addrs=""
  case "$nvmf_transport" in
    tcp|rdma)
      ;;
    *)
      full_rpc_fail "NoF transport must be tcp or rdma; got $nvmf_transport"
      ;;
  esac
  if [[ "$NOFDB_FULL_RPC_REPLICATION_MODE" == "rpc_replication" ]]; then
    [[ -n "$local_server_idx" ]] || \
      full_rpc_fail "rpc_replication requires local server index for local-only NoF addr"
    printf '%s,trtype:PCIe traddr:%s\n' "$local_server_idx" \
      "$(full_rpc_server_data_bdf "$local_server_idx")"
    return 0
  fi
  for idx in "${!NOFDB_FULL_RPC_SERVER_IPS[@]}"; do
    if [[ -n "$addrs" ]]; then
      addrs+="|"
    fi
    if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH" &&
       [[ -n "$local_server_idx" && "$idx" == "$local_server_idx" ]]; then
      addrs+="${idx},trtype:PCIe traddr:$(full_rpc_server_data_bdf "$idx")"
    else
      addrs+="${idx},trtype:${nvmf_transport} adrfam:IPv4 traddr:${NOFDB_FULL_RPC_SERVER_IPS[$idx]} trsvcid:4420 subnqn:nqn.2024-12.io.spdk:${idx}"
    fi
  done
  printf '%s\n' "$addrs"
}

full_rpc_replica_owner_addrs_for_server() {
  local local_server_idx="$1"
  local local_owner remote_idx ports port group result=""
  for ((local_owner = 0; local_owner < NOFDB_FULL_RPC_OWNER_THREADS; local_owner++)); do
    group=""
    for remote_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
      [[ "$remote_idx" != "$local_server_idx" ]] || continue
      ports="$(full_rpc_owner_ports_for_server "$remote_idx")"
      local -a __full_rpc_ports=()
      IFS=',' read -r -a __full_rpc_ports <<< "$ports"
      port="${__full_rpc_ports[$local_owner]:-}"
      [[ -n "$port" ]] || \
        full_rpc_fail "missing owner port for server=$remote_idx owner=$local_owner"
      if [[ -n "$group" ]]; then
        group+=","
      fi
      group+="${NOFDB_FULL_RPC_SERVER_IPS[$remote_idx]}:${port}"
    done
    if [[ -n "$result" ]]; then
      result+=";"
    fi
    result+="$group"
  done
  printf '%s\n' "$result"
}

full_rpc_internal_ips_csv() {
  local -a ips=("$NOFDB_FULL_RPC_YCSB_CLIENT_IP" "${NOFDB_FULL_RPC_SERVER_IPS[@]}")
  local IFS=,
  printf '%s\n' "${ips[*]}"
}

full_rpc_case_enabled() {
  local case_name="$1"
  [[ "$case_filter" == "both" || "$case_filter" == "$case_name" ]]
}

full_rpc_detect_rdma_device_for_ip() {
  local host="$1"
  local ip="$2"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
target_ip=$(cloudlab_q "$ip")
for ib_path in /sys/class/infiniband/*; do
  [[ -e \"\$ib_path\" ]] || continue
  ib_dev=\"\${ib_path##*/}\"
  for net_path in \"\$ib_path\"/device/net/*; do
    [[ -e \"\$net_path\" ]] || continue
    net_dev=\"\${net_path##*/}\"
    if ip -o -4 addr show dev \"\$net_dev\" | grep -q \"inet \$target_ip/\"; then
      printf '%s\n' \"\$ib_dev\"
      exit 0
    fi
  done
done
exit 1
" | head -n 1
}

full_rpc_configure_rdma_devices() {
  local idx
  if [[ -z "$NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE" ]]; then
    NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE="$(
      full_rpc_detect_rdma_device_for_ip \
        "$NOFDB_FULL_RPC_YCSB_CLIENT" "$NOFDB_FULL_RPC_YCSB_CLIENT_IP"
    )" || full_rpc_fail "failed to detect client RDMA device for $NOFDB_FULL_RPC_YCSB_CLIENT_IP on $NOFDB_FULL_RPC_YCSB_CLIENT"
  fi
  NOFDB_FULL_RPC_SERVER_RDMA_DEVICES=()
  if [[ -n "$NOFDB_FULL_RPC_SERVER_RDMA_DEVICES_CSV" ]]; then
    IFS=',' read -r -a NOFDB_FULL_RPC_SERVER_RDMA_DEVICES <<< "$NOFDB_FULL_RPC_SERVER_RDMA_DEVICES_CSV"
    [[ "${#NOFDB_FULL_RPC_SERVER_RDMA_DEVICES[@]}" -eq "$NOFDB_FULL_RPC_SERVER_COUNT" ]] || \
      full_rpc_fail "NOFDB_FULL_RPC_SERVER_RDMA_DEVICES must have $NOFDB_FULL_RPC_SERVER_COUNT entries"
  elif [[ -n "$NOFDB_FULL_RPC_SERVER_RDMA_DEVICE" ]]; then
    for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
      NOFDB_FULL_RPC_SERVER_RDMA_DEVICES[$idx]="$NOFDB_FULL_RPC_SERVER_RDMA_DEVICE"
    done
  else
    for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
      NOFDB_FULL_RPC_SERVER_RDMA_DEVICES[$idx]="$(
        full_rpc_detect_rdma_device_for_ip \
          "${NOFDB_FULL_RPC_SERVER_HOSTS[$idx]}" "${NOFDB_FULL_RPC_SERVER_IPS[$idx]}"
      )" || full_rpc_fail "failed to detect server RDMA device for ${NOFDB_FULL_RPC_SERVER_IPS[$idx]} on ${NOFDB_FULL_RPC_SERVER_HOSTS[$idx]}"
    done
  fi
  [[ -n "$NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE" ]] || \
    full_rpc_fail "empty full RPC client RDMA device"
  for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    [[ -n "${NOFDB_FULL_RPC_SERVER_RDMA_DEVICES[$idx]:-}" ]] || \
      full_rpc_fail "empty full RPC server RDMA device for server $idx"
  done
  full_rpc_log "client RDMA device=$NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE"
  for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    full_rpc_log "server[$idx] RDMA device=${NOFDB_FULL_RPC_SERVER_RDMA_DEVICES[$idx]}"
  done
}

full_rpc_source_hosts() {
  local seen="" host
  for host in "$NOFDB_EVAL_CLIENT" "$NOFDB_FULL_RPC_YCSB_CLIENT" "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    case " $seen " in
      *" $host "*)
        ;;
      *)
        seen+=" $host"
        printf '%s\n' "$host"
        ;;
    esac
  done
}

full_rpc_collect_stage_outputs() {
  local stage="$1"
  local remote_stage local_stage host seen=""
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"
  local -a hosts=("$NOFDB_FULL_RPC_YCSB_CLIENT" "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}")
  for host in "${hosts[@]}"; do
    case " $seen " in
      *" $host "*)
        continue
        ;;
    esac
    seen+=" $host"
    if cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$remote_stage") ]]"; then
      mkdir -p "$local_stage/$host"
      cloudlab_ssh_opts_array
      ssh -n "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_target "$host")" "
cd $(cloudlab_q "$remote_stage")
LC_ALL=C find . -maxdepth 5 -type f -size +16M -printf '%s %p\n' > .large_files.txt || true
LC_ALL=C find . -maxdepth 5 -type f \\( \
  \\( \\( -name '*.log' -o -name '*.out' -o -name '*.err' \\) -size -16M \\) -o \
  -name '*.export.log' -o \
  -name '*.csv' -o \
  -name '*.tsv' -o \
  -name '*.pid' -o \
  -name '*.meta' -o \
  -name '*.json' -o \
  -name '*.txt' -o \
  -name '.large_files.txt' -o \
  -name '*.spec' \
\\) -print0 | LC_ALL=C tar --null -T - -cf -
" | LC_ALL=C tar -xf - -C "$local_stage/$host"
    fi
  done
}

full_rpc_sync_remote_repo() {
  local repo all_git host
  repo="$(cloudlab_remote_repo)"
  all_git=1
  while IFS= read -r host; do
    if ! cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$repo/.git") ]]"; then
      all_git=0
    fi
  done < <(full_rpc_source_hosts)
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_FORCE_SOURCE_SYNC"; then
    full_rpc_log "forcing local source closure sync; remote git pull is bypassed"
    all_git=0
  fi
  if [[ "$all_git" -eq 1 ]]; then
    while IFS= read -r host; do
      cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
cd \"\$repo\"
git pull --ff-only
git submodule sync deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb
git submodule update --init deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb
git status --short
git submodule status deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb
"
    done < <(full_rpc_source_hosts)
    return 0
  fi

  full_rpc_log "remote source has no .git; syncing local source closure"
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
mkdir -p \"\$repo/src\" \"\$repo/deps/ycsb-nofdb\" \"\$repo/test/nofdb/verification\" \"\$repo/test/nofdb/common\"
rm -rf \"\$repo/src/rpc/brpc\" \"\$repo/src/proto\" \"\$repo/test/nofdb/verification/full_rpc\"
"
  done < <(full_rpc_source_hosts)
  full_rpc_push_source_path src/rpc/brpc
  full_rpc_push_source_path src/proto
  full_rpc_push_source_path test/nofdb/verification/full_rpc
  full_rpc_push_source_path test/nofdb/common
  full_rpc_push_source_path test/nofdb/verification/smoke/config.cloudlab
  full_rpc_push_source_path test/nofdb/verification/smoke/prepare_nof_smoke_env.sh
  full_rpc_push_source_path test/nofdb/verification/smoke/prepare_nof_targets.sh
  full_rpc_push_source_path setup/evaluation/spdk/spdk_common.sh
  full_rpc_push_source_path setup/evaluation/check_global_policy.sh
  full_rpc_push_source_path setup/evaluation/build_common_deps.sh
  full_rpc_push_source_path setup/evaluation/install_common_build_deps.sh
  full_rpc_push_source_path deps/brpc-nofdb
  full_rpc_push_source_path deps/rocksdb-nofdb \
    --exclude deps/rocksdb-nofdb/.git \
    --exclude deps/rocksdb-nofdb/build
  full_rpc_push_source_path deps/ycsb-nofdb \
    --exclude deps/ycsb-nofdb/.git \
    --exclude deps/ycsb-nofdb/build
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
find \
  \"\$repo/src/rpc/brpc\" \
  \"\$repo/src/proto\" \
  \"\$repo/deps/ycsb-nofdb/db/merged_backends/full_nofdb\" \
  -type f -exec touch {} +
touch \"\$repo/deps/ycsb-nofdb/CMakeLists.txt\" \
      \"\$repo/deps/ycsb-nofdb/ycsbc.cc\" \
      \"\$repo/deps/ycsb-nofdb/db/db_factory.cc\"
"
  done < <(full_rpc_source_hosts)
}

full_rpc_push_source_path() {
  local path="$1" host
  shift
  local repo
  local -a tar_extra_args=("$@")
  repo="$(cloudlab_remote_repo)"
  [[ -e "$repo_root/$path" ]] || full_rpc_fail "missing local source path: $path"
  full_rpc_log "sync source path: $path"
  cloudlab_ssh_opts_array
  while IFS= read -r host; do
    if [[ "${#tar_extra_args[@]}" -gt 0 ]]; then
      LC_ALL=C COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata "${tar_extra_args[@]}" -C "$repo_root" -cf - "$path"
    else
      LC_ALL=C COPYFILE_DISABLE=1 tar --no-xattrs --no-mac-metadata -C "$repo_root" -cf - "$path"
    fi |
      ssh "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_target "$host")" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
mkdir -p \"\$repo\"
tar -C \"\$repo\" -xf -
"
  done < <(full_rpc_source_hosts)
}

full_rpc_build_common_deps() {
  local repo setup_base deps_prefix build_root brpc_build_dir jobs host
  repo="$(cloudlab_remote_repo)"
  setup_base="$(cloudlab_scalar NOFDB_EVAL_SETUP_BASE "$NOFDB_EVAL_HOME")"
  deps_prefix="$(cloudlab_scalar NOFDB_EVAL_DEPS_PREFIX "${repo}/build/prefix/common")"
  build_root="$(cloudlab_scalar NOFDB_EVAL_COMMON_DEPS_BUILD_ROOT "${repo}/build/deps")"
  brpc_build_dir="$(cloudlab_scalar NOFDB_EVAL_BRPC_COMMON_BUILD_DIR "${build_root}/brpc-nofdb-common")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"

  while IFS= read -r host; do
    full_rpc_log "build common deps on $host"
    cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
setup_base=$(cloudlab_q "$setup_base")
deps_prefix=$(cloudlab_q "$deps_prefix")
build_root=$(cloudlab_q "$build_root")
brpc_build_dir=$(cloudlab_q "$brpc_build_dir")
jobs=$(cloudlab_q "$jobs")
export NOFDB_EVAL_SETUP_BASE=\"\$setup_base\"
export NOFDB_EVAL_REMOTE_REPO=\"\$repo\"
export NOFDB_EVAL_DEPS_PREFIX=\"\$deps_prefix\"
export NOFDB_EVAL_COMMON_DEPS_BUILD_ROOT=\"\$build_root\"
export NOFDB_EVAL_BRPC_COMMON_BUILD_DIR=\"\$brpc_build_dir\"
export NOFDB_EVAL_BUILD_JOBS=\"\$jobs\"
bash \"\$repo/setup/evaluation/build_common_deps.sh\"
"
  done < <(full_rpc_source_hosts)
}

full_rpc_build_rocksdb_nofdb() {
  local repo source_dir build_dir deps_prefix spdk_root brpc_root jobs host
  repo="$(cloudlab_remote_repo)"
  source_dir="${repo}/deps/rocksdb-nofdb"
  build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb")"
  deps_prefix="$(cloudlab_scalar NOFDB_EVAL_DEPS_PREFIX "${repo}/build/prefix/common")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  brpc_root="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROOT "${repo}/deps/brpc-nofdb")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"

  while IFS= read -r host; do
    full_rpc_log "build rocksdb-nofdb on $host"
    cloudlab_ssh_bash "$host" "
set -euo pipefail
source_dir=$(cloudlab_q "$source_dir")
build_dir=$(cloudlab_q "$build_dir")
deps_prefix=$(cloudlab_q "$deps_prefix")
spdk_root=$(cloudlab_q "$spdk_root")
brpc_root=$(cloudlab_q "$brpc_root")
jobs=$(cloudlab_q "$jobs")
if $(full_rpc_bool_enabled "$NOFDB_FULL_RPC_CLEAN_BUILD" && printf true || printf false); then
  rm -rf \"\$build_dir\"
fi
cmake -S \"\$source_dir\" -B \"\$build_dir\" \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOFDB_PLUGIN=ON \
  -DNOFDB_ENABLE_DIAGNOSTICS=OFF \
  -DNOFDB_LOCAL_PROCESS_PROFILE=ON \
  -DNOFDB_CALCULATE_WRITE_AMPLIFICATION=ON \
  -DNOFDB_IO_ENGINE_BREAKDOWN_STATS=OFF \
  -DNOFDB_WAL_BUFFERED_NVMEOF_MODE=$(full_rpc_cmake_bool "$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE") \
  -DNOFDB_DEPS_PREFIX=\"\$deps_prefix\" \
  -DNOFDB_SPDK_ROOT=\"\$spdk_root\" \
  -DNOFDB_BRPC_ROOT=\"\$brpc_root\"
cmake --build \"\$build_dir\" --target rocksdb -j \"\$jobs\"
"
  done < <(full_rpc_source_hosts)
}

full_rpc_build_server() {
  local repo source_dir build_dir deps_prefix brpc_root rocksdb_root rocksdb_build_dir spdk_root jobs host
  repo="$(cloudlab_remote_repo)"
  source_dir="${repo}/src/rpc/brpc"
  build_dir="$(cloudlab_remote_rpc_build_dir)"
  deps_prefix="$(cloudlab_scalar NOFDB_EVAL_DEPS_PREFIX "${repo}/build/prefix/common")"
  brpc_root="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROOT "${repo}/deps/brpc-nofdb")"
  rocksdb_root="$(cloudlab_scalar NOFDB_EVAL_ROCKSDB_NOFDB_ROOT "${repo}/deps/rocksdb-nofdb")"
  rocksdb_build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"

  while IFS= read -r host; do
    full_rpc_log "build full RPC server on $host"
    cloudlab_ssh_bash "$host" "
set -euo pipefail
source_dir=$(cloudlab_q "$source_dir")
build_dir=$(cloudlab_q "$build_dir")
repo=$(cloudlab_q "$repo")
deps_prefix=$(cloudlab_q "$deps_prefix")
brpc_root=$(cloudlab_q "$brpc_root")
rocksdb_root=$(cloudlab_q "$rocksdb_root")
rocksdb_build_dir=$(cloudlab_q "$rocksdb_build_dir")
spdk_root=$(cloudlab_q "$spdk_root")
jobs=$(cloudlab_q "$jobs")
if $(full_rpc_bool_enabled "$NOFDB_FULL_RPC_CLEAN_BUILD" && printf true || printf false); then
  rm -rf \"\$build_dir\"
fi
cmake -S \"\$source_dir\" -B \"\$build_dir\" \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOFDB_REPO_ROOT=\"\$repo\" \
  -DNOFDB_DEPS_PREFIX=\"\$deps_prefix\" \
  -DNOFDB_BRPC_ROOT=\"\$brpc_root\" \
  -DNOFDB_ROCKSDB_ROOT=\"\$rocksdb_root\" \
  -DNOFDB_ROCKSDB_BUILD_DIR=\"\$rocksdb_build_dir\" \
  -DROCKSDB_LIB:FILEPATH=\"\$rocksdb_build_dir/librocksdb.a\" \
  -DNOFDB_SPDK_ROOT=\"\$spdk_root\" \
  -DNOFDB_PLUGIN=ON \
  -DUSE_NOFDB=ON \
  -DNOFDB_ENABLE_DIAGNOSTICS=OFF \
  -DNOFDB_BRPC_BUILD_LEGACY_CLIENT=OFF \
  -DNOFDB_LOCAL_PROCESS_PROFILE=ON \
  -DNOFDB_WITH_NATIVE_RDMA=ON \
  -DNOFDB_WAL_BUFFERED_NVMEOF_MODE=$(full_rpc_cmake_bool "$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE") \
  -DNOFDB_BRPC_BUILD_SERVERS=ON
cmake --build \"\$build_dir\" --target nofdb_full_server -j \"\$jobs\"
grep -E '^(NOFDB_WITH_NATIVE_RDMA|NOFDB_BRPC_BUILD_SERVERS|NOFDB_BRPC_BUILD_LEGACY_CLIENT|NOFDB_LOCAL_PROCESS_PROFILE|NOFDB_WAL_BUFFERED_NVMEOF_MODE):' \"\$build_dir/CMakeCache.txt\"
"
  done < <(printf '%s\n' "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}")
}

full_rpc_build_ycsb() {
  local repo source_dir build_dir deps_prefix spdk_root brpc_root rocksdb_build_dir jobs
  repo="$(cloudlab_remote_repo)"
  source_dir="${repo}/deps/ycsb-nofdb"
  build_dir="$(cloudlab_remote_ycsb_build_dir)"
  deps_prefix="$(cloudlab_scalar NOFDB_EVAL_DEPS_PREFIX "${repo}/build/prefix/common")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  brpc_root="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROOT "${repo}/deps/brpc-nofdb")"
  rocksdb_build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"

  cloudlab_ssh_bash "$NOFDB_FULL_RPC_YCSB_CLIENT" "
set -euo pipefail
source_dir=$(cloudlab_q "$source_dir")
build_dir=$(cloudlab_q "$build_dir")
repo=$(cloudlab_q "$repo")
deps_prefix=$(cloudlab_q "$deps_prefix")
spdk_root=$(cloudlab_q "$spdk_root")
brpc_root=$(cloudlab_q "$brpc_root")
rocksdb_build_dir=$(cloudlab_q "$rocksdb_build_dir")
jobs=$(cloudlab_q "$jobs")
if $(full_rpc_bool_enabled "$NOFDB_FULL_RPC_CLEAN_BUILD" && printf true || printf false); then
  rm -rf \"\$build_dir\"
fi
cmake -S \"\$source_dir\" -B \"\$build_dir\" \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOFDB_ROOT=\"\$repo\" \
  -DNOFDB_DEPS_PREFIX=\"\$deps_prefix\" \
  -DNOFDB_SPDK_ROOT=\"\$spdk_root\" \
  -DNOFDB_BRPC_ROOT=\"\$brpc_root\" \
  -DNOFDB_ROCKSDB_BUILD_DIR=\"\$rocksdb_build_dir\" \
  -DNOFDB_WITH_NATIVE_RDMA=ON \
  -DNOFDB_WAL_BUFFERED_NVMEOF_MODE=$(full_rpc_cmake_bool "$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE") \
  -DYCSB_NOFDB_BACKEND=ON \
  -DYCSB_NOFDB_LEGACY_BACKEND=OFF \
  -DYCSB_NOFDB_LOCAL_OWNER=OFF \
  -DYCSB_BRPC_ROCKSDB_BASELINE=OFF \
  -DYCSB_DIRECT_ROCKSDB_BACKEND=OFF \
  -DYCSB_BLOBFS_ROCKSDB_BACKEND=OFF \
  -DYCSB_USE_GLOG=OFF \
  -DTWITTER_TRACE=OFF
cmake --build \"\$build_dir\" --target ycsb -j \"\$jobs\"
[[ -x $(cloudlab_q "$(cloudlab_ycsb_binary)") ]] || { echo 'missing YCSB full RPC binary' >&2; exit 21; }
grep -E '^(YCSB_NOFDB_BACKEND|YCSB_BRPC_ROCKSDB_BASELINE|YCSB_USE_GLOG|NOFDB_WITH_NATIVE_RDMA|NOFDB_WAL_BUFFERED_NVMEOF_MODE):' \"\$build_dir/CMakeCache.txt\"
"
}

full_rpc_prepare_nof() {
  local nvmf_transport="${1:-rdma}"
  local repo target_log_root command target_shm_id
  case "$nvmf_transport" in
    tcp|rdma)
      ;;
    *)
      full_rpc_fail "NoF prepare transport must be tcp or rdma; got $nvmf_transport"
      ;;
  esac
  repo="$(cloudlab_remote_repo)"
  target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets}"
  target_shm_id="${NOFDB_SMOKE_SPDK_SHM_ID:-200}"
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH"; then
    target_shm_id="$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
  fi
  export NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE="$target_log_root"
  export NOFDB_FULL_RPC_ACTIVE_NVMF_TRANSPORT="$nvmf_transport"
  command="env NOFDB_PREPARE_CLIENT_OVERRIDE=$(cloudlab_q "$NOFDB_FULL_RPC_YCSB_CLIENT") NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE=0 NOFDB_SMOKE_SPDK_SHM_ID=$(cloudlab_q "$target_shm_id") NOFDB_SMOKE_NVMF_TRANSPORT=$(cloudlab_q "$nvmf_transport") NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS=$(cloudlab_q "$NOFDB_FULL_RPC_TARGET_RESERVED_CORE_IDS") bash $(cloudlab_q "$repo/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") start"
  cloudlab_ssh_bash "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" "$command"
}

full_rpc_wait_shared_spdk_primary() {
  local target_shm_id server_idx server_host spdk_root
  if ! full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH"; then
    return 0
  fi
  target_shm_id="$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")"

  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    cloudlab_ssh_bash "$server_host" "
set -euo pipefail
spdk_root=$(cloudlab_q "$spdk_root")
target_idx=$(cloudlab_q "$server_idx")
target_shm_id=$(cloudlab_q "$target_shm_id")
sock=\"/var/tmp/nofdb-smoke-spdk-\${target_idx}.sock\"
run_dir=\"/var/run/dpdk/spdk\${target_shm_id}\"
for _ in \$(seq 1 30); do
  if pgrep -f \"nvmf.*\$sock\" >/dev/null 2>&1 &&
     sudo -n bash -c '[[ -S \"\$1\" ]]' _ \"\$run_dir/mp_socket\"; then
    exit 0
  fi
  sleep 1
done
echo \"shared SPDK primary is not ready: host=\$(hostname -f 2>/dev/null || hostname) target_idx=\$target_idx sock=\$sock run_dir=\$run_dir\" >&2
ps -eo pid=,comm=,args= | grep -E \"nvmf|spdk|nofdb_full\" | grep -v grep >&2 || true
sudo -n ls -la \"\$run_dir\" >&2 || true
exit 62
" || return $?
  done
}

full_rpc_stop_nof() {
  local nvmf_transport="${1:-${NOFDB_FULL_RPC_ACTIVE_NVMF_TRANSPORT:-rdma}}"
  local repo target_log_root command target_shm_id
  if [[ "$skip_prepare_nof" -ne 0 ]]; then
    return 0
  fi
  repo="$(cloudlab_remote_repo)"
  target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets}"
  target_shm_id="${NOFDB_SMOKE_SPDK_SHM_ID:-200}"
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH"; then
    target_shm_id="$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
  fi
  command="timeout 120s env NOFDB_PREPARE_CLIENT_OVERRIDE=$(cloudlab_q "$NOFDB_FULL_RPC_YCSB_CLIENT") NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE=0 NOFDB_SMOKE_SPDK_SHM_ID=$(cloudlab_q "$target_shm_id") NOFDB_SMOKE_NVMF_TRANSPORT=$(cloudlab_q "$nvmf_transport") NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") bash $(cloudlab_q "$repo/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") stop"
  full_rpc_log "stop NoF targets transport=$nvmf_transport"
  cloudlab_ssh_bash "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" "$command"
}

full_rpc_cleanup() {
  set +e
  local repo target_log_root host
  repo="$(cloudlab_remote_repo)"
  target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets}"
  full_rpc_cleanup_ycsb_processes
  for host in "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    full_rpc_cleanup_server_processes "$host" >/dev/null 2>&1 || true
  done
  if [[ "$skip_prepare_nof" -eq 0 ]]; then
    local cleanup_target_shm_id="${NOFDB_SMOKE_SPDK_SHM_ID:-200}"
    if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH"; then
      cleanup_target_shm_id="$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
    fi
    cloudlab_ssh_bash "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" "timeout 120s env NOFDB_PREPARE_CLIENT_OVERRIDE=$(cloudlab_q "$NOFDB_FULL_RPC_YCSB_CLIENT") NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE=0 NOFDB_SMOKE_SPDK_SHM_ID=$(cloudlab_q "$cleanup_target_shm_id") NOFDB_SMOKE_NVMF_TRANSPORT=$(cloudlab_q "${NOFDB_FULL_RPC_ACTIVE_NVMF_TRANSPORT:-rdma}") NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") bash $(cloudlab_q "$repo/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") stop" >/dev/null 2>&1 || true
  fi
}

full_rpc_start_cpu_monitor() {
  local host="$1"
  local role_dir="$2"
  local pid_file="$3"
  local label="$4"
  if ! full_rpc_bool_enabled "$NOFDB_FULL_RPC_CPU_MONITOR"; then
    return 0
  fi
  local repo remote_stage monitor_script
  repo="$(cloudlab_remote_repo)"
  remote_stage="$(full_rpc_remote_stage)"
  monitor_script="${repo}/test/nofdb/common/process_cpu_monitor.sh"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
role_dir=$(cloudlab_q "$role_dir")
pid_file=$(cloudlab_q "$pid_file")
monitor_script=$(cloudlab_q "$monitor_script")
label=$(cloudlab_q "$label")
interval=$(cloudlab_q "$NOFDB_FULL_RPC_CPU_MONITOR_INTERVAL_SECONDS")
max_seconds=$(cloudlab_q "$NOFDB_FULL_RPC_CPU_MONITOR_MAX_SECONDS")
if [[ ! -s \"\$pid_file\" ]]; then
  echo \"missing pid file for CPU monitor: \$pid_file\" >&2
  exit 41
fi
pid=\"\$(cat \"\$pid_file\")\"
nohup bash \"\$monitor_script\" \"\$role_dir/\${label}_cpu.csv\" \"\$max_seconds\" \"\$pid\" \"\$interval\" > \"\$role_dir/\${label}_cpu.log\" 2>&1 &
echo \$! > \"\$role_dir/\${label}_cpu_monitor.pid\"
"
}

full_rpc_stop_cpu_monitor() {
  local host="$1"
  local role_dir="$2"
  local label="$3"
  if ! full_rpc_bool_enabled "$NOFDB_FULL_RPC_CPU_MONITOR"; then
    return 0
  fi
  cloudlab_ssh_bash "$host" "
set +e
pid_file=$(cloudlab_q "$role_dir/${label}_cpu_monitor.pid")
if [[ -s \"\$pid_file\" ]]; then
  kill \"\$(cat \"\$pid_file\")\" >/dev/null 2>&1 || true
  rm -f \"\$pid_file\"
fi
"
}

full_rpc_start_thread_monitor() {
  local host="$1"
  local role_dir="$2"
  local pid_file="$3"
  local label="$4"
  if ! full_rpc_bool_enabled "$NOFDB_FULL_RPC_THREAD_MONITOR"; then
    return 0
  fi
  local repo monitor_script
  repo="$(cloudlab_remote_repo)"
  monitor_script="${repo}/test/nofdb/common/process_thread_monitor.sh"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
role_dir=$(cloudlab_q "$role_dir")
pid_file=$(cloudlab_q "$pid_file")
monitor_script=$(cloudlab_q "$monitor_script")
label=$(cloudlab_q "$label")
interval=$(cloudlab_q "$NOFDB_FULL_RPC_THREAD_MONITOR_INTERVAL_SECONDS")
max_seconds=$(cloudlab_q "$NOFDB_FULL_RPC_THREAD_MONITOR_MAX_SECONDS")
if [[ ! -s \"\$pid_file\" ]]; then
  echo \"missing pid file for thread monitor: \$pid_file\" >&2
  exit 42
fi
pid=\"\$(cat \"\$pid_file\")\"
nohup bash \"\$monitor_script\" \"\$role_dir/\${label}_threads.csv\" \"\$max_seconds\" \"\$pid\" \"\$interval\" > \"\$role_dir/\${label}_threads.log\" 2>&1 &
echo \$! > \"\$role_dir/\${label}_thread_monitor.pid\"
"
}

full_rpc_stop_thread_monitor() {
  local host="$1"
  local role_dir="$2"
  local label="$3"
  if ! full_rpc_bool_enabled "$NOFDB_FULL_RPC_THREAD_MONITOR"; then
    return 0
  fi
  cloudlab_ssh_bash "$host" "
set +e
pid_file=$(cloudlab_q "$role_dir/${label}_thread_monitor.pid")
if [[ -s \"\$pid_file\" ]]; then
  kill \"\$(cat \"\$pid_file\")\" >/dev/null 2>&1 || true
  rm -f \"\$pid_file\"
fi
"
}

full_rpc_wait_for_servers_ready() {
  local case_name="$1"
  local round="$2"
  local remote_stage="$3"
  local owner_addrs="$4"
  local timeout_seconds="$NOFDB_FULL_RPC_SERVER_READY_TIMEOUT_SECONDS"
  local server_idx

  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    local server_host server_dir ports
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    ports="$(full_rpc_owner_ports_for_server "$server_idx")"
    cloudlab_ssh_bash "$server_host" "
set -euo pipefail
pid_file=$(cloudlab_q "$server_dir/${round}.pid")
log_file=$(cloudlab_q "$server_dir/${round}.log")
ports_csv=$(cloudlab_q "$ports")
timeout_seconds=$(cloudlab_q "$timeout_seconds")
round=$(cloudlab_q "$round")
if [[ ! -s \"\$pid_file\" ]]; then
  echo \"missing server pid file: \$pid_file\" >&2
  tail -n 200 \"\$log_file\" >&2 || true
  exit 32
fi
pid=\"\$(cat \"\$pid_file\")\"
if ! sudo -n kill -0 \"\$pid\" >/dev/null 2>&1; then
  echo \"server process is not alive: pid=\$pid\" >&2
  tail -n 200 \"\$log_file\" >&2 || true
  exit 33
fi
deadline=\$((SECONDS + timeout_seconds))
IFS=',' read -r -a owner_ports <<< \"\$ports_csv\"
while (( SECONDS < deadline )); do
  all_ready=1
  for endpoint_port in \"\${owner_ports[@]}\"; do
    if ! ss -H -ltn 2>/dev/null | awk '{print \$4}' | grep -Eq '(^|:)'\$endpoint_port'\$'; then
      all_ready=0
      break
    fi
  done
  if [[ \"\$all_ready\" == \"1\" ]]; then
    exit 0
  fi
  if ! sudo -n kill -0 \"\$pid\" >/dev/null 2>&1; then
    echo \"server exited while waiting for owner ports: pid=\$pid\" >&2
    tail -n 200 \"\$log_file\" >&2 || true
    exit 33
  fi
  sleep 1
done
echo \"server owner ports did not become ready for \$round on $(cloudlab_q "$server_host"): \$ports_csv\" >&2
tail -n 200 \"\$log_file\" >&2 || true
exit 34
" || return $?
  done
}

full_rpc_check_internal_network() {
  local label="$1"
  local ips_csv host
  ips_csv="$(full_rpc_internal_ips_csv)"
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "
set -euo pipefail
label=$(cloudlab_q "$label")
ips_csv=$(cloudlab_q "$ips_csv")
IFS=',' read -r -a ips <<< \"\$ips_csv\"
for target_ip in \"\${ips[@]}\"; do
  if ! timeout 2 bash -c 'exec 3<>/dev/tcp/\$1/22' _ \"\$target_ip\" >/dev/null 2>&1; then
    echo \"internal network gate failed during \$label: host=$(cloudlab_q "$host") target=\$target_ip\" >&2
    exit 61
  fi
done
" || return $?
  done < <(full_rpc_source_hosts)
}

full_rpc_prepare_case_nof() {
  local case_name="$1"
  local nvmf_transport
  nvmf_transport="$(full_rpc_nof_transport_for_case "$case_name")"
  if [[ "$skip_prepare_nof" -ne 0 ]]; then
    full_rpc_check_internal_network "pre-${case_name}-skip-prepare" || return $?
    return 0
  fi
  export NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE="${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets"
  full_rpc_check_internal_network "pre-${case_name}-prepare" || return $?
  full_rpc_prepare_nof "$nvmf_transport" | tee "$NOFDB_EVAL_RAW_DIR/prepare_nof_${case_name}_${NOFDB_FULL_RPC_CLIENT_THREADS}ct.txt" || return $?
  full_rpc_wait_shared_spdk_primary | tee "$NOFDB_EVAL_RAW_DIR/wait_shared_spdk_primary_${case_name}_${NOFDB_FULL_RPC_CLIENT_THREADS}ct.txt" || return $?
  full_rpc_check_internal_network "post-${case_name}-prepare" || return $?
}

full_rpc_write_case_spec() {
  local case_name="$1"
  local dbname="$2"
  local transport="$3"
  local spec_path="$4"
  local nvmf_transport="${5:-unknown}"
  local owner_addrs field_length require_rdma server_hosts server_ips latency_breakdown_enabled
  owner_addrs="$(full_rpc_owner_addrs)"
  server_hosts="$(IFS=,; echo "${NOFDB_FULL_RPC_SERVER_HOSTS[*]}")"
  server_ips="$(IFS=,; echo "${NOFDB_FULL_RPC_SERVER_IPS[*]}")"
  require_rdma=false
  if [[ "$transport" == "rdma" || "$transport" == "native_rdma" ]]; then
    require_rdma=true
  fi
  latency_breakdown_enabled=false
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LATENCY_BREAKDOWN"; then
    latency_breakdown_enabled=true
  fi
  field_length=$((NOFDB_FULL_RPC_KV_SIZE - NOFDB_FULL_RPC_KEY_OVERHEAD))
  if [[ "$field_length" -lt 1 ]]; then
    full_rpc_fail "KV size $NOFDB_FULL_RPC_KV_SIZE too small for key overhead $NOFDB_FULL_RPC_KEY_OVERHEAD"
  fi
  cloudlab_ssh_bash "$NOFDB_FULL_RPC_YCSB_CLIENT" "
set -euo pipefail
spec_path=$(cloudlab_q "$spec_path")
mkdir -p \"\$(dirname \"\$spec_path\")\"
cat > \"\$spec_path\" <<'EOF'
workload=com.yahoo.ycsb.workloads.CoreWorkload
recordcount=${NOFDB_FULL_RPC_RECORD_COUNT}
operationcount=${NOFDB_FULL_RPC_OPERATION_COUNT}
fieldcount=${NOFDB_FULL_RPC_FIELD_COUNT}
fieldlength=${field_length}
readallfields=true
readproportion=${NOFDB_FULL_RPC_READ_PROPORTION}
updateproportion=${NOFDB_FULL_RPC_UPDATE_PROPORTION}
scanproportion=${NOFDB_FULL_RPC_SCAN_PROPORTION}
insertproportion=${NOFDB_FULL_RPC_INSERT_PROPORTION}
requestdistribution=${NOFDB_FULL_RPC_REQUEST_DISTRIBUTION}
load_seconds=${NOFDB_FULL_RPC_LOAD_SECONDS}
runtime_seconds=${NOFDB_FULL_RPC_RUNTIME_SECONDS}
phase_pause_seconds=${NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS}
load_only=${NOFDB_FULL_RPC_LOAD_ONLY}
skip_load=${NOFDB_FULL_RPC_SKIP_LOAD}
dbname=${dbname}
nofdb_full_transport=${transport}
owner_addrs=${owner_addrs}
nofdb_rdma_device=${NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE}
nofdb_rdma_ib_port=1
nofdb_rdma_gid_index=-1
nofdb_rdma_cq_depth=${NOFDB_FULL_RPC_RDMA_CQ_DEPTH}
nofdb_rdma_send_queue_depth=${NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH}
nofdb_rdma_recv_queue_depth=${NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH}
nofdb_rdma_buffer_size=65536
nofdb_rdma_send_buffer_count=${NOFDB_FULL_RPC_RDMA_BUFFER_COUNT}
nofdb_rdma_recv_buffer_count=${NOFDB_FULL_RPC_RDMA_BUFFER_COUNT}
nofdb_rdma_poll_cq_batch=32
nofdb_tcp_nodelay=${NOFDB_FULL_RPC_TCP_NODELAY}
nofdb_tcp_quickack=${NOFDB_FULL_RPC_TCP_QUICKACK}
nofdb_full_require_rdma=${require_rdma}
nofdb_replication_mode=${NOFDB_FULL_RPC_REPLICATION_MODE}
nofdb_storage_replica_mode=${NOFDB_FULL_RPC_STORAGE_REPLICA_MODE}
nofdb_wal_buffered_nvmeof_mode=${NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE}
nofdb_full_latency_breakdown=${latency_breakdown_enabled}
nofdb_full_latency_breakdown_file=${spec_path%.spec}.client_latency.tsv
nofdb_full_latency_sample_start_op=${NOFDB_FULL_RPC_LATENCY_SAMPLE_START_OP}
nofdb_full_latency_sample_count=${NOFDB_FULL_RPC_LATENCY_SAMPLE_COUNT}
nofdb_full_latency_sample_rate=${NOFDB_FULL_RPC_LATENCY_SAMPLE_RATE}
nofdb_full_fail_fast=true
EOF
  printf 'case=%s\nowner_addrs=%s\nclient_host=%s\nserver_hosts=%s\nserver_ips=%s\nglobal_owner_count=%s\nowner_threads_per_server=%s\nnvmf_transport=%s\nlocal_pcie_fast_path=%s\nshared_spdk_shm_id=%s\nreplication_mode=%s\nstorage_replica_mode=%s\nwal_buffered_nvmeof_mode=%s\nrecordcount=%s\noperationcount=%s\nclient_threads=%s\nload_seconds=%s\nruntime_seconds=%s\nphase_pause_seconds=%s\nload_only=%s\nskip_load=%s\nreadproportion=%s\nupdateproportion=%s\ninsertproportion=%s\nscanproportion=%s\nrequestdistribution=%s\ntcp_nodelay=%s\ntcp_quickack=%s\n' \
	  $(cloudlab_q "$case_name") $(cloudlab_q "$owner_addrs") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_YCSB_CLIENT") $(cloudlab_q "$server_hosts") \
	  $(cloudlab_q "$server_ips") $(cloudlab_q "$NOFDB_FULL_RPC_ROUTE_OWNER_COUNT") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_THREADS") $(cloudlab_q "$nvmf_transport") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_REPLICATION_MODE") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_STORAGE_REPLICA_MODE") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RECORD_COUNT") $(cloudlab_q "$NOFDB_FULL_RPC_OPERATION_COUNT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_CLIENT_THREADS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_SECONDS") $(cloudlab_q "$NOFDB_FULL_RPC_RUNTIME_SECONDS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_ONLY") $(cloudlab_q "$NOFDB_FULL_RPC_SKIP_LOAD") \
  $(cloudlab_q "$NOFDB_FULL_RPC_READ_PROPORTION") $(cloudlab_q "$NOFDB_FULL_RPC_UPDATE_PROPORTION") \
  $(cloudlab_q "$NOFDB_FULL_RPC_INSERT_PROPORTION") $(cloudlab_q "$NOFDB_FULL_RPC_SCAN_PROPORTION") \
  $(cloudlab_q "$NOFDB_FULL_RPC_REQUEST_DISTRIBUTION") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_NODELAY") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QUICKACK") \
  > \"\${spec_path%.spec}.meta\"
"
}

full_rpc_run_case() {
  local case_name="$1"
  local server_transport="$2"
  local dbname="$3"
  local client_transport="$4"
  local remote_stage round client_dir spec_path ycsb_bin server_bin owner_addrs nvmf_transport mode_label nofdb_spdk_shm_id
  remote_stage="$(full_rpc_remote_stage)"
  mode_label="$(full_rpc_mode_label)"
  round="${case_name}_${mode_label}_${NOFDB_FULL_RPC_CLIENT_THREADS}ct_${NOFDB_FULL_RPC_ROUTE_OWNER_COUNT}owners_${NOFDB_FULL_RPC_RECORD_COUNT}rec_${NOFDB_FULL_RPC_OPERATION_COUNT}ops"
  client_dir="$remote_stage/client"
  owner_addrs="$(full_rpc_owner_addrs)"
  nvmf_transport="$(full_rpc_nof_transport_for_case "$case_name")"
  nofdb_spdk_shm_id="$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
  spec_path="$client_dir/${round}.spec"
  ycsb_bin="$(cloudlab_ycsb_binary)"
  server_bin="$(cloudlab_nofdb_binary nofdb_full_server)"

  full_rpc_log "run case=$case_name mode=$mode_label replication=$NOFDB_FULL_RPC_REPLICATION_MODE client_threads=$NOFDB_FULL_RPC_CLIENT_THREADS server_transport=$server_transport client_transport=$client_transport nvmf_transport=$nvmf_transport local_pcie_fast_path=$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH spdk_shm_id=$nofdb_spdk_shm_id owner_addrs=$owner_addrs"
  full_rpc_write_case_spec "$case_name" "$dbname" "$client_transport" "$spec_path" "$nvmf_transport" || return $?

  local server_idx
  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    local server_host server_ip server_dir ports db_path owner_core_ids rdma_device global_owner_base latency_breakdown_enabled nof_server_addrs rpc_replica_owner_addrs
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_ip="${NOFDB_FULL_RPC_SERVER_IPS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    ports="$(full_rpc_owner_ports_for_server "$server_idx")"
    db_path="$NOFDB_FULL_RPC_DB_ROOT/${case_name}/server_${server_idx}"
    owner_core_ids="$NOFDB_FULL_RPC_OWNER_CORE_IDS"
    rdma_device="${NOFDB_FULL_RPC_SERVER_RDMA_DEVICES[$server_idx]:-}"
    global_owner_base="$((server_idx * NOFDB_FULL_RPC_OWNER_THREADS))"
    latency_breakdown_enabled=false
    if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LATENCY_BREAKDOWN"; then
      latency_breakdown_enabled=true
    fi
    nof_server_addrs="$(full_rpc_nof_server_addrs "$nvmf_transport" "$server_idx")"
    rpc_replica_owner_addrs=""
    if [[ "$NOFDB_FULL_RPC_REPLICATION_MODE" == "rpc_replication" ]]; then
      rpc_replica_owner_addrs="$(full_rpc_replica_owner_addrs_for_server "$server_idx")"
    fi

    if ! cloudlab_ssh_bash "$server_host" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
server_bin=$(cloudlab_q "$server_bin")
round=$(cloudlab_q "$round")
ports=$(cloudlab_q "$ports")
db_path=$(cloudlab_q "$db_path")
node_ip=$(cloudlab_q "$server_ip")
owner_core_ids=$(cloudlab_q "$NOFDB_FULL_RPC_OWNER_CORE_IDS")
wal_buffer=$(cloudlab_q "$NOFDB_FULL_RPC_WAL_BUFFER_SIZE")
nofdb_rdma_device=$(cloudlab_q "$rdma_device")
nof_server_addrs=$(cloudlab_q "$nof_server_addrs")
rpc_replica_owner_addrs=$(cloudlab_q "$rpc_replica_owner_addrs")
nofdb_spdk_shm_id=$(cloudlab_q "$nofdb_spdk_shm_id")
latency_breakdown_enabled=$(cloudlab_q "$latency_breakdown_enabled")
mkdir -p \"\$server_dir\"
rm -rf \"\$db_path\"
mkdir -p \"\$db_path\"
mkdir -p \"\$server_dir/breakdown\"
sudo -n pkill -TERM -x nofdb_full_serv >/dev/null 2>&1 || true
for _ in 1 2 3 4 5; do
  pgrep -x nofdb_full_serv >/dev/null 2>&1 || break
  sleep 1
done
sudo -n pkill -KILL -x nofdb_full_serv >/dev/null 2>&1 || true
nofdb_spdk_run_dir=\"/var/run/dpdk/spdk\${nofdb_spdk_shm_id}\"
if ! sudo -n test -d \"\$nofdb_spdk_run_dir\"; then
  echo \"warning: expected shared SPDK primary run dir not found: \$nofdb_spdk_run_dir\" >&2
fi
nohup sudo -n prlimit --memlock=unlimited:unlimited -- \
  env NOFDB_SERVER_ADDRS=\"\$nof_server_addrs\" NOFDB_SPDK_SHM_ID=\"\$nofdb_spdk_shm_id\" \"\$server_bin\" \
  --node_id=$(cloudlab_q "$server_idx") \
  --node_ip=\"\$node_ip\" \
  --listen_ip=0.0.0.0 \
  --ports=\"\$ports\" \
  --kvs_num=1 \
  --thread_num=$(cloudlab_q "$NOFDB_FULL_RPC_OWNER_THREADS") \
  --global_owner_count=$(cloudlab_q "$NOFDB_FULL_RPC_ROUTE_OWNER_COUNT") \
  --global_owner_base=$(cloudlab_q "$global_owner_base") \
  --wal_buffer_size=\"\$wal_buffer\" \
  --db_path=\"\$db_path\" \
  --nofdb_force_fresh=true \
  --enable_control_plane=false \
  --nofdb_latency_breakdown=\"\$latency_breakdown_enabled\" \
  --nofdb_latency_breakdown_dir=\"\$server_dir/breakdown\" \
  --nofdb_latency_sample_start_op=$(cloudlab_q "$NOFDB_FULL_RPC_LATENCY_SAMPLE_START_OP") \
  --nofdb_latency_sample_count=$(cloudlab_q "$NOFDB_FULL_RPC_LATENCY_SAMPLE_COUNT") \
  --nofdb_latency_sample_rate=$(cloudlab_q "$NOFDB_FULL_RPC_LATENCY_SAMPLE_RATE") \
  --nofdb_replication_mode=$(cloudlab_q "$NOFDB_FULL_RPC_REPLICATION_MODE") \
  --nofdb_storage_replica_mode=$(cloudlab_q "$NOFDB_FULL_RPC_STORAGE_REPLICA_MODE") \
  --rpc_replica_owner_addrs=\"\$rpc_replica_owner_addrs\" \
  --nofdb_rdma_device=\"\$nofdb_rdma_device\" \
  --nofdb_rdma_ib_port=1 \
  --nofdb_rdma_gid_index=-1 \
  --nofdb_rdma_cq_depth=$(cloudlab_q "$NOFDB_FULL_RPC_RDMA_CQ_DEPTH") \
  --nofdb_rdma_send_queue_depth=$(cloudlab_q "$NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH") \
  --nofdb_rdma_recv_queue_depth=$(cloudlab_q "$NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH") \
  --nofdb_rdma_buffer_size=65536 \
  --nofdb_rdma_send_buffer_count=$(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_COUNT") \
  --nofdb_rdma_recv_buffer_count=$(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_COUNT") \
  --nofdb_rdma_poll_cq_batch=32 \
  --owner_core_ids=\"\$owner_core_ids\" \
  --require_owner_affinity=true \
  --owner_tcp_nodelay=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_NODELAY") \
  --owner_tcp_quickack=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_QUICKACK") \
  --owner_data_transport=$(cloudlab_q "$server_transport") \
  > \"\$server_dir/\${round}.log\" 2>&1 &
launcher_pid=\$!
sleep 2
if ! ps -p \"\$launcher_pid\" >/dev/null 2>&1; then
  echo \"nofdb_full_server failed to start\" >&2
  tail -n 200 \"\$server_dir/\${round}.log\" >&2 || true
  exit 31
fi
actual_pid=\"\$(ps -eo pid=,ppid=,comm= | awk -v ppid=\"\$launcher_pid\" '\$2 == ppid && \$3 ~ /^nofdb_full_/ { print \$1; exit }')\"
if [[ -z \"\$actual_pid\" ]]; then
  actual_pid=\"\$launcher_pid\"
fi
echo \"\$actual_pid\" > \"\$server_dir/\${round}.pid\"
printf 'case=%s\nserver_idx=%s\nserver_host=%s\nserver_ip=%s\nserver_transport=%s\nnvmf_transport=%s\nlocal_pcie_fast_path=%s\nspdk_shm_id=%s\nreplication_mode=%s\nstorage_replica_mode=%s\nwal_buffered_nvmeof_mode=%s\nnode_id=%s\nglobal_owner_base=%s\nglobal_owner_count=%s\nowner_threads=%s\nowner_addrs=%s\nrpc_replica_owner_addrs=%s\nnof_server_addrs=%s\nwal_buffer_size=%s\ntcp_nodelay=%s\ntcp_quickack=%s\nrdma_device=%s\nrdma_cq_depth=%s\nrdma_queue_depth=%s\nrdma_buffer_count=%s\nserver_pid=%s\nlauncher_pid=%s\ncontrol_plane=disabled\nlatency_breakdown=%s\nlatency_breakdown_dir=%s\nlatency_sample_start_op=%s\nlatency_sample_count=%s\nlatency_sample_rate=%s\n' \
  $(cloudlab_q "$case_name") $(cloudlab_q "$server_idx") \
  $(cloudlab_q "$server_host") $(cloudlab_q "$server_ip") \
  $(cloudlab_q "$server_transport") $(cloudlab_q "$nvmf_transport") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH") \"\$nofdb_spdk_shm_id\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_REPLICATION_MODE") \
  $(cloudlab_q "$NOFDB_FULL_RPC_STORAGE_REPLICA_MODE") \
  $(cloudlab_q "$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE") \
  $(cloudlab_q "$server_idx") \
  $(cloudlab_q "$global_owner_base") $(cloudlab_q "$NOFDB_FULL_RPC_ROUTE_OWNER_COUNT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_THREADS") $(cloudlab_q "$owner_addrs") \
  \"\$rpc_replica_owner_addrs\" \
  \"\$nof_server_addrs\" \"\$wal_buffer\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_NODELAY") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QUICKACK") \
  \"\$nofdb_rdma_device\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_CQ_DEPTH") \
  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH") \
  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_COUNT") \
  \"\$actual_pid\" \"\$launcher_pid\" \"\$latency_breakdown_enabled\" \
  \"\$server_dir/breakdown\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_LATENCY_SAMPLE_START_OP") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LATENCY_SAMPLE_COUNT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LATENCY_SAMPLE_RATE") > \"\$server_dir/\${round}.meta\"
  "; then
      full_rpc_log "case $case_name server[$server_idx] failed to start"
      return 31
    fi
    full_rpc_start_cpu_monitor "$server_host" "$server_dir" "$server_dir/${round}.pid" "${round}_server_${server_idx}" || \
      full_rpc_log "server[$server_idx] CPU monitor skipped for $case_name"
    full_rpc_start_thread_monitor "$server_host" "$server_dir" "$server_dir/${round}.pid" "${round}_server_${server_idx}" || \
      full_rpc_log "server[$server_idx] thread monitor skipped for $case_name"
  done

  local startup_wait
  startup_wait="$(cloudlab_scalar NOFDB_EVAL_SERVER_STARTUP_SECONDS 20)"
  sleep "$startup_wait"
  if ! full_rpc_wait_for_servers_ready "$case_name" "$round" "$remote_stage" "$owner_addrs"; then
    full_rpc_log "case $case_name failed server readiness gate"
    return 32
  fi

  set +e
  cloudlab_ssh_bash "$NOFDB_FULL_RPC_YCSB_CLIENT" "
set -euo pipefail
client_dir=$(cloudlab_q "$client_dir")
ycsb_bin=$(cloudlab_q "$ycsb_bin")
spec_path=$(cloudlab_q "$spec_path")
round=$(cloudlab_q "$round")
dbname=$(cloudlab_q "$dbname")
timeout_seconds=$(cloudlab_q "$NOFDB_FULL_RPC_TIMEOUT_SECONDS")
tcp_timeout_ms=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_TIMEOUT_MS")
mkdir -p \"\$client_dir\"
timeout_file=\"\$client_dir/\${round}.timeout\"
rm -f \"\$timeout_file\"
printf 'case=%s\ndbname=%s\nclient_transport=%s\nnvmf_transport=%s\nclient_threads=%s\nrecordcount=%s\noperationcount=%s\nload_seconds=%s\nruntime_seconds=%s\nphase_pause_seconds=%s\nload_only=%s\nskip_load=%s\nreadproportion=%s\nupdateproportion=%s\ninsertproportion=%s\nscanproportion=%s\nrequestdistribution=%s\ntimeout_seconds=%s\ntcp_timeout_ms=%s\ntcp_nodelay=%s\ntcp_quickack=%s\nrdma_device=%s\nrdma_cq_depth=%s\nrdma_queue_depth=%s\nrdma_buffer_count=%s\n' \
  $(cloudlab_q "$case_name") \"\$dbname\" $(cloudlab_q "$client_transport") \
  $(cloudlab_q "$nvmf_transport") \
  $(cloudlab_q "$NOFDB_FULL_RPC_CLIENT_THREADS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_RECORD_COUNT") $(cloudlab_q "$NOFDB_FULL_RPC_OPERATION_COUNT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_SECONDS") $(cloudlab_q "$NOFDB_FULL_RPC_RUNTIME_SECONDS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_ONLY") $(cloudlab_q "$NOFDB_FULL_RPC_SKIP_LOAD") \
  $(cloudlab_q "$NOFDB_FULL_RPC_READ_PROPORTION") $(cloudlab_q "$NOFDB_FULL_RPC_UPDATE_PROPORTION") \
  $(cloudlab_q "$NOFDB_FULL_RPC_INSERT_PROPORTION") $(cloudlab_q "$NOFDB_FULL_RPC_SCAN_PROPORTION") \
  $(cloudlab_q "$NOFDB_FULL_RPC_REQUEST_DISTRIBUTION") \
  \"\$timeout_seconds\" \"\$tcp_timeout_ms\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_NODELAY") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QUICKACK") \
  $(cloudlab_q "$NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE") \
  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_CQ_DEPTH") \
  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH") \
  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_COUNT") \
  > \"\$client_dir/\${round}.meta\"
(
  run_user=\"\$(id -un)\"
  sudo -n prlimit --memlock=unlimited:unlimited -- sudo -u \"\$run_user\" \
    env NOFDB_BRPC_TIMEOUT_MS=\"\$tcp_timeout_ms\" \"\$ycsb_bin\" \
    -db \"\$dbname\" \
    -threads $(cloudlab_q "$NOFDB_FULL_RPC_CLIENT_THREADS") \
    -P \"\$spec_path\" \
    -recordcount $(cloudlab_q "$NOFDB_FULL_RPC_RECORD_COUNT") \
    -operationcount $(cloudlab_q "$NOFDB_FULL_RPC_OPERATION_COUNT") \
    -load_seconds $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_SECONDS") \
    -runtime_seconds $(cloudlab_q "$NOFDB_FULL_RPC_RUNTIME_SECONDS") \
    -phase_pause_seconds $(cloudlab_q "$NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS") \
    -load_only $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_ONLY") \
    -skip_load $(cloudlab_q "$NOFDB_FULL_RPC_SKIP_LOAD") \
    -exportfile \"\$client_dir/\${round}.export.log\" \
    > \"\$client_dir/\${round}.log\" 2>&1 &
  ycsb_child=\$!
  echo \"\$ycsb_child\" > \"\$client_dir/\${round}.pid\"
  deadline=\$((SECONDS + timeout_seconds))
  while kill -0 \"\$ycsb_child\" >/dev/null 2>&1; do
    if (( SECONDS >= deadline )); then
      touch \"\$timeout_file\"
      kill -TERM \"\$ycsb_child\" >/dev/null 2>&1 || true
      sleep 2
      kill -KILL \"\$ycsb_child\" >/dev/null 2>&1 || true
      break
    fi
    sleep 1
  done
  set +e
  wait \"\$ycsb_child\"
  ycsb_rc=\$?
  set -e
  if [[ -f \"\$timeout_file\" ]]; then
    exit 124
  fi
  if [[ \"\$ycsb_rc\" -ge 128 ]]; then
    exit 124
  fi
  exit \"\$ycsb_rc\"
) &
ycsb_pid=\$!
set +e
wait \"\$ycsb_pid\"
ycsb_rc=\$?
set -e
if [[ \"\$ycsb_rc\" -ne 0 ]]; then
  exit \"\$ycsb_rc\"
fi
if grep -Eqi 'failed to connect|Connection refused|brpc first try failed|NoFDB full backend .*failed' \"\$client_dir/\${round}.log\"; then
  echo \"client log contains a data-path failure\" >&2
  exit 43
fi
if [[ ! -s \"\$client_dir/\${round}.export.log\" ]]; then
  echo \"missing YCSB export log\" >&2
  exit 44
fi
expect_load=$(cloudlab_q "$(full_rpc_bool_disabled "$NOFDB_FULL_RPC_SKIP_LOAD" && printf true || printf false)")
expect_run=$(cloudlab_q "$(full_rpc_bool_disabled "$NOFDB_FULL_RPC_LOAD_ONLY" && printf true || printf false)")
if [[ \"\$expect_load\" == \"true\" ]] && grep -Eq '^# Loading records:[[:space:]]*0$|^# Load throughput \\(KOPS\\):[[:space:]]*0(\\.0*)?$' \"\$client_dir/\${round}.export.log\"; then
  echo \"YCSB export reports zero load progress\" >&2
  exit 45
fi
if [[ \"\$expect_run\" == \"true\" ]]; then
  if ! grep -Eq '^# Run operations:' \"\$client_dir/\${round}.export.log\"; then
    echo \"YCSB export is missing run phase results\" >&2
    exit 46
  fi
  if grep -Eq '^# Run operations:[[:space:]]*0$|^# Run throughput \\(KOPS\\):[[:space:]]*0(\\.0*)?$' \"\$client_dir/\${round}.export.log\"; then
    echo \"YCSB export reports zero run progress\" >&2
    exit 47
  fi
fi
" &
  local client_ssh_pid=$!
  sleep 2
  full_rpc_start_cpu_monitor "$NOFDB_FULL_RPC_YCSB_CLIENT" "$client_dir" "$client_dir/${round}.pid" "${round}_client" || true
  wait "$client_ssh_pid"
  local case_rc=$?
  set -e

  full_rpc_stop_cpu_monitor "$NOFDB_FULL_RPC_YCSB_CLIENT" "$client_dir" "${round}_client" || true
  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    local server_host server_dir
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    full_rpc_stop_cpu_monitor "$server_host" "$server_dir" "${round}_server_${server_idx}" || true
    full_rpc_stop_thread_monitor "$server_host" "$server_dir" "${round}_server_${server_idx}" || true
    full_rpc_cleanup_server_processes "$server_host"
  done
  if [[ "$case_rc" -ne 0 ]]; then
    full_rpc_log "case $case_name failed with rc=$case_rc"
    return "$case_rc"
  fi
}

mkdir -p "$NOFDB_EVAL_RAW_DIR" "$NOFDB_EVAL_NORMALIZED_DIR" "$NOFDB_EVAL_METRICS_DIR"
cloudlab_require_core_config
cloudlab_require_internal_test_ip "$NOFDB_FULL_RPC_YCSB_CLIENT_IP" "full RPC YCSB client IP"
for idx in "${!NOFDB_FULL_RPC_SERVER_IPS[@]}"; do
  cloudlab_require_internal_test_ip "${NOFDB_FULL_RPC_SERVER_IPS[$idx]}" "full RPC server[$idx] IP"
done

remote_stage="$(full_rpc_remote_stage)"
full_rpc_log "run_id=$run_id"
full_rpc_log "remote_stage=$remote_stage"
full_rpc_log "replication_mode=$NOFDB_FULL_RPC_REPLICATION_MODE storage_replica_mode=$NOFDB_FULL_RPC_STORAGE_REPLICA_MODE wal_buffered_nvmeof_mode=$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE"
full_rpc_log "client=node0 $NOFDB_FULL_RPC_YCSB_CLIENT $NOFDB_FULL_RPC_YCSB_CLIENT_IP"
for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
  full_rpc_log "server[$idx]=${NOFDB_FULL_RPC_SERVER_HOSTS[$idx]} ${NOFDB_FULL_RPC_SERVER_IPS[$idx]} global_owner_base=$((idx * NOFDB_FULL_RPC_OWNER_THREADS))"
done
full_rpc_log "owner_addrs=$(full_rpc_owner_addrs)"
full_rpc_log "local PCIe fast path=$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH shared_spdk_shm_id=$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
  full_rpc_log "NoF mapping tcp server[$idx]=$(full_rpc_nof_server_addrs tcp "$idx")"
  full_rpc_log "NoF mapping rdma server[$idx]=$(full_rpc_nof_server_addrs rdma "$idx")"
done
full_rpc_log "target policy for full RPC starts node1-node3 targets with case transport"
if full_rpc_case_enabled rdma; then
  full_rpc_configure_rdma_devices
else
  full_rpc_log "RDMA case disabled; skip RDMA device detection"
fi

trap full_rpc_cleanup EXIT

cloudlab_prepare_stage "$NOFDB_FULL_RPC_STAGE"
if [[ "$skip_pull" -eq 0 ]]; then
  full_rpc_sync_remote_repo | tee "$NOFDB_EVAL_RAW_DIR/git_pull.txt"
fi
if [[ "$skip_build" -eq 0 ]]; then
  full_rpc_build_common_deps | tee "$NOFDB_EVAL_RAW_DIR/build_common_deps.txt"
  full_rpc_build_rocksdb_nofdb | tee "$NOFDB_EVAL_RAW_DIR/build_rocksdb_nofdb.txt"
  full_rpc_build_server | tee "$NOFDB_EVAL_RAW_DIR/build_full_server.txt"
  full_rpc_build_ycsb | tee "$NOFDB_EVAL_RAW_DIR/build_ycsb_full_rpc.txt"
fi
case_rc=0
if full_rpc_case_enabled tcp; then
  while IFS= read -r client_threads; do
    NOFDB_FULL_RPC_CLIENT_THREADS="$client_threads"
    full_rpc_prepare_case_nof tcp || case_rc=$?
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_run_case tcp tcp_native nofdb_full_tcp tcp_native || case_rc=$?
    fi
    full_rpc_stop_nof tcp | tee "$NOFDB_EVAL_RAW_DIR/stop_nof_tcp_${NOFDB_FULL_RPC_CLIENT_THREADS}ct.txt" || case_rc=$?
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_check_internal_network "post-tcp-${NOFDB_FULL_RPC_CLIENT_THREADS}ct" || case_rc=$?
    fi
    [[ "$case_rc" -eq 0 ]] || break
  done < <(full_rpc_client_thread_values)
fi
if [[ "$case_rc" -eq 0 ]] && full_rpc_case_enabled rdma; then
  while IFS= read -r client_threads; do
    NOFDB_FULL_RPC_CLIENT_THREADS="$client_threads"
    full_rpc_prepare_case_nof rdma || case_rc=$?
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_run_case rdma native_rdma nofdb_full_rdma rdma || case_rc=$?
    fi
    full_rpc_stop_nof rdma | tee "$NOFDB_EVAL_RAW_DIR/stop_nof_rdma_${NOFDB_FULL_RPC_CLIENT_THREADS}ct.txt" || case_rc=$?
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_check_internal_network "post-rdma-${NOFDB_FULL_RPC_CLIENT_THREADS}ct" || case_rc=$?
    fi
    [[ "$case_rc" -eq 0 ]] || break
  done < <(full_rpc_client_thread_values)
fi

full_rpc_collect_stage_outputs "$NOFDB_FULL_RPC_STAGE"
if [[ -n "${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-}" ]]; then
  full_rpc_collect_stage_outputs "prepare_nof_targets" || true
fi

if [[ "$case_rc" -ne 0 ]]; then
  full_rpc_fail "one or more cases failed; see $NOFDB_EVAL_RAW_DIR"
fi

full_rpc_log "completed both requested cases; raw output: $NOFDB_EVAL_RAW_DIR"

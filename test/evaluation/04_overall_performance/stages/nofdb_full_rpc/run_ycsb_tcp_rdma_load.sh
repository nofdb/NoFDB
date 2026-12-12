#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/../../../../.." && pwd)"
config_path="$repo_root/test/evaluation/04_overall_performance/config.nofdb_full_rpc.cloudlab"
run_id="$(date -u +%Y%m%d_%H%M%S)_opt14_full_rpc"
experiment_id="04_overall_performance"
case_filter="both"
skip_pull=0
skip_build=0
skip_prepare_nof=0

usage() {
  cat <<USAGE
usage: $0 [--config PATH] [--run-id ID] [--experiment-id ID] [--case tcp|rdma|both] [--skip-pull] [--skip-build] [--skip-prepare-nof]

Runs the experiment-04 full NoFDB RPC YCSB test on CloudLab.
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
    --experiment-id)
      experiment_id="$2"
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
export NOFDB_EVAL_EXPERIMENT_ID="$experiment_id"
export NOFDB_EVAL_RUN_ID="$run_id"
export NOFDB_EVAL_TEST_DIR="$repo_root/test/evaluation/$experiment_id"
export NOFDB_EVAL_DATA_DIR="$repo_root/data/evaluation/$experiment_id"
export NOFDB_EVAL_PLOT_DIR="$repo_root/plot/evaluation/$experiment_id"
export NOFDB_EVAL_RAW_DIR="$NOFDB_EVAL_DATA_DIR/raw/$run_id"
export NOFDB_EVAL_NORMALIZED_DIR="$NOFDB_EVAL_DATA_DIR/normalized/$run_id"
export NOFDB_EVAL_METRICS_DIR="$NOFDB_EVAL_DATA_DIR/metrics/$run_id"
export NOFDB_EVAL_FIGURE_DIR="$NOFDB_EVAL_PLOT_DIR/figures/$run_id"
export NOFDB_EVAL_TABLE_DIR="$NOFDB_EVAL_PLOT_DIR/tables/$run_id"

# Full-RPC topology is selected by the sourced experiment config. RDMA-pool
# configs use node4 as the YCSB client and node5-node7 as NoFDB full-RPC
# servers/NoF targets; TCP-pool configs use node0 as the client and node1-node3
# as servers/targets. Transport is explicit per case: TCP means RPC TCP plus
# NVMe-oF TCP; RDMA means RPC RDMA plus NVMe-oF RDMA.
NOFDB_FULL_RPC_YCSB_CLIENT="${NOFDB_FULL_RPC_YCSB_CLIENT:-$NOFDB_EVAL_CLIENT}"
NOFDB_FULL_RPC_YCSB_CLIENT_IP="${NOFDB_FULL_RPC_YCSB_CLIENT_IP:-${NOFDB_EVAL_CLIENT_IP:-${NOFDB_EVAL_NODE_INTERNAL_IPS[0]}}}"
if ! declare -p NOFDB_FULL_RPC_ALL_SERVER_HOSTS >/dev/null 2>&1; then
  NOFDB_FULL_RPC_ALL_SERVER_HOSTS=("${NOFDB_EVAL_SERVERS[@]}")
fi
if ! declare -p NOFDB_FULL_RPC_ALL_SERVER_IPS >/dev/null 2>&1; then
  NOFDB_FULL_RPC_ALL_SERVER_IPS=("${NOFDB_EVAL_SERVER_IPS[@]}")
fi
NOFDB_FULL_RPC_SERVER_HOSTS=("${NOFDB_FULL_RPC_ALL_SERVER_HOSTS[@]}")
NOFDB_FULL_RPC_SERVER_IPS=("${NOFDB_FULL_RPC_ALL_SERVER_IPS[@]}")
NOFDB_FULL_RPC_SERVER_COUNT="${#NOFDB_FULL_RPC_SERVER_HOSTS[@]}"
NOFDB_FULL_RPC_OWNER_THREADS="${NOFDB_FULL_RPC_OWNER_THREADS:-1}"
NOFDB_FULL_RPC_ROUTE_OWNER_COUNT="$((NOFDB_FULL_RPC_SERVER_COUNT * NOFDB_FULL_RPC_OWNER_THREADS))"
NOFDB_FULL_RPC_REPLICATION_FACTOR="$NOFDB_FULL_RPC_SERVER_COUNT"
NOFDB_FULL_RPC_REPLICATION_FACTORS="${NOFDB_FULL_RPC_REPLICATION_FACTORS:-$NOFDB_FULL_RPC_SERVER_COUNT}"
NOFDB_FULL_RPC_CLIENT_THREADS="${NOFDB_FULL_RPC_CLIENT_THREADS:-1}"
NOFDB_FULL_RPC_CLIENT_THREADS_LIST="${NOFDB_FULL_RPC_CLIENT_THREADS_LIST:-1,16}"
NOFDB_FULL_RPC_STAGE="opt14_ycsb_tcp_rdma_load"
NOFDB_FULL_RPC_TARGET_STAGES=()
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
NOFDB_FULL_RPC_READMODIFYWRITE_PROPORTION="${NOFDB_FULL_RPC_READMODIFYWRITE_PROPORTION:-0}"
NOFDB_FULL_RPC_REQUEST_DISTRIBUTION="${NOFDB_FULL_RPC_REQUEST_DISTRIBUTION:-uniform}"
NOFDB_FULL_RPC_REQUEST_KEY="${NOFDB_FULL_RPC_REQUEST_KEY:-0}"
NOFDB_FULL_RPC_PRE_RUN_UPDATE_CONSTANT_KEY="${NOFDB_FULL_RPC_PRE_RUN_UPDATE_CONSTANT_KEY:-0}"
NOFDB_FULL_RPC_ZIPFIAN_CONSTANT="${NOFDB_FULL_RPC_ZIPFIAN_CONSTANT:-0.99}"
NOFDB_FULL_RPC_YCSB_SEQUENCE="${NOFDB_FULL_RPC_YCSB_SEQUENCE:-0}"
NOFDB_FULL_RPC_YCSB_LOAD_WORKLOAD="${NOFDB_FULL_RPC_YCSB_LOAD_WORKLOAD:-load}"
NOFDB_FULL_RPC_YCSB_RUN_WORKLOADS="${NOFDB_FULL_RPC_YCSB_RUN_WORKLOADS:-workloada,workloadb,workloadc,workloadd,workloadf}"
NOFDB_FULL_RPC_ISOLATED_POINT_PLAN="${NOFDB_FULL_RPC_ISOLATED_POINT_PLAN:-}"
NOFDB_FULL_RPC_POINT_ID="${NOFDB_FULL_RPC_POINT_ID:-}"
NOFDB_FULL_RPC_TWITTER_TRACE="${NOFDB_FULL_RPC_TWITTER_TRACE:-0}"
NOFDB_FULL_RPC_TWITTER_TRACE_FILE="${NOFDB_FULL_RPC_TWITTER_TRACE_FILE:-}"
NOFDB_FULL_RPC_TWITTER_TRACE_LABEL="${NOFDB_FULL_RPC_TWITTER_TRACE_LABEL:-}"
NOFDB_FULL_RPC_TIMEOUT_SECONDS="${NOFDB_FULL_RPC_TIMEOUT_SECONDS:-900}"
NOFDB_FULL_RPC_TCP_TIMEOUT_MS="${NOFDB_FULL_RPC_TCP_TIMEOUT_MS:-10000}"
NOFDB_FULL_RPC_TCP_NODELAY="${NOFDB_FULL_RPC_TCP_NODELAY:-true}"
NOFDB_FULL_RPC_TCP_QUICKACK="${NOFDB_FULL_RPC_TCP_QUICKACK:-true}"
NOFDB_FULL_RPC_OWNER_SOCKET_RCVBUF_BYTES="${NOFDB_FULL_RPC_OWNER_SOCKET_RCVBUF_BYTES:-0}"
NOFDB_FULL_RPC_OWNER_SOCKET_SNDBUF_BYTES="${NOFDB_FULL_RPC_OWNER_SOCKET_SNDBUF_BYTES:-0}"
NOFDB_FULL_RPC_TCP_DISABLE_C2H_SUCCESS="${NOFDB_FULL_RPC_TCP_DISABLE_C2H_SUCCESS:-1}"
NOFDB_FULL_RPC_TCP_IO_UNIT_SIZE="${NOFDB_FULL_RPC_TCP_IO_UNIT_SIZE:-8192}"
NOFDB_FULL_RPC_TCP_MAX_IO_SIZE="${NOFDB_FULL_RPC_TCP_MAX_IO_SIZE:-131072}"
NOFDB_FULL_RPC_TCP_IN_CAPSULE_DATA_SIZE="${NOFDB_FULL_RPC_TCP_IN_CAPSULE_DATA_SIZE:-8192}"
NOFDB_FULL_RPC_TCP_MAX_QUEUE_DEPTH="${NOFDB_FULL_RPC_TCP_MAX_QUEUE_DEPTH:-16384}"
NOFDB_FULL_RPC_TCP_MAX_IO_QPAIRS_PER_CTRLR="${NOFDB_FULL_RPC_TCP_MAX_IO_QPAIRS_PER_CTRLR:-}"
NOFDB_FULL_RPC_TCP_NUM_SHARED_BUFFERS="${NOFDB_FULL_RPC_TCP_NUM_SHARED_BUFFERS:-}"
NOFDB_FULL_RPC_TCP_BUF_CACHE_SIZE="${NOFDB_FULL_RPC_TCP_BUF_CACHE_SIZE:-}"
NOFDB_FULL_RPC_TCP_ZCOPY="${NOFDB_FULL_RPC_TCP_ZCOPY:-0}"
NOFDB_FULL_RPC_TCP_SOCK_PRIORITY="${NOFDB_FULL_RPC_TCP_SOCK_PRIORITY:-}"
NOFDB_FULL_RPC_TCP_CONTROL_MSG_NUM="${NOFDB_FULL_RPC_TCP_CONTROL_MSG_NUM:-}"
NOFDB_FULL_RPC_A1_ENDPOINT_SPLIT="${NOFDB_FULL_RPC_A1_ENDPOINT_SPLIT:-0}"
NOFDB_FULL_RPC_FOREGROUND_NVMF_PORT="${NOFDB_FULL_RPC_FOREGROUND_NVMF_PORT:-4420}"
NOFDB_FULL_RPC_BACKGROUND_NVMF_PORT="${NOFDB_FULL_RPC_BACKGROUND_NVMF_PORT:-4421}"
NOFDB_FULL_RPC_OWNER_SOCKET_PRIORITY="${NOFDB_FULL_RPC_OWNER_SOCKET_PRIORITY:-6}"
NOFDB_FULL_RPC_FOREGROUND_TCP_PRIORITY="${NOFDB_FULL_RPC_FOREGROUND_TCP_PRIORITY:-4}"
NOFDB_FULL_RPC_BACKGROUND_TCP_PRIORITY="${NOFDB_FULL_RPC_BACKGROUND_TCP_PRIORITY:-0}"
NOFDB_FULL_RPC_TCP_QOS_MODE="${NOFDB_FULL_RPC_TCP_QOS_MODE:-off}"
NOFDB_FULL_RPC_TCP_QOS_CAPTURE="${NOFDB_FULL_RPC_TCP_QOS_CAPTURE:-1}"
NOFDB_FULL_RPC_TCP_QOS_CLEANUP="${NOFDB_FULL_RPC_TCP_QOS_CLEANUP:-1}"
NOFDB_FULL_RPC_OWNER_RDMA_TRAFFIC_CLASS="${NOFDB_FULL_RPC_OWNER_RDMA_TRAFFIC_CLASS:-184}"
NOFDB_FULL_RPC_FOREGROUND_RDMA_TOS="${NOFDB_FULL_RPC_FOREGROUND_RDMA_TOS:-128}"
NOFDB_FULL_RPC_BACKGROUND_RDMA_TOS="${NOFDB_FULL_RPC_BACKGROUND_RDMA_TOS:-0}"
NOFDB_FULL_RPC_SPDK_EVIDENCE="${NOFDB_FULL_RPC_SPDK_EVIDENCE:-0}"
NOFDB_FULL_RPC_SPDK_EVIDENCE_STRICT="${NOFDB_FULL_RPC_SPDK_EVIDENCE_STRICT:-0}"
NOFDB_FULL_RPC_SPDK_EVIDENCE_RPC_TIMEOUT_SECONDS="${NOFDB_FULL_RPC_SPDK_EVIDENCE_RPC_TIMEOUT_SECONDS:-15}"
NOFDB_FULL_RPC_SPDK_TRACE="${NOFDB_FULL_RPC_SPDK_TRACE:-0}"
NOFDB_FULL_RPC_SPDK_TRACE_GROUPS="${NOFDB_FULL_RPC_SPDK_TRACE_GROUPS:-nvmf_tcp,bdev}"
NOFDB_FULL_RPC_SPDK_TRACE_ENTRIES="${NOFDB_FULL_RPC_SPDK_TRACE_ENTRIES:-1048576}"
NOFDB_FULL_RPC_SPDK_TRACE_DEFER="${NOFDB_FULL_RPC_SPDK_TRACE_DEFER:-1}"
NOFDB_FULL_RPC_SPDK_TRACE_SNAPSHOT_POINTS="${NOFDB_FULL_RPC_SPDK_TRACE_SNAPSHOT_POINTS:-load_end}"
NOFDB_FULL_RPC_WAL_BUFFER_SIZE="${NOFDB_FULL_RPC_WAL_BUFFER_SIZE:-1073741824}"
NOFDB_FULL_RPC_RDMA_CQ_DEPTH="${NOFDB_FULL_RPC_RDMA_CQ_DEPTH:-128}"
NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH="${NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH:-64}"
NOFDB_FULL_RPC_RDMA_BUFFER_SIZE="${NOFDB_FULL_RPC_RDMA_BUFFER_SIZE:-65536}"
NOFDB_FULL_RPC_RDMA_BUFFER_COUNT="${NOFDB_FULL_RPC_RDMA_BUFFER_COUNT:-64}"
NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE="${NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE:-}"
NOFDB_FULL_RPC_SERVER_RDMA_DEVICE="${NOFDB_FULL_RPC_SERVER_RDMA_DEVICE:-}"
NOFDB_FULL_RPC_SERVER_RDMA_DEVICES_CSV="${NOFDB_FULL_RPC_SERVER_RDMA_DEVICES:-}"
NOFDB_FULL_RPC_SERVER_RDMA_DEVICES=()
NOFDB_FULL_RPC_OWNER_CORE_IDS="${NOFDB_FULL_RPC_OWNER_CORE_IDS:-12}"
NOFDB_FULL_RPC_INITIATOR_CORE_IDS="${NOFDB_FULL_RPC_INITIATOR_CORE_IDS:-1,2,3}"
NOFDB_FULL_RPC_BACKGROUND_CORE_IDS="${NOFDB_FULL_RPC_BACKGROUND_CORE_IDS:-6}"
NOFDB_FULL_RPC_FAULT_REPLACEMENT_CORE_IDS="${NOFDB_FULL_RPC_FAULT_REPLACEMENT_CORE_IDS:-13}"
NOFDB_FULL_RPC_FAULT_REPLACEMENT_BACKGROUND_CORE_IDS="${NOFDB_FULL_RPC_FAULT_REPLACEMENT_BACKGROUND_CORE_IDS:-14}"
NOFDB_FULL_RPC_TARGET_RESERVED_CORE_IDS="${NOFDB_FULL_RPC_TARGET_RESERVED_CORE_IDS:-${NOFDB_FULL_RPC_INITIATOR_CORE_IDS},${NOFDB_FULL_RPC_BACKGROUND_CORE_IDS},${NOFDB_FULL_RPC_OWNER_CORE_IDS}}"
NOFDB_FULL_RPC_DB_ROOT="${NOFDB_FULL_RPC_DB_ROOT:-}"
NOFDB_FULL_RPC_CPU_MONITOR="${NOFDB_FULL_RPC_CPU_MONITOR:-0}"
NOFDB_FULL_RPC_CPU_MONITOR_INTERVAL_SECONDS="${NOFDB_FULL_RPC_CPU_MONITOR_INTERVAL_SECONDS:-1}"
NOFDB_FULL_RPC_CPU_MONITOR_MAX_SECONDS="${NOFDB_FULL_RPC_CPU_MONITOR_MAX_SECONDS:-120}"
NOFDB_FULL_RPC_CPU_ACCOUNTING="${NOFDB_FULL_RPC_CPU_ACCOUNTING:-1}"
NOFDB_FULL_RPC_CPU_ACCOUNT_NVMF_TARGET="${NOFDB_FULL_RPC_CPU_ACCOUNT_NVMF_TARGET:-1}"
NOFDB_FULL_RPC_SPLIT_YCSB_PHASES="${NOFDB_FULL_RPC_SPLIT_YCSB_PHASES:-1}"
NOFDB_FULL_RPC_THREAD_MONITOR="${NOFDB_FULL_RPC_THREAD_MONITOR:-0}"
NOFDB_FULL_RPC_THREAD_MONITOR_INTERVAL_SECONDS="${NOFDB_FULL_RPC_THREAD_MONITOR_INTERVAL_SECONDS:-1}"
NOFDB_FULL_RPC_THREAD_MONITOR_MAX_SECONDS="${NOFDB_FULL_RPC_THREAD_MONITOR_MAX_SECONDS:-120}"
NOFDB_FULL_RPC_LATENCY_BREAKDOWN="${NOFDB_FULL_RPC_LATENCY_BREAKDOWN:-0}"
NOFDB_FULL_RPC_LATENCY_SAMPLE_START_OP="${NOFDB_FULL_RPC_LATENCY_SAMPLE_START_OP:-5001}"
NOFDB_FULL_RPC_LATENCY_SAMPLE_COUNT="${NOFDB_FULL_RPC_LATENCY_SAMPLE_COUNT:-2000}"
NOFDB_FULL_RPC_LATENCY_SAMPLE_RATE="${NOFDB_FULL_RPC_LATENCY_SAMPLE_RATE:-1}"
NOFDB_FULL_RPC_REMOTE_LATENCY_SUMMARY="${NOFDB_FULL_RPC_REMOTE_LATENCY_SUMMARY:-0}"
NOFDB_FULL_RPC_COLLECT_REMOTE_SUMMARY_ONLY="${NOFDB_FULL_RPC_COLLECT_REMOTE_SUMMARY_ONLY:-0}"
NOFDB_FULL_RPC_COLLECT_RAW_LATENCY_TSV="${NOFDB_FULL_RPC_COLLECT_RAW_LATENCY_TSV:-1}"
NOFDB_FULL_RPC_COLLECT_TSV_SIZE_LIMIT="${NOFDB_FULL_RPC_COLLECT_TSV_SIZE_LIMIT:-4M}"
NOFDB_FULL_RPC_COLLECT_STAGE_OUTPUTS="${NOFDB_FULL_RPC_COLLECT_STAGE_OUTPUTS:-1}"
NOFDB_FULL_RPC_SERVER_READY_TIMEOUT_SECONDS="${NOFDB_FULL_RPC_SERVER_READY_TIMEOUT_SECONDS:-180}"
NOFDB_FULL_RPC_SERVER_READY_MAX_ATTEMPT="${NOFDB_FULL_RPC_SERVER_READY_MAX_ATTEMPT:-20}"
NOFDB_FULL_RPC_FAIL_ON_SLOW_SERVER_READY="${NOFDB_FULL_RPC_FAIL_ON_SLOW_SERVER_READY:-0}"
NOFDB_FULL_RPC_SERVER_LIVENESS_CHECK_INTERVAL_SECONDS="${NOFDB_FULL_RPC_SERVER_LIVENESS_CHECK_INTERVAL_SECONDS:-10}"
NOFDB_FULL_RPC_SERVER_LIVENESS_MAX_CONSECUTIVE_FAILURES="${NOFDB_FULL_RPC_SERVER_LIVENESS_MAX_CONSECUTIVE_FAILURES:-3}"
NOFDB_FULL_RPC_FAIL_ON_SERVER_FATAL_LOG="${NOFDB_FULL_RPC_FAIL_ON_SERVER_FATAL_LOG:-1}"
NOFDB_FULL_RPC_SKIP_FINAL_REAP_ON_EXIT="${NOFDB_FULL_RPC_SKIP_FINAL_REAP_ON_EXIT:-0}"
NOFDB_FULL_RPC_RESTART_NOF_PER_POINT="${NOFDB_FULL_RPC_RESTART_NOF_PER_POINT:-0}"
NOFDB_FULL_RPC_FORCE_SOURCE_SYNC="${NOFDB_FULL_RPC_FORCE_SOURCE_SYNC:-0}"
NOFDB_FULL_RPC_CLEAN_BUILD="${NOFDB_FULL_RPC_CLEAN_BUILD:-0}"
NOFDB_FULL_RPC_INTERNAL_NIC_RECOVER="${NOFDB_FULL_RPC_INTERNAL_NIC_RECOVER:-1}"
NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH="${NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH:-1}"
NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID="${NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID:-100}"
NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE="${NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE:-0}"
NOFDB_FULL_RPC_BACKGROUND_CHUNKED_WRITE="${NOFDB_FULL_RPC_BACKGROUND_CHUNKED_WRITE:-1}"
NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE="${NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE:-replicated}"
NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY="${NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY:-0}"
NOFDB_FULL_RPC_RPC_REPLICATION_MODE="${NOFDB_FULL_RPC_RPC_REPLICATION_MODE:-0}"
NOFDB_FULL_RPC_READ_CACHE_ENABLED="${NOFDB_FULL_RPC_READ_CACHE_ENABLED:-1}"
NOFDB_FULL_RPC_READ_CACHE_READ_ENTRIES="${NOFDB_FULL_RPC_READ_CACHE_READ_ENTRIES:-1000}"
NOFDB_FULL_RPC_READ_CACHE_RECENT_WRITE_ENTRIES="${NOFDB_FULL_RPC_READ_CACHE_RECENT_WRITE_ENTRIES:-1000}"
NOFDB_FULL_RPC_SPECIAL_BEFORE_RUN="${NOFDB_FULL_RPC_SPECIAL_BEFORE_RUN:-}"
NOFDB_FULL_RPC_QPS_RECORD="${NOFDB_FULL_RPC_QPS_RECORD:-0}"
NOFDB_FULL_RPC_QPS_TIMESTAMPED="${NOFDB_FULL_RPC_QPS_TIMESTAMPED:-0}"
NOFDB_FULL_RPC_FAULT_INJECTION="${NOFDB_FULL_RPC_FAULT_INJECTION:-0}"
NOFDB_FULL_RPC_FAULT_NODE_INDEX="${NOFDB_FULL_RPC_FAULT_NODE_INDEX:-0}"
NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX="${NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX:-1}"
NOFDB_FULL_RPC_FAULT_PREPARE_REPLACEMENT="${NOFDB_FULL_RPC_FAULT_PREPARE_REPLACEMENT:-0}"
NOFDB_FULL_RPC_FAULT_AFTER_SECONDS="${NOFDB_FULL_RPC_FAULT_AFTER_SECONDS:-30}"
NOFDB_FULL_RPC_FAULT_RUN_READY_TIMEOUT_SECONDS="${NOFDB_FULL_RPC_FAULT_RUN_READY_TIMEOUT_SECONDS:-600}"
NOFDB_FULL_RPC_FAULT_HEARTBEAT_PERIOD_MS="${NOFDB_FULL_RPC_FAULT_HEARTBEAT_PERIOD_MS:-50}"
NOFDB_FULL_RPC_FAULT_HEARTBEAT_TIMEOUT_MS="${NOFDB_FULL_RPC_FAULT_HEARTBEAT_TIMEOUT_MS:-50}"
NOFDB_FULL_RPC_FAULT_FAILURE_THRESHOLD="${NOFDB_FULL_RPC_FAULT_FAILURE_THRESHOLD:-2}"
NOFDB_FULL_RPC_FAULT_CONTROL_PORT="${NOFDB_FULL_RPC_FAULT_CONTROL_PORT:-50050}"

if [[ "$NOFDB_FULL_RPC_SERVER_COUNT" -lt 1 ]]; then
  echo "[nofdb-full-rpc] ERROR: full RPC topology requires at least one server" >&2
  exit 2
fi
if [[ "${NOFDB_EVAL_STACK_REQUIRES_STORAGE_INVENTORY:-0}" == "1" ]]; then
  echo "[nofdb-full-rpc] ERROR: RDMA/TCP pool storage inventory is not complete; update selected pool data devices before NoF/SPDK runs" >&2
  exit 2
fi

case "$NOFDB_FULL_RPC_TWITTER_TRACE" in
  1|true|TRUE|yes|YES|on|ON)
    NOFDB_EVAL_REMOTE_YCSB_BUILD_DIR="${NOFDB_EVAL_REMOTE_REPO}/build/deps/ycsb-nofdb-full-rpc-twitter"
    ;;
  *)
    NOFDB_EVAL_REMOTE_YCSB_BUILD_DIR="${NOFDB_EVAL_REMOTE_REPO}/build/deps/ycsb-nofdb-full-rpc"
    ;;
esac
NOFDB_EVAL_YCSB_BINARY="${NOFDB_EVAL_REMOTE_YCSB_BUILD_DIR}/ycsb"

source "$repo_root/test/nofdb/common/cloudlab_common.sh"

full_rpc_log() {
  printf '[nofdb-full-rpc] %s\n' "$*"
}

full_rpc_fail() {
  printf '[nofdb-full-rpc] ERROR: %s\n' "$*" >&2
  exit 2
}

NOFDB_FULL_RPC_TCP_QOS_HELPER="$repo_root/test/evaluation/common/tcp_qos.sh"
if [[ -f "$NOFDB_FULL_RPC_TCP_QOS_HELPER" ]]; then
  source "$NOFDB_FULL_RPC_TCP_QOS_HELPER"
elif [[ -n "${NOFDB_FULL_RPC_TCP_QOS_MODE:-}" &&
        "${NOFDB_FULL_RPC_TCP_QOS_MODE:-off}" != "off" ]]; then
  full_rpc_fail "TCP QoS mode requires helper: $NOFDB_FULL_RPC_TCP_QOS_HELPER"
fi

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

if [[ "$skip_build" -eq 0 ]] &&
   full_rpc_bool_enabled "$NOFDB_FULL_RPC_FORCE_SOURCE_SYNC" &&
   full_rpc_bool_disabled "$NOFDB_FULL_RPC_CLEAN_BUILD"; then
  full_rpc_log "force source sync is enabled; enabling clean build to avoid stale remote objects"
  NOFDB_FULL_RPC_CLEAN_BUILD=1
fi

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

case "$NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE" in
  replicated|local_only)
    ;;
  *)
    full_rpc_fail "invalid NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE=$NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE"
    ;;
esac
if [[ "$NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE" == "local_only" ]] &&
   full_rpc_bool_disabled "$NOFDB_FULL_RPC_A1_ENDPOINT_SPLIT"; then
  full_rpc_fail "NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE=local_only requires NOFDB_FULL_RPC_A1_ENDPOINT_SPLIT=1; otherwise the background NoF mapping falls back to the foreground mapping"
fi
if full_rpc_bool_enabled "$NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY" &&
   full_rpc_bool_disabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH"; then
  full_rpc_fail "NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY=1 requires NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH=1"
fi
if full_rpc_bool_enabled "$NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY" &&
   [[ "$NOFDB_FULL_RPC_REPLICATION_MODE" == "rpc_replication" ]]; then
  full_rpc_fail "NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY=1 is a NoF-replica diagnostic and must not be combined with rpc_replication"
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

full_rpc_replication_factor_values() {
  local value
  for value in ${NOFDB_FULL_RPC_REPLICATION_FACTORS//,/ }; do
    [[ -n "$value" ]] || continue
    [[ "$value" =~ ^[1-9][0-9]*$ ]] || \
      full_rpc_fail "NOFDB_FULL_RPC_REPLICATION_FACTORS has invalid value: $value"
    [[ "$value" -le "${#NOFDB_FULL_RPC_ALL_SERVER_HOSTS[@]}" ]] || \
      full_rpc_fail "RF=$value requires more servers than configured (${#NOFDB_FULL_RPC_ALL_SERVER_HOSTS[@]})"
    printf '%s\n' "$value"
  done
}

full_rpc_select_replication_factor() {
  local rf="$1"
  [[ "$rf" =~ ^[1-9][0-9]*$ ]] || \
    full_rpc_fail "invalid replication factor: $rf"
  [[ "$rf" -le "${#NOFDB_FULL_RPC_ALL_SERVER_HOSTS[@]}" ]] || \
    full_rpc_fail "RF=$rf requires more servers than configured (${#NOFDB_FULL_RPC_ALL_SERVER_HOSTS[@]})"

  NOFDB_FULL_RPC_REPLICATION_FACTOR="$rf"
  NOFDB_FULL_RPC_SERVER_HOSTS=("${NOFDB_FULL_RPC_ALL_SERVER_HOSTS[@]}")
  NOFDB_FULL_RPC_SERVER_IPS=("${NOFDB_FULL_RPC_ALL_SERVER_IPS[@]}")
  NOFDB_FULL_RPC_SERVER_COUNT="${#NOFDB_FULL_RPC_SERVER_HOSTS[@]}"
  NOFDB_FULL_RPC_ROUTE_OWNER_COUNT="$((NOFDB_FULL_RPC_SERVER_COUNT * NOFDB_FULL_RPC_OWNER_THREADS))"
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

full_rpc_ycsb_workload_profile() {
  local workload="$1"
  local read_name="$2"
  local update_name="$3"
  local insert_name="$4"
  local scan_name="$5"
  local rmw_name="$6"
  local dist_name="$7"

  local profile_read_prop profile_update_prop profile_insert_prop profile_scan_prop profile_rmw_prop profile_request_dist
  case "$workload" in
    load|workloada|a)
      profile_read_prop=0.5
      profile_update_prop=0.5
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    workloadb|b)
      profile_read_prop=0.95
      profile_update_prop=0.05
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    random_read)
      profile_read_prop=1
      profile_update_prop=0
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=uniform
      ;;
    single_hot_read)
      profile_read_prop=1
      profile_update_prop=0
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=constant
      ;;
    workloadc|c|hotspot_read)
      profile_read_prop=1
      profile_update_prop=0
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    workloadd|d)
      profile_read_prop=0.95
      profile_update_prop=0
      profile_insert_prop=0.05
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=latest
      ;;
    workloadf|f)
      profile_read_prop=0.5
      profile_update_prop=0
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0.5
      profile_request_dist=zipfian
      ;;
    random_write)
      profile_read_prop=0
      profile_update_prop=1
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=uniform
      ;;
    single_hot_write)
      profile_read_prop=0
      profile_update_prop=1
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=constant
      ;;
    workloadg|g|hotspot_write)
      profile_read_prop=0
      profile_update_prop=1
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    workloadh|h)
      profile_read_prop=0
      profile_update_prop=0
      profile_insert_prop=1
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    twitter_trace)
      profile_read_prop=0
      profile_update_prop=1
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=uniform
      ;;
    *)
      full_rpc_fail "unknown YCSB workload profile: $workload"
      ;;
  esac

  printf -v "$read_name" '%s' "$profile_read_prop"
  printf -v "$update_name" '%s' "$profile_update_prop"
  printf -v "$insert_name" '%s' "$profile_insert_prop"
  printf -v "$scan_name" '%s' "$profile_scan_prop"
  printf -v "$rmw_name" '%s' "$profile_rmw_prop"
  printf -v "$dist_name" '%s' "$profile_request_dist"
}

full_rpc_hotspot_workload_profile() {
  local workload="$1"
  local read_name="$2"
  local update_name="$3"
  local insert_name="$4"
  local scan_name="$5"
  local rmw_name="$6"
  local dist_name="$7"
  local zipfian_name="$8"
  local special_name="$9"

  case "$workload" in
    hotspot_cacheon_*|hotspot_cacheoff_*) ;;
    *) return 1 ;;
  esac

  local rest cache_mode skew profile_request_dist profile_zipfian_constant cache_enabled
  rest="${workload#hotspot_}"
  cache_mode="${rest%%_*}"
  skew="${rest#${cache_mode}_}"
  case "$cache_mode" in
    cacheon) cache_enabled=1 ;;
    cacheoff) cache_enabled=0 ;;
    *) full_rpc_fail "invalid hotspot cache mode in workload: $workload" ;;
  esac
  case "$skew" in
    uniform)
      profile_request_dist=uniform
      profile_zipfian_constant="$NOFDB_FULL_RPC_ZIPFIAN_CONSTANT"
      ;;
    zipf_*)
      profile_request_dist=zipfian
      profile_zipfian_constant="${skew#zipf_}"
      profile_zipfian_constant="${profile_zipfian_constant/p/.}"
      ;;
    *) full_rpc_fail "invalid hotspot skew in workload: $workload" ;;
  esac

  printf -v "$read_name" '%s' 1
  printf -v "$update_name" '%s' 0
  printf -v "$insert_name" '%s' 0
  printf -v "$scan_name" '%s' 0
  printf -v "$rmw_name" '%s' 0
  printf -v "$dist_name" '%s' "$profile_request_dist"
  printf -v "$zipfian_name" '%s' "$profile_zipfian_constant"
  printf -v "$special_name" '%s' "SET_READ_CACHE_ENABLED=${cache_enabled};CLEAR_READ_CACHE"
  return 0
}

full_rpc_run_workloads() {
  local value
  for value in ${NOFDB_FULL_RPC_YCSB_RUN_WORKLOADS//,/ }; do
    [[ -n "$value" ]] && printf '%s\n' "$value"
  done
}

full_rpc_isolated_point_values() {
  local item point_id workload threads
  for item in ${NOFDB_FULL_RPC_ISOLATED_POINT_PLAN//,/ }; do
    [[ -n "$item" ]] || continue
    IFS='|' read -r point_id workload threads <<< "$item"
    [[ "$point_id" =~ ^[A-Za-z0-9_.-]+$ ]] || \
      full_rpc_fail "invalid isolated point id: $point_id"
    [[ "$workload" =~ ^[A-Za-z0-9_.-]+$ ]] || \
      full_rpc_fail "invalid isolated workload: $workload"
    [[ "$threads" =~ ^[1-9][0-9]*$ ]] || \
      full_rpc_fail "invalid isolated client thread count: $threads"
    printf '%s\t%s\t%s\n' "$point_id" "$workload" "$threads"
  done
}

full_rpc_phase_label() {
  local phase="$1"
  local workload="${2:-}"
  if [[ "$phase" == "run" && -n "$workload" ]]; then
    printf 'run_%s\n' "$workload"
  else
    printf '%s\n' "$phase"
  fi
}

full_rpc_safe_label() {
  local value="$1"
  value="${value//[^A-Za-z0-9_.-]/_}"
  printf '%s\n' "$value"
}

full_rpc_remote_stage() {
  cloudlab_remote_stage_dir "$NOFDB_FULL_RPC_STAGE"
}

full_rpc_generate_remote_latency_summary() {
  local stage="$1"
  full_rpc_bool_enabled "$NOFDB_FULL_RPC_REMOTE_LATENCY_SUMMARY" || return 0

  local remote_stage host seen="" repo summary_script
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  repo="$(cloudlab_remote_repo)"
  summary_script="$repo/test/evaluation/04_overall_performance/tools/summarize_nofdb_latency_tsv.py"
  local -a hosts=("$NOFDB_FULL_RPC_YCSB_CLIENT" "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}")
  for host in "${hosts[@]}"; do
    case " $seen " in
      *" $host "*)
        continue
        ;;
    esac
    seen+=" $host"
    if cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$remote_stage") ]]"; then
      full_rpc_log "generate remote latency summary host=$host stage=$stage"
      cloudlab_ssh_bash "$host" "
set -euo pipefail
remote_stage=$(cloudlab_q "$remote_stage")
summary_script=$(cloudlab_q "$summary_script")
[[ -x \"\$summary_script\" || -f \"\$summary_script\" ]] || {
  echo \"missing latency summary tool: \$summary_script\" >&2
  exit 61
}
python3 \"\$summary_script\" --root \"\$remote_stage\" --out-dir \"\$remote_stage/remote_summary\" --host \"\$(hostname -s)\"
"
    fi
  done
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

full_rpc_stop_ycsb_phase_process_tree() {
  local client_dir="$1"
  local pid_name="$2"

  cloudlab_ssh_bash "$NOFDB_FULL_RPC_YCSB_CLIENT" "
set +e
pid_file=$(cloudlab_q "$client_dir/$pid_name")
if [[ -s \"\$pid_file\" ]]; then
  pid=\"\$(cat \"\$pid_file\")\"
  pgid=\"\$(ps -o pgid= -p \"\$pid\" 2>/dev/null | tr -d '[:space:]')\"
  if [[ -n \"\$pgid\" ]]; then
    kill -TERM -- -\"\$pgid\" >/dev/null 2>&1 || true
    sleep 2
    kill -KILL -- -\"\$pgid\" >/dev/null 2>&1 || true
  else
    kill -TERM \"\$pid\" >/dev/null 2>&1 || true
    sleep 2
    kill -KILL \"\$pid\" >/dev/null 2>&1 || true
  fi
fi
" >/dev/null 2>&1 || true
}

full_rpc_check_servers_alive() {
  local round="$1"
  local remote_stage server_idx server_host server_dir
  remote_stage="$(full_rpc_remote_stage)"

  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    if ! cloudlab_ssh_bash "$server_host" "
set -euo pipefail
pid_file=$(cloudlab_q "$server_dir/$round.pid")
[[ -s \"\$pid_file\" ]] || {
  echo \"missing NoFDB server pid file: \$pid_file\" >&2
  exit 71
}
pid=\"\$(cat \"\$pid_file\")\"
if ! kill -0 \"\$pid\" >/dev/null 2>&1 &&
   ! sudo -n kill -0 \"\$pid\" >/dev/null 2>&1; then
  echo \"NoFDB server process is not alive: host=\$(hostname -f 2>/dev/null || hostname) server_idx=$(cloudlab_q "$server_idx") pid=\$pid\" >&2
  exit 72
fi
comm=\"\$(cat \"/proc/\$pid/comm\" 2>/dev/null || sudo -n cat \"/proc/\$pid/comm\" 2>/dev/null || true)\"
case \"\$comm\" in
  nofdb_full_serv|nofdb_full_server)
    ;;
  *)
    echo \"NoFDB server pid has unexpected comm: host=\$(hostname -f 2>/dev/null || hostname) server_idx=$(cloudlab_q "$server_idx") pid=\$pid comm=\$comm\" >&2
    exit 73
    ;;
esac
"; then
      full_rpc_log "server liveness check failed case_round=$round server_idx=$server_idx host=$server_host"
      return 1
    fi
  done
  return 0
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

full_rpc_control_addrs() {
  local idx addrs=""
  for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    if [[ -n "$addrs" ]]; then
      addrs+=","
    fi
    addrs+="${NOFDB_FULL_RPC_SERVER_IPS[$idx]}:${NOFDB_FULL_RPC_FAULT_CONTROL_PORT}"
  done
  printf '%s\n' "$addrs"
}

full_rpc_fault_injection_enabled() {
  full_rpc_bool_enabled "$NOFDB_FULL_RPC_FAULT_INJECTION"
}

full_rpc_fault_injection_enabled_for_phase() {
  local phase_label="$1"
  full_rpc_fault_injection_enabled || return 1
  case "$phase_label" in
    run|run_*|combined)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

full_rpc_fault_validate_indices() {
  [[ "$NOFDB_FULL_RPC_FAULT_NODE_INDEX" =~ ^[0-9]+$ ]] || \
    full_rpc_fail "NOFDB_FULL_RPC_FAULT_NODE_INDEX must be numeric"
  [[ "$NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX" =~ ^[0-9]+$ ]] || \
    full_rpc_fail "NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX must be numeric"
  if (( NOFDB_FULL_RPC_FAULT_NODE_INDEX >= NOFDB_FULL_RPC_SERVER_COUNT )); then
    full_rpc_fail "NOFDB_FULL_RPC_FAULT_NODE_INDEX=$NOFDB_FULL_RPC_FAULT_NODE_INDEX out of range for $NOFDB_FULL_RPC_SERVER_COUNT servers"
  fi
  if (( NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX >= NOFDB_FULL_RPC_SERVER_COUNT )); then
    full_rpc_fail "NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX=$NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX out of range for $NOFDB_FULL_RPC_SERVER_COUNT servers"
  fi
  if (( NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX == NOFDB_FULL_RPC_FAULT_NODE_INDEX )); then
    full_rpc_fail "fault recovery node must be different from failed node"
  fi
}

full_rpc_fault_replacement_db_path() {
  local case_name="$1"
  printf '%s/%s/replacement_failed_%s_on_%s\n' \
    "$NOFDB_FULL_RPC_DB_ROOT" "$case_name" \
    "$NOFDB_FULL_RPC_FAULT_NODE_INDEX" \
    "$NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX"
}

full_rpc_fault_replacement_ports() {
  full_rpc_owner_ports_for_server "$NOFDB_FULL_RPC_FAULT_NODE_INDEX"
}

if full_rpc_fault_injection_enabled; then
  full_rpc_fault_validate_indices
  [[ "$NOFDB_FULL_RPC_FAULT_AFTER_SECONDS" =~ ^[0-9]+$ ]] || \
    full_rpc_fail "NOFDB_FULL_RPC_FAULT_AFTER_SECONDS must be a non-negative integer"
  [[ "$NOFDB_FULL_RPC_FAULT_RUN_READY_TIMEOUT_SECONDS" =~ ^[1-9][0-9]*$ ]] || \
    full_rpc_fail "NOFDB_FULL_RPC_FAULT_RUN_READY_TIMEOUT_SECONDS must be a positive integer"
  [[ "$NOFDB_FULL_RPC_FAULT_CONTROL_PORT" =~ ^[1-9][0-9]*$ ]] || \
    full_rpc_fail "NOFDB_FULL_RPC_FAULT_CONTROL_PORT must be a positive integer"
fi

NOFDB_FULL_RPC_TCP_QOS_ACTIVE_HOSTS=()
NOFDB_FULL_RPC_TCP_QOS_ACTIVE_IPS=()
NOFDB_FULL_RPC_TCP_QOS_ACTIVE_DIRS=()

full_rpc_tcp_qos_enabled_for_case() {
  local case_name="$1"
  [[ "$case_name" == "tcp" ]] || return 1
  case "$NOFDB_FULL_RPC_TCP_QOS_MODE" in
    off|"")
      return 1
      ;;
    prio)
      return 0
      ;;
    *)
      full_rpc_fail "invalid NOFDB_FULL_RPC_TCP_QOS_MODE=$NOFDB_FULL_RPC_TCP_QOS_MODE"
      ;;
  esac
}

full_rpc_tcp_qos_rpc_ports_csv() {
  local idx ports port
  local -a all_ports=()
  for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    ports="$(full_rpc_owner_ports_for_server "$idx")"
    local -a __full_rpc_qos_ports=()
    IFS=',' read -r -a __full_rpc_qos_ports <<< "$ports"
    for port in "${__full_rpc_qos_ports[@]}"; do
      port="${port//[[:space:]]/}"
      [[ -n "$port" ]] || continue
      all_ports+=("$port")
    done
  done
  full_rpc_join_csv "${all_ports[@]}"
}

full_rpc_tcp_qos_round_id() {
  local case_name="$1"
  printf '%s_rf%s_%sct_%sowners\n' \
    "$case_name" "$NOFDB_FULL_RPC_REPLICATION_FACTOR" \
    "$NOFDB_FULL_RPC_CLIENT_THREADS" "$NOFDB_FULL_RPC_ROUTE_OWNER_COUNT"
}

full_rpc_tcp_qos_remote_dir() {
  local case_name="$1"
  local host="$2"
  printf '%s/tcp_qos/%s/%s\n' \
    "$(full_rpc_remote_stage)" "$(full_rpc_tcp_qos_round_id "$case_name")" "$host"
}

full_rpc_tcp_qos_for_each_host() {
  local seen="" host ip idx
  host="$NOFDB_FULL_RPC_YCSB_CLIENT"
  ip="$NOFDB_FULL_RPC_YCSB_CLIENT_IP"
  printf '%s\t%s\n' "$host" "$ip"
  seen+=" $host "
  for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    host="${NOFDB_FULL_RPC_SERVER_HOSTS[$idx]}"
    ip="${NOFDB_FULL_RPC_SERVER_IPS[$idx]}"
    case "$seen" in
      *" $host "*)
        continue
        ;;
    esac
    seen+=" $host "
    printf '%s\t%s\n' "$host" "$ip"
  done
}

full_rpc_tcp_qos_install_for_case() {
  local case_name="$1"
  full_rpc_tcp_qos_enabled_for_case "$case_name" || return 0
  local rpc_ports_csv fg_port bg_port host ip out_dir
  rpc_ports_csv="$(full_rpc_tcp_qos_rpc_ports_csv)"
  fg_port="$NOFDB_FULL_RPC_FOREGROUND_NVMF_PORT"
  bg_port="$NOFDB_FULL_RPC_BACKGROUND_NVMF_PORT"
  full_rpc_log "TCP QoS install mode=$NOFDB_FULL_RPC_TCP_QOS_MODE case=$case_name rpc_ports=$rpc_ports_csv fg_nvmf_port=$fg_port bg_nvmf_port=$bg_port"
  while IFS=$'\t' read -r host ip; do
    [[ -n "$host" ]] || continue
    out_dir="$(full_rpc_tcp_qos_remote_dir "$case_name" "$host")"
    NOFDB_FULL_RPC_TCP_QOS_ACTIVE_HOSTS+=("$host")
    NOFDB_FULL_RPC_TCP_QOS_ACTIVE_IPS+=("$ip")
    NOFDB_FULL_RPC_TCP_QOS_ACTIVE_DIRS+=("$out_dir")
    if full_rpc_bool_enabled "$NOFDB_FULL_RPC_TCP_QOS_CAPTURE"; then
      tcp_qos_snapshot_host "$host" "$ip" "$out_dir" "before"
    fi
    tcp_qos_install_prio_host "$host" "$ip" "$out_dir" \
      "$rpc_ports_csv" "$fg_port" "$bg_port"
  done < <(full_rpc_tcp_qos_for_each_host)
}

full_rpc_tcp_qos_snapshot_for_case() {
  local case_name="$1"
  local label="$2"
  full_rpc_tcp_qos_enabled_for_case "$case_name" || return 0
  full_rpc_bool_enabled "$NOFDB_FULL_RPC_TCP_QOS_CAPTURE" || return 0
  local i host ip out_dir
  for i in "${!NOFDB_FULL_RPC_TCP_QOS_ACTIVE_HOSTS[@]}"; do
    host="${NOFDB_FULL_RPC_TCP_QOS_ACTIVE_HOSTS[$i]}"
    ip="${NOFDB_FULL_RPC_TCP_QOS_ACTIVE_IPS[$i]}"
    out_dir="${NOFDB_FULL_RPC_TCP_QOS_ACTIVE_DIRS[$i]}"
    tcp_qos_snapshot_host "$host" "$ip" "$out_dir" "$label"
  done
}

full_rpc_tcp_qos_cleanup_active() {
  full_rpc_bool_enabled "$NOFDB_FULL_RPC_TCP_QOS_CLEANUP" || return 0
  local i host ip out_dir
  for i in "${!NOFDB_FULL_RPC_TCP_QOS_ACTIVE_HOSTS[@]}"; do
    host="${NOFDB_FULL_RPC_TCP_QOS_ACTIVE_HOSTS[$i]}"
    ip="${NOFDB_FULL_RPC_TCP_QOS_ACTIVE_IPS[$i]}"
    out_dir="${NOFDB_FULL_RPC_TCP_QOS_ACTIVE_DIRS[$i]}"
    tcp_qos_cleanup_host "$host" "$ip" "$out_dir" || true
  done
  NOFDB_FULL_RPC_TCP_QOS_ACTIVE_HOSTS=()
  NOFDB_FULL_RPC_TCP_QOS_ACTIVE_IPS=()
  NOFDB_FULL_RPC_TCP_QOS_ACTIVE_DIRS=()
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

full_rpc_nof_target_stage_for_case() {
  local case_name="$1"
  printf 'prepare_nof_targets_%s_rf%s_%sct_%sowners\n' \
    "$case_name" "$NOFDB_FULL_RPC_REPLICATION_FACTOR" \
    "$NOFDB_FULL_RPC_CLIENT_THREADS" "$NOFDB_FULL_RPC_ROUTE_OWNER_COUNT"
}

full_rpc_nof_target_log_root_for_case() {
  local case_name="$1"
  printf '%s/%s/%s/%s\n' \
    "$NOFDB_EVAL_OUTPUT_ROOT" "$NOFDB_EVAL_EXPERIMENT_ID" \
    "$NOFDB_EVAL_RUN_ID" "$(full_rpc_nof_target_stage_for_case "$case_name")"
}

full_rpc_remember_target_stage() {
  local stage="$1"
  local existing
  if ((${#NOFDB_FULL_RPC_TARGET_STAGES[@]} > 0)); then
    for existing in "${NOFDB_FULL_RPC_TARGET_STAGES[@]}"; do
      [[ "$existing" == "$stage" ]] && return 0
    done
  fi
  NOFDB_FULL_RPC_TARGET_STAGES+=("$stage")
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

full_rpc_join_csv() {
  local IFS=,
  printf '%s\n' "$*"
}

full_rpc_server_node_indices_csv() {
  local idx
  local -a node_indices=()
  for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    node_indices+=("$(full_rpc_server_node_index "$idx")")
  done
  full_rpc_join_csv "${node_indices[@]}"
}

full_rpc_prepare_common_env() {
  local repo setup_base output_root spdk_root spdk_common prewrite_mount
  local node_data_devices_csv node_data_bdfs_csv
  repo="$(cloudlab_remote_repo)"
  setup_base="$(cloudlab_scalar NOFDB_EVAL_SETUP_BASE "$NOFDB_EVAL_HOME")"
  output_root="$(cloudlab_scalar NOFDB_EVAL_OUTPUT_ROOT "$NOFDB_EVAL_OUTPUT_ROOT")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  spdk_common="$(cloudlab_scalar NOFDB_EVAL_SPDK_COMMON_SH "${repo}/setup/evaluation/spdk/spdk_common.sh")"
  prewrite_mount="$(cloudlab_scalar NOFDB_EVAL_PREWRITE_MOUNT_ROOT "/users/${NOFDB_EVAL_USER}/prewrite_scratch")"
  node_data_devices_csv="$(full_rpc_join_csv "${NOFDB_EVAL_NODE_DATA_DEVICES[@]}")"
  node_data_bdfs_csv="$(full_rpc_join_csv "${NOFDB_EVAL_NODE_DATA_BDFS[@]}")"

  printf 'NOFDB_PREPARE_REMOTE_REPO_OVERRIDE=%s ' "$(cloudlab_q "$repo")"
  printf 'NOFDB_PREPARE_SETUP_BASE_OVERRIDE=%s ' "$(cloudlab_q "$setup_base")"
  printf 'NOFDB_PREPARE_OUTPUT_ROOT_OVERRIDE=%s ' "$(cloudlab_q "$output_root")"
  printf 'NOFDB_PREPARE_SPDK_ROOT_OVERRIDE=%s ' "$(cloudlab_q "$spdk_root")"
  printf 'NOFDB_PREPARE_SPDK_COMMON_SH_OVERRIDE=%s ' "$(cloudlab_q "$spdk_common")"
  printf 'NOFDB_PREPARE_PREWRITE_MOUNT_ROOT_OVERRIDE=%s ' "$(cloudlab_q "$prewrite_mount")"
  printf 'NOFDB_PREPARE_NODE_DATA_DEVICES_CSV=%s ' "$(cloudlab_q "$node_data_devices_csv")"
  printf 'NOFDB_PREPARE_NODE_DATA_BDFS_CSV=%s ' "$(cloudlab_q "$node_data_bdfs_csv")"
  printf 'NOFDB_SMOKE_ALLOW_UNMOUNT_PREWRITE=%s ' "$(cloudlab_q "${NOFDB_FULL_RPC_ALLOW_UNMOUNT_PREWRITE:-1}")"
  printf 'NOFDB_SMOKE_ALLOW_UNMOUNT_DATA_MOUNTS=%s ' "$(cloudlab_q "${NOFDB_FULL_RPC_ALLOW_UNMOUNT_DATA_MOUNTS:-1}")"
  printf 'NOFDB_SMOKE_ALLOW_CLEAN_KERNEL_NVMET=%s' "$(cloudlab_q "${NOFDB_FULL_RPC_ALLOW_CLEAN_KERNEL_NVMET:-1}")"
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

full_rpc_a1_endpoint_split_enabled() {
  full_rpc_bool_enabled "$NOFDB_FULL_RPC_A1_ENDPOINT_SPLIT"
}

full_rpc_background_local_only_enabled() {
  [[ "$NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE" == "local_only" ]]
}

full_rpc_storage_local_only_enabled() {
  full_rpc_bool_enabled "$NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY"
}

full_rpc_nvmf_port_for_class() {
  local traffic_class="${1:-foreground}"
  if [[ "$traffic_class" == "background" ]] &&
     full_rpc_a1_endpoint_split_enabled; then
    printf '%s\n' "$NOFDB_FULL_RPC_BACKGROUND_NVMF_PORT"
  else
    printf '%s\n' "$NOFDB_FULL_RPC_FOREGROUND_NVMF_PORT"
  fi
}

full_rpc_tcp_priority_for_class() {
  local traffic_class="${1:-foreground}"
  if [[ "$traffic_class" == "background" ]]; then
    printf '%s\n' "$NOFDB_FULL_RPC_BACKGROUND_TCP_PRIORITY"
  else
    printf '%s\n' "$NOFDB_FULL_RPC_FOREGROUND_TCP_PRIORITY"
  fi
}

full_rpc_nof_transport_id() {
  local nvmf_transport="$1"
  local target_ip="$2"
  local target_idx="$3"
  local traffic_class="${4:-foreground}"
  local port priority
  port="$(full_rpc_nvmf_port_for_class "$traffic_class")"
  case "$nvmf_transport" in
    tcp)
      priority="$(full_rpc_tcp_priority_for_class "$traffic_class")"
      if [[ -n "$priority" ]]; then
        printf 'trtype:tcp adrfam:IPv4 traddr:%s trsvcid:%s subnqn:nqn.2024-12.io.spdk:%s priority:%s\n' \
          "$target_ip" "$port" "$target_idx" "$priority"
      else
        printf 'trtype:tcp adrfam:IPv4 traddr:%s trsvcid:%s subnqn:nqn.2024-12.io.spdk:%s\n' \
          "$target_ip" "$port" "$target_idx"
      fi
      ;;
    rdma)
      printf 'trtype:rdma adrfam:IPv4 traddr:%s trsvcid:%s subnqn:nqn.2024-12.io.spdk:%s\n' \
        "$target_ip" "$port" "$target_idx"
      ;;
    *)
      full_rpc_fail "NoF transport must be tcp or rdma; got $nvmf_transport"
      ;;
  esac
}

full_rpc_nof_server_addrs() {
  local nvmf_transport="${1:-rdma}"
  local local_server_idx="${2:-}"
  local traffic_class="${3:-foreground}"
  local replica_idx idx addrs=""
  case "$nvmf_transport" in
    tcp|rdma)
      ;;
    *)
      full_rpc_fail "NoF transport must be tcp or rdma; got $nvmf_transport"
      ;;
  esac
  if [[ "$NOFDB_FULL_RPC_REPLICATION_MODE" == "rpc_replication" ]] ||
     full_rpc_storage_local_only_enabled; then
    [[ -n "$local_server_idx" ]] || \
      full_rpc_fail "local-only NoF mapping requires local server index"
    printf '%s,trtype:PCIe traddr:%s\n' "$local_server_idx" \
      "$(full_rpc_server_data_bdf "$local_server_idx")"
    return 0
  fi
  if [[ "$traffic_class" == "background" ]] &&
     full_rpc_background_local_only_enabled; then
    [[ -n "$local_server_idx" ]] || \
      full_rpc_fail "background local_only requires local server index for local-only NoF addr"
    printf '%s,trtype:PCIe traddr:%s\n' "$local_server_idx" \
      "$(full_rpc_server_data_bdf "$local_server_idx")"
    return 0
  fi
  [[ -n "$local_server_idx" ]] || \
    full_rpc_fail "replicated NoF mapping requires local server index"
  for ((replica_idx = 0; replica_idx < NOFDB_FULL_RPC_REPLICATION_FACTOR; replica_idx++)); do
    idx=$(((local_server_idx + replica_idx) % NOFDB_FULL_RPC_SERVER_COUNT))
    if [[ -n "$addrs" ]]; then
      addrs+="|"
    fi
    if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH" &&
       [[ -n "$local_server_idx" && "$idx" == "$local_server_idx" ]]; then
      addrs+="${idx},trtype:PCIe traddr:$(full_rpc_server_data_bdf "$idx")"
    else
      addrs+="${idx},$(full_rpc_nof_transport_id "$nvmf_transport" "${NOFDB_FULL_RPC_SERVER_IPS[$idx]}" "$idx" "$traffic_class")"
    fi
  done
  printf '%s\n' "$addrs"
}

full_rpc_expected_nof_addr_entry() {
  local nvmf_transport="$1"
  local local_server_idx="$2"
  local entry_idx="$3"
  local traffic_class="${4:-foreground}"

  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH" &&
     [[ "$entry_idx" == "$local_server_idx" ]]; then
    printf '%s,trtype:PCIe traddr:%s\n' "$entry_idx" \
      "$(full_rpc_server_data_bdf "$entry_idx")"
  else
    printf '%s,%s\n' "$entry_idx" \
      "$(full_rpc_nof_transport_id "$nvmf_transport" "${NOFDB_FULL_RPC_SERVER_IPS[$entry_idx]}" "$entry_idx" "$traffic_class")"
  fi
}

full_rpc_validate_nof_server_addrs_value() {
  local case_name="$1"
  local nvmf_transport="$2"
  local local_server_idx="$3"
  local nof_server_addrs="$4"
  local traffic_class="${5:-foreground}"
  local -a entries=()
  local expected_count replica_idx idx expected entry found node_token

  case "$nvmf_transport" in
    tcp|rdma)
      ;;
    *)
      full_rpc_fail "invalid NoF mapping transport for case=$case_name: $nvmf_transport"
      ;;
  esac

  IFS='|' read -r -a entries <<< "$nof_server_addrs"
  if [[ "$NOFDB_FULL_RPC_REPLICATION_MODE" == "rpc_replication" ]] ||
     full_rpc_storage_local_only_enabled ||
     { [[ "$traffic_class" == "background" ]] &&
       full_rpc_background_local_only_enabled; }; then
    expected_count=1
    expected="$(printf '%s,trtype:PCIe traddr:%s\n' "$local_server_idx" \
      "$(full_rpc_server_data_bdf "$local_server_idx")")"
    if [[ "${#entries[@]}" -ne "$expected_count" || "${entries[0]:-}" != "$expected" ]]; then
      full_rpc_fail "invalid rpc_replication NoF mapping for case=$case_name server=$local_server_idx: expected='$expected' actual='$nof_server_addrs'"
    fi
    return 0
  fi

  expected_count="$NOFDB_FULL_RPC_REPLICATION_FACTOR"
  if [[ "${#entries[@]}" -ne "$expected_count" ]]; then
    full_rpc_fail "invalid NoF mapping entry count for case=$case_name server=$local_server_idx RF=$NOFDB_FULL_RPC_REPLICATION_FACTOR: expected=$expected_count actual=${#entries[@]} mapping='$nof_server_addrs'"
  fi

  for entry in "${entries[@]}"; do
    node_token="${entry%%,*}"
    if [[ ! "$node_token" =~ ^[0-9]+$ ]]; then
      full_rpc_fail "invalid NoF mapping node id for case=$case_name server=$local_server_idx entry='$entry'"
    fi
    if [[ "$node_token" -ge "$NOFDB_FULL_RPC_SERVER_COUNT" ]]; then
      full_rpc_fail "inactive/out-of-range NoF mapping entry for case=$case_name server=$local_server_idx RF=$NOFDB_FULL_RPC_REPLICATION_FACTOR entry='$entry'"
    fi
  done

  for ((replica_idx = 0; replica_idx < NOFDB_FULL_RPC_REPLICATION_FACTOR; replica_idx++)); do
    idx=$(((local_server_idx + replica_idx) % NOFDB_FULL_RPC_SERVER_COUNT))
    expected="$(full_rpc_expected_nof_addr_entry "$nvmf_transport" "$local_server_idx" "$idx" "$traffic_class")"
    found=0
    for entry in "${entries[@]}"; do
      if [[ "$entry" == "$expected" ]]; then
        found=$((found + 1))
      fi
    done
    if [[ "$found" -ne 1 ]]; then
      full_rpc_fail "NoF mapping mismatch for case=$case_name server=$local_server_idx entry=$idx: expected='$expected' actual='$nof_server_addrs'"
    fi
  done
}

full_rpc_validate_all_nof_server_addrs() {
  local case_name="$1"
  local nvmf_transport="$2"
  local server_idx nof_server_addrs background_nof_server_addrs
  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    nof_server_addrs="$(full_rpc_nof_server_addrs "$nvmf_transport" "$server_idx" foreground)"
    full_rpc_validate_nof_server_addrs_value \
      "$case_name" "$nvmf_transport" "$server_idx" "$nof_server_addrs" foreground
    if full_rpc_a1_endpoint_split_enabled; then
      background_nof_server_addrs="$(full_rpc_nof_server_addrs "$nvmf_transport" "$server_idx" background)"
      full_rpc_validate_nof_server_addrs_value \
        "$case_name" "$nvmf_transport" "$server_idx" \
        "$background_nof_server_addrs" background
    fi
  done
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
  local remote_stage local_stage host seen="" tsv_find_expr large_file_expr
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"
  [[ "$NOFDB_FULL_RPC_COLLECT_TSV_SIZE_LIMIT" =~ ^[0-9]+[bcwkMG]?$ ]] || \
    full_rpc_fail "invalid NOFDB_FULL_RPC_COLLECT_TSV_SIZE_LIMIT=$NOFDB_FULL_RPC_COLLECT_TSV_SIZE_LIMIT"
  full_rpc_generate_remote_latency_summary "$stage"
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_COLLECT_REMOTE_SUMMARY_ONLY"; then
    full_rpc_bool_enabled "$NOFDB_FULL_RPC_REMOTE_LATENCY_SUMMARY" || \
      full_rpc_fail "NOFDB_FULL_RPC_COLLECT_REMOTE_SUMMARY_ONLY requires NOFDB_FULL_RPC_REMOTE_LATENCY_SUMMARY=1"
  fi
  tsv_find_expr="-name '*.tsv'"
  large_file_expr="-size +16M"
  if full_rpc_bool_disabled "$NOFDB_FULL_RPC_COLLECT_RAW_LATENCY_TSV"; then
    tsv_find_expr="-name '*.tsv' -size -${NOFDB_FULL_RPC_COLLECT_TSV_SIZE_LIMIT}"
    large_file_expr="-size +${NOFDB_FULL_RPC_COLLECT_TSV_SIZE_LIMIT}"
  fi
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
      if full_rpc_bool_enabled "$NOFDB_FULL_RPC_COLLECT_REMOTE_SUMMARY_ONLY"; then
        cloudlab_tar_remote_selection_to_local "$host" "$remote_stage" "$local_stage/$host" \
          ":" \
          "{ \
            LC_ALL=C find ./remote_summary -type f -name '*.tsv' -print0 2>/dev/null || true; \
            LC_ALL=C find ./client -maxdepth 1 -type f \\( -name '*.export.log' -o -name '*.spec' -o -name '*read_cache_stats.tsv' -o -name '*wal_buffer_stats.tsv' \\) -print0 2>/dev/null || true; \
          }"
      else
        cloudlab_tar_remote_selection_to_local "$host" "$remote_stage" "$local_stage/$host" \
          "LC_ALL=C find . -maxdepth 5 -type f ${large_file_expr} -printf '%s %p\n' > .large_files.txt || true" \
          "LC_ALL=C find . -maxdepth 5 -type f \\( \
            \\( \\( -name '*.log' -o -name '*.out' -o -name '*.err' \\) -size -16M \\) -o \
            -name '*.export.log' -o \
            -name '*.csv' -o \
            \\( ${tsv_find_expr} \\) -o \
            -name '*.pid' -o \
            -name '*.rc' -o \
            -name '*.meta' -o \
            -name '*.json' -o \
            -name '*.txt' -o \
            -name '.large_files.txt' -o \
            -name '*.spec' \
          \\) -print0"
      fi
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
    full_rpc_log "diagnostic-only: forcing local source closure sync; remote git pull is bypassed"
    all_git=0
  fi
  if [[ "$all_git" -eq 1 ]]; then
    while IFS= read -r host; do
      cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
cd \"\$repo\"
askpass=\"\"
if [[ -e \"\$repo/setup/.github_token\" && ! -r \"\$repo/setup/.github_token\" ]]; then
  echo \"GitHub token exists but is not readable by \$(id -un): \$repo/setup/.github_token\" >&2
  exit 65
fi
if [[ -r \"\$repo/setup/.github_token\" ]]; then
  askpass=\"/tmp/nofdb_git_askpass_\$\$.sh\"
  cat > \"\$askpass\" <<'EOF'
#!/usr/bin/env bash
case \"\$1\" in
  *Username*) printf '%s\n' 'x-access-token' ;;
  *) cat \"\$NOFDB_GIT_TOKEN_FILE\" ;;
esac
EOF
  chmod 700 \"\$askpass\"
  export NOFDB_GIT_TOKEN_FILE=\"\$repo/setup/.github_token\"
  export GIT_ASKPASS=\"\$askpass\"
  export GIT_TERMINAL_PROMPT=0
  trap '[[ -z \"\$askpass\" ]] || rm -f \"\$askpass\"' EXIT
fi
git pull --ff-only
git submodule sync deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb
git submodule update --init deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb
git status --short
git submodule status deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb
"
    done < <(full_rpc_source_hosts)
    return 0
  fi

  full_rpc_log "diagnostic-only: remote source has no .git; syncing local source closure"
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
eval_user=$(cloudlab_q "$NOFDB_EVAL_USER")
mkdir -p \"\$repo/src\" \"\$repo/deps/ycsb-nofdb\" \"\$repo/test/nofdb/verification\" \"\$repo/test/nofdb/common\"
rm -rf \
  \"\$repo/src/rpc/brpc\" \
  \"\$repo/src/proto\" \
  \"\$repo/deps/brpc-nofdb\" \
  \"\$repo/deps/rocksdb-nofdb\" \
  \"\$repo/deps/ycsb-nofdb\" \
  \"\$repo/test/nofdb/verification/full_rpc\"
mkdir -p \"\$repo/deps\"
chown -R \"\$eval_user:\$eval_user\" \"\$repo/src\" \"\$repo/deps\" \"\$repo/test\" 2>/dev/null || true
"
  done < <(full_rpc_source_hosts)
  full_rpc_push_source_path src/rpc/brpc
  full_rpc_push_source_path src/proto
  full_rpc_push_source_path test/nofdb/verification/full_rpc
  full_rpc_push_source_path test/evaluation/common
  full_rpc_push_source_path test/evaluation/04_overall_performance/stages/nofdb_full_rpc
  full_rpc_push_source_path test/evaluation/04_overall_performance/tools
  full_rpc_push_source_path test/nofdb/common
  full_rpc_push_source_path test/nofdb/verification/smoke/config.cloudlab
  full_rpc_push_source_path test/nofdb/verification/smoke/prepare_nof_smoke_env.sh
  full_rpc_push_source_path test/nofdb/verification/smoke/prepare_nof_targets.sh
  full_rpc_push_source_path setup/evaluation/spdk/spdk_common.sh
  full_rpc_push_source_path setup/evaluation/spdk/build_spdk_fio.sh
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
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_SPDK_TRACE"; then
    full_rpc_push_source_path deps/spdk-nofdb/examples/nvmf/nvmf/nvmf.c
    full_rpc_rebuild_spdk_trace_target
  fi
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

full_rpc_rebuild_spdk_trace_target() {
  local repo spdk_root host jobs
  repo="$(cloudlab_remote_repo)"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"

  while IFS= read -r host; do
    full_rpc_log "rebuild SPDK trace target on $host"
    cloudlab_ssh_bash "$host" "
set -euo pipefail
spdk_root=$(cloudlab_q "$spdk_root")
jobs=$(cloudlab_q "$jobs")
[[ -d \"\$spdk_root\" ]] || { echo \"missing SPDK root: \$spdk_root\" >&2; exit 10; }
cd \"\$spdk_root\"
[[ -f mk/config.mk ]] || { echo \"SPDK is not configured at \$spdk_root\" >&2; exit 11; }
make -j\"\$jobs\" -C app/trace
make -j\"\$jobs\" -C examples/nvmf
[[ -x build/bin/spdk_trace ]] || { echo \"missing rebuilt spdk_trace\" >&2; exit 12; }
[[ -x build/examples/nvmf ]] || { echo \"missing rebuilt examples/nvmf\" >&2; exit 13; }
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
  while IFS= read -r host; do
    if ((${#tar_extra_args[@]} > 0)); then
      cloudlab_tar_path_to_remote "$host" "$repo_root" "$path" "$repo" "${tar_extra_args[@]}"
    else
      cloudlab_tar_path_to_remote "$host" "$repo_root" "$path" "$repo"
    fi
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

full_rpc_build_spdk_deps() {
  local repo setup_base spdk_root host
  repo="$(cloudlab_remote_repo)"
  setup_base="$(cloudlab_scalar NOFDB_EVAL_SETUP_BASE "$NOFDB_EVAL_HOME")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"

  while IFS= read -r host; do
    full_rpc_log "build SPDK deps on $host"
    cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
setup_base=$(cloudlab_q "$setup_base")
spdk_root=$(cloudlab_q "$spdk_root")
export NOFDB_EVAL_SETUP_BASE=\"\$setup_base\"
export NOFDB_EVAL_REMOTE_REPO=\"\$repo\"
export NOFDB_EVAL_SPDK_ROOT=\"\$spdk_root\"
bash \"\$repo/setup/evaluation/spdk/build_spdk_fio.sh\"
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
  -DNOFDB_BACKGROUND_CHUNKED_WRITE=$(full_rpc_cmake_bool "$NOFDB_FULL_RPC_BACKGROUND_CHUNKED_WRITE") \
  -DNOFDB_DEPS_PREFIX=\"\$deps_prefix\" \
  -DNOFDB_SPDK_ROOT=\"\$spdk_root\" \
  -DNOFDB_BRPC_ROOT=\"\$brpc_root\"
cmake --build \"\$build_dir\" --target rocksdb -j \"\$jobs\"
grep -E '^(NOFDB_LOCAL_PROCESS_PROFILE|NOFDB_WAL_BUFFERED_NVMEOF_MODE|NOFDB_BACKGROUND_CHUNKED_WRITE):' \"\$build_dir/CMakeCache.txt\"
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
  -DNOFDB_BACKGROUND_CHUNKED_WRITE=$(full_rpc_cmake_bool "$NOFDB_FULL_RPC_BACKGROUND_CHUNKED_WRITE") \
  -DNOFDB_BRPC_BUILD_SERVERS=ON
cmake --build \"\$build_dir\" --target nofdb_full_server -j \"\$jobs\"
grep -E '^(NOFDB_WITH_NATIVE_RDMA|NOFDB_BRPC_BUILD_SERVERS|NOFDB_BRPC_BUILD_LEGACY_CLIENT|NOFDB_LOCAL_PROCESS_PROFILE|NOFDB_WAL_BUFFERED_NVMEOF_MODE|NOFDB_BACKGROUND_CHUNKED_WRITE):' \"\$build_dir/CMakeCache.txt\"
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
if $(full_rpc_bool_enabled "$NOFDB_FULL_RPC_PRE_RUN_UPDATE_CONSTANT_KEY" && printf true || printf false); then
  grep -Fq 'Pre-run constant-key update' "\$source_dir/ycsbc.cc" || {
    echo 'YCSB source is missing the pre-run constant-key update implementation' >&2
    exit 22
  }
fi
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
  -DNOFDB_BACKGROUND_CHUNKED_WRITE=$(full_rpc_cmake_bool "$NOFDB_FULL_RPC_BACKGROUND_CHUNKED_WRITE") \
  -DYCSB_NOFDB_BACKEND=ON \
  -DYCSB_NOFDB_LEGACY_BACKEND=OFF \
  -DYCSB_NOFDB_LOCAL_OWNER=OFF \
  -DYCSB_BRPC_ROCKSDB_BASELINE=OFF \
	  -DYCSB_DIRECT_ROCKSDB_BACKEND=OFF \
	  -DYCSB_BLOBFS_ROCKSDB_BACKEND=OFF \
	  -DYCSB_USE_GLOG=OFF \
	  -DTWITTER_TRACE=$(full_rpc_cmake_bool "$NOFDB_FULL_RPC_TWITTER_TRACE") \
	  -DQPS_RECORD=$(full_rpc_cmake_bool "$NOFDB_FULL_RPC_QPS_RECORD")
cmake --build \"\$build_dir\" --target ycsb -j \"\$jobs\"
[[ -x $(cloudlab_q "$(cloudlab_ycsb_binary)") ]] || { echo 'missing YCSB full RPC binary' >&2; exit 21; }
if $(full_rpc_bool_enabled "$NOFDB_FULL_RPC_PRE_RUN_UPDATE_CONSTANT_KEY" && printf true || printf false); then
  grep -aFq 'Pre-run constant-key update' $(cloudlab_q "$(cloudlab_ycsb_binary)") || {
    echo 'YCSB binary is missing the pre-run constant-key update implementation' >&2
    exit 23
  }
fi
grep -E '^(YCSB_NOFDB_BACKEND|YCSB_BRPC_ROCKSDB_BASELINE|YCSB_USE_GLOG|QPS_RECORD|NOFDB_WITH_NATIVE_RDMA|NOFDB_WAL_BUFFERED_NVMEOF_MODE|NOFDB_BACKGROUND_CHUNKED_WRITE):' \"\$build_dir/CMakeCache.txt\"
"
}

full_rpc_prepare_nof() {
  local nvmf_transport="${1:-rdma}"
  local repo target_log_root command target_shm_id
  local server_hosts_csv server_ips_csv server_node_indices_csv
  local extra_nvmf_ports=""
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
  server_hosts_csv="$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}")"
  server_ips_csv="$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_IPS[@]}")"
  server_node_indices_csv="$(full_rpc_server_node_indices_csv)"
  if full_rpc_a1_endpoint_split_enabled; then
    extra_nvmf_ports="$NOFDB_FULL_RPC_BACKGROUND_NVMF_PORT"
  fi
  export NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE="$target_log_root"
  export NOFDB_FULL_RPC_ACTIVE_NVMF_TRANSPORT="$nvmf_transport"
  command="env $(full_rpc_prepare_common_env) NOFDB_PREPARE_CLIENT_OVERRIDE=$(cloudlab_q "$NOFDB_FULL_RPC_YCSB_CLIENT") NOFDB_PREPARE_SERVER_HOSTS_CSV=$(cloudlab_q "$server_hosts_csv") NOFDB_PREPARE_SERVER_IPS_CSV=$(cloudlab_q "$server_ips_csv") NOFDB_PREPARE_SERVER_NODE_INDICES_CSV=$(cloudlab_q "$server_node_indices_csv") NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE=0 NOFDB_SMOKE_SPDK_SHM_ID=$(cloudlab_q "$target_shm_id") NOFDB_SMOKE_NVMF_TRANSPORT=$(cloudlab_q "$nvmf_transport") NOFDB_SMOKE_NVMF_PORT=$(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_NVMF_PORT") NOFDB_SMOKE_NVMF_EXTRA_PORTS=$(cloudlab_q "$extra_nvmf_ports") NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS=$(cloudlab_q "$NOFDB_FULL_RPC_TARGET_RESERVED_CORE_IDS") NOFDB_SMOKE_TCP_DISABLE_C2H_SUCCESS=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_DISABLE_C2H_SUCCESS") NOFDB_SMOKE_TCP_IO_UNIT_SIZE=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_IO_UNIT_SIZE") NOFDB_SMOKE_TCP_MAX_IO_SIZE=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_MAX_IO_SIZE") NOFDB_SMOKE_TCP_IN_CAPSULE_DATA_SIZE=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_IN_CAPSULE_DATA_SIZE") NOFDB_SMOKE_TCP_MAX_QUEUE_DEPTH=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_MAX_QUEUE_DEPTH") NOFDB_SMOKE_TCP_MAX_IO_QPAIRS_PER_CTRLR=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_MAX_IO_QPAIRS_PER_CTRLR") NOFDB_SMOKE_TCP_NUM_SHARED_BUFFERS=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_NUM_SHARED_BUFFERS") NOFDB_SMOKE_TCP_BUF_CACHE_SIZE=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_BUF_CACHE_SIZE") NOFDB_SMOKE_TCP_ZCOPY=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_ZCOPY") NOFDB_SMOKE_TCP_SOCK_PRIORITY=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_SOCK_PRIORITY") NOFDB_SMOKE_TCP_CONTROL_MSG_NUM=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_CONTROL_MSG_NUM") NOFDB_SMOKE_SPDK_TRACE=$(cloudlab_q "$NOFDB_FULL_RPC_SPDK_TRACE") NOFDB_SMOKE_SPDK_TRACE_GROUPS=$(cloudlab_q "$NOFDB_FULL_RPC_SPDK_TRACE_GROUPS") NOFDB_SMOKE_SPDK_TRACE_ENTRIES=$(cloudlab_q "$NOFDB_FULL_RPC_SPDK_TRACE_ENTRIES") NOFDB_SMOKE_SPDK_TRACE_DEFER=$(cloudlab_q "$NOFDB_FULL_RPC_SPDK_TRACE_DEFER") bash $(cloudlab_q "$repo/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") start"
  cloudlab_ssh_bash "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" "$command"
}

full_rpc_wait_shared_spdk_primary() {
  local target_shm_id server_idx server_host spdk_root rc wait_host_log
  if ! full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH"; then
    return 0
  fi
  target_shm_id="$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")"

  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    printf 'wait-shared-spdk host=%s target_idx=%s begin\n' "$server_host" "$server_idx"
    wait_host_log="$(mktemp "${TMPDIR:-/tmp}/nofdb_wait_shared_spdk.XXXXXX")"
    set +e
    cloudlab_ssh_bash "$server_host" "
set -euo pipefail
spdk_root=$(cloudlab_q "$spdk_root")
target_idx=$(cloudlab_q "$server_idx")
target_shm_id=$(cloudlab_q "$target_shm_id")
sock=\"/var/tmp/nofdb-smoke-spdk-\${target_idx}.sock\"
run_dir=\"/var/run/dpdk/spdk\${target_shm_id}\"
for attempt in \$(seq 1 60); do
  run_dir_ready=0
  rpc_ready=0
  if sudo -n test -d \"\$run_dir\" >/dev/null 2>&1; then
    run_dir_ready=1
  fi
  if timeout 5s sudo -n env PYTHONDONTWRITEBYTECODE=1 \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" framework_get_subsystems >/dev/null 2>&1; then
    rpc_ready=1
  fi
  printf 'attempt=%s run_dir_ready=%s rpc_ready=%s sock=%s run_dir=%s\n' \
    \"\$attempt\" \"\$run_dir_ready\" \"\$rpc_ready\" \"\$sock\" \"\$run_dir\"
  if [[ \"\$run_dir_ready\" == \"1\" && \"\$rpc_ready\" == \"1\" ]]; then
    printf 'ready host=%s target_idx=%s sock=%s run_dir=%s\n' \
      \"\$(hostname -f 2>/dev/null || hostname)\" \"\$target_idx\" \"\$sock\" \"\$run_dir\"
    exit 0
  fi
  sleep 1
done
echo \"shared SPDK primary is not ready: host=\$(hostname -f 2>/dev/null || hostname) target_idx=\$target_idx sock=\$sock run_dir=\$run_dir\" >&2
ps -eo pid=,comm=,args= | grep -E \"nvmf|spdk|nofdb_full\" | grep -v grep >&2 || true
sudo -n ls -la \"\$run_dir\" >&2 || true
exit 62
    " >"$wait_host_log" 2>&1
    rc=$?
    set -e
    cat "$wait_host_log"
    if grep -q '^ready host=' "$wait_host_log"; then
      if [[ "$rc" -ne 0 ]]; then
        printf 'wait-shared-spdk host=%s target_idx=%s rc=%s ignored_after_ready_marker\n' \
          "$server_host" "$server_idx" "$rc" >&2
      fi
      rm -f "$wait_host_log"
      printf 'wait-shared-spdk host=%s target_idx=%s ok\n' "$server_host" "$server_idx"
      continue
    fi
    rm -f "$wait_host_log"
    if [[ "$rc" -ne 0 ]]; then
      printf 'wait-shared-spdk host=%s target_idx=%s rc=%s\n' "$server_host" "$server_idx" "$rc" >&2
      return "$rc"
    fi
    printf 'wait-shared-spdk host=%s target_idx=%s ok\n' "$server_host" "$server_idx"
  done
  return 0
}

full_rpc_stop_nof() {
  local nvmf_transport="${1:-${NOFDB_FULL_RPC_ACTIVE_NVMF_TRANSPORT:-rdma}}"
  local repo target_log_root command target_shm_id
  local server_hosts_csv server_ips_csv server_node_indices_csv
  local extra_nvmf_ports=""
  if [[ "$skip_prepare_nof" -ne 0 ]]; then
    return 0
  fi
  repo="$(cloudlab_remote_repo)"
  target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets}"
  target_shm_id="${NOFDB_SMOKE_SPDK_SHM_ID:-200}"
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH"; then
    target_shm_id="$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
  fi
  server_hosts_csv="$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}")"
  server_ips_csv="$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_IPS[@]}")"
  server_node_indices_csv="$(full_rpc_server_node_indices_csv)"
  if full_rpc_a1_endpoint_split_enabled; then
    extra_nvmf_ports="$NOFDB_FULL_RPC_BACKGROUND_NVMF_PORT"
  fi
  command="timeout 120s env $(full_rpc_prepare_common_env) NOFDB_PREPARE_CLIENT_OVERRIDE=$(cloudlab_q "$NOFDB_FULL_RPC_YCSB_CLIENT") NOFDB_PREPARE_SERVER_HOSTS_CSV=$(cloudlab_q "$server_hosts_csv") NOFDB_PREPARE_SERVER_IPS_CSV=$(cloudlab_q "$server_ips_csv") NOFDB_PREPARE_SERVER_NODE_INDICES_CSV=$(cloudlab_q "$server_node_indices_csv") NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE=0 NOFDB_SMOKE_SPDK_SHM_ID=$(cloudlab_q "$target_shm_id") NOFDB_SMOKE_NVMF_TRANSPORT=$(cloudlab_q "$nvmf_transport") NOFDB_SMOKE_NVMF_PORT=$(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_NVMF_PORT") NOFDB_SMOKE_NVMF_EXTRA_PORTS=$(cloudlab_q "$extra_nvmf_ports") NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") bash $(cloudlab_q "$repo/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") stop"
  full_rpc_log "stop NoF targets transport=$nvmf_transport"
  cloudlab_ssh_bash "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" "$command"
}

full_rpc_cleanup() {
  set +e
  local repo target_log_root host server_hosts_csv server_ips_csv server_node_indices_csv
  repo="$(cloudlab_remote_repo)"
  target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets}"
  full_rpc_tcp_qos_snapshot_for_case tcp "trap_cleanup" >/dev/null 2>&1 || true
  full_rpc_tcp_qos_cleanup_active >/dev/null 2>&1 || true
  full_rpc_cleanup_ycsb_processes
  for host in "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    full_rpc_cleanup_server_processes "$host" >/dev/null 2>&1 || true
  done
  if [[ "$skip_prepare_nof" -eq 0 ]]; then
    local cleanup_target_shm_id="${NOFDB_SMOKE_SPDK_SHM_ID:-200}"
    local cleanup_extra_nvmf_ports=""
    if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH"; then
      cleanup_target_shm_id="$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
    fi
    if full_rpc_a1_endpoint_split_enabled; then
      cleanup_extra_nvmf_ports="$NOFDB_FULL_RPC_BACKGROUND_NVMF_PORT"
    fi
    server_hosts_csv="$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}")"
    server_ips_csv="$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_IPS[@]}")"
    server_node_indices_csv="$(full_rpc_server_node_indices_csv)"
    cloudlab_ssh_bash "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" "timeout 120s env $(full_rpc_prepare_common_env) NOFDB_PREPARE_CLIENT_OVERRIDE=$(cloudlab_q "$NOFDB_FULL_RPC_YCSB_CLIENT") NOFDB_PREPARE_SERVER_HOSTS_CSV=$(cloudlab_q "$server_hosts_csv") NOFDB_PREPARE_SERVER_IPS_CSV=$(cloudlab_q "$server_ips_csv") NOFDB_PREPARE_SERVER_NODE_INDICES_CSV=$(cloudlab_q "$server_node_indices_csv") NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE=0 NOFDB_SMOKE_SPDK_SHM_ID=$(cloudlab_q "$cleanup_target_shm_id") NOFDB_SMOKE_NVMF_TRANSPORT=$(cloudlab_q "${NOFDB_FULL_RPC_ACTIVE_NVMF_TRANSPORT:-rdma}") NOFDB_SMOKE_NVMF_PORT=$(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_NVMF_PORT") NOFDB_SMOKE_NVMF_EXTRA_PORTS=$(cloudlab_q "$cleanup_extra_nvmf_ports") NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") bash $(cloudlab_q "$repo/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") stop" >/dev/null 2>&1 || true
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
for _ in {1..50}; do
  [[ -s \"\$pid_file\" ]] && break
  sleep 0.2
done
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

full_rpc_cpu_accounting_enabled() {
  full_rpc_bool_enabled "$NOFDB_FULL_RPC_CPU_ACCOUNTING"
}

full_rpc_cpu_accounting_snapshot() {
  local case_name="$1"
  local round="$2"
  local phase="$3"
  local point="$4"

  full_rpc_cpu_accounting_enabled || return 0

  local repo remote_stage accounting_script server_idx server_host server_dir target_log_root
  repo="$(cloudlab_remote_repo)"
  remote_stage="$(full_rpc_remote_stage)"
  accounting_script="${repo}/test/evaluation/common/process_cpu_accounting.sh"
  target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets}"
  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    cloudlab_ssh_bash "$server_host" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
accounting_script=$(cloudlab_q "$accounting_script")
target_log_root=$(cloudlab_q "$target_log_root")
case_name=$(cloudlab_q "$case_name")
round=$(cloudlab_q "$round")
phase=$(cloudlab_q "$phase")
point=$(cloudlab_q "$point")
server_index=$(cloudlab_q "$server_idx")
pid_file=\"\$server_dir/\${round}.pid\"
target_index=$(cloudlab_q "$server_idx")
target_pid_file=\"\$target_log_root/server_\${target_index}/nvmf_tgt.pid\"
manifest_file=\"\$server_dir/\${round}_\${phase}_cpu_manifest.tsv\"
snapshot_file=\"\$server_dir/\${round}_\${phase}_cpu_\${point}.tsv\"
[[ -s \"\$pid_file\" ]] || { echo \"missing NoFDB server pid file for CPU accounting: \$pid_file\" >&2; exit 70; }
host=\"\$(hostname -f 2>/dev/null || hostname)\"
{
  printf 'system\tstage\tround\tphase\thost\tserver_index\tprocess_label\tprocess_class\tcomponent\tpid\n'
  printf 'nofdb_%s\t%s\t%s\t%s\t%s\t%s\tnofdb_full_server\tapplication\tkv_server\t%s\n' \
    \"\$case_name\" $(cloudlab_q "$NOFDB_FULL_RPC_STAGE") \"\$round\" \"\$phase\" \"\$host\" \"\$server_index\" \"\$(cat \"\$pid_file\")\"
  if [[ $(cloudlab_q "$NOFDB_FULL_RPC_CPU_ACCOUNT_NVMF_TARGET") == "1" ]]; then
    [[ -s \"\$target_pid_file\" ]] || { echo \"missing NoFDB target pid file for CPU accounting: \$target_pid_file\" >&2; exit 70; }
    printf 'nofdb_%s\t%s\t%s\t%s\t%s\t%s\tspdk_nvmf_target\tstorage_stack\tnvmeof_target\t%s\n' \
      \"\$case_name\" $(cloudlab_q "$NOFDB_FULL_RPC_STAGE") \"\$round\" \"\$phase\" \"\$host\" \"\$server_index\" \"\$(cat \"\$target_pid_file\")\"
  fi
} > \"\$manifest_file\"
bash \"\$accounting_script\" snapshot-manifest \"\$manifest_file\" \"\$snapshot_file\" \"\$point\"
"
  done
}

full_rpc_cpu_accounting_diff() {
  local round="$1"
  local phase="$2"

  full_rpc_cpu_accounting_enabled || return 0

  local repo remote_stage accounting_script server_idx server_host server_dir
  repo="$(cloudlab_remote_repo)"
  remote_stage="$(full_rpc_remote_stage)"
  accounting_script="${repo}/test/evaluation/common/process_cpu_accounting.sh"
  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    cloudlab_ssh_bash "$server_host" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
accounting_script=$(cloudlab_q "$accounting_script")
round=$(cloudlab_q "$round")
phase=$(cloudlab_q "$phase")
bash \"\$accounting_script\" diff \
  \"\$server_dir/\${round}_\${phase}_cpu_start.tsv\" \
  \"\$server_dir/\${round}_\${phase}_cpu_end.tsv\" \
  \"\$server_dir/\${round}_\${phase}_cpu_accounting.tsv\"
"
  done
}

full_rpc_full_stack_cpu_enabled() {
  full_rpc_bool_enabled "${NOFDB_FULL_RPC_FULL_STACK_CPU_ACCOUNTING:-${NOFDB_EVAL_FULL_STACK_CPU_ACCOUNTING:-${NOFDB_FULL_RPC_CPU_ACCOUNTING}}}"
}

full_rpc_node_cpu_snapshot() {
  local case_name="$1"
  local round="$2"
  local phase="$3"
  local point="$4"

  full_rpc_full_stack_cpu_enabled || return 0

  local repo remote_stage accounting_script server_idx server_host server_dir
  repo="$(cloudlab_remote_repo)"
  remote_stage="$(full_rpc_remote_stage)"
  accounting_script="${repo}/test/evaluation/common/node_cpu_accounting.sh"
  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    cloudlab_ssh_bash "$server_host" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
accounting_script=$(cloudlab_q "$accounting_script")
case_name=$(cloudlab_q "$case_name")
round=$(cloudlab_q "$round")
phase=$(cloudlab_q "$phase")
point=$(cloudlab_q "$point")
server_index=$(cloudlab_q "$server_idx")
mkdir -p \"\$server_dir\"
host=\"\$(hostname -f 2>/dev/null || hostname)\"
bash \"\$accounting_script\" snapshot \"\$server_dir/\${round}_\${phase}_node_cpu_\${point}.tsv\" \"nofdb_\${case_name}\" $(cloudlab_q "$NOFDB_FULL_RPC_STAGE") \"\$round\" \"\$phase\" \"\$host\" \"\$server_index\" server \"\$point\"
"
  done
}

full_rpc_node_cpu_diff() {
  local round="$1"
  local phase="$2"

  full_rpc_full_stack_cpu_enabled || return 0

  local repo remote_stage accounting_script server_idx server_host server_dir
  repo="$(cloudlab_remote_repo)"
  remote_stage="$(full_rpc_remote_stage)"
  accounting_script="${repo}/test/evaluation/common/node_cpu_accounting.sh"
  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    cloudlab_ssh_bash "$server_host" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
accounting_script=$(cloudlab_q "$accounting_script")
round=$(cloudlab_q "$round")
phase=$(cloudlab_q "$phase")
bash \"\$accounting_script\" diff \
  \"\$server_dir/\${round}_\${phase}_node_cpu_start.tsv\" \
  \"\$server_dir/\${round}_\${phase}_node_cpu_end.tsv\" \
  \"\$server_dir/\${round}_\${phase}_node_cpu.tsv\"
"
  done
}

full_rpc_spdk_evidence_enabled() {
  full_rpc_bool_enabled "$NOFDB_FULL_RPC_SPDK_EVIDENCE"
}

full_rpc_collect_spdk_evidence() {
  local case_name="$1"
  local round="$2"
  local phase="$3"
  local point="$4"

  full_rpc_spdk_evidence_enabled || return 0

  local repo spdk_root spdk_common target_log_root server_idx server_host strict rc evidence_rc=0
  repo="$(cloudlab_remote_repo)"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  spdk_common="$(cloudlab_scalar NOFDB_EVAL_SPDK_COMMON_SH "${repo}/setup/evaluation/spdk/spdk_common.sh")"
  target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets}"
  strict="$NOFDB_FULL_RPC_SPDK_EVIDENCE_STRICT"

  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    set +e
    cloudlab_ssh_bash "$server_host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
spdk_root=$(cloudlab_q "$spdk_root")
spdk_common=$(cloudlab_q "$spdk_common")
target_log_root=$(cloudlab_q "$target_log_root")
case_name=$(cloudlab_q "$case_name")
round=$(cloudlab_q "$round")
phase=$(cloudlab_q "$phase")
point=$(cloudlab_q "$point")
server_idx=$(cloudlab_q "$server_idx")
run_id=$(cloudlab_q "$NOFDB_EVAL_RUN_ID")
rpc_timeout=$(cloudlab_q "$NOFDB_FULL_RPC_SPDK_EVIDENCE_RPC_TIMEOUT_SECONDS")
strict=$(cloudlab_q "$strict")
spdk_trace_enabled=$(cloudlab_q "$NOFDB_FULL_RPC_SPDK_TRACE")
spdk_trace_snapshot_points=$(cloudlab_q "$NOFDB_FULL_RPC_SPDK_TRACE_SNAPSHOT_POINTS")
target_dir=\"\$target_log_root/server_\${server_idx}\"
meta=\"\$target_dir/target.meta\"
evidence_dir=\"\$target_dir/evidence/\${round}/\${phase}_\${point}\"
mkdir -p \"\$evidence_dir\"
[[ -s \"\$meta\" ]] || { echo \"missing NoF target meta for SPDK evidence: \$meta\" >&2; exit 72; }

meta_value() {
  local key=\"\$1\"
  awk -F= -v key=\"\$key\" '\$1 == key { sub(/^[^=]*=/, \"\"); print; exit }' \"\$meta\"
}

sock=\"\$(meta_value sock)\"
nqn=\"\$(meta_value nqn)\"
nvme_ctlr=\"\$(meta_value nvme_ctlr)\"
target_ip=\"\$(meta_value target_ip)\"
bdf=\"\$(meta_value bdf)\"
nvmf_transport=\"\$(meta_value nvmf_transport)\"
shm_id=\"\$(meta_value shm_id)\"
target_app_name=\"\$(meta_value target_app_basename)\"
if [[ -z \"\$target_app_name\" ]]; then
  target_app_name=\"\$(meta_value target_app)\"
fi
evidence_rc=0
phase_point=\"\${phase}_\${point}\"
trace_snapshot_enabled=0
case \"\$spdk_trace_enabled\" in
  1|true|TRUE|yes|YES|on|ON)
    case \",\${spdk_trace_snapshot_points},\" in
      *,all,*|*,\"\${phase_point}\",*)
        trace_snapshot_enabled=1
        ;;
    esac
    ;;
esac

record_rc() {
  local name=\"\$1\"
  local rc=\"\$2\"
  printf '%s\n' \"\$rc\" > \"\$evidence_dir/\${name}.rc\"
  if [[ \"\$rc\" -ne 0 && \"\$strict\" == \"1\" ]]; then
    evidence_rc=\"\$rc\"
  fi
  return 0
}

run_rpc() {
  local name=\"\$1\"
  shift
  set +e
  timeout \"\$rpc_timeout\" sudo -n env PYTHONDONTWRITEBYTECODE=1 \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" \"\$@\" \
    > \"\$evidence_dir/\${name}.json\" 2> \"\$evidence_dir/\${name}.err\"
  local rc=\$?
  set -e
  record_rc \"\$name\" \"\$rc\"
}

run_txt() {
  local name=\"\$1\"
  shift
  set +e
  timeout \"\$rpc_timeout\" \"\$@\" > \"\$evidence_dir/\${name}.txt\" 2> \"\$evidence_dir/\${name}.err\"
  local rc=\$?
  set -e
  record_rc \"\$name\" \"\$rc\"
}

run_trace_snapshot() {
  local name=\"\$1\"
  local trace_bin=\"\"
  if [[ -x \"\$spdk_root/build/bin/spdk_trace\" ]]; then
    trace_bin=\"\$spdk_root/build/bin/spdk_trace\"
  elif [[ -x \"\$spdk_root/build/examples/spdk_trace\" ]]; then
    trace_bin=\"\$spdk_root/build/examples/spdk_trace\"
  fi
  if [[ -z \"\$trace_bin\" || -z \"\$target_app_name\" || -z \"\$shm_id\" ]]; then
    {
      printf 'trace_bin=%s\n' \"\$trace_bin\"
      printf 'target_app_name=%s\n' \"\$target_app_name\"
      printf 'shm_id=%s\n' \"\$shm_id\"
    } > \"\$evidence_dir/\${name}.err\"
    record_rc \"\$name\" 127
    return 0
  fi
  local spdk_ld_path=\"\"
  if [[ -r \"\$spdk_common\" ]]; then
    # shellcheck disable=SC1090
    source \"\$spdk_common\"
    spdk_ld_path=\"\$(nofdb_spdk_ld_library_path \"\$spdk_root\")\"
  fi
  set +e
  timeout \"\$rpc_timeout\" sudo -n env LD_LIBRARY_PATH=\"\$spdk_ld_path\" \"\$trace_bin\" -s \"\$target_app_name\" -i \"\$shm_id\" -j \
    > \"\$evidence_dir/\${name}.json\" 2> \"\$evidence_dir/\${name}.err\"
  local rc=\$?
  set -e
  record_rc \"\$name\" \"\$rc\"
}

cp \"\$meta\" \"\$evidence_dir/target.meta\"
{
  printf 'run_id=%s\n' \"\$run_id\"
  printf 'case=%s\n' \"\$case_name\"
  printf 'round=%s\n' \"\$round\"
  printf 'phase=%s\n' \"\$phase\"
  printf 'point=%s\n' \"\$point\"
  printf 'host=%s\n' \"\$(hostname -f 2>/dev/null || hostname)\"
  printf 'server_idx=%s\n' \"\$server_idx\"
  printf 'target_dir=%s\n' \"\$target_dir\"
  printf 'spdk_root=%s\n' \"\$spdk_root\"
  printf 'spdk_common=%s\n' \"\$spdk_common\"
  printf 'sock=%s\n' \"\$sock\"
  printf 'nqn=%s\n' \"\$nqn\"
  printf 'nvme_ctlr=%s\n' \"\$nvme_ctlr\"
  printf 'target_ip=%s\n' \"\$target_ip\"
  printf 'bdf=%s\n' \"\$bdf\"
  printf 'nvmf_transport=%s\n' \"\$nvmf_transport\"
  printf 'shm_id=%s\n' \"\$shm_id\"
  printf 'target_app_name=%s\n' \"\$target_app_name\"
  date -Is 2>/dev/null | sed 's/^/timestamp=/'
  git -C \"\$spdk_root\" rev-parse --short HEAD 2>/dev/null | sed 's/^/spdk_head=/'
  git -C \"\$spdk_root\" describe --tags --always --dirty 2>/dev/null | sed 's/^/spdk_describe=/'
  printf 'rpc_timeout_seconds=%s\n' \"\$rpc_timeout\"
  printf 'strict=%s\n' \"\$strict\"
  printf 'spdk_trace_enabled=%s\n' \"\$spdk_trace_enabled\"
  printf 'spdk_trace_snapshot_points=%s\n' \"\$spdk_trace_snapshot_points\"
  printf 'trace_snapshot_enabled=%s\n' \"\$trace_snapshot_enabled\"
} > \"\$evidence_dir/evidence.meta\"

run_rpc framework_get_subsystems framework_get_subsystems
run_rpc save_config save_config
run_rpc nvmf_get_transports nvmf_get_transports
run_rpc sock_impl_get_options_posix sock_impl_get_options -i posix
run_rpc framework_get_scheduler framework_get_scheduler
run_rpc iobuf_get_stats iobuf_get_stats
run_rpc nvmf_get_stats nvmf_get_stats
if [[ -n \"\$nqn\" ]]; then
  run_rpc nvmf_subsystem_get_qpairs nvmf_subsystem_get_qpairs \"\$nqn\"
fi
if [[ -n \"\$nvme_ctlr\" ]]; then
  run_rpc bdev_get_iostat_controller bdev_get_iostat -b \"\$nvme_ctlr\" -c
fi
if [[ \"\$trace_snapshot_enabled\" == \"1\" ]]; then
  run_trace_snapshot spdk_trace
else
  printf 'skipped: phase_point=%s snapshot_points=%s trace_enabled=%s\n' \
    \"\$phase_point\" \"\$spdk_trace_snapshot_points\" \"\$spdk_trace_enabled\" \
    > \"\$evidence_dir/spdk_trace.err\"
  : > \"\$evidence_dir/spdk_trace.json\"
  record_rc spdk_trace 0
fi

network_dev=\"\$(ip -o -4 addr show | awk -v ip=\"\$target_ip\" '\$4 ~ \"^\" ip \"/\" { print \$2; exit }')\"
printf 'network_dev=%s\n' \"\$network_dev\" > \"\$evidence_dir/network.meta\"
run_txt ip_s_link ip -s link
if [[ -n \"\$network_dev\" ]]; then
  run_txt internal_nic_ip_s_link ip -s link show dev \"\$network_dev\"
  run_txt internal_nic_ethtool_stats ethtool -S \"\$network_dev\"
  run_txt internal_nic_ethtool_features ethtool -k \"\$network_dev\"
fi
run_txt ss_tinp ss -tinp
run_txt proc_net_netstat cat /proc/net/netstat
run_txt proc_softirqs cat /proc/softirqs
run_txt proc_interrupts cat /proc/interrupts
run_txt sysctl_tcp bash -lc \"sysctl -a 2>/dev/null | grep -E '^(net\\\\.ipv4\\\\.tcp_|net\\\\.ipv4\\\\.(tcp_rmem|tcp_wmem)|net\\\\.core\\\\.(rmem|wmem|somaxconn|busy|netdev))'\"

if [[ \"\$strict\" == \"1\" ]]; then
  exit \"\$evidence_rc\"
fi
exit 0
" >/dev/null
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]]; then
      if full_rpc_bool_enabled "$strict"; then
        full_rpc_log "SPDK evidence collection failed case=$case_name round=$round phase=$phase point=$point server=$server_idx rc=$rc"
        evidence_rc="$rc"
      else
        full_rpc_log "SPDK evidence collection warning case=$case_name round=$round phase=$phase point=$point server=$server_idx ssh_rc=$rc strict=0; inspect per-command .rc files"
      fi
    fi
  done
  return "$evidence_rc"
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
  local max_ready_attempt="$NOFDB_FULL_RPC_SERVER_READY_MAX_ATTEMPT"
  local server_idx

  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    local server_host server_dir ports rc ready_host_log
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    ports="$(full_rpc_owner_ports_for_server "$server_idx")"
    printf 'wait-server-ready host=%s server_idx=%s begin timeout=%s ports=%s\n' \
      "$server_host" "$server_idx" "$timeout_seconds" "$ports"
    ready_host_log="$(mktemp "${TMPDIR:-/tmp}/nofdb_wait_server_ready.XXXXXX")"
    set +e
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
attempt=0
while (( SECONDS < deadline )); do
  attempt=\$((attempt + 1))
  all_ready=1
  for endpoint_port in \"\${owner_ports[@]}\"; do
    if ! ss -H -ltn 2>/dev/null | awk '{print \$4}' | grep -Eq '(^|:)'\$endpoint_port'\$'; then
      all_ready=0
      break
    fi
  done
  if [[ \"\$all_ready\" == \"1\" ]]; then
    printf 'server-ready host=%s round=%s ports=%s pid=%s\n' \
      \"\$(hostname -f 2>/dev/null || hostname)\" \"\$round\" \"\$ports_csv\" \"\$pid\"
    exit 0
  fi
  if ! sudo -n kill -0 \"\$pid\" >/dev/null 2>&1; then
    echo \"server exited while waiting for owner ports: pid=\$pid\" >&2
    tail -n 200 \"\$log_file\" >&2 || true
    exit 33
  fi
  if (( attempt == 1 || attempt % 10 == 0 )); then
    printf 'server-wait host=%s round=%s attempt=%s ports=%s pid=%s\n' \
      \"\$(hostname -f 2>/dev/null || hostname)\" \"\$round\" \"\$attempt\" \"\$ports_csv\" \"\$pid\"
  fi
  sleep 1
done
echo \"server owner ports did not become ready for \$round on $(cloudlab_q "$server_host"): \$ports_csv\" >&2
diag_file=\"$(cloudlab_q "$server_dir")/\${round}.readiness_diag.txt\"
{
  echo \"==== date ====\"
  date -Is || true
  echo \"==== server log tail ====\"
  tail -n 200 \"\$log_file\" || true
  echo \"==== process status ====\"
  ps -p \"\$pid\" -o pid,ppid,stat,psr,pcpu,pmem,etime,wchan:32,comm,args || true
  echo \"==== thread status ====\"
  ps -L -p \"\$pid\" -o pid,tid,psr,pcpu,stat,wchan:32,comm || true
  echo \"==== /proc status ====\"
  sudo -n cat \"/proc/\${pid}/status\" 2>&1 || true
  echo \"==== /proc task stacks ====\"
  for task_dir in /proc/\"\$pid\"/task/*; do
    [[ -d \"\$task_dir\" ]] || continue
    tid=\"\${task_dir##*/}\"
    echo \"---- tid=\$tid comm=\$(cat \"\$task_dir/comm\" 2>/dev/null || true) ----\"
    sudo -n cat \"\$task_dir/stack\" 2>&1 || true
  done
  if command -v gdb >/dev/null 2>&1; then
    echo \"==== gdb thread backtrace ====\"
    timeout 20s sudo -n gdb -q -batch \
      -ex 'set pagination off' \
      -ex 'thread apply all bt' \
      -p \"\$pid\" 2>&1 || true
  else
    echo \"gdb not installed\"
  fi
} >\"\$diag_file\" 2>&1 || true
echo \"==== readiness diagnostics: \$diag_file ====\" >&2
cat \"\$diag_file\" >&2 || true
tail -n 200 \"\$log_file\" >&2 || true
exit 34
    " >"$ready_host_log" 2>&1
    rc=$?
    set -e
    cat "$ready_host_log"
    if grep -q '^server-ready host=' "$ready_host_log"; then
      local max_observed_attempt
      max_observed_attempt="$(
        sed -n 's/.*attempt=\([0-9][0-9]*\).*/\1/p' "$ready_host_log" | sort -n | tail -1
      )"
      max_observed_attempt="${max_observed_attempt:-0}"
      if [[ "$max_ready_attempt" =~ ^[0-9]+$ ]] &&
         [[ "$max_ready_attempt" -gt 0 ]] &&
         [[ "$max_observed_attempt" -gt "$max_ready_attempt" ]]; then
        printf 'wait-server-ready host=%s server_idx=%s slow_start attempts=%s max_allowed=%s\n' \
          "$server_host" "$server_idx" "$max_observed_attempt" "$max_ready_attempt" >&2
        if full_rpc_bool_enabled "$NOFDB_FULL_RPC_FAIL_ON_SLOW_SERVER_READY"; then
          rm -f "$ready_host_log"
          return 35
        fi
      fi
      if [[ "$rc" -ne 0 ]]; then
        printf 'wait-server-ready host=%s server_idx=%s rc=%s ignored_after_ready_marker\n' \
          "$server_host" "$server_idx" "$rc" >&2
      fi
      rm -f "$ready_host_log"
      printf 'wait-server-ready host=%s server_idx=%s ok\n' "$server_host" "$server_idx"
      continue
    fi
    rm -f "$ready_host_log"
    if [[ "$rc" -ne 0 ]]; then
      printf 'wait-server-ready host=%s server_idx=%s rc=%s\n' "$server_host" "$server_idx" "$rc" >&2
      return "$rc"
    fi
    printf 'wait-server-ready host=%s server_idx=%s ok\n' "$server_host" "$server_idx"
  done
  return 0
}

full_rpc_enable_spdk_trace_for_case() {
  local case_name="$1"
  local target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-$(full_rpc_nof_target_log_root_for_case "$case_name")}"
  local server_idx server_host rc=0

  if full_rpc_bool_disabled "$NOFDB_FULL_RPC_SPDK_TRACE"; then
    return 0
  fi
  if full_rpc_bool_disabled "$NOFDB_FULL_RPC_SPDK_TRACE_DEFER"; then
    return 0
  fi

  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    full_rpc_log "enable deferred SPDK trace case=$case_name server_idx=$server_idx host=$server_host"
    if ! cloudlab_ssh_bash "$server_host" "
set -euo pipefail
target_log_root=$(cloudlab_q "$target_log_root")
server_idx=$(cloudlab_q "$server_idx")
target_dir=\"\$target_log_root/server_\${server_idx}\"
meta=\"\$target_dir/target.meta\"
[[ -s \"\$meta\" ]] || { echo \"missing target meta: \$meta\" >&2; exit 70; }
sock=\"\$(awk -F= '\$1 == \"sock\" { print \$2; exit }' \"\$meta\")\"
[[ -n \"\$sock\" ]] || { echo \"missing target RPC sock in \$meta\" >&2; exit 71; }
[[ -S \"\$sock\" ]] || { echo \"target RPC sock is not a socket: \$sock\" >&2; exit 72; }
call_rpc() {
  local method=\"\$1\"
  local out=\"\$2\"
  local err=\"\$3\"
  set +e
  sudo -n env PYTHONDONTWRITEBYTECODE=1 python3 - \"\$sock\" \"\$method\" >\"\$out\" 2>\"\$err\" <<'PY'
import json
import socket
import sys

sock_path = sys.argv[1]
method = sys.argv[2]
req = {\"jsonrpc\": \"2.0\", \"method\": method, \"id\": 1}

client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
client.settimeout(15)
client.connect(sock_path)
client.sendall((json.dumps(req) + \"\\n\").encode(\"utf-8\"))

buf = b\"\"
decoder = json.JSONDecoder()
while True:
    chunk = client.recv(65536)
    if not chunk:
        break
    buf += chunk
    text = buf.decode(\"utf-8\", errors=\"replace\").strip()
    if not text:
        continue
    try:
        obj, _ = decoder.raw_decode(text)
    except json.JSONDecodeError:
        continue
    print(json.dumps(obj, indent=2, sort_keys=True))
    sys.exit(2 if \"error\" in obj else 0)

print(buf.decode(\"utf-8\", errors=\"replace\"))
sys.exit(3)
PY
  local status=\$?
  set -e
  printf '%s\n' \"\$status\" >\"\${out}.rc\"
  return \"\$status\"
}
call_rpc nofdb_trace_init \"\$target_dir/spdk_trace_init.json\" \"\$target_dir/spdk_trace_init.err\"
call_rpc trace_get_info \"\$target_dir/spdk_trace_info_after_init.json\" \"\$target_dir/spdk_trace_info_after_init.err\"
"
    then
      rc=73
    fi
  done

  return "$rc"
}

full_rpc_server_fatal_pattern() {
  printf '%s' 'Assertion|pthread_mutex|NoFDB full server start failed|NoFDB WAL fresh reset I/O failed|NoF local I/O engine poll completion failed|nvme io failed|nof op internal err|Failed to flush tqpair|Bad file descriptor|owning process .*not found|aborting outstanding command|segmentation fault|core dumped|terminate called|std::terminate|AddressSanitizer|FATAL'
}

full_rpc_scan_server_logs_for_fatal() {
  local round="$1"
  local remote_stage="$2"
  if full_rpc_bool_disabled "$NOFDB_FULL_RPC_FAIL_ON_SERVER_FATAL_LOG"; then
    return 0
  fi

  local pattern server_idx server_host server_dir rc=0
  pattern="$(full_rpc_server_fatal_pattern)"
  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    if ! cloudlab_ssh_bash "$server_host" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
round=$(cloudlab_q "$round")
pattern=$(cloudlab_q "$pattern")
log_file=\"\$server_dir/\${round}.log\"
scan_file=\"\$server_dir/\${round}_fatal_scan.tsv\"
if [[ ! -f \"\$log_file\" ]]; then
  echo \"missing server log for fatal scan: \$log_file\" >&2
  exit 61
fi
if grep -En \"\$pattern\" \"\$log_file\" > \"\$scan_file\"; then
  echo \"fatal server log signature in \$log_file\" >&2
  cat \"\$scan_file\" >&2
  exit 61
fi
: > \"\$scan_file\"
"; then
      rc=61
    fi
  done
  return "$rc"
}

full_rpc_check_internal_network_once() {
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

full_rpc_recover_internal_nics() {
  local label="$1"
  local ips_csv host
  ips_csv="$(full_rpc_internal_ips_csv)"
  full_rpc_log "attempt internal NIC recovery after network gate failure: $label"
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "
set +e
label=$(cloudlab_q "$label")
ips_csv=$(cloudlab_q "$ips_csv")
IFS=',' read -r -a ips <<< \"\$ips_csv\"
net_dev=''
for local_ip in \"\${ips[@]}\"; do
  candidate=\"\$(ip -o -4 addr show | awk -v ip=\"\$local_ip\" '\$4 ~ \"^\" ip \"/\" {print \$2; exit}')\"
  if [[ -n \"\$candidate\" ]]; then
    net_dev=\"\$candidate\"
    break
  fi
done
if [[ -z \"\$net_dev\" ]]; then
  exit 0
fi
dev_path=\"\$(readlink -f \"/sys/class/net/\$net_dev/device\" 2>/dev/null || true)\"
dev_bdf=\"\${dev_path##*/}\"
echo \"internal NIC recovery label=\$label host=\$(hostname) dev=\$net_dev bdf=\$dev_bdf\" >&2
if [[ -n \"\$dev_bdf\" ]] && command -v devlink >/dev/null 2>&1 &&
   sudo -n devlink dev show \"pci/\$dev_bdf\" >/dev/null 2>&1; then
  sudo -n devlink health recover \"pci/\$dev_bdf\" reporter tx >/dev/null 2>&1 || true
  sudo -n devlink health recover \"pci/\$dev_bdf\" reporter fw_fatal >/dev/null 2>&1 || true
fi
sudo -n ip link set \"\$net_dev\" up >/dev/null 2>&1 || true
sudo -n ip neigh flush dev \"\$net_dev\" >/dev/null 2>&1 || true
ip -br addr show dev \"\$net_dev\" >&2 || true
" || true
  done < <(full_rpc_source_hosts)
}

full_rpc_check_internal_network() {
  local label="$1"
  local rc
  if full_rpc_check_internal_network_once "$label"; then
    return 0
  fi
  rc=$?
  if full_rpc_bool_disabled "$NOFDB_FULL_RPC_INTERNAL_NIC_RECOVER"; then
    return "$rc"
  fi
  full_rpc_recover_internal_nics "$label" || true
  sleep 2
  full_rpc_check_internal_network_once "${label}-after-nic-recover"
}

full_rpc_post_internal_network_check() {
  local label="$1"
  local rc warning_file
  if full_rpc_check_internal_network "$label"; then
    return 0
  fi
  rc=$?
  warning_file="$NOFDB_EVAL_RAW_DIR/post_network_gate_warnings.tsv"
  mkdir -p "$NOFDB_EVAL_RAW_DIR"
  if [[ ! -s "$warning_file" ]]; then
    printf 'timestamp_utc\tlabel\trc\tnote\n'
  fi
  {
    printf '%s\t%s\t%s\t%s\n' \
      "$(date -u +"%Y-%m-%dT%H:%M:%SZ")" \
      "$label" \
      "$rc" \
      "post-workload internal network gate failed; continuing because this check can be affected by external SSH/DNS control-plane transients"
  } >> "$warning_file"
  full_rpc_log "WARNING: post-workload internal network gate failed label=$label rc=$rc; recorded $warning_file and continuing"
  return 0
}

full_rpc_validate_nof_target_transport() {
  local case_name="$1"
  local expected_transport="$2"
  local target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-$(full_rpc_nof_target_log_root_for_case "$case_name")}"
  local server_idx server_host

  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    cloudlab_ssh_bash "$server_host" "
set -euo pipefail
case_name=$(cloudlab_q "$case_name")
server_idx=$(cloudlab_q "$server_idx")
expected_transport=$(cloudlab_q "$expected_transport")
target_log_root=$(cloudlab_q "$target_log_root")
target_dir=\"\$target_log_root/server_\${server_idx}\"
meta=\"\$target_dir/target.meta\"
subsystems=\"\$target_dir/subsystems.json\"
[[ -s \"\$meta\" ]] || { echo \"missing NoF target meta for case=\$case_name server=\$server_idx: \$meta\" >&2; exit 64; }
actual_transport=\"\$(awk -F= '\$1 == \"nvmf_transport\" { value=tolower(\$2) } END { print value }' \"\$meta\")\"
if [[ \"\$actual_transport\" != \"\$expected_transport\" ]]; then
  echo \"NoF target transport mismatch for case=\$case_name server=\$server_idx: expected=\$expected_transport actual=\$actual_transport meta=\$meta\" >&2
  cat \"\$meta\" >&2
  exit 65
fi
[[ -s \"\$subsystems\" ]] || { echo \"missing NoF subsystem JSON for case=\$case_name server=\$server_idx: \$subsystems\" >&2; exit 66; }
json_trtypes=\"\$(grep -Eo '\"trtype\"[[:space:]]*:[[:space:]]*\"[^\"]+\"' \"\$subsystems\" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]' || true)\"
if ! printf '%s\n' \"\$json_trtypes\" | grep -F '\"trtype\":\"'\"\$expected_transport\"'\"' >/dev/null 2>&1; then
  echo \"NoF listener transport mismatch for case=\$case_name server=\$server_idx: expected=\$expected_transport subsystems=\$subsystems\" >&2
  printf '%s\n' \"\$json_trtypes\" >&2
  exit 67
fi
"
  done
}

full_rpc_prepare_case_nof() {
  local case_name="$1"
  local nvmf_transport target_stage
  nvmf_transport="$(full_rpc_nof_transport_for_case "$case_name")"
  if [[ "$skip_prepare_nof" -ne 0 ]]; then
    full_rpc_check_internal_network "pre-${case_name}-skip-prepare" || return $?
    full_rpc_validate_all_nof_server_addrs "$case_name" "$nvmf_transport"
    return 0
  fi
  target_stage="$(full_rpc_nof_target_stage_for_case "$case_name")"
  full_rpc_remember_target_stage "$target_stage"
  export NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE="$(full_rpc_nof_target_log_root_for_case "$case_name")"
  full_rpc_check_internal_network "pre-${case_name}-prepare" || return $?
  local prepare_log wait_log rc
  prepare_log="$NOFDB_EVAL_RAW_DIR/prepare_nof_${case_name}_rf${NOFDB_FULL_RPC_REPLICATION_FACTOR}_${NOFDB_FULL_RPC_CLIENT_THREADS}ct_${NOFDB_FULL_RPC_ROUTE_OWNER_COUNT}owners.txt"
  wait_log="$NOFDB_EVAL_RAW_DIR/wait_shared_spdk_primary_${case_name}_rf${NOFDB_FULL_RPC_REPLICATION_FACTOR}_${NOFDB_FULL_RPC_CLIENT_THREADS}ct_${NOFDB_FULL_RPC_ROUTE_OWNER_COUNT}owners.txt"
  set +e
  full_rpc_prepare_nof "$nvmf_transport" 2>&1 | tee "$prepare_log"
  rc=${PIPESTATUS[0]}
  set -e
  if [[ "$rc" -ne 0 ]]; then
    full_rpc_log "prepare NoF failed for case=$case_name transport=$nvmf_transport rc=$rc; see $prepare_log"
    return "$rc"
  fi
  set +e
  full_rpc_wait_shared_spdk_primary 2>&1 | tee "$wait_log"
  rc=${PIPESTATUS[0]}
  set -e
  if [[ "$rc" -ne 0 ]]; then
    full_rpc_log "shared SPDK readiness failed for case=$case_name transport=$nvmf_transport rc=$rc; see $wait_log"
    return "$rc"
  fi
  full_rpc_validate_nof_target_transport "$case_name" "$nvmf_transport" || return $?
  full_rpc_validate_all_nof_server_addrs "$case_name" "$nvmf_transport"
  full_rpc_check_internal_network "post-${case_name}-prepare" || return $?
}

full_rpc_write_case_spec() {
  local case_name="$1"
  local dbname="$2"
  local transport="$3"
  local spec_path="$4"
  local nvmf_transport="${5:-unknown}"
  local workload="${6:-}"
  local owner_addrs field_length require_rdma server_hosts server_ips latency_breakdown_enabled tcp_qos_rpc_ports
  local fault_enabled fail_fast control_addrs replacement_ports replacement_core_ids replacement_background_core_ids replacement_db_path
  local replacement_node_ip replacement_nof_server_addrs replacement_owner_thread_num
  local read_prop update_prop insert_prop scan_prop rmw_prop request_dist zipfian_constant special_before_run
  local pre_run_update_constant_key=false
  owner_addrs="$(full_rpc_owner_addrs)"
  server_hosts="$(IFS=,; echo "${NOFDB_FULL_RPC_SERVER_HOSTS[*]}")"
  server_ips="$(IFS=,; echo "${NOFDB_FULL_RPC_SERVER_IPS[*]}")"
  tcp_qos_rpc_ports="$(full_rpc_tcp_qos_rpc_ports_csv)"
  require_rdma=false
  if [[ "$transport" == "rdma" || "$transport" == "native_rdma" ]]; then
    require_rdma=true
  fi
  latency_breakdown_enabled=false
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LATENCY_BREAKDOWN"; then
    latency_breakdown_enabled=true
  fi
  if [[ -n "$workload" ]]; then
    if ! full_rpc_hotspot_workload_profile "$workload" read_prop update_prop insert_prop scan_prop rmw_prop request_dist zipfian_constant special_before_run; then
      full_rpc_ycsb_workload_profile "$workload" read_prop update_prop insert_prop scan_prop rmw_prop request_dist
      zipfian_constant="$NOFDB_FULL_RPC_ZIPFIAN_CONSTANT"
      special_before_run="$NOFDB_FULL_RPC_SPECIAL_BEFORE_RUN"
    fi
  else
    read_prop="$NOFDB_FULL_RPC_READ_PROPORTION"
    update_prop="$NOFDB_FULL_RPC_UPDATE_PROPORTION"
    insert_prop="$NOFDB_FULL_RPC_INSERT_PROPORTION"
    scan_prop="$NOFDB_FULL_RPC_SCAN_PROPORTION"
    rmw_prop="$NOFDB_FULL_RPC_READMODIFYWRITE_PROPORTION"
    request_dist="$NOFDB_FULL_RPC_REQUEST_DISTRIBUTION"
    zipfian_constant="$NOFDB_FULL_RPC_ZIPFIAN_CONSTANT"
    special_before_run="$NOFDB_FULL_RPC_SPECIAL_BEFORE_RUN"
  fi
  if [[ "$workload" == "single_hot_read" ]] &&
     full_rpc_bool_enabled "$NOFDB_FULL_RPC_PRE_RUN_UPDATE_CONSTANT_KEY"; then
    pre_run_update_constant_key=true
  fi
  field_length=$((NOFDB_FULL_RPC_KV_SIZE - NOFDB_FULL_RPC_KEY_OVERHEAD))
  if [[ "$field_length" -lt 1 ]]; then
    full_rpc_fail "KV size $NOFDB_FULL_RPC_KV_SIZE too small for key overhead $NOFDB_FULL_RPC_KEY_OVERHEAD"
  fi
  fault_enabled=false
  fail_fast=true
  control_addrs=""
  replacement_ports=""
  replacement_core_ids=""
  replacement_background_core_ids=""
  replacement_db_path=""
  replacement_node_ip=""
  replacement_nof_server_addrs=""
  replacement_owner_thread_num="$NOFDB_FULL_RPC_OWNER_THREADS"
  if full_rpc_fault_injection_enabled; then
    fault_enabled=true
    fail_fast=false
    if full_rpc_bool_enabled "$NOFDB_FULL_RPC_FAULT_PREPARE_REPLACEMENT" &&
       [[ -z "$special_before_run" ]]; then
      special_before_run="EVAL11_PREPARE_REPLACEMENT"
    fi
    control_addrs="$(full_rpc_control_addrs)"
    replacement_ports="$(full_rpc_fault_replacement_ports)"
    replacement_core_ids="$NOFDB_FULL_RPC_FAULT_REPLACEMENT_CORE_IDS"
    replacement_background_core_ids="$NOFDB_FULL_RPC_FAULT_REPLACEMENT_BACKGROUND_CORE_IDS"
    replacement_db_path="$(full_rpc_fault_replacement_db_path "$case_name")"
    replacement_node_ip="${NOFDB_FULL_RPC_SERVER_IPS[$NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX]}"
    replacement_nof_server_addrs="$(full_rpc_nof_server_addrs "$nvmf_transport" "$NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX" foreground)"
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
readproportion=${read_prop}
updateproportion=${update_prop}
scanproportion=${scan_prop}
insertproportion=${insert_prop}
readmodifywriteproportion=${rmw_prop}
requestdistribution=${request_dist}
requestkey=${NOFDB_FULL_RPC_REQUEST_KEY}
pre_run_update_constant_key=${pre_run_update_constant_key}
zipfianconstant=${zipfian_constant}
eval_point_id=${NOFDB_FULL_RPC_POINT_ID}
eval_client_threads=${NOFDB_FULL_RPC_CLIENT_THREADS}
eval_replication_factor=${NOFDB_FULL_RPC_REPLICATION_FACTOR}
eval_read_cache_enabled=${NOFDB_FULL_RPC_READ_CACHE_ENABLED}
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
nofdb_rdma_buffer_size=${NOFDB_FULL_RPC_RDMA_BUFFER_SIZE}
nofdb_rdma_send_buffer_count=${NOFDB_FULL_RPC_RDMA_BUFFER_COUNT}
nofdb_rdma_recv_buffer_count=${NOFDB_FULL_RPC_RDMA_BUFFER_COUNT}
nofdb_rdma_poll_cq_batch=32
nofdb_rdma_traffic_class=${NOFDB_FULL_RPC_OWNER_RDMA_TRAFFIC_CLASS}
nofdb_tcp_nodelay=${NOFDB_FULL_RPC_TCP_NODELAY}
nofdb_tcp_quickack=${NOFDB_FULL_RPC_TCP_QUICKACK}
nofdb_tcp_socket_priority=${NOFDB_FULL_RPC_OWNER_SOCKET_PRIORITY}
nofdb_tcp_rcvbuf_bytes=${NOFDB_FULL_RPC_OWNER_SOCKET_RCVBUF_BYTES}
nofdb_tcp_sndbuf_bytes=${NOFDB_FULL_RPC_OWNER_SOCKET_SNDBUF_BYTES}
nofdb_full_require_rdma=${require_rdma}
nofdb_replication_mode=${NOFDB_FULL_RPC_REPLICATION_MODE}
nofdb_storage_replica_mode=${NOFDB_FULL_RPC_STORAGE_REPLICA_MODE}
nofdb_storage_local_only=${NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY}
nofdb_wal_buffered_nvmeof_mode=${NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE}
nofdb_background_chunked_write=${NOFDB_FULL_RPC_BACKGROUND_CHUNKED_WRITE}
nofdb_background_replica_mode=${NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE}
nofdb_full_latency_breakdown=${latency_breakdown_enabled}
nofdb_full_latency_breakdown_file=${spec_path%.spec}.client_latency.tsv
nofdb_full_latency_sample_start_op=${NOFDB_FULL_RPC_LATENCY_SAMPLE_START_OP}
nofdb_full_latency_sample_count=${NOFDB_FULL_RPC_LATENCY_SAMPLE_COUNT}
nofdb_full_latency_sample_rate=${NOFDB_FULL_RPC_LATENCY_SAMPLE_RATE}
nofdb_full_special_before_run=${special_before_run}
handler_latency_export_file=${spec_path%.spec}.handler_latency.tsv
nofdb_full_read_cache_stats_file=${spec_path%.spec}.read_cache_stats.tsv
nofdb_full_wal_buffer_stats_file=${spec_path%.spec}.wal_buffer_stats.tsv
nofdb_full_fail_fast=${fail_fast}
nofdb_full_eval11_monitor_enabled=${fault_enabled}
nofdb_full_eval11_control_addrs=${control_addrs}
nofdb_full_eval11_heartbeat_period_ms=${NOFDB_FULL_RPC_FAULT_HEARTBEAT_PERIOD_MS}
nofdb_full_eval11_heartbeat_timeout_ms=${NOFDB_FULL_RPC_FAULT_HEARTBEAT_TIMEOUT_MS}
nofdb_full_eval11_recovery_timeout_ms=${NOFDB_FULL_RPC_FAULT_RECOVERY_TIMEOUT_MS:-60000}
nofdb_full_native_rpc_wait_timeout_ms=${NOFDB_FULL_RPC_NATIVE_WAIT_TIMEOUT_MS:-0}
nofdb_full_native_rpc_fail_endpoint_on_timeout=${NOFDB_FULL_RPC_NATIVE_FAIL_ENDPOINT_ON_TIMEOUT:-1}
nofdb_full_native_rpc_auto_reconnect_failed_endpoint=${NOFDB_FULL_RPC_NATIVE_AUTO_RECONNECT_FAILED_ENDPOINT:-1}
nofdb_full_eval11_failure_threshold=${NOFDB_FULL_RPC_FAULT_FAILURE_THRESHOLD}
nofdb_full_eval11_fault_node_index=${NOFDB_FULL_RPC_FAULT_NODE_INDEX}
nofdb_full_eval11_recovery_node_index=${NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX}
nofdb_full_eval11_owner_thread_num=${replacement_owner_thread_num}
nofdb_full_eval11_replacement_ports=${replacement_ports}
nofdb_full_eval11_replacement_core_ids=${replacement_core_ids}
nofdb_full_eval11_replacement_background_core_ids=${replacement_background_core_ids}
nofdb_full_eval11_replacement_db_path=${replacement_db_path}
nofdb_full_eval11_replacement_node_ip=${replacement_node_ip}
nofdb_full_eval11_nof_server_addrs=${replacement_nof_server_addrs}
nofdb_full_eval11_owner_data_transport=${transport}
nofdb_full_eval11_replication_mode=${NOFDB_FULL_RPC_REPLICATION_MODE}
nofdb_full_eval11_storage_replica_mode=${NOFDB_FULL_RPC_STORAGE_REPLICA_MODE}
nofdb_full_eval11_event_file=${spec_path%.spec}.eval11_client_events.tsv
EOF
  printf 'case=%s\nworkload=%s\nowner_addrs=%s\nclient_host=%s\nserver_hosts=%s\nserver_ips=%s\nreplication_factor=%s\nglobal_owner_count=%s\nowner_threads_per_server=%s\nnvmf_transport=%s\nlocal_pcie_fast_path=%s\nshared_spdk_shm_id=%s\nreplication_mode=%s\nstorage_replica_mode=%s\nstorage_local_only=%s\nwal_buffered_nvmeof_mode=%s\nbackground_chunked_write=%s\nbackground_replica_mode=%s\nbackground_write_chunk_bytes=%s\nbackground_write_chunk_pipeline_depth_per_handle=%s\nrecordcount=%s\noperationcount=%s\nclient_threads=%s\nload_seconds=%s\nruntime_seconds=%s\nphase_pause_seconds=%s\nload_only=%s\nskip_load=%s\nsplit_ycsb_phases=%s\ncpu_accounting=%s\nreadproportion=%s\nupdateproportion=%s\ninsertproportion=%s\nscanproportion=%s\nreadmodifywriteproportion=%s\nrequestdistribution=%s\nzipfianconstant=%s\nspecial_before_run=%s\ntcp_nodelay=%s\ntcp_quickack=%s\ntcp_rcvbuf_bytes=%s\ntcp_sndbuf_bytes=%s\ntcp_disable_c2h_success=%s\nspdk_evidence=%s\na1_endpoint_split=%s\nforeground_nvmf_port=%s\nbackground_nvmf_port=%s\nowner_socket_priority=%s\nforeground_tcp_priority=%s\nbackground_tcp_priority=%s\ntcp_qos_mode=%s\ntcp_qos_rpc_ports=%s\ntcp_qos_capture=%s\ntcp_qos_cleanup=%s\nrdma_buffer_size=%s\nrdma_buffer_count=%s\nowner_rdma_traffic_class=%s\nforeground_rdma_tos=%s\nbackground_rdma_tos=%s\nfault_injection=%s\nfault_node_index=%s\nfault_recovery_node_index=%s\nfault_prepare_replacement=%s\nfault_after_seconds=%s\nfault_control_port=%s\nreplacement_ports=%s\nreplacement_core_ids=%s\nreplacement_background_core_ids=%s\nreplacement_db_path=%s\nreplacement_node_ip=%s\nreplacement_nof_server_addrs=%s\n' \
	  $(cloudlab_q "$case_name") $(cloudlab_q "${workload:-manual}") \
	  $(cloudlab_q "$owner_addrs") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_YCSB_CLIENT") $(cloudlab_q "$server_hosts") \
	  $(cloudlab_q "$server_ips") $(cloudlab_q "$NOFDB_FULL_RPC_REPLICATION_FACTOR") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_ROUTE_OWNER_COUNT") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_THREADS") $(cloudlab_q "$nvmf_transport") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_REPLICATION_MODE") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_STORAGE_REPLICA_MODE") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_CHUNKED_WRITE") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE") \
		  131072 16 \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RECORD_COUNT") $(cloudlab_q "$NOFDB_FULL_RPC_OPERATION_COUNT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_CLIENT_THREADS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_SECONDS") $(cloudlab_q "$NOFDB_FULL_RPC_RUNTIME_SECONDS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_ONLY") $(cloudlab_q "$NOFDB_FULL_RPC_SKIP_LOAD") \
  $(cloudlab_q "$NOFDB_FULL_RPC_SPLIT_YCSB_PHASES") $(cloudlab_q "$NOFDB_FULL_RPC_CPU_ACCOUNTING") \
  $(cloudlab_q "$read_prop") $(cloudlab_q "$update_prop") \
  $(cloudlab_q "$insert_prop") $(cloudlab_q "$scan_prop") \
  $(cloudlab_q "$rmw_prop") $(cloudlab_q "$request_dist") \
  $(cloudlab_q "$zipfian_constant") $(cloudlab_q "$special_before_run") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_NODELAY") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QUICKACK") \
  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_RCVBUF_BYTES") \
  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_SNDBUF_BYTES") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_DISABLE_C2H_SUCCESS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_SPDK_EVIDENCE") \
  $(cloudlab_q "$NOFDB_FULL_RPC_A1_ENDPOINT_SPLIT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_NVMF_PORT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_NVMF_PORT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_PRIORITY") \
  $(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_TCP_PRIORITY") \
  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_TCP_PRIORITY") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QOS_MODE") \
	  $(cloudlab_q "$tcp_qos_rpc_ports") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QOS_CAPTURE") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QOS_CLEANUP") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_SIZE") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_COUNT") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_RDMA_TRAFFIC_CLASS") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_RDMA_TOS") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_RDMA_TOS") \
  $(cloudlab_q "$fault_enabled") \
  $(cloudlab_q "$NOFDB_FULL_RPC_FAULT_NODE_INDEX") \
  $(cloudlab_q "$NOFDB_FULL_RPC_FAULT_RECOVERY_NODE_INDEX") \
  $(cloudlab_q "$NOFDB_FULL_RPC_FAULT_PREPARE_REPLACEMENT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_FAULT_AFTER_SECONDS") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_FAULT_CONTROL_PORT") \
	  $(cloudlab_q "$replacement_ports") \
	  $(cloudlab_q "$replacement_core_ids") \
	  $(cloudlab_q "$replacement_background_core_ids") \
	  $(cloudlab_q "$replacement_db_path") \
  $(cloudlab_q "$replacement_node_ip") \
  $(cloudlab_q "$replacement_nof_server_addrs") \
  > \"\${spec_path%.spec}.meta\"
"
}

full_rpc_inject_fault_after_delay() {
  local round="$1"
  local phase_label="$2"
  local remote_stage="$3"
  local run_ready_host="${4:-}"
  local run_ready_file="${5:-}"
  local failed_idx="$NOFDB_FULL_RPC_FAULT_NODE_INDEX"
  local failed_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$failed_idx]}"
  local failed_dir="$remote_stage/server_${failed_idx}"
  local delay="$NOFDB_FULL_RPC_FAULT_AFTER_SECONDS"
  if [[ -n "$run_ready_host" && -n "$run_ready_file" ]]; then
    full_rpc_log "fault injector waiting for run-ready marker: host=$run_ready_host file=$run_ready_file timeout=${NOFDB_FULL_RPC_FAULT_RUN_READY_TIMEOUT_SECONDS}s"
    if ! cloudlab_ssh_bash "$run_ready_host" "
set -euo pipefail
run_ready_file=$(cloudlab_q "$run_ready_file")
timeout_seconds=$(cloudlab_q "$NOFDB_FULL_RPC_FAULT_RUN_READY_TIMEOUT_SECONDS")
deadline=\$((SECONDS + timeout_seconds))
while [[ ! -s \"\$run_ready_file\" ]]; do
  if (( SECONDS >= deadline )); then
    echo \"timed out waiting for run-ready marker: \$run_ready_file\" >&2
    exit 82
  fi
  sleep 0.1
done
"; then
      full_rpc_log "fault injector failed before arming: missing run-ready marker"
      return 82
    fi
  fi
  full_rpc_log "fault injector armed: phase=$phase_label failed_server=$failed_idx host=$failed_host delay=${delay}s"
  sleep "$delay"
  cloudlab_ssh_bash "$failed_host" "
set -euo pipefail
failed_dir=$(cloudlab_q "$failed_dir")
round=$(cloudlab_q "$round")
phase_label=$(cloudlab_q "$phase_label")
event_file=\"\$failed_dir/\${round}.\${phase_label}.fault_injection.tsv\"
pid_file=\"\$failed_dir/\${round}.pid\"
now_ns=\"\$(date +%s%N)\"
mkdir -p \"\$failed_dir\"
printf 'event\tns\tphase\tpid\n' > \"\$event_file\"
if [[ ! -s \"\$pid_file\" ]]; then
  printf 'missing_pid\t%s\t%s\t\n' \"\$now_ns\" \"\$phase_label\" >> \"\$event_file\"
  echo \"missing NoFDB server pid file for fault injection: \$pid_file\" >&2
  exit 81
fi
pid=\"\$(cat \"\$pid_file\")\"
printf 'kill_kill\t%s\t%s\t%s\n' \"\$now_ns\" \"\$phase_label\" \"\$pid\" >> \"\$event_file\"
sudo -n kill -KILL \"\$pid\" >/dev/null 2>&1 || kill -KILL \"\$pid\" >/dev/null 2>&1 || true
now_ns=\"\$(date +%s%N)\"
printf 'injected\t%s\t%s\t%s\n' \"\$now_ns\" \"\$phase_label\" \"\$pid\" >> \"\$event_file\"
"
}

full_rpc_run_ycsb_phase() {
  local case_name="$1"
  local dbname="$2"
  local client_transport="$3"
  local ycsb_bin="$4"
  local spec_path="$5"
  local client_dir="$6"
  local round="$7"
  local phase_label="$8"
  local load_only="$9"
  local skip_load="${10}"
  local export_name="${11}"
  local log_name="${12}"
  local pid_name="${13}"
  local run_ready_file="$client_dir/${round}.${phase_label}.run_ready.tsv"

  set +e
  cloudlab_ssh_bash "$NOFDB_FULL_RPC_YCSB_CLIENT" "
set -euo pipefail
	client_dir=$(cloudlab_q "$client_dir")
	ycsb_bin=$(cloudlab_q "$ycsb_bin")
	spec_path=$(cloudlab_q "$spec_path")
	twitter_trace_enabled=$(full_rpc_bool_enabled "$NOFDB_FULL_RPC_TWITTER_TRACE" && printf 1 || printf 0)
	twitter_trace_file=$(cloudlab_q "$NOFDB_FULL_RPC_TWITTER_TRACE_FILE")
	round=$(cloudlab_q "$round")
phase_label=$(cloudlab_q "$phase_label")
dbname=$(cloudlab_q "$dbname")
timeout_seconds=$(cloudlab_q "$NOFDB_FULL_RPC_TIMEOUT_SECONDS")
tcp_timeout_ms=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_TIMEOUT_MS")
export_file=\"\$client_dir/$(cloudlab_q "$export_name")\"
log_file=\"\$client_dir/$(cloudlab_q "$log_name")\"
pid_file=\"\$client_dir/$(cloudlab_q "$pid_name")\"
qps_output_file=\"\$client_dir/\${round}.\${phase_label}.qps.log\"
run_ready_file=$(cloudlab_q "$run_ready_file")
	mkdir -p \"\$client_dir\"
	timeout_file=\"\$client_dir/\${round}_\${phase_label}.timeout\"
	rm -f \"\$timeout_file\" \"\$export_file\" \"\$log_file\" \"\$pid_file\" \"\$qps_output_file\" \"\$run_ready_file\"
	twitter_args=()
	if [[ \"\$twitter_trace_enabled\" == 1 ]]; then
	  [[ -n \"\$twitter_trace_file\" ]] || { echo \"NOFDB_FULL_RPC_TWITTER_TRACE_FILE is required\" >&2; exit 72; }
	  [[ -f \"\$twitter_trace_file\" ]] || { echo \"missing Twitter trace: \$twitter_trace_file\" >&2; exit 73; }
	  twitter_args=(-twitter_file \"\$twitter_trace_file\")
	fi
	(
	  run_user=\"\$(id -un)\"
	  sudo -n prlimit --memlock=unlimited:unlimited -- sudo -u \"\$run_user\" \
	    env NOFDB_BRPC_TIMEOUT_MS=\"\$tcp_timeout_ms\" \"\$ycsb_bin\" \
	    -db \"\$dbname\" \
	    -threads $(cloudlab_q "$NOFDB_FULL_RPC_CLIENT_THREADS") \
	    \"\${twitter_args[@]}\" \
	    -P \"\$spec_path\" \
    -recordcount $(cloudlab_q "$NOFDB_FULL_RPC_RECORD_COUNT") \
    -operationcount $(cloudlab_q "$NOFDB_FULL_RPC_OPERATION_COUNT") \
    -load_seconds $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_SECONDS") \
    -runtime_seconds $(cloudlab_q "$NOFDB_FULL_RPC_RUNTIME_SECONDS") \
    -phase_pause_seconds 0 \
    -load_only $(cloudlab_q "$load_only") \
    -skip_load $(cloudlab_q "$skip_load") \
    -exportfile \"\$export_file\" \
    -qps_output_file \"\$qps_output_file\" \
    -qps_timestamped $(cloudlab_q "$NOFDB_FULL_RPC_QPS_TIMESTAMPED") \
    -run_ready_file \"\$run_ready_file\" \
    > \"\$log_file\" 2>&1 &
  ycsb_child=\$!
  echo \"\$ycsb_child\" > \"\$pid_file\"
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
if grep -Eqi 'failed to connect|Connection refused|brpc first try failed|NoFDB full backend .*failed' \"\$log_file\"; then
  echo \"client log contains a data-path failure\" >&2
  exit 43
fi
if [[ ! -s \"\$export_file\" ]]; then
  echo \"missing YCSB export log: \$export_file\" >&2
  exit 44
fi
case \"\$phase_label\" in
  load)
    if grep -Eq '^# Loading records:[[:space:]]*0$|^# Load throughput \\(KOPS\\):[[:space:]]*0(\\.0*)?$' \"\$export_file\"; then
      echo \"YCSB export reports zero load progress\" >&2
      exit 45
    fi
    ;;
  run|run_*)
    if ! grep -Eq '^# Run operations:' \"\$export_file\"; then
      echo \"YCSB export is missing run phase results\" >&2
      exit 46
    fi
    if grep -Eq '^# Run operations:[[:space:]]*0$|^# Run throughput \\(KOPS\\):[[:space:]]*0(\\.0*)?$' \"\$export_file\"; then
      echo \"YCSB export reports zero run progress\" >&2
      exit 47
    fi
    ;;
  combined)
    expect_load=$(cloudlab_q "$(full_rpc_bool_disabled "$NOFDB_FULL_RPC_SKIP_LOAD" && printf true || printf false)")
    expect_run=$(cloudlab_q "$(full_rpc_bool_disabled "$NOFDB_FULL_RPC_LOAD_ONLY" && printf true || printf false)")
    if [[ \"\$expect_load\" == \"true\" ]] && grep -Eq '^# Loading records:[[:space:]]*0$|^# Load throughput \\(KOPS\\):[[:space:]]*0(\\.0*)?$' \"\$export_file\"; then
      echo \"YCSB export reports zero load progress\" >&2
      exit 45
    fi
    if [[ \"\$expect_run\" == \"true\" ]]; then
      if ! grep -Eq '^# Run operations:' \"\$export_file\"; then
        echo \"YCSB export is missing run phase results\" >&2
        exit 46
      fi
      if grep -Eq '^# Run operations:[[:space:]]*0$|^# Run throughput \\(KOPS\\):[[:space:]]*0(\\.0*)?$' \"\$export_file\"; then
        echo \"YCSB export reports zero run progress\" >&2
        exit 47
      fi
    fi
    ;;
esac
" &
  local client_ssh_pid=$!
  sleep 2
  full_rpc_start_cpu_monitor "$NOFDB_FULL_RPC_YCSB_CLIENT" "$client_dir" "$client_dir/$pid_name" "${round}_${phase_label}_client" || true
  local phase_rc=0
  local wait_rc=0
  local fault_rc=0
  local liveness_interval="$NOFDB_FULL_RPC_SERVER_LIVENESS_CHECK_INTERVAL_SECONDS"
  local liveness_max_failures="$NOFDB_FULL_RPC_SERVER_LIVENESS_MAX_CONSECUTIVE_FAILURES"
  local liveness_fail_file
  local liveness_monitor_pid
  local fault_injector_pid=""
  [[ "$liveness_interval" =~ ^[1-9][0-9]*$ ]] || liveness_interval=10
  [[ "$liveness_max_failures" =~ ^[1-9][0-9]*$ ]] || liveness_max_failures=3
  liveness_fail_file="$(mktemp "${TMPDIR:-/tmp}/nofdb_server_liveness.XXXXXX")"
  rm -f "$liveness_fail_file"
  if full_rpc_fault_injection_enabled_for_phase "$phase_label"; then
    full_rpc_inject_fault_after_delay "$round" "$phase_label" "$(full_rpc_remote_stage)" "$NOFDB_FULL_RPC_YCSB_CLIENT" "$run_ready_file" &
    fault_injector_pid=$!
    liveness_monitor_pid=""
  else
    (
      liveness_fail_count=0
      while kill -0 "$client_ssh_pid" >/dev/null 2>&1; do
        if ! full_rpc_check_servers_alive "$round"; then
          liveness_fail_count=$((liveness_fail_count + 1))
          full_rpc_log "server liveness check failed ${liveness_fail_count}/${liveness_max_failures}: round=$round phase=$phase_label"
          if (( liveness_fail_count >= liveness_max_failures )); then
            full_rpc_log "terminating YCSB phase because NoFDB server liveness failed repeatedly: round=$round phase=$phase_label"
            full_rpc_stop_ycsb_phase_process_tree "$client_dir" "$pid_name"
            touch "$liveness_fail_file"
            kill "$client_ssh_pid" >/dev/null 2>&1 || true
            break
          fi
        else
          liveness_fail_count=0
        fi
        sleep "$liveness_interval"
      done
    ) &
    liveness_monitor_pid=$!
  fi
  wait "$client_ssh_pid"
  wait_rc=$?
  if [[ -n "$liveness_monitor_pid" ]]; then
    kill "$liveness_monitor_pid" >/dev/null 2>&1 || true
    wait "$liveness_monitor_pid" >/dev/null 2>&1 || true
  fi
  if [[ -n "$fault_injector_pid" ]]; then
    wait "$fault_injector_pid" >/dev/null 2>&1 || fault_rc=$?
  fi
  if [[ -f "$liveness_fail_file" ]]; then
    phase_rc=72
  elif [[ "$fault_rc" -ne 0 ]]; then
    phase_rc="$fault_rc"
  else
    phase_rc="$wait_rc"
  fi
  rm -f "$liveness_fail_file"
  set -e
  full_rpc_stop_cpu_monitor "$NOFDB_FULL_RPC_YCSB_CLIENT" "$client_dir" "${round}_${phase_label}_client" || true
  return "$phase_rc"
}

full_rpc_run_case() {
  local case_name="$1"
  local server_transport="$2"
  local dbname="$3"
  local client_transport="$4"
  local remote_stage round client_dir spec_path ycsb_bin server_bin owner_addrs nvmf_transport mode_label nofdb_spdk_shm_id
  remote_stage="$(full_rpc_remote_stage)"
  mode_label="$(full_rpc_mode_label)"
  round="${case_name}_${mode_label}_rf${NOFDB_FULL_RPC_REPLICATION_FACTOR}_${NOFDB_FULL_RPC_CLIENT_THREADS}ct_${NOFDB_FULL_RPC_ROUTE_OWNER_COUNT}owners_${NOFDB_FULL_RPC_RECORD_COUNT}rec_${NOFDB_FULL_RPC_OPERATION_COUNT}ops"
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_TWITTER_TRACE"; then
    local trace_label
    trace_label="$NOFDB_FULL_RPC_TWITTER_TRACE_LABEL"
    [[ -n "$trace_label" ]] || trace_label="twitter"
    round="${case_name}_trace-$(full_rpc_safe_label "$trace_label")_${mode_label}_rf${NOFDB_FULL_RPC_REPLICATION_FACTOR}_${NOFDB_FULL_RPC_CLIENT_THREADS}ct_${NOFDB_FULL_RPC_ROUTE_OWNER_COUNT}owners_${NOFDB_FULL_RPC_RECORD_COUNT}rec_${NOFDB_FULL_RPC_OPERATION_COUNT}ops"
  fi
  if [[ -n "$NOFDB_FULL_RPC_POINT_ID" ]]; then
    round="${round}_point-$(full_rpc_safe_label "$NOFDB_FULL_RPC_POINT_ID")"
  fi
  client_dir="$remote_stage/client"
  owner_addrs="$(full_rpc_owner_addrs)"
  nvmf_transport="$(full_rpc_nof_transport_for_case "$case_name")"
  nofdb_spdk_shm_id="$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
  spec_path="$client_dir/${round}.spec"
  ycsb_bin="$(cloudlab_ycsb_binary)"
  server_bin="$(cloudlab_nofdb_binary nofdb_full_server)"

  full_rpc_log "run case=$case_name mode=$mode_label replication=$NOFDB_FULL_RPC_REPLICATION_MODE client_threads=$NOFDB_FULL_RPC_CLIENT_THREADS server_transport=$server_transport client_transport=$client_transport nvmf_transport=$nvmf_transport local_pcie_fast_path=$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH spdk_shm_id=$nofdb_spdk_shm_id owner_addrs=$owner_addrs"
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_YCSB_SEQUENCE"; then
    full_rpc_write_case_spec "$case_name" "$dbname" "$client_transport" "$spec_path" "$nvmf_transport" "$NOFDB_FULL_RPC_YCSB_LOAD_WORKLOAD" || return $?
  else
    full_rpc_write_case_spec "$case_name" "$dbname" "$client_transport" "$spec_path" "$nvmf_transport" || return $?
  fi

  local server_idx
  local a1_endpoint_split_enabled=0
  if full_rpc_a1_endpoint_split_enabled; then
    a1_endpoint_split_enabled=1
  fi
  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    local server_host server_ip server_dir ports db_path owner_core_ids rdma_device global_owner_base latency_breakdown_enabled nof_server_addrs background_nof_server_addrs rpc_replica_owner_addrs
    local control_plane_enabled eval11_event_file eval11_trace_foreground_enabled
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
    control_plane_enabled=false
    if full_rpc_fault_injection_enabled; then
      control_plane_enabled=true
    fi
    eval11_trace_foreground_enabled="$control_plane_enabled"
    eval11_event_file="$server_dir/${round}.eval11_server_events.tsv"
    nof_server_addrs="$(full_rpc_nof_server_addrs "$nvmf_transport" "$server_idx" foreground)"
    background_nof_server_addrs=""
    if full_rpc_a1_endpoint_split_enabled; then
      background_nof_server_addrs="$(full_rpc_nof_server_addrs "$nvmf_transport" "$server_idx" background)"
    fi
    rpc_replica_owner_addrs=""
    if [[ "$NOFDB_FULL_RPC_REPLICATION_MODE" == "rpc_replication" ]]; then
      rpc_replica_owner_addrs="$(full_rpc_replica_owner_addrs_for_server "$server_idx")"
    fi
    full_rpc_validate_nof_server_addrs_value \
      "$case_name" "$nvmf_transport" "$server_idx" "$nof_server_addrs" foreground
    if full_rpc_a1_endpoint_split_enabled; then
      full_rpc_validate_nof_server_addrs_value \
        "$case_name" "$nvmf_transport" "$server_idx" \
        "$background_nof_server_addrs" background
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
foreground_nof_server_addrs=$(cloudlab_q "$nof_server_addrs")
background_nof_server_addrs=$(cloudlab_q "$background_nof_server_addrs")
rpc_replica_owner_addrs=$(cloudlab_q "$rpc_replica_owner_addrs")
nofdb_spdk_shm_id=$(cloudlab_q "$nofdb_spdk_shm_id")
latency_breakdown_enabled=$(cloudlab_q "$latency_breakdown_enabled")
a1_endpoint_split_enabled=$(cloudlab_q "$a1_endpoint_split_enabled")
control_plane_enabled=$(cloudlab_q "$control_plane_enabled")
eval11_trace_foreground_enabled=$(cloudlab_q "$eval11_trace_foreground_enabled")
eval11_event_file=$(cloudlab_q "$eval11_event_file")
mkdir -p \"\$server_dir\"
rm -rf \"\$db_path\"
mkdir -p \"\$db_path\"
mkdir -p \"\$server_dir/breakdown/\$round\"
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
  env NOFDB_SERVER_ADDRS=\"\$nof_server_addrs\" \
      NOFDB_FOREGROUND_SERVER_ADDRS=\"\$foreground_nof_server_addrs\" \
      NOFDB_BACKGROUND_SERVER_ADDRS=\"\$background_nof_server_addrs\" \
      NOFDB_FOREGROUND_NVMF_TRANSPORT_TOS=$(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_RDMA_TOS") \
      NOFDB_BACKGROUND_NVMF_TRANSPORT_TOS=$(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_RDMA_TOS") \
      NOFDB_SPDK_SHM_ID=\"\$nofdb_spdk_shm_id\" \
      NOFDB_SKIP_FINAL_REAP_ON_EXIT=$(cloudlab_q "$NOFDB_FULL_RPC_SKIP_FINAL_REAP_ON_EXIT") \
      NOFDB_EVAL11_TRACE_FOREGROUND=\"\$eval11_trace_foreground_enabled\" \
      \"\$server_bin\" \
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
  --nofdb_read_kv_cache_enabled=$(cloudlab_q "$NOFDB_FULL_RPC_READ_CACHE_ENABLED") \
  --nofdb_read_kv_cache_read_entries=$(cloudlab_q "$NOFDB_FULL_RPC_READ_CACHE_READ_ENTRIES") \
  --nofdb_read_kv_cache_recent_write_entries=$(cloudlab_q "$NOFDB_FULL_RPC_READ_CACHE_RECENT_WRITE_ENTRIES") \
  --enable_control_plane=\"\$control_plane_enabled\" \
  --control_port=$(cloudlab_q "$NOFDB_FULL_RPC_FAULT_CONTROL_PORT") \
  --eval11_monitor_recovery_enabled=\"\$control_plane_enabled\" \
  --eval11_recovery_event_file=\"\$eval11_event_file\" \
  --nofdb_latency_breakdown=\"\$latency_breakdown_enabled\" \
  --nofdb_latency_breakdown_dir=\"\$server_dir/breakdown/\$round\" \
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
  --nofdb_rdma_buffer_size=$(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_SIZE") \
  --nofdb_rdma_send_buffer_count=$(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_COUNT") \
  --nofdb_rdma_recv_buffer_count=$(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_COUNT") \
  --nofdb_rdma_poll_cq_batch=32 \
  --nofdb_rdma_traffic_class=$(cloudlab_q "$NOFDB_FULL_RPC_OWNER_RDMA_TRAFFIC_CLASS") \
  --owner_core_ids=\"\$owner_core_ids\" \
  --background_core_ids=$(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_CORE_IDS") \
  --require_owner_affinity=true \
  --owner_socket_priority=$(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_PRIORITY") \
  --owner_socket_rcvbuf_bytes=$(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_RCVBUF_BYTES") \
  --owner_socket_sndbuf_bytes=$(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_SNDBUF_BYTES") \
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
actual_env_nof_server_addrs=\"\"
actual_env_foreground_nof_server_addrs=\"\"
actual_env_background_nof_server_addrs=\"\"
for candidate_pid in \"\$actual_pid\" \$(pgrep -x nofdb_full_serv 2>/dev/null || true); do
  [[ -n \"\$candidate_pid\" ]] || continue
  env_lines=\"\$(sudo -n strings \"/proc/\${candidate_pid}/environ\" 2>/dev/null || true)\"
  env_addrs=\"\$(printf '%s\n' \"\$env_lines\" | awk 'index(\$0, \"NOFDB_SERVER_ADDRS=\") == 1 { sub(/^NOFDB_SERVER_ADDRS=/, \"\"); print; exit }')\"
  env_foreground_addrs=\"\$(printf '%s\n' \"\$env_lines\" | awk 'index(\$0, \"NOFDB_FOREGROUND_SERVER_ADDRS=\") == 1 { sub(/^NOFDB_FOREGROUND_SERVER_ADDRS=/, \"\"); print; exit }')\"
  env_background_addrs=\"\$(printf '%s\n' \"\$env_lines\" | awk 'index(\$0, \"NOFDB_BACKGROUND_SERVER_ADDRS=\") == 1 { sub(/^NOFDB_BACKGROUND_SERVER_ADDRS=/, \"\"); print; exit }')\"
  if [[ -n \"\$env_addrs\" ]]; then
    actual_env_nof_server_addrs=\"\$env_addrs\"
    actual_env_foreground_nof_server_addrs=\"\$env_foreground_addrs\"
    actual_env_background_nof_server_addrs=\"\$env_background_addrs\"
    break
  fi
done
if [[ \"\$actual_env_nof_server_addrs\" != \"\$nof_server_addrs\" ]]; then
  echo \"NOFDB_SERVER_ADDRS process environment mismatch\" >&2
  echo \"expected: \$nof_server_addrs\" >&2
  echo \"actual:   \$actual_env_nof_server_addrs\" >&2
  ps -eo pid=,ppid=,comm=,args= | grep -E 'nofdb_full|nof_owner' | grep -v grep >&2 || true
  exit 35
fi
if [[ \"\$actual_env_foreground_nof_server_addrs\" != \"\$foreground_nof_server_addrs\" ]]; then
  echo \"NOFDB_FOREGROUND_SERVER_ADDRS process environment mismatch\" >&2
  echo \"expected: \$foreground_nof_server_addrs\" >&2
  echo \"actual:   \$actual_env_foreground_nof_server_addrs\" >&2
  ps -eo pid=,ppid=,comm=,args= | grep -E 'nofdb_full|nof_owner' | grep -v grep >&2 || true
  exit 35
fi
if [[ \"\$a1_endpoint_split_enabled\" == "1" && \"\$actual_env_background_nof_server_addrs\" != \"\$background_nof_server_addrs\" ]]; then
  echo \"NOFDB_BACKGROUND_SERVER_ADDRS process environment mismatch\" >&2
  echo \"expected: \$background_nof_server_addrs\" >&2
  echo \"actual:   \$actual_env_background_nof_server_addrs\" >&2
  ps -eo pid=,ppid=,comm=,args= | grep -E 'nofdb_full|nof_owner' | grep -v grep >&2 || true
  exit 35
fi
    printf 'case=%s\nserver_idx=%s\nserver_host=%s\nserver_ip=%s\nserver_transport=%s\nnvmf_transport=%s\nlocal_pcie_fast_path=%s\nspdk_shm_id=%s\nreplication_factor=%s\nreplication_mode=%s\nstorage_replica_mode=%s\nstorage_local_only=%s\nwal_buffered_nvmeof_mode=%s\nbackground_chunked_write=%s\nbackground_replica_mode=%s\nbackground_write_chunk_bytes=%s\nbackground_write_chunk_pipeline_depth_per_handle=%s\nskip_final_reap_on_exit=%s\nnode_id=%s\nglobal_owner_base=%s\nglobal_owner_count=%s\nowner_threads=%s\nowner_addrs=%s\nrpc_replica_owner_addrs=%s\nnof_server_addrs=%s\nforeground_nof_server_addrs=%s\nbackground_nof_server_addrs=%s\nactual_nof_server_addrs=%s\nactual_foreground_nof_server_addrs=%s\nactual_background_nof_server_addrs=%s\nwal_buffer_size=%s\ntcp_nodelay=%s\ntcp_quickack=%s\ntcp_rcvbuf_bytes=%s\ntcp_sndbuf_bytes=%s\nowner_socket_priority=%s\nrdma_device=%s\nrdma_cq_depth=%s\nrdma_queue_depth=%s\nrdma_buffer_size=%s\nrdma_buffer_count=%s\nowner_rdma_traffic_class=%s\nforeground_rdma_tos=%s\nbackground_rdma_tos=%s\na1_endpoint_split=%s\nforeground_nvmf_port=%s\nbackground_nvmf_port=%s\nforeground_tcp_priority=%s\nbackground_tcp_priority=%s\nserver_pid=%s\nlauncher_pid=%s\ncontrol_plane=%s\ncontrol_port=%s\neval11_recovery_event_file=%s\nlatency_breakdown=%s\nlatency_breakdown_dir=%s\nlatency_sample_start_op=%s\nlatency_sample_count=%s\nlatency_sample_rate=%s\n' \
  $(cloudlab_q "$case_name") $(cloudlab_q "$server_idx") \
  $(cloudlab_q "$server_host") $(cloudlab_q "$server_ip") \
  $(cloudlab_q "$server_transport") $(cloudlab_q "$nvmf_transport") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH") \"\$nofdb_spdk_shm_id\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_REPLICATION_FACTOR") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_REPLICATION_MODE") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_STORAGE_REPLICA_MODE") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_CHUNKED_WRITE") \
		  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE") \
		  131072 16 \
	  $(cloudlab_q "$NOFDB_FULL_RPC_SKIP_FINAL_REAP_ON_EXIT") \
  $(cloudlab_q "$server_idx") \
  $(cloudlab_q "$global_owner_base") $(cloudlab_q "$NOFDB_FULL_RPC_ROUTE_OWNER_COUNT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_THREADS") $(cloudlab_q "$owner_addrs") \
  \"\$rpc_replica_owner_addrs\" \
  \"\$nof_server_addrs\" \"\$foreground_nof_server_addrs\" \
  \"\$background_nof_server_addrs\" \
  \"\$actual_env_nof_server_addrs\" \
  \"\$actual_env_foreground_nof_server_addrs\" \
  \"\$actual_env_background_nof_server_addrs\" \"\$wal_buffer\" \
    $(cloudlab_q "$NOFDB_FULL_RPC_TCP_NODELAY") \
    $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QUICKACK") \
    $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_RCVBUF_BYTES") \
    $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_SNDBUF_BYTES") \
    $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_PRIORITY") \
  \"\$nofdb_rdma_device\" \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_CQ_DEPTH") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_SIZE") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_COUNT") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_RDMA_TRAFFIC_CLASS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_RDMA_TOS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_RDMA_TOS") \
  \"\$a1_endpoint_split_enabled\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_NVMF_PORT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_NVMF_PORT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_FOREGROUND_TCP_PRIORITY") \
  $(cloudlab_q "$NOFDB_FULL_RPC_BACKGROUND_TCP_PRIORITY") \
  \"\$actual_pid\" \"\$launcher_pid\" \"\$control_plane_enabled\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_FAULT_CONTROL_PORT") \
  \"\$eval11_event_file\" \"\$latency_breakdown_enabled\" \
  \"\$server_dir/breakdown/\$round\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_LATENCY_SAMPLE_START_OP") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LATENCY_SAMPLE_COUNT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LATENCY_SAMPLE_RATE") > \"\$server_dir/\${round}.meta\"
  "; then
      full_rpc_log "case $case_name server[$server_idx] failed to start"
      for cleanup_host in "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
        full_rpc_cleanup_server_processes "$cleanup_host" >/dev/null 2>&1 || true
      done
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
    for cleanup_host in "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
      full_rpc_cleanup_server_processes "$cleanup_host" >/dev/null 2>&1 || true
    done
    return 32
  fi
  if ! full_rpc_enable_spdk_trace_for_case "$case_name"; then
    full_rpc_log "case $case_name failed deferred SPDK trace init"
    for cleanup_host in "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
      full_rpc_cleanup_server_processes "$cleanup_host" >/dev/null 2>&1 || true
    done
    return 36
  fi

  cloudlab_ssh_bash "$NOFDB_FULL_RPC_YCSB_CLIENT" "
set -euo pipefail
client_dir=$(cloudlab_q "$client_dir")
round=$(cloudlab_q "$round")
dbname=$(cloudlab_q "$dbname")
timeout_seconds=$(cloudlab_q "$NOFDB_FULL_RPC_TIMEOUT_SECONDS")
tcp_timeout_ms=$(cloudlab_q "$NOFDB_FULL_RPC_TCP_TIMEOUT_MS")
mkdir -p \"\$client_dir\"
timeout_file=\"\$client_dir/\${round}.timeout\"
rm -f \"\$timeout_file\"
printf 'case=%s\ndbname=%s\nclient_transport=%s\nnvmf_transport=%s\nreplication_factor=%s\nclient_threads=%s\nrecordcount=%s\noperationcount=%s\nload_seconds=%s\nruntime_seconds=%s\nphase_pause_seconds=%s\nload_only=%s\nskip_load=%s\nsplit_ycsb_phases=%s\ncpu_accounting=%s\nreadproportion=%s\nupdateproportion=%s\ninsertproportion=%s\nscanproportion=%s\nrequestdistribution=%s\ntimeout_seconds=%s\ntcp_timeout_ms=%s\ntcp_nodelay=%s\ntcp_quickack=%s\ntcp_rcvbuf_bytes=%s\ntcp_sndbuf_bytes=%s\ntcp_disable_c2h_success=%s\nspdk_evidence=%s\ntcp_qos_mode=%s\ntcp_qos_rpc_ports=%s\ntcp_qos_capture=%s\ntcp_qos_cleanup=%s\nrdma_device=%s\nrdma_cq_depth=%s\nrdma_queue_depth=%s\nrdma_buffer_size=%s\nrdma_buffer_count=%s\n' \
  $(cloudlab_q "$case_name") \"\$dbname\" $(cloudlab_q "$client_transport") \
  $(cloudlab_q "$nvmf_transport") \
  $(cloudlab_q "$NOFDB_FULL_RPC_REPLICATION_FACTOR") \
  $(cloudlab_q "$NOFDB_FULL_RPC_CLIENT_THREADS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_RECORD_COUNT") $(cloudlab_q "$NOFDB_FULL_RPC_OPERATION_COUNT") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_SECONDS") $(cloudlab_q "$NOFDB_FULL_RPC_RUNTIME_SECONDS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_LOAD_ONLY") $(cloudlab_q "$NOFDB_FULL_RPC_SKIP_LOAD") \
  $(cloudlab_q "$NOFDB_FULL_RPC_SPLIT_YCSB_PHASES") $(cloudlab_q "$NOFDB_FULL_RPC_CPU_ACCOUNTING") \
  $(cloudlab_q "$NOFDB_FULL_RPC_READ_PROPORTION") $(cloudlab_q "$NOFDB_FULL_RPC_UPDATE_PROPORTION") \
  $(cloudlab_q "$NOFDB_FULL_RPC_INSERT_PROPORTION") $(cloudlab_q "$NOFDB_FULL_RPC_SCAN_PROPORTION") \
  $(cloudlab_q "$NOFDB_FULL_RPC_REQUEST_DISTRIBUTION") \
  \"\$timeout_seconds\" \"\$tcp_timeout_ms\" \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_NODELAY") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QUICKACK") \
  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_RCVBUF_BYTES") \
  $(cloudlab_q "$NOFDB_FULL_RPC_OWNER_SOCKET_SNDBUF_BYTES") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_DISABLE_C2H_SUCCESS") \
  $(cloudlab_q "$NOFDB_FULL_RPC_SPDK_EVIDENCE") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QOS_MODE") \
  $(cloudlab_q "$(full_rpc_tcp_qos_rpc_ports_csv)") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QOS_CAPTURE") \
  $(cloudlab_q "$NOFDB_FULL_RPC_TCP_QOS_CLEANUP") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_CLIENT_RDMA_DEVICE") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_CQ_DEPTH") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_QUEUE_DEPTH") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_SIZE") \
	  $(cloudlab_q "$NOFDB_FULL_RPC_RDMA_BUFFER_COUNT") \
  > \"\$client_dir/\${round}.meta\"
"

  local case_rc=0
  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_YCSB_SEQUENCE" &&
     full_rpc_bool_enabled "$NOFDB_FULL_RPC_SPLIT_YCSB_PHASES" &&
     full_rpc_bool_disabled "$NOFDB_FULL_RPC_LOAD_ONLY" &&
     full_rpc_bool_disabled "$NOFDB_FULL_RPC_SKIP_LOAD"; then
    local run_workload run_label run_spec_path
    full_rpc_collect_spdk_evidence "$case_name" "$round" load start || case_rc=$?
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_snapshot "$case_name" "$round" load start || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_snapshot "$case_name" "$round" load start || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_run_ycsb_phase "$case_name" "$dbname" "$client_transport" "$ycsb_bin" "$spec_path" "$client_dir" "$round" load true false "${round}.load.export.log" "${round}.load.log" "${round}.load.pid" || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_snapshot "$case_name" "$round" load end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_diff "$round" load || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_snapshot "$case_name" "$round" load end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_diff "$round" load || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_collect_spdk_evidence "$case_name" "$round" load end || case_rc=$?
    fi

    while IFS= read -r run_workload; do
      [[ -n "$run_workload" ]] || continue
      run_label="$(full_rpc_phase_label run "$run_workload")"
      run_spec_path="$client_dir/${round}.${run_label}.spec"
      if [[ "$case_rc" -eq 0 ]]; then
        sleep "$NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS"
        full_rpc_write_case_spec "$case_name" "$dbname" "$client_transport" "$run_spec_path" "$nvmf_transport" "$run_workload" || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_collect_spdk_evidence "$case_name" "$round" "$run_label" start || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_node_cpu_snapshot "$case_name" "$round" "$run_label" start || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_cpu_accounting_snapshot "$case_name" "$round" "$run_label" start || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_run_ycsb_phase "$case_name" "$dbname" "$client_transport" "$ycsb_bin" "$run_spec_path" "$client_dir" "$round" "$run_label" false true "${round}.${run_label}.export.log" "${round}.${run_label}.log" "${round}.${run_label}.pid" || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_cpu_accounting_snapshot "$case_name" "$round" "$run_label" end || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_cpu_accounting_diff "$round" "$run_label" || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_node_cpu_snapshot "$case_name" "$round" "$run_label" end || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_node_cpu_diff "$round" "$run_label" || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_collect_spdk_evidence "$case_name" "$round" "$run_label" end || case_rc=$?
      fi
      [[ "$case_rc" -eq 0 ]] || break
    done < <(full_rpc_run_workloads)

    if [[ "$case_rc" -eq 0 ]]; then
      cloudlab_ssh_bash "$NOFDB_FULL_RPC_YCSB_CLIENT" "
set -euo pipefail
client_dir=$(cloudlab_q "$client_dir")
round=$(cloudlab_q "$round")
cat \"\$client_dir/\${round}.load.export.log\" \"\$client_dir/\${round}.\"run_*.export.log > \"\$client_dir/\${round}.export.log\"
cat \"\$client_dir/\${round}.load.log\" \"\$client_dir/\${round}.\"run_*.log > \"\$client_dir/\${round}.log\"
"
    fi
  elif full_rpc_bool_enabled "$NOFDB_FULL_RPC_SPLIT_YCSB_PHASES" &&
     full_rpc_bool_disabled "$NOFDB_FULL_RPC_LOAD_ONLY" &&
     full_rpc_bool_disabled "$NOFDB_FULL_RPC_SKIP_LOAD"; then
    full_rpc_collect_spdk_evidence "$case_name" "$round" load start || case_rc=$?
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_snapshot "$case_name" "$round" load start || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_snapshot "$case_name" "$round" load start || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_run_ycsb_phase "$case_name" "$dbname" "$client_transport" "$ycsb_bin" "$spec_path" "$client_dir" "$round" load true false "${round}.load.export.log" "${round}.load.log" "${round}.load.pid" || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_snapshot "$case_name" "$round" load end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_diff "$round" load || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_snapshot "$case_name" "$round" load end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_diff "$round" load || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_collect_spdk_evidence "$case_name" "$round" load end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      sleep "$NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS"
      full_rpc_collect_spdk_evidence "$case_name" "$round" run start || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_snapshot "$case_name" "$round" run start || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_snapshot "$case_name" "$round" run start || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_run_ycsb_phase "$case_name" "$dbname" "$client_transport" "$ycsb_bin" "$spec_path" "$client_dir" "$round" run false true "${round}.run.export.log" "${round}.run.log" "${round}.run.pid" || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_snapshot "$case_name" "$round" run end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_diff "$round" run || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_snapshot "$case_name" "$round" run end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_diff "$round" run || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_collect_spdk_evidence "$case_name" "$round" run end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      cloudlab_ssh_bash "$NOFDB_FULL_RPC_YCSB_CLIENT" "
set -euo pipefail
client_dir=$(cloudlab_q "$client_dir")
round=$(cloudlab_q "$round")
cat \"\$client_dir/\${round}.load.export.log\" \"\$client_dir/\${round}.run.export.log\" > \"\$client_dir/\${round}.export.log\"
cat \"\$client_dir/\${round}.load.log\" \"\$client_dir/\${round}.run.log\" > \"\$client_dir/\${round}.log\"
"
    fi
  else
    local measurement_phase="combined"
    if full_rpc_bool_enabled "$NOFDB_FULL_RPC_LOAD_ONLY"; then
      measurement_phase="load"
    elif full_rpc_bool_enabled "$NOFDB_FULL_RPC_SKIP_LOAD"; then
      measurement_phase="run"
    fi
    full_rpc_collect_spdk_evidence "$case_name" "$round" "$measurement_phase" start || case_rc=$?
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_snapshot "$case_name" "$round" "$measurement_phase" start || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_snapshot "$case_name" "$round" "$measurement_phase" start || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_run_ycsb_phase "$case_name" "$dbname" "$client_transport" "$ycsb_bin" "$spec_path" "$client_dir" "$round" "$measurement_phase" "$NOFDB_FULL_RPC_LOAD_ONLY" "$NOFDB_FULL_RPC_SKIP_LOAD" "${round}.export.log" "${round}.log" "${round}.pid" || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_snapshot "$case_name" "$round" "$measurement_phase" end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_cpu_accounting_diff "$round" "$measurement_phase" || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_snapshot "$case_name" "$round" "$measurement_phase" end || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_node_cpu_diff "$round" "$measurement_phase" || case_rc=$?
    fi
    if [[ "$case_rc" -eq 0 ]]; then
      full_rpc_collect_spdk_evidence "$case_name" "$round" "$measurement_phase" end || case_rc=$?
    fi
  fi

  for server_idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
    local server_host server_dir
    server_host="${NOFDB_FULL_RPC_SERVER_HOSTS[$server_idx]}"
    server_dir="$remote_stage/server_${server_idx}"
    full_rpc_stop_cpu_monitor "$server_host" "$server_dir" "${round}_server_${server_idx}" || true
    full_rpc_stop_thread_monitor "$server_host" "$server_dir" "${round}_server_${server_idx}" || true
    full_rpc_cleanup_server_processes "$server_host"
  done
  if [[ "$case_rc" -eq 0 ]]; then
    full_rpc_scan_server_logs_for_fatal "$round" "$remote_stage" || case_rc=$?
  fi
  if [[ "$case_rc" -ne 0 ]]; then
    full_rpc_log "case $case_name failed with rc=$case_rc"
    return "$case_rc"
  fi
}

full_rpc_run_isolated_plan() {
  local case_name="$1"
  local server_transport="$2"
  local dbname="$3"
  local client_transport="$4"
  local point_lines first_threads point_id workload threads plan_rc=0 stop_rc=0
  local restart_nof_per_point=0
  local saved_workloads="$NOFDB_FULL_RPC_YCSB_RUN_WORKLOADS"
  local saved_threads="$NOFDB_FULL_RPC_CLIENT_THREADS"
  local saved_point_id="$NOFDB_FULL_RPC_POINT_ID"
  local saved_sequence="$NOFDB_FULL_RPC_YCSB_SEQUENCE"

  point_lines="$(full_rpc_isolated_point_values)"
  [[ -n "$point_lines" ]] || full_rpc_fail "isolated point plan is empty"
  first_threads="$(printf '%s\n' "$point_lines" | awk -F '\t' 'NR == 1 { print $3 }')"
  [[ "$first_threads" =~ ^[1-9][0-9]*$ ]] || \
    full_rpc_fail "isolated point plan has no valid first thread count"

  if full_rpc_bool_enabled "$NOFDB_FULL_RPC_RESTART_NOF_PER_POINT"; then
    restart_nof_per_point=1
  fi

  NOFDB_FULL_RPC_CLIENT_THREADS="$first_threads"
  if [[ "$restart_nof_per_point" -eq 0 ]]; then
    if full_rpc_prepare_case_nof "$case_name"; then
      :
    else
      plan_rc=$?
    fi
  fi
  if [[ "$plan_rc" -eq 0 ]]; then
    while IFS=$'\t' read -r point_id workload threads; do
      [[ -n "$point_id" ]] || continue
      NOFDB_FULL_RPC_POINT_ID="$point_id"
      NOFDB_FULL_RPC_CLIENT_THREADS="$threads"
      NOFDB_FULL_RPC_YCSB_SEQUENCE=1
      NOFDB_FULL_RPC_YCSB_RUN_WORKLOADS="$workload"
      full_rpc_log "isolated point=$point_id workload=$workload client_threads=$threads"
      if [[ "$restart_nof_per_point" -eq 1 ]]; then
        if full_rpc_prepare_case_nof "$case_name"; then
          :
        else
          plan_rc=$?
          break
        fi
      fi
      if full_rpc_run_case "$case_name" "$server_transport" "$dbname" "$client_transport"; then
        :
      else
        plan_rc=$?
      fi
      if [[ "$restart_nof_per_point" -eq 1 ]]; then
        stop_rc=0
        full_rpc_stop_nof "$case_name" || stop_rc=$?
        if [[ "$plan_rc" -eq 0 && "$stop_rc" -ne 0 ]]; then
          plan_rc="$stop_rc"
        fi
      fi
      if [[ "$plan_rc" -ne 0 ]]; then
        break
      fi
    done <<< "$point_lines"
  fi

  if [[ "$restart_nof_per_point" -eq 0 ]]; then
    full_rpc_stop_nof "$case_name" || stop_rc=$?
    if [[ "$plan_rc" -eq 0 && "$stop_rc" -ne 0 ]]; then
      plan_rc="$stop_rc"
    fi
  fi

  NOFDB_FULL_RPC_YCSB_RUN_WORKLOADS="$saved_workloads"
  NOFDB_FULL_RPC_CLIENT_THREADS="$saved_threads"
  NOFDB_FULL_RPC_POINT_ID="$saved_point_id"
  NOFDB_FULL_RPC_YCSB_SEQUENCE="$saved_sequence"
  return "$plan_rc"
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
full_rpc_log "replication_mode=$NOFDB_FULL_RPC_REPLICATION_MODE storage_replica_mode=$NOFDB_FULL_RPC_STORAGE_REPLICA_MODE storage_local_only=$NOFDB_FULL_RPC_STORAGE_LOCAL_ONLY wal_buffered_nvmeof_mode=$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE"
full_rpc_log "background_replica_mode=$NOFDB_FULL_RPC_BACKGROUND_REPLICA_MODE background_chunked_write=$NOFDB_FULL_RPC_BACKGROUND_CHUNKED_WRITE"
full_rpc_log "replication_factor_sweep=$NOFDB_FULL_RPC_REPLICATION_FACTORS"
full_rpc_log "client=$NOFDB_FULL_RPC_YCSB_CLIENT $NOFDB_FULL_RPC_YCSB_CLIENT_IP"
for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
  full_rpc_log "server[$idx]=${NOFDB_FULL_RPC_SERVER_HOSTS[$idx]} ${NOFDB_FULL_RPC_SERVER_IPS[$idx]} global_owner_base=$((idx * NOFDB_FULL_RPC_OWNER_THREADS))"
done
full_rpc_log "owner_addrs=$(full_rpc_owner_addrs)"
full_rpc_log "tcp_qos_mode=$NOFDB_FULL_RPC_TCP_QOS_MODE tcp_qos_capture=$NOFDB_FULL_RPC_TCP_QOS_CAPTURE tcp_qos_cleanup=$NOFDB_FULL_RPC_TCP_QOS_CLEANUP"
full_rpc_log "local PCIe fast path=$NOFDB_FULL_RPC_LOCAL_PCIE_FAST_PATH shared_spdk_shm_id=$NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID"
for idx in "${!NOFDB_FULL_RPC_SERVER_HOSTS[@]}"; do
  full_rpc_log "NoF mapping tcp foreground server[$idx]=$(full_rpc_nof_server_addrs tcp "$idx" foreground)"
  if full_rpc_a1_endpoint_split_enabled; then
    full_rpc_log "NoF mapping tcp background server[$idx]=$(full_rpc_nof_server_addrs tcp "$idx" background)"
  fi
  full_rpc_log "NoF mapping rdma foreground server[$idx]=$(full_rpc_nof_server_addrs rdma "$idx" foreground)"
  if full_rpc_a1_endpoint_split_enabled; then
    full_rpc_log "NoF mapping rdma background server[$idx]=$(full_rpc_nof_server_addrs rdma "$idx" background)"
  fi
done
full_rpc_log "target policy for full RPC starts the full configured server topology; RF only controls each server's NoF replica set"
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
  full_rpc_build_spdk_deps | tee "$NOFDB_EVAL_RAW_DIR/build_spdk_deps.txt"
  full_rpc_build_rocksdb_nofdb | tee "$NOFDB_EVAL_RAW_DIR/build_rocksdb_nofdb.txt"
  full_rpc_build_server | tee "$NOFDB_EVAL_RAW_DIR/build_full_server.txt"
  full_rpc_build_ycsb | tee "$NOFDB_EVAL_RAW_DIR/build_ycsb_full_rpc.txt"
fi
case_rc=0
if [[ -n "$NOFDB_FULL_RPC_ISOLATED_POINT_PLAN" ]]; then
  if full_rpc_case_enabled tcp; then
    while IFS= read -r replication_factor; do
      full_rpc_select_replication_factor "$replication_factor"
      full_rpc_log "selected isolated RF=$NOFDB_FULL_RPC_REPLICATION_FACTOR servers=$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}")"
      full_rpc_run_isolated_plan tcp tcp_native nofdb_full_tcp tcp_native || case_rc=$?
      [[ "$case_rc" -eq 0 ]] || break
    done < <(full_rpc_replication_factor_values)
  fi
  if [[ "$case_rc" -eq 0 ]] && full_rpc_case_enabled rdma; then
    while IFS= read -r replication_factor; do
      full_rpc_select_replication_factor "$replication_factor"
      full_rpc_log "selected isolated RF=$NOFDB_FULL_RPC_REPLICATION_FACTOR servers=$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}")"
      full_rpc_run_isolated_plan rdma native_rdma nofdb_full_rdma rdma || case_rc=$?
      [[ "$case_rc" -eq 0 ]] || break
    done < <(full_rpc_replication_factor_values)
  fi
elif full_rpc_case_enabled tcp; then
  while IFS= read -r replication_factor; do
    full_rpc_select_replication_factor "$replication_factor"
    full_rpc_log "selected RF=$NOFDB_FULL_RPC_REPLICATION_FACTOR servers=$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}")"
	while IFS= read -r client_threads; do
	  NOFDB_FULL_RPC_CLIENT_THREADS="$client_threads"
	  if full_rpc_prepare_case_nof tcp; then
	    :
	  else
	    case_rc=$?
	    full_rpc_log "case tcp prepare failed with rc=$case_rc"
	  fi
	  if [[ "$case_rc" -eq 0 ]]; then
	    full_rpc_tcp_qos_install_for_case tcp || case_rc=$?
	  fi
	  if [[ "$case_rc" -eq 0 ]]; then
	    full_rpc_run_case tcp tcp_native nofdb_full_tcp tcp_native || case_rc=$?
	  fi
      if ((${#NOFDB_FULL_RPC_TCP_QOS_ACTIVE_HOSTS[@]} > 0)); then
        full_rpc_tcp_qos_snapshot_for_case tcp "after_workload" || [[ "$case_rc" -ne 0 ]] || case_rc=$?
      fi
      full_rpc_stop_nof tcp | tee "$NOFDB_EVAL_RAW_DIR/stop_nof_tcp_rf${NOFDB_FULL_RPC_REPLICATION_FACTOR}_${NOFDB_FULL_RPC_CLIENT_THREADS}ct_${NOFDB_FULL_RPC_ROUTE_OWNER_COUNT}owners.txt" || case_rc=$?
      if ((${#NOFDB_FULL_RPC_TCP_QOS_ACTIVE_HOSTS[@]} > 0)); then
        full_rpc_tcp_qos_cleanup_active || [[ "$case_rc" -ne 0 ]] || case_rc=$?
      fi
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_post_internal_network_check "post-tcp-rf${NOFDB_FULL_RPC_REPLICATION_FACTOR}-${NOFDB_FULL_RPC_CLIENT_THREADS}ct"
      fi
      [[ "$case_rc" -eq 0 ]] || break
    done < <(full_rpc_client_thread_values)
    [[ "$case_rc" -eq 0 ]] || break
  done < <(full_rpc_replication_factor_values)
fi
if [[ -z "$NOFDB_FULL_RPC_ISOLATED_POINT_PLAN" && "$case_rc" -eq 0 ]] && \
   full_rpc_case_enabled rdma; then
  while IFS= read -r replication_factor; do
    full_rpc_select_replication_factor "$replication_factor"
    full_rpc_log "selected RF=$NOFDB_FULL_RPC_REPLICATION_FACTOR servers=$(full_rpc_join_csv "${NOFDB_FULL_RPC_SERVER_HOSTS[@]}")"
	while IFS= read -r client_threads; do
	  NOFDB_FULL_RPC_CLIENT_THREADS="$client_threads"
	  if full_rpc_prepare_case_nof rdma; then
	    :
	  else
	    case_rc=$?
	    full_rpc_log "case rdma prepare failed with rc=$case_rc"
	  fi
	  if [[ "$case_rc" -eq 0 ]]; then
	    full_rpc_run_case rdma native_rdma nofdb_full_rdma rdma || case_rc=$?
	  fi
      full_rpc_stop_nof rdma | tee "$NOFDB_EVAL_RAW_DIR/stop_nof_rdma_rf${NOFDB_FULL_RPC_REPLICATION_FACTOR}_${NOFDB_FULL_RPC_CLIENT_THREADS}ct_${NOFDB_FULL_RPC_ROUTE_OWNER_COUNT}owners.txt" || case_rc=$?
      if [[ "$case_rc" -eq 0 ]]; then
        full_rpc_post_internal_network_check "post-rdma-rf${NOFDB_FULL_RPC_REPLICATION_FACTOR}-${NOFDB_FULL_RPC_CLIENT_THREADS}ct"
      fi
      [[ "$case_rc" -eq 0 ]] || break
    done < <(full_rpc_client_thread_values)
    [[ "$case_rc" -eq 0 ]] || break
  done < <(full_rpc_replication_factor_values)
fi

if full_rpc_bool_enabled "$NOFDB_FULL_RPC_COLLECT_STAGE_OUTPUTS"; then
  full_rpc_collect_stage_outputs "$NOFDB_FULL_RPC_STAGE"
  if ((${#NOFDB_FULL_RPC_TARGET_STAGES[@]} > 0)); then
    for target_stage in "${NOFDB_FULL_RPC_TARGET_STAGES[@]}"; do
      full_rpc_collect_stage_outputs "$target_stage" || true
    done
  fi
else
  full_rpc_log "skip local NoFDB stage output collection; keep raw traces on CloudLab for remote plot-ready aggregation"
fi

if [[ "$case_rc" -ne 0 ]]; then
  full_rpc_fail "one or more cases failed; see $NOFDB_EVAL_RAW_DIR"
fi

full_rpc_log "completed both requested cases; raw output: $NOFDB_EVAL_RAW_DIR"

#!/usr/bin/env bash

set -euo pipefail

MODE="${1:-start}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NOFDB_SMOKE_SPDK_SHM_ID_OVERRIDE="${NOFDB_SMOKE_SPDK_SHM_ID:-}"
NOFDB_SMOKE_NVMF_TRANSPORT_OVERRIDE="${NOFDB_SMOKE_NVMF_TRANSPORT:-}"
NOFDB_SMOKE_NVMF_EXTRA_PORTS_OVERRIDE="${NOFDB_SMOKE_NVMF_EXTRA_PORTS:-}"
NOFDB_SMOKE_TARGET_APP_OVERRIDE="${NOFDB_SMOKE_TARGET_APP:-}"
NOFDB_SMOKE_RDMA_ALLOWED_DEVICES_OVERRIDE="${NOFDB_SMOKE_RDMA_ALLOWED_DEVICES:-}"
NOFDB_SMOKE_RDMA_ALLOWED_BDFS_OVERRIDE="${NOFDB_SMOKE_RDMA_ALLOWED_BDFS:-}"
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
if [[ -n "$NOFDB_SMOKE_TARGET_APP_OVERRIDE" ]]; then
  NOFDB_SMOKE_TARGET_APP="$NOFDB_SMOKE_TARGET_APP_OVERRIDE"
fi
if [[ -n "$NOFDB_SMOKE_RDMA_ALLOWED_DEVICES_OVERRIDE" ]]; then
  NOFDB_SMOKE_RDMA_ALLOWED_DEVICES="$NOFDB_SMOKE_RDMA_ALLOWED_DEVICES_OVERRIDE"
fi
if [[ -n "$NOFDB_SMOKE_RDMA_ALLOWED_BDFS_OVERRIDE" ]]; then
  NOFDB_SMOKE_RDMA_ALLOWED_BDFS="$NOFDB_SMOKE_RDMA_ALLOWED_BDFS_OVERRIDE"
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

NOFDB_SMOKE_NQN_BASE="${NOFDB_SMOKE_NQN_BASE:-nqn.2024-12.io.spdk}"
NOFDB_SMOKE_NVMF_PORT="${NOFDB_SMOKE_NVMF_PORT:-4420}"
NOFDB_SMOKE_NVMF_EXTRA_PORTS="${NOFDB_SMOKE_NVMF_EXTRA_PORTS:-}"
NOFDB_SMOKE_NVMF_TRANSPORT="${NOFDB_SMOKE_NVMF_TRANSPORT:-rdma}"
NOFDB_SMOKE_NVMF_TRANSPORT="$(printf '%s' "$NOFDB_SMOKE_NVMF_TRANSPORT" | tr '[:upper:]' '[:lower:]')"
case "$NOFDB_SMOKE_NVMF_TRANSPORT" in
  rdma|tcp)
    ;;
  *)
    echo "NOFDB_SMOKE_NVMF_TRANSPORT must be rdma or tcp; got $NOFDB_SMOKE_NVMF_TRANSPORT" >&2
    exit 2
    ;;
esac
# Keep the target SPDK process in a different shm group from the colocated
# NoFDB client. The client defaults to shm_id=100 in nofdb_config_default.h.
NOFDB_SMOKE_SPDK_SHM_ID="${NOFDB_SMOKE_SPDK_SHM_ID:-200}"
NOFDB_SMOKE_NVMF_CPU_MASK="${NOFDB_SMOKE_NVMF_CPU_MASK:-0x1}"
NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS="${NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS:-}"
NOFDB_SMOKE_TARGET_APP="${NOFDB_SMOKE_TARGET_APP:-nvmf}"
NOFDB_SMOKE_RDMA_ALLOWED_DEVICES="${NOFDB_SMOKE_RDMA_ALLOWED_DEVICES:-}"
NOFDB_SMOKE_RDMA_ALLOWED_BDFS="${NOFDB_SMOKE_RDMA_ALLOWED_BDFS:-}"
NOFDB_SMOKE_NVMF_SPLIT_COUNT="${NOFDB_SMOKE_NVMF_SPLIT_COUNT:-0}"
NOFDB_SMOKE_NVMF_SKIP_LOCAL_SPLIT_NS="${NOFDB_SMOKE_NVMF_SKIP_LOCAL_SPLIT_NS:-0}"
NOFDB_SMOKE_TARGET_SSH_TIMEOUT_SECONDS="${NOFDB_SMOKE_TARGET_SSH_TIMEOUT_SECONDS:-240}"
NOFDB_SMOKE_SPDK_SETUP_TIMEOUT_SECONDS="${NOFDB_SMOKE_SPDK_SETUP_TIMEOUT_SECONDS:-120}"
NOFDB_SMOKE_SPDK_RPC_TIMEOUT_SECONDS="${NOFDB_SMOKE_SPDK_RPC_TIMEOUT_SECONDS:-30}"
NOFDB_SMOKE_SPDK_READY_RPC_TIMEOUT_SECONDS="${NOFDB_SMOKE_SPDK_READY_RPC_TIMEOUT_SECONDS:-5}"
if [[ -z "${NOFDB_SMOKE_INTERNAL_KEY:-}" && -n "${NOFDB_EVAL_USER:-}" ]]; then
  NOFDB_SMOKE_INTERNAL_KEY="/users/${NOFDB_EVAL_USER}/.ssh/nofdb_internal_ed25519"
fi
NOFDB_SMOKE_INTERNAL_KEY="${NOFDB_SMOKE_INTERNAL_KEY:-$HOME/.ssh/nofdb_internal_ed25519}"
NOFDB_SMOKE_TARGET_LOG_ROOT="${NOFDB_SMOKE_TARGET_LOG_ROOT:-${NOFDB_EVAL_OUTPUT_ROOT}/nofdb_verification_smoke/prepare_nof_targets}"
NOFDB_SMOKE_TCP_DISABLE_C2H_SUCCESS="${NOFDB_SMOKE_TCP_DISABLE_C2H_SUCCESS:-1}"
NOFDB_SMOKE_TCP_IO_UNIT_SIZE="${NOFDB_SMOKE_TCP_IO_UNIT_SIZE:-8192}"
NOFDB_SMOKE_TCP_MAX_IO_SIZE="${NOFDB_SMOKE_TCP_MAX_IO_SIZE:-131072}"
NOFDB_SMOKE_TCP_IN_CAPSULE_DATA_SIZE="${NOFDB_SMOKE_TCP_IN_CAPSULE_DATA_SIZE:-8192}"
NOFDB_SMOKE_TCP_MAX_QUEUE_DEPTH="${NOFDB_SMOKE_TCP_MAX_QUEUE_DEPTH:-16384}"
NOFDB_SMOKE_TCP_MAX_IO_QPAIRS_PER_CTRLR="${NOFDB_SMOKE_TCP_MAX_IO_QPAIRS_PER_CTRLR:-}"
NOFDB_SMOKE_TCP_NUM_SHARED_BUFFERS="${NOFDB_SMOKE_TCP_NUM_SHARED_BUFFERS:-}"
NOFDB_SMOKE_TCP_BUF_CACHE_SIZE="${NOFDB_SMOKE_TCP_BUF_CACHE_SIZE:-}"
NOFDB_SMOKE_TCP_ZCOPY="${NOFDB_SMOKE_TCP_ZCOPY:-0}"
NOFDB_SMOKE_TCP_SOCK_PRIORITY="${NOFDB_SMOKE_TCP_SOCK_PRIORITY:-}"
NOFDB_SMOKE_TCP_CONTROL_MSG_NUM="${NOFDB_SMOKE_TCP_CONTROL_MSG_NUM:-}"
NOFDB_SMOKE_SPDK_TRACE="${NOFDB_SMOKE_SPDK_TRACE:-0}"
NOFDB_SMOKE_SPDK_TRACE_GROUPS="${NOFDB_SMOKE_SPDK_TRACE_GROUPS:-nvmf_tcp,bdev}"
NOFDB_SMOKE_SPDK_TRACE_ENTRIES="${NOFDB_SMOKE_SPDK_TRACE_ENTRIES:-1048576}"
NOFDB_SMOKE_SPDK_TRACE_DEFER="${NOFDB_SMOKE_SPDK_TRACE_DEFER:-1}"
NOFDB_SMOKE_ALLOW_MULTI_CORE_NVMF_TARGET="${NOFDB_SMOKE_ALLOW_MULTI_CORE_NVMF_TARGET:-0}"

case "$NOFDB_SMOKE_TARGET_APP" in
  nvmf|spdk_tgt)
    ;;
  *)
    echo "NOFDB_SMOKE_TARGET_APP must be nvmf or spdk_tgt; got $NOFDB_SMOKE_TARGET_APP" >&2
    exit 2
    ;;
esac

if [[ "$MODE" != "start" && "$MODE" != "stop" ]]; then
  echo "usage: prepare_nof_targets.sh <start|stop>" >&2
  exit 2
fi

nofdb_cpu_mask_popcount() {
  local mask="$1"
  local value
  local count=0

  if [[ "$mask" =~ ^0[xX][0-9a-fA-F]+$ ]]; then
    value=$((16#${mask:2}))
  elif [[ "$mask" =~ ^[0-9]+$ ]]; then
    value=$((10#$mask))
  else
    return 1
  fi

  while (( value > 0 )); do
    count=$((count + (value & 1)))
    value=$((value >> 1))
  done
  printf '%s\n' "$count"
}

nofdb_cpu_mask_cores() {
  local mask="$1"
  local value
  local core=0

  if [[ "$mask" =~ ^0[xX][0-9a-fA-F]+$ ]]; then
    value=$((16#${mask:2}))
  elif [[ "$mask" =~ ^[0-9]+$ ]]; then
    value=$((10#$mask))
  else
    return 1
  fi

  while (( value > 0 )); do
    if (( value & 1 )); then
      printf '%s\n' "$core"
    fi
    value=$((value >> 1))
    core=$((core + 1))
  done
}

nofdb_reserved_core_overlap() {
  local mask="$1"
  local reserved="$2"
  local core reserved_core
  local normalized_reserved="${reserved//,/ }"

  [[ -n "$normalized_reserved" ]] || return 0
  while read -r core; do
    [[ -n "$core" ]] || continue
    for reserved_core in $normalized_reserved; do
      [[ -n "$reserved_core" ]] || continue
      if ! [[ "$reserved_core" =~ ^[0-9]+$ ]]; then
        echo "invalid reserved core id in NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS=${reserved}" >&2
        return 2
      fi
      if [[ "$core" == "$reserved_core" ]]; then
        printf '%s\n' "$core"
        return 1
      fi
    done
  done < <(nofdb_cpu_mask_cores "$mask")
  return 0
}

if [[ "$MODE" == "start" ]]; then
  if ! nvmf_cpu_popcount="$(nofdb_cpu_mask_popcount "$NOFDB_SMOKE_NVMF_CPU_MASK")"; then
    echo "invalid NOFDB_SMOKE_NVMF_CPU_MASK=${NOFDB_SMOKE_NVMF_CPU_MASK}; expected a hex or decimal bitmask" >&2
    exit 2
  fi
  if [[ "$nvmf_cpu_popcount" != "1" ]]; then
    case "$NOFDB_SMOKE_ALLOW_MULTI_CORE_NVMF_TARGET" in
      1|true|TRUE|yes|YES|on|ON)
        echo "warning: starting multi-core SPDK NVMe-oF target mask ${NOFDB_SMOKE_NVMF_CPU_MASK} for diagnostic run only" >&2
        ;;
      *)
        {
          echo "refusing to start SPDK NVMe-oF target with multi-core CPU mask: ${NOFDB_SMOKE_NVMF_CPU_MASK}"
          echo "formal evaluation requires exactly one target reactor core; set NOFDB_SMOKE_ALLOW_MULTI_CORE_NVMF_TARGET=1 only for diagnostics"
        } >&2
        exit 2
        ;;
    esac
  fi
  reserved_overlap=""
  set +e
  reserved_overlap="$(nofdb_reserved_core_overlap "$NOFDB_SMOKE_NVMF_CPU_MASK" "$NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS")"
  overlap_rc=$?
  set -e
  if [[ "$overlap_rc" -eq 1 ]]; then
    {
      echo "refusing to start SPDK NVMe-oF target on core ${reserved_overlap}; it overlaps NoFDB reserved cores"
      echo "NOFDB_SMOKE_NVMF_CPU_MASK=${NOFDB_SMOKE_NVMF_CPU_MASK}"
      echo "NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS=${NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS}"
    } >&2
    exit 2
  elif [[ "$overlap_rc" -ne 0 ]]; then
    exit 2
  fi
fi

if [[ ! -r "$NOFDB_SMOKE_INTERNAL_KEY" ]]; then
  echo "missing internal SSH key for NoF target control: $NOFDB_SMOKE_INTERNAL_KEY" >&2
  exit 3
fi

ssh_base=(
  ssh
  -i "$NOFDB_SMOKE_INTERNAL_KEY"
  -o BatchMode=yes
  -o StrictHostKeyChecking=no
  -o UserKnownHostsFile=/dev/null
  -o LogLevel=ERROR
  -o ConnectTimeout=10
)
if [[ -n "${NOFDB_SMOKE_TARGET_SSH_OPTS:-}" ]]; then
  # shellcheck disable=SC2206
  ssh_base=(ssh -i "$NOFDB_SMOKE_INTERNAL_KEY" ${NOFDB_SMOKE_TARGET_SSH_OPTS})
fi

target_command() {
  local mode="$1"
  local target_idx="$2"
  local target_ip="$3"
  local bdf="$4"
  local device="$5"
  local skip_nvmf="$6"
  local repo="${NOFDB_EVAL_REMOTE_REPO}"
  local spdk_root="${NOFDB_EVAL_SPDK_ROOT}"
  local spdk_common="${NOFDB_EVAL_SPDK_COMMON_SH}"
  local log_dir="${NOFDB_SMOKE_TARGET_LOG_ROOT}/server_${target_idx}"
  local nqn="${NOFDB_SMOKE_NQN_BASE}:${target_idx}"
  local sock="/var/tmp/nofdb-smoke-spdk-${target_idx}.sock"
  local controller="NVMe${target_idx}"
  local prewrite_mount="${NOFDB_EVAL_PREWRITE_MOUNT_ROOT}"
  local allow_unmount="${NOFDB_SMOKE_ALLOW_UNMOUNT_PREWRITE:-0}"
  local allow_data_unmount="${NOFDB_SMOKE_ALLOW_UNMOUNT_DATA_MOUNTS:-0}"
  local allow_clean_kernel_nvmet="${NOFDB_SMOKE_ALLOW_CLEAN_KERNEL_NVMET:-0}"
  local allow_wipe="${NOFDB_SMOKE_ALLOW_WIPE_SIGNATURES:-0}"
  local nvmf_transport="${NOFDB_SMOKE_NVMF_TRANSPORT}"
  local serial
  serial="$(printf 'NOFDBSMOKE%02d' "$target_idx")"

  cat <<REMOTE
set -euo pipefail
mode=$(printf '%q' "$mode")
target_idx=$(printf '%q' "$target_idx")
target_ip=$(printf '%q' "$target_ip")
bdf=$(printf '%q' "$bdf")
device=$(printf '%q' "$device")
skip_nvmf=$(printf '%q' "$skip_nvmf")
repo=$(printf '%q' "$repo")
spdk_root=$(printf '%q' "$spdk_root")
spdk_common=$(printf '%q' "$spdk_common")
log_dir=$(printf '%q' "$log_dir")
nqn=$(printf '%q' "$nqn")
sock=$(printf '%q' "$sock")
controller=$(printf '%q' "$controller")
prewrite_mount=$(printf '%q' "$prewrite_mount")
allow_unmount=$(printf '%q' "$allow_unmount")
allow_data_unmount=$(printf '%q' "$allow_data_unmount")
allow_clean_kernel_nvmet=$(printf '%q' "$allow_clean_kernel_nvmet")
allow_wipe=$(printf '%q' "$allow_wipe")
nvmf_transport=$(printf '%q' "$nvmf_transport")
serial=$(printf '%q' "$serial")
port=$(printf '%q' "$NOFDB_SMOKE_NVMF_PORT")
extra_ports=$(printf '%q' "$NOFDB_SMOKE_NVMF_EXTRA_PORTS")
shm_id=$(printf '%q' "$NOFDB_SMOKE_SPDK_SHM_ID")
cpu_mask=$(printf '%q' "$NOFDB_SMOKE_NVMF_CPU_MASK")
reserved_core_ids=$(printf '%q' "$NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS")
target_app=$(printf '%q' "$NOFDB_SMOKE_TARGET_APP")
rdma_allowed_devices=$(printf '%q' "$NOFDB_SMOKE_RDMA_ALLOWED_DEVICES")
rdma_allowed_bdfs=$(printf '%q' "$NOFDB_SMOKE_RDMA_ALLOWED_BDFS")
split_count=$(printf '%q' "$NOFDB_SMOKE_NVMF_SPLIT_COUNT")
skip_local_split_ns=$(printf '%q' "$NOFDB_SMOKE_NVMF_SKIP_LOCAL_SPLIT_NS")
setup_timeout=$(printf '%q' "$NOFDB_SMOKE_SPDK_SETUP_TIMEOUT_SECONDS")
rpc_timeout=$(printf '%q' "$NOFDB_SMOKE_SPDK_RPC_TIMEOUT_SECONDS")
ready_rpc_timeout=$(printf '%q' "$NOFDB_SMOKE_SPDK_READY_RPC_TIMEOUT_SECONDS")
tcp_disable_c2h_success=$(printf '%q' "$NOFDB_SMOKE_TCP_DISABLE_C2H_SUCCESS")
tcp_io_unit_size=$(printf '%q' "$NOFDB_SMOKE_TCP_IO_UNIT_SIZE")
tcp_max_io_size=$(printf '%q' "$NOFDB_SMOKE_TCP_MAX_IO_SIZE")
tcp_in_capsule_data_size=$(printf '%q' "$NOFDB_SMOKE_TCP_IN_CAPSULE_DATA_SIZE")
tcp_max_queue_depth=$(printf '%q' "$NOFDB_SMOKE_TCP_MAX_QUEUE_DEPTH")
tcp_max_io_qpairs_per_ctrlr=$(printf '%q' "$NOFDB_SMOKE_TCP_MAX_IO_QPAIRS_PER_CTRLR")
tcp_num_shared_buffers=$(printf '%q' "$NOFDB_SMOKE_TCP_NUM_SHARED_BUFFERS")
tcp_buf_cache_size=$(printf '%q' "$NOFDB_SMOKE_TCP_BUF_CACHE_SIZE")
tcp_zcopy=$(printf '%q' "$NOFDB_SMOKE_TCP_ZCOPY")
tcp_sock_priority=$(printf '%q' "$NOFDB_SMOKE_TCP_SOCK_PRIORITY")
tcp_control_msg_num=$(printf '%q' "$NOFDB_SMOKE_TCP_CONTROL_MSG_NUM")
spdk_trace_enabled=$(printf '%q' "$NOFDB_SMOKE_SPDK_TRACE")
spdk_trace_groups=$(printf '%q' "$NOFDB_SMOKE_SPDK_TRACE_GROUPS")
spdk_trace_entries=$(printf '%q' "$NOFDB_SMOKE_SPDK_TRACE_ENTRIES")
spdk_trace_defer=$(printf '%q' "$NOFDB_SMOKE_SPDK_TRACE_DEFER")

case "\$target_app" in
  nvmf)
    target_app_path="\$spdk_root/build/examples/nvmf"
    target_app_basename="nvmf"
    ;;
  spdk_tgt)
    target_app_path="\$spdk_root/build/bin/spdk_tgt"
    target_app_basename="spdk_tgt"
    ;;
  *)
    echo "invalid target app: \$target_app" >&2
    exit 19
    ;;
esac

source "\$spdk_common"
mkdir -p "\$log_dir"

listener_ports() {
  local all_ports="\$port"
  if [[ -n "\$extra_ports" ]]; then
    all_ports="\${all_ports},\${extra_ports}"
  fi
  local port_item
  IFS=',' read -r -a _nofdb_listener_ports <<< "\$all_ports"
  for port_item in "\${_nofdb_listener_ports[@]}"; do
    [[ -n "\$port_item" ]] || continue
    printf '%s\n' "\$port_item"
  done
}

target_pids_for_sock() {
  local pid args
  ps -eo pid=,args= | while read -r pid args; do
    [[ -n "\$pid" ]] || continue
    [[ "\$args" == *"\$sock"* ]] || continue
    case "\$args" in
      "\$spdk_root/build/examples/nvmf -i "*|"./build/examples/nvmf -i "*|"\$spdk_root/build/bin/spdk_tgt -i "*|"./build/bin/spdk_tgt -i "*)
        printf '%s\n' "\$pid"
        ;;
    esac
  done
}

target_for_sock_alive() {
  [[ -n "\$(target_pids_for_sock)" ]]
}

kill_target_for_sock() {
  local signal="\$1"
  local pid
  while read -r pid; do
    [[ -n "\$pid" ]] || continue
    sudo -n kill "-\$signal" "\$pid" >/dev/null 2>&1 || kill "-\$signal" "\$pid" >/dev/null 2>&1 || true
  done < <(target_pids_for_sock)
}

cleanup_kernel_nvmet_for_target() {
  local log="\$log_dir/kernel_nvmet_cleanup.log"
  local port_dir link subsys_dir ns_dir traddr trsvcid dev_path remove_subsys
  : >"\$log"
  [[ -d /sys/kernel/config/nvmet ]] || {
    echo "kernel nvmet configfs is not mounted" >>"\$log"
    return 0
  }

  for port_dir in /sys/kernel/config/nvmet/ports/*; do
    [[ -d "\$port_dir" ]] || continue
    traddr="\$(sudo -n cat "\$port_dir/addr_traddr" 2>/dev/null || true)"
    trsvcid="\$(sudo -n cat "\$port_dir/addr_trsvcid" 2>/dev/null || true)"
    if [[ "\$trsvcid" == "\$port" && "\$traddr" == "\$target_ip" ]]; then
      echo "removing kernel nvmet port \${port_dir##*/} traddr=\$traddr trsvcid=\$trsvcid" >>"\$log"
      for link in "\$port_dir"/subsystems/*; do
        [[ -e "\$link" ]] || continue
        sudo -n rm -f "\$link" >>"\$log" 2>&1 || true
      done
      sudo -n rmdir "\$port_dir" >>"\$log" 2>&1 || true
    fi
  done

  for subsys_dir in /sys/kernel/config/nvmet/subsystems/*; do
    [[ -d "\$subsys_dir" ]] || continue
    remove_subsys=0
    for ns_dir in "\$subsys_dir"/namespaces/*; do
      [[ -d "\$ns_dir" ]] || continue
      dev_path="\$(sudo -n cat "\$ns_dir/device_path" 2>/dev/null || true)"
      [[ "\$dev_path" == "\$device" ]] || continue
      echo "removing kernel nvmet namespace \${ns_dir##*/} from \${subsys_dir##*/} device=\$dev_path" >>"\$log"
      printf '0\n' | sudo -n tee "\$ns_dir/enable" >>"\$log" 2>&1 || true
      sudo -n rmdir "\$ns_dir" >>"\$log" 2>&1 || true
      remove_subsys=1
    done
    if [[ "\$remove_subsys" == "1" ]]; then
      if ! compgen -G "\$subsys_dir/namespaces/*" >/dev/null; then
        sudo -n rmdir "\$subsys_dir" >>"\$log" 2>&1 || true
      fi
    fi
  done
}

stop_target() {
  set +e
  : >"\$log_dir/stop_rpc.log"
  if [[ -x "\$spdk_root/scripts/rpc.py" ]]; then
    rpc_cmd() {
      timeout "\$rpc_timeout" sudo env PYTHONDONTWRITEBYTECODE=1 "\$spdk_root/scripts/rpc.py" -s "\$sock" "\$@" \
        >>"\$log_dir/stop_rpc.log" 2>&1
    }
    case "\$nvmf_transport" in
      rdma)
        spdk_transport="RDMA"
        ;;
      tcp)
        spdk_transport="tcp"
        ;;
      *)
        spdk_transport="\$nvmf_transport"
        ;;
    esac
    if rpc_cmd framework_get_subsystems; then
      for listener_transport in "\$spdk_transport" RDMA tcp; do
        while read -r listener_port; do
          [[ -n "\$listener_port" ]] || continue
          rpc_cmd nvmf_subsystem_remove_listener "\$nqn" -t "\$listener_transport" -a "\$target_ip" -s "\$listener_port" || true
        done < <(listener_ports)
      done
      ns_remove_count=1
      if [[ "\$split_count" =~ ^[0-9]+$ && "\$split_count" -gt 1 ]]; then
        ns_remove_count="\$split_count"
      fi
      for nsid in \$(seq 1 "\$ns_remove_count"); do
        rpc_cmd nvmf_subsystem_remove_ns "\$nqn" "\$nsid" || true
      done
      rpc_cmd nvmf_delete_subsystem "\$nqn" || true
      if [[ "\$split_count" =~ ^[0-9]+$ && "\$split_count" -gt 1 ]]; then
        rpc_cmd bdev_split_delete "\${controller}n1" || true
      fi
      rpc_cmd bdev_nvme_detach_controller "\$controller" || true
      rpc_cmd spdk_kill_instance SIGINT || true
    else
      echo "SPDK RPC socket not ready during stop; falling back to process cleanup" >>"\$log_dir/stop_rpc.log"
    fi
  fi
  if [[ -s "\$log_dir/nvmf_tgt.pid" ]]; then
    nvmf_pid="\$(cat "\$log_dir/nvmf_tgt.pid")"
    if sudo -n ps -p "\$nvmf_pid" -o args= 2>/dev/null | grep -F "\$sock" >/dev/null 2>&1; then
      for _ in \$(seq 1 20); do
        sudo -n kill -0 "\$nvmf_pid" >/dev/null 2>&1 || break
        sleep 1
      done
    fi
  fi
  kill_target_for_sock TERM
  for _ in \$(seq 1 10); do
    target_for_sock_alive || break
    sleep 1
  done
  kill_target_for_sock KILL
  timeout "\$setup_timeout" sudo env PCI_ALLOWED="\$bdf" DEV_TYPE=NVME "\$spdk_root/scripts/setup.sh" reset \
    >"\$log_dir/setup_reset.log" 2>&1 || true
  set -e
}

if [[ "\$mode" == "stop" ]]; then
  stop_target
  exit 0
fi

[[ -x "\$target_app_path" ]] || { echo "missing SPDK target app: \$target_app_path" >&2; exit 10; }
[[ -x "\$spdk_root/scripts/rpc.py" ]] || { echo "missing SPDK rpc.py: \$spdk_root/scripts/rpc.py" >&2; exit 11; }
[[ -x "\$spdk_root/scripts/setup.sh" ]] || { echo "missing SPDK setup.sh: \$spdk_root/scripts/setup.sh" >&2; exit 12; }
[[ -e "/sys/bus/pci/devices/\$bdf" ]] || { echo "missing data BDF \$bdf" >&2; exit 13; }
if [[ "\$allow_clean_kernel_nvmet" == "1" ]]; then
  cleanup_kernel_nvmet_for_target
fi
if [[ -b "\$device" ]]; then
  device_base="\${device##*/}"
  device_sources=("\$device")
  for part_path in "/sys/block/\$device_base"/"\$device_base"*; do
    [[ -e "\$part_path" ]] || continue
    part_name="\${part_path##*/}"
    [[ "\$part_name" != "\$device_base" ]] || continue
    device_sources+=("/dev/\$part_name")
  done

  mapfile -t mount_records < <(
    for source in "\${device_sources[@]}"; do
      findmnt -rn -S "\$source" -o SOURCE,TARGET 2>/dev/null || true
    done | sort -u
  )
  if [[ "\${#mount_records[@]}" -gt 0 ]]; then
    : >"\$log_dir/unmount_data_device.log"
    for record in "\${mount_records[@]}"; do
      mount_source="\${record%% *}"
      mount_target="\${record#* }"
      approved=0
      if [[ "\$allow_unmount" == "1" && "\$mount_target" == "\$prewrite_mount" ]]; then
        approved=1
      elif [[ "\$allow_data_unmount" == "1" ]]; then
        case "\$mount_target" in
          /mnt/data|/mnt/sst/*)
            approved=1
            ;;
        esac
      fi
      if [[ "\$approved" != "1" ]]; then
        echo "refusing to bind mounted data device: \$device has \$mount_source mounted at \$mount_target" >&2
        printf '%s\n' "\${mount_records[@]}" >&2
        exit 14
      fi
    done
    for record in "\${mount_records[@]}"; do
      mount_source="\${record%% *}"
      mount_target="\${record#* }"
      echo "unmounting approved data mount \$mount_source at \$mount_target before raw SPDK target" \
        >>"\$log_dir/unmount_data_device.log"
      sudo umount "\$mount_target" >>"\$log_dir/unmount_data_device.log" 2>&1
    done
  fi
  if blkid "\$device" >/dev/null 2>&1; then
    if [[ "\$allow_wipe" != "1" ]]; then
      echo "refusing to bind data device with existing signatures: \$device" >&2
      blkid "\$device" >&2 || true
      exit 17
    fi
    echo "wiping signatures on approved raw SPDK target \$device" >"\$log_dir/wipefs.log"
    sudo wipefs -a "\$device" >>"\$log_dir/wipefs.log" 2>&1
    sudo blockdev --rereadpt "\$device" >>"\$log_dir/wipefs.log" 2>&1 || true
    sudo partprobe "\$device" >>"\$log_dir/wipefs.log" 2>&1 || true
  fi
fi

stop_target
sudo sysctl -w vm.nr_hugepages="${NOFDB_EVAL_SPDK_HUGEPAGES:-16384}" >"\$log_dir/hugepages.log" 2>&1
(
  cd "\$spdk_root"
  timeout "\$setup_timeout" sudo env PCI_ALLOWED="\$bdf" DEV_TYPE=NVME ./scripts/setup.sh
) >"\$log_dir/setup_bind.log" 2>&1

(
  cd "\$spdk_root"
  timeout "\$setup_timeout" sudo ./scripts/setup.sh status
) >"\$log_dir/setup_status.log" 2>&1 || true

if ! grep -q "\$bdf" "\$log_dir/setup_status.log"; then
  echo "SPDK setup status did not mention \$bdf" >&2
  cat "\$log_dir/setup_status.log" >&2 || true
  exit 15
fi

if [[ "\$skip_nvmf" == "1" ]]; then
  {
    printf 'target_idx=%s\n' "\$target_idx"
    printf 'target_ip=%s\n' "\$target_ip"
    printf 'bdf=%s\n' "\$bdf"
    printf 'nqn=%s\n' "\$nqn"
    printf 'sock=%s\n' "\$sock"
    printf 'nvmf_transport=%s\n' "\$nvmf_transport"
    printf 'nvmf_primary_port=%s\n' "\$port"
    printf 'nvmf_extra_ports=%s\n' "\$extra_ports"
    printf 'local_pcie_direct=1\n'
  } >"\$log_dir/target.meta"
  echo "target \$target_idx is colocated with the client; bound \$bdf for local PCIe and skipped \$nvmf_transport nvmf_tgt" \
    >"\$log_dir/local_pcie_direct.log"
  exit 0
fi

cd "\$spdk_root"
spdk_ld_path="\$(nofdb_spdk_ld_library_path "\$spdk_root")"
sudo env SPDK_ROOT="\$spdk_root" SPDK_LD_PATH="\$spdk_ld_path" SHM_ID="\$shm_id" CPU_MASK="\$cpu_mask" SOCK="\$sock" \
  SPDK_RDMA_ALLOWED_DEVICES="\$rdma_allowed_devices" SPDK_RDMA_ALLOWED_BDFS="\$rdma_allowed_bdfs" \
  TARGET_APP_PATH="\$target_app_path" SPDK_TRACE_ENABLED="\$spdk_trace_enabled" SPDK_TRACE_GROUPS="\$spdk_trace_groups" \
  SPDK_TRACE_ENTRIES="\$spdk_trace_entries" SPDK_TRACE_DEFER="\$spdk_trace_defer" \
  TARGET_CMD_LOG="\$log_dir/nvmf_tgt_command.log" bash -lc '
trap "" HUP
ulimit -l unlimited
cd "\$SPDK_ROOT"
target_args=(-i "\$SHM_ID" -m "\$CPU_MASK" -r "\$SOCK")
case "\$SPDK_TRACE_ENABLED" in
  1|true|TRUE|yes|YES|on|ON)
    target_args+=(--num-trace-entries "\$SPDK_TRACE_ENTRIES")
    if [[ -n "\$SPDK_TRACE_GROUPS" ]]; then
      target_args+=(-e "\$SPDK_TRACE_GROUPS")
    fi
    case "\$SPDK_TRACE_DEFER" in
      1|true|TRUE|yes|YES|on|ON)
        target_args+=(--nofdb-defer-trace-init)
        ;;
    esac
    ;;
esac
{
  printf "target_app=%s\n" "\$TARGET_APP_PATH"
  printf "target_args="
  printf "%q " "\${target_args[@]}"
  printf "\n"
} >"\$TARGET_CMD_LOG"
exec setsid env LD_LIBRARY_PATH="\$SPDK_LD_PATH" "\$TARGET_APP_PATH" "\${target_args[@]}"
' \
  >"\$log_dir/nvmf_tgt.log" 2>&1 </dev/null &
echo \$! >"\$log_dir/nvmf_tgt.pid"

ready=0
for _ in \$(seq 1 30); do
  if timeout "\$ready_rpc_timeout" sudo env PYTHONDONTWRITEBYTECODE=1 ./scripts/rpc.py -s "\$sock" framework_get_subsystems >/dev/null 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
if [[ "\$ready" != "1" ]]; then
  echo "SPDK nvmf target did not become ready" >&2
  cat "\$log_dir/nvmf_tgt.log" >&2 || true
  exit 16
fi
target_real_pid="\$(target_pids_for_sock | head -n 1 || true)"
if [[ -n "\$target_real_pid" ]]; then
  printf '%s\n' "\$target_real_pid" >"\$log_dir/nvmf_tgt.pid"
else
  echo "SPDK target is RPC-ready, but the real target PID could not be resolved for sock=\$sock" \
    >"\$log_dir/nvmf_tgt_pid_resolution_warning.log"
fi

case "\$nvmf_transport" in
  rdma)
    spdk_transport="RDMA"
    create_transport_args=(-t RDMA -u 8192 -i 131072 -c 8192 -q 16384)
    ;;
  tcp)
    spdk_transport="tcp"
    create_transport_args=(-t tcp)
    case "\$tcp_disable_c2h_success" in
      1|true|TRUE|yes|YES|on|ON)
        create_transport_args+=(-o)
        ;;
    esac
    create_transport_args+=(
      -u "\$tcp_io_unit_size"
      -i "\$tcp_max_io_size"
      -c "\$tcp_in_capsule_data_size"
      -q "\$tcp_max_queue_depth"
    )
    [[ -n "\$tcp_max_io_qpairs_per_ctrlr" ]] && create_transport_args+=(-m "\$tcp_max_io_qpairs_per_ctrlr")
    [[ -n "\$tcp_num_shared_buffers" ]] && create_transport_args+=(-n "\$tcp_num_shared_buffers")
    [[ -n "\$tcp_buf_cache_size" ]] && create_transport_args+=(-b "\$tcp_buf_cache_size")
    case "\$tcp_zcopy" in
      1|true|TRUE|yes|YES|on|ON)
        create_transport_args+=(-z)
        ;;
    esac
    [[ -n "\$tcp_sock_priority" ]] && create_transport_args+=(-y "\$tcp_sock_priority")
    [[ -n "\$tcp_control_msg_num" ]] && create_transport_args+=(-e "\$tcp_control_msg_num")
    ;;
  *)
    echo "invalid target nvmf transport: \$nvmf_transport" >&2
    exit 18
    ;;
esac

create_transport_ok=0
: >"\$log_dir/create_transport.log"
for attempt in \$(seq 1 5); do
  {
    printf 'attempt=%s\n' "\$attempt"
    rdma dev 2>&1 || true
    rdma link 2>&1 || true
  } >>"\$log_dir/create_transport.log"
  if timeout "\$rpc_timeout" sudo env PYTHONDONTWRITEBYTECODE=1 ./scripts/rpc.py -s "\$sock" nvmf_create_transport "\${create_transport_args[@]}" \
      >>"\$log_dir/create_transport.log" 2>&1; then
    create_transport_ok=1
    break
  fi
  sleep 2
done
if [[ "\$create_transport_ok" != "1" ]]; then
  echo "failed to create SPDK nvmf transport after retries" >&2
  cat "\$log_dir/create_transport.log" >&2 || true
  exit 20
fi
nvme_ctlr="\$(sudo env PYTHONDONTWRITEBYTECODE=1 ./scripts/rpc.py -s "\$sock" bdev_nvme_attach_controller -b "\$controller" -t PCIe -a "\$bdf" 2>&1 | tail -n 1)"
printf 'nvme_ctlr=%s\n' "\$nvme_ctlr" >"\$log_dir/target.meta"
{
  printf 'nvmf_create_transport_args='
  printf '%q ' "\${create_transport_args[@]}"
  printf '\n'
  printf 'tcp_disable_c2h_success=%s\n' "\$tcp_disable_c2h_success"
  printf 'tcp_io_unit_size=%s\n' "\$tcp_io_unit_size"
  printf 'tcp_max_io_size=%s\n' "\$tcp_max_io_size"
  printf 'tcp_in_capsule_data_size=%s\n' "\$tcp_in_capsule_data_size"
  printf 'tcp_max_queue_depth=%s\n' "\$tcp_max_queue_depth"
  printf 'tcp_max_io_qpairs_per_ctrlr=%s\n' "\$tcp_max_io_qpairs_per_ctrlr"
  printf 'tcp_num_shared_buffers=%s\n' "\$tcp_num_shared_buffers"
  printf 'tcp_buf_cache_size=%s\n' "\$tcp_buf_cache_size"
  printf 'tcp_zcopy=%s\n' "\$tcp_zcopy"
  printf 'tcp_sock_priority=%s\n' "\$tcp_sock_priority"
  printf 'tcp_control_msg_num=%s\n' "\$tcp_control_msg_num"
  printf 'spdk_trace_enabled=%s\n' "\$spdk_trace_enabled"
  printf 'spdk_trace_groups=%s\n' "\$spdk_trace_groups"
  printf 'spdk_trace_entries=%s\n' "\$spdk_trace_entries"
  printf 'spdk_trace_defer=%s\n' "\$spdk_trace_defer"
  printf 'shm_id=%s\n' "\$shm_id"
  printf 'cpu_mask=%s\n' "\$cpu_mask"
  printf 'reserved_core_ids=%s\n' "\$reserved_core_ids"
  printf 'target_app_basename=%s\n' "\$target_app_basename"
} >>"\$log_dir/target.meta"
if [[ "\$split_count" =~ ^[0-9]+$ && "\$split_count" -gt 1 ]]; then
  sudo env PYTHONDONTWRITEBYTECODE=1 ./scripts/rpc.py -s "\$sock" bdev_split_create "\$nvme_ctlr" "\$split_count" \
    >"\$log_dir/split_create.log" 2>&1
  printf 'split_count=%s\nskip_local_split_ns=%s\n' "\$split_count" "\$skip_local_split_ns" >>"\$log_dir/target.meta"
fi
sudo env PYTHONDONTWRITEBYTECODE=1 ./scripts/rpc.py -s "\$sock" nvmf_create_subsystem "\$nqn" -a -s "\$serial" -d "NoFDB Smoke \$target_idx" \
  >"\$log_dir/create_subsystem.log" 2>&1
: >"\$log_dir/add_ns.log"
if [[ "\$split_count" =~ ^[0-9]+$ && "\$split_count" -gt 1 ]]; then
  nsid=1
  for split_idx in \$(seq 0 \$((split_count - 1))); do
    if [[ "\$skip_local_split_ns" == "1" && "\$split_idx" -eq "\$target_idx" ]]; then
      printf 'local_split_child=%s\n' "\${nvme_ctlr}p\${split_idx}" >>"\$log_dir/target.meta"
      continue
    fi
    sudo env PYTHONDONTWRITEBYTECODE=1 ./scripts/rpc.py -s "\$sock" nvmf_subsystem_add_ns "\$nqn" "\${nvme_ctlr}p\${split_idx}" \
      >>"\$log_dir/add_ns.log" 2>&1
    printf 'exported_split_child_%s=%s nsid=%s\n' "\$split_idx" "\${nvme_ctlr}p\${split_idx}" "\$nsid" >>"\$log_dir/target.meta"
    nsid=\$((nsid + 1))
  done
else
  sudo env PYTHONDONTWRITEBYTECODE=1 ./scripts/rpc.py -s "\$sock" nvmf_subsystem_add_ns "\$nqn" "\$nvme_ctlr" \
    >>"\$log_dir/add_ns.log" 2>&1
fi
: >"\$log_dir/add_listener.log"
while read -r listener_port; do
  [[ -n "\$listener_port" ]] || continue
  sudo env PYTHONDONTWRITEBYTECODE=1 ./scripts/rpc.py -s "\$sock" nvmf_subsystem_add_listener "\$nqn" -t "\$spdk_transport" -a "\$target_ip" -s "\$listener_port" \
    >"\$log_dir/add_listener_\${listener_port}.log" 2>&1
  printf 'listener_port=%s\n' "\$listener_port" >>"\$log_dir/add_listener.log"
done < <(listener_ports)
sudo env PYTHONDONTWRITEBYTECODE=1 ./scripts/rpc.py -s "\$sock" nvmf_get_subsystems >"\$log_dir/subsystems.json"
printf 'target_idx=%s\ntarget_ip=%s\nbdf=%s\nnqn=%s\nsock=%s\nnvmf_transport=%s\n' "\$target_idx" "\$target_ip" "\$bdf" "\$nqn" "\$sock" "\$nvmf_transport" >>"\$log_dir/target.meta"
printf 'target_app=%s\n' "\$target_app" >>"\$log_dir/target.meta"
printf 'nvmf_primary_port=%s\nnvmf_extra_ports=%s\nnvmf_listener_ports=' "\$port" "\$extra_ports" >>"\$log_dir/target.meta"
first_listener_port=1
while read -r listener_port; do
  [[ -n "\$listener_port" ]] || continue
  if [[ "\$first_listener_port" == "1" ]]; then
    first_listener_port=0
  else
    printf ',' >>"\$log_dir/target.meta"
  fi
  printf '%s' "\$listener_port" >>"\$log_dir/target.meta"
done < <(listener_ports)
printf '\n' >>"\$log_dir/target.meta"
REMOTE
}

pids=()
targets=()
for idx in "${!NOFDB_EVAL_SERVER_IPS[@]}"; do
  ip="${NOFDB_EVAL_SERVER_IPS[$idx]}"
  host="${NOFDB_EVAL_USER}@${ip}"
  node_idx="$idx"
  if declare -p NOFDB_SMOKE_SERVER_NODE_INDICES >/dev/null 2>&1; then
    node_idx="${NOFDB_SMOKE_SERVER_NODE_INDICES[$idx]}"
  fi
  bdf="${NOFDB_EVAL_NODE_DATA_BDFS[$node_idx]:-${NOFDB_EVAL_DATA_SSD_BDF}}"
  device="${NOFDB_EVAL_NODE_DATA_DEVICES[$node_idx]:-${NOFDB_EVAL_DATA_DEVICE}}"
  skip_nvmf=0
  case "${NOFDB_SMOKE_SKIP_COLOCATED_TARGET_NVMF:-0}" in
    1|true|TRUE|yes|YES|on|ON)
      if [[ "$MODE" == "start" && "${NOFDB_EVAL_SERVERS[$idx]}" == "$NOFDB_EVAL_CLIENT" ]]; then
        skip_nvmf=1
      fi
      ;;
  esac
  timeout "$NOFDB_SMOKE_TARGET_SSH_TIMEOUT_SECONDS" \
    "${ssh_base[@]}" "$host" "$(target_command "$MODE" "$idx" "$ip" "$bdf" "$device" "$skip_nvmf")" &
  pids+=("$!")
  targets+=("idx=${idx} host=${host} node_idx=${node_idx} ip=${ip} bdf=${bdf} device=${device} mode=${MODE}")
done

rc=0
for idx in "${!pids[@]}"; do
  pid="${pids[$idx]}"
  if ! wait "$pid"; then
    echo "prepare_nof_targets ${MODE} failed: ${targets[$idx]}" >&2
    rc=1
  fi
done

exit "$rc"

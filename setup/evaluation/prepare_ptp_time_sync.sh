#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage:
  setup/evaluation/prepare_ptp_time_sync.sh --config <config> [options]

Options:
  --action <start|stop|status>   Default: start.
  --pool <all|active|tcp|rdma>   Node set to operate on. Default: all.
  --master-index <index>         Index in NOFDB_EVAL_NODES used as PTP master.
                                Default: 0.
  --domain <number>              PTP domain number. Default: 24.
  --dry-run                      Print remote commands without executing them.
  -h, --help                     Show this message.

This prepares synchronized timestamp infrastructure only. It installs and
starts linuxptp on the CloudLab internal experiment network. It does not enforce
offset/error gates and does not decide whether a latency-breakdown run is valid.
USAGE
}

config=""
action="start"
pool="all"
master_index="${NOFDB_EVAL_PTP_MASTER_INDEX:-0}"
domain="${NOFDB_EVAL_PTP_DOMAIN:-24}"
dry_run=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      config="${2:-}"
      shift 2
      ;;
    --action)
      action="${2:-}"
      shift 2
      ;;
    --pool)
      pool="${2:-}"
      shift 2
      ;;
    --master-index)
      master_index="${2:-}"
      shift 2
      ;;
    --domain)
      domain="${2:-}"
      shift 2
      ;;
    --dry-run)
      dry_run=1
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

[[ -n "$config" ]] || { echo "--config is required" >&2; exit 2; }
[[ -f "$config" ]] || { echo "config not found: $config" >&2; exit 2; }
[[ "$action" =~ ^(start|stop|status)$ ]] || { echo "invalid --action: $action" >&2; exit 2; }
[[ "$pool" =~ ^(all|active|tcp|rdma)$ ]] || { echo "invalid --pool: $pool" >&2; exit 2; }
[[ "$master_index" =~ ^[0-9]+$ ]] || { echo "invalid --master-index: $master_index" >&2; exit 2; }
[[ "$domain" =~ ^[0-9]+$ ]] || { echo "invalid --domain: $domain" >&2; exit 2; }
if [[ "$config" != /* ]]; then
  config="$(pwd)/$config"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# shellcheck disable=SC1090
source "$config"
export NOFDB_EVAL_REPO_ROOT="$REPO_ROOT"

# shellcheck disable=SC1091
source "$REPO_ROOT/test/evaluation/common/cloudlab_common.sh"

cloudlab_require_array NOFDB_EVAL_NODES
cloudlab_require_array NOFDB_EVAL_NODE_INTERNAL_IPS
cloudlab_require_var NOFDB_EVAL_OUTPUT_ROOT

select_indices() {
  case "$pool" in
    all)
      local count i
      count="${#NOFDB_EVAL_NODES[@]}"
      for ((i = 0; i < count; i++)); do
        printf '%s\n' "$i"
      done
      ;;
    tcp)
      if declare -p NOFDB_EVAL_TCP_NODE_INDICES >/dev/null 2>&1; then
        printf '%s\n' "${NOFDB_EVAL_TCP_NODE_INDICES[@]}"
      else
        printf '%s\n' 0 1 2 3
      fi
      ;;
    rdma)
      if declare -p NOFDB_EVAL_RDMA_NODE_INDICES >/dev/null 2>&1; then
        printf '%s\n' "${NOFDB_EVAL_RDMA_NODE_INDICES[@]}"
      else
        printf '%s\n' 4 5 6 7
      fi
      ;;
    active)
      local i host
      for host in "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}"; do
        for ((i = 0; i < ${#NOFDB_EVAL_NODES[@]}; i++)); do
          if [[ "${NOFDB_EVAL_NODES[$i]}" == "$host" ]]; then
            printf '%s\n' "$i"
            break
          fi
        done
      done | awk '!seen[$0]++'
      ;;
  esac
}

ptp_remote_payload() {
  cat <<'REMOTE'
set -euo pipefail

fail() {
  echo "[ptp-sync] ERROR: $*" >&2
  exit 2
}

detect_iface() {
  local expected_ip="$1"
  [[ "$expected_ip" == 192.168.1.* ]] || fail "refusing non-internal IP: $expected_ip"
  local matches count iface
  matches="$(ip -o -4 addr show scope global | awk -v ip="$expected_ip" '$4 ~ ("^" ip "/") {print $2}' | sed 's/@.*//' | sort -u)"
  count="$(printf '%s\n' "$matches" | awk 'NF {count++} END {print count + 0}')"
  [[ "$count" -eq 1 ]] || fail "expected exactly one iface for $expected_ip, got $count: $matches"
  iface="$(printf '%s\n' "$matches" | awk 'NF {print; exit}')"
  [[ -n "$iface" ]] || fail "empty iface for $expected_ip"
  printf '%s\n' "$iface"
}

ptp_dir="/etc/nofdb-ptp"
run_dir="/run/nofdb-ptp"
log_root="${NOFDB_PTP_LOG_ROOT:-/tmp/nofdb-ptp}"
mkdir -p "$ptp_dir" "$run_dir" "$log_root"

expected_ip="${NOFDB_PTP_EXPECTED_IP:?}"
node_name="${NOFDB_PTP_NODE_NAME:?}"
role="${NOFDB_PTP_ROLE:?}"
domain="${NOFDB_PTP_DOMAIN:?}"
action="${NOFDB_PTP_ACTION:?}"
iface="$(detect_iface "$expected_ip")"
ptp_index="$(ethtool -T "$iface" 2>/dev/null | awk -F: '/PTP Hardware Clock/ {gsub(/ /, "", $2); print $2}')"
[[ -n "$ptp_index" ]] || fail "iface $iface has no PTP Hardware Clock"
ptpdev="/dev/ptp${ptp_index}"
[[ -e "$ptpdev" ]] || fail "missing $ptpdev for iface $iface"
if ! ethtool -T "$iface" 2>/dev/null | grep -q 'SOF_TIMESTAMPING_TX_HARDWARE'; then
  fail "iface $iface lacks TX hardware timestamping"
fi
if ! ethtool -T "$iface" 2>/dev/null | grep -q 'SOF_TIMESTAMPING_RX_HARDWARE'; then
  fail "iface $iface lacks RX hardware timestamping"
fi

conf="$ptp_dir/ptp4l-${domain}.conf"
ptp_pid="$run_dir/ptp4l-${domain}.pid"
phc_pid="$run_dir/phc2sys-${domain}.pid"
node_log_dir="$log_root/$node_name"
mkdir -p "$node_log_dir"

stop_pidfile() {
  local pidfile="$1"
  local name="$2"
  if [[ -f "$pidfile" ]]; then
    local pid
    pid="$(cat "$pidfile" 2>/dev/null || true)"
    if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" >/dev/null 2>&1; then
      kill "$pid" >/dev/null 2>&1 || true
      sleep 1
      kill -9 "$pid" >/dev/null 2>&1 || true
    fi
    rm -f "$pidfile"
  fi
  # Do not use broad pkill -f patterns here. The remote SSH command contains
  # this script text, so a broad pattern can kill the current shell after the
  # PTP daemons have already started and make a successful setup look failed.
  true "$name"
}

write_config() {
  {
    echo "[global]"
    echo "time_stamping hardware"
    echo "network_transport UDPv4"
    echo "delay_mechanism E2E"
    echo "domainNumber $domain"
    echo "summary_interval 1"
    echo "logging_level 6"
    echo "tx_timestamp_timeout 20"
    if [[ "$role" == "master" ]]; then
      echo "priority1 10"
      echo "priority2 10"
    else
      echo "slaveOnly 1"
      echo "priority1 248"
      echo "priority2 248"
    fi
  } >"$conf"
}

install_tools() {
  export DEBIAN_FRONTEND=noninteractive
  if ! command -v ptp4l >/dev/null 2>&1 || ! command -v phc2sys >/dev/null 2>&1; then
    apt-get update -qq
    apt-get install -y -qq linuxptp ethtool iproute2 >/tmp/nofdb_ptp_install.log 2>&1
  fi
}

start_sync() {
  install_tools
  write_config
  stop_pidfile "$phc_pid" "phc2sys"
  stop_pidfile "$ptp_pid" "ptp4l"

  if [[ "$role" != "master" ]]; then
    systemctl stop systemd-timesyncd.service >/dev/null 2>&1 || true
    systemctl stop chrony.service >/dev/null 2>&1 || true
    systemctl stop ntp.service >/dev/null 2>&1 || true
  fi

  nohup ptp4l -f "$conf" -i "$iface" -m >"$node_log_dir/ptp4l.log" 2>&1 &
  echo "$!" >"$ptp_pid"
  sleep 1

  if [[ "$role" == "master" ]]; then
    nohup phc2sys -s CLOCK_REALTIME -c "$iface" -O 0 -m >"$node_log_dir/phc2sys.log" 2>&1 &
  else
    nohup phc2sys -s "$iface" -c CLOCK_REALTIME -O 0 -m >"$node_log_dir/phc2sys.log" 2>&1 &
  fi
  echo "$!" >"$phc_pid"

  {
    printf 'timestamp_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'node=%s\n' "$node_name"
    printf 'role=%s\n' "$role"
    printf 'expected_ip=%s\n' "$expected_ip"
    printf 'iface=%s\n' "$iface"
    printf 'ptpdev=%s\n' "$ptpdev"
    printf 'domain=%s\n' "$domain"
    printf 'clocksource=%s\n' "$(cat /sys/devices/system/clocksource/clocksource0/current_clocksource 2>/dev/null || echo unknown)"
    printf 'ptp4l_pid=%s\n' "$(cat "$ptp_pid" 2>/dev/null || true)"
    printf 'phc2sys_pid=%s\n' "$(cat "$phc_pid" 2>/dev/null || true)"
  } >"$node_log_dir/nofdb_ptp.env"
}

show_status() {
  install_tools
  local ptp_alive=0 phc_alive=0
  if [[ -f "$ptp_pid" ]] && kill -0 "$(cat "$ptp_pid" 2>/dev/null)" >/dev/null 2>&1; then
    ptp_alive=1
  fi
  if [[ -f "$phc_pid" ]] && kill -0 "$(cat "$phc_pid" 2>/dev/null)" >/dev/null 2>&1; then
    phc_alive=1
  fi
  printf 'node=%s role=%s ip=%s iface=%s ptpdev=%s ptp4l_alive=%s phc2sys_alive=%s log_dir=%s\n' \
    "$node_name" "$role" "$expected_ip" "$iface" "$ptpdev" "$ptp_alive" "$phc_alive" "$node_log_dir"
  if [[ -f "$node_log_dir/ptp4l.log" ]]; then
    tail -n 3 "$node_log_dir/ptp4l.log" | sed 's/^/[ptp4l] /'
  fi
  if [[ -f "$node_log_dir/phc2sys.log" ]]; then
    tail -n 3 "$node_log_dir/phc2sys.log" | sed 's/^/[phc2sys] /'
  fi
}

case "$action" in
  start)
    start_sync
    show_status
    ;;
  stop)
    stop_pidfile "$phc_pid" "phc2sys"
    stop_pidfile "$ptp_pid" "ptp4l"
    show_status
    ;;
  status)
    show_status
    ;;
  *)
    fail "unknown action: $action"
    ;;
esac
REMOTE
}

run_remote_ptp() {
  local idx="$1"
  local host="$2"
  local expected_ip="$3"
  local role="$4"
  local node_name="$5"
  local payload command log_root

  payload="$(ptp_remote_payload)"
  log_root="${NOFDB_EVAL_OUTPUT_ROOT%/}/time_sync/ptp_domain_${domain}"
  command="NOFDB_PTP_ACTION=$(cloudlab_q "$action") "
  command+="NOFDB_PTP_EXPECTED_IP=$(cloudlab_q "$expected_ip") "
  command+="NOFDB_PTP_NODE_NAME=$(cloudlab_q "$node_name") "
  command+="NOFDB_PTP_ROLE=$(cloudlab_q "$role") "
  command+="NOFDB_PTP_DOMAIN=$(cloudlab_q "$domain") "
  command+="NOFDB_PTP_LOG_ROOT=$(cloudlab_q "$log_root") "
  command+="bash -s <<'NOFDB_PTP_REMOTE'
$payload
NOFDB_PTP_REMOTE"

  if [[ "$dry_run" -eq 1 ]]; then
    printf '[dry-run] idx=%s node=%s host=%s role=%s ip=%s action=%s domain=%s\n' \
      "$idx" "$node_name" "$host" "$role" "$expected_ip" "$action" "$domain"
    return 0
  fi
  if ! cloudlab_ssh_as_bash root "$host" "$command"; then
    cloudlab_log "root SSH failed for $host; retry PTP action with ${NOFDB_EVAL_USER} + sudo"
    cloudlab_ssh_bash "$host" "sudo bash -lc $(printf '%q' "$command")"
  fi
}

selected_indices=()
while IFS= read -r selected_index; do
  [[ -n "$selected_index" ]] && selected_indices+=("$selected_index")
done < <(select_indices)
[[ "${#selected_indices[@]}" -gt 0 ]] || cloudlab_fail "no nodes selected for pool=$pool"
[[ "$master_index" -lt "${#NOFDB_EVAL_NODES[@]}" ]] || cloudlab_fail "master index out of range: $master_index"

cloudlab_log "prepare PTP timestamp sync action=$action pool=$pool domain=$domain master=${NOFDB_EVAL_NODES[$master_index]}"

pids=()
rc=0
for idx in "${selected_indices[@]}"; do
  [[ "$idx" =~ ^[0-9]+$ ]] || cloudlab_fail "invalid selected node index: $idx"
  [[ "$idx" -lt "${#NOFDB_EVAL_NODES[@]}" ]] || cloudlab_fail "selected node index out of range: $idx"
  host="${NOFDB_EVAL_NODES[$idx]}"
  ip="${NOFDB_EVAL_NODE_INTERNAL_IPS[$idx]}"
  node_name="${NOFDB_EVAL_NODE_NAMES[$idx]:-node$idx}"
  role="slave"
  [[ "$idx" -eq "$master_index" ]] && role="master"
  run_remote_ptp "$idx" "$host" "$ip" "$role" "$node_name" &
  pids+=("$!")
done

for pid in "${pids[@]}"; do
  if ! wait "$pid"; then
    rc=1
  fi
done

if [[ "$rc" -eq 0 ]]; then
  cloudlab_log "PTP timestamp sync environment action completed"
else
  cloudlab_fail "PTP timestamp sync environment action failed"
fi

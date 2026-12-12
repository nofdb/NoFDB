#!/usr/bin/env bash

set -euo pipefail

# TCP QoS helpers for evaluation runners. These functions execute remote root
# commands through the CloudLab SSH helpers already sourced by the caller.

tcp_qos_remote_payload() {
  cat <<'REMOTE'
set -euo pipefail

tcp_qos_fail() {
  echo "[tcp-qos] ERROR: $*" >&2
  exit 2
}

tcp_qos_detect_iface() {
  local expected_ip="$1"
  [[ "$expected_ip" == 192.168.1.* ]] || \
    tcp_qos_fail "refusing non-CloudLab-internal IP: $expected_ip"

  local matches
  matches="$(ip -o -4 addr show scope global | awk -v ip="$expected_ip" '$4 ~ ("^" ip "/") {print $2}' | sed 's/@.*//' | sort -u)"
  local count
  count="$(printf '%s\n' "$matches" | awk 'NF {count++} END {print count + 0}')"
  [[ "$count" -eq 1 ]] || \
    tcp_qos_fail "expected exactly one iface for $expected_ip, got $count: $matches"

  local iface
  iface="$(printf '%s\n' "$matches" | awk 'NF {print; exit}')"
  [[ -n "$iface" ]] || tcp_qos_fail "empty iface for $expected_ip"
  if ! ip -o -4 addr show dev "$iface" | grep -q "inet ${expected_ip}/"; then
    tcp_qos_fail "iface $iface does not contain expected IP $expected_ip"
  fi
  if ip -o -4 addr show dev "$iface" | grep -Eq 'inet (130\.|128\.|129\.|131\.|132\.)'; then
    tcp_qos_fail "refusing public-facing iface $iface"
  fi
  printf '%s\n' "$iface"
}

tcp_qos_snapshot() {
  local expected_ip="$1"
  local out_dir="$2"
  local label="$3"
  local iface
  iface="$(tcp_qos_detect_iface "$expected_ip")"
  mkdir -p "$out_dir"
  {
    printf 'label=%s\n' "$label"
    printf 'timestamp_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'host=%s\n' "$(hostname -f 2>/dev/null || hostname)"
    printf 'expected_ip=%s\n' "$expected_ip"
    printf 'iface=%s\n' "$iface"
    printf 'kernel=%s\n' "$(uname -r)"
    printf 'tc_version='
    tc -V || true
    printf 'tx_queues=%s\n' "$(find "/sys/class/net/$iface/queues" -maxdepth 1 -type d -name 'tx-*' 2>/dev/null | wc -l)"
    printf 'rx_queues=%s\n' "$(find "/sys/class/net/$iface/queues" -maxdepth 1 -type d -name 'rx-*' 2>/dev/null | wc -l)"
  } >"$out_dir/${label}.env.txt"
  ip -o -4 addr show dev "$iface" >"$out_dir/${label}.ip_addr.txt" 2>&1 || true
  ethtool -i "$iface" >"$out_dir/${label}.ethtool_i.txt" 2>&1 || true
  tc qdisc show dev "$iface" >"$out_dir/${label}.qdisc.txt" 2>&1 || true
  tc filter show dev "$iface" >"$out_dir/${label}.filter.txt" 2>&1 || true
  tc filter show dev "$iface" parent 1: >"$out_dir/${label}.filter_parent_1.txt" 2>&1 || true
  tc -s qdisc show dev "$iface" >"$out_dir/${label}.qdisc_stats.txt" 2>&1 || true
  tc -s filter show dev "$iface" >"$out_dir/${label}.filter_stats.txt" 2>&1 || true
  tc -s filter show dev "$iface" parent 1: >"$out_dir/${label}.filter_parent_1_stats.txt" 2>&1 || true
}

tcp_qos_add_port_filter_pair() {
  local iface="$1"
  local pref_base="$2"
  local port="$3"
  local flowid="$4"
  [[ "$port" =~ ^[0-9]+$ ]] || tcp_qos_fail "invalid TCP port: $port"
  tc filter add dev "$iface" protocol ip parent 1: prio "$pref_base" flower \
    ip_proto tcp dst_port "$port" flowid "$flowid"
  tc filter add dev "$iface" protocol ip parent 1: prio "$((pref_base + 1))" flower \
    ip_proto tcp src_port "$port" flowid "$flowid"
}

tcp_qos_install_prio() {
  local expected_ip="$1"
  local out_dir="$2"
  local rpc_ports_csv="$3"
  local fg_nvmf_port="$4"
  local bg_nvmf_port="$5"
  local iface
  iface="$(tcp_qos_detect_iface "$expected_ip")"
  mkdir -p "$out_dir"
  {
    printf 'timestamp_utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'host=%s\n' "$(hostname -f 2>/dev/null || hostname)"
    printf 'expected_ip=%s\n' "$expected_ip"
    printf 'iface=%s\n' "$iface"
    printf 'mode=prio\n'
    printf 'rpc_ports_csv=%s\n' "$rpc_ports_csv"
    printf 'foreground_nvmf_port=%s\n' "$fg_nvmf_port"
    printf 'background_nvmf_port=%s\n' "$bg_nvmf_port"
  } >"$out_dir/nofdb_tcp_qos.installed"

  modprobe sch_prio >/dev/null 2>&1 || true
  modprobe cls_flower >/dev/null 2>&1 || true
  tc qdisc replace dev "$iface" root handle 1: prio bands 3

  local pref=10
  local port
  IFS=',' read -r -a __tcp_qos_rpc_ports <<< "$rpc_ports_csv"
  for port in "${__tcp_qos_rpc_ports[@]}"; do
    port="${port//[[:space:]]/}"
    [[ -n "$port" ]] || continue
    tcp_qos_add_port_filter_pair "$iface" "$pref" "$port" "1:1"
    pref=$((pref + 2))
  done

  tcp_qos_add_port_filter_pair "$iface" 100 "$fg_nvmf_port" "1:2"
  tcp_qos_add_port_filter_pair "$iface" 110 "$bg_nvmf_port" "1:3"
  tcp_qos_snapshot "$expected_ip" "$out_dir" "installed"
}

tcp_qos_cleanup() {
  local expected_ip="$1"
  local out_dir="$2"
  local iface
  iface="$(tcp_qos_detect_iface "$expected_ip")"
  mkdir -p "$out_dir"
  tcp_qos_snapshot "$expected_ip" "$out_dir" "pre_cleanup"
  if [[ -f "$out_dir/nofdb_tcp_qos.installed" ]]; then
    tc qdisc del dev "$iface" root >/dev/null 2>&1 || true
    rm -f "$out_dir/nofdb_tcp_qos.installed"
  fi
  tcp_qos_snapshot "$expected_ip" "$out_dir" "cleanup"
}

case "${NOFDB_TCP_QOS_ACTION:-}" in
  snapshot)
    tcp_qos_snapshot "$NOFDB_TCP_QOS_EXPECTED_IP" "$NOFDB_TCP_QOS_OUT_DIR" "$NOFDB_TCP_QOS_LABEL"
    ;;
  install-prio)
    tcp_qos_install_prio "$NOFDB_TCP_QOS_EXPECTED_IP" "$NOFDB_TCP_QOS_OUT_DIR" \
      "$NOFDB_TCP_QOS_RPC_PORTS_CSV" "$NOFDB_TCP_QOS_FG_NVMF_PORT" "$NOFDB_TCP_QOS_BG_NVMF_PORT"
    ;;
  cleanup)
    tcp_qos_cleanup "$NOFDB_TCP_QOS_EXPECTED_IP" "$NOFDB_TCP_QOS_OUT_DIR"
    ;;
  *)
    tcp_qos_fail "unknown or empty NOFDB_TCP_QOS_ACTION=${NOFDB_TCP_QOS_ACTION:-}"
    ;;
esac
REMOTE
}

tcp_qos_remote_run() {
  local host="$1"
  local expected_ip="$2"
  local out_dir="$3"
  local action="$4"
  local label="${5:-}"
  local rpc_ports_csv="${6:-}"
  local fg_nvmf_port="${7:-4420}"
  local bg_nvmf_port="${8:-4421}"
  local payload command

  payload="$(tcp_qos_remote_payload)"
  command="NOFDB_TCP_QOS_ACTION=$(cloudlab_q "$action") "
  command+="NOFDB_TCP_QOS_EXPECTED_IP=$(cloudlab_q "$expected_ip") "
  command+="NOFDB_TCP_QOS_OUT_DIR=$(cloudlab_q "$out_dir") "
  command+="NOFDB_TCP_QOS_LABEL=$(cloudlab_q "$label") "
  command+="NOFDB_TCP_QOS_RPC_PORTS_CSV=$(cloudlab_q "$rpc_ports_csv") "
  command+="NOFDB_TCP_QOS_FG_NVMF_PORT=$(cloudlab_q "$fg_nvmf_port") "
  command+="NOFDB_TCP_QOS_BG_NVMF_PORT=$(cloudlab_q "$bg_nvmf_port") "
  command+="bash -s <<'NOFDB_TCP_QOS_REMOTE'
$payload
NOFDB_TCP_QOS_REMOTE"

  cloudlab_ssh_as_bash root "$host" "$command"
}

tcp_qos_snapshot_host() {
  local host="$1"
  local expected_ip="$2"
  local out_dir="$3"
  local label="$4"
  tcp_qos_remote_run "$host" "$expected_ip" "$out_dir" snapshot "$label"
}

tcp_qos_install_prio_host() {
  local host="$1"
  local expected_ip="$2"
  local out_dir="$3"
  local rpc_ports_csv="$4"
  local fg_nvmf_port="$5"
  local bg_nvmf_port="$6"
  tcp_qos_remote_run "$host" "$expected_ip" "$out_dir" install-prio installed \
    "$rpc_ports_csv" "$fg_nvmf_port" "$bg_nvmf_port"
}

tcp_qos_cleanup_host() {
  local host="$1"
  local expected_ip="$2"
  local out_dir="$3"
  tcp_qos_remote_run "$host" "$expected_ip" "$out_dir" cleanup cleanup
}

#!/usr/bin/env bash

set -euo pipefail

ROLE="${1:?usage: block_protocol_setup.sh <target|client>}"
BASE_DIR="${NOFDB_EVAL_SETUP_BASE:-/users/cooliang/setups}"
NOFDB_REPO="${NOFDB_EVAL_REMOTE_REPO:-${BASE_DIR}/NoFDB}"
SPDK_COMMON="${NOFDB_EVAL_SPDK_COMMON_SH:-${NOFDB_REPO}/setup/evaluation/spdk/spdk_common.sh}"
# shellcheck source=../spdk/spdk_common.sh
source "$SPDK_COMMON"
COMMON_CLEANUP="${NOFDB_EVAL_COMMON_CLEANUP_SH:-${NOFDB_REPO}/setup/evaluation/common_cleanup.sh}"
# shellcheck source=../common_cleanup.sh
source "$COMMON_CLEANUP"
SPDK_ROOT="$(nofdb_spdk_root)"
PORT="${NOFDB_EVAL_BLOCK_TARGET_PORT:-4420}"
ISCSI_PORT="${NOFDB_EVAL_ISCSI_PORT:-3260}"
NQN_BASE="${NOFDB_EVAL_NQN_BASE:-nqn.2026-06.io.nofdb.eval}"
IQN_BASE="${NOFDB_EVAL_IQN_BASE:-iqn.2026-06.io.nofdb.eval}"
SYMLINK_ROOT="${NOFDB_EVAL_BLOCK_SYMLINK_ROOT:-/dev}"

protocol="${NOFDB_BLOCK_PROTOCOL:?missing NOFDB_BLOCK_PROTOCOL}"
pair_index="${NOFDB_BLOCK_PAIR_INDEX:?missing NOFDB_BLOCK_PAIR_INDEX}"
target_ip="${NOFDB_BLOCK_TARGET_IP:?missing NOFDB_BLOCK_TARGET_IP}"
client_device="${NOFDB_BLOCK_CLIENT_DEVICE:?missing NOFDB_BLOCK_CLIENT_DEVICE}"
target_device="${NOFDB_BLOCK_TARGET_DEVICE:?missing NOFDB_BLOCK_TARGET_DEVICE}"
pair_dir="${NOFDB_BLOCK_REMOTE_PAIR_DIR:?missing NOFDB_BLOCK_REMOTE_PAIR_DIR}"

safe_protocol="${protocol//[^a-zA-Z0-9_]/_}"
protocol_id="${safe_protocol//_/-}"
nqn="${NQN_BASE}:${protocol_id}:${pair_index}"
iqn="${IQN_BASE}:${protocol_id}:${pair_index}"
client_link="$client_device"
if [[ "$client_link" != /dev/* ]]; then
  client_link="${SYMLINK_ROOT}/nofdb_eval_${safe_protocol}"
fi

log() {
  printf '[%s %s] %s\n' "$ROLE" "$protocol" "$*"
}

write_meta() {
  mkdir -p "$pair_dir"
  {
    printf 'protocol=%s\n' "$protocol"
    printf 'pair_index=%s\n' "$pair_index"
    printf 'target_ip=%s\n' "$target_ip"
    printf 'client_device=%s\n' "$client_device"
    printf 'target_device=%s\n' "$target_device"
    printf 'nqn=%s\n' "$nqn"
    printf 'iqn=%s\n' "$iqn"
    printf 'client_link=%s\n' "$client_link"
  } > "$pair_dir/setup.meta"
}

load_common_modules() {
  nofdb_eval_load_block_modules
}

target_device_guard() {
  if [[ "$target_device" == bdf:* ]]; then
    return 0
  fi
  nofdb_spdk_guard_target_device "$target_device"
}

target_device_bdf() {
  if [[ "$target_device" == bdf:* ]]; then
    local bdf="${target_device#bdf:}"
    nofdb_spdk_validate_bdf "$bdf" || {
      echo "invalid target BDF: $bdf" >&2
      return 1
    }
    printf '%s\n' "$bdf"
    return 0
  fi
  nofdb_spdk_resolve_target_bdf "$target_device"
}

cleanup_iscsi_target() {
  nofdb_eval_cleanup_iscsi_target "$iqn" "nofdb_${safe_protocol}"
}

setup_iscsi_target() {
  local use_iser="$1"
  load_common_modules
  target_device_guard
  sudo systemctl start rtslib-fb-targetctl.service 2>/dev/null || true
  cleanup_iscsi_target
  sudo targetcli /backstores/block create "nofdb_${safe_protocol}" "$target_device"
  sudo targetcli /iscsi create "$iqn"
  sudo targetcli "/iscsi/${iqn}/tpg1" set attribute authentication=0 demo_mode_write_protect=0 generate_node_acls=1 cache_dynamic_acls=1
  sudo targetcli "/iscsi/${iqn}/tpg1/portals" delete 0.0.0.0 3260 >/dev/null 2>&1 || true
  sudo targetcli "/iscsi/${iqn}/tpg1/portals" create "$target_ip" "$ISCSI_PORT"
  if [[ "$use_iser" == "1" ]]; then
    sudo targetcli "/iscsi/${iqn}/tpg1/portals/${target_ip}:${ISCSI_PORT}" enable_iser true
  fi
  sudo targetcli "/iscsi/${iqn}/tpg1/luns" create "/backstores/block/nofdb_${safe_protocol}"
  sudo targetcli saveconfig
}

cleanup_iscsi_client() {
  nofdb_eval_cleanup_iscsi_client "$iqn" "$target_ip" "$ISCSI_PORT" "$client_link"
}

setup_iscsi_client() {
  local iface="$1"
  load_common_modules
  cleanup_iscsi_client
  before="$(mktemp)"
  after="$(mktemp)"
  ls /dev/sd* /dev/nvme*n1 2>/dev/null | sort > "$before" || true
  if [[ "$iface" == "iser" ]]; then
    sudo iscsiadm -m discovery -t sendtargets -p "${target_ip}:${ISCSI_PORT}" -I iser
    sudo iscsiadm -m node -T "$iqn" -p "${target_ip}:${ISCSI_PORT}" -I iser --login
  else
    sudo iscsiadm -m discovery -t sendtargets -p "${target_ip}:${ISCSI_PORT}"
    sudo iscsiadm -m node -T "$iqn" -p "${target_ip}:${ISCSI_PORT}" --login
  fi
  sleep 3
  ls /dev/sd* /dev/nvme*n1 2>/dev/null | sort > "$after" || true
  new_dev="$(comm -13 "$before" "$after" | head -n 1)"
  rm -f "$before" "$after"
  [[ -n "$new_dev" && -b "$new_dev" ]] || { echo "could not identify new iSCSI device"; lsblk; exit 20; }
  sudo chmod a+rw "$new_dev"
  sudo ln -sf "$new_dev" "$client_link"
  log "linked $client_link -> $new_dev"
}

cleanup_nof_target() {
  local trtype="$1"
  nofdb_eval_cleanup_nvmet "$NQN_BASE" "$PORT" "$trtype"
}

setup_nof_target() {
  local trtype="$1"
  load_common_modules
  sudo modprobe "nvmet_${trtype}"
  target_device_guard
  cleanup_nof_target "$trtype"
  local subsys="/sys/kernel/config/nvmet/subsystems/$nqn"
  local ns="$subsys/namespaces/1"
  local port_dir="/sys/kernel/config/nvmet/ports/$PORT"
  sudo mkdir -p "$ns" "$port_dir/subsystems"
  echo 1 | sudo tee "$subsys/attr_allow_any_host" >/dev/null
  echo -n "$target_device" | sudo tee "$ns/device_path" >/dev/null
  echo 1 | sudo tee "$ns/enable" >/dev/null
  echo ipv4 | sudo tee "$port_dir/addr_adrfam" >/dev/null
  echo "$trtype" | sudo tee "$port_dir/addr_trtype" >/dev/null
  echo "$target_ip" | sudo tee "$port_dir/addr_traddr" >/dev/null
  echo "$PORT" | sudo tee "$port_dir/addr_trsvcid" >/dev/null
  sudo ln -s "$subsys" "$port_dir/subsystems/$nqn"
}

cleanup_nof_client() {
  nofdb_eval_cleanup_nvme_client "$nqn" "$client_link"
}

setup_nof_client() {
  local trtype="$1"
  load_common_modules
  sudo modprobe "nvme_${trtype}"
  cleanup_nof_client
  before="$(mktemp)"
  after="$(mktemp)"
  ls /dev/nvme*n1 2>/dev/null | sort > "$before" || true
  sudo nvme connect -t "$trtype" -a "$target_ip" -s "$PORT" -n "$nqn"
  sleep 3
  ls /dev/nvme*n1 2>/dev/null | sort > "$after" || true
  new_dev="$(comm -13 "$before" "$after" | head -n 1)"
  rm -f "$before" "$after"
  [[ -n "$new_dev" && -b "$new_dev" ]] || { echo "could not identify new NVMe-oF device"; nvme list || true; lsblk; exit 30; }
  sudo chmod a+rw "$new_dev"
  sudo ln -sf "$new_dev" "$client_link"
  log "linked $client_link -> $new_dev"
}

cleanup_spdk_target() {
  local bdf="${1:-}"
  if [[ -n "$bdf" ]]; then
    nofdb_eval_cleanup_spdk_target "$SPDK_ROOT" "$bdf"
  else
    nofdb_spdk_kill_target "$SPDK_ROOT"
    log "skipping SPDK PCI reset because target BDF is unknown"
  fi
}

spdk_setup_driver() {
  local bdf="$1"
  nofdb_spdk_setup_device "$SPDK_ROOT" "$bdf" "${NOFDB_EVAL_SPDK_HUGEPAGES:-16384}"
}

spdk_target_bdf() {
  local expected_bdf="$1"
  nofdb_spdk_confirm_bound "$SPDK_ROOT" "$expected_bdf"
}

setup_spdk_target() {
  local transport="$1"
  local bdf resolved_bdf
  [[ -x "$SPDK_ROOT/build/examples/nvmf" ]] || { echo "missing SPDK nvmf target: $SPDK_ROOT/build/examples/nvmf"; exit 40; }
  [[ -x "$SPDK_ROOT/scripts/rpc.py" ]] || { echo "missing SPDK rpc.py: $SPDK_ROOT/scripts/rpc.py"; exit 41; }
  load_common_modules
  cleanup_nof_target tcp || true
  cleanup_nof_target rdma || true
  bdf="$(target_device_bdf 2>/dev/null || true)"
  cleanup_spdk_target "$bdf"
  sleep 2
  target_device_guard
  bdf="$(target_device_bdf)"
  echo "target_bdf=$bdf" >> "$pair_dir/setup.meta"
  if [[ "$target_device" != bdf:* && "${NOFDB_EVAL_SPDK_FORMAT_TARGET_BEFORE_SETUP:-1}" == "1" ]] && command -v nvme >/dev/null 2>&1; then
    sudo nvme format -s 1 "$target_device" || true
  fi
  spdk_setup_driver "$bdf"
  resolved_bdf="$(spdk_target_bdf "$bdf" || true)"
  [[ "$resolved_bdf" == "$bdf" ]] || { echo "could not confirm SPDK owns target BDF $bdf"; sudo "$SPDK_ROOT/scripts/setup.sh" status || true; exit 42; }
  cd "$SPDK_ROOT"
  sudo env LD_LIBRARY_PATH="$(nofdb_spdk_ld_library_path "$SPDK_ROOT")" ./build/examples/nvmf -m "${NOFDB_EVAL_NVMF_TGT_CPU_MASK:-0x1}" -r /var/tmp/spdk.sock > "$pair_dir/target/nvmf_tgt.log" 2>&1 &
  sleep 5
  sudo ./scripts/rpc.py nvmf_create_transport -t "$transport" -u 8192 -i 131072 -c 8192 -q 16384
  nvme_ctlr="$(sudo ./scripts/rpc.py bdev_nvme_attach_controller -b NVMe1 -t PCIe -a "$bdf" 2>&1 | tail -n 1)"
  echo "nvme_ctlr=$nvme_ctlr"
  sudo ./scripts/rpc.py nvmf_create_subsystem "$nqn" -a -s SPDK00000000000001 -d SPDK_Controller1
  sudo ./scripts/rpc.py nvmf_subsystem_add_ns "$nqn" "$nvme_ctlr"
  sudo ./scripts/rpc.py nvmf_subsystem_add_listener "$nqn" -t "$transport" -a "$target_ip" -s "$PORT"
  sudo ./scripts/rpc.py nvmf_get_subsystems
}

setup_spdk_client() {
  [[ -e "$SPDK_ROOT/build/fio/spdk_nvme" ]] || { echo "missing SPDK fio engine: $SPDK_ROOT/build/fio/spdk_nvme"; exit 50; }
  sudo sysctl -w vm.nr_hugepages=16384
}

write_meta
case "$protocol:$ROLE" in
  iscsi_tcp:target) setup_iscsi_target 0 ;;
  iscsi_tcp:client) setup_iscsi_client tcp ;;
  iscsi_rdma:target) setup_iscsi_target 1 ;;
  iscsi_rdma:client) setup_iscsi_client iser ;;
  nof_tcp:target) setup_nof_target tcp ;;
  nof_tcp:client) setup_nof_client tcp ;;
  nof_rdma:target) setup_nof_target rdma ;;
  nof_rdma:client) setup_nof_client rdma ;;
  spdk_nof_tcp:target) setup_spdk_target TCP ;;
  spdk_nof_tcp:client) setup_spdk_client ;;
  spdk_nof_rdma:target) setup_spdk_target RDMA ;;
  spdk_nof_rdma:client) setup_spdk_client ;;
  *) echo "unsupported role/protocol: $ROLE $protocol"; exit 99 ;;
esac

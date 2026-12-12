#!/usr/bin/env bash

set -euo pipefail

nofdb_eval_load_block_modules() {
  sudo modprobe nvme || true
  sudo modprobe nvme_tcp || true
  sudo modprobe nvme_rdma || true
  sudo modprobe nvmet || true
  sudo modprobe nvmet_tcp || true
  sudo modprobe nvmet_rdma || true
  sudo modprobe target_core_mod || true
  sudo modprobe iscsi_target_mod || true
  sudo modprobe ib_isert || true
}

nofdb_eval_cleanup_iscsi_target() {
  local iqn="$1"
  local backstore="$2"

  sudo targetcli /iscsi delete "$iqn" >/dev/null 2>&1 || true
  sudo targetcli /backstores/block delete "$backstore" >/dev/null 2>&1 || true
}

nofdb_eval_cleanup_iscsi_client() {
  local iqn="$1"
  local target_ip="$2"
  local port="$3"
  local client_link="${4:-}"

  sudo iscsiadm -m node -T "$iqn" -p "${target_ip}:${port}" --logout >/dev/null 2>&1 || true
  sudo iscsiadm -m node -T "$iqn" -p "${target_ip}:${port}" -o delete >/dev/null 2>&1 || true
  if [[ -n "$client_link" ]]; then
    sudo rm -f "$client_link"
  fi
}

nofdb_eval_cleanup_nvmet() {
  local nqn_base="$1"
  local port="$2"
  local trtype="${3:-}"

  local port_dir="/sys/kernel/config/nvmet/ports/$port"
  if [[ -d "$port_dir/subsystems" ]]; then
    sudo find "$port_dir/subsystems" -maxdepth 1 -type l -delete 2>/dev/null || true
  fi

  local subsys
  for subsys in /sys/kernel/config/nvmet/subsystems/"${nqn_base}":*; do
    [[ -d "$subsys" ]] || continue
    if [[ -d "$subsys/namespaces/1" ]]; then
      echo 0 | sudo tee "$subsys/namespaces/1/enable" >/dev/null 2>&1 || true
      sudo rmdir "$subsys/namespaces/1" >/dev/null 2>&1 || true
    fi
    sudo rmdir "$subsys" >/dev/null 2>&1 || true
  done

  sudo rmdir "$port_dir" >/dev/null 2>&1 || true
  if [[ -n "$trtype" ]]; then
    sudo modprobe "nvmet_${trtype}" || true
  fi
}

nofdb_eval_cleanup_nvme_client() {
  local nqn="${1:-}"
  local client_link="${2:-}"

  if [[ -n "$nqn" ]]; then
    sudo nvme disconnect -n "$nqn" >/dev/null 2>&1 || true
  fi
  sudo timeout 15 nvme disconnect-all >/dev/null 2>&1 || true
  if [[ -n "$client_link" ]]; then
    sudo rm -f "$client_link"
  fi
}

nofdb_eval_cleanup_spdk_target() {
  local spdk_root="$1"
  local bdf="${2:-}"

  if [[ -x "$spdk_root/scripts/rpc.py" ]]; then
    sudo "$spdk_root/scripts/rpc.py" spdk_kill_instance SIGINT >/dev/null 2>&1 || true
  fi
  sudo pkill -f '/build/examples/nvmf' >/dev/null 2>&1 || true
  if [[ -n "$bdf" ]]; then
    (cd "$spdk_root" && sudo env PCI_ALLOWED="$bdf" DEV_TYPE=NVME ./scripts/setup.sh reset) >/dev/null 2>&1 || true
  fi
}

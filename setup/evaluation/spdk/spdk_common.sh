#!/usr/bin/env bash

nofdb_spdk_repo_root() {
  local base_dir="${NOFDB_EVAL_SETUP_BASE:-/users/cooliang/setups}"
  printf '%s\n' "${NOFDB_EVAL_REMOTE_REPO:-${NOFDB_REPO_ROOT:-${base_dir}/NoFDB}}"
}

nofdb_spdk_root() {
  local repo
  repo="$(nofdb_spdk_repo_root)"
  printf '%s\n' "${NOFDB_EVAL_SPDK_ROOT:-${NOFDB_SPDK_ROOT:-${repo}/deps/spdk-nofdb}}"
}

nofdb_spdk_validate_bdf() {
  [[ "$1" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]]
}

nofdb_spdk_target_bdf_override() {
  printf '%s\n' "${NOFDB_EVAL_SPDK_TARGET_BDF:-${NOFDB_SPDK_TARGET_BDF:-}}"
}

nofdb_spdk_target_device() {
  local target_device="${1:-${NOFDB_EVAL_SPDK_TARGET_DEVICE:-${NOFDB_EVAL_PREWRITE_DEVICE:-/dev/nvme1n1}}}"
  if [[ "$target_device" != /dev/* ]]; then
    target_device="/dev/$target_device"
  fi
  printf '%s\n' "$target_device"
}

nofdb_spdk_target_namespace() {
  basename "$(nofdb_spdk_target_device "${1:-}")"
}

nofdb_spdk_resolve_target_bdf() {
  local target_device="$1"
  target_device="$(nofdb_spdk_target_device "$target_device")"
  local override_bdf
  override_bdf="$(nofdb_spdk_target_bdf_override)"
  if [[ -n "$override_bdf" ]]; then
    nofdb_spdk_validate_bdf "$override_bdf" || {
      echo "invalid SPDK target BDF override: $override_bdf" >&2
      return 1
    }
    printf '%s\n' "$override_bdf"
    return 0
  fi

  local block ns_path ctrl_path ctrl bdf path base
  bdf=""
  block="$(basename "$(readlink -f "$target_device")")"
  [[ -e "/sys/class/block/$block/device" ]] || {
    echo "cannot find sysfs device for $target_device" >&2
    return 1
  }

  ns_path="$(readlink -f "/sys/class/block/$block/device")"
  ctrl_path="$(readlink -f "/sys/class/block/$block/device/..")"
  ctrl="$(basename "$ctrl_path")"

  if [[ -r "/sys/class/nvme/$ctrl/address" ]]; then
    bdf="$(< "/sys/class/nvme/$ctrl/address")"
  elif [[ -r "$ctrl_path/address" ]]; then
    bdf="$(< "$ctrl_path/address")"
  else
    path="$ns_path"
    while [[ "$path" == /sys/* && "$path" != "/sys" ]]; do
      base="$(basename "$path")"
      if nofdb_spdk_validate_bdf "$base"; then
        bdf="$base"
        break
      fi
      if [[ -r "$path/address" ]]; then
        bdf="$(< "$path/address")"
        if nofdb_spdk_validate_bdf "$bdf"; then
          break
        fi
      fi
      path="$(dirname "$path")"
    done
  fi

  nofdb_spdk_validate_bdf "$bdf" || {
    echo "cannot resolve valid PCI BDF for $target_device via $ns_path" >&2
    return 1
  }
  printf '%s\n' "$bdf"
}

nofdb_spdk_guard_target_device() {
  local target_device="$1"
  [[ "$target_device" == /dev/nvme*n1 ]] || {
    echo "target_device must be a whole NVMe namespace: $target_device" >&2
    return 10
  }
  [[ -b "$target_device" ]] || {
    echo "target_device is not a block device: $target_device" >&2
    return 11
  }
  if lsblk -nrpo MOUNTPOINT "$target_device" | awk 'NF {bad=1} END {exit bad?0:1}'; then
    echo "target_device or one of its children is mounted: $target_device" >&2
    lsblk "$target_device" >&2
    return 12
  fi

  local root_src
  root_src="$(findmnt -n -o SOURCE / || true)"
  if [[ "$root_src" == "$target_device"* ]]; then
    echo "refusing to use root device: $target_device root=$root_src" >&2
    return 13
  fi
}

nofdb_spdk_kill_target() {
  local spdk_root="$1"
  if [[ -x "$spdk_root/scripts/rpc.py" ]]; then
    sudo "$spdk_root/scripts/rpc.py" spdk_kill_instance SIGINT >/dev/null 2>&1 || true
  fi
  sudo pkill -f '/build/examples/nvmf' >/dev/null 2>&1 || true
}

nofdb_spdk_reset_device() {
  local spdk_root="$1"
  local bdf="$2"
  nofdb_spdk_validate_bdf "$bdf" || {
    echo "refusing SPDK reset with invalid BDF: $bdf" >&2
    return 1
  }
  cd "$spdk_root"
  sudo env PCI_ALLOWED="$bdf" DEV_TYPE=NVME ./scripts/setup.sh reset
}

nofdb_spdk_setup_device() {
  local spdk_root="$1"
  local bdf="$2"
  local hugepages="${3:-${NOFDB_EVAL_SPDK_HUGEPAGES:-16384}}"
  nofdb_spdk_validate_bdf "$bdf" || {
    echo "refusing SPDK setup with invalid BDF: $bdf" >&2
    return 1
  }
  cd "$spdk_root"
  sudo sysctl -w "vm.nr_hugepages=$hugepages"
  sudo env PCI_ALLOWED="$bdf" DEV_TYPE=NVME ./scripts/setup.sh
}

nofdb_spdk_confirm_bound() {
  local spdk_root="$1"
  local expected_bdf="$2"
  nofdb_spdk_validate_bdf "$expected_bdf" || {
    echo "invalid expected SPDK BDF: $expected_bdf" >&2
    return 1
  }
  cd "$spdk_root"
  sudo ./scripts/setup.sh status 2>/dev/null | awk -v expected_bdf="$expected_bdf" \
    '$1 ~ /^NVMe/ && $2 == expected_bdf && ($6 == "vfio-pci" || $6 == "uio_pci_generic") {print $2; found=1} END {exit found?0:1}'
}

nofdb_spdk_ld_library_path() {
  local spdk_root="$1"
  local current="${2:-${LD_LIBRARY_PATH:-}}"
  local path="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:${spdk_root}/isa-l/.libs:${spdk_root}/isa-l-crypto/.libs:/usr/local/lib"
  if [[ -n "$current" ]]; then
    path="${path}:${current}"
  fi
  printf '%s\n' "$path"
}

nofdb_spdk_require_root() {
  local spdk_root="${1:-$(nofdb_spdk_root)}"
  [[ -d "$spdk_root" ]] || {
    echo "missing NoFDB SPDK submodule: $spdk_root" >&2
    return 2
  }
  [[ -x "$spdk_root/scripts/setup.sh" ]] || {
    echo "missing SPDK setup helper: $spdk_root/scripts/setup.sh" >&2
    return 3
  }
}

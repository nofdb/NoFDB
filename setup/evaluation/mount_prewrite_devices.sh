#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  setup/evaluation/mount_prewrite_devices.sh --config <config> [--dry-run]

Formats the configured prewritten devices with ext4 and mounts them at
NOFDB_EVAL_PREWRITE_MOUNT_ROOT. This is for filesystem-backed experiments such
as bRPC+RocksDB. Raw block-device experiments should not mount the prewritten
device.

Real execution requires:
  NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME
EOF
}

config=""
dry_run=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      config="${2:-}"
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

# shellcheck source=/dev/null
source "$config"

[[ -n "${NOFDB_EVAL_USER:-}" ]] || { echo "NOFDB_EVAL_USER is required" >&2; exit 2; }
[[ -n "${NOFDB_EVAL_PREWRITE_MOUNT_ROOT:-}" ]] || { echo "NOFDB_EVAL_PREWRITE_MOUNT_ROOT is required" >&2; exit 2; }
declare -p NOFDB_EVAL_PREWRITE_TARGETS >/dev/null 2>&1 || {
  echo "NOFDB_EVAL_PREWRITE_TARGETS is required" >&2
  exit 2
}
confirm="${NOFDB_EVAL_CONFIRM_PREWRITE:-}"

if [[ "$dry_run" -eq 0 && "$confirm" != "YES_FORMAT_AND_ZERO_NVME" ]]; then
  echo "refusing destructive mkfs/mount without NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME" >&2
  exit 3
fi

ssh_opts=(-o BatchMode=yes -o StrictHostKeyChecking=accept-new)
if [[ -n "${NOFDB_EVAL_SSH_OPTS:-}" ]]; then
  # shellcheck disable=SC2206
  ssh_opts=(${NOFDB_EVAL_SSH_OPTS})
fi

q() {
  printf '%q' "$1"
}

ssh_bash() {
  local host="$1"
  shift
  local command="$*"
  ssh "${ssh_opts[@]}" "${NOFDB_EVAL_USER}@${host}" "bash -lc $(q "$command")"
}

remote_script() {
  cat <<'EOF'
set -euo pipefail

label="$1"
device="$2"
mount_root="$3"
dry_run="$4"
expected_data_bdf="$5"
expected_system_bdf="$6"

resolve_bdf() {
  local dev="$1"
  local block path cur base
  block="$(basename "$(readlink -f "$dev")")"
  path="$(readlink -f "/sys/class/block/${block}/device")"
  cur="$path"
  while [[ "$cur" != "/" && "$cur" != "." ]]; do
    base="$(basename "$cur")"
    if [[ "$base" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]]; then
      printf '%s\n' "$base"
      return 0
    fi
    cur="$(dirname "$cur")"
  done
  return 1
}

resolve_device_by_bdf() {
  local expected_bdf="$1"
  local link block

  for link in /dev/disk/by-path/pci-"${expected_bdf}"-nvme-*; do
    [[ -e "$link" ]] || continue
    block="$(readlink -f "$link")"
    if [[ -b "$block" ]]; then
      printf '%s\n' "$block"
      return 0
    fi
  done

  for block in /sys/bus/pci/devices/"${expected_bdf}"/nvme/nvme*/nvme*n*; do
    [[ -e "$block" ]] || continue
    block="/dev/$(basename "$block")"
    if [[ -b "$block" ]]; then
      printf '%s\n' "$block"
      return 0
    fi
  done

  return 1
}

source_uses_device() {
  local source="$1"
  local dev="$2"
  [[ "$source" == "$dev"* ]]
}

mount_owner_spec() {
  local owner_user owner_group
  owner_user="${USER:-$(id -un)}"
  owner_group="$(id -gn "$owner_user" 2>/dev/null || id -gn 2>/dev/null || true)"
  if [[ -n "$owner_group" ]]; then
    printf '%s:%s\n' "$owner_user" "$owner_group"
  else
    printf '%s\n' "$owner_user"
  fi
}

fix_mount_owner() {
  sudo chown "$(mount_owner_spec)" "$mount_root"
}

requested_device="$device"
if [[ ! -b "$device" && -n "$expected_data_bdf" ]]; then
  resolved_device="$(resolve_device_by_bdf "$expected_data_bdf" || true)"
  if [[ -n "$resolved_device" ]]; then
    device="$resolved_device"
  fi
fi

if [[ ! "$device" =~ ^/dev/nvme[0-9]+n[0-9]+$ ]]; then
  echo "ERROR: device must be a whole NVMe namespace: $device" >&2
  exit 10
fi
if [[ ! -b "$device" ]]; then
  echo "ERROR: not a block device: $device" >&2
  exit 11
fi
actual_bdf="$(resolve_bdf "$device")" || {
  echo "ERROR: cannot resolve PCI BDF for $device" >&2
  exit 12
}

if [[ -n "$expected_data_bdf" && "$actual_bdf" != "$expected_data_bdf" ]]; then
  echo "ERROR: target BDF does not match configured data BDF: device=$device actual=$actual_bdf expected=$expected_data_bdf" >&2
  exit 13
fi
if [[ -n "$expected_system_bdf" && "$actual_bdf" == "$expected_system_bdf" ]]; then
  echo "ERROR: target BDF matches configured system BDF: device=$device bdf=$actual_bdf" >&2
  exit 14
fi

for active_path in / /users /users/cooliang /users/cooliang/setups; do
  active_src="$(findmnt -n -T "$active_path" -o SOURCE 2>/dev/null || true)"
  if source_uses_device "$active_src" "$device"; then
    echo "ERROR: refusing active system/user device: device=$device path=$active_path source=$active_src" >&2
    exit 15
  fi
done

while read -r swap_src; do
  [[ -n "$swap_src" ]] || continue
  if source_uses_device "$swap_src" "$device"; then
    echo "ERROR: refusing active swap device: device=$device swap=$swap_src" >&2
    exit 16
  fi
done < <(swapon --show --noheadings --output NAME || true)

child_mounts="$(lsblk -nrpo MOUNTPOINT "$device" 2>/dev/null | awk 'NF {print}')"
if [[ -n "$child_mounts" ]]; then
  while read -r mounted_at; do
    [[ -n "$mounted_at" ]] || continue
    if [[ "$mounted_at" != "$mount_root" ]]; then
      echo "ERROR: device has unexpected mounted child: $mounted_at" >&2
      exit 17
    fi
  done <<< "$child_mounts"
fi

existing_mount="$(findmnt -n -o TARGET "$device" 2>/dev/null || true)"
if [[ -n "$existing_mount" && "$existing_mount" != "$mount_root" ]]; then
  echo "ERROR: device is mounted somewhere else: $existing_mount" >&2
  exit 18
fi

echo "label=${label}"
echo "requested_device=${requested_device}"
echo "device=${device}"
echo "actual_bdf=${actual_bdf}"
echo "expected_data_bdf=${expected_data_bdf}"
echo "expected_system_bdf=${expected_system_bdf}"
echo "mount_root=${mount_root}"
echo "dry_run=${dry_run}"

if [[ "$dry_run" == "1" ]]; then
  echo "DRY-RUN: sudo mkfs.ext4 -F $device"
  echo "DRY-RUN: sudo mkdir -p $mount_root"
  echo "DRY-RUN: sudo mount $device $mount_root"
  echo "DRY-RUN: sudo chown $(mount_owner_spec) $mount_root"
  exit 0
fi

if [[ "$existing_mount" == "$mount_root" ]]; then
  fix_mount_owner
  df -h "$mount_root"
  exit 0
fi

sudo mkfs.ext4 -F "$device"
sudo mkdir -p "$mount_root"
sudo mount "$device" "$mount_root"
fix_mount_owner
df -h "$mount_root"
EOF
}

run_target() {
  local entry="$1"
  local label host device idx expected_data_bdf expected_system_bdf
  IFS='|' read -r label host device <<< "$entry"
  if [[ -z "$label" || -z "$host" || -z "$device" ]]; then
    echo "invalid prewrite target: $entry" >&2
    return 2
  fi
  expected_data_bdf="${NOFDB_EVAL_DATA_SSD_BDF:-${NOFDB_EVAL_TARGET_SSD_BDF:-}}"
  expected_system_bdf="${NOFDB_EVAL_SYSTEM_SSD_BDF:-}"
  if [[ "$label" =~ ^node([0-9]+)$ ]]; then
    idx="${BASH_REMATCH[1]}"
    if declare -p NOFDB_EVAL_NODE_DATA_BDFS >/dev/null 2>&1; then
      expected_data_bdf="${NOFDB_EVAL_NODE_DATA_BDFS[$idx]:-$expected_data_bdf}"
    fi
    if declare -p NOFDB_EVAL_NODE_SYSTEM_BDFS >/dev/null 2>&1; then
      expected_system_bdf="${NOFDB_EVAL_NODE_SYSTEM_BDFS[$idx]:-$expected_system_bdf}"
    fi
  fi

  echo "[mount-prewrite] $label $host $device data_bdf=${expected_data_bdf} system_bdf=${expected_system_bdf} -> $NOFDB_EVAL_PREWRITE_MOUNT_ROOT"
  local script
  script="$(remote_script)"
  ssh_bash "$host" "cat > /tmp/nofdb_mount_prewrite_device.sh <<'EOF'
${script}
EOF
bash /tmp/nofdb_mount_prewrite_device.sh $(q "$label") $(q "$device") $(q "$NOFDB_EVAL_PREWRITE_MOUNT_ROOT") $(q "$dry_run") $(q "$expected_data_bdf") $(q "$expected_system_bdf")"
}

pids=()
for entry in "${NOFDB_EVAL_PREWRITE_TARGETS[@]}"; do
  run_target "$entry" &
  pids+=("$!")
done

rc=0
for pid in "${pids[@]}"; do
  if ! wait "$pid"; then
    rc=1
  fi
done

exit "$rc"

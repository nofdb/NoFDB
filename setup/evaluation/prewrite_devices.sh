#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  setup/evaluation/prewrite_devices.sh --config <config> --round-id <id> [--dry-run] [--force]

Required config:
  NOFDB_EVAL_USER
  NOFDB_EVAL_OUTPUT_ROOT
  NOFDB_EVAL_PREWRITE_TARGETS=(label|host|/dev/nvmeXnY ...)

Safety:
  Real execution requires:
    NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME

The script runs all target devices in parallel. It refuses mounted devices,
partition devices, non-NVMe namespaces, and root devices.

Optional safety cleanup:
  NOFDB_EVAL_PREWRITE_CLEAN_KNOWN_MOUNTS=1
    Unmounts stale experiment mounts on the target data device before
    formatting. Only /mnt/data, /mnt/sst/*, and NOFDB_EVAL_PREWRITE_MOUNT_ROOT
    are considered safe.
EOF
}

config=""
round_id=""
dry_run=0
force=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      config="${2:-}"
      shift 2
      ;;
    --round-id)
      round_id="${2:-}"
      shift 2
      ;;
    --dry-run)
      dry_run=1
      shift
      ;;
    --force)
      force=1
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
[[ -n "$round_id" ]] || { echo "--round-id is required" >&2; exit 2; }

# shellcheck source=/dev/null
source "$config"

[[ -n "${NOFDB_EVAL_USER:-}" ]] || { echo "NOFDB_EVAL_USER is required" >&2; exit 2; }
[[ -n "${NOFDB_EVAL_OUTPUT_ROOT:-}" ]] || { echo "NOFDB_EVAL_OUTPUT_ROOT is required" >&2; exit 2; }
declare -p NOFDB_EVAL_PREWRITE_TARGETS >/dev/null 2>&1 || {
  echo "NOFDB_EVAL_PREWRITE_TARGETS is required" >&2
  exit 2
}

marker_root="${NOFDB_EVAL_PREWRITE_MARKER_ROOT:-${NOFDB_EVAL_OUTPUT_ROOT}/prewrite}"
remote_round_dir="${marker_root}/${round_id}"
success_marker="${remote_round_dir}/_SUCCESS"
confirm="${NOFDB_EVAL_CONFIRM_PREWRITE:-}"

if [[ "$dry_run" -eq 0 && "$confirm" != "YES_FORMAT_AND_ZERO_NVME" ]]; then
  echo "refusing destructive prewrite without NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME" >&2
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

check_round_marker() {
  local entry label host device
  local checked=0
  for entry in "${NOFDB_EVAL_PREWRITE_TARGETS[@]}"; do
    IFS='|' read -r label host device <<< "$entry"
    [[ -n "$host" ]] || continue
    checked=$((checked + 1))
    ssh_bash "$host" "test -f $(q "$success_marker")" || return 1
  done
  [[ "$checked" -gt 0 ]]
}

if [[ "$force" -eq 0 && "${NOFDB_EVAL_PREWRITE_ONCE_PER_ROUND:-1}" == "1" ]]; then
  if check_round_marker; then
    echo "prewrite round already completed: $round_id"
    echo "use --force to run it again"
    exit 0
  fi
fi

remote_script() {
  cat <<'EOF'
set -euo pipefail

label="$1"
device="$2"
round_dir="$3"
dry_run="$4"
expected_data_bdf="$5"
expected_system_bdf="$6"
clean_known_mounts="$7"
prewrite_mount_root="$8"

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

bind_data_bdf_to_nvme_if_needed() {
  local expected_bdf="$1"
  local system_bdf="$2"
  local pci_path="/sys/bus/pci/devices/${expected_bdf}"
  local driver_path driver class
  local resolved_device

  [[ -n "$expected_bdf" ]] || return 1
  if [[ -n "$system_bdf" && "$expected_bdf" == "$system_bdf" ]]; then
    echo "ERROR: refusing to bind configured system BDF as data device: $expected_bdf" >&2
    return 2
  fi
  [[ -d "$pci_path" ]] || return 1

  resolved_device="$(resolve_device_by_bdf "$expected_bdf" || true)"
  if [[ -n "$resolved_device" ]]; then
    printf '%s\n' "$resolved_device"
    return 0
  fi

  class="$(cat "${pci_path}/class" 2>/dev/null || true)"
  if [[ "$class" != "0x010802" ]]; then
    echo "ERROR: configured data BDF is not an NVMe controller: bdf=$expected_bdf class=$class" >&2
    return 3
  fi

  driver_path="$(readlink -f "${pci_path}/driver" 2>/dev/null || true)"
  driver="$(basename "$driver_path" 2>/dev/null || true)"
  echo "data_bdf_driver=${driver:-none}" >&2

  if [[ "$driver" == "vfio-pci" || "$driver" == "uio_pci_generic" || "$driver" == "igb_uio" ]]; then
    echo "rebinding data BDF to kernel nvme driver: $expected_bdf" >&2
    sudo modprobe nvme
    sudo sh -c "printf '%s' '${expected_bdf}' > '${driver_path}/unbind'"
    sudo sh -c "printf '%s' nvme > '${pci_path}/driver_override'"
    sudo sh -c "printf '%s' '${expected_bdf}' > /sys/bus/pci/drivers_probe"
    sudo sh -c "printf '%s' '' > '${pci_path}/driver_override'" || true
    udevadm settle >/dev/null 2>&1 || true
    sleep 1
  fi

  resolved_device="$(resolve_device_by_bdf "$expected_bdf" || true)"
  if [[ -n "$resolved_device" ]]; then
    printf '%s\n' "$resolved_device"
    return 0
  fi

  return 1
}

stop_stale_storage_stack_for_prewrite() {
  local pattern signal

  [[ "$dry_run" == "0" ]] || return 0

  echo "stopping stale NoFDB/SPDK storage processes before destructive prewrite"
  for signal in INT TERM KILL; do
    for pattern in \
      '/nofdb_full_server' \
      '/build/bin/spdk_tgt' \
      '/build/examples/nvmf'
    do
      kill_stale_storage_matches "$signal" "$pattern"
    done
    case "$signal" in
      INT) sleep 2 ;;
      TERM) sleep 1 ;;
      KILL) sleep 1 ;;
    esac
  done
}

current_process_lineage() {
  local pid ppid
  pid="$$"
  while [[ -n "$pid" && "$pid" != "0" ]]; do
    printf '%s\n' "$pid"
    ppid="$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d '[:space:]' || true)"
    [[ -n "$ppid" && "$ppid" != "$pid" ]] || break
    pid="$ppid"
  done
}

kill_stale_storage_matches() {
  local signal="$1"
  local pattern="$2"
  local self_pids pid
  local -a target_pids=()
  self_pids=" $(current_process_lineage | tr '\n' ' ') "

  while read -r pid; do
    [[ -n "$pid" ]] || continue
    if [[ "$self_pids" == *" $pid "* ]]; then
      continue
    fi
    target_pids+=("$pid")
  done < <(
    ps -eo pid=,args= |
      awk -v pat="$pattern" \
        'index($0, pat) > 0 && index($0, "awk -v pat=") == 0 { print $1 }'
  )

  for pid in "${target_pids[@]}"; do
    sudo kill "-$signal" "$pid" >/dev/null 2>&1 || true
  done
}

source_uses_device() {
  local source="$1"
  local dev="$2"
  [[ "$source" == "$dev"* ]]
}

mountpoint_is_safe_to_clean() {
  local mountpoint="$1"

  case "$mountpoint" in
    /mnt/data|/mnt/data/*|/mnt/sst|/mnt/sst/*)
      return 0
      ;;
  esac
  if [[ -n "$prewrite_mount_root" ]]; then
    case "$mountpoint" in
      "$prewrite_mount_root"|"$prewrite_mount_root"/*)
        return 0
        ;;
    esac
  fi
  return 1
}

clean_stale_mounts_for_device() {
  local dev="$1"
  local mounted=0 mountpoints mountpoint

  mountpoints="$(lsblk -nrpo MOUNTPOINT "$dev" | awk 'NF' | sort -r || true)"
  [[ -n "$mountpoints" ]] || return 0
  mounted=1

  if [[ "$clean_known_mounts" != "1" ]]; then
    return "$mounted"
  fi

  while IFS= read -r mountpoint; do
    [[ -n "$mountpoint" ]] || continue
    if ! mountpoint_is_safe_to_clean "$mountpoint"; then
      echo "ERROR: mounted path is not in the safe cleanup set: device=$dev mount=$mountpoint" >&2
      return 2
    fi
  done <<< "$mountpoints"

  while IFS= read -r mountpoint; do
    [[ -n "$mountpoint" ]] || continue
    echo "unmounting stale experiment mount: $mountpoint"
    sudo umount "$mountpoint" >/dev/null 2>&1 || sudo umount -l "$mountpoint" >/dev/null 2>&1 || {
      echo "ERROR: failed to unmount stale experiment mount: $mountpoint" >&2
      return 3
    }
  done <<< "$mountpoints"

  return 0
}

nvme_format_supports_force() {
  nvme format --help 2>&1 | grep -q -- '--force'
}

run_nvme_format() {
  local dev="$1"
  local rc output
  local -a cmd
  if nvme_format_supports_force; then
    cmd=(sudo nvme format -s 1 -f "$dev")
  else
    cmd=(sudo nvme format -s 1 "$dev")
  fi

  set +e
  output="$("${cmd[@]}" 2>&1)"
  rc=$?
  set -e
  printf '%s\n' "$output"
  if [[ "$rc" -eq 0 ]]; then
    return 0
  fi
  if [[ "$output" == *"Success formatting namespace"* && "$output" == *"failed to re-read partition table"* ]]; then
    echo "nvme format succeeded but partition-table re-read failed; continuing after udev settle"
    sudo partprobe "$dev" >/dev/null 2>&1 || true
    udevadm settle >/dev/null 2>&1 || true
    return 0
  fi
  return "$rc"
}

zero_until_full() {
  local dev="$1"
  local dd_status_path="$2"
  local rc

  : > "$dd_status_path"
  set +e
  sudo dd if=/dev/zero of="$dev" bs=1M oflag=direct status=progress \
    2> >(tee "$dd_status_path" >&2)
  rc=$?
  set -e

  if [[ "$rc" -eq 0 ]]; then
    return 0
  fi
  if grep -q "No space left on device" "$dd_status_path"; then
    echo "dd reached end of device; treating ENOSPC as a completed full-disk write"
    return 0
  fi

  echo "ERROR: dd failed before reaching end of device: rc=$rc" >&2
  return "$rc"
}

print_nvme_format_command() {
  local dev="$1"
  if nvme_format_supports_force; then
    echo "sudo nvme format -s 1 -f $dev"
  else
    echo "sudo nvme format -s 1 $dev"
  fi
}

log_dir="${round_dir}/${label}"
log_path="${log_dir}/prewrite.log"
mkdir -p "$log_dir"

{
  date -Is
  echo "label=${label}"
  echo "requested_device=${device}"
  echo "host=$(hostname -f 2>/dev/null || hostname)"
  echo "dry_run=${dry_run}"
  echo "expected_data_bdf=${expected_data_bdf}"
  echo "expected_system_bdf=${expected_system_bdf}"
  echo "clean_known_mounts=${clean_known_mounts}"
  echo "prewrite_mount_root=${prewrite_mount_root}"

  if [[ "$dry_run" != "1" ]]; then
    stop_stale_storage_stack_for_prewrite
  fi

  if [[ ! -b "$device" && -n "$expected_data_bdf" ]]; then
    if [[ "$dry_run" == "1" ]]; then
      resolved_device="$(resolve_device_by_bdf "$expected_data_bdf" || true)"
    else
      resolved_device="$(bind_data_bdf_to_nvme_if_needed "$expected_data_bdf" "$expected_system_bdf" || true)"
    fi
    if [[ -n "$resolved_device" ]]; then
      echo "resolved_device=${resolved_device}"
      device="$resolved_device"
    fi
  fi

  echo "device=${device}"
  lsblk "$device" || true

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
  echo "actual_bdf=${actual_bdf}"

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

  clean_stale_mounts_for_device "$device" || {
    echo "ERROR: device or child partition is mounted: $device" >&2
    lsblk "$device" >&2
    exit 17
  }
  if lsblk -nrpo MOUNTPOINT "$device" | awk 'NF {found=1} END {exit found ? 0 : 1}'; then
    echo "ERROR: device or child partition is still mounted after cleanup: $device" >&2
    lsblk "$device" >&2
    exit 18
  fi

  if [[ "$dry_run" == "1" ]]; then
    echo "DRY-RUN: $(print_nvme_format_command "$device")"
    echo "DRY-RUN: sudo dd if=/dev/zero of=$device bs=1M oflag=direct status=progress"
    exit 0
  fi

  run_nvme_format "$device"
  zero_until_full "$device" "${log_dir}/dd.status"
  sudo blockdev --flushbufs "$device" || true
  date -Is
  echo "prewrite complete"
} 2>&1 | tee "$log_path"
EOF
}

run_target() {
  local entry="$1"
  local label host device idx expected_data_bdf expected_system_bdf clean_known_mounts prewrite_mount_root
  IFS='|' read -r label host device <<< "$entry"
  if [[ -z "$label" || -z "$host" || -z "$device" ]]; then
    echo "invalid prewrite target: $entry" >&2
    return 2
  fi
  clean_known_mounts="${NOFDB_EVAL_PREWRITE_CLEAN_KNOWN_MOUNTS:-0}"
  prewrite_mount_root="${NOFDB_EVAL_PREWRITE_MOUNT_ROOT:-}"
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

  echo "[prewrite] $label $host $device data_bdf=${expected_data_bdf} system_bdf=${expected_system_bdf}"
  local script
  script="$(remote_script)"
  ssh_bash "$host" "cat > /tmp/nofdb_prewrite_device.sh <<'EOF'
${script}
EOF
bash /tmp/nofdb_prewrite_device.sh $(q "$label") $(q "$device") $(q "$remote_round_dir") $(q "$dry_run") $(q "$expected_data_bdf") $(q "$expected_system_bdf") $(q "$clean_known_mounts") $(q "$prewrite_mount_root")"
}

verify_target_complete() {
  local entry="$1"
  local label host device
  IFS='|' read -r label host device <<< "$entry"
  if [[ -z "$label" || -z "$host" ]]; then
    echo "invalid prewrite target: $entry" >&2
    return 2
  fi
  ssh_bash "$host" "
set -euo pipefail
log_path=$(q "$remote_round_dir/$label/prewrite.log")
[[ -s \"\$log_path\" ]] || { echo \"missing prewrite log: \$log_path\" >&2; exit 20; }
grep -qx 'prewrite complete' \"\$log_path\" || {
  echo \"prewrite log does not contain completion marker: \$log_path\" >&2
  tail -n 80 \"\$log_path\" >&2 || true
  exit 21
}
"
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

if [[ "$rc" -ne 0 ]]; then
  echo "one or more prewrite targets failed" >&2
  exit 4
fi

if [[ "$dry_run" -eq 0 ]]; then
  for entry in "${NOFDB_EVAL_PREWRITE_TARGETS[@]}"; do
    verify_target_complete "$entry" || rc=1
  done

  if [[ "$rc" -ne 0 ]]; then
    echo "one or more prewrite targets did not produce completion evidence" >&2
    exit 5
  fi
fi

if [[ "$dry_run" -eq 0 ]]; then
  for entry in "${NOFDB_EVAL_PREWRITE_TARGETS[@]}"; do
    IFS='|' read -r _label host _device <<< "$entry"
    ssh_bash "$host" "mkdir -p $(q "$remote_round_dir"); date -Is > $(q "$success_marker")"
  done
fi

echo "prewrite round complete: $round_id"

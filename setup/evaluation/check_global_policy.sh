#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  setup/evaluation/check_global_policy.sh [--config <config>]

Checks the shared CloudLab evaluation policy before production runs.
EOF
}

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
config="$repo_root/setup/evaluation/config.cloudlab"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      config="$2"
      shift 2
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

fail=0

note() {
  printf '[global-policy] %s\n' "$*"
}

error() {
  printf '[global-policy] ERROR: %s\n' "$*" >&2
  fail=1
}

require_var() {
  local name="$1"
  local value
  eval "value=\"\${${name}:-}\""
  [[ -n "$value" ]] || error "missing required variable: $name"
}

require_array() {
  local name="$1"
  if ! declare -p "$name" >/dev/null 2>&1; then
    error "missing required array: $name"
  fi
}

array_count() {
  local name="$1"
  local count=0
  if declare -p "$name" >/dev/null 2>&1; then
    eval "count=\"\${#${name}[@]}\""
  fi
  printf '%s\n' "$count"
}

ip_allowed() {
  local ip="$1"
  local prefix
  for prefix in "${NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES[@]}"; do
    [[ "$ip" == "$prefix"* ]] && return 0
  done
  return 1
}

[[ -f "$config" ]] || {
  echo "config not found: $config" >&2
  exit 2
}

# shellcheck source=/dev/null
source "$config"

require_var NOFDB_EVAL_USER
require_var NOFDB_EVAL_HOME
require_var NOFDB_EVAL_OUTPUT_ROOT
require_var NOFDB_EVAL_REMOTE_REPO
require_var NOFDB_EVAL_INTERNAL_NETWORK_CIDR
require_var NOFDB_EVAL_ENVIRONMENT_DISK_CHECK_ID
require_var NOFDB_EVAL_DATA_DEVICE
require_var NOFDB_EVAL_DATA_SSD_BDF
require_var NOFDB_EVAL_SYSTEM_SSD_BDF
require_var NOFDB_EVAL_PREWRITE_DEVICE
require_var NOFDB_EVAL_PREWRITE_MOUNT_ROOT
require_var NOFDB_EVAL_COMMON_CLEANUP_SH
require_var NOFDB_EVAL_SPDK_ROOT
require_var NOFDB_EVAL_SPDK_COMMON_SH
require_var NOFDB_EVAL_SPDK_TARGET_DEVICE
require_var NOFDB_EVAL_SPDK_TARGET_SELECTOR
require_array NOFDB_EVAL_NODES
require_array NOFDB_EVAL_NODE_INTERNAL_IPS
require_array NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES
require_array NOFDB_EVAL_PERF_NODE_INDICES
require_array NOFDB_EVAL_RESERVED_NODE_INDICES
require_array NOFDB_EVAL_NODE_DATA_DEVICES
require_array NOFDB_EVAL_NODE_DATA_BDFS
require_array NOFDB_EVAL_NODE_SYSTEM_BDFS
require_array NOFDB_EVAL_PREWRITE_TARGETS

node_count="$(array_count NOFDB_EVAL_NODES)"
ip_count="$(array_count NOFDB_EVAL_NODE_INTERNAL_IPS)"
[[ "$node_count" -eq "$ip_count" ]] || error "node/IP count mismatch: nodes=$node_count ips=$ip_count"
perf_count="$(array_count NOFDB_EVAL_PERF_NODE_INDICES)"
[[ "$perf_count" -ge 4 ]] || error "performance node pool must contain at least 4 nodes"
[[ "$perf_count" -le "$node_count" ]] || error "performance node pool exceeds manifest node count: perf=$perf_count nodes=$node_count"
[[ "$(array_count NOFDB_EVAL_NODE_DATA_DEVICES)" -eq "$node_count" ]] || error "data-device map must match manifest node count"
[[ "$(array_count NOFDB_EVAL_NODE_DATA_BDFS)" -eq "$node_count" ]] || error "data-BDF map must match manifest node count"
[[ "$(array_count NOFDB_EVAL_NODE_SYSTEM_BDFS)" -eq "$node_count" ]] || error "system-BDF map must match manifest node count"

seen_perf=" "
for idx in "${NOFDB_EVAL_PERF_NODE_INDICES[@]}"; do
  [[ "$idx" =~ ^[0-9]+$ && "$idx" -lt "$node_count" ]] || {
    error "invalid performance node index: $idx"
    continue
  }
  seen_perf="${seen_perf}${idx} "
done
reserved_count="$(array_count NOFDB_EVAL_RESERVED_NODE_INDICES)"
if [[ "$reserved_count" -gt 0 ]]; then
  for idx in "${NOFDB_EVAL_RESERVED_NODE_INDICES[@]}"; do
    if [[ "$seen_perf" == *" ${idx} "* ]]; then
      error "node index appears in both performance and reserved pools: $idx"
    fi
  done
fi

for ip in "${NOFDB_EVAL_NODE_INTERNAL_IPS[@]}"; do
  ip_allowed "$ip" || error "node internal IP is outside allowed prefixes: $ip"
done
for ip in "${NOFDB_EVAL_SERVER_IPS[@]:-}"; do
  ip_allowed "$ip" || error "server IP is outside allowed prefixes: $ip"
done

if [[ "$NOFDB_EVAL_DATA_DEVICE" != "per-node" ]]; then
  [[ "$NOFDB_EVAL_DATA_DEVICE" =~ ^/dev/nvme[0-9]+n[0-9]+$ ]] ||
    error "approved data device must be a whole NVMe namespace or per-node: $NOFDB_EVAL_DATA_DEVICE"
fi
if [[ "$NOFDB_EVAL_PREWRITE_DEVICE" != "per-node" ]]; then
  [[ "$NOFDB_EVAL_PREWRITE_DEVICE" == "$NOFDB_EVAL_DATA_DEVICE" ]] ||
    error "prewrite device must match data device unless per-node"
fi
if [[ "$NOFDB_EVAL_DATA_SSD_BDF" != "per-node" ]]; then
  [[ "$NOFDB_EVAL_DATA_SSD_BDF" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]] || {
    error "data SSD BDF is invalid: $NOFDB_EVAL_DATA_SSD_BDF"
  }
fi
if [[ "$NOFDB_EVAL_SYSTEM_SSD_BDF" != "per-node" ]]; then
  [[ "$NOFDB_EVAL_SYSTEM_SSD_BDF" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]] || {
    error "system SSD BDF is invalid: $NOFDB_EVAL_SYSTEM_SSD_BDF"
  }
fi
if [[ "$NOFDB_EVAL_DATA_SSD_BDF" != "per-node" && "$NOFDB_EVAL_SYSTEM_SSD_BDF" != "per-node" ]]; then
  [[ "$NOFDB_EVAL_DATA_SSD_BDF" != "$NOFDB_EVAL_SYSTEM_SSD_BDF" ]] || error "data and system BDF must differ"
  [[ "$NOFDB_EVAL_TARGET_SSD_BDF" == "$NOFDB_EVAL_DATA_SSD_BDF" ]] || error "target SSD BDF must match data SSD BDF"
fi
if [[ "$NOFDB_EVAL_SPDK_TARGET_DEVICE" != "per-node" ]]; then
  [[ "$NOFDB_EVAL_SPDK_TARGET_DEVICE" == "$NOFDB_EVAL_PREWRITE_DEVICE" ]] || error "SPDK target device must match prewrite device"
fi
if [[ "$NOFDB_EVAL_SPDK_TARGET_SELECTOR" != "per-node" ]]; then
  [[ "$NOFDB_EVAL_SPDK_TARGET_SELECTOR" =~ ^bdf:[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]] || {
    error "SPDK target selector must be bdf:<pci-bdf> or per-node: $NOFDB_EVAL_SPDK_TARGET_SELECTOR"
  }
  if [[ "$NOFDB_EVAL_DATA_SSD_BDF" != "per-node" ]]; then
    [[ "$NOFDB_EVAL_SPDK_TARGET_SELECTOR" == "bdf:${NOFDB_EVAL_DATA_SSD_BDF}" ]] || {
      error "SPDK target selector must point at data SSD BDF: $NOFDB_EVAL_SPDK_TARGET_SELECTOR"
    }
  fi
fi

validate_node_storage_index() {
  local idx="$1"
  local label="$2"
  local data_device="${NOFDB_EVAL_NODE_DATA_DEVICES[$idx]:-}"
  local data_bdf="${NOFDB_EVAL_NODE_DATA_BDFS[$idx]:-}"
  local system_bdf="${NOFDB_EVAL_NODE_SYSTEM_BDFS[$idx]:-}"
  [[ "$data_device" =~ ^/dev/nvme[0-9]+n[0-9]+$ ]] || error "$label node$idx data device is not a whole NVMe namespace: $data_device"
  [[ "$data_bdf" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]] ||
    error "$label node$idx data BDF is invalid: $data_bdf"
  [[ "$system_bdf" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]] ||
    error "$label node$idx system BDF is invalid: $system_bdf"
  [[ "$data_bdf" != "$system_bdf" ]] || error "$label node$idx data and system BDF are identical"
}

for idx in "${NOFDB_EVAL_PERF_NODE_INDICES[@]}"; do
  validate_node_storage_index "$idx" "performance"
done

if [[ "${NOFDB_EVAL_STACK_NODE_STORAGE_VERIFIED:-0}" == "1" ]]; then
  require_array NOFDB_EVAL_STACK_NODE_INDICES
  [[ -n "${NOFDB_EVAL_STACK_ENVIRONMENT_DISK_CHECK_ID:-}" ]] ||
    error "stack-node storage is marked verified but NOFDB_EVAL_STACK_ENVIRONMENT_DISK_CHECK_ID is empty"
  for idx in "${NOFDB_EVAL_STACK_NODE_INDICES[@]}"; do
    [[ "$idx" =~ ^[0-9]+$ && "$idx" -lt "$node_count" ]] || {
      error "invalid stack node index: $idx"
      continue
    }
    validate_node_storage_index "$idx" "stack"
  done
fi

if [[ "$(array_count NOFDB_EVAL_PREWRITE_TARGETS)" -gt 0 ]]; then
  for target in "${NOFDB_EVAL_PREWRITE_TARGETS[@]}"; do
    IFS='|' read -r label host device <<< "$target"
    [[ -n "$label" && -n "$host" && -n "$device" ]] || {
      error "invalid prewrite target entry: $target"
      continue
    }
    [[ "$device" =~ ^/dev/nvme[0-9]+n[0-9]+$ ]] || error "prewrite target is not a whole NVMe namespace: $target"
    if [[ "$label" =~ ^node([0-9]+)$ ]]; then
      idx="${BASH_REMATCH[1]}"
      expected_device="${NOFDB_EVAL_NODE_DATA_DEVICES[$idx]:-}"
      [[ "$device" == "$expected_device" ]] ||
        error "prewrite target device does not match node$idx data device: $target expected=$expected_device"
    fi
  done
else
  note "no prewrite targets configured"
fi

expected_spdk_root="${NOFDB_EVAL_REMOTE_REPO}/deps/spdk-nofdb"
[[ "$NOFDB_EVAL_SPDK_ROOT" == "$expected_spdk_root" ]] || error "SPDK root must be $expected_spdk_root"
expected_common_cleanup="${NOFDB_EVAL_REMOTE_REPO}/setup/evaluation/common_cleanup.sh"
[[ "$NOFDB_EVAL_COMMON_CLEANUP_SH" == "$expected_common_cleanup" ]] || error "common cleanup helper must be $expected_common_cleanup"
expected_spdk_common="${NOFDB_EVAL_REMOTE_REPO}/setup/evaluation/spdk/spdk_common.sh"
[[ "$NOFDB_EVAL_SPDK_COMMON_SH" == "$expected_spdk_common" ]] || error "SPDK common helper must be $expected_spdk_common"

[[ -d "$repo_root/deps/spdk-nofdb" ]] || error "local SPDK submodule directory is missing: deps/spdk-nofdb"
[[ -f "$repo_root/setup/evaluation/spdk/spdk_common.sh" ]] || error "missing local SPDK common helper"
[[ -f "$repo_root/setup/evaluation/common_cleanup.sh" ]] || error "missing shared cleanup helper"

if [[ -x "$repo_root/setup/evaluation/spdk/check_spdk_policy.sh" ]]; then
  "$repo_root/setup/evaluation/spdk/check_spdk_policy.sh" "$repo_root" || fail=1
else
  error "missing SPDK policy scanner"
fi

if [[ -x "$repo_root/setup/evaluation/check_harness_policy.sh" ]]; then
  "$repo_root/setup/evaluation/check_harness_policy.sh" || true
else
  error "missing harness policy scanner"
fi

scan_rocksdb_page_cache_policy() {
  local rel_path
  local matches=""
  local -a scan_roots=(
    "$repo_root/test/evaluation"
    "$repo_root/setup/evaluation"
  )

  if command -v rg >/dev/null 2>&1; then
    matches="$(rg -n --glob '*.sh' --glob '*.cloudlab' --glob '*.properties' \
      '(^|[^A-Za-z0-9_])(rocksdb_use_direct_reads|use_direct_reads)[[:space:]]*[=:][[:space:]]*(false|0)([^A-Za-z0-9_]|$)' \
      "${scan_roots[@]}" || true)"
  else
    matches="$(grep -RInE '(^|[^A-Za-z0-9_])(rocksdb_use_direct_reads|use_direct_reads)[[:space:]]*[=:][[:space:]]*(false|0)([^A-Za-z0-9_]|$)' \
      "${scan_roots[@]}" 2>/dev/null || true)"
  fi

  if [[ -n "$matches" ]]; then
    while IFS= read -r rel_path; do
      [[ -n "$rel_path" ]] || continue
      error "RocksDB SST reads must bypass Linux page cache; remove direct-read disablement: $rel_path"
    done <<< "$matches"
  fi
}

scan_rocksdb_page_cache_policy

if [[ "$fail" -ne 0 ]]; then
  exit 1
fi

note "ok"

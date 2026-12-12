#!/usr/bin/env bash

set -euo pipefail

smoke_usage() {
  cat <<'USAGE'
Usage: ./run.sh [--config <path>] [--run-id <id>] [--phase <phase>] [--dry-run]

Options:
  --config <path>   Source smoke CloudLab config. Defaults to ./config.cloudlab.
  --run-id <id>     Run id such as 20260610_nofdb_smoke_s0_r01.
  --phase <phase>   Test gate to run.
  --dry-run         Alias for --phase t1.

Phases:
  t0                Source/static closure checks only.
  t1                Local config dry-run, compatible with old s0.
  t1-preflight      CloudLab preflight, compatible with old s1.
  t2                Build/profile gate only.
  t3                Lower NoF engine smoke + performance.
  t7b               T7B lower NoF engine large-block bandwidth calibration.
  t4                Fresh DB + normal recovery smoke.
  t5                Queued foreground single-owner smoke.
  t6                Background flush/compaction/metadata integrated smoke.
  t7                Formal foreground performance and batch saturation.
  t7d               T7 diagnostic foreground traffic/batch counters.
  opt13-disabled    OPT-0013 read path 4-case matrix with ReadKVCache disabled.
  opt13-enabled     OPT-0013 read path 4-case matrix with ReadKVCache enabled.
  opt13-read-diag   OPT-0013 read-only uniform cache-disabled latency diagnosis.

Legacy aliases:
  s0=t1, s1=t1-preflight, s2=legacy minimal load, s3=legacy decomposition.
USAGE
}

smoke_fail() {
  printf '[nofdb-smoke] ERROR: %s\n' "$*" >&2
  exit 2
}

smoke_log() {
  printf '[nofdb-smoke] %s\n' "$*"
}

smoke_repo_root() {
  local dir="$1"
  while [[ "$dir" != "/" ]]; do
    if [[ -d "$dir/.git" && -d "$dir/test/nofdb" ]]; then
      printf '%s\n' "$dir"
      return 0
    fi
    dir="$(dirname "$dir")"
  done
  return 1
}

smoke_default_run_id() {
  printf '%s_nofdb_smoke_t0_r01\n' "$(date +%Y%m%d)"
}

smoke_normalize_phase() {
  local requested="$1"
  case "$requested" in
    s0)
      printf 't1\n'
      ;;
    s1)
      printf 't1-preflight\n'
      ;;
    *)
      printf '%s\n' "$requested"
      ;;
  esac
}

smoke_apply_phase_defaults() {
  local active_phase="$1"
  case "$active_phase" in
    t4)
      NOFDB_EVAL_CLIENT_THREAD_SWEEP=(1)
      NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP=(1)
      NOFDB_EVAL_NOFDB_LOAD_ONLY=1
      NOFDB_EVAL_NOFDB_MONITORING_PROFILE=smoke
      ;;
    t5)
      NOFDB_EVAL_CLIENT_THREAD_SWEEP=(1)
      NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP=(1)
      NOFDB_EVAL_SERVER_THREAD_SWEEP=(1)
      NOFDB_EVAL_NOFDB_MEMTABLE_TARGET_SIZE_BYTES=$((8 * 1024 * 1024 * 1024))
      NOFDB_EVAL_NOFDB_LOAD_ONLY=1
      NOFDB_EVAL_NOFDB_LOAD_SECONDS=0
      NOFDB_EVAL_NOFDB_MONITORING_PROFILE=smoke
      ;;
    t6)
      NOFDB_EVAL_CLIENT_THREAD_SWEEP=(1)
      NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP=(1)
      NOFDB_EVAL_SERVER_THREAD_SWEEP=(1)
      NOFDB_EVAL_NOFDB_LOAD_ONLY=1
      NOFDB_EVAL_NOFDB_MONITORING_PROFILE=smoke
      NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS=1
      NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS=1
      ;;
    t7)
      NOFDB_EVAL_CLIENT_THREAD_SWEEP=(1 2 4 8 16)
      NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP=(1)
      NOFDB_EVAL_SERVER_THREAD_SWEEP=(1 2)
      NOFDB_EVAL_NOFDB_LOAD_ONLY=1
      NOFDB_EVAL_NOFDB_MONITORING_PROFILE=formal
      NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD=0
      NOFDB_EVAL_NOFDB_DIAG_LEVEL=off
      NOFDB_EVAL_NOFDB_REQUEST_TRACE=0
      NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS=0
      NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS=0
      NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR=0
      NOFDB_EVAL_NOFDB_CPU_MONITOR=0
      ;;
    t7d)
      NOFDB_EVAL_CLIENT_THREAD_SWEEP=(1 2 4 8 16)
      NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP=(1)
      NOFDB_EVAL_SERVER_THREAD_SWEEP=(1 2)
      NOFDB_EVAL_NOFDB_LOAD_ONLY=1
      NOFDB_EVAL_NOFDB_MONITORING_PROFILE=diagnostic
      NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD=0
      NOFDB_EVAL_NOFDB_DIAG_LEVEL=off
      NOFDB_EVAL_NOFDB_REQUEST_TRACE=0
      NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS=1
      NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS=1
      NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR=1
      NOFDB_EVAL_NOFDB_CPU_MONITOR=1
      ;;
    opt13-disabled|opt13-enabled)
      NOFDB_EVAL_WORKLOADS=(
        workloadc_uniform
        workloadc_zipfian
        workloada_uniform
        workloada_zipfian
      )
      NOFDB_EVAL_CLIENT_THREAD_SWEEP=(1)
      NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP=(1)
      NOFDB_EVAL_SERVER_THREAD_SWEEP=(1)
      NOFDB_EVAL_RECORD_COUNT=1000000
      NOFDB_EVAL_OPERATION_COUNT=1000000000
      NOFDB_EVAL_NOFDB_LOAD_ONLY=0
      NOFDB_EVAL_NOFDB_LOAD_SECONDS=20
      NOFDB_EVAL_NOFDB_RUNTIME_SECONDS=20
      NOFDB_EVAL_NOFDB_DIRECT_CASE_TIMEOUT_SECONDS=260
      NOFDB_EVAL_NOFDB_MONITORING_PROFILE=diagnostic
      NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD=0
      NOFDB_EVAL_NOFDB_DIAG_LEVEL=off
      NOFDB_EVAL_NOFDB_REQUEST_TRACE=0
      NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS=1
      NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS=1
      NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR=1
      NOFDB_EVAL_NOFDB_CPU_MONITOR=1
      case "$active_phase" in
        opt13-disabled)
          NOFDB_EVAL_READ_KV_CACHE_MODE=disabled
          ;;
        opt13-enabled)
          NOFDB_EVAL_READ_KV_CACHE_MODE=enabled
          ;;
      esac
      ;;
    opt13-read-diag)
      NOFDB_EVAL_WORKLOADS=(workloadc_uniform)
      NOFDB_EVAL_CLIENT_THREAD_SWEEP=(1)
      NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP=(1)
      NOFDB_EVAL_SERVER_THREAD_SWEEP=(1)
      NOFDB_EVAL_RECORD_COUNT=1000000
      NOFDB_EVAL_OPERATION_COUNT=1000000000
      NOFDB_EVAL_NOFDB_LOAD_ONLY=0
      NOFDB_EVAL_NOFDB_LOAD_SECONDS=20
      NOFDB_EVAL_NOFDB_RUNTIME_SECONDS=20
      NOFDB_EVAL_NOFDB_DIRECT_CASE_TIMEOUT_SECONDS=260
      NOFDB_EVAL_NOFDB_MONITORING_PROFILE=diagnostic
      NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD=0
      NOFDB_EVAL_NOFDB_DIAG_LEVEL=off
      NOFDB_EVAL_NOFDB_REQUEST_TRACE=0
      NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS=1
      NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS=1
      NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR=1
      NOFDB_EVAL_NOFDB_CPU_MONITOR=1
      NOFDB_EVAL_READ_KV_CACHE_MODE=disabled
      NOFDB_EVAL_READ_PATH_LATENCY_MONITOR=enabled
      ;;
    *)
      ;;
  esac
}

smoke_array_len() {
  local name="$1"
  local count
  eval "count=\"\${#${name}[@]}\""
  printf '%s\n' "$count"
}

smoke_array_value() {
  local name="$1"
  local idx="$2"
  local value
  eval "value=\"\${${name}[$idx]}\""
  printf '%s\n' "$value"
}

smoke_require_array_len() {
  local name="$1"
  local expected="$2"
  declare -p "$name" >/dev/null 2>&1 || smoke_fail "missing array: $name"
  local actual
  actual="$(smoke_array_len "$name")"
  [[ "$actual" == "$expected" ]] || smoke_fail "$name length must be $expected, got $actual"
}

smoke_validate_node_policy() {
  smoke_require_array_len NOFDB_EVAL_NODES 4
  smoke_require_array_len NOFDB_EVAL_NODE_INTERNAL_IPS 4
  smoke_require_array_len NOFDB_EVAL_SERVERS 3
  smoke_require_array_len NOFDB_EVAL_SERVER_IPS 3

  NOFDB_EVAL_NOF_CONTROL_HOST="${NOFDB_EVAL_NOF_CONTROL_HOST:-${NOFDB_EVAL_NODES[0]}}"

  [[ "${NOFDB_EVAL_CLIENT}" == "${NOFDB_EVAL_NODES[1]}" ]] ||
    smoke_fail "client must be node1 (${NOFDB_EVAL_NODES[1]}) for queued single-NoFDB smoke, got ${NOFDB_EVAL_CLIENT}"
  [[ "${NOFDB_EVAL_NOF_CONTROL_HOST}" == "${NOFDB_EVAL_NODES[0]}" ]] ||
    smoke_fail "NoF control host must be node0 (${NOFDB_EVAL_NODES[0]}), got ${NOFDB_EVAL_NOF_CONTROL_HOST}"

  local i expected_server expected_ip actual_server actual_ip
  for i in 0 1 2; do
    expected_server="${NOFDB_EVAL_NODES[$((i + 1))]}"
    expected_ip="${NOFDB_EVAL_NODE_INTERNAL_IPS[$((i + 1))]}"
    actual_server="$(smoke_array_value NOFDB_EVAL_SERVERS "$i")"
    actual_ip="$(smoke_array_value NOFDB_EVAL_SERVER_IPS "$i")"
    [[ "$actual_server" == "$expected_server" ]] ||
      smoke_fail "server $i must be node$((i + 1)) ($expected_server), got $actual_server"
    [[ "$actual_ip" == "$expected_ip" ]] ||
      smoke_fail "server IP $i must be node$((i + 1)) ($expected_ip), got $actual_ip"
  done
}

smoke_validate_workload_policy() {
  declare -p NOFDB_EVAL_WORKLOADS >/dev/null 2>&1 ||
    smoke_fail "missing array: NOFDB_EVAL_WORKLOADS"
  smoke_require_array_len NOFDB_EVAL_KV_SIZES 1
  declare -p NOFDB_EVAL_SERVER_THREAD_SWEEP >/dev/null 2>&1 ||
    smoke_fail "missing array: NOFDB_EVAL_SERVER_THREAD_SWEEP"
  local server_thread_count
  server_thread_count="$(smoke_array_len NOFDB_EVAL_SERVER_THREAD_SWEEP)"
  [[ "$server_thread_count" -ge 1 ]] ||
    smoke_fail "NOFDB_EVAL_SERVER_THREAD_SWEEP must contain at least one value"

  local i
  if [[ "${phase:-}" == opt13-disabled || "${phase:-}" == opt13-enabled ]]; then
    local workload_count workload_value
    workload_count="$(smoke_array_len NOFDB_EVAL_WORKLOADS)"
    [[ "$workload_count" -eq 4 ]] ||
      smoke_fail "OPT-0013 expects four workloads, got $workload_count"
    for ((i = 0; i < workload_count; i++)); do
      workload_value="$(smoke_array_value NOFDB_EVAL_WORKLOADS "$i")"
      case "$workload_value" in
        workloadc_uniform|workloadc_zipfian|workloada_uniform|workloada_zipfian)
          ;;
        *)
          smoke_fail "OPT-0013 workload is not allowed: $workload_value"
          ;;
      esac
    done
  elif [[ "${phase:-}" == opt13-read-diag ]]; then
    smoke_require_array_len NOFDB_EVAL_WORKLOADS 1
    [[ "${NOFDB_EVAL_WORKLOADS[0]}" == "workloadc_uniform" ]] ||
      smoke_fail "OPT-0013 read diagnosis expects workloadc_uniform, got ${NOFDB_EVAL_WORKLOADS[0]}"
  else
    smoke_require_array_len NOFDB_EVAL_WORKLOADS 1
    [[ "${NOFDB_EVAL_WORKLOADS[0]}" == "load" ]] ||
      smoke_fail "S0 expects load-only workload marker 'load', got ${NOFDB_EVAL_WORKLOADS[0]}"
  fi
  local thread_count
  thread_count="$(smoke_array_len NOFDB_EVAL_CLIENT_THREAD_SWEEP)"
  [[ "$thread_count" -ge 1 ]] ||
    smoke_fail "NOFDB_EVAL_CLIENT_THREAD_SWEEP must contain at least one value"
  local thread_value
  for ((i = 0; i < thread_count; i++)); do
    thread_value="$(smoke_array_value NOFDB_EVAL_CLIENT_THREAD_SWEEP "$i")"
    if [[ "${phase:-}" == opt13-disabled || "${phase:-}" == opt13-enabled ||
          "${phase:-}" == opt13-read-diag ]]; then
      [[ "$thread_value" == "1" ]] ||
        smoke_fail "OPT-0013 first matrix only allows client thread 1, got $thread_value"
    elif [[ "${phase:-}" == "t7" || "${phase:-}" == "t7d" ]]; then
      case "$thread_value" in
        1|2|4|8|16)
          ;;
        *)
          smoke_fail "T7 local-owner NoFDB allows client thread sweep values 1, 2, 4, 8, and 16, got $thread_value"
          ;;
      esac
    else
      case "$thread_value" in
        1|2)
          ;;
        *)
          smoke_fail "current local-owner NoFDB smoke only allows client thread sweep values 1 and 2, got $thread_value"
          ;;
      esac
    fi
  done
  declare -p NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP >/dev/null 2>&1 ||
    smoke_fail "missing array: NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP"
  case "$(cloudlab_scalar NOFDB_EVAL_NOFDB_ASYNC_BACKEND local_owner)" in
    local_owner)
      ;;
    *)
      smoke_fail "NOFDB_EVAL_NOFDB_ASYNC_BACKEND must be local_owner"
      ;;
  esac
  local iodepth_count iodepth_value
  iodepth_count="$(smoke_array_len NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP)"
  [[ "$iodepth_count" -ge 1 ]] ||
    smoke_fail "NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP must contain at least one value"
  for ((i = 0; i < iodepth_count; i++)); do
    iodepth_value="$(smoke_array_value NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP "$i")"
    case "$iodepth_value" in
      1|2|4|8)
        ;;
      *)
        smoke_fail "queued async smoke only allows iodepth values 1, 2, 4, and 8, got $iodepth_value"
        ;;
    esac
    if [[ "${phase:-}" == "t7" || "${phase:-}" == "t7d" ||
          "${phase:-}" == opt13-disabled || "${phase:-}" == opt13-enabled ||
          "${phase:-}" == opt13-read-diag ]]; then
      [[ "$iodepth_value" == "1" ]] ||
        smoke_fail "$phase concurrency must use iodepth 1, got $iodepth_value"
    fi
  done
  local server_thread_value
  for ((i = 0; i < server_thread_count; i++)); do
    server_thread_value="$(smoke_array_value NOFDB_EVAL_SERVER_THREAD_SWEEP "$i")"
    case "${phase:-}" in
      t7|t7d)
        case "$server_thread_value" in
          1|2)
            ;;
          *)
            smoke_fail "T7 owner thread sweep only allows values 1 and 2, got $server_thread_value"
            ;;
        esac
        ;;
      opt13-disabled|opt13-enabled|opt13-read-diag)
        [[ "$server_thread_value" == "1" ]] ||
          smoke_fail "OPT-0013 first matrix only allows owner/server thread 1, got $server_thread_value"
        ;;
      t5|t6)
        [[ "$server_thread_value" == "1" ]] ||
          smoke_fail "phase ${phase:-unknown} server handler count must be 1, got $server_thread_value"
        ;;
      *)
        [[ "$server_thread_value" == "16" ]] ||
          smoke_fail "phase ${phase:-unknown} server handler count must be 16, got $server_thread_value"
        ;;
    esac
  done
  case "${phase:-}" in
    opt13-disabled|opt13-enabled|opt13-read-diag)
      [[ "${NOFDB_EVAL_RECORD_COUNT}" == "1000000" ]] ||
        smoke_fail "OPT-0013 record count must be 1000000, got ${NOFDB_EVAL_RECORD_COUNT}"
      ;;
    *)
      [[ "${NOFDB_EVAL_RECORD_COUNT}" == "100000" ]] ||
        smoke_fail "initial smoke record count must be 100000, got ${NOFDB_EVAL_RECORD_COUNT}"
      ;;
  esac
  [[ "${NOFDB_EVAL_WAL_BUFFER_SIZE}" =~ ^[0-9]+$ ]] ||
    smoke_fail "NoFDB WAL buffer size must be numeric, got ${NOFDB_EVAL_WAL_BUFFER_SIZE}"
  [[ "$((NOFDB_EVAL_WAL_BUFFER_SIZE % 4096))" -eq 0 &&
     "$NOFDB_EVAL_WAL_BUFFER_SIZE" -gt 4096 ]] ||
    smoke_fail "NoFDB WAL buffer size must be 4KiB-aligned and leave space after the 4KiB segment control block, got ${NOFDB_EVAL_WAL_BUFFER_SIZE}"
  declare -p NOFDB_EVAL_NODE_DATA_DEVICES >/dev/null 2>&1 ||
    smoke_fail "missing per-node data device map: NOFDB_EVAL_NODE_DATA_DEVICES"
  declare -p NOFDB_EVAL_NODE_DATA_BDFS >/dev/null 2>&1 ||
    smoke_fail "missing per-node data BDF map: NOFDB_EVAL_NODE_DATA_BDFS"
  declare -p NOFDB_SMOKE_SERVER_NODE_INDICES >/dev/null 2>&1 ||
    smoke_fail "missing smoke server node mapping: NOFDB_SMOKE_SERVER_NODE_INDICES"
  local server_node_idx server_device server_bdf
  for server_node_idx in "${NOFDB_SMOKE_SERVER_NODE_INDICES[@]}"; do
    server_device="${NOFDB_EVAL_NODE_DATA_DEVICES[$server_node_idx]:-}"
    server_bdf="${NOFDB_EVAL_NODE_DATA_BDFS[$server_node_idx]:-}"
    [[ "$server_device" =~ ^/dev/nvme[0-9]+n[0-9]+$ ]] ||
      smoke_fail "server node$server_node_idx data device must be a whole NVMe namespace, got $server_device"
    [[ "$server_bdf" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]] ||
      smoke_fail "server node$server_node_idx data BDF is invalid, got $server_bdf"
  done
  [[ "${NOFDB_EVAL_REMOTE_DB_PATH}" != "${NOFDB_EVAL_PREWRITE_MOUNT_ROOT}/"* ]] ||
    smoke_fail "raw NoFDB smoke DB path must not be under SPDK target mount ${NOFDB_EVAL_PREWRITE_MOUNT_ROOT}"
  [[ "${NOFDB_EVAL_REMOTE_DB_PATH}" == /tmp/* || "${NOFDB_EVAL_REMOTE_DB_PATH}" == "${NOFDB_EVAL_OUTPUT_ROOT}/"* ]] ||
    smoke_fail "remote DB path must be scratch/output-backed for raw SPDK smoke, got ${NOFDB_EVAL_REMOTE_DB_PATH}"

  case "$phase" in
    t5)
      [[ "$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOAD_SECONDS 0)" == "0" ]] ||
        smoke_fail "t5 queued foreground smoke must use fixed operation count with load_seconds=0"
      cloudlab_bool_enabled "${NOFDB_EVAL_NOFDB_LOAD_ONLY:-0}" ||
        smoke_fail "t5 queued foreground smoke must be load-only"
      ;;
    t4|t6|t7|t7d|opt13-disabled|opt13-enabled|opt13-read-diag)
      [[ "$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOAD_SECONDS 0)" == "20" ]] ||
        smoke_fail "$phase local-owner NoFDB load_seconds must be 20"
      if ! cloudlab_bool_enabled "${NOFDB_EVAL_NOFDB_LOAD_ONLY:-0}"; then
        [[ "$(cloudlab_scalar NOFDB_EVAL_NOFDB_RUNTIME_SECONDS 0)" == "20" ]] ||
          smoke_fail "$phase local-owner NoFDB runtime_seconds must be 20 when run phase is enabled"
        if [[ "$phase" == "t7" || "$phase" == "t7d" ]]; then
          [[ "$(cloudlab_scalar NOFDB_EVAL_LOAD_WORKLOAD_SPEC "")" == "workloadc_uniform" ]] ||
            smoke_fail "$phase local-owner NoFDB must use read-only workloadc_uniform when run phase is enabled"
        fi
      fi
      ;;
    s2|s3)
      cloudlab_bool_enabled "${NOFDB_EVAL_NOFDB_LOAD_ONLY:-0}" ||
        smoke_fail "NOFDB_EVAL_NOFDB_LOAD_ONLY must be enabled for S2/S3 smoke"
      ;;
    *)
      ;;
  esac
  if [[ "$(cloudlab_scalar NOFDB_EVAL_NOFDB_MONITORING_PROFILE diagnostic)" != "formal" ]]; then
    cloudlab_bool_enabled "${NOFDB_EVAL_NOFDB_CPU_MONITOR:-0}" ||
      smoke_fail "NOFDB_EVAL_NOFDB_CPU_MONITOR must be enabled for accepted smoke"
  fi
}

smoke_validate_diagnostics_policy() {
  local diag_build diag_level request_trace
  diag_build="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD 0)"
  diag_level="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAG_LEVEL off)"
  request_trace="$(cloudlab_scalar NOFDB_EVAL_NOFDB_REQUEST_TRACE 0)"

  if [[ "$diag_level" != "off" ]] || cloudlab_bool_enabled "$request_trace"; then
    cloudlab_bool_enabled "$diag_build" ||
      smoke_fail "diagnostic runtime options require NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD=1 and a rebuild"
  fi
  if ! cloudlab_bool_enabled "$diag_build"; then
    [[ "$diag_level" == "off" ]] ||
      smoke_fail "performance build requires NOFDB_EVAL_NOFDB_DIAG_LEVEL=off"
    ! cloudlab_bool_enabled "$request_trace" ||
      smoke_fail "performance build requires NOFDB_EVAL_NOFDB_REQUEST_TRACE=0"
  fi
}

smoke_validate_monitoring_policy() {
  local profile diag_build diag_level request_trace write_amp ioengine bdev cpu
  profile="$(cloudlab_scalar NOFDB_EVAL_NOFDB_MONITORING_PROFILE diagnostic)"
  diag_build="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD 0)"
  diag_level="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAG_LEVEL off)"
  request_trace="$(cloudlab_scalar NOFDB_EVAL_NOFDB_REQUEST_TRACE 0)"
  write_amp="$(cloudlab_scalar NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS 0)"
  ioengine="$(cloudlab_scalar NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS 0)"
  bdev="$(cloudlab_scalar NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR 0)"
  cpu="$(cloudlab_scalar NOFDB_EVAL_NOFDB_CPU_MONITOR 0)"

  case "$profile" in
    diagnostic|smoke)
      ;;
    formal)
      ! cloudlab_bool_enabled "$diag_build" ||
        smoke_fail "formal monitoring profile requires NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD=0"
      [[ "$diag_level" == "off" ]] ||
        smoke_fail "formal monitoring profile requires NOFDB_EVAL_NOFDB_DIAG_LEVEL=off"
      ! cloudlab_bool_enabled "$request_trace" ||
        smoke_fail "formal monitoring profile requires NOFDB_EVAL_NOFDB_REQUEST_TRACE=0"
      ! cloudlab_bool_enabled "$write_amp" ||
        smoke_fail "formal monitoring profile requires NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS=0"
      ! cloudlab_bool_enabled "$ioengine" ||
        smoke_fail "formal monitoring profile requires NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS=0"
      ! cloudlab_bool_enabled "$bdev" ||
        smoke_fail "formal monitoring profile requires NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR=0"
      ! cloudlab_bool_enabled "$cpu" ||
        smoke_fail "formal monitoring profile requires NOFDB_EVAL_NOFDB_CPU_MONITOR=0"
      ;;
    *)
      smoke_fail "NOFDB_EVAL_NOFDB_MONITORING_PROFILE must be diagnostic, smoke, or formal"
      ;;
  esac
}

smoke_validate_paths() {
  local nofdb_server ycsb_bin workload_file remote_stage
  nofdb_server="$(cloudlab_nofdb_binary nofdb_full_server)"
  ycsb_bin="$(cloudlab_ycsb_binary)"
  workload_file="$(cloudlab_ycsb_workload_file "${NOFDB_EVAL_WORKLOADS[0]}")"
  remote_stage="$(cloudlab_remote_stage_dir nofdb_smoke)"

  [[ "$nofdb_server" == "${NOFDB_EVAL_REMOTE_REPO}/"* ]] ||
    smoke_fail "NoFDB server binary path must be inside remote repo, got $nofdb_server"
  [[ "$ycsb_bin" == "${NOFDB_EVAL_REMOTE_REPO}/"* ]] ||
    smoke_fail "YCSB binary path must be inside remote repo, got $ycsb_bin"
  [[ "$workload_file" == "${NOFDB_EVAL_REMOTE_REPO}/"* ]] ||
    smoke_fail "YCSB workload path must be inside remote repo, got $workload_file"

  NOFDB_SMOKE_RESOLVED_NOFDB_SERVER="$nofdb_server"
  NOFDB_SMOKE_RESOLVED_YCSB_BIN="$ycsb_bin"
  NOFDB_SMOKE_RESOLVED_WORKLOAD_FILE="$workload_file"
  NOFDB_SMOKE_RESOLVED_REMOTE_STAGE="$remote_stage"
}

smoke_bind_nof_target_log_root() {
  local target_log_root
  target_log_root="${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets"
  export NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE="$target_log_root"

  if [[ -n "${NOFDB_EVAL_PREPARE_NOF_COMMAND:-}" && "$NOFDB_EVAL_PREPARE_NOF_COMMAND" != NOFDB_SMOKE_TARGET_LOG_ROOT=* ]]; then
    NOFDB_EVAL_PREPARE_NOF_COMMAND="NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") $NOFDB_EVAL_PREPARE_NOF_COMMAND"
  fi
  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" && "$NOFDB_EVAL_CLEANUP_NOF_COMMAND" != NOFDB_SMOKE_TARGET_LOG_ROOT=* ]]; then
    NOFDB_EVAL_CLEANUP_NOF_COMMAND="NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") $NOFDB_EVAL_CLEANUP_NOF_COMMAND"
  fi
}

smoke_print_s0_summary() {
  cat <<EOF
Experiment: nofdb_verification_smoke
Run ID: $NOFDB_EVAL_RUN_ID
Config: $NOFDB_SMOKE_CONFIG_PATH
Local raw dir: $NOFDB_EVAL_RAW_DIR
Remote stage preview: $NOFDB_SMOKE_RESOLVED_REMOTE_STAGE
Remote prepare target log root: ${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-unset}

Node policy:
  nof_control: node0 ${NOFDB_EVAL_NOF_CONTROL_HOST:-${NOFDB_EVAL_NODES[0]}} (${NOFDB_EVAL_NODE_INTERNAL_IPS[0]})
  client: node1 ${NOFDB_EVAL_CLIENT} (${NOFDB_EVAL_NODE_INTERNAL_IPS[1]})
  server0: node1 ${NOFDB_EVAL_SERVERS[0]} (${NOFDB_EVAL_SERVER_IPS[0]})
  server1: node2 ${NOFDB_EVAL_SERVERS[1]} (${NOFDB_EVAL_SERVER_IPS[1]})
  server2: node3 ${NOFDB_EVAL_SERVERS[2]} (${NOFDB_EVAL_SERVER_IPS[2]})

Workload policy:
  workload: ${NOFDB_EVAL_WORKLOADS[0]} -> $NOFDB_SMOKE_RESOLVED_WORKLOAD_FILE
  load_workload_spec: ${NOFDB_EVAL_LOAD_WORKLOAD_SPEC:-unset}
  record_count: $NOFDB_EVAL_RECORD_COUNT
  threads: ${NOFDB_EVAL_CLIENT_THREAD_SWEEP[*]}
  async_iodepth: ${NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP[*]}
  async_backend: $(cloudlab_scalar NOFDB_EVAL_NOFDB_ASYNC_BACKEND local_owner)
  kv_size: ${NOFDB_EVAL_KV_SIZES[0]}
  load_only: ${NOFDB_EVAL_NOFDB_LOAD_ONLY}
  load_seconds: ${NOFDB_EVAL_NOFDB_LOAD_SECONDS}
  runtime_seconds: ${NOFDB_EVAL_NOFDB_RUNTIME_SECONDS}
  cpu_monitor: ${NOFDB_EVAL_NOFDB_CPU_MONITOR}
  diag_level: ${NOFDB_EVAL_NOFDB_DIAG_LEVEL:-off}
  diagnostics_build: ${NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD:-0}
  request_trace: ${NOFDB_EVAL_NOFDB_REQUEST_TRACE:-0}
  request_trace_sample_rate: ${NOFDB_EVAL_NOFDB_REQUEST_TRACE_SAMPLE_RATE:-1000}
  request_trace_max_events: ${NOFDB_EVAL_NOFDB_REQUEST_TRACE_MAX_EVENTS:-200000}
  read_path_latency_monitor: ${NOFDB_EVAL_READ_PATH_LATENCY_MONITOR:-disabled}
  monitoring_profile: ${NOFDB_EVAL_NOFDB_MONITORING_PROFILE:-diagnostic}
  write_amplification_stats: ${NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS:-0}
  ioengine_breakdown_stats: ${NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS:-0}
  spdk_bdev_monitor: ${NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR:-1}

Binary path preview:
  nofdb_full_server: $NOFDB_SMOKE_RESOLVED_NOFDB_SERVER
  ycsb: $NOFDB_SMOKE_RESOLVED_YCSB_BIN
  ycsb_queued_async: $(smoke_ycsb_queued_binary)

Device policy:
  data_device_policy: ${NOFDB_EVAL_DATA_DEVICE}
  server_data_devices: ${NOFDB_EVAL_NODE_DATA_DEVICES[*]}
  server_data_bdfs: ${NOFDB_EVAL_NODE_DATA_BDFS[*]}
  remote_db_path: $NOFDB_EVAL_REMOTE_DB_PATH
EOF
}

smoke_run_t0_static_checks() {
  mkdir -p "$NOFDB_EVAL_RAW_DIR"
  local log_file="$NOFDB_EVAL_RAW_DIR/t0_static_checks.log"
  local fail=0

  run_check() {
    local label="$1"
    shift
    echo "CHECK $label" | tee -a "$log_file"
    if "$@" >>"$log_file" 2>&1; then
      echo "PASS $label" | tee -a "$log_file"
    else
      echo "FAIL $label" | tee -a "$log_file"
      fail=1
    fi
  }

  run_no_match_check() {
    local label="$1"
    shift
    echo "CHECK $label" | tee -a "$log_file"
    set +e
    "$@" >>"$log_file" 2>&1
    local rc=$?
    set -e
    case "$rc" in
      0)
        echo "FAIL $label" | tee -a "$log_file"
        fail=1
        ;;
      1)
        echo "PASS $label" | tee -a "$log_file"
        ;;
      *)
        echo "ERROR $label rc=$rc" | tee -a "$log_file"
        fail=1
        ;;
    esac
  }

  run_check "root smoke script diff whitespace" \
    git diff --check -- test/nofdb/verification/smoke
  run_check "rocksdb-nofdb diff whitespace" \
    git -C deps/rocksdb-nofdb diff --check
  run_check "ycsb-nofdb diff whitespace" \
    git -C deps/ycsb-nofdb diff --check
  run_check "run.sh bash syntax" \
    bash -n test/nofdb/verification/smoke/run.sh
  run_check "NoF engine compare runner bash syntax" \
    bash -n test/nofdb/verification/smoke/run_nof_engine_compare.sh
  if [[ -f test/nofdb/verification/smoke/queued_ycsb_analyze.py ]]; then
    run_check "queued YCSB analyzer python syntax" \
      python3 -c "import py_compile; py_compile.compile('test/nofdb/verification/smoke/queued_ycsb_analyze.py', cfile='/tmp/nofdb_queued_ycsb_analyze.pyc', doraise=True)"
  fi

  run_no_match_check "deleted foreground direct/fallback source names" \
    rg -n "DirectForeground|direct_pipeline|SubmitDirectForeground|WaitDirectForeground|CaptureAllOwnerPointReadRefsFallback|ReadFromSPDKDirect|add_flag" \
      deps/rocksdb-nofdb deps/ycsb-nofdb test/nofdb \
      -g'*.cc' -g'*.h' -g'*.sh' -g'*.py' -g'CMakeLists.txt' -g'!run.sh'
  run_no_match_check "deleted YCSB direct backend mode names" \
    rg -n "async_backend=direct|YCSB_NOFDB_LOCAL_OWNER_DIRECT|BackendMode::kDirect" \
      deps/ycsb-nofdb test/nofdb \
      -g'*.cc' -g'*.h' -g'*.sh' -g'*.py' -g'CMakeLists.txt' -g'!run.sh'
  run_no_match_check "deleted NoF blocking/unprepared benchmark interface names" \
    rg -n "nof_blocking_client_test|run_blocking_io_engine_compare|NOFDB_BLOCKING_IO|blocking_replicated|write_replicated_blocking|read_blocking|submit_and_wait|submit_local_replicated_write\\(|submit_local_read\\(|reap_local_io\\(" \
      deps/rocksdb-nofdb/db/nofdb test/nofdb/verification/smoke \
      -g'*.cc' -g'*.h' -g'*.sh' -g'*.py' -g'CMakeLists.txt' -g'!run.sh'

  echo "T0 log: $log_file"
  return "$fail"
}

smoke_run_build_profile_stage() {
  mkdir -p "$NOFDB_EVAL_RAW_DIR"
  "$repo_root/setup/evaluation/check_global_policy.sh" --config "$config_path"
  smoke_sync_queued_nofdb_sources 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/source_sync.txt"
  smoke_sync_build_submodules 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/build_submodule_sync.txt"
  smoke_install_common_build_deps 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/common_build_deps.txt"
  smoke_ensure_spdk_nofdb_build 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/spdk_nofdb_build.txt"
  smoke_build_rocksdb_nofdb 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/rocksdb_nofdb_build.txt"
  smoke_build_ycsb_queued 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/ycsb_queued_build.txt"
  smoke_build_nof_tests 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/nof_tests_build.txt"
  smoke_verify_ycsb_queued_build_profile 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/ycsb_queued_profile_check.txt"
}

smoke_run_nofdb_load_stage() {
  local stage="$1"
  local run_s3_analysis="${2:-0}"

  mkdir -p "$NOFDB_EVAL_RAW_DIR" "$NOFDB_EVAL_NORMALIZED_DIR" "$NOFDB_EVAL_METRICS_DIR"
  "$repo_root/setup/evaluation/check_global_policy.sh" --config "$config_path"
  if cloudlab_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD 0)"; then
    {
      smoke_build_rocksdb_nofdb
      smoke_build_nofdb_brpc_servers
      smoke_strip_nofdb_server_binaries
      smoke_deploy_nofdb_server_binaries
    } | tee "$NOFDB_EVAL_RAW_DIR/diagnostic_build.txt"
  fi
  cloudlab_verify_nofdb_build_profile "$NOFDB_EVAL_CLIENT" | tee "$NOFDB_EVAL_RAW_DIR/build_profile_check.txt"
  cloudlab_verify_nofdb_binary_consistency | tee "$NOFDB_EVAL_RAW_DIR/binary_consistency_check.txt"

  smoke_cleanup_nof_targets() {
    cloudlab_optional_remote_command NOFDB_EVAL_CLEANUP_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" || true
  }
  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    trap smoke_cleanup_nof_targets EXIT
  fi
  cloudlab_run_nofdb_ycsb_matrix "$stage" "nofdb_full_server"
  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    smoke_cleanup_nof_targets
    trap - EXIT
    cloudlab_collect_stage_outputs "prepare_nof_targets"
  fi
  cloudlab_verify_nofdb_post_cleanup | tee "$NOFDB_EVAL_RAW_DIR/post_cleanup_check.txt"

  if [[ "$run_s3_analysis" == "1" ]]; then
    python3 "$script_dir/s3_decompose.py" \
      --raw-dir "$NOFDB_EVAL_RAW_DIR" \
      --metrics-dir "$NOFDB_EVAL_METRICS_DIR" \
      --stage "$stage"
  fi
}

smoke_ycsb_queued_binary() {
  local repo
  repo="$(cloudlab_remote_repo)"
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_YCSB_QUEUED_BINARY "${repo}/build/deps/ycsb-nofdb-local-owner/ycsb_nofdb_local_owner")"
}

smoke_ycsb_queued_build_dir() {
  local repo
  repo="$(cloudlab_remote_repo)"
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_REMOTE_YCSB_QUEUED_BUILD_DIR "${repo}/build/deps/ycsb-nofdb-local-owner")"
}

smoke_ycsb_queued_root() {
  local repo
  repo="$(cloudlab_remote_repo)"
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_REMOTE_YCSB_QUEUED_ROOT "${repo}/deps/ycsb-nofdb")"
}

smoke_build_rocksdb_nofdb() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo source_dir build_dir deps_prefix spdk_root brpc_root jobs diagnostics_build diagnostics_cmake
  local local_process_profile local_process_profile_cmake write_amp_stats write_amp_stats_cmake ioengine_stats ioengine_stats_cmake
  repo="$(cloudlab_remote_repo)"
  source_dir="${repo}/deps/rocksdb-nofdb"
  build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb")"
  deps_prefix="$(cloudlab_scalar NOFDB_EVAL_DEPS_PREFIX "${repo}/build/prefix/common")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  brpc_root="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROOT "${repo}/deps/brpc-nofdb")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"
  diagnostics_build="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD 0)"
  diagnostics_cmake=OFF
  if cloudlab_bool_enabled "$diagnostics_build"; then
    diagnostics_cmake=ON
  fi
  local_process_profile="$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOCAL_PROCESS_PROFILE 1)"
  local_process_profile_cmake=OFF
  if cloudlab_bool_enabled "$local_process_profile"; then
    local_process_profile_cmake=ON
  fi
  write_amp_stats="$(cloudlab_scalar NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS 0)"
  write_amp_stats_cmake=OFF
  if cloudlab_bool_enabled "$write_amp_stats"; then
    write_amp_stats_cmake=ON
  fi
  ioengine_stats="$(cloudlab_scalar NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS 0)"
  ioengine_stats_cmake=OFF
  if cloudlab_bool_enabled "$ioengine_stats"; then
    ioengine_stats_cmake=ON
  fi

  cloudlab_ssh_bash "$build_host" "
set -euo pipefail
source_dir=$(cloudlab_q "$source_dir")
build_dir=$(cloudlab_q "$build_dir")
deps_prefix=$(cloudlab_q "$deps_prefix")
spdk_root=$(cloudlab_q "$spdk_root")
brpc_root=$(cloudlab_q "$brpc_root")
jobs=$(cloudlab_q "$jobs")
diagnostics_cmake=$(cloudlab_q "$diagnostics_cmake")
local_process_profile_cmake=$(cloudlab_q "$local_process_profile_cmake")
write_amp_stats_cmake=$(cloudlab_q "$write_amp_stats_cmake")
ioengine_stats_cmake=$(cloudlab_q "$ioengine_stats_cmake")
[[ -d \"\$source_dir\" ]] || { echo \"missing rocksdb-nofdb source: \$source_dir\" >&2; exit 30; }
cmake -S \"\$source_dir\" -B \"\$build_dir\" \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOFDB_PLUGIN=ON \
  -DNOFDB_ENABLE_DIAGNOSTICS=\"\$diagnostics_cmake\" \
  -DNOFDB_LOCAL_PROCESS_PROFILE=\"\$local_process_profile_cmake\" \
  -DNOFDB_CALCULATE_WRITE_AMPLIFICATION=\"\$write_amp_stats_cmake\" \
  -DNOFDB_IO_ENGINE_BREAKDOWN_STATS=\"\$ioengine_stats_cmake\" \
  -DNOFDB_DEPS_PREFIX=\"\$deps_prefix\" \
  -DNOFDB_SPDK_ROOT=\"\$spdk_root\" \
  -DNOFDB_BRPC_ROOT=\"\$brpc_root\"
cmake --build \"\$build_dir\" --target rocksdb -j \"\$jobs\"
"
}

smoke_build_nof_tests() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo source_dir build_dir spdk_root jobs
  repo="$(cloudlab_remote_repo)"
  source_dir="${repo}/deps/rocksdb-nofdb/db/nofdb/tests"
  build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_NOF_TEST_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb-nof-tests")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"

  cloudlab_ssh_bash "$build_host" "
set -euo pipefail
source_dir=$(cloudlab_q "$source_dir")
build_dir=$(cloudlab_q "$build_dir")
spdk_root=$(cloudlab_q "$spdk_root")
jobs=$(cloudlab_q "$jobs")
[[ -d \"\$source_dir\" ]] || { echo \"missing NoF test source: \$source_dir\" >&2; exit 40; }
cmake -S \"\$source_dir\" -B \"\$build_dir\" \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOFDB_SPDK_ROOT=\"\$spdk_root\"
cmake --build \"\$build_dir\" --target nof_submit_check_client_test -j \"\$jobs\"
[[ -x \"\$build_dir/nof_submit_check_client_test\" ]] || { echo \"missing nof_submit_check_client_test\" >&2; exit 42; }
"
}

smoke_nofdb_background_module_binary() {
  local repo build_dir
  repo="$(cloudlab_remote_repo)"
  build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb")"
  printf '%s\n' "$build_dir/nofdb_background_module_test"
}

smoke_build_nofdb_background_module_test() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo build_dir jobs binary
  repo="$(cloudlab_remote_repo)"
  build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"
  binary="$(smoke_nofdb_background_module_binary)"
  smoke_build_rocksdb_nofdb "$build_host"
  cloudlab_ssh_bash "$build_host" "
set -euo pipefail
build_dir=$(cloudlab_q "$build_dir")
binary=$(cloudlab_q "$binary")
jobs=$(cloudlab_q "$jobs")
cmake --build \"\$build_dir\" --target nofdb_background_module_test -j \"\$jobs\"
[[ -x \"\$binary\" ]] || { echo \"missing nofdb_background_module_test: \$binary\" >&2; exit 43; }
"
}

smoke_build_nofdb_brpc_servers() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo source_dir build_dir deps_prefix brpc_root rocksdb_root rocksdb_build_dir spdk_root jobs
  local diagnostics_build diagnostics_cmake local_process_profile local_process_profile_cmake
  repo="$(cloudlab_remote_repo)"
  source_dir="${repo}/src/rpc/brpc"
  build_dir="$(cloudlab_remote_rpc_build_dir)"
  deps_prefix="$(cloudlab_scalar NOFDB_EVAL_DEPS_PREFIX "${repo}/build/prefix/common")"
  brpc_root="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROOT "${repo}/deps/brpc-nofdb")"
  rocksdb_root="$(cloudlab_scalar NOFDB_EVAL_ROCKSDB_NOFDB_ROOT "${repo}/deps/rocksdb-nofdb")"
  rocksdb_build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"
  diagnostics_build="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD 0)"
  diagnostics_cmake=OFF
  if cloudlab_bool_enabled "$diagnostics_build"; then
    diagnostics_cmake=ON
  fi
  local_process_profile="$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOCAL_PROCESS_PROFILE 1)"
  local_process_profile_cmake=OFF
  if cloudlab_bool_enabled "$local_process_profile"; then
    local_process_profile_cmake=ON
  fi

  cloudlab_ssh_bash "$build_host" "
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
diagnostics_cmake=$(cloudlab_q "$diagnostics_cmake")
local_process_profile_cmake=$(cloudlab_q "$local_process_profile_cmake")
[[ -d \"\$source_dir\" ]] || { echo \"missing NoFDB brpc source: \$source_dir\" >&2; exit 40; }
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
  -DNOFDB_ENABLE_DIAGNOSTICS=\"\$diagnostics_cmake\" \
  -DNOFDB_LOCAL_PROCESS_PROFILE=\"\$local_process_profile_cmake\" \
  -DNOFDB_BRPC_BUILD_SERVERS=ON
cmake --build \"\$build_dir\" --target nofdb_full_server -j \"\$jobs\"
"
}

smoke_strip_nofdb_server_binaries() {
  local build_dir binary
  build_dir="$(cloudlab_remote_rpc_build_dir)"
  while IFS= read -r binary; do
    [[ -n "$binary" ]] || continue
    echo "STRIP $NOFDB_EVAL_CLIENT $build_dir/$binary"
    cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
strip --strip-unneeded $(cloudlab_q "$build_dir/$binary")
ls -lh $(cloudlab_q "$build_dir/$binary")
"
  done < <(cloudlab_nofdb_server_binary_checks)
}

smoke_deploy_nofdb_server_binaries() {
  local build_dir host target_ip binary file tar_files chmod_files extract_cmd extract_cmd_q
  local idx source_host target
  local -a files=()
  build_dir="$(cloudlab_remote_rpc_build_dir)"
  source_host="$NOFDB_EVAL_CLIENT"

  files+=(CMakeCache.txt)
  while IFS= read -r binary; do
    [[ -n "$binary" ]] && files+=("$binary")
  done < <(cloudlab_nofdb_server_binary_checks)

  tar_files=""
  for file in "${files[@]}"; do
    tar_files+=" $(cloudlab_q "$file")"
  done

  chmod_files=""
  while IFS= read -r binary; do
    [[ -n "$binary" ]] && chmod_files+=" $(cloudlab_q "$binary")"
  done < <(cloudlab_nofdb_server_binary_checks)
  extract_cmd="set -euo pipefail; mkdir -p $(cloudlab_q "$build_dir"); cd $(cloudlab_q "$build_dir"); tar -xf -; chmod +x$chmod_files"
  extract_cmd_q="$(cloudlab_q "$extract_cmd")"

  cloudlab_ssh_opts_array
  for idx in "${!NOFDB_EVAL_SERVERS[@]}"; do
    host="${NOFDB_EVAL_SERVERS[$idx]}"
    target_ip="${NOFDB_EVAL_SERVER_IPS[$idx]}"
    target="${NOFDB_EVAL_USER}@${target_ip}"
    cloudlab_require_internal_test_ip "$target_ip" "diagnostic binary deploy target"
    echo "DEPLOY $source_host -> $host over $target_ip:${files[*]}"
    ssh -A "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_target "$source_host")" "
set -euo pipefail
target=$(cloudlab_q "$target")
ssh_opts=(
  -o BatchMode=yes
  -o ConnectTimeout=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SSH_CONNECT_TIMEOUT_SECONDS 10)")
  -o ServerAliveInterval=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SSH_SERVER_ALIVE_INTERVAL_SECONDS 30)")
  -o ServerAliveCountMax=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SSH_SERVER_ALIVE_COUNT_MAX 6)")
  -o UserKnownHostsFile=/dev/null
  -o StrictHostKeyChecking=no
  -o LogLevel=ERROR
)
tar -C $(cloudlab_q "$build_dir") -cf -$tar_files |
  ssh \"\${ssh_opts[@]}\" \"\$target\" \"bash -c $extract_cmd_q\"
"
  done
}

smoke_build_ycsb_queued() {
  local source_dir build_dir binary deps_prefix spdk_root rocksdb_build_dir jobs diagnostics_build diagnostics_cmake
  local local_process_profile local_process_profile_cmake write_amp_stats write_amp_stats_cmake ioengine_stats ioengine_stats_cmake
  local repo
  repo="$(cloudlab_remote_repo)"
  source_dir="$(smoke_ycsb_queued_root)"
  build_dir="$(smoke_ycsb_queued_build_dir)"
  binary="$(smoke_ycsb_queued_binary)"
  deps_prefix="$(cloudlab_scalar NOFDB_EVAL_DEPS_PREFIX "${repo}/build/prefix/common")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  rocksdb_build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"
  diagnostics_build="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD 0)"
  diagnostics_cmake=OFF
  if cloudlab_bool_enabled "$diagnostics_build"; then
    diagnostics_cmake=ON
  fi
  local_process_profile="$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOCAL_PROCESS_PROFILE 1)"
  local_process_profile_cmake=OFF
  if cloudlab_bool_enabled "$local_process_profile"; then
    local_process_profile_cmake=ON
  fi
  write_amp_stats="$(cloudlab_scalar NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS 0)"
  write_amp_stats_cmake=OFF
  if cloudlab_bool_enabled "$write_amp_stats"; then
    write_amp_stats_cmake=ON
  fi
  ioengine_stats="$(cloudlab_scalar NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS 0)"
  ioengine_stats_cmake=OFF
  if cloudlab_bool_enabled "$ioengine_stats"; then
    ioengine_stats_cmake=ON
  fi

  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
source_dir=$(cloudlab_q "$source_dir")
build_dir=$(cloudlab_q "$build_dir")
repo=$(cloudlab_q "$repo")
deps_prefix=$(cloudlab_q "$deps_prefix")
spdk_root=$(cloudlab_q "$spdk_root")
rocksdb_build_dir=$(cloudlab_q "$rocksdb_build_dir")
jobs=$(cloudlab_q "$jobs")
diagnostics_cmake=$(cloudlab_q "$diagnostics_cmake")
local_process_profile_cmake=$(cloudlab_q "$local_process_profile_cmake")
write_amp_stats_cmake=$(cloudlab_q "$write_amp_stats_cmake")
ioengine_stats_cmake=$(cloudlab_q "$ioengine_stats_cmake")
[[ -d \"\$source_dir\" ]] || { echo \"missing local-owner NoFDB YCSB source: \$source_dir\" >&2; exit 20; }
cache=\"\$build_dir/CMakeCache.txt\"
if [[ -f \"\$cache\" ]]; then
  cached_source=\"\$(awk -F= '/^CMAKE_HOME_DIRECTORY:INTERNAL=/ {print \$2}' \"\$cache\" | tail -n 1)\"
  if [[ -n \"\$cached_source\" && \"\$cached_source\" != \"\$source_dir\" ]]; then
    echo \"stale local-owner NoFDB YCSB CMake source: \$cached_source -> \$source_dir; removing \$build_dir\"
    rm -rf \"\$build_dir\"
  fi
fi
cmake -S \"\$source_dir\" -B \"\$build_dir\" \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOFDB_ROOT=\"\$repo\" \
  -DNOFDB_DEPS_PREFIX=\"\$deps_prefix\" \
  -DNOFDB_SPDK_ROOT=\"\$spdk_root\" \
  -DNOFDB_ROCKSDB_BUILD_DIR=\"\$rocksdb_build_dir\" \
  -DYCSB_NOFDB_LOCAL_OWNER=ON \
  -DYCSB_NOFDB_BACKEND=OFF \
  -DYCSB_BRPC_ROCKSDB_BASELINE=OFF \
  -DYCSB_USE_GLOG=OFF \
  -DUSE_NOFDB_TAG=ON \
  -DNOFDB_ENABLE_DIAGNOSTICS=\"\$diagnostics_cmake\" \
  -DNOFDB_LOCAL_PROCESS_PROFILE=\"\$local_process_profile_cmake\" \
  -DNOFDB_CALCULATE_WRITE_AMPLIFICATION=\"\$write_amp_stats_cmake\" \
  -DNOFDB_IO_ENGINE_BREAKDOWN_STATS=\"\$ioengine_stats_cmake\" \
  -DTWITTER_TRACE=OFF
cmake --build \"\$build_dir\" --target ycsb_nofdb_local_owner -j \"\$jobs\"
[[ -x $(cloudlab_q "$binary") ]] || { echo \"local-owner NoFDB YCSB binary missing: $(cloudlab_q "$binary")\" >&2; exit 21; }
"
}

smoke_verify_ycsb_queued_build_profile() {
  local build_dir binary repo rocksdb_build_dir diagnostics_build diagnostics_cmake
  local local_process_profile local_process_profile_cmake write_amp_stats write_amp_stats_cmake ioengine_stats ioengine_stats_cmake
  build_dir="$(smoke_ycsb_queued_build_dir)"
  binary="$(smoke_ycsb_queued_binary)"
  repo="$(cloudlab_remote_repo)"
  rocksdb_build_dir="$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "${repo}/build/deps/rocksdb-nofdb")"
  diagnostics_build="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD 0)"
  diagnostics_cmake=OFF
  if cloudlab_bool_enabled "$diagnostics_build"; then
    diagnostics_cmake=ON
  fi
  local_process_profile="$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOCAL_PROCESS_PROFILE 1)"
  local_process_profile_cmake=OFF
  if cloudlab_bool_enabled "$local_process_profile"; then
    local_process_profile_cmake=ON
  fi
  write_amp_stats="$(cloudlab_scalar NOFDB_EVAL_NOFDB_WRITE_AMPLIFICATION_STATS 0)"
  write_amp_stats_cmake=OFF
  if cloudlab_bool_enabled "$write_amp_stats"; then
    write_amp_stats_cmake=ON
  fi
  ioengine_stats="$(cloudlab_scalar NOFDB_EVAL_NOFDB_IO_ENGINE_BREAKDOWN_STATS 0)"
  ioengine_stats_cmake=OFF
  if cloudlab_bool_enabled "$ioengine_stats"; then
    ioengine_stats_cmake=ON
  fi

  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
build_dir=$(cloudlab_q "$build_dir")
binary=$(cloudlab_q "$binary")
repo=$(cloudlab_q "$repo")
rocksdb_build_dir=$(cloudlab_q "$rocksdb_build_dir")
diagnostics_cmake=$(cloudlab_q "$diagnostics_cmake")
local_process_profile_cmake=$(cloudlab_q "$local_process_profile_cmake")
write_amp_stats_cmake=$(cloudlab_q "$write_amp_stats_cmake")
ioengine_stats_cmake=$(cloudlab_q "$ioengine_stats_cmake")
cache=\"\$build_dir/CMakeCache.txt\"
rocksdb_cache=\"\$rocksdb_build_dir/CMakeCache.txt\"
fail=0

check_file() {
  local path=\"\$1\"
  local label=\"\$2\"
  if [[ ! -e \"\$path\" ]]; then
    echo \"MISSING \$label: \$path\"
    fail=1
    return
  fi
  echo \"FOUND \$label: \$path\"
}

check_grep() {
  local path=\"\$1\"
  local pattern=\"\$2\"
  local label=\"\$3\"
  if grep -qE \"\$pattern\" \"\$path\"; then
    echo \"PASS \$label\"
  else
    echo \"FAIL \$label\"
    fail=1
  fi
}

check_file \"\$cache\" \"local-owner NoFDB YCSB CMake cache\"
check_file \"\$binary\" \"local-owner NoFDB YCSB binary\"
if [[ -e \"\$cache\" ]]; then
  grep -E '^(NOFDB_ROOT|NOFDB_ROCKSDB_BUILD_DIR|NOFDB_SPDK_ROOT|YCSB_NOFDB_LOCAL_OWNER|YCSB_NOFDB_BACKEND|YCSB_BRPC_ROCKSDB_BASELINE|YCSB_USE_GLOG|USE_NOFDB_TAG|NOFDB_ENABLE_DIAGNOSTICS|NOFDB_LOCAL_PROCESS_PROFILE|NOFDB_IO_ENGINE_BREAKDOWN_STATS|TWITTER_TRACE):' \"\$cache\" || true
  check_grep \"\$cache\" '^YCSB_NOFDB_LOCAL_OWNER:BOOL=ON$' 'local-owner NoFDB YCSB target enabled'
  check_grep \"\$cache\" '^YCSB_NOFDB_BACKEND:BOOL=OFF$' 'local-owner NoFDB YCSB disables RPC NoFDB backend'
  check_grep \"\$cache\" '^YCSB_BRPC_ROCKSDB_BASELINE:BOOL=OFF$' 'local-owner NoFDB YCSB disables bRPC baseline backend'
  check_grep \"\$cache\" '^YCSB_USE_GLOG:BOOL=OFF$' 'local-owner NoFDB YCSB avoids gflags/glog main initialization'
  check_grep \"\$cache\" '^USE_NOFDB_TAG:BOOL=ON$' 'local-owner NoFDB YCSB USE_NOFDB_TAG=ON'
  check_grep \"\$cache\" \"^NOFDB_ENABLE_DIAGNOSTICS:BOOL=\$diagnostics_cmake$\" \"local-owner NoFDB YCSB NOFDB_ENABLE_DIAGNOSTICS=\$diagnostics_cmake\"
  check_grep \"\$cache\" \"^NOFDB_LOCAL_PROCESS_PROFILE:BOOL=\$local_process_profile_cmake$\" \"local-owner NoFDB YCSB NOFDB_LOCAL_PROCESS_PROFILE=\$local_process_profile_cmake\"
  check_grep \"\$cache\" \"^NOFDB_IO_ENGINE_BREAKDOWN_STATS:BOOL=\$ioengine_stats_cmake$\" \"local-owner NoFDB YCSB NOFDB_IO_ENGINE_BREAKDOWN_STATS=\$ioengine_stats_cmake\"
  check_grep \"\$cache\" '^TWITTER_TRACE:BOOL=OFF$' 'local-owner NoFDB YCSB TWITTER_TRACE=OFF'
  check_grep \"\$cache\" \"^NOFDB_ROOT:PATH=\$repo$\" 'local-owner NoFDB YCSB uses current NoFDB superproject'
fi
check_file \"\$rocksdb_cache\" \"rocksdb-nofdb CMake cache\"
if [[ -e \"\$rocksdb_cache\" ]]; then
  grep -E '^(NOFDB_PLUGIN|NOFDB_ENABLE_DIAGNOSTICS|NOFDB_LOCAL_PROCESS_PROFILE|NOFDB_CALCULATE_WRITE_AMPLIFICATION|NOFDB_IO_ENGINE_BREAKDOWN_STATS):' \"\$rocksdb_cache\" || true
  check_grep \"\$rocksdb_cache\" \"^NOFDB_ENABLE_DIAGNOSTICS:BOOL=\$diagnostics_cmake$\" \"rocksdb-nofdb NOFDB_ENABLE_DIAGNOSTICS=\$diagnostics_cmake\"
  check_grep \"\$rocksdb_cache\" \"^NOFDB_LOCAL_PROCESS_PROFILE:BOOL=\$local_process_profile_cmake$\" \"rocksdb-nofdb NOFDB_LOCAL_PROCESS_PROFILE=\$local_process_profile_cmake\"
  check_grep \"\$rocksdb_cache\" \"^NOFDB_CALCULATE_WRITE_AMPLIFICATION:BOOL=\$write_amp_stats_cmake$\" \"rocksdb-nofdb NOFDB_CALCULATE_WRITE_AMPLIFICATION=\$write_amp_stats_cmake\"
  check_grep \"\$rocksdb_cache\" \"^NOFDB_IO_ENGINE_BREAKDOWN_STATS:BOOL=\$ioengine_stats_cmake$\" \"rocksdb-nofdb NOFDB_IO_ENGINE_BREAKDOWN_STATS=\$ioengine_stats_cmake\"
fi
if [[ ! -x \"\$binary\" ]]; then
  echo \"FAIL local-owner NoFDB YCSB binary is not executable\"
  fail=1
else
  timeout 5s \"\$binary\" --help >/tmp/nofdb_smoke_ycsb_queued_help.log 2>&1 || true
  if grep -qE \"flag 'v' was defined more than once\" /tmp/nofdb_smoke_ycsb_queued_help.log; then
    echo \"FAIL local-owner NoFDB YCSB flag/profile smoke check\"
    cat /tmp/nofdb_smoke_ycsb_queued_help.log
    fail=1
  else
    echo \"PASS local-owner NoFDB YCSB flag/profile smoke check\"
  fi
fi
exit \"\$fail\"
"
}

smoke_assert_no_nofdb_server_processes() {
  local host fail=0
  for host in "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}"; do
    if ! cloudlab_ssh_bash "$host" "
if pgrep -a -x nofdb_full_server; then
  exit 1
fi
"; then
      echo "FAIL residual NoFDB RPC server process on $host"
      fail=1
    fi
  done
  return "$fail"
}

smoke_start_spdk_bdev_monitors() {
  local remote_stage="$1"
  local round="$2"
  local max_seconds="$3"
  local interval_seconds="$4"

  if ! cloudlab_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR 1)"; then
    return 0
  fi

  local repo spdk_root monitor_script target_log_root
  repo="$(cloudlab_remote_repo)"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  monitor_script="${remote_stage}/tools/spdk_bdev_iostat_monitor.sh"
  target_log_root="${NOFDB_SMOKE_TARGET_LOG_ROOT_REMOTE:-${NOFDB_EVAL_OUTPUT_ROOT}/${NOFDB_EVAL_EXPERIMENT_ID}/${NOFDB_EVAL_RUN_ID}/prepare_nof_targets}"

  local server_idx server
  server_idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    local server_round monitor_dir meta_file
    server_round="$remote_stage/server_${server_idx}"
    monitor_dir="$server_round/${round}_spdk_bdev"
    meta_file="$target_log_root/server_${server_idx}/target.meta"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
monitor_script=$(cloudlab_q "$monitor_script")
monitor_dir=$(cloudlab_q "$monitor_dir")
meta_file=$(cloudlab_q "$meta_file")
spdk_root=$(cloudlab_q "$spdk_root")
max_seconds=$(cloudlab_q "$max_seconds")
interval_seconds=$(cloudlab_q "$interval_seconds")
round=$(cloudlab_q "$round")
server_idx=$(cloudlab_q "$server_idx")
mkdir -p \"\$monitor_dir\"
if [[ ! -x \"\$monitor_script\" ]]; then
  echo \"missing SPDK bdev monitor: \$monitor_script\" > \"\$monitor_dir/monitor_start.err\"
  exit 4
fi
if [[ ! -s \"\$meta_file\" ]]; then
  echo \"missing target metadata: \$meta_file\" > \"\$monitor_dir/monitor_start.err\"
  exit 5
fi
bdev_name=\"\$(awk -F= '\$1 == \"nvme_ctlr\" {print \$2; exit}' \"\$meta_file\")\"
sock=\"\$(awk -F= '\$1 == \"sock\" {print \$2; exit}' \"\$meta_file\")\"
if [[ -z \"\$bdev_name\" || -z \"\$sock\" ]]; then
  echo \"invalid target metadata: \$meta_file\" > \"\$monitor_dir/monitor_start.err\"
  exit 6
fi
nohup bash \"\$monitor_script\" \"\$monitor_dir\" \"\$max_seconds\" \"\$interval_seconds\" \"\$spdk_root\" \"\$sock\" \"\$bdev_name\" \"server_\${server_idx}\" > \"\$monitor_dir/monitor.log\" 2>&1 &
echo \$! > \"\$monitor_dir/monitor.pid\"
printf 'round=%s\nserver_idx=%s\nbdev_name=%s\nsock=%s\n' \"\$round\" \"\$server_idx\" \"\$bdev_name\" \"\$sock\" >> \"\$monitor_dir/monitor.meta\"
"
    server_idx=$((server_idx + 1))
  done
}

smoke_stop_spdk_bdev_monitors() {
  local remote_stage="$1"
  local round="$2"

  if ! cloudlab_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR 1)"; then
    return 0
  fi

  local server_idx server
  server_idx=0
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    local monitor_dir
    monitor_dir="$remote_stage/server_${server_idx}/${round}_spdk_bdev"
    cloudlab_ssh_bash "$server" "
set +e
monitor_dir=$(cloudlab_q "$monitor_dir")
pid_file=\"\$monitor_dir/monitor.pid\"
if [[ -s \"\$pid_file\" ]]; then
  pid=\"\$(cat \"\$pid_file\")\"
  kill \"\$pid\" >/dev/null 2>&1 || true
  for _ in 1 2 3 4 5; do
    if ! kill -0 \"\$pid\" >/dev/null 2>&1; then
      break
    fi
    sleep 1
  done
  kill -KILL \"\$pid\" >/dev/null 2>&1 || true
fi
"
    server_idx=$((server_idx + 1))
  done
}

smoke_install_common_build_deps() {
  local repo setup_base deps_prefix build_root brpc_build_dir jobs
  repo="$(cloudlab_remote_repo)"
  setup_base="$(cloudlab_scalar NOFDB_EVAL_SETUP_BASE "${NOFDB_EVAL_HOME}")"
  deps_prefix="$(cloudlab_scalar NOFDB_EVAL_DEPS_PREFIX "${repo}/build/prefix/common")"
  build_root="$(cloudlab_scalar NOFDB_EVAL_COMMON_DEPS_BUILD_ROOT "${repo}/build/deps")"
  brpc_build_dir="$(cloudlab_scalar NOFDB_EVAL_BRPC_COMMON_BUILD_DIR "${build_root}/brpc-nofdb-common")"
  jobs="$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 8)"
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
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
}

smoke_sync_build_submodules() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo github_token github_token_file
  repo="$(cloudlab_remote_repo)"
  github_token=""
  github_token_file="${NOFDB_EVAL_GITHUB_TOKEN_FILE:-$repo_root/setup/.github_token}"
  if [[ -r "$github_token_file" ]]; then
    github_token="$(tr -d '\r\n' <"$github_token_file")"
  fi
  cloudlab_ssh_bash "$build_host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
github_token=$(cloudlab_q "$github_token")
cd \"\$repo\"
if [[ ! -d .git ]]; then
  echo '[submodule-sync] remote repo has no .git; using synced source closure'
  exit 0
fi
git_config_home=\"\${TMPDIR:-/tmp}/nofdb-smoke-git-home\"
mkdir -p \"\$git_config_home/.config\"
git config --unset-all url.git@github.com:nofdb/.insteadOf >/dev/null 2>&1 || true
for submodule_path in deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb; do
  submodule_url=\"\$(git config -f .gitmodules --get \"submodule.\${submodule_path}.url\")\"
  if [[ -n \"\$submodule_url\" && -e \"\$submodule_path/.git\" ]]; then
    git -C \"\$submodule_path\" remote set-url origin \"\$submodule_url\" || true
  fi
done
HOME=\"\$git_config_home\" XDG_CONFIG_HOME=\"\$git_config_home/.config\" git submodule sync \
  deps/brpc-nofdb \
  deps/rocksdb-nofdb \
  deps/spdk-nofdb \
  deps/ycsb-nofdb
git_update=(
  git
  -c url.https://github.com/.insteadOf=git@github.com:
)
if [[ -n \"\$github_token\" ]]; then
  git_update+=(
    -c \"url.https://x-access-token:\${github_token}@github.com/.insteadOf=https://github.com/\"
  )
fi
HOME=\"\$git_config_home\" XDG_CONFIG_HOME=\"\$git_config_home/.config\" \"\${git_update[@]}\" submodule update --init \
  deps/brpc-nofdb \
  deps/rocksdb-nofdb \
  deps/spdk-nofdb \
  deps/ycsb-nofdb
git submodule status \
  deps/brpc-nofdb \
  deps/rocksdb-nofdb \
  deps/spdk-nofdb \
  deps/ycsb-nofdb
"
}

smoke_sync_t7b_nof_engine_sources() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo
  repo="$(cloudlab_remote_repo)"

  local -a sync_paths=(
    setup/nofdb/smoke/config.cloudlab
    setup/evaluation/spdk/spdk_common.sh
    test/nofdb/verification/smoke/config.cloudlab
    test/nofdb/verification/smoke/prepare_nof_smoke_env.sh
    test/nofdb/verification/smoke/prepare_nof_targets.sh
    test/nofdb/verification/smoke/run_nof_engine_compare.sh
    deps/rocksdb-nofdb/db/nofdb
    deps/rocksdb-nofdb/include/rocksdb
  )

  local path
  for path in "${sync_paths[@]}"; do
    [[ -e "$repo_root/$path" ]] || smoke_fail "missing local T7B sync path: $repo_root/$path"
  done

  local control_host="${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}"
  local -a hosts=()
  hosts+=("$build_host")
  if [[ "$control_host" != "$build_host" ]]; then
    hosts+=("$control_host")
  fi

  cloudlab_ssh_opts_array
  local host
  for host in "${hosts[@]}"; do
    cloudlab_log "syncing minimal T7B NoF engine source closure to $host:$repo"
    COPYFILE_DISABLE=1 LC_ALL=C tar --no-xattrs -C "$repo_root" \
      --exclude='__pycache__' \
      --exclude='*.pyc' \
      --exclude='.git' \
      -cf - "${sync_paths[@]}" |
      ssh "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_target "$host")" \
        "mkdir -p $(cloudlab_q "$repo") && LC_ALL=C tar -C $(cloudlab_q "$repo") -xf -"
  done
}

smoke_sync_queued_nofdb_sources() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo
  repo="$(cloudlab_remote_repo)"

  local -a sync_paths=(
    setup/evaluation
    setup/nofdb
    test/nofdb
    src/rpc/brpc
    deps/rocksdb-nofdb/CMakeLists.txt
    deps/rocksdb-nofdb/cmake
    deps/rocksdb-nofdb/db/impl_change
    deps/rocksdb-nofdb/db/nofdb
    deps/rocksdb-nofdb/include/rocksdb
    deps/ycsb-nofdb
  )

  local path
  for path in "${sync_paths[@]}"; do
    [[ -e "$repo_root/$path" ]] || smoke_fail "missing local local-owner NoFDB sync path: $repo_root/$path"
  done

  local control_host="${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}"
  local -a hosts=()
  hosts+=("$build_host")
  if [[ "$control_host" != "$build_host" ]]; then
    hosts+=("$control_host")
  fi

  cloudlab_ssh_opts_array
  local host
  for host in "${hosts[@]}"; do
    cloudlab_log "syncing local-owner NoFDB source closure to $host:$repo"
    COPYFILE_DISABLE=1 LC_ALL=C tar --no-xattrs -C "$repo_root" \
      --exclude='__pycache__' \
      --exclude='*.pyc' \
      --exclude='.git' \
      --exclude='*/.git' \
      --exclude='build' \
      --exclude='*/build' \
      --exclude='CMakeFiles' \
      --exclude='*/CMakeFiles' \
      --exclude='CMakeCache.txt' \
      -cf - "${sync_paths[@]}" |
      ssh "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_target "$host")" \
        "mkdir -p $(cloudlab_q "$repo") && LC_ALL=C tar -C $(cloudlab_q "$repo") -xf -"
  done
}

smoke_configure_remote_read_kv_cache() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local mode value repo header
  mode="$(cloudlab_scalar NOFDB_EVAL_READ_KV_CACHE_MODE default)"
  case "$mode" in
    default|"")
      return 0
      ;;
    disabled)
      value=false
      ;;
    enabled)
      value=true
      ;;
    *)
      smoke_fail "NOFDB_EVAL_READ_KV_CACHE_MODE must be default, disabled, or enabled, got $mode"
      ;;
  esac
  repo="$(cloudlab_remote_repo)"
  header="$(cloudlab_scalar NOFDB_SMOKE_NOFDB_CONFIG_HEADER "${repo}/deps/rocksdb-nofdb/db/nofdb/nofdb_config_default.h")"
  cloudlab_ssh_bash "$build_host" "
set -euo pipefail
header=$(cloudlab_q "$header")
value=$(cloudlab_q "$value")
python3 - \"\$header\" \"\$value\" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
value = sys.argv[2]
text = path.read_text()
pattern = r'constexpr static bool enable_read_kv_cache = (true|false);'
replacement = f'constexpr static bool enable_read_kv_cache = {value};'
new_text, count = re.subn(pattern, replacement, text)
if count != 1:
    raise SystemExit(f'failed to update enable_read_kv_cache in {path}: matches={count}')
path.write_text(new_text)
print(replacement)
PY
"
}

smoke_configure_remote_read_path_latency_monitor() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local mode value repo header
  mode="$(cloudlab_scalar NOFDB_EVAL_READ_PATH_LATENCY_MONITOR disabled)"
  case "$mode" in
    disabled|0|false|FALSE|no|NO|off|OFF|"")
      value=false
      ;;
    enabled|1|true|TRUE|yes|YES|on|ON)
      value=true
      ;;
    *)
      smoke_fail "NOFDB_EVAL_READ_PATH_LATENCY_MONITOR must be enabled or disabled, got $mode"
      ;;
  esac
  repo="$(cloudlab_remote_repo)"
  header="$(cloudlab_scalar NOFDB_SMOKE_NOFDB_CONFIG_HEADER "${repo}/deps/rocksdb-nofdb/db/nofdb/nofdb_config_default.h")"
  cloudlab_ssh_bash "$build_host" "
set -euo pipefail
header=$(cloudlab_q "$header")
value=$(cloudlab_q "$value")
python3 - \"\$header\" \"\$value\" <<'PY'
import pathlib
import re
import sys

path = pathlib.Path(sys.argv[1])
value = sys.argv[2]
text = path.read_text()
pattern = r'constexpr static bool enable_read_path_latency_monitor = (true|false);'
replacement = f'constexpr static bool enable_read_path_latency_monitor = {value};'
new_text, count = re.subn(pattern, replacement, text)
if count != 1:
    raise SystemExit(f'failed to update enable_read_path_latency_monitor in {path}: matches={count}')
path.write_text(new_text)
print(replacement)
PY
"
}

smoke_ensure_spdk_nofdb_build() {
  local build_host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo setup_base spdk_root fio_root fio_archive_url spdk_repo_url spdk_ref
  repo="$(cloudlab_remote_repo)"
  setup_base="$(cloudlab_scalar NOFDB_EVAL_SETUP_BASE "${NOFDB_EVAL_HOME}")"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  fio_root="$(cloudlab_scalar NOFDB_EVAL_FIO_ROOT "${setup_base}/fio-fio-3.37")"
  fio_archive_url="$(cloudlab_scalar NOFDB_EVAL_FIO_ARCHIVE_URL "https://github.com/axboe/fio/archive/refs/tags/fio-3.37.zip")"
  spdk_repo_url="$(cloudlab_scalar NOFDB_EVAL_SPDK_REPO_URL "https://github.com/nofdb/spdk-nofdb.git")"
  spdk_ref="$(cloudlab_scalar NOFDB_EVAL_SPDK_REF "nofdb-v24.05")"

  cloudlab_ssh_bash "$build_host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
setup_base=$(cloudlab_q "$setup_base")
spdk_root=$(cloudlab_q "$spdk_root")
fio_root=$(cloudlab_q "$fio_root")
fio_archive_url=$(cloudlab_q "$fio_archive_url")
spdk_repo_url=$(cloudlab_q "$spdk_repo_url")
spdk_ref=$(cloudlab_q "$spdk_ref")
required_outputs=(
  \"\$spdk_root/build/examples/nvmf\"
  \"\$spdk_root/build/bin/spdk_nvme_perf\"
  \"\$spdk_root/build/fio/spdk_nvme\"
  \"\$spdk_root/build/fio/spdk_bdev\"
  \"\$spdk_root/build/lib/pkgconfig/spdk_nvme.pc\"
  \"\$spdk_root/build/lib/pkgconfig/spdk_env_dpdk.pc\"
  \"\$spdk_root/build/lib/pkgconfig/spdk_syslibs.pc\"
)
missing=0
for output in \"\${required_outputs[@]}\"; do
  [[ -e \"\$output\" ]] || missing=1
done
if [[ \"\$missing\" -eq 0 ]]; then
  echo \"[spdk-build] required outputs already exist under \$spdk_root\"
  exit 0
fi
echo \"[spdk-build] missing required outputs under \$spdk_root; building SPDK\"
NOFDB_EVAL_SETUP_BASE=\"\$setup_base\" \
NOFDB_EVAL_REMOTE_REPO=\"\$repo\" \
NOFDB_EVAL_SPDK_ROOT=\"\$spdk_root\" \
NOFDB_EVAL_FIO_ROOT=\"\$fio_root\" \
NOFDB_EVAL_FIO_ARCHIVE_URL=\"\$fio_archive_url\" \
NOFDB_EVAL_SPDK_REPO_URL=\"\$spdk_repo_url\" \
NOFDB_EVAL_SPDK_REF=\"\$spdk_ref\" \
  bash \"\$repo/setup/evaluation/spdk/build_spdk_fio.sh\"
"
}

smoke_sync_spdk_runtime_to_servers() {
  local source_host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo spdk_root internal_key target_ips_q target_ip source_ip i
  repo="$(cloudlab_remote_repo)"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "${repo}/deps/spdk-nofdb")"
  internal_key="$(cloudlab_scalar NOFDB_SMOKE_INTERNAL_KEY "/users/${NOFDB_EVAL_USER}/.ssh/nofdb_internal_ed25519")"
  source_ip=""
  for i in "${!NOFDB_EVAL_NODES[@]}"; do
    if [[ "${NOFDB_EVAL_NODES[$i]}" == "$source_host" ]]; then
      source_ip="${NOFDB_EVAL_NODE_INTERNAL_IPS[$i]}"
      break
    fi
  done

  target_ips_q=""
  for target_ip in "${NOFDB_EVAL_SERVER_IPS[@]}"; do
    cloudlab_require_internal_test_ip "$target_ip" "SPDK runtime sync target"
    target_ips_q+=" $(cloudlab_q "$target_ip")"
  done

  cloudlab_ssh_bash "$source_host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
spdk_root=$(cloudlab_q "$spdk_root")
internal_key=$(cloudlab_q "$internal_key")
source_label=$(cloudlab_q "$source_host")
source_ip=$(cloudlab_q "$source_ip")
target_user=$(cloudlab_q "$NOFDB_EVAL_USER")
connect_timeout=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SSH_CONNECT_TIMEOUT_SECONDS 10)")
alive_interval=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SSH_SERVER_ALIVE_INTERVAL_SECONDS 30)")
alive_count=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SSH_SERVER_ALIVE_COUNT_MAX 6)")
target_ips=($target_ips_q)

required_paths=(
  \"\$repo/setup/evaluation/spdk/spdk_common.sh\"
  \"\$spdk_root/scripts/rpc.py\"
  \"\$spdk_root/scripts/setup.sh\"
  \"\$spdk_root/build/examples/nvmf\"
  \"\$spdk_root/build/lib/pkgconfig/spdk_nvme.pc\"
  \"\$spdk_root/build/lib/pkgconfig/spdk_env_dpdk.pc\"
  \"\$spdk_root/build/lib/pkgconfig/spdk_syslibs.pc\"
)
for required_path in \"\${required_paths[@]}\"; do
  [[ -e \"\$required_path\" ]] || {
    echo \"[spdk-runtime-sync] missing source runtime path: \$required_path\" >&2
    exit 70
  }
done
[[ -r \"\$internal_key\" ]] || {
  echo \"[spdk-runtime-sync] missing internal SSH key: \$internal_key\" >&2
  exit 71
}

spdk_rel=\"\${spdk_root#\"\$repo\"/}\"
[[ \"\$spdk_rel\" != \"\$spdk_root\" && -n \"\$spdk_rel\" ]] || {
  echo \"[spdk-runtime-sync] SPDK root must be inside repo: \$spdk_root\" >&2
  exit 72
}

ssh_base=(
  ssh
  -i \"\$internal_key\"
  -o BatchMode=yes
  -o StrictHostKeyChecking=yes
  -o ConnectTimeout=\"\$connect_timeout\"
  -o ServerAliveInterval=\"\$alive_interval\"
  -o ServerAliveCountMax=\"\$alive_count\"
)
rsync_ssh=\"ssh -i \$internal_key -o BatchMode=yes -o StrictHostKeyChecking=yes -o ConnectTimeout=\$connect_timeout -o ServerAliveInterval=\$alive_interval -o ServerAliveCountMax=\$alive_count\"

for target_ip in \"\${target_ips[@]}\"; do
  if [[ -n \"\$source_ip\" && \"\$target_ip\" == \"\$source_ip\" ]]; then
    echo \"[spdk-runtime-sync] skip self target \$target_user@\$target_ip from \$source_label\"
    continue
  fi
  target=\"\$target_user@\$target_ip\"
  echo \"[spdk-runtime-sync] \$source_label -> \$target:\$repo\"
  \"\${ssh_base[@]}\" \"\$target\" \"mkdir -p $(cloudlab_q "${repo}/setup/evaluation") $(cloudlab_q "$(dirname "$spdk_root")")\"
  if command -v rsync >/dev/null 2>&1 && \"\${ssh_base[@]}\" \"\$target\" 'command -v rsync >/dev/null 2>&1'; then
    rsync -a --delete --exclude='__pycache__/' --exclude='*.pyc' \
      -e \"\$rsync_ssh\" \"\$repo/setup/evaluation/spdk/\" \"\$target:\$repo/setup/evaluation/spdk/\"
    rsync -a --delete --exclude='__pycache__/' --exclude='*.pyc' \
      -e \"\$rsync_ssh\" \"\$spdk_root/\" \"\$target:\$spdk_root/\"
  else
    tar -C \"\$repo\" -cf - setup/evaluation/spdk \"\$spdk_rel\" |
      \"\${ssh_base[@]}\" \"\$target\" \"mkdir -p $(cloudlab_q "$repo") && cd $(cloudlab_q "$repo") && tar -xf -\"
  fi
done
"
}

smoke_run_nof_engine_smoke_perf_stage() {
  local stage="nofdb_t3_nof_engine_smoke_perf"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  mkdir -p "$NOFDB_EVAL_RAW_DIR"
  "$repo_root/setup/evaluation/check_global_policy.sh" --config "$config_path"
  smoke_build_nof_tests | tee "$NOFDB_EVAL_RAW_DIR/nof_tests_build.txt"
  cloudlab_prepare_stage "$stage"

  smoke_cleanup_nof_targets() {
    cloudlab_optional_remote_command NOFDB_EVAL_CLEANUP_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" || true
  }
  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    trap smoke_cleanup_nof_targets EXIT
  fi
  "$repo_root/setup/evaluation/install_internal_ssh_key.sh" --config "$config_path" |
    tee "$NOFDB_EVAL_RAW_DIR/internal_ssh_key_setup.txt"
  smoke_sync_spdk_runtime_to_servers "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" 2>&1 |
    tee "$NOFDB_EVAL_RAW_DIR/spdk_runtime_sync.txt"
  cloudlab_optional_remote_command NOFDB_EVAL_CLEANUP_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" || true
  cloudlab_optional_remote_command NOFDB_EVAL_PREPARE_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}"

  local repo remote_script
  repo="$(cloudlab_remote_repo)"
  remote_script="${repo}/test/nofdb/verification/smoke/run_nof_engine_compare.sh"
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
remote_script=$(cloudlab_q "$remote_script")
remote_stage=$(cloudlab_q "$remote_stage")
[[ -f \"\$remote_script\" ]] || { echo \"missing NoF engine script: \$remote_script\" >&2; exit 50; }
NOFDB_NOF_ENGINE_DURATION_SECONDS=20 \
NOFDB_NOF_ENGINE_SIZES=4096 \
NOFDB_NOF_ENGINE_PATTERNS='write read' \
NOFDB_NOF_ENGINE_QUEUE_DEPTHS='1 2 4 8' \
NOFDB_NOF_ENGINE_CORE_MASKS='0x4 0xc' \
NOFDB_NOF_ENGINE_GROUPS='raw_local raw_remote1 raw_remote2 prepared_replicated' \
NOFDB_NOF_ENGINE_OUTPUT_ROOT=\"\$remote_stage\" \
bash \"\$remote_script\" $(cloudlab_q "$NOFDB_EVAL_RUN_ID")
"

  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    smoke_cleanup_nof_targets
    trap - EXIT
    cloudlab_collect_stage_outputs "prepare_nof_targets"
  fi
  cloudlab_collect_stage_outputs "$stage"
}

smoke_run_t7b_large_block_nof_engine_stage() {
  local stage="nofdb_t7b_large_block_ioengine"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  mkdir -p "$NOFDB_EVAL_RAW_DIR"
  "$repo_root/setup/evaluation/check_global_policy.sh" --config "$config_path"
  smoke_sync_t7b_nof_engine_sources 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/t7b_source_sync.txt"
  smoke_build_nof_tests | tee "$NOFDB_EVAL_RAW_DIR/t7b_nof_tests_build.txt"
  cloudlab_prepare_stage "$stage"

  smoke_cleanup_nof_targets() {
    cloudlab_optional_remote_command NOFDB_EVAL_CLEANUP_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" || true
  }
  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    trap smoke_cleanup_nof_targets EXIT
  fi
  "$repo_root/setup/evaluation/install_internal_ssh_key.sh" --config "$config_path" |
    tee "$NOFDB_EVAL_RAW_DIR/t7b_internal_ssh_key_setup.txt"
  smoke_sync_spdk_runtime_to_servers "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" 2>&1 |
    tee "$NOFDB_EVAL_RAW_DIR/t7b_spdk_runtime_sync.txt"
  cloudlab_optional_remote_command NOFDB_EVAL_CLEANUP_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" || true
  cloudlab_optional_remote_command NOFDB_EVAL_PREPARE_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}"

  local repo remote_script
  repo="$(cloudlab_remote_repo)"
  remote_script="${repo}/test/nofdb/verification/smoke/run_nof_engine_compare.sh"
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
remote_script=$(cloudlab_q "$remote_script")
remote_stage=$(cloudlab_q "$remote_stage")
[[ -f \"\$remote_script\" ]] || { echo \"missing NoF engine script: \$remote_script\" >&2; exit 50; }
NOFDB_NOF_ENGINE_DURATION_SECONDS=20 \
NOFDB_NOF_ENGINE_SIZES=67108864 \
NOFDB_NOF_ENGINE_PATTERNS='write read' \
NOFDB_NOF_ENGINE_QUEUE_DEPTHS='1 2 4 8' \
NOFDB_NOF_ENGINE_CORE_MASKS='0x4' \
NOFDB_NOF_ENGINE_GROUPS='raw_local raw_remote1 raw_remote2 prepared_replicated' \
NOFDB_NOF_ENGINE_HUGEMEM_MB=4096 \
NOFDB_NOF_ENGINE_OUTPUT_ROOT=\"\$remote_stage\" \
bash \"\$remote_script\" $(cloudlab_q "$NOFDB_EVAL_RUN_ID")
"

  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    smoke_cleanup_nof_targets
    trap - EXIT
    cloudlab_collect_stage_outputs "prepare_nof_targets"
  fi
  cloudlab_collect_stage_outputs "$stage"
}

smoke_run_t6_background_module_stage() {
  local stage="nofdb_t6_background_module"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  mkdir -p "$NOFDB_EVAL_RAW_DIR"
  "$repo_root/setup/evaluation/check_global_policy.sh" --config "$config_path"
  smoke_sync_build_submodules 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/t6_build_submodule_sync.txt"
  smoke_install_common_build_deps 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/t6_common_build_deps.txt"
  smoke_ensure_spdk_nofdb_build 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/t6_spdk_nofdb_build.txt"
  smoke_build_nofdb_background_module_test 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/t6_background_module_build.txt"
  cloudlab_prepare_stage "$stage"

  smoke_cleanup_nof_targets() {
    cloudlab_optional_remote_command NOFDB_EVAL_CLEANUP_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" || true
  }
  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    trap smoke_cleanup_nof_targets EXIT
  fi
  "$repo_root/setup/evaluation/install_internal_ssh_key.sh" --config "$config_path" |
    tee "$NOFDB_EVAL_RAW_DIR/t6_internal_ssh_key_setup.txt"
  smoke_sync_spdk_runtime_to_servers "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" 2>&1 |
    tee "$NOFDB_EVAL_RAW_DIR/t6_spdk_runtime_sync.txt"
  cloudlab_optional_remote_command NOFDB_EVAL_CLEANUP_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" || true
  cloudlab_optional_remote_command NOFDB_EVAL_PREPARE_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}"

  local binary server_threads records_per_epoch value_size epoch_count compaction_prepare_epochs
  local metadata_commit_count duration_seconds timeout_seconds depths memtable_target_size_bytes
  binary="$(smoke_nofdb_background_module_binary)"
  server_threads="${NOFDB_EVAL_SERVER_THREAD_SWEEP[0]}"
  records_per_epoch="$(cloudlab_scalar NOFDB_EVAL_T6_RECORDS_PER_EPOCH 65536)"
  value_size="$(cloudlab_scalar NOFDB_EVAL_T6_VALUE_SIZE "${NOFDB_EVAL_KV_SIZE:-1024}")"
  epoch_count="$(cloudlab_scalar NOFDB_EVAL_T6_EPOCH_COUNT 4)"
  compaction_prepare_epochs="$(cloudlab_scalar NOFDB_EVAL_T6_COMPACTION_PREPARE_EPOCHS 48)"
  metadata_commit_count="$(cloudlab_scalar NOFDB_EVAL_T6_METADATA_COMMIT_COUNT 16)"
  duration_seconds="$(cloudlab_scalar NOFDB_EVAL_T6_DURATION_SECONDS 20)"
  timeout_seconds="$(cloudlab_scalar NOFDB_EVAL_T6_TIMEOUT_SECONDS 240)"
  depths="$(cloudlab_scalar NOFDB_EVAL_T6_DEPTHS "1,2,4")"
  memtable_target_size_bytes="$(cloudlab_scalar NOFDB_EVAL_NOFDB_MEMTABLE_TARGET_SIZE_BYTES "$((64 * 1024 * 1024))")"

  local repo
  repo="$(cloudlab_remote_repo)"
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
ulimit -HSn 999999
binary=$(cloudlab_q "$binary")
remote_stage=$(cloudlab_q "$remote_stage")
remote_db_root=$(cloudlab_q "$NOFDB_EVAL_REMOTE_DB_PATH")
server_threads=$(cloudlab_q "$server_threads")
records_per_epoch=$(cloudlab_q "$records_per_epoch")
value_size=$(cloudlab_q "$value_size")
epoch_count=$(cloudlab_q "$epoch_count")
compaction_prepare_epochs=$(cloudlab_q "$compaction_prepare_epochs")
metadata_commit_count=$(cloudlab_q "$metadata_commit_count")
duration_seconds=$(cloudlab_q "$duration_seconds")
timeout_seconds=$(cloudlab_q "$timeout_seconds")
depths=$(cloudlab_q "$depths")
memtable_target_size_bytes=$(cloudlab_q "$memtable_target_size_bytes")
mkdir -p \"\$remote_stage/client\"
[[ -x \"\$binary\" ]] || { echo \"missing T6 background module binary: \$binary\" >&2; exit 60; }
cleanup_t6_subtest_processes() {
  local subtest=\"\$1\"
  local db_path=\"\$2\"
  local pids=()
  local pid args
  while read -r pid args; do
    [[ -n \"\$pid\" ]] || continue
    if [[ \"\$args\" == *\"\$binary\"* &&
          \"\$args\" == *\"--subtest \$subtest\"* &&
          \"\$args\" == *\"--db_path \$db_path\"* ]]; then
      pids+=(\"\$pid\")
    fi
  done < <(ps -eo pid=,args=)
  if (( \${#pids[@]} > 0 )); then
    sudo kill -TERM \"\${pids[@]}\" 2>/dev/null || true
    sleep 2
    sudo kill -KILL \"\${pids[@]}\" 2>/dev/null || true
  fi
}
for subtest in t6a t6b t6c t6d t6e t6f; do
  db_path=\"\$remote_db_root/background_module_\$subtest\"
  sudo -E rm -rf \"\$db_path\"
  sudo -E mkdir -p \"\$db_path\"
  log=\"\$remote_stage/client/\${subtest}.log\"
  echo \"running \$subtest\" | tee \"\$log\"
  set +e
  setsid timeout --kill-after=5s \"\$((timeout_seconds + 30))s\" \
    sudo -E bash -lc 'ulimit -l unlimited; exec \"\$@\"' bash \"\$binary\" \
      --subtest \"\$subtest\" \
      --db_path \"\$db_path\" \
      --threads \"\$server_threads\" \
      --wal_buffer_size $(cloudlab_q "$NOFDB_EVAL_WAL_BUFFER_SIZE") \
      --whoami 0 \
      --memtable_target_size_bytes \"\$memtable_target_size_bytes\" \
      --records_per_epoch \"\$records_per_epoch\" \
      --value_size \"\$value_size\" \
      --epoch_count \"\$epoch_count\" \
      --compaction_prepare_epochs \"\$compaction_prepare_epochs\" \
      --metadata_commit_count \"\$metadata_commit_count\" \
      --duration_seconds \"\$duration_seconds\" \
      --timeout_seconds \"\$timeout_seconds\" \
      --depths \"\$depths\" \
      --force_fresh 1 >>\"\$log\" 2>&1
  rc=\$?
  set -e
  if [[ \"\$rc\" -ne 0 ]]; then
    cleanup_t6_subtest_processes \"\$subtest\" \"\$db_path\"
    exit \"\$rc\"
  fi
  cleanup_t6_subtest_processes \"\$subtest\" \"\$db_path\"
done
"

  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    smoke_cleanup_nof_targets
    trap - EXIT
    cloudlab_collect_stage_outputs "prepare_nof_targets"
  fi
  cloudlab_collect_stage_outputs "$stage"
}

smoke_run_recovery_stage() {
  local saved_db_path saved_force_fresh saved_reset_db_path
  saved_db_path="$NOFDB_EVAL_REMOTE_DB_PATH"
  saved_force_fresh="$(cloudlab_scalar NOFDB_EVAL_NOFDB_FORCE_FRESH 1)"
  saved_reset_db_path="$(cloudlab_scalar NOFDB_EVAL_NOFDB_RESET_DB_PATH 1)"

  NOFDB_EVAL_REMOTE_DB_PATH="${saved_db_path%/}/t4_recovery"
  NOFDB_EVAL_NOFDB_FORCE_FRESH=1
  NOFDB_EVAL_NOFDB_RESET_DB_PATH=1
  smoke_run_ycsb_queued_stage "nofdb_t4_recovery_fresh"

  NOFDB_EVAL_NOFDB_FORCE_FRESH=0
  NOFDB_EVAL_NOFDB_RESET_DB_PATH=0
  smoke_run_ycsb_queued_stage "nofdb_t4_recovery_reopen"

  NOFDB_EVAL_REMOTE_DB_PATH="$saved_db_path"
  NOFDB_EVAL_NOFDB_FORCE_FRESH="$saved_force_fresh"
  NOFDB_EVAL_NOFDB_RESET_DB_PATH="$saved_reset_db_path"
}

smoke_run_ycsb_queued_stage() {
  local stage="${1:-nofdb_queued}"

  mkdir -p "$NOFDB_EVAL_RAW_DIR" "$NOFDB_EVAL_NORMALIZED_DIR" "$NOFDB_EVAL_METRICS_DIR"
  "$repo_root/setup/evaluation/check_global_policy.sh" --config "$config_path"
  smoke_sync_queued_nofdb_sources 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/queued_source_sync.txt"
  smoke_install_common_build_deps 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/common_build_deps.txt"
  smoke_ensure_spdk_nofdb_build 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/spdk_nofdb_build.txt"
  smoke_configure_remote_read_kv_cache 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/read_kv_cache_config.txt"
  smoke_configure_remote_read_path_latency_monitor 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/read_path_latency_monitor_config.txt"
  smoke_build_rocksdb_nofdb 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/rocksdb_nofdb_build.txt"
  smoke_build_ycsb_queued 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/ycsb_queued_build.txt"
  smoke_verify_ycsb_queued_build_profile 2>&1 | tee "$NOFDB_EVAL_RAW_DIR/ycsb_queued_profile_check.txt"

  cloudlab_prepare_stage "$stage"
  cloudlab_kill_ycsb
  cloudlab_kill_nofdb
  smoke_assert_no_nofdb_server_processes | tee "$NOFDB_EVAL_RAW_DIR/no_nofdb_server_check.txt"

  smoke_cleanup_nof_targets() {
    cloudlab_optional_remote_command NOFDB_EVAL_CLEANUP_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" || true
  }
  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    trap smoke_cleanup_nof_targets EXIT
  fi
  "$repo_root/setup/evaluation/install_internal_ssh_key.sh" --config "$config_path" |
    tee "$NOFDB_EVAL_RAW_DIR/internal_ssh_key_setup.txt"
  smoke_sync_spdk_runtime_to_servers "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" 2>&1 |
    tee "$NOFDB_EVAL_RAW_DIR/spdk_runtime_sync.txt"
  cloudlab_optional_remote_command NOFDB_EVAL_PREPARE_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}"
  smoke_assert_no_nofdb_server_processes | tee "$NOFDB_EVAL_RAW_DIR/no_nofdb_server_after_prepare.txt"

  local remote_stage kv_size record_count operation_count
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  kv_size="${NOFDB_EVAL_KV_SIZES[0]}"
  record_count="$NOFDB_EVAL_RECORD_COUNT"
  operation_count="$NOFDB_EVAL_OPERATION_COUNT"

  local key_overhead field_count field_length ycsb_bin
  key_overhead="$(cloudlab_scalar NOFDB_EVAL_KEY_OVERHEAD 24)"
  field_count="$(cloudlab_scalar NOFDB_EVAL_FIELD_COUNT 1)"
  field_length=$((kv_size - key_overhead))
  [[ "$field_length" -ge 1 ]] || smoke_fail "kv size $kv_size is too small for key overhead $key_overhead"
  ycsb_bin="$(smoke_ycsb_queued_binary)"

  local monitor_script="${remote_stage}/tools/process_cpu_monitor.sh"
  local local_monitor="${NOFDB_EVAL_REPO_ROOT}/test/nofdb/common/process_cpu_monitor.sh"
  local spdk_bdev_monitor_script="${remote_stage}/tools/spdk_bdev_iostat_monitor.sh"
  local local_spdk_bdev_monitor="${NOFDB_EVAL_REPO_ROOT}/test/nofdb/common/spdk_bdev_iostat_monitor.sh"
  [[ -f "$local_monitor" ]] || smoke_fail "missing process monitor: $local_monitor"
  [[ -f "$local_spdk_bdev_monitor" ]] || smoke_fail "missing SPDK bdev monitor: $local_spdk_bdev_monitor"
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "mkdir -p $(cloudlab_q "$remote_stage/tools") $(cloudlab_q "$remote_stage/client")"
  cloudlab_scp_to "$NOFDB_EVAL_CLIENT" "$local_monitor" "$monitor_script"
  local server
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    cloudlab_ssh_bash "$server" "mkdir -p $(cloudlab_q "$remote_stage/tools")"
    cloudlab_scp_to "$server" "$local_spdk_bdev_monitor" "$spdk_bdev_monitor_script"
  done

  local max_seconds interval_seconds diag_level request_trace trace_sample_rate trace_max_events cpu_monitor_enabled
  local direct_sudo_enabled load_only load_seconds runtime_seconds case_timeout_seconds force_fresh async_backend reset_db_path memtable_target_size_bytes
  max_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_CPU_MONITOR_MAX_SECONDS 600)"
  interval_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_CPU_MONITOR_INTERVAL_SECONDS 1)"
  cpu_monitor_enabled="$(cloudlab_scalar NOFDB_EVAL_NOFDB_CPU_MONITOR 1)"
  diag_level="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAG_LEVEL off)"
  request_trace="$(cloudlab_scalar NOFDB_EVAL_NOFDB_REQUEST_TRACE 0)"
  trace_sample_rate="$(cloudlab_scalar NOFDB_EVAL_NOFDB_REQUEST_TRACE_SAMPLE_RATE 1000)"
  trace_max_events="$(cloudlab_scalar NOFDB_EVAL_NOFDB_REQUEST_TRACE_MAX_EVENTS 200000)"
  direct_sudo_enabled="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIRECT_SUDO "$(cloudlab_scalar NOFDB_EVAL_NOFDB_SERVER_SUDO 0)")"
  load_only="$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOAD_ONLY 0)"
  load_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOAD_SECONDS 20)"
  runtime_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_RUNTIME_SECONDS 20)"
  case_timeout_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIRECT_CASE_TIMEOUT_SECONDS "$((load_seconds + runtime_seconds + 180))")"
  force_fresh="$(cloudlab_scalar NOFDB_EVAL_NOFDB_FORCE_FRESH 1)"
  reset_db_path="$(cloudlab_scalar NOFDB_EVAL_NOFDB_RESET_DB_PATH 1)"
  memtable_target_size_bytes="$(cloudlab_scalar NOFDB_EVAL_NOFDB_MEMTABLE_TARGET_SIZE_BYTES 0)"
  async_backend="$(cloudlab_scalar NOFDB_EVAL_NOFDB_ASYNC_BACKEND local_owner)"
  [[ "$async_backend" == "local_owner" ]] || smoke_fail "local-owner smoke only supports local owner backend, got $async_backend"
  local spdk_monitor_seconds spdk_monitor_interval_seconds
  spdk_monitor_seconds="$case_timeout_seconds"
  spdk_monitor_interval_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_SPDK_BDEV_MONITOR_INTERVAL_SECONDS 1)"

  local workload workload_file server_threads client_threads iodepth round db_path export_log ioengine_csv diag_json client_log cache_mode
  cache_mode="$(cloudlab_scalar NOFDB_EVAL_READ_KV_CACHE_MODE default)"
  for workload in "${NOFDB_EVAL_WORKLOADS[@]}"; do
    workload_file="$(cloudlab_ycsb_workload_file "$workload")"
    for server_threads in "${NOFDB_EVAL_SERVER_THREAD_SWEEP[@]}"; do
      for client_threads in "${NOFDB_EVAL_CLIENT_THREAD_SWEEP[@]}"; do
        for iodepth in "${NOFDB_EVAL_NOFDB_ASYNC_IODEPTH_SWEEP[@]}"; do
      round="workload-${workload}_cache-${cache_mode}_kv-${kv_size}_owners-${server_threads}_ct-${client_threads}_iodepth-${iodepth}_backend_${async_backend}"
      db_path="${NOFDB_EVAL_REMOTE_DB_PATH}/local_owner_${workload}_cache${cache_mode}_owners${server_threads}_ct${client_threads}_iodepth${iodepth}"
      export_log="$remote_stage/client/${round}.export.log"
      ioengine_csv="$remote_stage/client/${round}.ioengine.csv"
      diag_json="$remote_stage/client/${round}.nofdb_diag.json"
      client_log="$remote_stage/client/${round}.log"
      smoke_log "running local-owner NoFDB case: $round"

      local start_monitor_rc
      set +e
      smoke_start_spdk_bdev_monitors "$remote_stage" "$round" "$spdk_monitor_seconds" "$spdk_monitor_interval_seconds"
      start_monitor_rc=$?
      set -e
      if [[ "$start_monitor_rc" -ne 0 ]]; then
        smoke_stop_spdk_bdev_monitors "$remote_stage" "$round"
        return "$start_monitor_rc"
      fi
      local case_rc
      set +e
      cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
ulimit -HSn 999999
monitor_script=$(cloudlab_q "$monitor_script")
csv_file=$(cloudlab_q "$remote_stage/client/${round}_process_cpu.csv")
monitor_log=$(cloudlab_q "$remote_stage/client/${round}_process_cpu.log")
cpu_monitor_enabled=$(cloudlab_q "$cpu_monitor_enabled")
direct_sudo_enabled=$(cloudlab_q "$direct_sudo_enabled")
reset_db_path=$(cloudlab_q "$reset_db_path")
case_timeout_seconds=$(cloudlab_q "$case_timeout_seconds")
mkdir -p $(cloudlab_q "$remote_stage/client")
case \"\$direct_sudo_enabled\" in
  1|true|TRUE|yes|YES|on|ON)
    case \"\$reset_db_path\" in
      1|true|TRUE|yes|YES|on|ON)
        sudo -E rm -rf $(cloudlab_q "$db_path")
        ;;
    esac
    sudo -E mkdir -p $(cloudlab_q "$db_path")
    ycsb_cmd=(sudo -E bash -lc 'ulimit -l unlimited; exec \"\$@\"' bash $(cloudlab_q "$ycsb_bin"))
    ;;
  *)
    case \"\$reset_db_path\" in
      1|true|TRUE|yes|YES|on|ON)
        rm -rf $(cloudlab_q "$db_path")
        ;;
    esac
    mkdir -p $(cloudlab_q "$db_path")
    ycsb_cmd=($(cloudlab_q "$ycsb_bin"))
    ;;
esac
setsid timeout --kill-after=5s \"\${case_timeout_seconds}s\" \"\${ycsb_cmd[@]}\" \
  -db nofdb_local_owner \
  -threads $(cloudlab_q "$client_threads") \
  -async_iodepth $(cloudlab_q "$iodepth") \
  -P $(cloudlab_q "$workload_file") \
  -fieldlength $(cloudlab_q "$field_length") \
  -fieldcount $(cloudlab_q "$field_count") \
  -recordcount $(cloudlab_q "$record_count") \
  -operationcount $(cloudlab_q "$operation_count") \
  -load_only $(cloudlab_q "$load_only") \
  -load_seconds $(cloudlab_q "$load_seconds") \
  -runtime_seconds $(cloudlab_q "$runtime_seconds") \
  -wal_buffer_size $(cloudlab_q "$NOFDB_EVAL_WAL_BUFFER_SIZE") \
  -nofdb_thread_num $(cloudlab_q "$server_threads") \
  -nofdb_memtable_target_size_bytes $(cloudlab_q "$memtable_target_size_bytes") \
  -nofdb_whoami 0 \
  -nofdb_db_path $(cloudlab_q "$db_path") \
  -nofdb_force_fresh $(cloudlab_q "$force_fresh") \
  -nofdb_diag_export $(cloudlab_q "$diag_json") \
  -nofdb_diag_level $(cloudlab_q "$diag_level") \
  -nofdb_request_trace $(cloudlab_q "$request_trace") \
  -nofdb_request_trace_sample_rate $(cloudlab_q "$trace_sample_rate") \
  -nofdb_request_trace_max_events $(cloudlab_q "$trace_max_events") \
  -nofdb_ioengine_export $(cloudlab_q "$ioengine_csv") \
  -quiet true \
  -exportfile $(cloudlab_q "$export_log") \
  > $(cloudlab_q "$client_log") 2>&1 &
launcher_pid=\$!
monitor_target_pid=\"\$launcher_pid\"
for _ in 1 2 3 4 5 6 7 8 9 10; do
  ycsb_pid=\"\"
  for candidate_pid in \$(pgrep -f '[y]csb_nofdb_local_owner' | sort -nr); do
    candidate_comm=\"\$(cat \"/proc/\${candidate_pid}/comm\" 2>/dev/null || true)\"
    if [[ \"\$candidate_comm\" == \"ycsb_nofdb_loca\" ]]; then
      ycsb_pid=\"\$candidate_pid\"
      break
    fi
  done
  if [[ -n \"\$ycsb_pid\" ]]; then
    monitor_target_pid=\"\$ycsb_pid\"
    break
  fi
  kill -0 \"\$launcher_pid\" >/dev/null 2>&1 || break
  sleep 0.5
done
monitor_pid=\"\"
case \"\$cpu_monitor_enabled\" in
  1|true|TRUE|yes|YES|on|ON)
    bash \"\$monitor_script\" \"\$csv_file\" $(cloudlab_q "$max_seconds") \"\$monitor_target_pid\" $(cloudlab_q "$interval_seconds") > \"\$monitor_log\" 2>&1 &
    monitor_pid=\$!
    ;;
esac
set +e
wait \"\$launcher_pid\"
rc=\$?
sudo kill -TERM -- \"-\$launcher_pid\" >/dev/null 2>&1 || kill -TERM -- \"-\$launcher_pid\" >/dev/null 2>&1 || true
sleep 1
sudo kill -KILL -- \"-\$launcher_pid\" >/dev/null 2>&1 || kill -KILL -- \"-\$launcher_pid\" >/dev/null 2>&1 || true
if [[ -n \"\$monitor_pid\" ]]; then
  kill \"\$monitor_pid\" >/dev/null 2>&1 || true
  wait \"\$monitor_pid\" >/dev/null 2>&1 || true
fi
exit \"\$rc\"
"
      case_rc=$?
      set -e
      smoke_stop_spdk_bdev_monitors "$remote_stage" "$round"
      if [[ "$case_rc" -ne 0 ]]; then
        return "$case_rc"
      fi
        done
      done
    done
  done

  if [[ -n "${NOFDB_EVAL_CLEANUP_NOF_COMMAND:-}" ]]; then
    smoke_cleanup_nof_targets
    trap - EXIT
    cloudlab_collect_stage_outputs "prepare_nof_targets"
  fi
  cloudlab_verify_nofdb_post_cleanup | tee "$NOFDB_EVAL_RAW_DIR/post_cleanup_check.txt"
  cloudlab_collect_stage_outputs "$stage"

  local analysis_metrics_dir="$NOFDB_EVAL_METRICS_DIR"
  local analysis_figure_dir="$NOFDB_EVAL_FIGURE_DIR"
  case "$stage" in
    nofdb_opt13_read_path_*)
      analysis_metrics_dir="$NOFDB_EVAL_METRICS_DIR/$stage"
      analysis_figure_dir="$NOFDB_EVAL_FIGURE_DIR/$stage"
      ;;
  esac

  local analyze_args=(
    "$script_dir/queued_ycsb_analyze.py"
    --raw-dir "$NOFDB_EVAL_RAW_DIR"
    --metrics-dir "$analysis_metrics_dir"
    --figure-dir "$analysis_figure_dir"
    --stage "$stage"
  )
  case "$load_only" in
    1|true|TRUE|yes|YES|on|ON)
      ;;
    *)
      analyze_args+=(--require-read)
      ;;
  esac
  python3 "${analyze_args[@]}"
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(smoke_repo_root "$script_dir")"
config_path="$script_dir/config.cloudlab"
run_id=""
phase="s0"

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
    --phase)
      phase="$2"
      shift 2
      ;;
    --dry-run)
      phase="t1"
      shift
      ;;
    -h|--help)
      smoke_usage
      exit 0
      ;;
    *)
      smoke_fail "unknown argument: $1"
      ;;
  esac
done

[[ -f "$config_path" ]] || smoke_fail "config not found: $config_path"
if [[ -z "$run_id" ]]; then
  run_id="$(smoke_default_run_id)"
fi

source "$config_path"

export NOFDB_EVAL_REPO_ROOT="$repo_root"
export NOFDB_EVAL_EXPERIMENT_ID="nofdb_verification_smoke"
export NOFDB_EVAL_RUN_ID="$run_id"
export NOFDB_EVAL_TEST_DIR="$repo_root/test/nofdb/verification/smoke"
export NOFDB_EVAL_DATA_DIR="$repo_root/data/nofdb/verification/smoke"
export NOFDB_EVAL_PLOT_DIR="$repo_root/plot/nofdb/verification/smoke"
export NOFDB_EVAL_RAW_DIR="$NOFDB_EVAL_DATA_DIR/raw/$run_id"
export NOFDB_EVAL_NORMALIZED_DIR="$NOFDB_EVAL_DATA_DIR/normalized/$run_id"
export NOFDB_EVAL_METRICS_DIR="$NOFDB_EVAL_DATA_DIR/metrics/$run_id"
export NOFDB_EVAL_FIGURE_DIR="$NOFDB_EVAL_PLOT_DIR/figures/$run_id"
export NOFDB_EVAL_TABLE_DIR="$NOFDB_EVAL_PLOT_DIR/tables/$run_id"
export NOFDB_SMOKE_CONFIG_PATH="$config_path"

source "$repo_root/test/nofdb/common/cloudlab_common.sh"

phase="$(smoke_normalize_phase "$phase")"
smoke_apply_phase_defaults "$phase"
smoke_bind_nof_target_log_root
cloudlab_require_core_config
cloudlab_require_configured_server_ips
smoke_validate_node_policy
smoke_validate_workload_policy
smoke_validate_diagnostics_policy
smoke_validate_monitoring_policy
smoke_validate_paths

case "$phase" in
  t0)
    smoke_run_t0_static_checks
    ;;
  t1)
    smoke_log "T1 dry-run checks passed"
    smoke_print_s0_summary
    ;;
  t1-preflight)
    "$script_dir/s1_preflight.sh" --config "$config_path" --run-id "$run_id"
    ;;
  t2)
    smoke_run_build_profile_stage
    ;;
  t3)
    smoke_run_nof_engine_smoke_perf_stage
    ;;
  t7b)
    smoke_run_t7b_large_block_nof_engine_stage
    ;;
  t4)
    smoke_run_recovery_stage
    ;;
  t5)
    smoke_run_ycsb_queued_stage "nofdb_t5_single_owner"
    ;;
  t6)
    smoke_run_t6_background_module_stage
    smoke_run_ycsb_queued_stage "nofdb_t6_background"
    ;;
  t7)
    smoke_run_ycsb_queued_stage "nofdb_t7_formal_performance"
    ;;
  t7d)
    smoke_run_ycsb_queued_stage "nofdb_t7_diagnostic"
    ;;
  opt13-disabled)
    smoke_run_ycsb_queued_stage "nofdb_opt13_read_path_disabled"
    ;;
  opt13-enabled)
    smoke_run_ycsb_queued_stage "nofdb_opt13_read_path_enabled"
    ;;
  opt13-read-diag)
    smoke_run_ycsb_queued_stage "nofdb_opt13_read_path_diagnostic"
    ;;
  s2)
    smoke_run_nofdb_load_stage "nofdb_smoke" 0
    ;;
  s3)
    smoke_run_nofdb_load_stage "nofdb_s3_decomposition" 1
    ;;
  *)
    smoke_fail "unsupported phase: $phase"
    ;;
esac

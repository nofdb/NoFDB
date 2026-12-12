#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
RUN_PREFIX="${1:?usage: $0 RUN_PREFIX TRACE_CSV [RF_CSV]}"
TRACE_CSV="${2:?usage: $0 RUN_PREFIX TRACE_CSV [RF_CSV]}"
RF_CSV="${3:-}"
DRIVER_DIR="$SCRIPT_DIR/../../../data/evaluation/07_twitter_trace_workloads/drivers/$RUN_PREFIX"
CONFIG="$SCRIPT_DIR/config.retest_20260702_blobfs_poolB.cloudlab"
RUN_ID="${RUN_PREFIX}_blobfs_poolB_r01"
mkdir -p "$DRIVER_DIR"

ts() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

prepare_output_root() (
  local host seen
  local -a hosts=()
  source "$CONFIG"
  export NOFDB_EVAL_REPO_ROOT="$REPO_ROOT"
  source "$REPO_ROOT/test/evaluation/common/cloudlab_common.sh"
  hosts=("$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}")
  printf '[%s] prepare-output-root blobfs-poolB root=%s hosts=%s\n' "$(ts)" "$NOFDB_EVAL_OUTPUT_ROOT" "${hosts[*]}"
  mkdir -p "$NOFDB_EVAL_OUTPUT_ROOT"
  chmod 1777 "$NOFDB_EVAL_OUTPUT_ROOT" 2>/dev/null || true
  seen=""
  for host in "${hosts[@]}"; do
    case " $seen " in *" $host "*) continue ;; esac
    seen+=" $host"
    cloudlab_ssh_root_bash "$host" "mkdir -p $(cloudlab_q "$NOFDB_EVAL_OUTPUT_ROOT"); chmod 1777 $(cloudlab_q "$NOFDB_EVAL_OUTPUT_ROOT") 2>/dev/null || true"
  done
)

run_prewrite() {
  local round_id="$1"
  local log="$DRIVER_DIR/${round_id}.prewrite.log"
  case "${NOFDB_RETEST_SKIP_PREWRITE:-0}" in
    1|true|TRUE|yes|YES|on|ON)
      printf '[%s] prewrite skip blobfs-poolB round_id=%s reason=NOFDB_RETEST_SKIP_PREWRITE\n' "$(ts)" "$round_id"
      return 0
      ;;
  esac
  printf '[%s] prewrite start blobfs-poolB config=%s round_id=%s log=%s\n' "$(ts)" "$CONFIG" "$round_id" "$log"
  (cd "$REPO_ROOT"; NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME ./setup/evaluation/prewrite_devices.sh --config "$CONFIG" --round-id "$round_id") >"$log" 2>&1
  printf '[%s] prewrite done blobfs-poolB round_id=%s\n' "$(ts)" "$round_id"
}

{
  printf 'run_prefix=%s\n' "$RUN_PREFIX"
  printf 'driver_dir=%s\n' "$DRIVER_DIR"
  printf 'purpose=eval07_blobfs_target_core_trace_segment_retest\n'
  printf 'poolB=node4-node7:blobfs\n'
  printf 'target_nvmf_cpu_mask=0x1\n'
  printf 'trace_csv=%s\n' "$TRACE_CSV"
  printf 'rf_csv=%s\n' "${RF_CSV:-all}"
  printf 'skip_prewrite=%s\n' "${NOFDB_RETEST_SKIP_PREWRITE:-0}"
  printf 'started_at=%s\n' "$(ts)"
} >"$DRIVER_DIR/driver.meta"

rc=0
prepare_output_root >"$DRIVER_DIR/blobfs_poolB.prepare_output_root.log" 2>&1
run_prewrite "${RUN_ID}_prewrite" >"$DRIVER_DIR/blobfs_poolB.log" 2>&1 || rc=$?
if [[ "$rc" -eq 0 ]]; then
  printf '[%s] start blobfs-poolB config=%s run_id=%s traces=%s rf=%s\n' "$(ts)" "$CONFIG" "$RUN_ID" "$TRACE_CSV" "${RF_CSV:-all}" >>"$DRIVER_DIR/blobfs_poolB.log"
  (cd "$SCRIPT_DIR"; NOFDB_EVAL_TWITTER_TRACE_SEGMENT="$TRACE_CSV" NOFDB_EVAL_RF_SEGMENT="$RF_CSV" ./run_twitter.sh --config "$CONFIG" --run-id "$RUN_ID") >"$DRIVER_DIR/${RUN_ID}.driver.log" 2>&1 || rc=$?
fi
if [[ "$rc" -eq 0 ]]; then
  printf '[%s] done blobfs-poolB run_id=%s traces=%s rf=%s\n' "$(ts)" "$RUN_ID" "$TRACE_CSV" "${RF_CSV:-all}" >>"$DRIVER_DIR/blobfs_poolB.log"
else
  printf '[%s] failed blobfs-poolB run_id=%s traces=%s rf=%s rc=%s\n' "$(ts)" "$RUN_ID" "$TRACE_CSV" "${RF_CSV:-all}" "$rc" >>"$DRIVER_DIR/blobfs_poolB.log"
fi
printf 'finished_at=%s\nexit_code=%s\n' "$(ts)" "$rc" >>"$DRIVER_DIR/driver.meta"
exit "$rc"

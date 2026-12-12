#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
RUN_PREFIX="${1:-$(date -u +%Y%m%d_eval04_ext4_blobfs_target_core_retest_r01)}"
METHOD_FILTER="${2:-both}"
DRIVER_DIR="$SCRIPT_DIR/../../../data/evaluation/04_overall_performance/drivers/$RUN_PREFIX"
mkdir -p "$DRIVER_DIR"

case "$METHOD_FILTER" in
  ext4|blobfs|both) ;;
  *)
    echo "usage: $0 [RUN_PREFIX] [ext4|blobfs|both]" >&2
    exit 2
    ;;
esac

ts() {
  date -u +"%Y-%m-%dT%H:%M:%SZ"
}

run_prewrite() {
  local label="$1"
  local config="$2"
  local round_id="$3"
  local log="$DRIVER_DIR/${round_id}.prewrite.log"
  case "${NOFDB_RETEST_SKIP_PREWRITE:-0}" in
    1|true|TRUE|yes|YES|on|ON)
      printf '[%s] prewrite skip %s round_id=%s reason=NOFDB_RETEST_SKIP_PREWRITE\n' "$(ts)" "$label" "$round_id"
      return 0
      ;;
  esac
  printf '[%s] prewrite start %s config=%s round_id=%s log=%s\n' "$(ts)" "$label" "$config" "$round_id" "$log"
  (
    cd "$REPO_ROOT"
    NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME \
      ./setup/evaluation/prewrite_devices.sh --config "$config" --round-id "$round_id"
  ) >"$log" 2>&1
  printf '[%s] prewrite done %s round_id=%s\n' "$(ts)" "$label" "$round_id"
}

prepare_output_root() (
  local config="$1"
  local label="$2"
  local host seen
  local -a hosts=()

  source "$config"
  export NOFDB_EVAL_REPO_ROOT="$REPO_ROOT"
  source "$REPO_ROOT/test/evaluation/common/cloudlab_common.sh"

  [[ -n "${NOFDB_EVAL_OUTPUT_ROOT:-}" ]] || {
    echo "missing NOFDB_EVAL_OUTPUT_ROOT in $config" >&2
    exit 2
  }
  hosts=("$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}")

  printf '[%s] prepare-output-root %s root=%s hosts=%s\n' \
    "$(ts)" "$label" "$NOFDB_EVAL_OUTPUT_ROOT" "${hosts[*]}"

  mkdir -p "$NOFDB_EVAL_OUTPUT_ROOT"
  chmod 1777 "$NOFDB_EVAL_OUTPUT_ROOT" 2>/dev/null || true

  seen=""
  for host in "${hosts[@]}"; do
    case " $seen " in
      *" $host "*) continue ;;
    esac
    seen+=" $host"
    cloudlab_ssh_root_bash "$host" "
set -euo pipefail
mkdir -p $(cloudlab_q "$NOFDB_EVAL_OUTPUT_ROOT")
chmod 1777 $(cloudlab_q "$NOFDB_EVAL_OUTPUT_ROOT") 2>/dev/null || true
"
  done
)

run_eval() {
  local label="$1"
  local config="$2"
  local run_id="$3"
  local log="$DRIVER_DIR/${run_id}.driver.log"
  printf '[%s] start %s config=%s run_id=%s log=%s\n' "$(ts)" "$label" "$config" "$run_id" "$log"
  (
    cd "$SCRIPT_DIR"
    ./run.sh --config "$config" --run-id "$run_id"
  ) >"$log" 2>&1
  printf '[%s] done %s run_id=%s\n' "$(ts)" "$label" "$run_id"
}

run_method() {
  local method="$1"
  local config="$2"
  local pool="$3"
  local run_id
  run_id="${RUN_PREFIX}_${method}_${pool}_r01"
  prepare_output_root "$config" "$method-$pool" >"$DRIVER_DIR/${method}_${pool}.prepare_output_root.log" 2>&1
  run_prewrite "$method-$pool" "$config" "${run_id}_prewrite"
  run_eval "$method-$pool" "$config" "$run_id"
}

{
  printf 'run_prefix=%s\n' "$RUN_PREFIX"
  printf 'driver_dir=%s\n' "$DRIVER_DIR"
  printf 'purpose=eval04_ext4_blobfs_target_core_retest\n'
  printf 'method_filter=%s\n' "$METHOD_FILTER"
  printf 'poolA=node0-node3:ext4\n'
  printf 'poolB=node4-node7:blobfs\n'
  printf 'target_nvmf_cpu_mask=0x1\n'
  printf 'skip_prewrite=%s\n' "${NOFDB_RETEST_SKIP_PREWRITE:-0}"
  printf 'started_at=%s\n' "$(ts)"
} >"$DRIVER_DIR/driver.meta"

rc=0
pids=()
labels=()

if [[ "$METHOD_FILTER" == "ext4" || "$METHOD_FILTER" == "both" ]]; then
  (run_method ext4 "$SCRIPT_DIR/config.retest_20260702_ext4_poolA.cloudlab" poolA) >"$DRIVER_DIR/ext4_poolA.log" 2>&1 &
  pids+=("$!")
  labels+=(ext4_poolA)
fi

if [[ "$METHOD_FILTER" == "blobfs" || "$METHOD_FILTER" == "both" ]]; then
  (run_method blobfs "$SCRIPT_DIR/config.retest_20260702_blobfs_poolB.cloudlab" poolB) >"$DRIVER_DIR/blobfs_poolB.log" 2>&1 &
  pids+=("$!")
  labels+=(blobfs_poolB)
fi

for idx in "${!pids[@]}"; do
  if ! wait "${pids[$idx]}"; then
    printf '[%s] failed %s\n' "$(ts)" "${labels[$idx]}" >&2
    rc=1
  fi
done

{
  printf 'finished_at=%s\n' "$(ts)"
  printf 'exit_code=%s\n' "$rc"
} >>"$DRIVER_DIR/driver.meta"

exit "$rc"

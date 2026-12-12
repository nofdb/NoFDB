#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
PREWRITE="$REPO_ROOT/setup/evaluation/prewrite_devices.sh"
base_run_id="${1:-$(date -u +%Y%m%d_%H%M%S)_eval12_tcp_dualpool_rewrite}"
driver_dir="$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/drivers/$base_run_id"
mkdir -p "$driver_dir"

pool_a_round="${base_run_id}_poolA_rewrite"
pool_b_round="${base_run_id}_poolB_rewrite"

set +e
NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME \
  "$PREWRITE" \
  --config "$SCRIPT_DIR/config.formal_tcp_rf3.cloudlab" \
  --round-id "$pool_a_round" \
  >"$driver_dir/poolA.rewrite.log" 2>&1 &
pool_a_pid=$!

NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME \
  "$PREWRITE" \
  --config "$SCRIPT_DIR/config.formal_tcp_rf3_poolB.cloudlab" \
  --round-id "$pool_b_round" \
  >"$driver_dir/poolB.rewrite.log" 2>&1 &
pool_b_pid=$!

printf 'base_run_id=%s\npoolA_rewrite_round=%s\npoolA_rewrite_pid=%s\npoolB_rewrite_round=%s\npoolB_rewrite_pid=%s\n' \
  "$base_run_id" "$pool_a_round" "$pool_a_pid" \
  "$pool_b_round" "$pool_b_pid" >"$driver_dir/rewrite.meta"

wait "$pool_a_pid"; pool_a_rc=$?
wait "$pool_b_pid"; pool_b_rc=$?
set -e

printf 'poolA_rewrite_rc=%s\npoolB_rewrite_rc=%s\n' \
  "$pool_a_rc" "$pool_b_rc" >>"$driver_dir/rewrite.meta"

if [[ "$pool_a_rc" -ne 0 || "$pool_b_rc" -ne 0 ]]; then
  echo "Eval12 rewrite failed: poolA_rc=$pool_a_rc poolB_rc=$pool_b_rc" >&2
  exit 1
fi

export NOFDB_EVAL12_PREWRITE_STATE="completed:${pool_a_round},${pool_b_round}"
exec "$SCRIPT_DIR/run_tcp_dualpool_ab.sh" "$base_run_id"

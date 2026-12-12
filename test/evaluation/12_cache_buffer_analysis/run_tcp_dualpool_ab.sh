#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
base_run_id="${1:-$(date -u +%Y%m%d_%H%M%S)_eval12_tcp_dualpool}"
driver_dir="$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/drivers/$base_run_id"
mkdir -p "$driver_dir"

pool_a_run_id="${base_run_id}_poolA"
pool_b_run_id="${base_run_id}_poolB"

set +e
"$SCRIPT_DIR/run_pool.sh" \
  --transport tcp \
  --config "$SCRIPT_DIR/config.formal_tcp_rf3.cloudlab" \
  --run-id "$pool_a_run_id" \
  >"$driver_dir/poolA.log" 2>&1 &
pool_a_pid=$!

"$SCRIPT_DIR/run_pool.sh" \
  --transport tcp \
  --config "$SCRIPT_DIR/config.formal_tcp_rf3_poolB.cloudlab" \
  --run-id "$pool_b_run_id" \
  >"$driver_dir/poolB.log" 2>&1 &
pool_b_pid=$!

printf 'base_run_id=%s\nprewrite=%s\npoolA_nodes=node0-node3\npoolA_run_id=%s\npoolA_pid=%s\npoolB_nodes=node4-node7\npoolB_run_id=%s\npoolB_pid=%s\n' \
  "$base_run_id" "${NOFDB_EVAL12_PREWRITE_STATE:-disabled}" \
  "$pool_a_run_id" "$pool_a_pid" \
  "$pool_b_run_id" "$pool_b_pid" >"$driver_dir/driver.meta"

wait "$pool_a_pid"; pool_a_rc=$?
wait "$pool_b_pid"; pool_b_rc=$?
set -e

printf 'poolA_rc=%s\npoolB_rc=%s\n' "$pool_a_rc" "$pool_b_rc" \
  >>"$driver_dir/driver.meta"

if [[ "$pool_a_rc" -ne 0 || "$pool_b_rc" -ne 0 ]]; then
  echo "Eval12 TCP dual-pool failure: poolA_rc=$pool_a_rc poolB_rc=$pool_b_rc" >&2
  exit 1
fi

echo "[eval12] TCP dual-pool completed base_run_id=$base_run_id"

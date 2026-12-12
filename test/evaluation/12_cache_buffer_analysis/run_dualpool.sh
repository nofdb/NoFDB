#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
base_run_id="${1:-$(date -u +%Y%m%d_%H%M%S)_eval12_rf3}"
driver_dir="$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/drivers/$base_run_id"
mkdir -p "$driver_dir"

tcp_run_id="${base_run_id}_tcp"
rdma_run_id="${base_run_id}_rdma"

set +e
"$SCRIPT_DIR/run_pool.sh" \
  --transport tcp \
  --config "$SCRIPT_DIR/config.formal_tcp_rf3.cloudlab" \
  --run-id "$tcp_run_id" \
  >"$driver_dir/tcp.log" 2>&1 &
tcp_pid=$!

"$SCRIPT_DIR/run_pool.sh" \
  --transport rdma \
  --config "$SCRIPT_DIR/config.formal_rdma_rf3.cloudlab" \
  --run-id "$rdma_run_id" \
  >"$driver_dir/rdma.log" 2>&1 &
rdma_pid=$!

printf 'base_run_id=%s\ntcp_run_id=%s\ntcp_pid=%s\nrdma_run_id=%s\nrdma_pid=%s\n' \
  "$base_run_id" "$tcp_run_id" "$tcp_pid" "$rdma_run_id" "$rdma_pid" \
  >"$driver_dir/driver.meta"

wait "$tcp_pid"; tcp_rc=$?
wait "$rdma_pid"; rdma_rc=$?
set -e
printf 'tcp_rc=%s\nrdma_rc=%s\n' "$tcp_rc" "$rdma_rc" >>"$driver_dir/driver.meta"

if [[ "$tcp_rc" -ne 0 || "$rdma_rc" -ne 0 ]]; then
  echo "Eval12 pool failure: tcp_rc=$tcp_rc rdma_rc=$rdma_rc" >&2
  exit 1
fi

output_dir="$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/$base_run_id"
mkdir -p "$output_dir"
python3 "$SCRIPT_DIR/tools/prepare_metrics.py" \
  --tcp "$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/$tcp_run_id/measured.tsv" \
  --rdma "$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/$rdma_run_id/measured.tsv" \
  --output "$output_dir/metrics.csv"

echo "[eval12] completed base_run_id=$base_run_id metrics=$output_dir/metrics.csv"

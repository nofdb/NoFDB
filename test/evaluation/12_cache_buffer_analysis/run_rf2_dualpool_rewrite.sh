#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
PREWRITE="$REPO_ROOT/setup/evaluation/prewrite_devices.sh"
base_run_id="${1:-$(date -u +%Y%m%d_%H%M%S)_eval12_rf2_rewrite}"
driver_dir="$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/drivers/$base_run_id"
mkdir -p "$driver_dir"

tcp_config="$SCRIPT_DIR/config.formal_tcp_rf2.cloudlab"
rdma_config="$SCRIPT_DIR/config.formal_rdma_rf2.cloudlab"
tcp_prewrite_round="${base_run_id}_tcp_pool_rewrite"
rdma_prewrite_round="${base_run_id}_rdma_pool_rewrite"

set +e
NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME \
  "$PREWRITE" --config "$tcp_config" --round-id "$tcp_prewrite_round" \
  >"$driver_dir/tcp.rewrite.log" 2>&1 &
tcp_prewrite_pid=$!

NOFDB_EVAL_CONFIRM_PREWRITE=YES_FORMAT_AND_ZERO_NVME \
  "$PREWRITE" --config "$rdma_config" --round-id "$rdma_prewrite_round" \
  >"$driver_dir/rdma.rewrite.log" 2>&1 &
rdma_prewrite_pid=$!

printf 'base_run_id=%s\ntcp_prewrite_round=%s\ntcp_prewrite_pid=%s\nrdma_prewrite_round=%s\nrdma_prewrite_pid=%s\n' \
  "$base_run_id" "$tcp_prewrite_round" "$tcp_prewrite_pid" \
  "$rdma_prewrite_round" "$rdma_prewrite_pid" >"$driver_dir/rewrite.meta"

wait "$tcp_prewrite_pid"; tcp_prewrite_rc=$?
wait "$rdma_prewrite_pid"; rdma_prewrite_rc=$?
set -e

printf 'tcp_prewrite_rc=%s\nrdma_prewrite_rc=%s\n' \
  "$tcp_prewrite_rc" "$rdma_prewrite_rc" >>"$driver_dir/rewrite.meta"
if [[ "$tcp_prewrite_rc" -ne 0 || "$rdma_prewrite_rc" -ne 0 ]]; then
  echo "Eval12 RF=2 rewrite failed: tcp_rc=$tcp_prewrite_rc rdma_rc=$rdma_prewrite_rc" >&2
  exit 1
fi

tcp_run_id="${base_run_id}_tcp_rf2"
rdma_run_id="${base_run_id}_rdma_rf2"
set +e
"$SCRIPT_DIR/run_pool.sh" \
  --transport tcp --config "$tcp_config" --run-id "$tcp_run_id" \
  >"$driver_dir/tcp.log" 2>&1 &
tcp_pid=$!

"$SCRIPT_DIR/run_pool.sh" \
  --transport rdma --config "$rdma_config" --run-id "$rdma_run_id" \
  >"$driver_dir/rdma.log" 2>&1 &
rdma_pid=$!

printf 'prewrite=completed:%s,%s\ntcp_run_id=%s\ntcp_pid=%s\nrdma_run_id=%s\nrdma_pid=%s\n' \
  "$tcp_prewrite_round" "$rdma_prewrite_round" \
  "$tcp_run_id" "$tcp_pid" "$rdma_run_id" "$rdma_pid" \
  >"$driver_dir/driver.meta"

wait "$tcp_pid"; tcp_rc=$?
wait "$rdma_pid"; rdma_rc=$?
set -e
printf 'tcp_rc=%s\nrdma_rc=%s\n' "$tcp_rc" "$rdma_rc" >>"$driver_dir/driver.meta"
if [[ "$tcp_rc" -ne 0 || "$rdma_rc" -ne 0 ]]; then
  echo "Eval12 RF=2 pool failure: tcp_rc=$tcp_rc rdma_rc=$rdma_rc" >&2
  exit 1
fi

rf3_base="$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/20260710_eval12_rf3_tcp_rdma_r01/metrics.csv"
rf3_tcp="$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/20260710_eval12_tcp_dualpool_rewrite_r02_poolA/measured.tsv"
[[ -s "$rf3_base" ]] || { echo "missing RF=3 base metrics: $rf3_base" >&2; exit 2; }
[[ -s "$rf3_tcp" ]] || { echo "missing preserved RF=3 TCP metrics: $rf3_tcp" >&2; exit 2; }

output_dir="$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/$base_run_id"
mkdir -p "$output_dir"
python3 "$SCRIPT_DIR/tools/prepare_metrics.py" \
  --tcp "$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/$tcp_run_id/measured.tsv" \
  --rdma "$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/$rdma_run_id/measured.tsv" \
  --base "$rf3_base" \
  --measured "$rf3_tcp" \
  --output "$output_dir/metrics.csv"

echo "[eval12] RF=2 rewrite-backed run completed base_run_id=$base_run_id"

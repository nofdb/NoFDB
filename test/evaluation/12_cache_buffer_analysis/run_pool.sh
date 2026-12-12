#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
RUNNER="$REPO_ROOT/test/evaluation/04_overall_performance/stages/nofdb_full_rpc/run_ycsb_tcp_rdma_load.sh"

transport=""
config=""
run_id=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --transport) transport="$2"; shift 2 ;;
    --config) config="$2"; shift 2 ;;
    --run-id) run_id="$2"; shift 2 ;;
    *) echo "unknown argument: $1" >&2; exit 2 ;;
  esac
done

case "$transport" in tcp|rdma) ;; *) echo "--transport must be tcp or rdma" >&2; exit 2 ;; esac
[[ -n "$config" && -f "$config" ]] || { echo "valid --config is required" >&2; exit 2; }
[[ -n "$run_id" ]] || { echo "--run-id is required" >&2; exit 2; }

variants=(default no_read_cache wal_buffer)
for variant in "${variants[@]}"; do
  export NOFDB_EVAL12_VARIANT="$variant"
  variant_run_id="${run_id}_${variant}"
  args=(
    --config "$config"
    --run-id "$variant_run_id"
    --experiment-id 12_cache_buffer_analysis
    --case "$transport"
    --skip-pull
  )
  if [[ "$variant" == "no_read_cache" ]]; then
    args+=(--skip-build)
  fi
  echo "[eval12] transport=$transport variant=$variant run_id=$variant_run_id"
  "$RUNNER" "${args[@]}"
done

python3 "$SCRIPT_DIR/tools/normalize_pool.py" \
  --data-root "$REPO_ROOT/data/evaluation/12_cache_buffer_analysis" \
  --run-id "$run_id" \
  --transport "$transport" \
  --output "$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/$run_id/measured.tsv"

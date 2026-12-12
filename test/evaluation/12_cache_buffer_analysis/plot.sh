#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"
run_id="${1:?usage: $0 RUN_ID}"
metrics="$REPO_ROOT/data/evaluation/12_cache_buffer_analysis/normalized/$run_id/metrics.csv"
output="$REPO_ROOT/plot/evaluation/12_cache_buffer_analysis/figures/$run_id/exp_12_cache_buffer.pdf"

python3 "$SCRIPT_DIR/tools/plot_cache_buffer.py" --metrics "$metrics" --output "$output"

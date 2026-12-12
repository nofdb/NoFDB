#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
run_id="${1:-$(date +%Y%m%d)_eval07_twitter_smoke_r01}"

"$SCRIPT_DIR/run_twitter.sh" --config "$SCRIPT_DIR/config.smoke_10k_tcp_pool.cloudlab" --run-id "${run_id}_tcp"
"$SCRIPT_DIR/run_twitter.sh" --config "$SCRIPT_DIR/config.smoke_10k_rdma_pool.cloudlab" --run-id "${run_id}_rdma"

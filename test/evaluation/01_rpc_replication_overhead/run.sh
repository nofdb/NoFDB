#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common/eval_common.sh"

NOFDB_EVAL_STAGES=(
  "stages/run_cassandra_breakdown.sh"
  "stages/run_brpc_rocksdb_breakdown.sh"
  "stages/plot_breakdown.sh"
)

eval_main "01_rpc_replication_overhead" "$@"

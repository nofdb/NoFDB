#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../common/eval_common.sh"

NOFDB_EVAL_STAGES=(
  "stages/run_nofdb.sh"
  "stages/run_cassandra.sh"
  "stages/run_depart.sh"
  "stages/run_rubbledb.sh"
  "stages/run_brpc_rocksdb_variants.sh"
  "stages/run_baselines.sh"
)

eval_main "04_overall_performance" "$@"

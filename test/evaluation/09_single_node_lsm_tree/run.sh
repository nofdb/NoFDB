#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

NOFDB_EVAL_STAGES=(
  "stages/preflight.sh"
  "stages/build_binaries.sh"
  "stages/run_workloads.sh"
  "stages/collect_summaries.sh"
  "stages/plot_results.sh"
)

# shellcheck source=../common/eval_common.sh
source "$SCRIPT_DIR/../common/eval_common.sh"

eval_main "09_single_node_lsm_tree" "$@"

#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

NOFDB_EVAL_STAGES=(
  "stages/preflight.sh"
  "stages/build_binaries.sh"
  "stages/run_recovery.sh"
  "stages/collect_normalize.sh"
  "stages/plot_results.sh"
)

# shellcheck source=../common/eval_common.sh
source "$SCRIPT_DIR/../common/eval_common.sh"

eval_main "11_recovery_performance" "$@"

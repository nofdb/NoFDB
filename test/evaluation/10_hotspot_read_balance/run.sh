#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ "$#" -eq 1 && "$1" == "--list-points" ]]; then
  exec python3 "$SCRIPT_DIR/tools/eval10_matrix.py" --format tsv --cache-mode all
fi
if [[ "$#" -eq 1 && "$1" == "--local-checks" ]]; then
  exec "$SCRIPT_DIR/tools/run_local_checks.sh"
fi

NOFDB_EVAL_STAGES=(
  "stages/run_nofdb_hotspot.sh"
  "stages/normalize.sh"
  "stages/plot.sh"
)

# shellcheck source=../common/eval_common.sh
source "$SCRIPT_DIR/../common/eval_common.sh"

eval_main "10_hotspot_read_balance" "$@"

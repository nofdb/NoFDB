#!/usr/bin/env bash

# shellcheck source=stages/recovery_common.sh
source "$NOFDB_EVAL_TEST_DIR/stages/recovery_common.sh"

eval11_require_config

summary="$NOFDB_EVAL_NORMALIZED_DIR/recovery_summary.tsv"
segments="$NOFDB_EVAL_NORMALIZED_DIR/recovery_segments.tsv"
output="$NOFDB_EVAL_FIGURE_DIR/recovery_performance.pdf"

[[ -f "$summary" ]] || cloudlab_fail "missing Eval11 summary: $summary"
[[ -f "$segments" ]] || cloudlab_fail "missing Eval11 segments: $segments"

python3 "$NOFDB_EVAL_PLOT_DIR/scripts/plot_recovery_performance.py" \
  --summary "$summary" \
  --segments "$segments" \
  --output "$output"

mkdir -p "$NOFDB_EVAL_PLOT_DIR/paper_current" "$NOFDB_EVAL_DATA_DIR/paper_current"
cp "$output" "$NOFDB_EVAL_PLOT_DIR/paper_current/recovery_performance.pdf"
cp "$summary" "$NOFDB_EVAL_DATA_DIR/paper_current/recovery_summary.tsv"
cp "$segments" "$NOFDB_EVAL_DATA_DIR/paper_current/recovery_segments.tsv"

cloudlab_log "Eval11 figure: $output"

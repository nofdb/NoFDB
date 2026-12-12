#!/usr/bin/env bash

plot_script="$NOFDB_EVAL_REPO_ROOT/plot/evaluation/09_single_node_lsm_tree/scripts/plot_eval09.py"
summary_table="$NOFDB_EVAL_TABLE_DIR/eval09_summary.tsv"

if [[ ! -s "$summary_table" ]]; then
  cloudlab_log "Eval09 plot skipped: missing summary table $summary_table"
  return 0
fi

if [[ ! -f "$plot_script" ]]; then
  cloudlab_log "Eval09 plot skipped: plot script is not in this checkout ($plot_script)"
  cloudlab_log "Eval09 plot can be run from a local workspace after collecting $summary_table"
  return 0
fi

python3 "$plot_script" --table-dir "$NOFDB_EVAL_TABLE_DIR" --figure-dir "$NOFDB_EVAL_FIGURE_DIR"
cloudlab_log "Eval09 figures: $NOFDB_EVAL_FIGURE_DIR"

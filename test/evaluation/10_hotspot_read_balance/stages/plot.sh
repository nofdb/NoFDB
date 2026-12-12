#!/usr/bin/env bash

python3 \
  "$NOFDB_EVAL_PLOT_DIR/scripts/plot_random_single_hot_performance.py" \
  --input "$NOFDB_EVAL_NORMALIZED_DIR/random_single_hot_overall_metrics.tsv" \
  --pdf "$NOFDB_EVAL_FIGURE_DIR/random_single_hot_performance.pdf" \
  --png "$NOFDB_EVAL_FIGURE_DIR/random_single_hot_performance.png"

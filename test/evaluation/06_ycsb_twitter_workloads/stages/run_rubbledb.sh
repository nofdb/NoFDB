#!/usr/bin/env bash

source "$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/rubbledb_common.sh"
source "$NOFDB_EVAL_TEST_DIR/stages/ycsb_baseline_sequence_common.sh"

eval06_run_rubbledb_sequence

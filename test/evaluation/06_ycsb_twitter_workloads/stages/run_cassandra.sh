#!/usr/bin/env bash

source "$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/cassandra_depart_common.sh"
source "$NOFDB_EVAL_TEST_DIR/stages/ycsb_baseline_sequence_common.sh"

eval06_run_cassandra_depart_sequence cassandra

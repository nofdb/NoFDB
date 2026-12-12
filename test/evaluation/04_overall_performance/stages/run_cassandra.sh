#!/usr/bin/env bash

source "$NOFDB_EVAL_TEST_DIR/stages/cassandra_depart_common.sh"

cloudlab_run_cassandra_depart_baseline "cassandra"

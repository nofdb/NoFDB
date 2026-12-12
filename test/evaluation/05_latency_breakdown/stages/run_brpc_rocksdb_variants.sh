#!/usr/bin/env bash

# Experiment 05 reuses the Experiment 04 bRPC/RocksDB deployment code so the
# storage topology, cleanup, RDMA pool, and BlobFS/rep-bdev preparation remain
# identical to the overall-performance harness.

source "$NOFDB_EVAL_REPO_ROOT/test/evaluation/04_overall_performance/stages/run_brpc_rocksdb_variants.sh"

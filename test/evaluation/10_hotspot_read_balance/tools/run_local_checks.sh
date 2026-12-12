#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../../.." && pwd)"
TMP_PARENT="${TMPDIR:-/tmp}"
CHECK_DIR="$(mktemp -d "$TMP_PARENT/nofdb-eval10-checks.XXXXXX")"

case "$CHECK_DIR" in
  "$TMP_PARENT"/nofdb-eval10-checks.*) ;;
  *)
    echo "unexpected temporary directory: $CHECK_DIR" >&2
    exit 2
    ;;
esac

cleanup() {
  if [[ -n "$CHECK_DIR" && -d "$CHECK_DIR" &&
        "$CHECK_DIR" == "$TMP_PARENT"/nofdb-eval10-checks.* ]]; then
    rm -rf -- "$CHECK_DIR"
  fi
}
trap cleanup EXIT

python3 "$SCRIPT_DIR/eval10_matrix.py" --format tsv --cache-mode all > "$CHECK_DIR/matrix.tsv"
[[ "$(awk 'END { print NR - 1 }' "$CHECK_DIR/matrix.tsv")" == "40" ]]

formal_config="$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.formal_rdma.cloudlab"
formal_contract="$(bash -c '
  source "$1"
  printf "%s\n" \
    "$NOFDB_FULL_RPC_RECORD_COUNT" \
    "$NOFDB_FULL_RPC_OPERATION_COUNT" \
    "$NOFDB_FULL_RPC_REPLICATION_FACTORS" \
    "$NOFDB_FULL_RPC_CLIENT_THREADS_LIST" \
    "$NOFDB_FULL_RPC_YCSB_RUN_WORKLOADS" \
    "$NOFDB_FULL_RPC_REQUEST_KEY" \
    "$NOFDB_FULL_RPC_PRE_RUN_UPDATE_CONSTANT_KEY" \
    "$NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS" \
    "$NOFDB_FULL_RPC_READ_CACHE_ENABLED" \
    "$NOFDB_FULL_RPC_WAL_BUFFERED_NVMEOF_MODE"
' _ "$formal_config")"
expected_formal_contract=$'1000000\n1000000\n3\n1,2,4,8,16\nrandom_read,single_hot_read,random_write,single_hot_write\n0\n1\n30\n1\n0'
[[ "$formal_contract" == "$expected_formal_contract" ]]

cacheoff_config="$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.formal_rdma_cacheoff.cloudlab"
cacheoff_contract="$(bash -c '
  source "$1"
  printf "%s\n" \
    "$NOFDB_EVAL_EVAL10_CACHE_MODE" \
    "$NOFDB_FULL_RPC_READ_CACHE_ENABLED" \
    "$NOFDB_FULL_RPC_OPERATION_COUNT" \
    "$NOFDB_FULL_RPC_CLIENT_THREADS_LIST"
' _ "$cacheoff_config")"
expected_cacheoff_contract=$'cache_off\n0\n1000000\n1,2,4,8,16'
[[ "$cacheoff_contract" == "$expected_cacheoff_contract" ]]

canary_config="$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.canary_rdma.cloudlab"
canary_contract="$(bash -c '
  source "$1"
  printf "%s\n" \
    "$NOFDB_FULL_RPC_RECORD_COUNT" \
    "$NOFDB_FULL_RPC_OPERATION_COUNT" \
    "$NOFDB_FULL_RPC_CLIENT_THREADS_LIST" \
    "$NOFDB_FULL_RPC_PHASE_PAUSE_SECONDS" \
    "$NOFDB_EVAL_EVAL10_POINT_PLAN"
' _ "$canary_config")"
expected_canary_contract=$'1000000\n10000\n1\n5\ncanary_read_uniform_t01|random_read|1,canary_read_singlehot_t01|single_hot_read|1,canary_write_uniform_t01|random_write|1,canary_write_singlehot_t01|single_hot_write|1'
[[ "$canary_contract" == "$expected_canary_contract" ]]

cacheoff_canary_config="$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.canary_rdma_cacheoff.cloudlab"
cacheoff_canary_contract="$(bash -c '
  source "$1"
  printf "%s\n" \
    "$NOFDB_EVAL_EVAL10_CACHE_MODE" \
    "$NOFDB_FULL_RPC_READ_CACHE_ENABLED" \
    "$NOFDB_FULL_RPC_OPERATION_COUNT" \
    "$NOFDB_FULL_RPC_CLIENT_THREADS_LIST"
' _ "$cacheoff_canary_config")"
expected_cacheoff_canary_contract=$'cache_off\n0\n10000\n1'
[[ "$cacheoff_canary_contract" == "$expected_cacheoff_canary_contract" ]]

"${CXX:-c++}" -std=c++17 -Wall -Wextra -pedantic \
  -I "$REPO_ROOT/deps/ycsb-nofdb" \
  -I "$REPO_ROOT/src/rpc/brpc/include" \
  "$REPO_ROOT/deps/ycsb-nofdb/core/core_workload.cc" \
  "$REPO_ROOT/src/rpc/brpc/src/nofdb_owner_routing.cc" \
  "$SCRIPT_DIR/test_constant_key.cc" \
  -o "$CHECK_DIR/test_constant_key"
"$CHECK_DIR/test_constant_key"

PYTHONDONTWRITEBYTECODE=1 \
  python3 -m unittest discover -s "$SCRIPT_DIR" -p 'test_*.py'

bash -n \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/run.sh" \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/stages/run_nofdb_hotspot.sh" \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/stages/normalize.sh" \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/stages/plot.sh" \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.formal_rdma_cacheoff.cloudlab" \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.canary_rdma_cacheoff.cloudlab" \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.retest_single_hot_read_rdma.cloudlab" \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.retest_single_hot_read_cacheoff_rdma.cloudlab" \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.canary_single_hot_read_rdma.cloudlab" \
  "$REPO_ROOT/test/evaluation/10_hotspot_read_balance/config.canary_single_hot_read_cacheoff_rdma.cloudlab" \
  "$REPO_ROOT/test/evaluation/04_overall_performance/stages/nofdb_full_rpc/run_ycsb_tcp_rdma_load.sh"

PYTHONDONTWRITEBYTECODE=1 \
  python3 "$SCRIPT_DIR/promote_random_single_hot.py" --help >/dev/null

PYTHONDONTWRITEBYTECODE=1 \
  python3 "$SCRIPT_DIR/promote_single_hot_read_retest.py" --help >/dev/null

echo "Eval10 local checks passed"

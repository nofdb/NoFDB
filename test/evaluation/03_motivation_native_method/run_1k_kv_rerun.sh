#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"

RUN_ID="${1:-$(date +%Y%m%d)_eval03_1k_kv_rerun}"
M1_PREFIX="${RUN_ID}_m1"
M2_PREFIX="${RUN_ID}_m2"

export NOFDB_REVISION_NODE_POOL_OVERRIDE="${NOFDB_REVISION_NODE_POOL_OVERRIDE:-eval-node0-node3}"

export NOFDB_REVISION_M1_DIAGNOSTIC_RUNTIME_SEC="${NOFDB_REVISION_M1_DIAGNOSTIC_RUNTIME_SEC:-20}"
export NOFDB_REVISION_M1_RECORD_COUNT="${NOFDB_REVISION_M1_RECORD_COUNT:-1000000}"
export NOFDB_REVISION_M1_KEY_SIZE="${NOFDB_REVISION_M1_KEY_SIZE:-24}"
export NOFDB_REVISION_M1_VALUE_SIZE="${NOFDB_REVISION_M1_VALUE_SIZE:-1000}"
export NOFDB_REVISION_M1_EXT4_SYNC_WINDOW_TRACE="${NOFDB_REVISION_M1_EXT4_SYNC_WINDOW_TRACE:-1}"

export NOFDB_REVISION_M2_RUNTIME_SEC="${NOFDB_REVISION_M2_RUNTIME_SEC:-20}"
export NOFDB_REVISION_M2_RECORD_COUNT="${NOFDB_REVISION_M2_RECORD_COUNT:-10000000}"
export NOFDB_REVISION_M2_KEY_SIZE="${NOFDB_REVISION_M2_KEY_SIZE:-24}"
export NOFDB_REVISION_M2_VALUE_SIZE="${NOFDB_REVISION_M2_VALUE_SIZE:-1000}"
export NOFDB_REVISION_M2_THREADS="${NOFDB_REVISION_M2_THREADS:-1 2 3 4}"
export NOFDB_REVISION_M2_SKIP_REP_BDEV="${NOFDB_REVISION_M2_SKIP_REP_BDEV:-1}"
export NOFDB_REVISION_M2_RECOVER_RDMA_BEFORE_EACH_RUN="${NOFDB_REVISION_M2_RECOVER_RDMA_BEFORE_EACH_RUN:-0}"

echo "EVAL03_1K_RERUN_BEGIN run_id=${RUN_ID} m1=${M1_PREFIX} m2=${M2_PREFIX} node_pool=${NOFDB_REVISION_NODE_POOL_OVERRIDE}"
"${REPO_ROOT}/test/revision/02_rocksdb_replicated_block_motivation/stages/02_m1_filesystem_diagnostic.sh" \
  "${M1_PREFIX}"
"${REPO_ROOT}/test/revision/02_rocksdb_replicated_block_motivation/stages/03_concurrency_scaling_formal.sh" \
  "${M2_PREFIX}"
python3 "${REPO_ROOT}/test/evaluation/03_motivation_native_method/tools/promote_1k_rerun.py" \
  --repo-root "${REPO_ROOT}" \
  --m1-prefix "${M1_PREFIX}" \
  --m2-prefix "${M2_PREFIX}" \
  --output-id paper_current
python3 "${REPO_ROOT}/plot/evaluation/03_motivation_native_method/scripts/plot_motivation_native_method.py" \
  --repo-root "${REPO_ROOT}"
echo "EVAL03_1K_RERUN_DONE run_id=${RUN_ID}"

#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/../../common/eval_common.sh"

NOFDB_EVAL_STAGES=(
  "stages/run_brpc_rocksdb_write.sh"
)

eval_main "02_motivation_nvmf/block_vs_kv_write" "$@"

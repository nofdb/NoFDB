#!/usr/bin/env bash

python3 "$NOFDB_EVAL_TEST_DIR/tools/normalize_random_single_hot.py" \
  --raw-dir "$NOFDB_EVAL_RAW_DIR" \
  --out-dir "$NOFDB_EVAL_NORMALIZED_DIR" \
  --run-id "$NOFDB_EVAL_RUN_ID" \
  --repo-root "$NOFDB_EVAL_REPO_ROOT" \
  --cache-mode "${NOFDB_EVAL_EVAL10_CACHE_MODE:-cache_on}"

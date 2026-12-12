#!/usr/bin/env bash

set -euo pipefail

repo_root="$(git rev-parse --show-toplevel)"
cd "$repo_root"

forbidden_paths="$({
  git ls-files
} | grep -E '^(1$|data/|doc/|paper/|plot/.*\.(csv|tsv|pdf|png|svg)$)' || true)"

if [[ -n "$forbidden_paths" ]]; then
  echo "error: forbidden paths are tracked:" >&2
  printf '%s\n' "$forbidden_paths" >&2
  exit 1
fi

echo "repository forbidden-path check passed"

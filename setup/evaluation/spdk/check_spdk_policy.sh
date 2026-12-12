#!/usr/bin/env bash

set -euo pipefail

REPO_ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
cd "$REPO_ROOT"

fail=0

check_pattern() {
  local description="$1"
  local pattern="$2"
  shift 2
  local -a paths=()
  local path
  for path in "$@"; do
    [[ -e "$path" ]] && paths+=("$path")
  done
  [[ "${#paths[@]}" -gt 0 ]] || return 0

  if command -v rg >/dev/null 2>&1; then
    rg -n --glob '!setup/evaluation/spdk/check_spdk_policy.sh' "$pattern" "${paths[@]}" \
      >/tmp/nofdb_spdk_policy_hits.$$ || true
  else
    grep -R -n -E --exclude='check_spdk_policy.sh' "$pattern" "${paths[@]}" \
      >/tmp/nofdb_spdk_policy_hits.$$ || true
  fi

  if [[ -s /tmp/nofdb_spdk_policy_hits.$$ ]]; then
    echo "[spdk-policy] $description" >&2
    cat /tmp/nofdb_spdk_policy_hits.$$ >&2
    fail=1
  fi
  rm -f /tmp/nofdb_spdk_policy_hits.$$
}

scan_paths=(
  setup
  test
  src
  deps/ycsb-nofdb/scripts
  deps/ycsb-nofdb/legacy_sources/ycsb_without_rpc/scripts
  deps/rocksdb-nofdb
)

existing_scan_paths=()
for path in "${scan_paths[@]}"; do
  [[ -e "$path" ]] && existing_scan_paths+=("$path")
done

check_pattern "SPDK setup/reset must use PCI_ALLOWED and DEV_TYPE=NVME" \
  'sudo \./scripts/setup\.sh( reset)?[[:space:]]*($|>|&&|;)' "${existing_scan_paths[@]}"

check_pattern "Hard-coded SPDK target BDF is not allowed" \
  'device_bdf=0000|NOFDB_EVAL_SPDK_TARGET_BDF=0000|NOFDB_SPDK_TARGET_BDF=0000' "${existing_scan_paths[@]}"

check_pattern "Do not use legacy local SPDK trees" \
  '/spdk-24\.05|spdk-24\.05\.x' setup test src deps/ycsb-nofdb deps/rocksdb-nofdb

check_pattern "Do not hand-write ISA-L linkage outside SPDK" \
  '(^|[^[:alnum:]_])-lisal|libisal|list\(TRANSFORM SYS_STATIC_LIBRARIES' src deps/rocksdb-nofdb setup test deps/ycsb-nofdb

if [[ "$fail" -ne 0 ]]; then
  exit 1
fi

echo "[spdk-policy] ok"

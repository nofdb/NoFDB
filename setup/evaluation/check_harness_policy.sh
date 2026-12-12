#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  setup/evaluation/check_harness_policy.sh [--strict]

Reports raw ssh/scp call sites in evaluation harness code. New experiment code
should use test/evaluation/common/cloudlab_common.sh wrappers instead.

Without --strict this script only reports candidates. With --strict it exits
nonzero when candidates are found.
EOF
}

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
strict=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --strict)
      strict=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

patterns='(^|[^[:alnum:]_])(ssh|scp)[[:space:]]'
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

if command -v rg >/dev/null 2>&1; then
  rg -n "$patterns" "$repo_root/test/evaluation" "$repo_root/setup/evaluation" \
    -g '*.sh' -g '*.py' \
    > "$tmp" || true
else
  grep -RInE "$patterns" "$repo_root/test/evaluation" "$repo_root/setup/evaluation" \
    --include='*.sh' --include='*.py' \
    > "$tmp" || true
fi

# Wrapper implementations and destructive setup scripts are allowed to own
# transport details. The internal SSH bootstrapper is also allowed because its
# job is to create the key and known_hosts state used by later wrappers.
# The Eval 06 summary sync helper is a local post-run collection tool: it copies
# a summarizer to the controller and pulls a small TSV back, outside the measured
# experiment data path.
# Experiment runners should not add new raw ssh/scp sites.
if [[ -s "$tmp" ]]; then
  grep -v \
    -e 'test/evaluation/common/cloudlab_common.sh:' \
    -e 'test/evaluation/06_ycsb_twitter_workloads/sync_remote_summary.sh:' \
    -e 'setup/evaluation/check_harness_policy.sh:' \
    -e 'setup/evaluation/install_internal_ssh_key.sh:' \
    -e 'setup/evaluation/prewrite_devices.sh:' \
    -e 'setup/evaluation/mount_prewrite_devices.sh:' \
    "$tmp" > "${tmp}.filtered" || true
  mv "${tmp}.filtered" "$tmp"
fi

if [[ -s "$tmp" ]]; then
  printf '[harness-policy] raw ssh/scp call sites found:\n' >&2
  cat "$tmp" >&2
  printf '[harness-policy] use cloudlab_common.sh wrappers or document an exception.\n' >&2
  if [[ "$strict" -eq 1 ]]; then
    exit 1
  fi
else
  printf '[harness-policy] ok\n'
fi

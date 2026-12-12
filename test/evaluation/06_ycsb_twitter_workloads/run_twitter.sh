#!/usr/bin/env bash

set -euo pipefail

cat >&2 <<'EOF'
Twitter trace workloads have moved to Experiment 07.

Use:
  test/evaluation/07_twitter_trace_workloads/

Experiment 06 is now the YCSB mixed-workload path. Use run_ycsb.sh for current
YCSB smoke/formal runs.
EOF
exit 2

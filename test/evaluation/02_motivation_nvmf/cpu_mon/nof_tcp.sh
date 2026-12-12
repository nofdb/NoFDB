#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export NOFDB_CPU_MONITOR_MODE="thread"
export NOFDB_CPU_MONITOR_PATTERN='nvmet|nvmet_tcp'
export NOFDB_CPU_MONITOR_LABEL="nof_tcp"
export NOFDB_CPU_MONITOR_REQUIRE_MATCH="0"
exec bash "$SCRIPT_DIR/common_cpu_monitor.sh" "$@"

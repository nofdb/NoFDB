#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export NOFDB_CPU_MONITOR_MODE="process"
export NOFDB_CPU_MONITOR_PATTERN='nvmf_tgt|build/examples/nvmf'
export NOFDB_CPU_MONITOR_LABEL="spdk_nof_rdma"
export NOFDB_CPU_MONITOR_REQUIRE_MATCH="1"
exec bash "$SCRIPT_DIR/common_cpu_monitor.sh" "$@"

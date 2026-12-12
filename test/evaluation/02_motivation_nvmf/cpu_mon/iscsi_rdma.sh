#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export NOFDB_CPU_MONITOR_MODE="thread"
export NOFDB_CPU_MONITOR_PATTERN='iscsi|lio_target|isert|rdma|ib_|iw_|mlx5_|mlx4_|cxgb4'
export NOFDB_CPU_MONITOR_LABEL="iscsi_rdma"
export NOFDB_CPU_MONITOR_REQUIRE_MATCH="0"
exec bash "$SCRIPT_DIR/common_cpu_monitor.sh" "$@"

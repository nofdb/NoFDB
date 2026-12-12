#!/usr/bin/env python3
"""Generic ack-durable latency-breakdown plot for experiment 05."""

from __future__ import annotations

import argparse
import csv
import json
import math
import statistics
from collections import defaultdict
from pathlib import Path

import matplotlib as mpl
import matplotlib.pyplot as plt
from matplotlib.patches import Polygon, Rectangle


PALETTE = {
    "segment_mark": "#6e706d",
    "rpc_fill": "#d06b75",
    "kv_fill": "#86c995",
    "entry_control": "#b5484e",
    "replica_rpc_2": "#d66555",
    "replica_ack_2": "#d66555",
    "replica_rpc_3": "#8f3f78",
    "replica_ack_3": "#8f3f78",
    "ack_control": "#b5484e",
    "primary_engine": "#4f9b65",
    "secondary_engine_2": "#74b85f",
    "secondary_engine_3": "#45a88d",
    "client": "#9b1c31",
    "coord": "#c94b5f",
    "primary_wal_mem": "#1f6f43",
    "secondary_wal_mem": "#3b8f5a",
    "rpc": "#c84b43",
    "reply": "#b8781e",
    "residual": "#d7d7d7",
    "queue": "#caa66a",
    "timing_error": "#d7d7d7",
    "e2e_marker": "#4f4f4f",
    "error": "#666666",
    "direction_mark": "#fff2e8",
    "direction_mark_edge": "#1b1b1b",
    "local_nvme": "#8fb9dc",
    "nvmf_secondary_1": "#5d93c5",
    "nvmf_secondary_2": "#2f6fa8",
}

DIRECTION_MARK_HEIGHT_RATIO = 0.46
DIRECTION_MARK_LINE_W_PT = 1.35
DIRECTION_MARK_PAD_PT = 3.6
PLOT_FONT_SIZE = 13

REPLICA_SEGMENT_STYLE = {
    "entry_rpc_control": ("Client RPC request", PALETTE["entry_control"]),
    "replica1_engine": ("PN KV", PALETTE["primary_engine"]),
    "replica2_rpc_control": ("SN 1 RPC", PALETTE["replica_rpc_2"]),
    "replica2_request_rpc_control": ("SN 1 RPC request", PALETTE["replica_rpc_2"]),
    "replica2_ack_rpc_control": ("SN 1 RPC response", PALETTE["replica_ack_2"]),
    "replica2_engine": ("SN 1 KV", PALETTE["secondary_engine_2"]),
    "replica3_rpc_control": ("SN 2 RPC", PALETTE["replica_rpc_3"]),
    "replica3_request_rpc_control": ("SN 2 RPC request", PALETTE["replica_rpc_3"]),
    "replica3_ack_rpc_control": ("SN 2 RPC response", PALETTE["replica_ack_3"]),
    "replica3_engine": ("SN 2 KV", PALETTE["secondary_engine_3"]),
    "ack_rpc_control": ("Client RPC response", PALETTE["ack_control"]),
    "local_nvme": ("Local NVMe", PALETTE["local_nvme"]),
    "replica2_nvmf": ("SN 1 NVMe-oF", PALETTE["nvmf_secondary_1"]),
    "replica3_nvmf": ("SN 2 NVMe-oF", PALETTE["nvmf_secondary_2"]),
}

RPC_DIRECTION = {
    "entry_rpc_control": "request",
    "ack_rpc_control": "response",
    "replica2_request_rpc_control": "request",
    "replica2_ack_rpc_control": "response",
    "replica3_request_rpc_control": "request",
    "replica3_ack_rpc_control": "response",
}

LEGEND_ORDER = [
    "entry_rpc_control",
    "replica1_engine",
    "replica2_request_rpc_control",
    "replica2_engine",
    "replica2_ack_rpc_control",
    "replica3_request_rpc_control",
    "replica3_engine",
    "replica3_ack_rpc_control",
    "local_nvme",
    "replica2_nvmf",
    "replica3_nvmf",
    "ack_rpc_control",
]

STANDARD_METRIC_SEGMENT_KEYS = list(LEGEND_ORDER)
STANDARD_METRIC_BRANCH_KEYS = [
    "branch_primary_offset_us",
    "branch_primary_total_us",
    "branch_primary_replica1_engine_us",
    "branch_primary_local_nvme_us",
    "branch_secondary_1_offset_us",
    "branch_secondary_1_total_us",
    "branch_secondary_1_replica2_request_rpc_control_us",
    "branch_secondary_1_replica2_engine_us",
    "branch_secondary_1_replica2_nvmf_us",
    "branch_secondary_1_replica2_ack_rpc_control_us",
    "branch_secondary_2_offset_us",
    "branch_secondary_2_total_us",
    "branch_secondary_2_replica3_request_rpc_control_us",
    "branch_secondary_2_replica3_engine_us",
    "branch_secondary_2_replica3_nvmf_us",
    "branch_secondary_2_replica3_ack_rpc_control_us",
]

FORBIDDEN_CASSANDRA_ROUND_TRIP_COLUMNS = (
    "branch_secondary_1_replica2_rpc_control_us",
    "branch_secondary_2_replica3_rpc_control_us",
    "branch_secondary_1_replica2_rpc_round_trip_control_us",
    "branch_secondary_2_replica3_rpc_round_trip_control_us",
)
LATENCY_CLOSURE_ABS_TOL_US = 50.0
LATENCY_CLOSURE_REL_TOL = 0.125
CASSANDRA_FAMILY_SYSTEMS = {"Cassandra", "DEPART"}

SYSTEM_DISPLAY_ORDER = [
    "Cassandra",
    "DEPART",
    "RubbleDB",
    "RPC-rep",
    "RocksDB ext4/rep-bdev",
    "RocksDB BlobFS/rep-bdev",
    "NoFDB TCP",
    "NoFDB RDMA",
]

SYSTEM_LABELS = {
    "cassandra": "Cassandra",
    "depart": "DEPART",
    "rubbledb": "RubbleDB",
    "nofdb_tcp": "NoFDB TCP",
    "nofdb rdma": "NoFDB RDMA",
    "nofdb_rdma": "NoFDB RDMA",
    "brpc_rocksdb_rdma": "RPC-rep",
    "brpc+rocksdb rpc-rep rdma": "RPC-rep",
    "kvs with rpc over rdma": "RPC-rep",
    "brpc_rocksdb_ext4_rep_bdev_rdma": "RocksDB ext4/rep-bdev",
    "brpc+rocksdb+ext4+rep-bdev rdma": "RocksDB ext4/rep-bdev",
    "ext4 rep-bdev": "RocksDB ext4/rep-bdev",
    "rocksdb ext4/rep-bdev": "RocksDB ext4/rep-bdev",
    "brpc_rocksdb_blobfs_rep_bdev_rdma": "RocksDB BlobFS/rep-bdev",
    "brpc+rocksdb+blobfs+rep-bdev rdma": "RocksDB BlobFS/rep-bdev",
    "blobfs rep-bdev": "RocksDB BlobFS/rep-bdev",
    "rocksdb blobfs/rep-bdev": "RocksDB BlobFS/rep-bdev",
}

CASSANDRA_COPY_ORDER = {
    "primary_copy": 1,
    "secondary_copy_1": 2,
    "secondary_copy_2": 3,
}

CASSANDRA_BRANCH_LABEL = {
    "primary_copy": "PN",
    "secondary_copy_1": "SN 1",
    "secondary_copy_2": "SN 2",
}

RUBBLE_EVENT_SPECS = {
    "client_send": {"source": "ycsb_client", "role": "client", "event": "client_send"},
    "client_wait_reply": {"source": "ycsb_client", "role": "client", "event": "client_wait_reply"},
    "client_reply": {"source": "ycsb_client", "role": "client", "event": "client_reply"},
    "repl_forward_head": {"source": "replicator", "event": "replicator_forward_head"},
    "repl_forward_tail": {"source": "replicator", "event": "replicator_forward_tail"},
    "repl_receive": {"source": "replicator", "role": "replicator", "event": "replicator_receive"},
    "repl_tail_reply_receive": {
        "source": "replicator",
        "role": "replicator",
        "event": "replicator_tail_reply_receive",
    },
    "repl_reply_to_client": {
        "source": "replicator",
        "role": "replicator",
        "event": "replicator_reply_to_client",
    },
    "head_receive": {"source": "db_node", "role": "head", "event": "server_receive"},
    "head_put": {"source": "db_node", "role": "head", "event": "server_put"},
    "head_forward": {"source": "db_node", "role": "head", "event": "server_forward_downstream"},
    "middle_receive": {"source": "db_node", "role": "middle", "event": "server_receive"},
    "middle_put": {"source": "db_node", "role": "middle", "event": "server_put"},
    "middle_forward": {"source": "db_node", "role": "middle", "event": "server_forward_downstream"},
    "tail_receive": {"source": "db_node", "role": "tail", "event": "server_receive"},
    "tail_get": {"source": "db_node", "role": "tail", "event": "server_get"},
    "tail_put": {"source": "db_node", "role": "tail", "event": "server_put"},
    "tail_reply": {"source": "db_node", "role": "tail", "event": "server_tail_reply"},
    "tail_reply_marker": {"source": "db_node", "role": "tail", "event": "server_tail_reply_marker"},
    "repl_reply_to_client_marker": {
        "source": "replicator",
        "role": "replicator",
        "event": "replicator_reply_to_client_marker",
    },
    "client_operation": {"source": "ycsb_client", "role": "client", "event": "client_operation"},
}

RUBBLE_ENHANCED_GAPS = {
    ("client_send", "repl_receive"): ("client_to_repl_rpc", "Client->repl RPC", PALETTE["rpc"]),
    ("repl_receive", "repl_forward_head"): ("repl_queue", "Repl queue", PALETTE["queue"]),
    ("repl_receive", "repl_forward_tail"): ("repl_queue", "Repl queue", PALETTE["queue"]),
    ("repl_forward_head", "head_receive"): ("repl_to_head_rpc", "Repl->head RPC", PALETTE["rpc"]),
    ("repl_forward_tail", "tail_receive"): ("repl_to_tail_rpc", "Repl->tail RPC", PALETTE["rpc"]),
    ("repl_receive", "tail_receive"): ("repl_to_tail_rpc", "Repl->tail RPC", PALETTE["rpc"]),
    ("head_receive", "head_put"): ("head_queue", "Head queue", PALETTE["queue"]),
    ("head_put", "head_forward"): ("head_post_put", "Head post-put", PALETTE["queue"]),
    ("head_forward", "middle_receive"): ("head_to_middle_rpc", "Head->middle RPC", PALETTE["rpc"]),
    ("head_forward", "tail_receive"): ("head_to_tail_rpc", "Head->tail RPC", PALETTE["rpc"]),
    ("head_put", "middle_receive"): ("head_to_middle_rpc", "Head->middle RPC", PALETTE["rpc"]),
    ("head_put", "tail_receive"): ("head_to_tail_rpc", "Head->tail RPC", PALETTE["rpc"]),
    ("middle_receive", "middle_put"): ("middle_queue", "Middle queue", PALETTE["queue"]),
    ("middle_put", "middle_forward"): ("middle_post_put", "Middle post-put", PALETTE["queue"]),
    ("middle_forward", "tail_receive"): ("middle_to_tail_rpc", "Middle->tail RPC", PALETTE["rpc"]),
    ("middle_put", "tail_receive"): ("middle_to_tail_rpc", "Middle->tail RPC", PALETTE["rpc"]),
    ("tail_receive", "tail_put"): ("tail_queue", "Tail queue", PALETTE["queue"]),
    ("tail_receive", "tail_get"): ("tail_queue", "Tail queue", PALETTE["queue"]),
    ("tail_get", "tail_reply"): ("tail_post_get", "Tail post-get", PALETTE["queue"]),
    ("tail_get", "tail_reply_marker"): ("tail_post_get", "Tail post-get", PALETTE["queue"]),
    ("tail_put", "tail_reply"): ("tail_post_put", "Tail post-put", PALETTE["queue"]),
    ("tail_put", "tail_reply_marker"): ("tail_post_put", "Tail post-put", PALETTE["queue"]),
    ("tail_reply", "repl_tail_reply_receive"): ("tail_to_repl_rpc", "Tail->repl RPC", PALETTE["rpc"]),
    ("tail_reply_marker", "repl_tail_reply_receive"): (
        "tail_to_repl_rpc",
        "Tail->repl RPC",
        PALETTE["rpc"],
    ),
    ("repl_tail_reply_receive", "repl_reply_to_client"): (
        "repl_reply_queue",
        "Repl reply queue",
        PALETTE["queue"],
    ),
    ("repl_tail_reply_receive", "repl_reply_to_client_marker"): (
        "repl_reply_queue",
        "Repl reply queue",
        PALETTE["queue"],
    ),
    ("repl_reply_to_client", "client_reply"): (
        "repl_to_client_rpc",
        "Repl->client RPC",
        PALETTE["rpc"],
    ),
    ("repl_reply_to_client_marker", "client_reply"): (
        "repl_to_client_rpc",
        "Repl->client RPC",
        PALETTE["rpc"],
    ),
}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--input",
        action="append",
        default=[],
        metavar="SYSTEM[:THREADS]=RAW_ROUND",
        help="Breakdown raw round directory for one system/thread.",
    )
    parser.add_argument(
        "--metrics-input",
        type=Path,
        help="Plot-ready latency-breakdown TSV, usually from paper_current/.",
    )
    parser.add_argument(
        "--rf",
        type=int,
        action="append",
        default=[],
        help="RF to include. Pass twice for the formal RF=2/RF=3 panel.",
    )
    parser.add_argument("--out", type=Path)
    parser.add_argument("--metrics-out", type=Path)
    parser.add_argument("--title", default="")
    parser.add_argument(
        "--require-complete-ops",
        type=int,
        default=0,
        help="Fail unless every plotted row has this complete_ops value.",
    )
    parser.add_argument(
        "--operation-kind",
        choices=["random_write", "random_read"],
        default="random_write",
        help="Operation represented by raw inputs. Metrics input can contain both.",
    )
    return parser.parse_args()


def operation_label(operation_kind: str) -> str:
    if operation_kind == "random_read":
        return "Random Read"
    return "Random Write"


def operation_phase(operation_kind: str) -> str:
    return "run" if operation_kind == "random_read" else "load"


def operation_ycsb_section(operation_kind: str) -> str:
    return "READ" if operation_kind == "random_read" else "INSERT"


def operation_from_phase(phase: str) -> str:
    return "random_read" if phase.startswith("run") else "random_write"


def parse_input(value: str) -> tuple[str, int | None, Path]:
    if "=" not in value:
        raise SystemExit(f"--input must be SYSTEM[:THREADS]=RAW_ROUND, got: {value}")
    system_spec, path = value.split("=", 1)
    system_spec = system_spec.strip()
    threads: int | None = None
    if ":" in system_spec:
        system, thread_text = system_spec.rsplit(":", 1)
        system = system.strip()
        try:
            threads = int(thread_text.strip())
        except ValueError:
            raise SystemExit(f"invalid thread count in --input: {value}") from None
    else:
        system = system_spec
    if not system:
        raise SystemExit(f"empty system name in --input: {value}")
    return system, threads, Path(path)


def row_float(row: dict[str, str], key: str, default: float = 0.0) -> float:
    try:
        return float(row.get(key, "") or default)
    except ValueError:
        return default


def row_int(row: dict[str, str], key: str, default: int = 0) -> int:
    try:
        return int(float(row.get(key, "") or default))
    except ValueError:
        return default


def is_cassandra_family_system(system: str) -> bool:
    return system in CASSANDRA_FAMILY_SYSTEMS


def latency_closure_tolerance_us(avg_e2e_us: float) -> float:
    return max(LATENCY_CLOSURE_ABS_TOL_US, abs(avg_e2e_us) * LATENCY_CLOSURE_REL_TOL)


def reject_cassandra_round_trip_metrics(row: dict[str, str]) -> None:
    method = row.get("breakdown_method", "")
    if method == "cassandra_family_trace_round_trip":
        raise SystemExit(
            f"{row.get('system', 'Cassandra-family')}: collapsed RPC RTT metrics "
            "are diagnostic-only and forbidden for formal latency-breakdown plots"
        )
    for column in FORBIDDEN_CASSANDRA_ROUND_TRIP_COLUMNS:
        if row_float(row, column) > 0.0:
            raise SystemExit(
                f"{row.get('system', 'Cassandra-family')}: forbidden collapsed RPC RTT "
                f"column {column} is nonzero"
            )


def validate_cassandra_latency_closure(system: str, avg_e2e_us: float, measured_total_us: float) -> None:
    if not is_cassandra_family_system(system) or avg_e2e_us <= 0.0:
        return
    error_us = avg_e2e_us - measured_total_us
    tolerance_us = latency_closure_tolerance_us(avg_e2e_us)
    if abs(error_us) > tolerance_us:
        raise SystemExit(
            f"{system}: latency breakdown does not close to sampled E2E "
            f"(avg_e2e={avg_e2e_us:.3f} us, measured={measured_total_us:.3f} us, "
            f"error={error_us:.3f} us, tolerance={tolerance_us:.3f} us)"
        )


def segment_from_metrics(key: str, row: dict[str, str], column: str) -> dict[str, object] | None:
    value = row_float(row, column)
    if value <= 0:
        return None
    return cassandra_segment(key, value)


def branch_from_metrics(
    row: dict[str, str],
    role: str,
    label: str,
    segment_columns: list[tuple[str, str]],
) -> dict[str, object]:
    segments: list[dict[str, object]] = []
    for key, column in segment_columns:
        segment = segment_from_metrics(key, row, column)
        if segment is not None:
            segments.append(segment)
    return {
        "role": role,
        "label": label,
        "offset_us": row_float(row, f"branch_{role}_offset_us"),
        "branch_total_us": row_float(
            row,
            f"branch_{role}_total_us",
            sum(float(segment["width"]) for segment in segments),
        ),
        "segments": segments,
    }


def add_segment_width(segments: list[dict[str, object]], key: str, width: float) -> None:
    if width <= 1e-9:
        return
    for segment in segments:
        if segment.get("key") == key:
            segment["width"] = float(segment.get("width", 0.0)) + width
            return
    segments.insert(0, cassandra_segment(key, width))


def branch_offset_rpc_key(branch: dict[str, object]) -> str:
    role = str(branch.get("role", ""))
    if role == "secondary_1":
        return "replica2_request_rpc_control"
    if role == "secondary_2":
        return "replica3_request_rpc_control"
    return "entry_rpc_control"


def normalize_fanout_branch_offsets(group: dict[str, object]) -> None:
    """Classify fan-out branch offsets as request-side RPC work.

    Some traces mark fan-out before any actual branch begins.  Leaving that
    duration as branch whitespace makes the visible colored bar shorter than
    the end-to-end marker.  The offset is not KV-engine work, so the common
    portion is folded into the global Req. RPC segment and any remaining
    per-branch skew is folded into that branch's request RPC segment.
    """

    if group.get("fanout_style") != "split":
        return
    branches = [branch for branch in group.get("branches", []) if branch.get("segments")]
    if not branches:
        return
    offsets = [max(float(branch.get("offset_us", 0.0)), 0.0) for branch in branches]
    common_offset = min(offsets) if offsets else 0.0
    segments = list(group.get("segments", []))
    add_segment_width(segments, "entry_rpc_control", common_offset)
    group["segments"] = segments

    for branch in branches:
        old_offset = max(float(branch.get("offset_us", 0.0)), 0.0)
        segment_total = sum(float(segment["width"]) for segment in branch.get("segments", []))
        old_total = max(float(branch.get("branch_total_us", 0.0)), old_offset + segment_total)
        branch_span = max(old_total - old_offset, segment_total)
        new_offset = max(old_offset - common_offset, 0.0)
        branch_segments = list(branch.get("segments", []))
        add_segment_width(branch_segments, branch_offset_rpc_key(branch), new_offset)
        branch["segments"] = branch_segments
        branch["offset_us"] = 0.0
        branch["branch_total_us"] = branch_span + new_offset


def normalize_fanout_offsets(groups: list[dict[str, object]]) -> None:
    for group in groups:
        normalize_fanout_branch_offsets(group)


def load_metrics_groups(
    path: Path,
    expected_rf: int | None,
    operation_kind: str | None = None,
) -> list[dict[str, object]]:
    groups: list[dict[str, object]] = []
    with path.open(newline="") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for row in reader:
            reject_cassandra_round_trip_metrics(row)
            validate_cassandra_latency_closure(
                row.get("system", ""),
                row_float(row, "avg_e2e_us"),
                row_float(row, "measured_total_us"),
            )
            row_operation = row.get("operation_kind", "random_write") or "random_write"
            if operation_kind is not None and row_operation != operation_kind:
                continue
            rf_value = row_int(row, "rf", expected_rf or 0)
            if expected_rf is not None and rf_value != expected_rf:
                continue
            branches = [
                branch_from_metrics(
                    row,
                    "primary",
                    "PN",
                    [
                        ("replica1_engine", "branch_primary_replica1_engine_us"),
                        ("local_nvme", "branch_primary_local_nvme_us"),
                    ],
                ),
                branch_from_metrics(
                    row,
                    "secondary_1",
                    "SN 1",
                    [
                        (
                            "replica2_request_rpc_control",
                            "branch_secondary_1_replica2_request_rpc_control_us",
                        ),
                        ("replica2_engine", "branch_secondary_1_replica2_engine_us"),
                        ("replica2_nvmf", "branch_secondary_1_replica2_nvmf_us"),
                        (
                            "replica2_ack_rpc_control",
                            "branch_secondary_1_replica2_ack_rpc_control_us",
                        ),
                    ],
                ),
                branch_from_metrics(
                    row,
                    "secondary_2",
                    "SN 2",
                    [
                        (
                            "replica3_request_rpc_control",
                            "branch_secondary_2_replica3_request_rpc_control_us",
                        ),
                        ("replica3_engine", "branch_secondary_2_replica3_engine_us"),
                        ("replica3_nvmf", "branch_secondary_2_replica3_nvmf_us"),
                        (
                            "replica3_ack_rpc_control",
                            "branch_secondary_2_replica3_ack_rpc_control_us",
                        ),
                    ],
                ),
            ][:rf_value]
            branches = [
                branch
                for branch in branches
                if branch["segments"] and float(branch.get("branch_total_us", 0.0)) > 0
            ]
            if branches:
                segments = [
                    segment
                    for segment in [
                        segment_from_metrics("entry_rpc_control", row, "entry_rpc_control"),
                        segment_from_metrics("replica1_engine", row, "replica1_engine"),
                        segment_from_metrics("ack_rpc_control", row, "ack_rpc_control"),
                    ]
                    if segment is not None
                ]
            else:
                segments = [
                    segment
                    for segment in (
                        segment_from_metrics(key, row, key)
                        for key in LEGEND_ORDER
                    )
                    if segment is not None
                ]
            group = {
                "system": row["system"],
                "operation_kind": row_operation,
                "rf": rf_value,
                "threads": row_int(row, "threads", 1),
                "complete_ops": row_int(row, "complete_ops", 0),
                "avg_e2e": row_float(row, "avg_e2e_us"),
                "measured_total": row_float(row, "measured_total_us"),
                "segments": segments,
                "branches": branches,
                "fanout_us": max(
                    (float(branch.get("branch_total_us", 0.0)) for branch in branches),
                    default=0.0,
                ),
                "fanout_style": "split" if branches else "stack",
                "metadata": {},
                "breakdown_method": row.get("breakdown_method", ""),
                "sync_max_error_us": row_float(row, "sync_max_error_us"),
                "sync_domains": row.get("sync_domains", ""),
                "timing_error_signed_us": row_float(row, "timing_error_signed_us"),
                "timing_error_op_avg_us": row_float(row, "timing_error_op_avg_us"),
            }
            plot_visible_total = row_float(row, "plot_visible_total_us")
            if plot_visible_total <= 0.0:
                plot_visible_total = group_plot_total(group)
            group["plot_visible_total"] = plot_visible_total
            group["plot_geometry_residual_us"] = row_float(
                row,
                "plot_geometry_residual_us",
                float(group["measured_total"]) - plot_visible_total,
            )
            groups.append(group)
    if not groups:
        raise SystemExit(f"no metrics rows found in {path}")
    return groups


def validate_plot_groups(groups: list[dict[str, object]], require_complete_ops: int = 0) -> None:
    seen: dict[tuple[str, int, int, str], dict[str, object]] = {}
    for group in groups:
        system = str(group.get("system", ""))
        rf_value = int(group.get("rf", 0))
        threads = int(group.get("threads", 1))
        operation_kind = str(group.get("operation_kind", "random_write"))
        key = (system, rf_value, threads, operation_kind)
        if key in seen:
            raise SystemExit(
                f"duplicate Experiment 05 latency-breakdown row for system={system} "
                f"rf={rf_value} threads={threads} operation={operation_kind}"
            )
        seen[key] = group
        if require_complete_ops > 0:
            complete_ops = int(group.get("complete_ops", 0))
            if complete_ops != require_complete_ops:
                raise SystemExit(
                    f"{system} rf={rf_value} threads={threads} operation={operation_kind}: "
                    f"complete_ops={complete_ops}, expected {require_complete_ops}"
                )


def read_kv_file(path: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    if not path.exists():
        return result
    for line in path.read_text().splitlines():
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        result[key.strip()] = value.strip()
    return result


def read_breakdown_rows(raw_round: Path) -> list[dict[str, object]]:
    rows: list[dict[str, object]] = []
    for path in sorted(raw_round.rglob("breakdown/*.tsv")):
        with path.open(newline="") as handle:
            reader = csv.DictReader(handle, delimiter="\t")
            for row in reader:
                try:
                    row["op_id_i"] = int(str(row["op_id"]))
                    row["duration_us"] = int(str(row["duration_ns"])) / 1000.0
                except (KeyError, TypeError, ValueError):
                    continue
                for name in [
                    "start_ns",
                    "end_ns",
                    "ref_start_ns",
                    "ref_end_ns",
                    "offset_to_client_ns",
                    "offset_error_ns",
                ]:
                    try:
                        row[name + "_i"] = int(str(row.get(name, "0") or "0"))
                    except ValueError:
                        row[name + "_i"] = 0
                row["__path"] = str(path)
                rows.append(row)
    return rows


def parse_ycsb_export_metric(path: Path, section: str, metric: str) -> float | None:
    if not path.exists():
        return None
    with path.open(newline="") as handle:
        reader = csv.reader(handle)
        for row in reader:
            if len(row) < 3:
                continue
            row_section = row[0].strip()
            row_metric = row[1].strip()
            if row_section == f"[{section}]" and row_metric == metric:
                try:
                    return float(row[2].strip())
                except ValueError:
                    return None
    return None


def read_first_round_env(raw_root: Path) -> dict[str, str]:
    direct = raw_root / "client" / "round.env"
    if direct.exists():
        return read_kv_file(direct)
    for path in sorted(raw_root.rglob("client/round.env")):
        metadata = read_kv_file(path)
        if metadata:
            return metadata
    return {}


def matches(row: dict[str, object], spec: dict[str, str]) -> bool:
    return all(row.get(key) == value for key, value in spec.items())


def carried_matches(row: dict[str, object], spec: dict[str, str]) -> bool:
    if row.get("source") != "trace_carried":
        return False
    if row.get("event") != spec.get("event"):
        return False
    if "role" in spec and row.get("role") != spec["role"]:
        return False
    return True


def event_durations(op_rows: list[dict[str, object]], spec: dict[str, str]) -> list[float]:
    carried = [
        float(row["duration_us"])
        for row in op_rows
        if carried_matches(row, spec)
    ]
    if carried:
        return carried
    return [
        float(row["duration_us"])
        for row in op_rows
        if matches(row, spec)
    ]


def best_event_row(op_rows: list[dict[str, object]], spec: dict[str, str]) -> dict[str, object] | None:
    carried = [row for row in op_rows if carried_matches(row, spec)]
    candidates = carried if carried else [row for row in op_rows if matches(row, spec)]
    timestamped = [
        row
        for row in candidates
        if int(row.get("end_ns_i", 0)) >= int(row.get("start_ns_i", 0))
        and int(row.get("end_ns_i", 0)) > 0
    ]
    if timestamped:
        return timestamped[0]
    return candidates[0] if candidates else None


def build_clock_offsets(rows: list[dict[str, object]]) -> dict[str, dict[str, object]]:
    clock_domains = {
        str(row.get("clock_domain") or "")
        for row in rows
        if str(row.get("clock_domain") or "")
    }
    missing_domain_rows = [
        row
        for row in rows
        if not str(row.get("clock_domain") or "")
        and (int(row.get("start_ns_i", 0)) > 0 or int(row.get("end_ns_i", 0)) > 0)
    ]
    if missing_domain_rows:
        raise SystemExit(
            "formal latency-breakdown data must include ptp_realtime "
            f"clock_domain values on every timed row; missing={len(missing_domain_rows)}"
        )
    bad_domains = sorted(
        domain
        for domain in clock_domains
        if not domain.startswith("ptp_realtime:")
    )
    if bad_domains:
        raise SystemExit(
            "formal latency-breakdown data must use synchronized ptp_realtime "
            f"clock domains; found legacy/fallback domains: {', '.join(bad_domains[:8])}"
        )
    if clock_domains:
        return {"__ptp_realtime__": {"offset_error_ns_i": 0, "offset_to_client_ns_i": 0}}
    if rows:
        raise SystemExit(
            "formal latency-breakdown data must include ptp_realtime "
            "clock_domain values; found only legacy rows without clock_domain"
        )
    offsets: dict[str, dict[str, object]] = {}
    for row in rows:
        if row.get("source") != "time_sync" or row.get("event") != "time_sync":
            continue
        domain = str(row.get("clock_domain") or "")
        if not domain:
            continue
        error_ns = int(row.get("offset_error_ns_i", 0))
        current = offsets.get(domain)
        if current is None or error_ns < int(current.get("offset_error_ns_i", 0)):
            offsets[domain] = row
    return offsets


def row_ref_time_ns(row: dict[str, object], field: str, offsets: dict[str, dict[str, object]]) -> float | None:
    value = int(row.get(field + "_i", 0))
    if value <= 0:
        return None
    domain = str(row.get("clock_domain") or "")
    if domain and not domain.startswith("ptp_realtime:"):
        raise SystemExit(f"legacy/fallback clock domain is forbidden: {domain}")
    return float(value)


def row_ref_span_us(
    row: dict[str, object], offsets: dict[str, dict[str, object]]
) -> tuple[float, float] | None:
    start_ns = row_ref_time_ns(row, "start_ns", offsets)
    end_ns = row_ref_time_ns(row, "end_ns", offsets)
    if start_ns is None or end_ns is None:
        return None
    return start_ns / 1000.0, end_ns / 1000.0


def require_ptp_realtime_domain(row: dict[str, object], label: str) -> None:
    domain = str(row.get("clock_domain") or "")
    if not domain.startswith("ptp_realtime:"):
        raise SystemExit(
            f"{label}: formal Experiment 05 tracing requires synchronized "
            f"ptp_realtime clock_domain, found {domain or '<missing>'}"
        )


def ptp_ns(row: dict[str, object], field: str, label: str) -> int:
    require_ptp_realtime_domain(row, label)
    for key in (field + "_i", field):
        if key in row:
            try:
                value = int(str(row.get(key, "0") or "0"))
            except ValueError:
                value = 0
            if value > 0:
                return value
    raise SystemExit(f"{label}: missing positive {field} for synchronized tracing")


def positive_delta_us(end_ns: int, start_ns: int) -> float:
    return max((end_ns - start_ns) / 1000.0, 0.0)


def average(values: list[float]) -> float:
    return statistics.mean(values) if values else 0.0


def display_system_name(system: str) -> str:
    key = system.strip().lower()
    return SYSTEM_LABELS.get(key, system.strip())


def system_sort_key(system: str) -> tuple[int, str]:
    label = display_system_name(system)
    try:
        return SYSTEM_DISPLAY_ORDER.index(label), label
    except ValueError:
        return len(SYSTEM_DISPLAY_ORDER), label


def plot_system_label(system: str) -> str:
    return display_system_name(system)


def add_value(values: dict[str, float], key: str, amount: float) -> None:
    values[key] = values.get(key, 0.0) + amount


def sum_keys(values: dict[str, float], keys: list[str]) -> float:
    return sum(values.get(key, 0.0) for key in keys)


def segment_direction(key: str) -> str:
    return RPC_DIRECTION.get(key, "")


def make_segment(key: str, label: str, width: float, color: str) -> dict[str, object]:
    segment: dict[str, object] = {
        "key": key,
        "label": label,
        "width": max(width, 0.0),
        "color": color,
    }
    direction = segment_direction(key)
    if direction:
        segment["direction"] = direction
    return segment


def rubbledb_generic_segment_defs(has_middle: bool) -> list[tuple[str, str, str, list[str]]]:
    """Replica-aware buckets shared with fan-out systems.

    RubbleDB is a chain, so replica request paths are sequential. Cassandra and
    DEPART will use the same vocabulary after fan-out, but draw replica branches
    in parallel instead of stacking every replica path onto the main bar.
    """

    defs: list[tuple[str, str, str, list[str]]] = [
        (
            "entry_rpc_control",
            "Client RPC request",
            PALETTE["entry_control"],
            [
                "client_pre_send",
                "client_send",
                "client_to_repl_rpc",
                "repl_queue",
                "repl_forward_head",
                "repl_to_head_rpc",
                "head_queue",
            ],
        ),
        (
            "replica1_engine",
            "PN KV",
            PALETTE["primary_engine"],
            ["head_put"],
        ),
    ]
    if has_middle:
        defs.extend(
            [
                (
                    "replica2_request_rpc_control",
                    "SN 1 RPC request",
                    PALETTE["replica_rpc_2"],
                    [
                        "head_post_put",
                        "head_forward",
                        "head_to_middle_rpc",
                        "middle_queue",
                    ],
                ),
                    (
                        "replica2_engine",
                        "SN 1 KV",
                        PALETTE["secondary_engine_2"],
                        ["middle_put"],
                ),
                (
                    "replica3_request_rpc_control",
                    "SN 2 RPC request",
                    PALETTE["replica_rpc_3"],
                    [
                        "middle_post_put",
                        "middle_forward",
                        "middle_to_tail_rpc",
                        "tail_queue",
                    ],
                ),
                    (
                        "replica3_engine",
                        "SN 2 KV",
                        PALETTE["secondary_engine_3"],
                        ["tail_put"],
                ),
            ]
        )
    else:
        defs.extend(
            [
                (
                    "replica2_request_rpc_control",
                    "SN 1 RPC request",
                    PALETTE["replica_rpc_2"],
                    [
                        "head_post_put",
                        "head_forward",
                        "head_to_tail_rpc",
                        "tail_queue",
                    ],
                ),
                (
                    "replica2_engine",
                    "SN 1 KV",
                    PALETTE["secondary_engine_2"],
                    ["tail_put"],
                ),
            ]
        )
    defs.append(
        (
            "ack_rpc_control",
            "Client RPC response",
            PALETTE["ack_control"],
            [
                "tail_post_put",
                "tail_reply",
                "tail_to_repl_rpc",
                "repl_reply_queue",
                "repl_reply_to_client",
                "client_post_reply",
                "repl_to_client_rpc",
            ],
        )
    )
    return defs


def rubbledb_enhanced_sequence(has_middle: bool) -> list[tuple[str, bool, str, str]]:
    sequence: list[tuple[str, bool, str, str]] = [
        ("client_send", True, "Client submit", PALETTE["client"]),
        ("repl_receive", False, "", ""),
        ("repl_forward_head", True, "Replicator dispatch", PALETTE["coord"]),
        ("head_receive", False, "", ""),
        ("head_put", True, "Head WAL+mem", PALETTE["primary_wal_mem"]),
    ]
    if has_middle:
        sequence.extend(
            [
                ("middle_receive", False, "", ""),
                ("middle_put", True, "Middle WAL+mem", PALETTE["secondary_wal_mem"]),
            ]
        )
    sequence.extend(
        [
            ("tail_receive", False, "", ""),
            ("tail_put", True, "Tail WAL+mem", PALETTE["secondary_wal_mem"]),
            ("tail_reply_marker", True, "Tail ack send", PALETTE["reply"]),
            ("repl_tail_reply_receive", False, "", ""),
            ("repl_reply_to_client", True, "Repl reply send", PALETTE["reply"]),
            ("client_reply", False, "", ""),
        ]
    )
    return sequence


def aggregate_rubbledb_enhanced(
    system: str,
    rows: list[dict[str, object]],
    rf_value: int,
    has_middle: bool,
) -> dict[str, object] | None:
    offsets = build_clock_offsets(rows)
    if not offsets:
        return None

    by_op: dict[int, list[dict[str, object]]] = defaultdict(list)
    for row in rows:
        op_id = int(row["op_id_i"])
        if op_id > 0:
            by_op[op_id].append(row)

    sequence = rubbledb_enhanced_sequence(has_middle)
    complete: list[dict[str, float]] = []
    signed_errors: list[float] = []
    used_domains: set[str] = set()

    for op_id, op_rows in by_op.items():
        event_rows: dict[str, dict[str, object]] = {}
        event_spans: dict[str, tuple[float, float]] = {}
        for event_key, _, _, _ in sequence + [("client_operation", True, "", "")]:
            row = best_event_row(op_rows, RUBBLE_EVENT_SPECS[event_key])
            if row is None:
                break
            span = row_ref_span_us(row, offsets)
            if span is None:
                break
            event_rows[event_key] = row
            event_spans[event_key] = span
        if "client_operation" not in event_spans:
            continue
        if any(event_key not in event_spans for event_key, _, _, _ in sequence):
            continue

        values: dict[str, float] = {"op_id": float(op_id)}
        measured = 0.0
        prev_event_key: str | None = None
        prev_end: float | None = None
        operation_start_us, operation_end_us = event_spans["client_operation"]
        first_start_us = event_spans[sequence[0][0]][0]
        add_value(values, "client_pre_send", max(first_start_us - operation_start_us, 0.0))
        measured += values["client_pre_send"]
        for event_key, is_local, label, color in sequence:
            start_us, end_us = event_spans[event_key]
            if prev_event_key is not None and prev_end is not None:
                gap_key, gap_label, _ = RUBBLE_ENHANCED_GAPS.get(
                    (prev_event_key, event_key),
                    (prev_event_key + "_to_" + event_key, "RPC/queue", PALETTE["queue"]),
                )
                gap_us = max(start_us - prev_end, 0.0)
                add_value(values, gap_key, gap_us)
                measured += gap_us
            if is_local:
                duration_us = max(end_us - start_us, 0.0)
                add_value(values, event_key, duration_us)
                measured += duration_us
            prev_event_key = event_key
            prev_end = end_us
            domain = str(event_rows[event_key].get("clock_domain") or "")
            if (
                domain
                and not domain.startswith("ycsb_client:")
                and not domain.startswith("replicator:")
            ):
                used_domains.add(domain)

        last_end_us = event_spans[sequence[-1][0]][1]
        add_value(values, "client_post_reply", max(operation_end_us - last_end_us, 0.0))
        measured += values["client_post_reply"]

        e2e_us = max(operation_end_us - operation_start_us, 0.0)
        signed_error = e2e_us - measured
        values["client_operation"] = e2e_us
        values["timing_error"] = max(signed_error, 0.0)
        values["timing_error_signed"] = signed_error
        signed_errors.append(signed_error)
        complete.append(values)

    if not complete:
        return None

    avg_segments: list[dict[str, object]] = []
    for key, label, color, source_keys in rubbledb_generic_segment_defs(has_middle):
        width = average([sum_keys(item, source_keys) for item in complete])
        if width <= 0:
            continue
        avg_segments.append(make_segment(key, label, width, color))

    sync_errors_us = [
        int(row.get("offset_error_ns_i", 0)) / 1000.0
        for domain, row in offsets.items()
        if not domain.startswith("replicator:")
    ]
    avg_e2e = average([item["client_operation"] for item in complete])
    measured_total = sum(float(segment["width"]) for segment in avg_segments)
    return {
        "system": system,
        "rf": rf_value,
        "complete_ops": len(complete),
        "avg_e2e": avg_e2e,
        "measured_total": measured_total,
        "segments": avg_segments,
        "branches": [],
        "fanout_us": None,
        "metadata": {},
        "breakdown_method": "time_sync",
        "sync_max_error_us": max(sync_errors_us) if sync_errors_us else 0.0,
        "sync_domains": ",".join(sorted(used_domains)),
        "timing_error_signed_us": avg_e2e - measured_total,
        "timing_error_op_avg_us": average(signed_errors),
    }


def aggregate_rubbledb_read(
    system: str,
    rows: list[dict[str, object]],
    rf_value: int,
    metadata: dict[str, str],
    round_name: str,
) -> dict[str, object]:
    offsets = build_clock_offsets(rows)
    if not offsets:
        raise SystemExit(f"{system}: RubbleDB read breakdown needs time_sync rows")

    by_op: dict[int, list[dict[str, object]]] = defaultdict(list)
    for row in rows:
        if str(row.get("phase") or "") not in {"", "run"}:
            continue
        is_write = str(row.get("is_write") or "").lower()
        op_type = str(row.get("op_type") or "").upper()
        if is_write in {"true", "1"} or op_type not in {"", "GET", "SCAN"}:
            continue
        op_id = int(row["op_id_i"])
        if op_id > 0:
            by_op[op_id].append(row)

    sequence: list[tuple[str, bool]] = [
        ("client_send", True),
        ("repl_receive", False),
        ("tail_receive", False),
        ("tail_get", True),
        ("tail_reply_marker", True),
        ("repl_tail_reply_receive", False),
        ("repl_reply_to_client_marker", True),
        ("client_reply", False),
    ]
    complete: list[dict[str, float]] = []
    signed_errors: list[float] = []
    used_domains: set[str] = set()
    sync_errors_us = [
        int(row.get("offset_error_ns_i", 0)) / 1000.0
        for domain, row in offsets.items()
        if not domain.startswith("replicator:")
    ]

    for op_id, op_rows in by_op.items():
        event_rows: dict[str, dict[str, object]] = {}
        event_spans: dict[str, tuple[float, float]] = {}
        for event_key, _ in sequence + [("client_operation", True)]:
            row = best_event_row(op_rows, RUBBLE_EVENT_SPECS[event_key])
            if row is None:
                break
            span = row_ref_span_us(row, offsets)
            if span is None:
                break
            event_rows[event_key] = row
            event_spans[event_key] = span
        if "client_operation" not in event_spans:
            continue
        if any(event_key not in event_spans for event_key, _ in sequence):
            continue

        operation_start_us, operation_end_us = event_spans["client_operation"]
        first_start_us = event_spans[sequence[0][0]][0]
        client_pre_send_us = max(first_start_us - operation_start_us, 0.0)

        values: dict[str, float] = {"op_id": float(op_id)}
        measured = client_pre_send_us
        add_value(values, "client_pre_send", client_pre_send_us)
        prev_event_key: str | None = None
        prev_end: float | None = None
        for event_key, is_local in sequence:
            start_us, end_us = event_spans[event_key]
            if prev_event_key is not None and prev_end is not None:
                gap_key, _, _ = RUBBLE_ENHANCED_GAPS.get(
                    (prev_event_key, event_key),
                    (prev_event_key + "_to_" + event_key, "RPC/queue", PALETTE["queue"]),
                )
                gap_us = max(start_us - prev_end, 0.0)
                add_value(values, gap_key, gap_us)
                measured += gap_us
            if is_local:
                duration_us = max(end_us - start_us, 0.0)
                add_value(values, event_key, duration_us)
                measured += duration_us
            prev_event_key = event_key
            prev_end = end_us
            domain = str(event_rows[event_key].get("clock_domain") or "")
            if (
                domain
                and not domain.startswith("ycsb_client:")
                and not domain.startswith("replicator:")
            ):
                used_domains.add(domain)

        last_end_us = event_spans[sequence[-1][0]][1]
        client_post_reply_us = max(operation_end_us - last_end_us, 0.0)
        add_value(values, "client_post_reply", client_post_reply_us)
        measured += client_post_reply_us

        e2e_us = max(operation_end_us - operation_start_us, 0.0)
        signed_error = e2e_us - measured
        signed_errors.append(signed_error)
        complete.append(
            {
                "avg_e2e": e2e_us,
                "entry_us": sum_keys(
                    values,
                    [
                        "client_send",
                        "client_to_repl_rpc",
                        "repl_to_tail_rpc",
                        "tail_queue",
                        "client_pre_send",
                    ],
                ),
                "primary_kv_us": values.get("tail_get", 0.0),
                "ack_us": sum_keys(
                    values,
                    [
                        "tail_post_get",
                        "tail_reply_marker",
                        "tail_to_repl_rpc",
                        "repl_reply_queue",
                        "repl_reply_to_client_marker",
                        "repl_to_client_rpc",
                        "client_post_reply",
                    ],
                ),
            }
        )

    if not complete:
        raise SystemExit(
            f"{system}: no complete RubbleDB read breakdown operations found; "
            "expected client, replicator, tail server_get, tail_reply, and time_sync rows"
        )

    entry_avg = average([item["entry_us"] for item in complete])
    primary_kv_avg = average([item["primary_kv_us"] for item in complete])
    ack_avg = average([item["ack_us"] for item in complete])
    avg_e2e = average([item["avg_e2e"] for item in complete])
    measured_total = entry_avg + primary_kv_avg + ack_avg
    segments = [
        cassandra_segment("entry_rpc_control", entry_avg),
        cassandra_segment("replica1_engine", primary_kv_avg),
        cassandra_segment("ack_rpc_control", ack_avg),
    ]
    segments = [segment for segment in segments if float(segment["width"]) > 0]
    return {
        "system": system,
        "operation_kind": "random_read",
        "rf": rf_value,
        "threads": int(metadata.get("threads") or 1),
        "complete_ops": len(complete),
        "avg_e2e": avg_e2e,
        "measured_total": measured_total,
        "plot_visible_total": sum(float(segment["width"]) for segment in segments),
        "segments": segments,
        "branches": [],
        "fanout_us": None,
        "fanout_style": "stack",
        "metadata": metadata,
        "breakdown_method": "rubbledb_read_time_sync",
        "sync_max_error_us": max(sync_errors_us) if sync_errors_us else 0.0,
        "sync_domains": ",".join(sorted(used_domains)),
        "timing_error_signed_us": avg_e2e - measured_total,
        "timing_error_op_avg_us": average(signed_errors),
        "plot_geometry_residual_us": 0.0,
        "round_name": round_name,
    }


def rubbledb_round_metadata(
    raw_root: Path,
    expected_rf: int,
    expected_threads: int | None,
    operation_kind: str = "random_write",
) -> tuple[Path, dict[str, str]]:
    def round_root_from_env(env_path: Path) -> Path:
        # RubbleDB round.env lives under <round>/client/.  The write breakdown
        # also needs sibling server_*/breakdown rows, so aggregation must start
        # from the round root rather than the client directory.
        return env_path.parent.parent if env_path.parent.name == "client" else env_path.parent

    candidates: list[tuple[Path, dict[str, str]]] = []
    target_phase = operation_phase(operation_kind)
    direct = raw_root / "client" / "round.env"
    env_paths = [direct] if direct.exists() else sorted(raw_root.rglob("client/round.env"))
    for env_path in env_paths:
        metadata = read_kv_file(env_path)
        if not metadata:
            continue
        if metadata.get("baseline", "").lower() != "rubbledb":
            continue
        phase = metadata.get("phase", "")
        if target_phase == "load":
            if phase not in {"", "load"}:
                continue
        elif phase != "run":
            continue
        if int(metadata.get("replication_factor", expected_rf)) != expected_rf:
            continue
        metadata_threads = metadata.get("threads")
        if expected_threads is not None:
            if metadata_threads != str(expected_threads):
                continue
        elif metadata_threads not in {"", None, "1"}:
            continue
        candidates.append((round_root_from_env(env_path), metadata))

    if len(candidates) != 1:
        label = f"RubbleDB RF={expected_rf} thread={expected_threads or 1}"
        if not candidates:
            raise SystemExit(f"{label}: no load round.env found under {raw_root}")
        names = ", ".join(path.as_posix() for path, _ in candidates)
        raise SystemExit(f"{label}: multiple candidate rounds under {raw_root}: {names}")
    return candidates[0]


def aggregate_rubbledb(
    system: str,
    raw_round: Path,
    expected_rf: int,
    expected_threads: int | None = None,
    operation_kind: str = "random_write",
) -> dict[str, object]:
    selected_root, metadata = rubbledb_round_metadata(
        raw_round,
        expected_rf,
        expected_threads,
        operation_kind,
    )
    rf_value = int(metadata.get("replication_factor", expected_rf))
    if rf_value != expected_rf:
        raise SystemExit(f"{system}: raw round RF={rf_value}, expected RF={expected_rf}")

    rows = read_breakdown_rows(selected_root)
    if operation_kind == "random_read":
        return aggregate_rubbledb_read(system, rows, rf_value, metadata, selected_root.name)
    by_op: dict[int, list[dict[str, object]]] = defaultdict(list)
    for row in rows:
        op_id = int(row["op_id_i"])
        if op_id > 0:
            by_op[op_id].append(row)

    middle_spec = RUBBLE_EVENT_SPECS["middle_put"]
    has_middle = any(
        matches(row, middle_spec) or carried_matches(row, middle_spec)
        for row in rows
    )
    enhanced = aggregate_rubbledb_enhanced(system, rows, rf_value, has_middle)
    if enhanced is not None:
        enhanced["metadata"] = metadata
        enhanced["round_name"] = selected_root.name
        enhanced["operation_kind"] = operation_kind
        return enhanced

    raise SystemExit(
        f"{system}: missing synchronized RubbleDB cross-process trace; "
        "legacy duration fallback is forbidden for formal Experiment 05 plots"
    )

def cassandra_round_metadata(
    raw_root: Path,
    baseline: str,
    expected_rf: int,
    expected_threads: int | None = None,
    operation_kind: str = "random_write",
) -> tuple[dict[str, str], str]:
    candidates: list[tuple[Path, dict[str, str]]] = []
    direct = raw_root / "client" / "round.env"
    env_paths = [direct] if direct.exists() else sorted(raw_root.rglob("client/round.env"))
    for env_path in env_paths:
        metadata = read_kv_file(env_path)
        if not metadata:
            continue
        if (metadata.get("baseline", "").lower() or baseline) != baseline:
            continue
        if int(metadata.get("replication_factor", expected_rf)) != expected_rf:
            continue
        metadata_threads = metadata.get("threads")
        if expected_threads is not None:
            if metadata_threads != str(expected_threads):
                continue
        elif metadata_threads not in {"", None, "1"}:
            continue
        phases = [value.strip() for value in metadata.get("phases", "").split(",") if value.strip()]
        if operation_kind == "random_write":
            if phases and "load" not in phases:
                continue
        elif "run" not in phases:
            continue
        candidates.append((env_path, metadata))

    if not candidates:
        thread_label = expected_threads if expected_threads is not None else 1
        raise SystemExit(f"{baseline}: no RF={expected_rf} thread={thread_label} load round.env found under {raw_root}")
    round_names = {path.parent.parent.name for path, _ in candidates}
    if len(round_names) != 1:
        names = ", ".join(sorted(round_names))
        raise SystemExit(f"{baseline}: multiple candidate rounds under {raw_root}: {names}")
    env_path, metadata = candidates[0]
    return metadata, env_path.parent.parent.name


def path_belongs_to_round(path: Path, round_name: str) -> bool:
    return round_name in path.parts


def cassandra_round_files(raw_root: Path, round_name: str, pattern: str) -> list[Path]:
    if raw_root.name == round_name:
        return sorted(raw_root.rglob(pattern))
    return [
        path
        for path in sorted(raw_root.rglob(pattern))
        if path_belongs_to_round(path, round_name)
    ]


def read_cassandra_breakdown_rows(
    raw_root: Path,
    round_name: str,
    operation_kind: str | None = None,
) -> list[dict[str, object]]:
    patterns: list[str] = []
    if operation_kind is not None:
        patterns.append(f"breakdown_{operation_phase(operation_kind)}/*.tsv")
    patterns.append("breakdown/*.tsv")

    paths: list[Path] = []
    for pattern in patterns:
        candidate_paths = cassandra_round_files(raw_root, round_name, pattern)
        if candidate_paths:
            paths = candidate_paths
            break

    rows: list[dict[str, object]] = []
    for path in paths:
        with path.open(newline="") as handle:
            reader = csv.DictReader(handle, delimiter="\t")
            for row in reader:
                try:
                    row["op_id_i"] = int(str(row.get("op_id", "0") or "0"))
                    row["trace_id_i"] = int(str(row.get("trace_id", "0") or "0"))
                    row["duration_us"] = int(str(row.get("duration_ns", "0") or "0")) / 1000.0
                except ValueError:
                    continue
                for name in ["start_ns", "end_ns"]:
                    try:
                        row[name + "_i"] = int(str(row.get(name, "0") or "0"))
                    except ValueError:
                        row[name + "_i"] = 0
                rows.append(row)
    return rows


def cassandra_avg_insert_latency(raw_root: Path, round_name: str) -> float:
    candidates = cassandra_round_files(raw_root, round_name, "load.export.log")
    for path in candidates:
        if "client" not in path.parts:
            continue
        value = parse_ycsb_export_metric(path, "INSERT", "AverageLatency(us)")
        if value is not None:
            return value
    raise SystemExit(f"missing YCSB INSERT AverageLatency(us) for round={round_name} under {raw_root}")


def cassandra_avg_operation_latency(raw_root: Path, round_name: str, operation_kind: str) -> float:
    if operation_kind == "random_write":
        return cassandra_avg_insert_latency(raw_root, round_name)
    candidates = cassandra_round_files(raw_root, round_name, "run.export.log")
    for path in candidates:
        if "client" not in path.parts:
            continue
        value = parse_ycsb_export_metric(path, "READ", "AverageLatency(us)")
        if value is not None:
            return value
    raise SystemExit(f"missing YCSB READ AverageLatency(us) for round={round_name} under {raw_root}")


def first_event_row(
    rows: list[dict[str, object]], event: str, source: str | None = None, role: str | None = None
) -> dict[str, object] | None:
    for row in rows:
        if row.get("event") != event:
            continue
        if source is not None and row.get("source") != source:
            continue
        if role is not None and row.get("copy_role") != role and row.get("role") != role:
            continue
        return row
    return None


def row_extra_has_operation(row: dict[str, object], operation: str) -> bool:
    extra = str(row.get("extra") or "").upper()
    operation = operation.upper()
    return (
        f"CLIENT_OPERATION={operation}" in extra
        or f"OPERATION={operation}" in extra
        or f"REQUEST_TYPE={operation}" in extra
    )


def row_extra_fields(row: dict[str, object]) -> dict[str, str]:
    fields: dict[str, str] = {}
    for token in str(row.get("extra") or "").split():
        if "=" not in token:
            continue
        key, value = token.split("=", 1)
        fields[key.strip().lower()] = value.strip()
    return fields


def row_extra_value(row: dict[str, object], key: str, default: str = "") -> str:
    return row_extra_fields(row).get(key.lower(), default)


def row_extra_bool(row: dict[str, object], key: str, default: bool = False) -> bool:
    value = row_extra_value(row, key, "")
    if value == "":
        return default
    return value.lower() in {"1", "true", "yes", "on"}


def event_rows_for_role(
    rows: list[dict[str, object]], event: str, source: str | None, role: str
) -> list[dict[str, object]]:
    matches: list[dict[str, object]] = []
    for row in rows:
        if row.get("event") != event:
            continue
        if source is not None and row.get("source") != source:
            continue
        if cassandra_role_for_row(row) != role:
            continue
        matches.append(row)
    return matches


def first_event_row_for_role(
    rows: list[dict[str, object]], event: str, source: str | None, role: str
) -> dict[str, object] | None:
    matches = event_rows_for_role(rows, event, source, role)
    return matches[0] if matches else None


def cassandra_role_for_row(row: dict[str, object]) -> str:
    copy_role = str(row.get("copy_role") or "")
    role = str(row.get("role") or "")
    if copy_role in CASSANDRA_COPY_ORDER:
        return copy_role
    if role in CASSANDRA_COPY_ORDER:
        return role
    return ""


def cassandra_role_key(role: str, suffix: str) -> str:
    replica_index = CASSANDRA_COPY_ORDER[role]
    return f"replica{replica_index}_{suffix}"


def cassandra_segment(key: str, width: float) -> dict[str, object]:
    label, color = REPLICA_SEGMENT_STYLE[key]
    return make_segment(key, label, width, color)


def branch_display_total(branch: dict[str, object]) -> float:
    return float(
        branch.get(
            "display_branch_total_us",
            branch.get("branch_total_us", 0.0),
        )
        or 0.0
    )


def cassandra_engine_rows(
    trace_rows: list[dict[str, object]], copy_role: str
) -> list[dict[str, object]]:
    return [
        row
        for row in trace_rows
        if row.get("event") in {"replica_commitlog", "replica_memtable"}
        and cassandra_role_for_row(row) == copy_role
    ]


def cassandra_ptp_clock_sync(
    send_row: dict[str, object],
    receive_row: dict[str, object],
    reply_row: dict[str, object],
    branch_event: dict[str, object],
) -> tuple[float, float] | None:
    for row in (send_row, receive_row, reply_row, branch_event):
        domain = str(row.get("clock_domain") or "")
        if domain and not domain.startswith("ptp_realtime:"):
            raise SystemExit(
                "Cassandra-family cross-node RPC split requires synchronized "
                f"ptp_realtime clocks; found {domain}"
            )
    t0 = int(send_row.get("end_ns_i", 0))
    r1 = int(receive_row.get("start_ns_i", 0))
    r2 = int(reply_row.get("end_ns_i", 0))
    t3 = int(branch_event.get("end_ns_i", 0))
    if t0 <= 0 or r1 <= 0 or r2 <= 0 or t3 <= 0:
        return None
    if r2 < r1 or t3 < t0:
        return None
    return 0.0, 0.0


def cassandra_frontend_clock_sync(
    client_operation: dict[str, object],
    request_received: dict[str, object],
    response_ready: dict[str, object],
) -> dict[str, float] | None:
    for row in (client_operation, request_received, response_ready):
        domain = str(row.get("clock_domain") or "")
        if domain and not domain.startswith("ptp_realtime:"):
            raise SystemExit(
                "Cassandra-family frontend RPC split requires synchronized "
                f"ptp_realtime clocks; found {domain}"
            )
    t0 = int(client_operation.get("start_ns_i", 0))
    t3 = int(client_operation.get("end_ns_i", 0))
    r1 = int(request_received.get("start_ns_i", 0))
    r2 = int(response_ready.get("end_ns_i", 0))
    if t0 <= 0 or t3 <= 0 or r1 <= 0 or r2 <= 0:
        return None
    if t3 < t0 or r2 < r1:
        return None
    return {
        "offset_ns": 0.0,
        "request_rpc_us": max((r1 - t0) / 1000.0, 0.0),
        "response_rpc_us": max((t3 - r2) / 1000.0, 0.0),
        "error_bound_us": 0.0,
    }


def cassandra_client_operation_indexes(
    rows: list[dict[str, object]], operation: str
) -> tuple[dict[tuple[int, str, str], dict[str, object]], dict[tuple[str, int], dict[str, object]]]:
    by_op_key: dict[tuple[int, str, str], dict[str, object]] = {}
    by_send_ns: dict[tuple[str, int], dict[str, object]] = {}
    for row in rows:
        if row.get("source") != "ycsb_client":
            continue
        if row.get("event") != "client_operation":
            continue
        if not row_extra_has_operation(row, operation):
            continue
        op_id = int(row.get("op_id_i", 0))
        clock_domain = str(row.get("clock_domain") or "")
        key_token = str(row.get("key_token") or "")
        start_ns = int(row.get("start_ns_i", 0))
        if op_id > 0 and clock_domain and key_token:
            by_op_key[(op_id, clock_domain, key_token)] = row
        if clock_domain and start_ns > 0:
            by_send_ns[(clock_domain, start_ns)] = row
    return by_op_key, by_send_ns


def cassandra_frontend_sync_for_trace(
    client_by_op_key: dict[tuple[int, str, str], dict[str, object]],
    client_by_send_ns: dict[tuple[str, int], dict[str, object]],
    cql_request: dict[str, object] | None,
    cql_response: dict[str, object] | None,
) -> dict[str, float] | None:
    if cql_request is None or cql_response is None:
        return None
    extra = row_extra_fields(cql_request)
    clock_domain = extra.get("client_clock_domain", "")
    client_key = extra.get("client_key", "")
    op_id = int(cql_request.get("op_id_i", 0))
    client_operation = None
    if op_id > 0 and clock_domain and client_key:
        client_operation = client_by_op_key.get((op_id, clock_domain, client_key))
    if client_operation is None and clock_domain:
        try:
            client_send_ns = int(extra.get("client_send_ns", "0") or 0)
        except ValueError:
            client_send_ns = 0
        if client_send_ns > 0:
            client_operation = client_by_send_ns.get((clock_domain, client_send_ns))
    if client_operation is None:
        return None
    return cassandra_frontend_clock_sync(client_operation, cql_request, cql_response)


def cassandra_client_sample_latencies(
    rows: list[dict[str, object]], operation: str
) -> list[float]:
    operation = operation.upper()
    latencies: list[float] = []
    starts: dict[tuple[int, int], int] = {}
    for row in rows:
        if row.get("source") != "ycsb_client":
            continue
        if not row_extra_has_operation(row, operation):
            continue
        event = str(row.get("event") or "")
        op_id = int(row.get("op_id_i", 0))
        trace_id = int(row.get("trace_id_i", 0))
        key = (trace_id, op_id)
        if event == "client_operation":
            duration_us = float(row.get("duration_us", 0.0))
            if duration_us > 0.0:
                latencies.append(duration_us)
        elif event == "client_send" and op_id > 0:
            starts[key] = int(row.get("start_ns_i", 0))
        elif event == "client_return" and key in starts:
            end_ns = int(row.get("end_ns_i", 0))
            start_ns = starts[key]
            if end_ns >= start_ns > 0:
                latencies.append((end_ns - start_ns) / 1000.0)
    return latencies


def cassandra_read_data_kv_rows(trace_rows: list[dict[str, object]]) -> list[dict[str, object]]:
    candidates = [
        row
        for row in trace_rows
        if row.get("event") == "read_kv_engine"
        and not row_extra_bool(row, "digest", False)
        and int(row.get("start_ns_i", 0)) > 0
        and int(row.get("end_ns_i", 0)) >= int(row.get("start_ns_i", 0))
    ]
    role_rank = {"primary_copy": 0, "secondary_copy_1": 1, "secondary_copy_2": 2}
    return sorted(
        candidates,
        key=lambda row: (
            role_rank.get(cassandra_role_for_row(row), 99),
            int(row.get("start_ns_i", 0)),
        ),
    )


def cassandra_read_row_for_event_and_endpoint(
    trace_rows: list[dict[str, object]],
    event: str,
    endpoint: str,
    role: str = "",
    source: str | None = None,
    min_start_ns: int | None = None,
    max_start_ns: int | None = None,
    extra_contains: str = "",
) -> list[dict[str, object]]:
    matches = [
        row
        for row in trace_rows
        if row.get("event") == event
        and (not endpoint or str(row.get("endpoint") or "") == endpoint)
        and (not role or cassandra_role_for_row(row) == role)
        and (source is None or row.get("source") == source)
        and int(row.get("start_ns_i", 0)) > 0
        and (min_start_ns is None or int(row.get("start_ns_i", 0)) >= min_start_ns)
        and (max_start_ns is None or int(row.get("start_ns_i", 0)) <= max_start_ns)
        and (not extra_contains or extra_contains in str(row.get("extra") or ""))
    ]
    return sorted(matches, key=lambda row: int(row.get("start_ns_i", 0)))


def cassandra_read_kv_breakdown(
    trace_rows: list[dict[str, object]],
    cql_request: dict[str, object],
    cql_response: dict[str, object],
    frontend_sync: dict[str, float] | None,
) -> dict[str, float] | None:
    request_ns = int(cql_request.get("start_ns_i", 0))
    response_ns = int(cql_response.get("end_ns_i", 0))
    if request_ns <= 0 or response_ns < request_ns:
        return None

    frontend_request_rpc_us = frontend_sync["request_rpc_us"] if frontend_sync is not None else 0.0
    frontend_response_rpc_us = frontend_sync["response_rpc_us"] if frontend_sync is not None else 0.0
    frontend_sync_error_us = frontend_sync["error_bound_us"] if frontend_sync is not None else 0.0
    coordinator = str(cql_request.get("coordinator") or "")
    cql_span_us = max((response_ns - request_ns) / 1000.0, 0.0)
    candidates: list[dict[str, float]] = []

    for kv_row in cassandra_read_data_kv_rows(trace_rows):
        kv_start_ns = int(kv_row.get("start_ns_i", 0))
        kv_end_ns = int(kv_row.get("end_ns_i", 0))
        if kv_start_ns <= 0 or kv_end_ns < kv_start_ns:
            continue
        primary_kv_us = max((kv_end_ns - kv_start_ns) / 1000.0, 0.0)
        endpoint = str(kv_row.get("endpoint") or "")
        path = row_extra_value(kv_row, "path")
        if path != "remote":
            if kv_start_ns < request_ns or kv_end_ns > response_ns:
                continue
            request_rpc_us = frontend_request_rpc_us + max((kv_start_ns - request_ns) / 1000.0, 0.0)
            response_rpc_us = frontend_response_rpc_us + max((response_ns - kv_end_ns) / 1000.0, 0.0)
            measured_us = request_rpc_us + primary_kv_us + response_rpc_us
            candidates.append(
                {
                    "entry_us": request_rpc_us,
                    "primary_kv_us": primary_kv_us,
                    "ack_us": response_rpc_us,
                    "measured_us": measured_us,
                    "sync_error_us": frontend_sync_error_us,
                    "score_us": abs(measured_us - (cql_span_us + frontend_request_rpc_us + frontend_response_rpc_us)),
                }
            )
            continue

        role = cassandra_role_for_row(kv_row)
        send_rows = cassandra_read_row_for_event_and_endpoint(
            trace_rows,
            "read_remote_data_send",
            endpoint,
            role,
            "coordinator",
            request_ns,
            response_ns,
        )
        response_rows = cassandra_read_row_for_event_and_endpoint(
            trace_rows,
            "read_response_received",
            endpoint,
            role,
            "coordinator",
            request_ns,
            response_ns,
        )
        receive_rows = cassandra_read_row_for_event_and_endpoint(
            trace_rows,
            "read_remote_data_received",
            endpoint,
            role,
            "replica",
            extra_contains=f"from=/{coordinator}",
        )
        reply_rows = cassandra_read_row_for_event_and_endpoint(
            trace_rows,
            "read_remote_data_reply_send",
            endpoint,
            role,
            "replica",
            extra_contains=f"reply_to=/{coordinator}",
        )
        for send_row in send_rows:
            for response_row in response_rows:
                for receive_row in receive_rows:
                    receive_ns = int(receive_row.get("start_ns_i", 0))
                    if receive_ns > kv_start_ns:
                        continue
                    for reply_row in reply_rows:
                        reply_ns = int(reply_row.get("end_ns_i", 0))
                        if reply_ns < kv_end_ns or reply_ns < receive_ns:
                            continue
                        sync = cassandra_ptp_clock_sync(
                            send_row,
                            receive_row,
                            reply_row,
                            response_row,
                        )
                        if sync is None:
                            continue
                        offset_ns, remote_sync_error_us = sync
                        kv_start_ref_ns = kv_start_ns - offset_ns
                        kv_end_ref_ns = kv_end_ns - offset_ns
                        request_rpc_us = frontend_request_rpc_us + max(
                            (kv_start_ref_ns - request_ns) / 1000.0,
                            0.0,
                        )
                        response_rpc_us = frontend_response_rpc_us + max(
                            (response_ns - kv_end_ref_ns) / 1000.0,
                            0.0,
                        )
                        measured_us = request_rpc_us + primary_kv_us + response_rpc_us
                        if measured_us > cql_span_us + frontend_request_rpc_us + frontend_response_rpc_us + max(remote_sync_error_us * 4.0, 2000.0):
                            continue
                        candidates.append(
                            {
                                "entry_us": request_rpc_us,
                                "primary_kv_us": primary_kv_us,
                                "ack_us": response_rpc_us,
                                "measured_us": measured_us,
                                "sync_error_us": max(frontend_sync_error_us, remote_sync_error_us),
                                "score_us": remote_sync_error_us
                                + abs(
                                    measured_us
                                    - (
                                        cql_span_us
                                        + frontend_request_rpc_us
                                        + frontend_response_rpc_us
                                    )
                                ),
                            }
                        )

    if not candidates:
        return None
    best = min(candidates, key=lambda item: item["score_us"])
    return {
        "entry_us": best["entry_us"],
        "primary_kv_us": best["primary_kv_us"],
        "ack_us": best["ack_us"],
        "measured_us": best["measured_us"],
        "sync_error_us": best["sync_error_us"],
    }


def cassandra_branch_from_event(
    trace_rows: list[dict[str, object]],
    branch_event: dict[str, object],
    fanout_ns: int,
) -> dict[str, float | str] | None:
    copy_role = cassandra_role_for_row(branch_event)
    if not copy_role:
        return None
    branch_start_ns = int(branch_event.get("start_ns_i", 0))
    branch_end_ns = int(branch_event.get("end_ns_i", 0))
    if branch_start_ns <= 0 or branch_end_ns < branch_start_ns:
        return None

    engine_rows = cassandra_engine_rows(trace_rows, copy_role)
    raw_engine_us = sum(float(row.get("duration_us", 0.0)) for row in engine_rows)
    branch_duration_us = max((branch_end_ns - branch_start_ns) / 1000.0, 0.0)
    branch_total_us = max(branch_duration_us, raw_engine_us)
    offset_us = max((branch_start_ns - fanout_ns) / 1000.0, 0.0)
    branch: dict[str, float | str | bool] = {
        "copy_role": copy_role,
        "offset_us": offset_us,
        "branch_total_us": branch_total_us,
        "engine_us": raw_engine_us,
        "raw_engine_us": raw_engine_us,
        "rpc_control_us": max(branch_total_us - raw_engine_us, 0.0),
        "request_rpc_us": 0.0,
        "ack_rpc_us": 0.0,
        "display_branch_total_us": offset_us + branch_total_us,
        "sync_error_us": 0.0,
        "split_rpc": False,
        "end_from_entry_us": offset_us + branch_total_us,
        "branch_end_ns": float(branch_end_ns),
    }
    if branch_event.get("event") != "remote_branch":
        branch.update(
            {
                "engine_us": offset_us + branch_total_us,
                "rpc_control_us": 0.0,
            }
        )
        return branch
    if not engine_rows:
        return branch

    send_row = first_event_row_for_role(trace_rows, "remote_send", "coordinator", copy_role)
    receive_row = first_event_row_for_role(trace_rows, "remote_mutation_received", "replica", copy_role)
    reply_row = first_event_row_for_role(trace_rows, "remote_reply_send", "replica", copy_role)
    if send_row is None or receive_row is None or reply_row is None:
        return branch

    engine_start_ns = min(int(row.get("start_ns_i", 0)) for row in engine_rows)
    engine_end_ns = max(int(row.get("end_ns_i", 0)) for row in engine_rows)
    sync = cassandra_ptp_clock_sync(send_row, receive_row, reply_row, branch_event)
    reply_start_ns = int(reply_row.get("start_ns_i", 0))
    if engine_start_ns <= 0 or engine_end_ns < engine_start_ns or reply_start_ns <= 0 or sync is None:
        return branch

    offset_ns, sync_error_us = sync
    receive_ref_ns = int(receive_row.get("start_ns_i", 0)) - offset_ns
    reply_start_ref_ns = reply_start_ns - offset_ns
    request_rpc_us = max((receive_ref_ns - fanout_ns) / 1000.0, 0.0)
    kv_path_us = max((reply_start_ref_ns - receive_ref_ns) / 1000.0, raw_engine_us)
    ack_rpc_us = max((branch_end_ns - reply_start_ref_ns) / 1000.0, 0.0)
    split_total_us = request_rpc_us + kv_path_us + ack_rpc_us
    branch.update(
        {
            "request_rpc_us": request_rpc_us,
            "ack_rpc_us": ack_rpc_us,
            "rpc_control_us": request_rpc_us + ack_rpc_us,
            "branch_total_us": max(split_total_us, kv_path_us),
            "engine_us": kv_path_us,
            "display_branch_total_us": max(split_total_us, kv_path_us),
            "sync_error_us": sync_error_us,
            "split_rpc": True,
            "end_from_entry_us": max(split_total_us, kv_path_us),
        }
    )
    return branch


def aggregate_cassandra_family_read(
    system: str,
    raw_root: Path,
    expected_rf: int,
    expected_threads: int | None = None,
) -> dict[str, object]:
    baseline = system.lower()
    metadata, round_name = cassandra_round_metadata(
        raw_root,
        baseline,
        expected_rf,
        expected_threads,
        "random_read",
    )
    rf_value = int(metadata.get("replication_factor", expected_rf))
    rows = read_cassandra_breakdown_rows(raw_root, round_name, "random_read")
    if not rows:
        raise SystemExit(f"{system}: no Cassandra-family breakdown rows found for round={round_name}")
    client_sample_latencies = cassandra_client_sample_latencies(rows, "READ")
    client_by_op_key, client_by_send_ns = cassandra_client_operation_indexes(rows, "READ")

    read_group_keys: set[tuple[str, int, int, str]] = set()
    for row in rows:
        trace_id = int(row.get("trace_id_i", 0))
        op_id = int(row.get("op_id_i", 0))
        if trace_id <= 0:
            continue
        if row.get("event") != "cql_request_received" or not row_extra_has_operation(row, "READ"):
            continue
        coordinator = str(row.get("coordinator") or "")
        key_token = str(row.get("key_token") or "")
        if coordinator and op_id > 0 and key_token:
            read_group_keys.add((coordinator, trace_id, op_id, key_token))

    by_trace: dict[tuple[str, int, int, str], list[dict[str, object]]] = defaultdict(list)
    for row in rows:
        trace_id = int(row.get("trace_id_i", 0))
        op_id = int(row.get("op_id_i", 0))
        if trace_id <= 0:
            continue
        coordinator = str(row.get("coordinator") or "")
        key_token = str(row.get("key_token") or "")
        trace_key = (coordinator, trace_id, op_id, key_token)
        if trace_key in read_group_keys:
            by_trace[trace_key].append(row)

    complete: list[dict[str, float]] = []
    for _trace_key, trace_rows in by_trace.items():
        cql_request = first_event_row(trace_rows, "cql_request_received", "coordinator")
        cql_response = first_event_row(trace_rows, "cql_response_ready", "coordinator")
        if cql_request is None or cql_response is None:
            continue
        request_ns = int(cql_request.get("start_ns_i", 0))
        response_ns = int(cql_response.get("end_ns_i", 0))
        if request_ns <= 0 or response_ns < request_ns:
            continue
        frontend_sync = cassandra_frontend_sync_for_trace(
            client_by_op_key,
            client_by_send_ns,
            cql_request,
            cql_response,
        )

        request_rpc_us = 0.0
        response_rpc_us = 0.0
        sync_error_us = 0.0
        sampled_e2e_us = 0.0
        kv_breakdown = cassandra_read_kv_breakdown(trace_rows, cql_request, cql_response, frontend_sync)
        if kv_breakdown is None:
            raise SystemExit(
                f"{system}: missing precise read_kv_engine breakdown for READ trace; "
                "CQL-span fallback is forbidden for formal Experiment 05 data"
            )
        request_rpc_us = kv_breakdown["entry_us"]
        primary_kv_us = kv_breakdown["primary_kv_us"]
        response_rpc_us = kv_breakdown["ack_us"]
        sync_error_us = max(sync_error_us, kv_breakdown["sync_error_us"])
        measured_us = kv_breakdown["measured_us"]
        breakdown_method = "cassandra_family_read_kv_engine_trace"
        complete.append(
            {
                "entry_us": request_rpc_us,
                "primary_kv_us": primary_kv_us,
                "ack_us": response_rpc_us,
                "measured_us": measured_us,
                "sampled_e2e_us": sampled_e2e_us,
                "sync_error_us": sync_error_us,
                "breakdown_method": breakdown_method,
            }
        )

    if not complete:
        raise SystemExit(f"{system}: no complete Cassandra-family READ breakdown operations found")

    entry_avg = average([item["entry_us"] for item in complete])
    primary_kv_avg = average([item["primary_kv_us"] for item in complete])
    ack_avg = average([item["ack_us"] for item in complete])
    measured_total = entry_avg + primary_kv_avg + ack_avg
    avg_e2e = (
        average(client_sample_latencies)
        if client_sample_latencies
        else cassandra_avg_operation_latency(raw_root, round_name, "random_read")
    )
    segments = [
        cassandra_segment("entry_rpc_control", entry_avg),
        cassandra_segment("replica1_engine", primary_kv_avg),
        cassandra_segment("ack_rpc_control", ack_avg),
    ]
    segments = [segment for segment in segments if float(segment["width"]) > 0]
    op_errors = [avg_e2e - measured_total]
    return {
        "system": system,
        "operation_kind": "random_read",
        "rf": rf_value,
        "threads": int(metadata.get("threads") or expected_threads or 1),
        "complete_ops": len(complete),
        "avg_e2e": avg_e2e,
        "measured_total": measured_total,
        "plot_visible_total": sum(float(segment["width"]) for segment in segments),
        "segments": segments,
        "branches": [],
        "fanout_us": None,
        "fanout_style": "stack",
        "metadata": metadata,
        "breakdown_method": "cassandra_family_read_kv_engine_trace",
        "sync_max_error_us": max((item["sync_error_us"] for item in complete), default=0.0),
        "sync_domains": "coordinator_clock_domain",
        "timing_error_signed_us": avg_e2e - measured_total,
        "timing_error_op_avg_us": average(op_errors),
        "plot_geometry_residual_us": 0.0,
        "round_name": round_name,
    }


def aggregate_cassandra_family(
    system: str,
    raw_root: Path,
    expected_rf: int,
    expected_threads: int | None = None,
    operation_kind: str = "random_write",
) -> dict[str, object]:
    if operation_kind == "random_read":
        return aggregate_cassandra_family_read(system, raw_root, expected_rf, expected_threads)
    baseline = system.lower()
    metadata, round_name = cassandra_round_metadata(
        raw_root,
        baseline,
        expected_rf,
        expected_threads,
        operation_kind,
    )
    rf_value = int(metadata.get("replication_factor", expected_rf))
    rows = read_cassandra_breakdown_rows(raw_root, round_name, operation_kind)
    if not rows:
        raise SystemExit(f"{system}: no Cassandra-family breakdown rows found for round={round_name}")

    client_operation_name = "READ" if operation_kind == "random_read" else "INSERT"
    client_sample_latencies = cassandra_client_sample_latencies(rows, client_operation_name)
    client_by_op_key, client_by_send_ns = cassandra_client_operation_indexes(
        rows,
        client_operation_name,
    )
    avg_e2e = (
        average(client_sample_latencies)
        if client_sample_latencies
        else cassandra_avg_operation_latency(raw_root, round_name, operation_kind)
    )
    by_trace: dict[tuple[str, int, int, str], list[dict[str, object]]] = defaultdict(list)
    for row in rows:
        trace_id = int(row.get("trace_id_i", 0))
        op_id = int(row.get("op_id_i", 0))
        coordinator = str(row.get("coordinator") or "")
        key_token = str(row.get("key_token") or "")
        if trace_id > 0 and op_id > 0 and coordinator and key_token:
            by_trace[(coordinator, trace_id, op_id, key_token)].append(row)

    complete: list[dict[str, object]] = []
    expected_roles = [
        "primary_copy",
        "secondary_copy_1",
        "secondary_copy_2",
    ][:expected_rf]

    for _trace_key, trace_rows in by_trace.items():
        create = first_event_row(trace_rows, "coordinator_trace_create", "coordinator")
        fanout = first_event_row(trace_rows, "coordinator_fanout_start", "coordinator")
        handler = first_event_row(trace_rows, "handler_complete", "coordinator")
        cql_request = first_event_row(trace_rows, "cql_request_received", "coordinator")
        cql_response = first_event_row(trace_rows, "cql_response_ready", "coordinator")
        if create is None or fanout is None or handler is None:
            continue
        if str(create.get("keyspace") or "") != "ycsb":
            continue
        if str(create.get("consistency") or "") != "ALL":
            continue
        create_ns = int(create.get("start_ns_i", 0))
        fanout_ns = int(fanout.get("start_ns_i", 0))
        handler_ns = int(handler.get("end_ns_i", 0))
        if create_ns <= 0 or fanout_ns <= 0 or handler_ns <= 0:
            continue

        local_event = first_event_row(trace_rows, "local_branch", "coordinator")
        remote_events = [
            row
            for row in trace_rows
            if row.get("event") == "remote_branch" and row.get("source") == "coordinator"
        ]
        remote_events = sorted(remote_events, key=lambda row: int(row.get("start_ns_i", 0)))
        if local_event is None or len(remote_events) < expected_rf - 1:
            continue

        primary = cassandra_branch_from_event(trace_rows, local_event, fanout_ns)
        secondary_items = [
            cassandra_branch_from_event(trace_rows, event, fanout_ns)
            for event in remote_events[: expected_rf - 1]
        ]
        if primary is None or any(item is None for item in secondary_items):
            continue
        ranked_secondary_items = sorted(
            (item for item in secondary_items if item is not None),
            key=branch_display_total,
        )

        display_branches: dict[str, dict[str, float | str]] = {
            "primary": primary,
        }
        for index, item in enumerate(ranked_secondary_items, start=1):
            display_branches[f"secondary_{index}"] = item

        branch_end_ns = max(float(item["branch_end_ns"]) for item in display_branches.values())
        for branch in display_branches.values():
            branch_total_us = float(branch["branch_total_us"])
            branch["offset_us"] = 0.0
            if not branch.get("split_rpc"):
                branch["engine_us"] = float(branch.get("raw_engine_us", branch["engine_us"]))
                branch["rpc_control_us"] = max(branch_total_us - float(branch["engine_us"]), 0.0)
                branch["display_branch_total_us"] = branch_total_us
                branch["end_from_entry_us"] = branch_total_us

        frontend_sync = cassandra_frontend_sync_for_trace(
            client_by_op_key,
            client_by_send_ns,
            cql_request,
            cql_response,
        )
        request_rpc_us = frontend_sync["request_rpc_us"] if frontend_sync is not None else 0.0
        response_rpc_us = frontend_sync["response_rpc_us"] if frontend_sync is not None else 0.0
        frontend_sync_error_us = frontend_sync["error_bound_us"] if frontend_sync is not None else 0.0
        sampled_e2e_us = 0.0
        cql_request_ns = int(cql_request.get("start_ns_i", create_ns)) if cql_request is not None else create_ns
        cql_response_ns = int(cql_response.get("end_ns_i", handler_ns)) if cql_response is not None else handler_ns
        cql_span_us = max((cql_response_ns - cql_request_ns) / 1000.0, 0.0)
        entry_us = request_rpc_us + max((fanout_ns - cql_request_ns) / 1000.0, 0.0)

        secondary_heights = [
            float(display_branches[f"secondary_{index}"].get("display_branch_total_us", 0.0))
            for index in range(1, expected_rf)
        ]
        if cql_span_us > 0.0:
            for branch in display_branches.values():
                engine_us = float(branch.get("engine_us", 0.0))
                branch_total_us = float(
                    branch.get("display_branch_total_us", branch.get("branch_total_us", 0.0))
                )
                capped_total_us = max(min(branch_total_us, cql_span_us), engine_us)
                if capped_total_us < branch_total_us:
                    branch["branch_total_us"] = capped_total_us
                    branch["display_branch_total_us"] = capped_total_us
                    if not branch.get("split_rpc"):
                        branch["rpc_control_us"] = max(capped_total_us - engine_us, 0.0)
        secondary_heights = [
            float(display_branches[f"secondary_{index}"].get("display_branch_total_us", 0.0))
            for index in range(1, expected_rf)
        ]
        branch_heights = [
            float(primary.get("display_branch_total_us", primary["branch_total_us"]))
        ] + secondary_heights
        critical_index = max(range(len(branch_heights)), key=lambda index: branch_heights[index])
        critical_branch_end_ns = max(
            float(item["branch_end_ns"]) for item in display_branches.values()
        )
        ack_us = max((cql_response_ns - critical_branch_end_ns) / 1000.0, 0.0) + response_rpc_us
        measured_us = entry_us + branch_heights[critical_index] + ack_us
        complete.append(
            {
                "entry_us": entry_us,
                "branches": display_branches,
                "branch_heights": branch_heights,
                "critical_role": ["primary", "secondary_1", "secondary_2"][critical_index],
                "ack_us": ack_us,
                "measured_us": measured_us,
                "frontend_sync_error_us": frontend_sync_error_us,
                "has_frontend_trace": frontend_sync is not None,
                "sampled_e2e_us": sampled_e2e_us,
            }
        )

    if not complete:
        raise SystemExit(f"{system}: no complete Cassandra-family breakdown operations found")

    entry_avg = average([float(item["entry_us"]) for item in complete])
    ack_avg = average([float(item["ack_us"]) for item in complete])
    avg_segments = [
        cassandra_segment("entry_rpc_control", entry_avg),
        cassandra_segment("ack_rpc_control", ack_avg),
    ]
    avg_segments = [segment for segment in avg_segments if float(segment["width"]) > 0]

    display_roles = ["primary"] + (
        [f"secondary_{index}" for index in range(1, expected_rf)]
        if operation_kind == "random_write"
        else []
    )
    role_key_map = {
        "primary": ("replica1_engine",),
        "secondary_1": (
            "replica2_request_rpc_control",
            "replica2_engine",
            "replica2_ack_rpc_control",
        ),
        "secondary_2": (
            "replica3_request_rpc_control",
            "replica3_engine",
            "replica3_ack_rpc_control",
        ),
    }
    role_label_map = {
        "primary": "PN",
        "secondary_1": "SN 1",
        "secondary_2": "SN 2",
    }
    role_avgs: dict[str, dict[str, float]] = {}
    for role in display_roles:
        role_avgs[role] = {
            "offset_us": average([float(item["branches"][role]["offset_us"]) for item in complete]),
            "branch_total_us": average([float(item["branches"][role].get("display_branch_total_us", item["branches"][role]["branch_total_us"])) for item in complete]),
            "engine_us": average([float(item["branches"][role]["engine_us"]) for item in complete]),
            "rpc_control_us": average([float(item["branches"][role]["rpc_control_us"]) for item in complete]),
            "request_rpc_us": average([float(item["branches"][role].get("request_rpc_us", 0.0)) for item in complete]),
            "ack_rpc_us": average([float(item["branches"][role].get("ack_rpc_us", 0.0)) for item in complete]),
            "sync_error_us": average([float(item["branches"][role].get("sync_error_us", 0.0)) for item in complete]),
            "split_fraction": average([1.0 if item["branches"][role].get("split_rpc") else 0.0 for item in complete]),
        }

    incomplete_split_roles = [
        role
        for role in display_roles
        if role != "primary" and role_avgs[role]["split_fraction"] < 0.999
    ]
    if incomplete_split_roles:
        details = ", ".join(
            f"{role} split_fraction={role_avgs[role]['split_fraction']:.6f}"
            for role in incomplete_split_roles
        )
        raise SystemExit(
            f"{system}: Cassandra-family secondary RPC split is incomplete ({details}); "
            "collapsed RPC RTT fallback is forbidden for formal latency-breakdown data"
        )

    branch_groups: list[dict[str, object]] = []
    for role in display_roles:
        if role == "primary":
            (engine_key,) = role_key_map[role]
            segments = [
                cassandra_segment(engine_key, role_avgs[role]["engine_us"]),
            ]
            segments = [segment for segment in segments if float(segment["width"]) > 0]
            branch_total = role_avgs[role]["engine_us"]
            offset_us = 0.0
        else:
            request_key, engine_key, ack_key = role_key_map[role]
            segments = [
                cassandra_segment(request_key, role_avgs[role]["request_rpc_us"]),
                cassandra_segment(engine_key, role_avgs[role]["engine_us"]),
                cassandra_segment(ack_key, role_avgs[role]["ack_rpc_us"]),
            ]
            branch_total = (
                role_avgs[role]["request_rpc_us"]
                + role_avgs[role]["engine_us"]
                + role_avgs[role]["ack_rpc_us"]
            )
            offset_us = 0.0
        branch_groups.append(
            {
                "role": role,
                "label": role_label_map[role],
                "offset_us": offset_us,
                "branch_total_us": branch_total,
                "segments": segments,
            }
        )

    fanout_height = max(float(branch["branch_total_us"]) for branch in branch_groups)
    plot_visible_total = entry_avg + fanout_height + ack_avg
    split_fraction = average(
        [
            1.0 if item["branches"][role].get("split_rpc") else 0.0
            for item in complete
            for role in display_roles
            if role != "primary"
        ]
    )
    sync_max_error_us = max(
        (role_avgs[role]["sync_error_us"] for role in display_roles if role != "primary"),
        default=0.0,
    )
    frontend_sync_max_error_us = max(
        (float(item.get("frontend_sync_error_us", 0.0)) for item in complete),
        default=0.0,
    )
    frontend_trace_fraction = average(
        [1.0 if item.get("has_frontend_trace") else 0.0 for item in complete]
    )
    measured_total = average([float(item["measured_us"]) for item in complete])
    op_errors = [avg_e2e - measured_total]
    critical_counts = {
        role: sum(1 for item in complete if item["critical_role"] == role)
        for role in display_roles
    }
    sync_domains = "ptp_realtime_mutation"
    if frontend_trace_fraction >= 0.999:
        sync_domains = ",".join(value for value in [sync_domains, "ptp_realtime_cql"] if value)
    timing_error_signed_us = avg_e2e - measured_total
    validate_cassandra_latency_closure(system, avg_e2e, measured_total)
    return {
        "system": system,
        "operation_kind": operation_kind,
        "rf": rf_value,
        "threads": int(metadata.get("threads") or expected_threads or 1),
        "complete_ops": len(complete),
        "avg_e2e": avg_e2e,
        "measured_total": measured_total,
        "plot_visible_total": plot_visible_total,
        "segments": avg_segments,
        "branches": branch_groups,
        "fanout_us": fanout_height,
        "fanout_style": "split",
        "metadata": metadata,
        "breakdown_method": "cassandra_family_trace_split",
        "sync_max_error_us": max(sync_max_error_us if split_fraction >= 0.999 else 0.0, frontend_sync_max_error_us if frontend_trace_fraction >= 0.999 else 0.0),
        "sync_domains": sync_domains,
        "timing_error_signed_us": timing_error_signed_us,
        "timing_error_op_avg_us": average(op_errors),
        "plot_geometry_residual_us": measured_total - plot_visible_total,
        "critical_role": max(display_roles, key=lambda role: critical_counts[role]),
        "critical_counts": ",".join(
            f"{role}:{critical_counts[role]}" for role in display_roles
        ),
        "round_name": round_name,
    }


def brpc_first_event(
    rows: list[dict[str, object]],
    event: str,
    role: str | None = None,
    source: str | None = None,
) -> dict[str, object] | None:
    for row in rows:
        if row.get("event") != event:
            continue
        if role is not None and row.get("role") != role:
            continue
        if source is not None and row.get("source") != source:
            continue
        return row
    return None


def brpc_event_duration(
    rows: list[dict[str, object]],
    event: str,
    role: str | None = None,
    source: str | None = None,
) -> float:
    row = brpc_first_event(rows, event, role, source)
    return float(row.get("duration_us", 0.0)) if row is not None else 0.0


def brpc_primary_rtt_us(rows: list[dict[str, object]], role: str) -> float:
    send = brpc_first_event(rows, "primary_secondary_send", role, "brpc_rocksdb")
    if send is None:
        send = brpc_first_event(rows, "primary_fanout_start", "primary", "brpc_rocksdb")
    reply = brpc_first_event(rows, "primary_secondary_reply", role, "brpc_rocksdb")
    if send is None or reply is None:
        return 0.0
    start_ns = int(send.get("start_ns_i", 0))
    end_ns = int(reply.get("start_ns_i", 0))
    if start_ns <= 0 or end_ns < start_ns:
        return 0.0
    return (end_ns - start_ns) / 1000.0


def brpc_round_name(expected_threads: int | None) -> str | None:
    if expected_threads is None:
        return None
    return f"brpc_rocksdb_threads-{expected_threads}"


def brpc_system_key(system: str) -> str:
    key = system.strip().lower()
    if "ext4" in key:
        return "brpc_rocksdb_ext4_rep_bdev_rdma"
    if "blobfs" in key:
        return "brpc_rocksdb_blobfs_rep_bdev_rdma"
    if "rpc-rep" in key or "rpc_rep" in key or key in {
        "brpc_rocksdb_rdma",
        "brpc+rocksdb",
        "kvs with rpc over rdma",
    }:
        return "brpc_rocksdb_rdma"
    return key


def brpc_storage_replicated_system(system: str) -> bool:
    return brpc_system_key(system) in {
        "brpc_rocksdb_ext4_rep_bdev_rdma",
        "brpc_rocksdb_blobfs_rep_bdev_rdma",
    }


def brpc_round_metadata(
    raw_root: Path,
    system: str,
    expected_rf: int,
    expected_threads: int | None,
    operation_kind: str = "random_write",
) -> tuple[Path, dict[str, str]]:
    target_system = brpc_system_key(system)
    target_phase = operation_phase(operation_kind)
    candidates: list[tuple[Path, dict[str, str]]] = []
    for env_path in sorted(raw_root.rglob("client_*/round.env")):
        metadata = read_kv_file(env_path)
        if not metadata:
            continue
        phase = metadata.get("phase", "")
        if target_phase == "load":
            if phase not in {"", "load"}:
                continue
        elif not phase.startswith("run"):
            continue
        if int(metadata.get("replication_factor", expected_rf)) != expected_rf:
            continue
        if expected_threads is not None and metadata.get("threads") != str(expected_threads):
            continue
        system_value = metadata.get("system", "").lower()
        if system_value != target_system:
            continue
        candidates.append((env_path.parent, metadata))
    if not candidates and raw_root.name.startswith(target_system):
        phase_dirs = ["client_load"] if target_phase == "load" else ["client_run_random_read", "client_run"]
        for phase_dir in phase_dirs:
            metadata = read_kv_file(raw_root / phase_dir / "round.env")
            if not metadata:
                continue
            phase = metadata.get("phase", "")
            if target_phase == "load" and phase not in {"", "load"}:
                continue
            if target_phase == "run" and not phase.startswith("run"):
                continue
            if int(metadata.get("replication_factor", expected_rf)) == expected_rf:
                if expected_threads is None or metadata.get("threads") == str(expected_threads):
                    candidates.append((raw_root / phase_dir, metadata))
            break
    if len(candidates) != 1:
        label = f"{target_system} RF={expected_rf} thread={expected_threads or 1}"
        if not candidates:
            raise SystemExit(f"{label}: no bRPC/RocksDB client_load/round.env found under {raw_root}")
        names = ", ".join(path.as_posix() for path, _ in candidates)
        raise SystemExit(f"{label}: multiple candidate rounds under {raw_root}: {names}")
    return candidates[0]


def row_has_path_component(row: dict[str, object], component: str) -> bool:
    path_text = str(row.get("__path", "")).replace("\\", "/")
    return f"/{component}/" in f"/{path_text}/"


def aggregate_brpc_rocksdb(
    system: str,
    raw_root: Path,
    expected_rf: int,
    expected_threads: int | None = None,
    operation_kind: str = "random_write",
) -> dict[str, object]:
    selected_root, metadata = brpc_round_metadata(
        raw_root, system, expected_rf, expected_threads, operation_kind
    )
    round_name = selected_root.name
    rows = read_breakdown_rows(selected_root)
    if not rows:
        raise SystemExit(f"{system}: no bRPC+RocksDB breakdown rows found for round={round_name} under {raw_root}")

    by_op: dict[int, list[dict[str, object]]] = defaultdict(list)
    for row in rows:
        op_id = int(row.get("op_id_i", 0))
        if op_id > 0:
            by_op[op_id].append(row)

    complete: list[dict[str, object]] = []
    for _op_id, op_rows in sorted(by_op.items()):
        client_send = brpc_first_event(op_rows, "client_send", "client", "ycsb_client")
        client_return = brpc_first_event(op_rows, "client_return", "client", "ycsb_client")
        client_op = brpc_first_event(op_rows, "client_operation", "client", "ycsb_client")
        primary_kv = brpc_first_event(op_rows, "primary_kv_path", "primary", "brpc_rocksdb")
        primary_response = brpc_first_event(op_rows, "primary_response_ready", "primary", "brpc_rocksdb")
        if client_send is None or client_return is None or client_op is None or primary_kv is None:
            continue

        avg_e2e = float(client_op.get("duration_us", 0.0))
        client_send_ns = ptp_ns(client_send, "end_ns", f"{system}: client_send")
        client_return_ns = ptp_ns(client_return, "end_ns", f"{system}: client_return")
        primary_kv_start_ns = ptp_ns(primary_kv, "start_ns", f"{system}: primary_kv_path")
        primary_kv_end_ns = ptp_ns(primary_kv, "end_ns", f"{system}: primary_kv_path")
        primary_engine = positive_delta_us(primary_kv_end_ns, primary_kv_start_ns)
        if primary_engine <= 0.0:
            continue

        write_fanout = operation_kind == "random_write" and expected_rf > 1
        fanout_row = brpc_first_event(op_rows, "primary_fanout_start", "primary", "brpc_rocksdb")
        if write_fanout:
            if fanout_row is None or primary_response is None:
                continue
            fanout_start_ns = ptp_ns(fanout_row, "end_ns", f"{system}: primary_fanout_start")
            entry_us = positive_delta_us(fanout_start_ns, client_send_ns)
        else:
            fanout_start_ns = primary_kv_start_ns
            entry_us = positive_delta_us(primary_kv_start_ns, client_send_ns)

        branch_values: dict[str, dict[str, float]] = {
            "primary": {
                "offset_us": positive_delta_us(primary_kv_start_ns, fanout_start_ns),
                "request_rpc_us": 0.0,
                "engine_us": primary_engine,
                "ack_rpc_us": 0.0,
                "branch_total_us": positive_delta_us(primary_kv_end_ns, fanout_start_ns),
            }
        }

        if write_fanout:
            for index in range(1, expected_rf):
                role = f"secondary_{index}"
                send = brpc_first_event(op_rows, "primary_secondary_send", role, "brpc_rocksdb")
                engine_row = brpc_first_event(op_rows, "secondary_kv_path", role, "brpc_rocksdb")
                reply = brpc_first_event(op_rows, "primary_secondary_reply", role, "brpc_rocksdb")
                if send is None or engine_row is None or reply is None:
                    continue
                send_ns = ptp_ns(send, "end_ns", f"{system}: {role} primary_secondary_send")
                engine_start_ns = ptp_ns(engine_row, "start_ns", f"{system}: {role} secondary_kv_path")
                engine_end_ns = ptp_ns(engine_row, "end_ns", f"{system}: {role} secondary_kv_path")
                reply_ns = ptp_ns(reply, "end_ns", f"{system}: {role} primary_secondary_reply")
                engine = positive_delta_us(engine_end_ns, engine_start_ns)
                if engine <= 0.0:
                    continue
                request_rpc_us = positive_delta_us(engine_start_ns, send_ns)
                ack_rpc_us = positive_delta_us(reply_ns, engine_end_ns)
                offset_us = positive_delta_us(send_ns, fanout_start_ns)
                branch_values[role] = {
                    "offset_us": offset_us,
                    "request_rpc_us": request_rpc_us,
                    "engine_us": engine,
                    "ack_rpc_us": ack_rpc_us,
                    "branch_total_us": positive_delta_us(reply_ns, fanout_start_ns),
                }

        display_roles = ["primary"] + (
            [f"secondary_{index}" for index in range(1, expected_rf)]
            if operation_kind == "random_write"
            else []
        )
        if any(role not in branch_values for role in display_roles):
            continue
        ranked_secondaries = sorted(
            (branch_values[role] for role in display_roles if role != "primary"),
            key=branch_display_total,
        )
        branch_values = {"primary": branch_values["primary"]}
        for index, branch in enumerate(ranked_secondaries, start=1):
            branch_values[f"secondary_{index}"] = branch
        fanout_us = max(branch_values[role]["branch_total_us"] for role in display_roles)
        fanout_end_ns = fanout_start_ns + int(round(fanout_us * 1000.0))
        if primary_response is not None:
            ptp_ns(primary_response, "end_ns", f"{system}: primary_response_ready")
        ack_start_ns = fanout_end_ns
        ack_us = positive_delta_us(client_return_ns, ack_start_ns)
        measured_us = entry_us + fanout_us + ack_us
        complete.append(
            {
                "avg_e2e": avg_e2e,
                "entry_us": entry_us,
                "ack_us": ack_us,
                "branches": branch_values,
                "measured_us": measured_us,
                "critical_role": max(display_roles, key=lambda role: branch_values[role]["branch_total_us"]),
            }
        )

    if not complete:
        raise SystemExit(f"{system}: no complete bRPC+RocksDB breakdown operations found")

    entry_avg = average([float(item["entry_us"]) for item in complete])
    ack_avg = average([float(item["ack_us"]) for item in complete])
    avg_e2e = average([float(item["avg_e2e"]) for item in complete])
    avg_segments = [
        cassandra_segment("entry_rpc_control", entry_avg),
        cassandra_segment("ack_rpc_control", ack_avg),
    ]
    avg_segments = [segment for segment in avg_segments if float(segment["width"]) > 0]

    display_roles = ["primary"] + (
        [f"secondary_{index}" for index in range(1, expected_rf)]
        if operation_kind == "random_write"
        else []
    )
    role_label_map = {
        "primary": "PN",
        "secondary_1": "SN 1",
        "secondary_2": "SN 2",
    }
    role_key_map = {
        "primary": ("replica1_engine",),
        "secondary_1": (
            "replica2_request_rpc_control",
            "replica2_engine",
            "replica2_ack_rpc_control",
        ),
        "secondary_2": (
            "replica3_request_rpc_control",
            "replica3_engine",
            "replica3_ack_rpc_control",
        ),
    }
    branch_groups: list[dict[str, object]] = []
    for role in display_roles:
        if role == "primary":
            (engine_key,) = role_key_map[role]
            offset_us = average([float(item["branches"][role].get("offset_us", 0.0)) for item in complete])
            engine_us = average([float(item["branches"][role]["engine_us"]) for item in complete])
            segments = [cassandra_segment(engine_key, engine_us)]
            branch_total = offset_us + engine_us
        else:
            request_key, engine_key, ack_key = role_key_map[role]
            offset_us = average([float(item["branches"][role].get("offset_us", 0.0)) for item in complete])
            request_us = average([float(item["branches"][role]["request_rpc_us"]) for item in complete])
            engine_us = average([float(item["branches"][role]["engine_us"]) for item in complete])
            ack_rpc_us = average([float(item["branches"][role]["ack_rpc_us"]) for item in complete])
            segments = [
                cassandra_segment(request_key, request_us),
                cassandra_segment(engine_key, engine_us),
                cassandra_segment(ack_key, ack_rpc_us),
            ]
            branch_total = offset_us + request_us + engine_us + ack_rpc_us
        branch_groups.append(
            {
                "role": role,
                "label": role_label_map.get(role, role),
                "offset_us": offset_us,
                "branch_total_us": branch_total,
                "segments": [segment for segment in segments if float(segment["width"]) > 0],
            }
        )

    fanout_height = max(float(branch["branch_total_us"]) for branch in branch_groups)
    plot_visible_total = entry_avg + fanout_height + ack_avg
    measured_total = average([float(item["measured_us"]) for item in complete])
    critical_counts = {
        role: sum(1 for item in complete if item["critical_role"] == role)
        for role in display_roles
    }
    op_errors = [
        float(item["avg_e2e"]) - float(item["measured_us"])
        for item in complete
    ]
    return {
        "system": system,
        "operation_kind": operation_kind,
        "rf": expected_rf,
        "threads": expected_threads or 1,
        "complete_ops": len(complete),
        "avg_e2e": avg_e2e,
        "measured_total": measured_total,
        "plot_visible_total": plot_visible_total,
        "segments": avg_segments,
        "branches": branch_groups,
        "fanout_us": fanout_height,
        "fanout_style": "split",
        "metadata": {},
        "breakdown_method": "brpc_rocksdb_ptp_boundary_sampled",
        "sync_max_error_us": 0.0,
        "sync_domains": "ptp_realtime",
        "timing_error_signed_us": avg_e2e - measured_total,
        "timing_error_op_avg_us": average(op_errors),
        "plot_geometry_residual_us": measured_total - plot_visible_total,
        "critical_role": max(display_roles, key=lambda role: critical_counts[role]),
        "critical_counts": ",".join(
            f"{role}:{critical_counts[role]}" for role in display_roles
        ),
        "round_name": round_name or raw_root.name,
    }


def aggregate_brpc_storage_replicated_primary_kv(
    system: str,
    raw_root: Path,
    expected_rf: int,
    expected_threads: int | None = None,
    operation_kind: str = "random_write",
) -> dict[str, object]:
    selected_root, metadata = brpc_round_metadata(
        raw_root, system, expected_rf, expected_threads, operation_kind
    )
    round_name = selected_root.name
    rows = read_breakdown_rows(selected_root)
    if not rows:
        raise SystemExit(
            f"{system}: no bRPC storage-replicated breakdown rows found for "
            f"round={round_name} under {raw_root}"
        )

    by_op: dict[int, list[dict[str, object]]] = defaultdict(list)
    for row in rows:
        op_id = int(row.get("op_id_i", 0))
        if op_id > 0:
            by_op[op_id].append(row)

    complete: list[dict[str, float]] = []
    for _op_id, op_rows in sorted(by_op.items()):
        client_send = brpc_first_event(op_rows, "client_send", "client", "ycsb_client")
        client_return = brpc_first_event(op_rows, "client_return", "client", "ycsb_client")
        client_op = brpc_first_event(op_rows, "client_operation", "client", "ycsb_client")
        primary_kv = brpc_first_event(op_rows, "primary_kv_path", "primary", "brpc_rocksdb")
        if client_send is None or client_return is None or client_op is None or primary_kv is None:
            continue
        e2e_us = float(client_op.get("duration_us", 0.0))
        client_send_ns = ptp_ns(client_send, "end_ns", f"{system}: client_send")
        client_return_ns = ptp_ns(client_return, "end_ns", f"{system}: client_return")
        primary_kv_start_ns = ptp_ns(primary_kv, "start_ns", f"{system}: primary_kv_path")
        primary_kv_end_ns = ptp_ns(primary_kv, "end_ns", f"{system}: primary_kv_path")
        primary_kv_us = positive_delta_us(primary_kv_end_ns, primary_kv_start_ns)
        if e2e_us <= 0.0 or primary_kv_us <= 0.0:
            continue
        entry_us = positive_delta_us(primary_kv_start_ns, client_send_ns)
        ack_us = positive_delta_us(client_return_ns, primary_kv_end_ns)
        complete.append(
            {
                "avg_e2e": e2e_us,
                "entry_us": entry_us,
                "primary_kv_us": primary_kv_us,
                "ack_us": ack_us,
                "measured_us": entry_us + primary_kv_us + ack_us,
            }
        )

    if not complete:
        raise SystemExit(
            f"{system}: no complete bRPC storage-replicated primary-KV samples found"
        )

    entry_avg = average([item["entry_us"] for item in complete])
    primary_kv_avg = average([item["primary_kv_us"] for item in complete])
    ack_avg = average([item["ack_us"] for item in complete])
    avg_e2e = average([item["avg_e2e"] for item in complete])
    measured_total = average([item["measured_us"] for item in complete])
    segments = [
        cassandra_segment("entry_rpc_control", entry_avg),
        cassandra_segment("replica1_engine", primary_kv_avg),
        cassandra_segment("ack_rpc_control", ack_avg),
    ]
    segments = [segment for segment in segments if float(segment["width"]) > 0]
    op_errors = [item["avg_e2e"] - item["measured_us"] for item in complete]
    return {
        "system": display_system_name(system),
        "operation_kind": operation_kind,
        "rf": expected_rf,
        "threads": expected_threads or int(metadata.get("threads") or 1),
        "complete_ops": len(complete),
        "avg_e2e": avg_e2e,
        "measured_total": measured_total,
        "plot_visible_total": sum(float(segment["width"]) for segment in segments),
        "segments": segments,
        "branches": [],
        "fanout_us": None,
        "fanout_style": "stack",
        "metadata": metadata,
        "breakdown_method": "brpc_storage_replicated_ptp_boundary_sampled",
        "sync_max_error_us": 0.0,
        "sync_domains": "ptp_realtime,storage_replicated_as_primary_kv",
        "timing_error_signed_us": avg_e2e - measured_total,
        "timing_error_op_avg_us": average(op_errors),
        "plot_geometry_residual_us": 0.0,
        "round_name": round_name or raw_root.name,
    }


def nofdb_round_metadata(
    raw_root: Path,
    expected_rf: int,
    expected_threads: int | None,
    transport: str,
    operation_kind: str = "random_write",
) -> tuple[Path, Path, dict[str, str]]:
    candidates: list[tuple[Path, Path, dict[str, str]]] = []
    target_phase = operation_phase(operation_kind)
    for latency_path in sorted(raw_root.rglob("*.client_latency.tsv")):
        phase_name = latency_path.name.replace(".client_latency.tsv", "")
        if target_phase == "load":
            # The full NoFDB runner names the load-phase sample
            # "<case>_load_run_...client_latency.tsv"; only run phases carry a
            # ".run*" suffix.  Treat every non-run client-latency file as load.
            if ".run" in phase_name:
                continue
        elif ".run" not in phase_name:
            continue
        meta_path = latency_path.with_name(latency_path.name.replace(".client_latency.tsv", ".meta"))
        metadata = read_kv_file(meta_path)
        if not metadata:
            continue
        if int(metadata.get("replication_factor", expected_rf)) != expected_rf:
            continue
        if expected_threads is not None and metadata.get("client_threads") != str(expected_threads):
            continue
        meta_transport = metadata.get("client_transport", "").lower()
        nvmf_transport = metadata.get("nvmf_transport", "").lower()
        if transport == "tcp":
            if "tcp" not in meta_transport and nvmf_transport != "tcp":
                continue
        elif transport == "rdma":
            if "rdma" not in meta_transport and nvmf_transport != "rdma":
                continue
        candidates.append((latency_path, meta_path, metadata))
    if len(candidates) != 1:
        label = f"NoFDB {transport.upper()} RF={expected_rf} thread={expected_threads or 1}"
        if not candidates:
            raise SystemExit(f"{label}: no client latency TSV found under {raw_root}")
        names = ", ".join(path.as_posix() for path, _, _ in candidates)
        raise SystemExit(f"{label}: multiple client latency TSV candidates: {names}")
    return candidates[0]


def read_nofdb_client_rows(path: Path, operation_kind: str) -> dict[int, dict[str, object]]:
    rows: dict[int, dict[str, object]] = {}
    allowed_ops = {"read", "get"} if operation_kind == "random_read" else {"put", "insert", "update"}
    with path.open(newline="") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for row in reader:
            try:
                trace_id = int(str(row.get("trace_id", "0") or "0"))
            except ValueError:
                continue
            if trace_id <= 0:
                continue
            op = str(row.get("op", "")).lower()
            if op not in allowed_ops:
                continue
            rows[trace_id] = row
    return rows


def read_nofdb_server_rows(raw_root: Path, round_name: str, transport: str, operation_kind: str) -> dict[int, dict[str, object]]:
    rows: dict[int, dict[str, object]] = {}
    suffix = "rdma" if transport == "rdma" else "tcp_native"
    allowed_ops = {"read", "get"} if operation_kind == "random_read" else {"put", "insert", "update"}
    patterns = [
        f"breakdown/{round_name}/server_owner_*_{suffix}.tsv",
        f"breakdown/*/server_owner_*_{suffix}.tsv",
        f"breakdown/server_owner_*_{suffix}.tsv",
    ]
    paths: list[Path] = []
    for pattern in patterns:
        paths.extend(raw_root.rglob(pattern))
    for path in sorted(set(paths)):
        with path.open(newline="") as handle:
            reader = csv.DictReader(handle, delimiter="\t")
            for row in reader:
                try:
                    trace_id = int(str(row.get("trace_id", "0") or "0"))
                except ValueError:
                    continue
                if trace_id <= 0:
                    continue
                if str(row.get("op", "")).lower() not in allowed_ops:
                    continue
                rows.setdefault(trace_id, row)
    return rows


def avg_nofdb_column(samples: list[tuple[dict[str, object], dict[str, object]]], column: str) -> float:
    return average([row_float(server, column) for _client, server in samples])


def nofdb_storage_sample(
    server: dict[str, object],
    expected_rf: int,
) -> tuple[float, float, list[float]]:
    primary_engine = row_float(server, "owner_kv_us")
    local_nvme = row_float(server, "nof_replica0_io_us")
    remote_values = []
    if expected_rf >= 2:
        remote_values.append(row_float(server, "nof_replica1_io_us"))
    if expected_rf >= 3:
        remote_values.append(row_float(server, "nof_replica2_io_us"))
    return primary_engine, local_nvme, sorted(remote_values)


def nofdb_storage_branches(
    local_nvme: float,
    remote_values: list[float],
    expected_rf: int,
) -> list[dict[str, object]]:
    branches: list[dict[str, object]] = [
        {
            "role": "primary",
            "label": "PN",
            "offset_us": 0.0,
            "branch_total_us": local_nvme,
            "segments": [
                cassandra_segment("local_nvme", local_nvme),
            ],
        }
    ]
    if expected_rf >= 2:
        secondary_1 = remote_values[0] if len(remote_values) >= 1 else 0.0
        branches.append(
            {
                "role": "secondary_1",
                "label": "SN 1",
                "offset_us": 0.0,
                "branch_total_us": secondary_1,
                "segments": [cassandra_segment("replica2_nvmf", secondary_1)],
            }
        )
    if expected_rf >= 3:
        secondary_2 = remote_values[1] if len(remote_values) >= 2 else 0.0
        branches.append(
            {
                "role": "secondary_2",
                "label": "SN 2",
                "offset_us": 0.0,
                "branch_total_us": secondary_2,
                "segments": [cassandra_segment("replica3_nvmf", secondary_2)],
            }
        )
    cleaned: list[dict[str, object]] = []
    for branch in branches:
        branch["segments"] = [
            segment for segment in branch["segments"] if float(segment["width"]) > 0
        ]
        branch["branch_total_us"] = sum(float(segment["width"]) for segment in branch["segments"])
        if branch["segments"] and float(branch["branch_total_us"]) > 0.0:
            cleaned.append(branch)
    return cleaned


def aggregate_nofdb_full_rpc(
    system: str,
    raw_root: Path,
    expected_rf: int,
    expected_threads: int | None,
    transport: str,
    operation_kind: str = "random_write",
) -> dict[str, object]:
    try:
        latency_path, _meta_path, metadata = nofdb_round_metadata(
            raw_root, expected_rf, expected_threads, transport, operation_kind
        )
    except SystemExit as exc:
        raise SystemExit(
            f"{system}: per-request synchronized NoFDB client/server trace is "
            f"required for formal Experiment 05 plots; remote_summary fallback "
            f"is forbidden. Original error: {exc}"
        ) from exc
    round_name = latency_path.name.replace(".client_latency.tsv", "")
    client_rows = read_nofdb_client_rows(latency_path, operation_kind)
    server_rows = read_nofdb_server_rows(raw_root, round_name, transport, operation_kind)
    samples: list[tuple[dict[str, object], dict[str, object]]] = [
        (client_rows[trace_id], server_rows[trace_id])
        for trace_id in sorted(set(client_rows).intersection(server_rows))
    ]
    if not samples:
        raise SystemExit(f"{system}: no matched NoFDB client/server breakdown samples for {round_name}")

    complete: list[dict[str, float]] = []
    for client, server in samples:
        avg_e2e = row_float(client, "client_total_us")
        client_send_ns = ptp_ns(client, "client_send_ns", f"{system}: NoFDB client_send")
        client_done_ns = ptp_ns(client, "client_done_ns", f"{system}: NoFDB client_done")
        server_receive_ns = ptp_ns(server, "ingress_epoch_ns", f"{system}: NoFDB server ingress")
        server_reply_ns = ptp_ns(server, "response_epoch_ns", f"{system}: NoFDB server response")
        entry_us = positive_delta_us(server_receive_ns, client_send_ns) + row_float(
            server, "server_request_decode_us"
        )
        ack_us = positive_delta_us(client_done_ns, server_reply_ns)
        if operation_kind == "random_write":
            primary_engine, local_nvme, remote_values = nofdb_storage_sample(server, expected_rf)
            fanout_us = max([local_nvme] + remote_values)
        else:
            primary_engine = row_float(server, "owner_kv_us")
            local_nvme = 0.0
            remote_values = []
            fanout_us = 0.0
        complete.append(
            {
                "avg_e2e": avg_e2e,
                "primary_engine": primary_engine,
                "local_nvme": local_nvme,
                "secondary_1": remote_values[0] if len(remote_values) >= 1 else 0.0,
                "secondary_2": remote_values[1] if len(remote_values) >= 2 else 0.0,
                "entry_us": entry_us,
                "ack_us": ack_us,
                "measured_us": entry_us + primary_engine + fanout_us + ack_us,
            }
        )

    avg_e2e = average([item["avg_e2e"] for item in complete])
    primary_engine = average([item["primary_engine"] for item in complete])
    local_nvme = average([item["local_nvme"] for item in complete])
    remote_values = []
    if expected_rf >= 2:
        remote_values.append(average([item["secondary_1"] for item in complete]))
    if expected_rf >= 3:
        remote_values.append(average([item["secondary_2"] for item in complete]))
    entry_avg = average([item["entry_us"] for item in complete])
    ack_avg = average([item["ack_us"] for item in complete])

    branches = (
        nofdb_storage_branches(local_nvme, remote_values, expected_rf)
        if operation_kind == "random_write"
        else []
    )
    fanout_height = max((float(branch["branch_total_us"]) for branch in branches), default=0.0)
    avg_segments = [
        cassandra_segment("entry_rpc_control", entry_avg),
        cassandra_segment("replica1_engine", primary_engine),
        cassandra_segment("ack_rpc_control", ack_avg),
    ]
    avg_segments = [segment for segment in avg_segments if float(segment["width"]) > 0]
    plot_visible_total = entry_avg + primary_engine + fanout_height + ack_avg
    measured_total = average([item["measured_us"] for item in complete])
    op_errors = [item["avg_e2e"] - item["measured_us"] for item in complete]
    return {
        "system": display_system_name(system),
        "operation_kind": operation_kind,
        "rf": expected_rf,
        "threads": int(metadata.get("client_threads") or expected_threads or 1),
        "complete_ops": len(samples),
        "avg_e2e": avg_e2e,
        "measured_total": measured_total,
        "plot_visible_total": plot_visible_total,
        "segments": avg_segments,
        "branches": branches,
        "fanout_us": fanout_height if branches else None,
        "fanout_style": "split" if branches else "stack",
        "metadata": metadata,
        "breakdown_method": "nofdb_full_rpc_ptp_boundary_sampled",
        "sync_max_error_us": 0.0,
        "sync_domains": "ptp_realtime,storage_as_kv_path",
        "timing_error_signed_us": avg_e2e - measured_total,
        "timing_error_op_avg_us": average(op_errors),
        "plot_geometry_residual_us": measured_total - plot_visible_total,
        "round_name": round_name,
    }


def blobfs_trace_events_by_request(
    raw_root: Path,
    selected_root: Path,
    expected_rf: int,
    max_child_ios_per_replica: int = 3,
) -> tuple[dict[str, dict[str, object]], dict[str, int]]:
    request_events: dict[str, dict[str, object]] = defaultdict(
        lambda: {
            "parent_submit": [],
            "parent_complete": [],
            "replicas": defaultdict(lambda: {"submit": [], "complete": []}),
            "fallback_events": 0,
            "unknown_source_events": 0,
            "event_count": 0,
        }
    )
    stats = {
        "trace_files": 0,
        "context_sets": 0,
        "context_thread_hits": 0,
        "context_process_hits": 0,
        "context_empty_hits": 0,
        "fallback_events": 0,
        "unknown_source_events": 0,
        "candidate_requests": 0,
        "accepted_requests": 0,
        "rejected_requests": 0,
        "rejected_fallback_requests": 0,
        "rejected_missing_replica_requests": 0,
        "rejected_abnormal_child_requests": 0,
        "rejected_missing_parent_requests": 0,
        "max_child_io_count": 0,
    }
    round_name = selected_root.name
    trace_files = sorted(raw_root.rglob(f"{round_name}/server_*/blobfs_trace_load.json"))
    if not trace_files:
        trace_files = sorted(selected_root.rglob("server_*/blobfs_trace_load.json"))
    if not trace_files:
        raise SystemExit(f"{selected_root}: no BlobFS trace JSON files found")
    for path in trace_files:
        stats["trace_files"] += 1
        data = json.loads(path.read_text())
        stats["context_sets"] += int(data.get("external_context_set_count") or 0)
        stats["context_thread_hits"] += int(data.get("external_context_thread_hit_count") or 0)
        stats["context_process_hits"] += int(data.get("external_context_process_hit_count") or 0)
        stats["context_empty_hits"] += int(data.get("external_context_empty_count") or 0)
        ticks_hz = float(data.get("ticks_hz") or 0)
        if ticks_hz <= 0:
            raise SystemExit(f"{path}: missing valid ticks_hz")
        for event in data.get("events", []):
            if event.get("op") != "write":
                continue
            request_trace_id = str(event.get("request_trace_id") or "")
            if not request_trace_id:
                continue
            event_name = str(event.get("event") or "")
            attribution_source = str(event.get("attribution_source") or "unknown")
            request = request_events[request_trace_id]
            request["event_count"] = int(request["event_count"]) + 1
            if attribution_source == "process_fallback":
                request["fallback_events"] = int(request["fallback_events"]) + 1
                stats["fallback_events"] += 1
            elif attribution_source == "unknown":
                request["unknown_source_events"] = int(request["unknown_source_events"]) + 1
                stats["unknown_source_events"] += 1
            tsc = int(event.get("tsc") or 0)
            if tsc <= 0:
                continue
            replica_index = int(event.get("replica_index", -1))
            if event_name == "parent_submit":
                request["parent_submit"].append(tsc)
                continue
            if event_name == "parent_complete":
                request["parent_complete"].append(tsc)
                continue
            if replica_index < 0:
                continue
            replicas = request["replicas"]
            replica = replicas[replica_index]
            if event_name == "child_submit":
                replica["submit"].append(tsc)
            elif event_name == "child_complete":
                replica["complete"].append(tsc)
    if stats["context_sets"] <= 0 or (
        stats["context_thread_hits"] + stats["context_process_hits"]
    ) <= 0:
        raise SystemExit(
            f"{selected_root}: BlobFS trace did not report external request context hits"
        )
    if not request_events:
        raise SystemExit(f"{selected_root}: no BlobFS write child I/O events with request_trace_id")
    accepted: dict[str, dict[str, object]] = {}
    ticks_per_us = None
    for path in trace_files:
        data = json.loads(path.read_text())
        ticks_hz = float(data.get("ticks_hz") or 0)
        if ticks_hz > 0:
            ticks_per_us = ticks_hz / 1_000_000.0
            break
    if not ticks_per_us or ticks_per_us <= 0:
        raise SystemExit(f"{selected_root}: cannot derive ticks_per_us")
    stats["candidate_requests"] = len(request_events)
    for request_trace_id, request in request_events.items():
        stats["rejected_requests"] += 1
        if int(request["fallback_events"]) > 0:
            stats["rejected_fallback_requests"] += 1
            continue
        parent_submit = list(request["parent_submit"])
        parent_complete = list(request["parent_complete"])
        if not parent_submit or not parent_complete:
            stats["rejected_missing_parent_requests"] += 1
            continue
        replicas = request["replicas"]
        if any(index not in replicas for index in range(expected_rf)):
            stats["rejected_missing_replica_requests"] += 1
            continue
        replica_spans: dict[int, float] = {}
        abnormal = False
        for index in range(expected_rf):
            replica = replicas[index]
            submit = list(replica["submit"])
            complete = list(replica["complete"])
            child_io_count = max(len(submit), len(complete))
            stats["max_child_io_count"] = max(stats["max_child_io_count"], child_io_count)
            if (
                not submit
                or not complete
                or child_io_count > max_child_ios_per_replica
            ):
                abnormal = True
                break
            replica_spans[index] = max(max(complete) - min(submit), 0) / ticks_per_us
        if abnormal:
            stats["rejected_abnormal_child_requests"] += 1
            continue
        parent_span_us = max(max(parent_complete) - min(parent_submit), 0) / ticks_per_us
        accepted[request_trace_id] = {
            "replicas": replica_spans,
            "parent_us": parent_span_us,
        }
        stats["accepted_requests"] += 1
        stats["rejected_requests"] -= 1
    if not accepted:
        raise SystemExit(
            f"{selected_root}: BlobFS trace rejected all request-correlated storage samples"
        )
    return accepted, stats


def load_breakdown(
    system: str,
    raw_round: Path,
    expected_rf: int,
    expected_threads: int | None = None,
    operation_kind: str = "random_write",
) -> dict[str, object]:
    system_key = system.strip().lower()

    # A formal retest run can place multiple systems under one raw run root.
    # Route explicit system labels before looking at an arbitrary round.env.
    if system_key == "rubbledb":
        return aggregate_rubbledb(system, raw_round, expected_rf, expected_threads, operation_kind)
    if system_key in {"cassandra", "depart"}:
        return aggregate_cassandra_family(system, raw_round, expected_rf, expected_threads, operation_kind)
    if system_key in {"nofdb tcp", "nofdb_tcp"}:
        return aggregate_nofdb_full_rpc(system, raw_round, expected_rf, expected_threads, "tcp", operation_kind)
    if system_key in {"nofdb rdma", "nofdb_rdma"}:
        return aggregate_nofdb_full_rpc(system, raw_round, expected_rf, expected_threads, "rdma", operation_kind)
    if brpc_storage_replicated_system(system):
        return aggregate_brpc_storage_replicated_primary_kv(
            system,
            raw_round,
            expected_rf,
            expected_threads,
            operation_kind,
        )
    if brpc_system_key(system) == "brpc_rocksdb_rdma" or baseline in {"brpc_rocksdb", "brpc+rocksdb"} or system.lower() in {
        "brpc_rocksdb",
        "brpc_rocksdb_rdma",
        "brpc+rocksdb",
        "brpc rocksdb",
        "brpc+rocksdb rpc-rep rdma",
        "kvs with rpc over rdma",
    }:
        return aggregate_brpc_rocksdb(system, raw_round, expected_rf, expected_threads, operation_kind)

    metadata = read_first_round_env(raw_round)
    baseline = metadata.get("baseline", "").lower() or system.lower()
    if baseline == "rubbledb":
        return aggregate_rubbledb(system, raw_round, expected_rf, expected_threads, operation_kind)
    if baseline in {"cassandra", "depart"}:
        return aggregate_cassandra_family(system, raw_round, expected_rf, expected_threads, operation_kind)
    if baseline in {"brpc_rocksdb", "brpc+rocksdb"}:
        return aggregate_brpc_rocksdb(system, raw_round, expected_rf, expected_threads, operation_kind)
    raise SystemExit(f"{system}: no breakdown adapter for baseline={baseline!r}")


def configure_style() -> None:
    mpl.rcParams.update(
        {
            "font.family": "serif",
            "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
            "font.size": PLOT_FONT_SIZE,
            "axes.labelsize": PLOT_FONT_SIZE,
            "xtick.labelsize": PLOT_FONT_SIZE,
            "ytick.labelsize": PLOT_FONT_SIZE,
            "legend.fontsize": PLOT_FONT_SIZE,
            "pdf.fonttype": 42,
            "ps.fonttype": 42,
        }
    )


def segment_value_text(value: float) -> str:
    return f"{value:.0f}"


def text_color_for_fill(color: str) -> str:
    return "#202020"


def label_color_for_fill(color: str) -> str:
    color = color.lstrip("#")
    if len(color) != 6:
        return "#1f1f1f"
    try:
        r = int(color[0:2], 16) / 255.0
        g = int(color[2:4], 16) / 255.0
        b = int(color[4:6], 16) / 255.0
    except ValueError:
        return "#1f1f1f"
    luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
    return "white" if luminance < 0.48 else "#1f1f1f"


def draw_direction_marker(
    ax,
    x: float,
    width: float,
    bottom: float,
    height: float,
    direction: str,
) -> None:
    if direction not in {"request", "response"} or height <= 8:
        return
    marker_w = min(width * 0.31, 0.096)
    marker_h = min(max(height * 0.28, 7.0), 18.0, height * 0.62)
    left = x - width / 2.0
    right = x + width / 2.0
    top = bottom + height
    if direction == "request":
        points = [
            (left, bottom),
            (left + marker_w, bottom),
            (left, bottom + marker_h),
        ]
    else:
        points = [
            (right, top),
            (right - marker_w, top),
            (right, top - marker_h),
        ]
    marker = Polygon(
        points,
        closed=True,
        facecolor=PALETTE["direction_mark"],
        edgecolor="none",
        linewidth=0.0,
        zorder=5,
        clip_on=True,
    )
    marker.set_clip_path(Rectangle((left, bottom), width, height, transform=ax.transData))
    ax.add_artist(marker)


def draw_direction_dot_hbar(
    ax,
    left: float,
    width: float,
    center_y: float,
    height: float,
    direction: str,
) -> None:
    if direction not in {"request", "response"} or width <= 0 or height <= 0:
        return
    pad_pt = DIRECTION_MARK_PAD_PT
    bottom = center_y - height / 2
    top = center_y + height / 2
    left_px, bottom_px = ax.transData.transform((left, bottom))
    right_px, top_px = ax.transData.transform((left + width, top))
    px_to_pt = 72.0 / ax.figure.dpi
    width_pt = abs(right_px - left_px) * px_to_pt
    height_pt = abs(top_px - bottom_px) * px_to_pt
    if width_pt < pad_pt * 2 or height_pt <= 0:
        return

    mark_len = height * DIRECTION_MARK_HEIGHT_RATIO
    mark_y0 = center_y - mark_len / 2
    mark_y1 = center_y + mark_len / 2
    offset_x = pad_pt if direction == "request" else -pad_pt
    if direction == "request":
        anchor_x = left
    else:
        anchor_x = left + width
    marker_transform = mpl.transforms.offset_copy(
        ax.transData,
        fig=ax.figure,
        x=offset_x,
        y=0.0,
        units="points",
    )
    (line,) = ax.plot(
        [anchor_x, anchor_x],
        [mark_y0, mark_y1],
        linestyle="-",
        linewidth=DIRECTION_MARK_LINE_W_PT,
        solid_capstyle="butt",
        color=PALETTE["direction_mark"],
        transform=marker_transform,
        zorder=8,
        clip_on=True,
    )
    line.set_clip_path(Rectangle((left, bottom), width, height, transform=ax.transData))


def draw_direction_marker_axes(
    ax,
    x: float,
    y: float,
    width: float,
    height: float,
    direction: str,
) -> None:
    if direction not in {"request", "response"}:
        return
    pad_pt = DIRECTION_MARK_PAD_PT
    center_y = y + height / 2
    mark_len = height * DIRECTION_MARK_HEIGHT_RATIO
    mark_y0 = center_y - mark_len / 2
    mark_y1 = center_y + mark_len / 2
    if direction == "request":
        anchor_x = x
        offset_x = pad_pt
    else:
        anchor_x = x + width
        offset_x = -pad_pt
    marker_transform = mpl.transforms.offset_copy(
        ax.transAxes,
        fig=ax.figure,
        x=offset_x,
        y=0.0,
        units="points",
    )
    ax.plot(
        [anchor_x, anchor_x],
        [mark_y0, mark_y1],
        linestyle="-",
        linewidth=DIRECTION_MARK_LINE_W_PT,
        solid_capstyle="butt",
        color=PALETTE["direction_mark"],
        transform=marker_transform,
        zorder=8,
        clip_on=False,
    )


def draw_segment_labels_inside(
    ax,
    x: float,
    bar_width: float,
    segments: list[dict[str, object]],
    total: float,
) -> None:
    bottom = 0.0
    for segment in segments:
        value = float(segment["width"])
        if value <= 0:
            continue
        midpoint = bottom + value / 2
        if value >= max(total * 0.040, 30.0):
            ax.text(
                x,
                midpoint,
                segment_value_text(value),
                ha="center",
                va="center",
                fontsize=PLOT_FONT_SIZE,
                color=label_color_for_fill(str(segment["color"])),
                clip_on=False,
            )
        bottom += value


def build_segment_legend_entries(groups: list[dict[str, object]]) -> list[dict[str, object]]:
    by_key: dict[str, dict[str, object]] = {}
    for group in groups:
        group_segments = list(group["segments"])
        for branch in group.get("branches", []):
            group_segments.extend(branch.get("segments", []))
        for segment in group_segments:
            key = str(segment["key"])
            by_key.setdefault(key, segment)
    entries: list[dict[str, object]] = [
        {
            "legend_type": "end_to_end",
            "key": "end_to_end",
            "label": "End-to-end",
            "color": PALETTE["e2e_marker"],
        }
    ]
    entries.extend(by_key[key] for key in LEGEND_ORDER if key in by_key)
    for key, segment in by_key.items():
        if key not in LEGEND_ORDER:
            entries.append(segment)
    return entries


def draw_end_to_end_legend_marker(
    ax,
    x: float,
    y: float,
    width: float,
    height: float,
) -> None:
    center_x = x + width / 2
    ax.plot(
        [center_x, center_x],
        [y - height * 0.40, y + height * 0.40],
        transform=ax.transAxes,
        color=PALETTE["e2e_marker"],
        linewidth=1.05,
        linestyle="-",
        solid_capstyle="butt",
        clip_on=False,
        zorder=8,
    )


def draw_segment_legend(ax, groups: list[dict[str, object]]) -> None:
    entries = build_segment_legend_entries(groups)
    if not entries:
        return
    x0 = 1.09
    y0 = 0.95
    dy = 0.083
    swatch_w = 0.104
    swatch_h = 0.047
    for index, segment in enumerate(entries):
        y = y0 - index * dy
        if segment.get("legend_type") == "end_to_end":
            draw_end_to_end_legend_marker(ax, x0, y, swatch_w, swatch_h)
        else:
            patch = Rectangle(
                (x0, y - swatch_h / 2),
                swatch_w,
                swatch_h,
                transform=ax.transAxes,
                facecolor=str(segment["color"]),
                edgecolor="white",
                linewidth=0.9,
                clip_on=False,
            )
            ax.add_patch(patch)
            draw_direction_marker_axes(
                ax,
                x0,
                y - swatch_h / 2,
                swatch_w,
                swatch_h,
                str(segment.get("direction") or ""),
            )
        ax.text(
            x0 + swatch_w + 0.026,
            y,
            str(segment["label"]),
            transform=ax.transAxes,
            ha="left",
            va="center",
            fontsize=PLOT_FONT_SIZE,
            color="#202020",
            clip_on=False,
        )


def draw_vertical_bar(
    ax,
    x: float,
    bottom: float,
    width: float,
    segments: list[dict[str, object]],
    annotate: bool = True,
) -> float:
    y = bottom
    for segment in segments:
        value = float(segment["width"])
        if value <= 0:
            continue
        ax.bar(
            x,
            value,
            bottom=y,
            width=width,
            color=str(segment["color"]),
            edgecolor="white",
            linewidth=1.05,
        )
        draw_direction_marker(ax, x, width, y, value, str(segment.get("direction") or ""))
        y += value
    if annotate:
        draw_segment_labels_inside(ax, x, width, segments, y - bottom)
    return y


def draw_fanout_split_bar(
    ax,
    x: float,
    width: float,
    group: dict[str, object],
) -> float:
    entry = next(
        (segment for segment in group["segments"] if segment["key"] == "entry_rpc_control"),
        None,
    )
    ack = next(
        (segment for segment in group["segments"] if segment["key"] == "ack_rpc_control"),
        None,
    )
    entry_height = float(entry["width"]) if entry else 0.0
    ack_height = float(ack["width"]) if ack else 0.0
    branches = list(group.get("branches", []))
    gap = width * 0.045
    branch_count = max(len(branches), 1)
    branch_width = (width - gap * (branch_count - 1)) / branch_count
    left = x - width / 2

    if entry_height > 0 and entry is not None:
        ax.bar(
            x,
            entry_height,
            bottom=0.0,
            width=width,
            color=str(entry["color"]),
            edgecolor="white",
            linewidth=1.05,
        )
        draw_direction_marker(ax, x, width, 0.0, entry_height, str(entry.get("direction") or ""))
        if entry_height >= 18:
            ax.text(
                x,
                entry_height / 2,
                segment_value_text(entry_height),
                ha="center",
                va="center",
                fontsize=PLOT_FONT_SIZE,
                color=label_color_for_fill(str(entry["color"])),
                clip_on=False,
            )

    branch_tops: list[float] = []
    for index, branch in enumerate(branches):
        bx = left + branch_width / 2 + index * (branch_width + gap)
        branch_bottom = entry_height
        y = branch_bottom
        for segment in branch["segments"]:
            value = float(segment["width"])
            if value <= 0:
                continue
            ax.bar(
                bx,
                value,
                bottom=y,
                width=branch_width,
                color=str(segment["color"]),
                edgecolor="white",
                linewidth=1.05,
            )
            draw_direction_marker(
                ax,
                bx,
                branch_width,
                y,
                value,
                str(segment.get("direction") or ""),
            )
            if value >= 30:
                ax.text(
                    bx,
                    y + value / 2,
                    segment_value_text(value),
                    ha="center",
                    va="center",
                    fontsize=PLOT_FONT_SIZE,
                    color=label_color_for_fill(str(segment["color"])),
                    clip_on=False,
                )
            y += value
        branch_tops.append(y)

    fanout_top = max(branch_tops) if branch_tops else entry_height
    if ack_height > 0 and ack is not None:
        ax.bar(
            x,
            ack_height,
            bottom=fanout_top,
            width=width,
            color=str(ack["color"]),
            edgecolor="white",
            linewidth=1.05,
        )
        draw_direction_marker(ax, x, width, fanout_top, ack_height, str(ack.get("direction") or ""))
        if ack_height >= 18:
            ax.text(
                x,
                fanout_top + ack_height / 2,
                segment_value_text(ack_height),
                ha="center",
                va="center",
                fontsize=PLOT_FONT_SIZE,
                color=label_color_for_fill(str(ack["color"])),
                clip_on=False,
            )
        elif ack_height > 0:
            ax.text(
                x,
                fanout_top + ack_height + 7,
                segment_value_text(ack_height),
                ha="center",
                va="bottom",
                fontsize=PLOT_FONT_SIZE,
                color=label_color_for_fill(str(ack["color"])),
                clip_on=False,
            )
    return fanout_top + ack_height


def draw_horizontal_segments(
    ax,
    left: float,
    center_y: float,
    height: float,
    segments: list[dict[str, object]],
) -> float:
    x = left
    for segment in segments:
        value = float(segment["width"])
        if value <= 0:
            continue
        ax.barh(
            center_y,
            value,
            left=x,
            height=height,
            color=str(segment["color"]),
            edgecolor="none",
            linewidth=0.0,
            align="center",
        )
        draw_direction_dot_hbar(
            ax,
            x,
            value,
            center_y,
            height,
            str(segment.get("direction") or ""),
        )
        x += value
    return x


def draw_horizontal_fanout_split_bar(
    ax,
    y: float,
    height: float,
    group: dict[str, object],
) -> float:
    ack = next(
        (segment for segment in group["segments"] if segment["key"] == "ack_rpc_control"),
        None,
    )
    ack_width = float(ack["width"]) if ack else 0.0
    prefix_segments = [
        segment for segment in group["segments"] if segment["key"] != "ack_rpc_control"
    ]
    prefix_width = sum(float(segment["width"]) for segment in prefix_segments)

    if prefix_segments and prefix_width > 0:
        draw_horizontal_segments(
            ax,
            0.0,
            y,
            height,
            prefix_segments,
        )

    branches = list(group.get("branches", []))
    branch_order = ["primary", "secondary_1", "secondary_2"]
    branch_by_role = {str(branch.get("role")): branch for branch in branches}
    ordered_branches = [branch_by_role[role] for role in branch_order if role in branch_by_role]
    ordered_branches.extend(
        branch for branch in branches if str(branch.get("role")) not in branch_order
    )

    branch_count = max(len(ordered_branches), 1)
    branch_height = height / branch_count
    branch_left = prefix_width
    branch_right = branch_left
    top = y + height / 2
    for index, branch in enumerate(ordered_branches):
        branch_y = top - branch_height / 2 - index * branch_height
        offset = max(float(branch.get("offset_us", 0.0)), 0.0)
        branch_start = branch_left + offset
        end_x = draw_horizontal_segments(
            ax,
            branch_start,
            branch_y,
            branch_height,
            list(branch["segments"]),
        )
        branch_total = max(
            float(branch.get("branch_total_us", 0.0)),
            offset + sum(float(segment["width"]) for segment in branch.get("segments", [])),
        )
        branch_right = max(branch_right, end_x, branch_left + branch_total)

    if ack is not None and ack_width > 0:
        draw_horizontal_segments(
            ax,
            branch_right,
            y,
            height,
            [ack],
        )
    return branch_right + ack_width


def draw_horizontal_e2e_marker(
    ax,
    y: float,
    bar_height: float,
    avg_e2e: float,
) -> None:
    tick_height = bar_height * 0.86
    line_bottom = y - tick_height / 2
    line_top = y + tick_height / 2
    ax.plot(
        [avg_e2e, avg_e2e],
        [line_bottom, line_top],
        color=PALETTE["e2e_marker"],
        linewidth=1.05,
        linestyle="-",
        solid_capstyle="butt",
        zorder=9,
        clip_on=False,
    )


def group_plot_total(group: dict[str, object]) -> float:
    if group.get("fanout_style") == "split":
        prefix = sum(
            float(segment["width"])
            for segment in group["segments"]
            if segment["key"] != "ack_rpc_control"
        )
        ack = sum(
            float(segment["width"])
            for segment in group["segments"]
            if segment["key"] == "ack_rpc_control"
        )
        branch_total = max(
            (
                max(
                    float(branch.get("branch_total_us", 0.0)),
                    float(branch.get("offset_us", 0.0))
                    + sum(float(segment["width"]) for segment in branch["segments"]),
                )
                for branch in group.get("branches", [])
            ),
            default=0.0,
        )
        return prefix + branch_total + ack
    return sum(float(segment["width"]) for segment in group["segments"])


def draw_e2e_marker(
    ax,
    x: float,
    bar_width: float,
    measured_top: float,
    avg_e2e: float,
    max_y: float,
) -> None:
    line_left = x - bar_width / 2 - 0.035
    line_right = x + bar_width / 2 + 0.065
    marker_x = x + bar_width / 2 + 0.045
    ax.plot(
        [line_left, line_right],
        [avg_e2e, avg_e2e],
        color=PALETTE["e2e_marker"],
        linewidth=0.9,
        linestyle=(0, (3.0, 2.2)),
        zorder=5,
        clip_on=False,
    )
    ax.scatter(
        [marker_x],
        [avg_e2e],
        marker="<",
        s=22,
        facecolor="white",
        edgecolor=PALETTE["e2e_marker"],
        linewidth=0.8,
        zorder=6,
        clip_on=False,
    )
    error = avg_e2e - measured_top
    ax.text(
        x,
        avg_e2e + max_y * 0.030,
        f"End-to-end {avg_e2e:.0f} us\n(error {error:+.1f} us)",
        ha="center",
        va="bottom",
        fontsize=PLOT_FONT_SIZE,
        linespacing=0.92,
        color=PALETTE["e2e_marker"],
        clip_on=False,
    )


def plot_groups(groups: list[dict[str, object]], out: Path, title: str) -> None:
    configure_style()
    bar_height = 0.18
    row_gap = 0.38
    system_max_x: dict[str, float] = defaultdict(float)
    for group in groups:
        stack_total = group_plot_total(group)
        avg_e2e = float(group.get("avg_e2e", 0.0) or 0.0)
        system = str(group["system"])
        system_max_x[system] = max(system_max_x[system], stack_total, avg_e2e)

    system_order: list[str] = []
    for group in groups:
        system = str(group["system"])
        if system not in system_order:
            system_order.append(system)
    if not system_order:
        raise SystemExit("no plot groups")

    thread_order = sorted({int(group.get("threads", 1)) for group in groups})
    y_by_thread = {
        threads: index * row_gap
        for index, threads in enumerate(thread_order)
    }
    y_positions = [y_by_thread[threads] for threads in thread_order]

    fig_w = 7.65 if len(system_order) > 1 else 5.1
    fig_h = max(1.86, 0.78 + len(thread_order) * 0.215)
    fig, axes_obj = plt.subplots(1, len(system_order), figsize=(fig_w, fig_h), sharey=True)
    if len(system_order) == 1:
        axes = [axes_obj]
    else:
        axes = list(axes_obj)

    by_system_thread = {
        (str(group["system"]), int(group.get("threads", 1))): group
        for group in groups
    }

    for system_index, (ax, system) in enumerate(zip(axes, system_order)):
        for threads in thread_order:
            group = by_system_thread.get((system, threads))
            if group is None:
                continue
            y = y_by_thread[threads]
            if group.get("fanout_style") == "split":
                total = draw_horizontal_fanout_split_bar(ax, y, bar_height, group)
            else:
                total = draw_horizontal_segments(
                    ax,
                    0.0,
                    y,
                    bar_height,
                    group["segments"],
                )
            avg_e2e = float(group.get("avg_e2e", 0.0) or 0.0)
            if avg_e2e > 0:
                draw_horizontal_e2e_marker(ax, y, bar_height, avg_e2e)

        ax.set_yticks(y_positions)
        ax.set_yticklabels([str(threads) for threads in thread_order])
        ax.set_xlabel("Average latency (µs)", labelpad=2)
        if system_index == 0:
            ax.set_ylabel("Threads", labelpad=2)
        ax.set_xlim(0, system_max_x[system] * 1.06)
        ax.xaxis.set_major_locator(
            mpl.ticker.MaxNLocator(nbins=4, steps=[1, 2, 2.5, 5, 10])
        )
        ax.set_ylim(min(y_positions, default=0) - 0.24, max(y_positions, default=0) + 0.25)
        ax.grid(axis="x", color="#e2e2e2", linewidth=0.7)
        ax.set_axisbelow(True)
        for spine in ["top", "right"]:
            ax.spines[spine].set_visible(False)
        ax.spines["left"].set_color("#444444")
        ax.spines["bottom"].set_color("#444444")
        ax.tick_params(axis="x", length=3, pad=2)
        ax.tick_params(axis="y", length=0, pad=4)
        subtitle = f"({chr(ord('a') + system_index)}) {system}"
        ax.text(0.5, -0.27, subtitle, transform=ax.transAxes, ha="center", va="top", fontsize=PLOT_FONT_SIZE)

    draw_segment_legend(axes[-1], groups)

    if title:
        fig.text(0.5, 0.01, title, ha="center", va="bottom", fontsize=PLOT_FONT_SIZE)
    fig.subplots_adjust(left=0.075, right=0.765, top=0.975, bottom=0.170, wspace=0.16)
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, bbox_inches="tight", pad_inches=0.015)
    plt.close(fig)


def plot_rf_groups(groups: list[dict[str, object]], out: Path, title: str) -> None:
    configure_style()
    bar_height = 0.18
    row_gap = 0.255

    rf_order = sorted({int(group["rf"]) for group in groups})
    if not rf_order:
        raise SystemExit("no RF groups to plot")
    system_order = sorted(
        {display_system_name(str(group["system"])) for group in groups},
        key=system_sort_key,
    )
    if not system_order:
        raise SystemExit("no systems to plot")

    y_by_system = {
        system: (len(system_order) - 1 - index) * row_gap
        for index, system in enumerate(system_order)
    }
    y_positions = [y_by_system[system] for system in system_order]
    by_rf_system = {
        (int(group["rf"]), display_system_name(str(group["system"]))): group
        for group in groups
    }

    max_x = 0.0
    for group in groups:
        max_x = max(
            max_x,
            group_plot_total(group),
            float(group.get("avg_e2e", 0.0) or 0.0),
        )
    max_x = max(max_x * 1.06, 1.0)

    # Match Experiment 01's per-subplot drawing width (~2.44 in).  Experiment
    # 05 needs a wider canvas because it has left-side method names plus the
    # same right-side legend treatment.
    fig_w = 9.30
    fig_h = max(2.10, 0.58 + len(system_order) * row_gap)
    fig, axes_obj = plt.subplots(1, len(rf_order), figsize=(fig_w, fig_h), sharey=True)
    axes = [axes_obj] if len(rf_order) == 1 else list(axes_obj)

    for axis_index, (ax, rf_value) in enumerate(zip(axes, rf_order)):
        for system in system_order:
            group = by_rf_system.get((rf_value, system))
            if group is None:
                continue
            y = y_by_system[system]
            if group.get("fanout_style") == "split":
                draw_horizontal_fanout_split_bar(ax, y, bar_height, group)
            else:
                draw_horizontal_segments(ax, 0.0, y, bar_height, group["segments"])
            avg_e2e = float(group.get("avg_e2e", 0.0) or 0.0)
            if avg_e2e > 0:
                draw_horizontal_e2e_marker(ax, y, bar_height, avg_e2e)

        ax.set_xlabel("Average latency (µs)", labelpad=2)
        ax.set_xlim(0, max_x)
        ax.xaxis.set_major_locator(
            mpl.ticker.MaxNLocator(nbins=4, steps=[1, 2, 2.5, 5, 10])
        )
        ax.set_ylim(min(y_positions, default=0) - 0.20, max(y_positions, default=0) + 0.20)
        ax.grid(axis="x", color="#e2e2e2", linewidth=0.7)
        ax.set_axisbelow(True)
        for spine in ["top", "right"]:
            ax.spines[spine].set_visible(False)
        ax.spines["left"].set_color("#444444")
        ax.spines["bottom"].set_color("#444444")
        ax.tick_params(axis="x", length=3, pad=2)
        ax.tick_params(axis="y", length=0, pad=4)
        if axis_index == 0:
            ax.set_yticks(y_positions)
            ax.set_yticklabels([plot_system_label(system) for system in system_order])
        else:
            ax.tick_params(axis="y", labelleft=False)
        ax.text(
            0.5,
            -0.255,
            f"({chr(ord('a') + axis_index)}) RF={rf_value}",
            transform=ax.transAxes,
            ha="center",
            va="top",
            fontsize=PLOT_FONT_SIZE,
        )

    draw_segment_legend(axes[-1], groups)
    if title:
        fig.text(0.5, 0.01, title, ha="center", va="bottom", fontsize=PLOT_FONT_SIZE)
        bottom = 0.285
    else:
        bottom = 0.235
    fig.subplots_adjust(left=0.145, right=0.790, top=0.975, bottom=bottom, wspace=0.05)
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, bbox_inches="tight", pad_inches=0.015)
    plt.close(fig)


def plot_operation_groups(groups: list[dict[str, object]], out: Path, title: str) -> None:
    configure_style()
    bar_height = 0.18
    row_gap = 0.255

    operations = [op for op in ["random_write", "random_read"] if any(group.get("operation_kind", "random_write") == op for group in groups)]
    if not operations:
        raise SystemExit("no operation groups to plot")
    rf_order = sorted({int(group["rf"]) for group in groups})
    if len(rf_order) != 1:
        raise SystemExit("operation-panel plot expects exactly one RF")
    system_order = sorted(
        {display_system_name(str(group["system"])) for group in groups},
        key=system_sort_key,
    )
    if not system_order:
        raise SystemExit("no systems to plot")

    y_by_system = {
        system: (len(system_order) - 1 - index) * row_gap
        for index, system in enumerate(system_order)
    }
    y_positions = [y_by_system[system] for system in system_order]
    by_operation_system = {
        (str(group.get("operation_kind", "random_write")), display_system_name(str(group["system"]))): group
        for group in groups
    }

    max_x_by_operation: dict[str, float] = {}
    for group in groups:
        operation = str(group.get("operation_kind", "random_write"))
        max_x_by_operation[operation] = max(
            max_x_by_operation.get(operation, 0.0),
            group_plot_total(group),
            float(group.get("avg_e2e", 0.0) or 0.0),
        )
    max_x_by_operation = {
        operation: max(value * 1.06, 1.0)
        for operation, value in max_x_by_operation.items()
    }

    # Keep the accepted Experiment 05 compact layout unchanged; only the panel
    # dimension changes from RF to operation kind.
    fig_w = 9.30
    fig_h = max(2.10, 0.58 + len(system_order) * row_gap)
    fig, axes_obj = plt.subplots(1, len(operations), figsize=(fig_w, fig_h), sharey=True)
    axes = [axes_obj] if len(operations) == 1 else list(axes_obj)

    for axis_index, (ax, operation) in enumerate(zip(axes, operations)):
        for system in system_order:
            group = by_operation_system.get((operation, system))
            if group is None:
                continue
            y = y_by_system[system]
            if group.get("fanout_style") == "split":
                draw_horizontal_fanout_split_bar(ax, y, bar_height, group)
            else:
                draw_horizontal_segments(ax, 0.0, y, bar_height, group["segments"])
            avg_e2e = float(group.get("avg_e2e", 0.0) or 0.0)
            if avg_e2e > 0:
                draw_horizontal_e2e_marker(ax, y, bar_height, avg_e2e)

        ax.set_xlabel("Average latency (µs)", labelpad=2)
        ax.set_xlim(0, max_x_by_operation.get(operation, 1.0))
        ax.xaxis.set_major_locator(
            mpl.ticker.MaxNLocator(nbins=4, steps=[1, 2, 2.5, 5, 10])
        )
        ax.set_ylim(min(y_positions, default=0) - 0.20, max(y_positions, default=0) + 0.20)
        ax.grid(axis="x", color="#e2e2e2", linewidth=0.7)
        ax.set_axisbelow(True)
        for spine in ["top", "right"]:
            ax.spines[spine].set_visible(False)
        ax.spines["left"].set_color("#444444")
        ax.spines["bottom"].set_color("#444444")
        ax.tick_params(axis="x", length=3, pad=2)
        ax.tick_params(axis="y", length=0, pad=4)
        if axis_index == 0:
            ax.set_yticks(y_positions)
            ax.set_yticklabels([plot_system_label(system) for system in system_order])
        else:
            ax.tick_params(axis="y", labelleft=False)
        ax.text(
            0.5,
            -0.255,
            f"({chr(ord('a') + axis_index)}) {operation_label(operation)}",
            transform=ax.transAxes,
            ha="center",
            va="top",
            fontsize=PLOT_FONT_SIZE,
        )

    draw_segment_legend(axes[-1], groups)
    if title:
        fig.text(0.5, 0.01, title, ha="center", va="bottom", fontsize=PLOT_FONT_SIZE)
        bottom = 0.285
    else:
        bottom = 0.235
    fig.subplots_adjust(left=0.145, right=0.790, top=0.975, bottom=bottom, wspace=0.05)
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, bbox_inches="tight", pad_inches=0.015)
    plt.close(fig)


def write_metrics(path: Path, groups: list[dict[str, object]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    segment_keys: list[str] = list(STANDARD_METRIC_SEGMENT_KEYS)
    branch_keys: list[str] = list(STANDARD_METRIC_BRANCH_KEYS)
    for group in groups:
        for segment in group["segments"]:
            key = str(segment["key"])
            if key not in segment_keys:
                segment_keys.append(key)
        for branch in group.get("branches", []):
            role = str(branch.get("role") or branch.get("label") or "branch")
            for key in [
                f"branch_{role}_offset_us",
                f"branch_{role}_total_us",
            ]:
                if key not in branch_keys:
                    branch_keys.append(key)
            for segment in branch.get("segments", []):
                key = f"branch_{role}_{segment['key']}_us"
                if key not in branch_keys:
                    branch_keys.append(key)
    with path.open("w", newline="") as handle:
        writer = csv.writer(handle, delimiter="\t", lineterminator="\n")
        writer.writerow(
            [
                "system",
                "operation_kind",
                "rf",
                "threads",
                "complete_ops",
                "avg_e2e_us",
                "measured_total_us",
                "plot_visible_total_us",
                "plot_geometry_residual_us",
            ]
            + segment_keys
            + branch_keys
            + [
                "breakdown_method",
                "sync_max_error_us",
                "sync_domains",
                "timing_error_signed_us",
                "timing_error_op_avg_us",
                "blobfs_trace_accepted_requests",
                "blobfs_trace_rejected_requests",
                "blobfs_trace_fallback_events",
                "blobfs_trace_max_child_io_count",
            ]
        )
        for group in groups:
            values = {str(segment["key"]): float(segment["width"]) for segment in group["segments"]}
            measured_total = float(group.get("measured_total", group_plot_total(group)))
            plot_visible_total = float(group.get("plot_visible_total", group_plot_total(group)))
            plot_geometry_residual = float(
                group.get(
                    "plot_geometry_residual_us",
                    measured_total - plot_visible_total,
                )
            )
            branch_values: dict[str, float] = {}
            for branch in group.get("branches", []):
                role = str(branch.get("role") or branch.get("label") or "branch")
                branch_values[f"branch_{role}_offset_us"] = float(branch.get("offset_us", 0.0))
                branch_values[f"branch_{role}_total_us"] = float(branch.get("branch_total_us", 0.0))
                for segment in branch.get("segments", []):
                    branch_values[f"branch_{role}_{segment['key']}_us"] = float(segment["width"])
            writer.writerow(
                [
                    group["system"],
                    group.get("operation_kind", "random_write"),
                    group["rf"],
                    group.get("threads", 1),
                    group["complete_ops"],
                    f"{float(group['avg_e2e']):.3f}",
                    f"{measured_total:.3f}",
                    f"{plot_visible_total:.3f}",
                    f"{plot_geometry_residual:.3f}",
                ]
                + [f"{values.get(key, 0.0):.3f}" for key in segment_keys]
                + [f"{branch_values.get(key, 0.0):.3f}" for key in branch_keys]
                + [
                    group.get("breakdown_method", ""),
                    f"{float(group.get('sync_max_error_us', 0.0)):.3f}",
                    group.get("sync_domains", ""),
                    f"{float(group.get('timing_error_signed_us', 0.0)):.3f}",
                    f"{float(group.get('timing_error_op_avg_us', group.get('timing_error_signed_us', 0.0))):.3f}",
                    group.get("blobfs_trace_accepted_requests", ""),
                    group.get("blobfs_trace_rejected_requests", ""),
                    group.get("blobfs_trace_fallback_events", ""),
                    group.get("blobfs_trace_max_child_io_count", ""),
                ]
            )


def main() -> None:
    args = parse_args()
    if not args.metrics_out and not args.out:
        raise SystemExit("provide --metrics-out for data preparation or --out for plotting")
    if args.metrics_input:
        if args.rf:
            groups = []
            for rf_value in args.rf:
                groups.extend(load_metrics_groups(args.metrics_input, rf_value))
        else:
            groups = load_metrics_groups(args.metrics_input, None)
    else:
        if not args.input:
            raise SystemExit("provide --metrics-input or at least one --input")
        inputs = [parse_input(value) for value in args.input]
        rf_values = args.rf or [3]
        groups = []
        for rf_value in rf_values:
            for system, threads, raw_round in inputs:
                groups.append(
                    load_breakdown(
                        system,
                        raw_round,
                        rf_value,
                        threads,
                        args.operation_kind,
                    )
                )
    normalize_fanout_offsets(groups)
    for group in groups:
        measured_total = float(group.get("measured_total", group_plot_total(group)))
        plot_visible_total = group_plot_total(group)
        group["plot_visible_total"] = plot_visible_total
        group["plot_geometry_residual_us"] = measured_total - plot_visible_total
    validate_plot_groups(groups, args.require_complete_ops)
    if args.metrics_out:
        write_metrics(args.metrics_out, groups)
    if not args.out:
        return
    operation_kinds = {str(group.get("operation_kind", "random_write")) for group in groups}
    if len(operation_kinds) > 1:
        plot_operation_groups(groups, args.out, args.title)
    else:
        plot_rf_groups(groups, args.out, args.title)


if __name__ == "__main__":
    main()

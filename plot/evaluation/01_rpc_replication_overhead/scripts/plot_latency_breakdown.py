#!/usr/bin/env python3
"""Generic ack-durable write latency-breakdown plot for experiment 01."""

from __future__ import annotations

import argparse
import csv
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
}

DIRECTION_MARK_HEIGHT_RATIO = 0.46
DIRECTION_MARK_LINE_W_PT = 1.35
DIRECTION_MARK_PAD_PT = 3.6
PLOT_FONT_SIZE = 11

REPLICA_SEGMENT_STYLE = {
    "entry_rpc_control": ("PN RPC request", PALETTE["entry_control"]),
    "replica1_engine": ("PN KV", PALETTE["primary_engine"]),
    "replica2_rpc_control": ("SN 1 RPC request", PALETTE["replica_rpc_2"]),
    "replica2_request_rpc_control": ("SN 1 RPC request", PALETTE["replica_rpc_2"]),
    "replica2_ack_rpc_control": ("SN 1 RPC response", PALETTE["replica_ack_2"]),
    "replica2_engine": ("SN 1 KV", PALETTE["secondary_engine_2"]),
    "replica3_rpc_control": ("SN 2 RPC request", PALETTE["replica_rpc_3"]),
    "replica3_request_rpc_control": ("SN 2 RPC request", PALETTE["replica_rpc_3"]),
    "replica3_ack_rpc_control": ("SN 2 RPC response", PALETTE["replica_ack_3"]),
    "replica3_engine": ("SN 2 KV", PALETTE["secondary_engine_3"]),
    "ack_rpc_control": ("PN RPC response", PALETTE["ack_control"]),
}

RPC_DIRECTION = {
    "entry_rpc_control": "request",
    "ack_rpc_control": "response",
    "replica2_rpc_control": "request",
    "replica2_request_rpc_control": "request",
    "replica2_ack_rpc_control": "response",
    "replica3_rpc_control": "request",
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
    "ack_rpc_control",
]

FORBIDDEN_CASSANDRA_ROUND_TRIP_COLUMNS = (
    "branch_secondary_1_replica2_rpc_round_trip_control_us",
    "branch_secondary_2_replica3_rpc_round_trip_control_us",
)
LATENCY_CLOSURE_ABS_TOL_US = 50.0
LATENCY_CLOSURE_REL_TOL = 0.125
CASSANDRA_FAMILY_SYSTEMS = {"Cassandra", "DEPART"}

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
    "client_reply": {"source": "ycsb_client", "role": "client", "event": "client_reply"},
    "repl_forward_head": {"source": "replicator", "event": "replicator_forward_head"},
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
    "tail_put": {"source": "db_node", "role": "tail", "event": "server_put"},
    "tail_reply": {"source": "db_node", "role": "tail", "event": "server_tail_reply"},
    "client_operation": {"source": "ycsb_client", "role": "client", "event": "client_operation"},
}

RUBBLE_ENHANCED_GAPS = {
    ("client_send", "repl_receive"): ("client_to_repl_rpc", "Client->repl RPC", PALETTE["rpc"]),
    ("repl_receive", "repl_forward_head"): ("repl_queue", "Repl queue", PALETTE["queue"]),
    ("repl_forward_head", "head_receive"): ("repl_to_head_rpc", "Repl->head RPC", PALETTE["rpc"]),
    ("head_receive", "head_put"): ("head_queue", "Head queue", PALETTE["queue"]),
    ("head_put", "head_forward"): ("head_post_put", "Head post-put", PALETTE["queue"]),
    ("head_forward", "middle_receive"): ("head_to_middle_rpc", "Head->middle RPC", PALETTE["rpc"]),
    ("head_forward", "tail_receive"): ("head_to_tail_rpc", "Head->tail RPC", PALETTE["rpc"]),
    ("middle_receive", "middle_put"): ("middle_queue", "Middle queue", PALETTE["queue"]),
    ("middle_put", "middle_forward"): ("middle_post_put", "Middle post-put", PALETTE["queue"]),
    ("middle_forward", "tail_receive"): ("middle_to_tail_rpc", "Middle->tail RPC", PALETTE["rpc"]),
    ("tail_receive", "tail_put"): ("tail_queue", "Tail queue", PALETTE["queue"]),
    ("tail_put", "tail_reply"): ("tail_post_put", "Tail post-put", PALETTE["queue"]),
    ("tail_reply", "repl_tail_reply_receive"): ("tail_to_repl_rpc", "Tail->repl RPC", PALETTE["rpc"]),
    ("repl_tail_reply_receive", "repl_reply_to_client"): (
        "repl_reply_queue",
        "Repl reply queue",
        PALETTE["queue"],
    ),
    ("repl_reply_to_client", "client_reply"): (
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
        action="append",
        default=[],
        type=Path,
        help="Plot-ready latency-breakdown TSV, usually from paper_current/.",
    )
    parser.add_argument("--rf", type=int, required=True, help="RF for this figure.")
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--metrics-out", type=Path)
    parser.add_argument(
        "--require-complete-ops",
        type=int,
        default=0,
        help="Fail unless every plotted row has this complete_ops value.",
    )
    parser.add_argument("--title", default="")
    return parser.parse_args()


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
    """Classify fan-out branch offsets as request-side RPC work."""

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


def load_metrics_groups(path: Path, expected_rf: int) -> list[dict[str, object]]:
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
            segments = [
                segment
                for segment in [
                    segment_from_metrics("entry_rpc_control", row, "entry_rpc_control"),
                    segment_from_metrics("ack_rpc_control", row, "ack_rpc_control"),
                ]
                if segment is not None
            ]
            branches = [
                branch_from_metrics(
                    row,
                    "primary",
                    "PN",
                    [
                        ("entry_rpc_control", "branch_primary_entry_rpc_control_us"),
                        ("replica1_engine", "branch_primary_replica1_engine_us"),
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
                        (
                            "replica3_ack_rpc_control",
                            "branch_secondary_2_replica3_ack_rpc_control_us",
                        ),
                    ],
                ),
            ][:expected_rf]
            branches = [
                branch
                for branch in branches
                if branch["segments"] and float(branch.get("branch_total_us", 0.0)) > 0
            ]
            group = {
                "system": row["system"],
                "rf": row_int(row, "rf", expected_rf),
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
                "fanout_style": "split",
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
    seen: dict[tuple[str, int], dict[str, object]] = {}
    for group in groups:
        system = str(group.get("system", ""))
        threads = int(group.get("threads", 1))
        key = (system, threads)
        if key in seen:
            raise SystemExit(
                f"duplicate Experiment 01 latency-breakdown row for system={system} "
                f"threads={threads}"
            )
        seen[key] = group
        if require_complete_ops > 0:
            complete_ops = int(group.get("complete_ops", 0))
            if complete_ops != require_complete_ops:
                raise SystemExit(
                    f"{system} threads={threads}: complete_ops={complete_ops}, "
                    f"expected {require_complete_ops}"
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
    source = str(row.get("source") or "")
    domain = str(row.get("clock_domain") or "")
    if (
        source == "ycsb_client"
        or source == "replicator"
        or domain.startswith("ycsb_client:")
        or domain.startswith("replicator:")
    ):
        return float(value)
    offset = offsets.get(domain)
    if offset is None:
        return None
    return float(value - int(offset.get("offset_to_client_ns_i", 0)))


def row_ref_span_us(
    row: dict[str, object], offsets: dict[str, dict[str, object]]
) -> tuple[float, float] | None:
    start_ns = row_ref_time_ns(row, "start_ns", offsets)
    end_ns = row_ref_time_ns(row, "end_ns", offsets)
    if start_ns is None or end_ns is None:
        return None
    return start_ns / 1000.0, end_ns / 1000.0


def average(values: list[float]) -> float:
    return statistics.mean(values) if values else 0.0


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
            "PN RPC request",
            PALETTE["entry_control"],
            [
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
            "PN RPC response",
            PALETTE["ack_control"],
            [
                "tail_post_put",
                "tail_reply",
                "tail_to_repl_rpc",
                "repl_reply_queue",
                "repl_reply_to_client",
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
        ("head_forward", True, "Head forward", PALETTE["rpc"]),
    ]
    if has_middle:
        sequence.extend(
            [
                ("middle_receive", False, "", ""),
                ("middle_put", True, "Middle WAL+mem", PALETTE["secondary_wal_mem"]),
                ("middle_forward", True, "Middle forward", PALETTE["rpc"]),
            ]
        )
    sequence.extend(
        [
            ("tail_receive", False, "", ""),
            ("tail_put", True, "Tail WAL+mem", PALETTE["secondary_wal_mem"]),
            ("tail_reply", True, "Tail ack send", PALETTE["reply"]),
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

        e2e_us = max(event_spans["client_operation"][1] - event_spans["client_operation"][0], 0.0)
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


def aggregate_rubbledb(system: str, raw_round: Path, expected_rf: int) -> dict[str, object]:
    metadata = read_kv_file(raw_round / "client" / "round.env")
    rf_value = int(metadata.get("replication_factor", expected_rf))
    if rf_value != expected_rf:
        raise SystemExit(f"{system}: raw round RF={rf_value}, expected RF={expected_rf}")

    rows = read_breakdown_rows(raw_round)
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
        return enhanced

    segment_order = [
        ("client_send", "Client submit", PALETTE["client"]),
        ("repl_forward_head", "Replicator dispatch", PALETTE["coord"]),
        ("head_put", "Head WAL+mem", PALETTE["primary_wal_mem"]),
        ("head_forward", "Head to next RPC", PALETTE["rpc"]),
    ]
    if has_middle:
        segment_order.extend(
            [
                ("middle_put", "Middle WAL+mem", PALETTE["secondary_wal_mem"]),
                ("middle_forward", "Middle to tail RPC", PALETTE["rpc"]),
            ]
        )
    segment_order.extend(
        [
            ("tail_put", "Tail WAL+mem", PALETTE["secondary_wal_mem"]),
            ("tail_reply", "Tail ack", PALETTE["reply"]),
        ]
    )
    required = [key for key, _, _ in segment_order] + ["client_operation"]

    complete: list[dict[str, float]] = []
    for op_id, op_rows in by_op.items():
        values: dict[str, float] = {"op_id": float(op_id)}
        for key in required:
            durations = event_durations(op_rows, RUBBLE_EVENT_SPECS[key])
            if durations:
                values[key] = sum(durations)
        if not all(key in values for key in required):
            continue
        measured = sum(values[key] for key, _, _ in segment_order)
        values["residual"] = max(values["client_operation"] - measured, 0.0)
        complete.append(values)

    if not complete:
        raise SystemExit(f"{system}: no complete RubbleDB breakdown operations found")

    detailed_avgs = {
        key: average([item.get(key, 0.0) for item in complete])
        for key, _, _ in segment_order
    }
    detailed_avgs["residual"] = average([item["residual"] for item in complete])
    avg_segments = []
    for key, label, color, source_keys in rubbledb_generic_segment_defs(has_middle):
        width = sum(detailed_avgs.get(source_key, 0.0) for source_key in source_keys)
        if width <= 0:
            continue
        avg_segments.append(make_segment(key, label, width, color))
    avg_e2e = average([item["client_operation"] for item in complete])
    measured_total = sum(float(segment["width"]) for segment in avg_segments)
    if measured_total <= 0:
        avg_segments.append(
            make_segment(
                "measured_local_path",
                "Measured local path",
                sum(detailed_avgs.get(key, 0.0) for key, _, _ in segment_order),
                PALETTE["entry_control"],
            )
        )
        measured_total = sum(float(segment["width"]) for segment in avg_segments)
    if measured_total <= 0:
        avg_segments.append(
            make_segment(
                "rpc_control_residual",
                "RPC residual",
                detailed_avgs["residual"],
                PALETTE["residual"],
            )
        )
        measured_total = sum(float(segment["width"]) for segment in avg_segments)
    timing_error_signed_us = avg_e2e - measured_total
    if measured_total <= 0 and detailed_avgs["residual"] > 0:
        timing_error_signed_us = detailed_avgs["residual"]
    if measured_total <= 0:
        measured_total = avg_e2e - timing_error_signed_us

    return {
        "system": system,
        "rf": rf_value,
        "complete_ops": len(complete),
        "avg_e2e": avg_e2e,
        "measured_total": measured_total,
        "segments": avg_segments,
        "branches": [],
        "fanout_us": None,
        "metadata": metadata,
        "breakdown_method": "duration_only",
        "sync_max_error_us": 0.0,
        "sync_domains": "",
        "timing_error_signed_us": timing_error_signed_us,
    }


def cassandra_round_metadata(
    raw_root: Path, baseline: str, expected_rf: int, expected_threads: int | None = None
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
        if phases and phases != ["load"]:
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


def read_cassandra_breakdown_rows(raw_root: Path, round_name: str) -> list[dict[str, object]]:
    rows: list[dict[str, object]] = []
    for path in cassandra_round_files(raw_root, round_name, "breakdown/*.tsv"):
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


def require_ptp_realtime_domain(row: dict[str, object], label: str) -> None:
    domain = str(row.get("clock_domain") or "")
    if not domain.startswith("ptp_realtime:"):
        raise SystemExit(
            f"{label}: formal Experiment 01 tracing requires synchronized "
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


def row_extra_fields(row: dict[str, object]) -> dict[str, str]:
    fields: dict[str, str] = {}
    for item in str(row.get("extra") or "").split():
        if "=" not in item:
            continue
        key, value = item.split("=", 1)
        fields[key.strip()] = value.strip()
    return fields


def row_extra_has_operation(row: dict[str, object], operation: str) -> bool:
    extra = str(row.get("extra") or "")
    needle = f"OPERATION={operation.upper()}"
    return needle in extra.upper()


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


def cassandra_client_sample_latencies(rows: list[dict[str, object]], operation: str = "INSERT") -> list[float]:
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


def aggregate_cassandra_family(
    system: str,
    raw_root: Path,
    expected_rf: int,
    expected_threads: int | None = None,
) -> dict[str, object]:
    baseline = system.lower()
    metadata, round_name = cassandra_round_metadata(raw_root, baseline, expected_rf, expected_threads)
    rf_value = int(metadata.get("replication_factor", expected_rf))
    rows = read_cassandra_breakdown_rows(raw_root, round_name)
    if not rows:
        raise SystemExit(f"{system}: no Cassandra-family breakdown rows found for round={round_name}")

    client_sample_latencies = cassandra_client_sample_latencies(rows, "INSERT")
    client_by_op_key, client_by_send_ns = cassandra_client_operation_indexes(rows, "INSERT")
    avg_e2e = (
        average(client_sample_latencies)
        if client_sample_latencies
        else cassandra_avg_insert_latency(raw_root, round_name)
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
        for branch in display_branches.values():
            branch_total_us = float(branch["branch_total_us"])
            branch["offset_us"] = 0.0
            if not branch.get("split_rpc"):
                branch["engine_us"] = float(branch.get("raw_engine_us", branch["engine_us"]))
                branch["rpc_control_us"] = max(branch_total_us - float(branch["engine_us"]), 0.0)
                branch["display_branch_total_us"] = branch_total_us
                branch["end_from_entry_us"] = branch_total_us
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

    display_roles = ["primary"] + [f"secondary_{index}" for index in range(1, expected_rf)]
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
    measured_total = average([float(item["measured_us"]) for item in complete])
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
    op_errors = [avg_e2e - measured_total]
    critical_counts = {
        role: sum(1 for item in complete if item["critical_role"] == role)
        for role in display_roles
    }
    sync_domains = "ptp_realtime_mutation" if split_fraction >= 0.999 else ""
    if frontend_trace_fraction >= 0.999:
        sync_domains = ",".join(value for value in [sync_domains, "ptp_realtime_cql"] if value)
    timing_error_signed_us = avg_e2e - measured_total
    validate_cassandra_latency_closure(system, avg_e2e, measured_total)
    return {
        "system": system,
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


def brpc_round_name(expected_threads: int | None) -> str | None:
    if expected_threads is None:
        return None
    return f"brpc_rocksdb_threads-{expected_threads}"


def row_has_path_component(row: dict[str, object], component: str) -> bool:
    path_text = str(row.get("__path", "")).replace("\\", "/")
    return f"/{component}/" in f"/{path_text}/"


def aggregate_brpc_rocksdb(
    system: str,
    raw_root: Path,
    expected_rf: int,
    expected_threads: int | None = None,
) -> dict[str, object]:
    selected_root = raw_root
    round_name = brpc_round_name(expected_threads)
    if round_name is not None and raw_root.name == round_name:
        selected_root = raw_root
    rows = read_breakdown_rows(selected_root)
    if round_name is not None and raw_root.name != round_name:
        rows = [
            row
            for row in rows
            if row_has_path_component(row, round_name)
        ]
    if not rows:
        if round_name is None:
            raise SystemExit(f"{system}: no bRPC+RocksDB breakdown rows found under {raw_root}")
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
        fanout_row = brpc_first_event(op_rows, "primary_fanout_start", "primary", "brpc_rocksdb")
        if (
            client_send is None
            or client_return is None
            or client_op is None
            or primary_kv is None
            or primary_response is None
            or fanout_row is None
        ):
            continue

        avg_e2e = float(client_op.get("duration_us", 0.0))
        client_send_ns = ptp_ns(client_send, "end_ns", f"{system}: client_send")
        client_return_ns = ptp_ns(client_return, "end_ns", f"{system}: client_return")
        primary_kv_start_ns = ptp_ns(primary_kv, "start_ns", f"{system}: primary_kv_path")
        primary_kv_end_ns = ptp_ns(primary_kv, "end_ns", f"{system}: primary_kv_path")
        fanout_start_ns = ptp_ns(fanout_row, "end_ns", f"{system}: primary_fanout_start")
        ptp_ns(primary_response, "end_ns", f"{system}: primary_response_ready")
        primary_engine = positive_delta_us(primary_kv_end_ns, primary_kv_start_ns)
        if primary_engine <= 0.0:
            continue

        entry_us = positive_delta_us(fanout_start_ns, client_send_ns)
        branch_values: dict[str, dict[str, float]] = {
            "primary": {
                "offset_us": positive_delta_us(primary_kv_start_ns, fanout_start_ns),
                "request_rpc_us": 0.0,
                "engine_us": primary_engine,
                "ack_rpc_us": 0.0,
                "branch_total_us": positive_delta_us(primary_kv_end_ns, fanout_start_ns),
            }
        }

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

        display_roles = ["primary"] + [f"secondary_{index}" for index in range(1, expected_rf)]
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
        ack_us = positive_delta_us(client_return_ns, fanout_end_ns)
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

    display_roles = ["primary"] + [f"secondary_{index}" for index in range(1, expected_rf)]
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


def load_breakdown(
    system: str,
    raw_round: Path,
    expected_rf: int,
    expected_threads: int | None = None,
) -> dict[str, object]:
    metadata = read_first_round_env(raw_round)
    baseline = metadata.get("baseline", "").lower() or system.lower()
    if baseline == "rubbledb" or system.lower() == "rubbledb":
        return aggregate_rubbledb(system, raw_round, expected_rf)
    if baseline in {"cassandra", "depart"} or system.lower() in {"cassandra", "depart"}:
        return aggregate_cassandra_family(system, raw_round, expected_rf, expected_threads)
    if baseline in {"brpc_rocksdb", "brpc+rocksdb"} or system.lower() in {
        "brpc_rocksdb",
        "brpc+rocksdb",
        "brpc rocksdb",
        "kvs with rpc over rdma",
    }:
        return aggregate_brpc_rocksdb(system, raw_round, expected_rf, expected_threads)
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
    y0 = 0.92
    dy = 0.092
    swatch_w = 0.104
    swatch_h = 0.061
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
    entry = next(
        (segment for segment in group["segments"] if segment["key"] == "entry_rpc_control"),
        None,
    )
    ack = next(
        (segment for segment in group["segments"] if segment["key"] == "ack_rpc_control"),
        None,
    )
    entry_width = float(entry["width"]) if entry else 0.0
    ack_width = float(ack["width"]) if ack else 0.0

    if entry is not None and entry_width > 0:
        draw_horizontal_segments(
            ax,
            0.0,
            y,
            height,
            [entry],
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
    branch_left = entry_width
    branch_right = branch_left
    top = y + height / 2
    for index, branch in enumerate(ordered_branches):
        branch_y = top - branch_height / 2 - index * branch_height
        end_x = draw_horizontal_segments(
            ax,
            branch_left,
            branch_y,
            branch_height,
            list(branch["segments"]),
        )
        branch_right = max(branch_right, end_x)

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
        entry = sum(
            float(segment["width"])
            for segment in group["segments"]
            if segment["key"] == "entry_rpc_control"
        )
        ack = sum(
            float(segment["width"])
            for segment in group["segments"]
            if segment["key"] == "ack_rpc_control"
        )
        branch_total = max(
            (
                sum(float(segment["width"]) for segment in branch["segments"])
                for branch in group.get("branches", [])
            ),
            default=0.0,
        )
        return entry + branch_total + ack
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


def write_metrics(path: Path, groups: list[dict[str, object]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    segment_keys: list[str] = []
    branch_keys: list[str] = []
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
                ]
            )


def main() -> None:
    args = parse_args()
    groups: list[dict[str, object]] = []
    for metrics_input in args.metrics_input:
        groups.extend(load_metrics_groups(metrics_input, args.rf))
    if args.input:
        inputs = [parse_input(value) for value in args.input]
        groups.extend(
            load_breakdown(system, raw_round, args.rf, threads)
            for system, threads, raw_round in inputs
        )
    if not groups:
        raise SystemExit("provide --metrics-input or at least one --input")
    normalize_fanout_offsets(groups)
    for group in groups:
        measured_total = float(group.get("measured_total", group_plot_total(group)))
        plot_visible_total = group_plot_total(group)
        group["plot_visible_total"] = plot_visible_total
        group["plot_geometry_residual_us"] = measured_total - plot_visible_total
    validate_plot_groups(groups, args.require_complete_ops)
    if args.metrics_out:
        write_metrics(args.metrics_out, groups)
    plot_groups(groups, args.out, args.title)


if __name__ == "__main__":
    main()

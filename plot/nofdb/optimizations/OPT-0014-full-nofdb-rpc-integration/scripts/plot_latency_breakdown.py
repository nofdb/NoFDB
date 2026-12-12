#!/usr/bin/env python3
"""Plot sampled full NoFDB RPC latency breakdown with NoF replica branches."""

from __future__ import annotations

import argparse
import csv
import statistics
from collections import Counter, defaultdict
from pathlib import Path

import matplotlib as mpl
import matplotlib.pyplot as plt
from matplotlib.patches import Polygon, Rectangle


COLORS = {
    "rpc_request": "#d67882",
    "rpc_response": "#d67882",
    "owner_kv": "#4f9b65",
    "replica0": "#0f5c99",
    "replica1": "#2f84bd",
    "replica2": "#76bde0",
    "e2e": "#202020",
    "grid": "#e1e1e1",
    "direction_mark": "#58534d",
}

BRANCH_FIELDS = [
    ("nof_replica0_io_us", "nof_replica0_node", "replica0",
     "1st NVMe-oF replica"),
    ("nof_replica1_io_us", "nof_replica1_node", "replica1",
     "2nd NVMe-oF replica"),
    ("nof_replica2_io_us", "nof_replica2_node", "replica2",
     "3rd NVMe-oF replica"),
]

ORDERED_BRANCH_FIELDS = [
    ("nof_replica_order1_io_us", "replica0", "1st NVMe-oF replica"),
    ("nof_replica_order2_io_us", "replica1", "2nd NVMe-oF replica"),
    ("nof_replica_order3_io_us", "replica2", "3rd NVMe-oF replica"),
]


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw-round", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument("--metrics-out", type=Path)
    parser.add_argument(
        "--title",
        default="(a) NoFDB full-server RF=3 write latency breakdown",
    )
    return parser.parse_args()


def read_tsv(path: Path) -> list[dict[str, str]]:
    with path.open(newline="") as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def as_float(row: dict[str, str], field: str) -> float:
    try:
        return float(row.get(field, "") or 0.0)
    except ValueError:
        return 0.0


def as_int(row: dict[str, str], field: str, default: int = -1) -> int:
    try:
        return int(row.get(field, "") or default)
    except ValueError:
        return default


def mean(values: list[float]) -> float:
    return statistics.fmean(values) if values else 0.0


def common_node(rows: list[dict[str, str]], field: str) -> int:
    counter: Counter[int] = Counter()
    for row in rows:
        node = as_int(row, field)
        if node >= 0:
            counter[node] += 1
    return counter.most_common(1)[0][0] if counter else -1


def calibrated_rpc_split(row: dict[str, str]) -> dict[str, float] | None:
    try:
        client_send = int(row.get("client_send_ns", "") or 0)
        server_receive = int(row.get("server_receive_ns", "") or 0)
        server_reply = int(row.get("server_reply_ns", "") or 0)
        client_done = int(row.get("client_done_ns", "") or 0)
    except ValueError:
        return None
    if min(client_send, server_receive, server_reply, client_done) <= 0:
        return None
    if server_reply < server_receive or client_done < client_send:
        return None

    # Map server wall-clock events into the client clock domain with the
    # standard four-timestamp midpoint estimator. CloudLab node wall clocks can
    # drift by hundreds of microseconds, so plotting raw cross-node subtraction
    # would make RPC request/response larger than the end-to-end latency.
    offset_ns = (
        (server_receive - client_send) + (server_reply - client_done)
    ) / 2.0
    request_us = max((server_receive - offset_ns - client_send) / 1000.0, 0.0)
    response_us = max((client_done - (server_reply - offset_ns)) / 1000.0, 0.0)
    return {
        "rpc_request_us": request_us,
        "rpc_response_us": response_us,
        "avg_e2e_us": (client_done - client_send) / 1000.0,
        "client_server_span_us": (server_reply - server_receive) / 1000.0,
        "rpc_clock_offset_us": offset_ns / 1000.0,
        "rpc_split_error_bound_us": max(
            ((client_done - client_send) - (server_reply - server_receive))
            / 2000.0,
            0.0,
        ),
        "rpc_direct_request_us": max(
            (server_receive - client_send) / 1000.0,
            0.0,
        ),
        "rpc_direct_response_us": max(
            (client_done - server_reply) / 1000.0,
            0.0,
        ),
    }


def collect_server_rows(raw_round: Path) -> dict[str, list[dict[str, str]]]:
    rows: dict[str, list[dict[str, str]]] = defaultdict(list)
    for path in sorted(raw_round.rglob("server_*/breakdown/*.tsv")):
        for row in read_tsv(path):
            if row.get("status") == "ok":
                rows[row.get("transport", "unknown")].append(row)
    return rows


def collect_client_rows(raw_round: Path) -> dict[str, list[dict[str, str]]]:
    rows: dict[str, list[dict[str, str]]] = defaultdict(list)
    for path in sorted(raw_round.rglob("client/*.client_latency.tsv")):
        for row in read_tsv(path):
            if row.get("status") == "0":
                rows[row.get("transport", "unknown")].append(row)
    return rows


def row_nof_critical_us(row: dict[str, str]) -> float:
    explicit = as_float(row, "nof_replica_critical_us")
    if explicit > 0:
        return explicit
    branch_values = row_raw_branch_values(row)
    return max(branch_values, default=0.0)


def row_raw_branch_values(row: dict[str, str]) -> list[float]:
    return [as_float(row, field) for field, _, _, _ in BRANCH_FIELDS]


def row_ordered_branch_values(row: dict[str, str]) -> list[float]:
    values = row_raw_branch_values(row)
    values = [value for value in values if value > 0.0]
    values.sort()
    while len(values) < len(ORDERED_BRANCH_FIELDS):
        values.insert(0, 0.0)
    return values[-len(ORDERED_BRANCH_FIELDS):]


def row_trace_id(row: dict[str, str]) -> int:
    if "trace_id" not in row:
        return 0
    try:
        value = int(row.get("trace_id", "") or 0)
    except ValueError:
        value = 0
    if value > 0:
        return value
    return 0


def join_client_server_rows(
    server: list[dict[str, str]],
    client: list[dict[str, str]],
) -> list[tuple[dict[str, str], dict[str, str]]]:
    by_trace: dict[int, list[tuple[int, dict[str, str]]]] = defaultdict(list)
    for index, row in enumerate(server):
        trace_id = row_trace_id(row)
        if trace_id > 0:
            by_trace[trace_id].append((index, row))

    joined: list[tuple[dict[str, str], dict[str, str]]] = []
    used: set[int] = set()
    for client_row in client:
        trace_id = row_trace_id(client_row)
        if trace_id <= 0:
            continue
        candidates = by_trace.get(trace_id, [])
        chosen: tuple[int, dict[str, str]] | None = None
        for candidate in candidates:
            index, server_row = candidate
            if index in used:
                continue
            if (server_row.get("op") == client_row.get("op") and
                    server_row.get("key_hash") == client_row.get("key_hash")):
                chosen = candidate
                break
        if chosen is None:
            for candidate in candidates:
                index, _ = candidate
                if index not in used:
                    chosen = candidate
                    break
        if chosen is None:
            continue
        used.add(chosen[0])
        joined.append((client_row, chosen[1]))
    return joined


def joined_records(
    server: list[dict[str, str]],
    client: list[dict[str, str]],
) -> list[dict[str, float | dict[str, str]]]:
    records: list[dict[str, float | dict[str, str]]] = []
    for client_row, server_row in join_client_server_rows(server, client):
        split = calibrated_rpc_split(client_row)
        if split is None:
            continue
        server_total = as_float(server_row, "server_total_us")
        nof_critical = row_nof_critical_us(server_row)
        explicit_owner = as_float(server_row, "owner_kv_us")
        owner = explicit_owner if explicit_owner > 0 else max(
            0.0, server_total - nof_critical
        )
        measured_total = (
            split["rpc_request_us"] + owner + nof_critical +
            split["rpc_response_us"]
        )
        order_values = row_ordered_branch_values(server_row)
        record: dict[str, float | dict[str, str]] = {
            "client_row": client_row,
            "server_row": server_row,
            "avg_e2e_us": split["avg_e2e_us"],
            "server_total_us": server_total,
            "rpc_request_us": split["rpc_request_us"],
            "owner_kv_internal_us": owner,
            "rpc_response_us": split["rpc_response_us"],
            "client_server_span_us": split["client_server_span_us"],
            "rpc_clock_offset_us": split["rpc_clock_offset_us"],
            "rpc_split_error_bound_us": split["rpc_split_error_bound_us"],
            "rpc_direct_request_us": split["rpc_direct_request_us"],
            "rpc_direct_response_us": split["rpc_direct_response_us"],
            "nof_replica_critical_us": nof_critical,
            "nof_replica_spread_us": as_float(server_row, "nof_replica_spread_us"),
            "measured_total_us": measured_total,
            "timing_error_signed_us": split["avg_e2e_us"] - measured_total,
        }
        for index, (field, _, _) in enumerate(ORDERED_BRANCH_FIELDS):
            record[field] = order_values[index]
        records.append(record)
    return records


def build_metrics(raw_round: Path) -> list[dict[str, object]]:
    server_rows = collect_server_rows(raw_round)
    client_rows = collect_client_rows(raw_round)
    transport_order = {"tcp": 0, "rdma": 1}
    transports = sorted(
        set(server_rows) | set(client_rows),
        key=lambda item: (transport_order.get(item, 99), item),
    )
    metrics: list[dict[str, object]] = []
    for transport in transports:
        server = server_rows.get(transport, [])
        client = client_rows.get(transport, [])
        joined = joined_records(server, client)
        if joined:
            joined_server = [
                item["server_row"] for item in joined
                if isinstance(item.get("server_row"), dict)
            ]
            row: dict[str, object] = {
                "system": "NoFDB",
                "transport": transport,
                "rf": 3,
                "complete_ops": len(joined),
                "server_samples": len(server),
                "client_samples": len(client),
                "joined_samples": len(joined),
                "join_rate": len(joined) / len(client) if client else 0.0,
                "breakdown_method": (
                    "per_request_trace_join_midpoint_calibrated_rpc_split"
                ),
                "avg_e2e_us": mean([
                    float(item["avg_e2e_us"]) for item in joined
                ]),
                "server_total_us": mean([
                    float(item["server_total_us"]) for item in joined
                ]),
                "rpc_request_us": mean([
                    float(item["rpc_request_us"]) for item in joined
                ]),
                "owner_kv_internal_us": mean([
                    float(item["owner_kv_internal_us"]) for item in joined
                ]),
                "rpc_response_us": mean([
                    float(item["rpc_response_us"]) for item in joined
                ]),
                "client_server_span_us": mean([
                    float(item["client_server_span_us"]) for item in joined
                ]),
                "rpc_clock_offset_us": mean([
                    float(item["rpc_clock_offset_us"]) for item in joined
                ]),
                "rpc_split_error_bound_us": mean([
                    float(item["rpc_split_error_bound_us"]) for item in joined
                ]),
                "rpc_direct_request_us": mean([
                    float(item["rpc_direct_request_us"]) for item in joined
                ]),
                "rpc_direct_response_us": mean([
                    float(item["rpc_direct_response_us"]) for item in joined
                ]),
                "nof_replica_count": int(round(mean([
                    as_float(item, "nof_replica_count")
                    for item in joined_server
                ]))) if joined_server else 0,
                "nof_replica_critical_us": mean([
                    float(item["nof_replica_critical_us"]) for item in joined
                ]),
                "nof_replica_spread_us": mean([
                    float(item["nof_replica_spread_us"]) for item in joined
                ]),
                "measured_total_us": mean([
                    float(item["measured_total_us"]) for item in joined
                ]),
                "timing_error_signed_us": mean([
                    float(item["timing_error_signed_us"]) for item in joined
                ]),
            }
            for field, node_field, _, _ in BRANCH_FIELDS:
                row[field] = mean([
                    as_float(item, field) for item in joined_server
                ])
                row[node_field] = common_node(joined_server, node_field)
            for field, _, _ in ORDERED_BRANCH_FIELDS:
                row[field] = mean([
                    float(item[field]) for item in joined
                ])
            metrics.append(row)
            continue

        server_total = mean(
            [as_float(item, "server_total_us") for item in server]
        )
        calibrated_client = [
            split for item in client
            if (split := calibrated_rpc_split(item)) is not None
        ]
        if calibrated_client:
            client_total = mean([
                item["avg_e2e_us"] for item in calibrated_client
            ])
            rpc_request = mean([
                item["rpc_request_us"] for item in calibrated_client
            ])
            rpc_response = mean([
                item["rpc_response_us"] for item in calibrated_client
            ])
            client_server_span = mean([
                item["client_server_span_us"] for item in calibrated_client
            ])
            rpc_clock_offset = mean([
                item["rpc_clock_offset_us"] for item in calibrated_client
            ])
            rpc_split_error_bound = mean([
                item["rpc_split_error_bound_us"] for item in calibrated_client
            ])
            rpc_direct_request = mean([
                item["rpc_direct_request_us"] for item in calibrated_client
            ])
            rpc_direct_response = mean([
                item["rpc_direct_response_us"] for item in calibrated_client
            ])
            breakdown_method = "four_timestamp_midpoint_calibrated_rpc_split"
        else:
            client_total = mean(
                [as_float(item, "client_total_us") for item in client]
            )
            rpc_request = mean([
                as_float(item, "rpc_request_us") for item in client
            ])
            rpc_response = mean([
                as_float(item, "rpc_response_us") for item in client
            ])
            client_server_span = 0.0
            rpc_clock_offset = 0.0
            rpc_split_error_bound = 0.0
            rpc_direct_request = rpc_request
            rpc_direct_response = rpc_response
            breakdown_method = (
                "four_timestamp_rpc_split" if client else
                "missing_client_rpc_timestamps"
            )
        branch_means = {
            field: mean([as_float(item, field) for item in server])
            for field, _, _, _ in BRANCH_FIELDS
        }
        ordered_rows = [row_ordered_branch_values(item) for item in server]
        ordered_branch_means = {}
        for index, (field, _, _) in enumerate(ORDERED_BRANCH_FIELDS):
            ordered_branch_means[field] = mean([
                item[index] for item in ordered_rows
            ])
        nof_critical = mean([row_nof_critical_us(item) for item in server])
        owner_values = []
        for item in server:
            explicit_owner = as_float(item, "owner_kv_us")
            if explicit_owner > 0:
                owner_values.append(explicit_owner)
                continue
            item_server_total = as_float(item, "server_total_us")
            item_critical = row_nof_critical_us(item)
            owner_values.append(
                max(0.0, item_server_total - item_critical)
            )
        owner_kv_internal = mean(owner_values)
        row: dict[str, object] = {
            "system": "NoFDB",
            "transport": transport,
            "rf": 3,
            "complete_ops": min(len(server), len(client)),
            "server_samples": len(server),
            "client_samples": len(client),
            "joined_samples": 0,
            "join_rate": 0.0,
            "breakdown_method": breakdown_method,
            "avg_e2e_us": client_total,
            "server_total_us": server_total,
            "rpc_request_us": rpc_request,
            "owner_kv_internal_us": owner_kv_internal,
            "rpc_response_us": rpc_response,
            "client_server_span_us": client_server_span,
            "rpc_clock_offset_us": rpc_clock_offset,
            "rpc_split_error_bound_us": rpc_split_error_bound,
            "rpc_direct_request_us": rpc_direct_request,
            "rpc_direct_response_us": rpc_direct_response,
            "nof_replica_count": int(round(mean([
                as_float(item, "nof_replica_count") for item in server
            ]))) if server else 0,
            "nof_replica_critical_us": nof_critical,
            "nof_replica_spread_us": mean([
                as_float(item, "nof_replica_spread_us") for item in server
            ]),
        }
        for field, node_field, _, _ in BRANCH_FIELDS:
            row[field] = branch_means[field]
            row[node_field] = common_node(server, node_field)
        for field, _, _ in ORDERED_BRANCH_FIELDS:
            row[field] = ordered_branch_means[field]
        row["measured_total_us"] = (
            rpc_request + owner_kv_internal + nof_critical + rpc_response
        )
        row["timing_error_signed_us"] = client_total - float(row["measured_total_us"])
        metrics.append(row)
    return metrics


def write_metrics(path: Path, metrics: list[dict[str, object]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fields = [
        "system",
        "transport",
        "rf",
        "complete_ops",
        "server_samples",
        "client_samples",
        "joined_samples",
        "join_rate",
        "breakdown_method",
        "avg_e2e_us",
        "server_total_us",
        "rpc_request_us",
        "owner_kv_internal_us",
        "rpc_response_us",
        "client_server_span_us",
        "rpc_clock_offset_us",
        "rpc_split_error_bound_us",
        "rpc_direct_request_us",
        "rpc_direct_response_us",
        "nof_replica_count",
        "nof_replica_order1_io_us",
        "nof_replica_order2_io_us",
        "nof_replica_order3_io_us",
        "nof_replica0_node",
        "nof_replica0_io_us",
        "nof_replica1_node",
        "nof_replica1_io_us",
        "nof_replica2_node",
        "nof_replica2_io_us",
        "nof_replica_critical_us",
        "nof_replica_spread_us",
        "measured_total_us",
        "timing_error_signed_us",
    ]
    with path.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, delimiter="\t")
        writer.writeheader()
        for row in metrics:
            writer.writerow({field: row.get(field, "") for field in fields})


def configure_style() -> None:
    mpl.rcParams.update(
        {
            "font.family": "serif",
            "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
            "font.size": 12,
            "axes.linewidth": 0.8,
            "pdf.fonttype": 42,
            "ps.fonttype": 42,
        }
    )


def draw_segment_label(ax, x: float, y: float, text: str, color: str) -> None:
    ax.text(
        x,
        y,
        text,
        ha="center",
        va="center",
        fontsize=8,
        color=color,
        clip_on=False,
    )


def draw_direction_marker_axes(
    ax, x: float, y: float, width: float, height: float, direction: str
) -> None:
    if direction not in {"request", "response"}:
        return
    marker_w = width * 0.40
    marker_h = height * 0.58
    if direction == "request":
        points = [(x, y), (x + marker_w, y), (x, y + marker_h)]
    else:
        points = [
            (x + width, y + height),
            (x + width - marker_w, y + height),
            (x + width, y + height - marker_h),
        ]
    marker = Polygon(
        points,
        closed=True,
        transform=ax.transAxes,
        facecolor=COLORS["direction_mark"],
        edgecolor="none",
        linewidth=0.0,
        zorder=7,
        clip_on=False,
    )
    ax.add_patch(marker)


def draw_segment_legend(ax) -> None:
    entries = [
        ("RPC request", COLORS["rpc_request"], "request"),
        ("Owner KV path", COLORS["owner_kv"], ""),
        ("1st NVMe-oF replica", COLORS["replica0"], ""),
        ("2nd NVMe-oF replica", COLORS["replica1"], ""),
        ("3rd NVMe-oF replica", COLORS["replica2"], ""),
        ("RPC response", COLORS["rpc_response"], "response"),
        ("End-to-end", "white", ""),
    ]
    x0 = 1.04
    y0 = 0.76
    dy = 0.078
    swatch_w = 0.050
    swatch_h = 0.038
    for index, (label, color, direction) in enumerate(entries):
        y = y0 - index * dy
        edge = COLORS["e2e"] if label == "End-to-end" else "white"
        patch = Rectangle(
            (x0, y - swatch_h / 2),
            swatch_w,
            swatch_h,
            transform=ax.transAxes,
            facecolor=color,
            edgecolor=edge,
            linewidth=0.9,
            clip_on=False,
        )
        ax.add_patch(patch)
        draw_direction_marker_axes(
            ax, x0, y - swatch_h / 2, swatch_w, swatch_h, direction
        )
        ax.text(
            x0 + swatch_w + 0.030,
            y,
            label,
            transform=ax.transAxes,
            ha="left",
            va="center",
            fontsize=7.2,
            color="#202020",
            clip_on=False,
        )


def plot(metrics: list[dict[str, object]], out: Path, title: str) -> None:
    if not metrics:
        raise SystemExit("no latency breakdown rows found")
    configure_style()

    labels = [str(row["transport"]).upper() for row in metrics]
    x_positions = list(range(len(metrics)))
    fig, ax = plt.subplots(figsize=(4.8, 3.55))
    bar_width = 0.68
    branch_gap = 0.025
    branch_width = (bar_width - branch_gap * 2) / 3

    max_y = 0.0
    for x, row in zip(x_positions, metrics):
        rpc_request = float(row.get("rpc_request_us", 0.0) or 0.0)
        owner = float(row.get("owner_kv_internal_us", 0.0) or 0.0)
        rpc_response = float(row.get("rpc_response_us", 0.0) or 0.0)
        nof_critical = float(row.get("nof_replica_critical_us", 0.0) or 0.0)
        branch_values = [
            float(row.get(field, 0.0) or 0.0)
            for field, _, _ in ORDERED_BRANCH_FIELDS
        ]
        branch_base = rpc_request + owner
        branch_top = branch_base + nof_critical
        response_top = branch_top + rpc_response
        max_y = max(max_y, float(row.get("avg_e2e_us", 0.0) or 0.0), response_top)

        ax.bar(
            x,
            rpc_request,
            bottom=0.0,
            width=bar_width,
            color=COLORS["rpc_request"],
            edgecolor="white",
            linewidth=0.9,
        )
        ax.bar(
            x,
            owner,
            bottom=rpc_request,
            width=bar_width,
            color=COLORS["owner_kv"],
            edgecolor="white",
            linewidth=0.9,
        )
        if rpc_request >= max(response_top * 0.04, 8.0):
            draw_segment_label(ax, x, rpc_request / 2, f"{rpc_request:.0f}", "#4b171e")
        if owner >= max(branch_top * 0.04, 8.0):
            draw_segment_label(ax, x, rpc_request + owner / 2, f"{owner:.0f}", "white")

        left = x - bar_width / 2
        for index, ((field, color_key, _), value) in enumerate(
            zip(ORDERED_BRANCH_FIELDS, branch_values)
        ):
            bx = left + branch_width / 2 + index * (branch_width + branch_gap)
            ax.bar(
                bx,
                value,
                bottom=branch_base,
                width=branch_width,
                color=COLORS[color_key],
                edgecolor="white",
                linewidth=0.9,
            )
            if value >= max(branch_top * 0.04, 8.0):
                draw_segment_label(ax, bx, branch_base + value / 2, f"{value:.0f}", "white")
        ax.bar(
            x,
            rpc_response,
            bottom=branch_top,
            width=bar_width,
            color=COLORS["rpc_response"],
            edgecolor="white",
            linewidth=0.9,
        )
        if rpc_response >= max(response_top * 0.04, 8.0):
            draw_segment_label(ax, x, branch_top + rpc_response / 2,
                               f"{rpc_response:.0f}", "#4b171e")
        e2e = float(row.get("avg_e2e_us", 0.0) or 0.0)
        ax.plot(
            [x - bar_width / 2 - 0.035, x + bar_width / 2 + 0.055],
            [e2e, e2e],
            color=COLORS["e2e"],
            linewidth=0.9,
            linestyle=(0, (3.0, 2.2)),
            zorder=5,
            clip_on=False,
        )
        ax.scatter(
            [x + bar_width / 2 + 0.045],
            [e2e],
            marker="<",
            s=24,
            facecolor="white",
            edgecolor=COLORS["e2e"],
            linewidth=0.8,
            zorder=6,
            clip_on=False,
        )

    ax.set_xticks(x_positions)
    ax.set_xticklabels(labels)
    ax.set_ylabel("Average latency (us)", labelpad=2)
    ax.set_ylim(0, max_y * 1.22 if max_y > 0 else 1.0)
    ax.grid(axis="y", color=COLORS["grid"], linewidth=0.65)
    ax.set_axisbelow(True)
    for spine in ["top", "right"]:
        ax.spines[spine].set_visible(False)
    ax.spines["left"].set_color("#444444")
    ax.spines["bottom"].set_color("#444444")
    ax.tick_params(axis="x", length=0, pad=4)
    ax.tick_params(axis="y", length=3, pad=2)

    draw_segment_legend(ax)
    fig.text(0.5, 0.02, title, ha="center", va="bottom", fontsize=9.5)
    fig.tight_layout(rect=(0.02, 0.08, 0.76, 0.98))
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, bbox_inches="tight", pad_inches=0.015)
    plt.close(fig)


def main() -> None:
    args = parse_args()
    metrics = build_metrics(args.raw_round)
    if args.metrics_out:
        write_metrics(args.metrics_out, metrics)
    plot(metrics, args.out, args.title)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3

import argparse
import csv
import json
import math
from collections import defaultdict, deque
from pathlib import Path
from typing import Optional

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt


plt.rcParams.update(
    {
        "font.family": "Times New Roman",
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "axes.unicode_minus": False,
    }
)

EXPERIMENT_ID = "01_replicated_bdev_feasibility_validation"
DEFAULT_ITERATION = "20260611_r48_ext4_rocksdb_per_request_trace_sampled"
REPRESENTATIVE_PERCENTILES = (50, 95, 99)


def tick_delta_us(start: int, end: int, ticks_hz: float) -> float:
    if ticks_hz <= 0:
        raise ValueError("ticks_hz must be positive")
    return max(0.0, (end - start) * 1_000_000.0 / ticks_hz)


def percentile_record(records: list[dict], percentile: int) -> dict:
    if not records:
        raise ValueError("records must not be empty")
    ordered = sorted(records, key=lambda row: row["parent_total_us"])
    rank = percentile / 100.0 * (len(ordered) - 1)
    return ordered[int(round(rank))]


def event_by_name(events: list[dict], name: str) -> Optional[dict]:
    for event in events:
        if event.get("event") == name:
            return event
    return None


def pair_child_events(events: list[dict]) -> list[dict]:
    submits: dict[int, deque[dict]] = defaultdict(deque)
    pairs = []
    for event in events:
        event_name = event.get("event")
        replica_index = int(event.get("replica_index", -1))
        if event_name == "child_submit":
            submits[replica_index].append(event)
        elif event_name == "child_complete" and submits[replica_index]:
            submit = submits[replica_index].popleft()
            pairs.append(
                {
                    "replica_index": replica_index,
                    "bdev": event.get("bdev", submit.get("bdev", "")),
                    "submit_tsc": int(submit["tsc"]),
                    "complete_tsc": int(event["tsc"]),
                    "success": bool(event.get("success", False)),
                    "rc": int(event.get("rc", 0)),
                }
            )
    return pairs


def build_request_records(trace: dict) -> list[dict]:
    ticks_hz = float(trace.get("ticks_hz", 0))
    grouped: dict[int, list[dict]] = defaultdict(list)
    for event in trace.get("events", []):
        trace_id = int(event.get("trace_id", 0))
        if trace_id > 0:
            grouped[trace_id].append(event)

    records = []
    for trace_id, events in grouped.items():
        events.sort(key=lambda event: int(event.get("tsc", 0)))
        parent_submit = event_by_name(events, "parent_submit")
        parent_complete = event_by_name(events, "parent_complete")
        if parent_submit is None or parent_complete is None:
            continue
        op = parent_submit.get("op", "unknown")
        child_pairs = [pair for pair in pair_child_events(events) if pair["success"]]
        if not child_pairs:
            continue

        if op in {"write", "flush"}:
            critical = max(child_pairs, key=lambda pair: pair["complete_tsc"])
        else:
            critical = min(child_pairs, key=lambda pair: pair["complete_tsc"])

        parent_submit_tsc = int(parent_submit["tsc"])
        parent_complete_tsc = int(parent_complete["tsc"])
        pre_child_us = tick_delta_us(parent_submit_tsc, critical["submit_tsc"], ticks_hz)
        critical_child_us = tick_delta_us(
            critical["submit_tsc"], critical["complete_tsc"], ticks_hz
        )
        post_child_us = tick_delta_us(
            critical["complete_tsc"], parent_complete_tsc, ticks_hz
        )
        parent_total_us = tick_delta_us(parent_submit_tsc, parent_complete_tsc, ticks_hz)
        first_child_submit = min(pair["submit_tsc"] for pair in child_pairs)
        last_child_complete = max(pair["complete_tsc"] for pair in child_pairs)
        fanout_window_us = tick_delta_us(first_child_submit, last_child_complete, ticks_hz)

        records.append(
            {
                "trace_id": trace_id,
                "op": op,
                "bytes": int(parent_submit.get("bytes", 0)),
                "offset_blocks": int(parent_submit.get("offset_blocks", 0)),
                "num_blocks": int(parent_submit.get("num_blocks", 0)),
                "replica_index": critical["replica_index"],
                "bdev": critical["bdev"],
                "parent_total_us": parent_total_us,
                "pre_child_us": pre_child_us,
                "critical_child_us": critical_child_us,
                "post_child_us": post_child_us,
                "fanout_window_us": fanout_window_us,
                "child_success_count": len(child_pairs),
            }
        )
    return records


def write_summary_csv(path: Path, records: list[dict]) -> None:
    fieldnames = [
        "trace_id",
        "op",
        "bytes",
        "offset_blocks",
        "num_blocks",
        "replica_index",
        "bdev",
        "parent_total_us",
        "pre_child_us",
        "critical_child_us",
        "post_child_us",
        "fanout_window_us",
        "child_success_count",
    ]
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        for record in sorted(records, key=lambda row: (row["op"], row["parent_total_us"])):
            writer.writerow(
                {
                    **record,
                    "parent_total_us": f"{record['parent_total_us']:.6f}",
                    "pre_child_us": f"{record['pre_child_us']:.6f}",
                    "critical_child_us": f"{record['critical_child_us']:.6f}",
                    "post_child_us": f"{record['post_child_us']:.6f}",
                    "fanout_window_us": f"{record['fanout_window_us']:.6f}",
                }
            )


def write_percentile_csv(path: Path, records: list[dict]) -> None:
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(
            handle,
            fieldnames=[
                "op",
                "count",
                "p50_parent_total_us",
                "p95_parent_total_us",
                "p99_parent_total_us",
                "p50_critical_child_us",
                "p95_critical_child_us",
                "p99_critical_child_us",
            ],
        )
        writer.writeheader()
        for op in sorted({record["op"] for record in records}):
            group = [record for record in records if record["op"] == op]
            row = {"op": op, "count": len(group)}
            for p in REPRESENTATIVE_PERCENTILES:
                row[f"p{p}_parent_total_us"] = f"{percentile_record(group, p)['parent_total_us']:.6f}"
                row[f"p{p}_critical_child_us"] = f"{percentile_record(group, p)['critical_child_us']:.6f}"
            writer.writerow(row)


def representative_rows(records: list[dict], op: str) -> list[tuple[str, dict]]:
    group = [record for record in records if record["op"] == op]
    if not group:
        return []
    rows = []
    seen = set()
    for p in REPRESENTATIVE_PERCENTILES:
        record = percentile_record(group, p)
        label = f"p{p}"
        key = record["trace_id"]
        if key in seen:
            label = f"{label} #{key}"
        seen.add(key)
        rows.append((label, record))
    return rows


def draw_panel(ax, rows: list[tuple[str, dict]], panel_label: str) -> None:
    colors = {
        "pre_child_us": "#4C78A8",
        "critical_child_us": "#E15759",
        "post_child_us": "#59A14F",
    }
    labels = {
        "pre_child_us": "Before child submit",
        "critical_child_us": "Critical child I/O",
        "post_child_us": "After child complete",
    }
    if not rows:
        ax.text(0.5, 0.5, "No requests", ha="center", va="center", fontsize=9)
        ax.set_xticks([])
        ax.set_yticks([])
        ax.text(0.5, -0.34, panel_label, transform=ax.transAxes, ha="center", va="top", fontsize=10)
        return

    x_values = list(range(len(rows)))
    bottoms = [0.0 for _ in rows]
    for key in ("pre_child_us", "critical_child_us", "post_child_us"):
        values = [row[key] for _, row in rows]
        ax.bar(
            x_values,
            values,
            bottom=bottoms,
            color=colors[key],
            edgecolor="white",
            linewidth=0.4,
            width=0.62,
            label=labels[key],
        )
        bottoms = [bottom + value for bottom, value in zip(bottoms, values)]

    y_max = max(bottoms) if bottoms else 1.0
    if y_max <= 0 or math.isnan(y_max):
        y_max = 1.0
    ax.set_ylim(0, y_max * 1.18)
    ax.set_xticks(x_values)
    ax.set_xticklabels(
        [f"{label}\n#{row['trace_id']}" for label, row in rows], fontsize=8
    )
    ax.grid(axis="y", color="#D6D6D6", linewidth=0.55)
    ax.tick_params(axis="y", labelsize=8)
    ax.text(
        0.5,
        -0.34,
        panel_label,
        transform=ax.transAxes,
        ha="center",
        va="top",
        fontsize=10,
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-id", default=DEFAULT_ITERATION)
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    iteration_dir = (
        repo_root
        / "data"
        / "revision"
        / EXPERIMENT_ID
        / "iterations"
        / args.iteration_id
    )
    trace_path = (
        iteration_dir
        / "raw"
        / "client"
        / "ext4_smoke"
        / "per_request_trace"
        / "replicated_bdev_trace.json"
    )
    if not trace_path.exists():
        raise SystemExit(f"missing trace file: {trace_path}")

    trace = json.loads(trace_path.read_text(encoding="utf-8"))
    records = build_request_records(trace)
    if not records:
        raise SystemExit(f"no complete request traces found in {trace_path}")

    plot_root = (
        repo_root
        / "plot"
        / "revision"
        / EXPERIMENT_ID
        / "iterations"
        / args.iteration_id
    )
    figure_dir = plot_root / "figures"
    scratch_dir = plot_root / "scratch_svg"
    table_dir = plot_root / "tables"
    figure_dir.mkdir(parents=True, exist_ok=True)
    scratch_dir.mkdir(parents=True, exist_ok=True)
    table_dir.mkdir(parents=True, exist_ok=True)

    fig, axes = plt.subplots(1, 2, figsize=(6.85, 2.55), sharey=False)
    draw_panel(axes[0], representative_rows(records, "write"), "(a) Write requests")
    draw_panel(axes[1], representative_rows(records, "read"), "(b) Read requests")
    axes[0].set_ylabel("Latency (us)", fontsize=9)
    handles, labels = axes[0].get_legend_handles_labels()
    if handles:
        fig.legend(
            handles,
            labels,
            loc="upper center",
            ncol=3,
            frameon=False,
            fontsize=8,
            bbox_to_anchor=(0.52, 1.03),
        )
    fig.subplots_adjust(left=0.085, right=0.995, top=0.86, bottom=0.32, wspace=0.20)

    pdf_path = figure_dir / "per_request_latency_breakdown.pdf"
    svg_path = scratch_dir / "per_request_latency_breakdown.svg"
    request_csv_path = table_dir / "per_request_latency_breakdown_requests.csv"
    percentile_csv_path = table_dir / "per_request_latency_breakdown_percentiles.csv"
    fig.savefig(pdf_path, bbox_inches="tight")
    fig.savefig(svg_path, bbox_inches="tight")
    plt.close(fig)
    write_summary_csv(request_csv_path, records)
    write_percentile_csv(percentile_csv_path, records)

    print(f"WROTE {pdf_path}")
    print(f"WROTE {svg_path}")
    print(f"WROTE {request_csv_path}")
    print(f"WROTE {percentile_csv_path}")


if __name__ == "__main__":
    main()

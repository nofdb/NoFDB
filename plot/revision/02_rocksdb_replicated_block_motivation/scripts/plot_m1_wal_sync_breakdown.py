#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import json
from pathlib import Path
from typing import Any

import matplotlib.pyplot as plt
import numpy as np


EXPERIMENT_ID = "02_rocksdb_replicated_block_motivation"


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def as_float(row: dict[str, str], key: str) -> float:
    value = row.get(key, "")
    return float(value) if value not in {"", None} else 0.0


def write_csv(path: Path, rows: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fields: list[str] = []
    for row in rows:
        for key in row:
            if key not in fields:
                fields.append(key)
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def find_row(rows: list[dict[str, str]], **filters: str) -> dict[str, str]:
    for row in rows:
        if all(row.get(key) == value for key, value in filters.items()):
            return row
    return {}


def build_end_to_end_rows(
    bdev_rows: list[dict[str, str]],
    diagnostic_rows: list[dict[str, str]],
) -> list[dict[str, Any]]:
    bdev = find_row(bdev_rows, system="M1-bdev-write", layer="fio")
    ext4 = find_row(diagnostic_rows, variant="M1-ext4", metric="kv_end_to_end")
    blobfs = find_row(diagnostic_rows, variant="M1-BlobFS", metric="kv_end_to_end")
    return [
        {
            "system": "replicated_bdev",
            "label": "rep bdev",
            "avg_us": as_float(bdev, "avg_us") or as_float(bdev, "combined_avg_us"),
            "source": bdev.get("source", "20260619_m1_latency_breakdown_formal/metrics/latency_percentiles.csv"),
        },
        {
            "system": "ext4",
            "label": "ext4",
            "avg_us": as_float(ext4, "avg_us"),
            "source": ext4.get("source", ""),
        },
        {
            "system": "blobfs",
            "label": "BlobFS",
            "avg_us": as_float(blobfs, "avg_us"),
            "source": blobfs.get("source", ""),
        },
    ]


def build_breakdown_plot_rows(
    repo: Path,
    sync_rows: list[dict[str, str]],
) -> list[dict[str, Any]]:
    by_variant = {row["variant"]: row for row in sync_rows}
    rows: list[dict[str, Any]] = []
    ext4 = by_variant["M1-ext4"]
    rows.append({
        "system": "ext4",
        "label": "ext4",
        "data_events_per_sync": as_float(ext4, "block_write_events_per_sync"),
        "metadata_events_per_sync": as_float(ext4, "jbd2_events_per_sync"),
        "barrier_events_per_sync": as_float(ext4, "block_flush_events_per_sync"),
        "count_semantics": "tracefs_events_per_wal_sync_window",
        "source": ext4.get("source", ""),
    })

    blobfs = by_variant["M1-BlobFS"]
    blobfs_source = repo / blobfs.get("source", "")
    monitor = json.loads(blobfs_source.read_text(encoding="utf-8"))
    sync_monitor = monitor.get("blobfs_sync_monitor") or {}
    ops = {op.get("op"): float(op.get("ops") or 0) for op in sync_monitor.get("operations", [])}
    sync_count = ops.get("sync_total", 0.0)
    divisor = sync_count if sync_count > 0 else 1.0
    rows.append({
        "system": "blobfs",
        "label": "BlobFS",
        "data_events_per_sync": ops.get("data_flush", 0.0) / divisor,
        "metadata_events_per_sync": ops.get("metadata_sync", 0.0) / divisor,
        "barrier_events_per_sync": ops.get("flush_barrier", 0.0) / divisor,
        "count_semantics": "blobfs_internal_ops_per_wal_sync",
        "source": blobfs.get("source", ""),
    })
    return rows


def plot_wal_sync_breakdown(
    end_to_end_rows: list[dict[str, Any]],
    breakdown_rows: list[dict[str, Any]],
    pdf: Path,
    svg: Path,
) -> None:
    sync_labels = ["Data", "Metadata", "Barrier"]
    colors = {
        "Total": "#8C8C8C",
        "Data": "#4C78A8",
        "Metadata": "#F58518",
        "Barrier": "#72B7B2",
    }

    plt.rcParams.update({
        "font.family": "Times New Roman",
        "font.size": 6.5,
        "axes.labelsize": 7,
        "xtick.labelsize": 6.5,
        "ytick.labelsize": 6.5,
        "legend.fontsize": 6.5,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
    })

    fig, axes = plt.subplots(1, 2, figsize=(2.75, 1.28), sharey=False)

    ax = axes[0]
    e2e_labels = [str(row["label"]) for row in end_to_end_rows]
    e2e_values = [float(row["avg_us"]) for row in end_to_end_rows]
    e2e_colors = [colors["Total"]] * len(e2e_labels)
    y = np.arange(len(e2e_labels)) * 0.32
    bar_size = 0.14
    ax.barh(y, e2e_values, height=bar_size, color=e2e_colors, edgecolor="white", linewidth=0.5)
    ax.set_yticks(y)
    ax.set_yticklabels(e2e_labels)
    ax.invert_yaxis()
    ax.set_xlabel("Latency (us)", labelpad=0)
    ax.grid(axis="x", color="#dddddd", linewidth=0.5)
    ax.set_axisbelow(True)
    for spine in ("top", "right"):
        ax.spines[spine].set_visible(False)
    ax.tick_params(axis="y", pad=1, labelsize=6.2)
    ax.text(0.5, -0.34, "(a) End-to-end latency", transform=ax.transAxes,
            ha="center", va="top", fontsize=6.8)

    ax = axes[1]
    group_centers = np.arange(len(breakdown_rows)) * 0.50
    bar_size = 0.14
    offsets = np.linspace(-1.0 * bar_size, 1.0 * bar_size, len(sync_labels))
    for label, offset in zip(sync_labels, offsets):
        values = []
        for row in breakdown_rows:
            if label == "Data":
                values.append(float(row["data_events_per_sync"]))
            elif label == "Metadata":
                values.append(float(row["metadata_events_per_sync"]))
            else:
                values.append(float(row["barrier_events_per_sync"]))
        ax.barh(
            group_centers + offset,
            values,
            height=bar_size,
            label=label,
            color=colors[label],
            edgecolor="white",
            linewidth=0.5,
        )

    ax.set_yticks(group_centers)
    ax.set_yticklabels([str(row["label"]) for row in breakdown_rows])
    ax.invert_yaxis()
    ax.set_xlabel("Events / WAL sync", labelpad=0)
    ax.grid(axis="x", color="#dddddd", linewidth=0.5)
    ax.set_axisbelow(True)
    for spine in ("top", "right"):
        ax.spines[spine].set_visible(False)
    ax.tick_params(axis="y", pad=1)
    ax.text(0.43, -0.34, "(b) WAL Sync Breakdown", transform=ax.transAxes,
            ha="center", va="top", fontsize=6.8)

    e2e_ymax = max(e2e_values)
    axes[0].set_xlim(0, e2e_ymax * 1.18 if e2e_ymax > 0 else 1.0)
    events_ymax = max(
        max(float(row["data_events_per_sync"]) for row in breakdown_rows),
        max(float(row["metadata_events_per_sync"]) for row in breakdown_rows),
        max(float(row["barrier_events_per_sync"]) for row in breakdown_rows),
    )
    axes[1].set_xlim(0, events_ymax * 1.70 if events_ymax > 0 else 1.0)

    handles = [plt.Rectangle((0, 0), 1, 1, color=colors[label]) for label in sync_labels]
    axes[1].legend(
        handles,
        sync_labels,
        ncol=1,
        frameon=False,
        loc="lower right",
        bbox_to_anchor=(0.99, 0.02),
        borderaxespad=0.0,
        handlelength=0.9,
        labelspacing=0.15,
        handletextpad=0.35,
        fontsize=5.8,
    )
    fig.subplots_adjust(left=0.23, right=0.995, top=0.96, bottom=0.32, wspace=0.22)
    pdf.parent.mkdir(parents=True, exist_ok=True)
    svg.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(pdf)
    fig.savefig(svg)
    plt.close(fig)


def write_table_copy(src: Path, dst: Path) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(src.read_text(encoding="utf-8"), encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-prefix", required=True)
    parser.add_argument(
        "--paper-current",
        action="store_true",
        help="Also copy the table and figure to the paper_current plot directory.",
    )
    args = parser.parse_args()

    repo = Path(args.repo_root)
    data_root = repo / "data" / "revision" / EXPERIMENT_ID
    plot_root = repo / "plot" / "revision" / EXPERIMENT_ID
    metrics_csv = data_root / "iterations" / args.iteration_prefix / "metrics" / "sync_window_breakdown.csv"
    diagnostic_csv = data_root / "iterations" / args.iteration_prefix / "metrics" / "m1_diagnostic_summary.csv"
    bdev_csv = data_root / "iterations" / "20260619_m1_latency_breakdown_formal" / "metrics" / "latency_percentiles.csv"
    sync_rows = read_rows(metrics_csv)
    end_to_end_rows = build_end_to_end_rows(read_rows(bdev_csv), read_rows(diagnostic_csv))
    breakdown_plot_rows = build_breakdown_plot_rows(repo, sync_rows)

    iter_plot = plot_root / "iterations" / args.iteration_prefix
    plot_wal_sync_breakdown(
        end_to_end_rows,
        breakdown_plot_rows,
        iter_plot / "figures" / "m1_wal_sync_breakdown.pdf",
        iter_plot / "scratch_svg" / "m1_wal_sync_breakdown.svg",
    )
    write_table_copy(metrics_csv, iter_plot / "tables" / "sync_window_breakdown.csv")
    write_csv(iter_plot / "tables" / "end_to_end_latency.csv", end_to_end_rows)
    write_csv(iter_plot / "tables" / "wal_sync_breakdown_plot_values.csv", breakdown_plot_rows)

    if args.paper_current:
        paper_plot = plot_root / "paper_current"
        plot_wal_sync_breakdown(
            end_to_end_rows,
            breakdown_plot_rows,
            paper_plot / "figures" / "m1_wal_sync_breakdown.pdf",
            paper_plot / "scratch_svg" / "m1_wal_sync_breakdown.svg",
        )
        write_table_copy(metrics_csv, paper_plot / "tables" / "sync_window_breakdown.csv")
        write_csv(paper_plot / "tables" / "m1_wal_sync_breakdown_end_to_end.csv", end_to_end_rows)
        write_csv(paper_plot / "tables" / "m1_wal_sync_breakdown_plot_values.csv", breakdown_plot_rows)

    print(f"WROTE {iter_plot / 'figures' / 'm1_wal_sync_breakdown.pdf'}")


if __name__ == "__main__":
    main()

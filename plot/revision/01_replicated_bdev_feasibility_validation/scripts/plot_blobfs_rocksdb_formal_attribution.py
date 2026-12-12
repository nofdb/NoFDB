#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from pathlib import Path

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
PHASES = (("load", "write", "Load/write"), ("run", "read", "Run/read"))
COLORS = {
    "Read": "#4C78A8",
    "Write": "#59A14F",
    "Range": "#9C755F",
    "YCSB API": "#4C78A8",
    "Parent bdev": "#F28E2B",
    "Critical child": "#E15759",
    "Replicated overhead": "#76B7B2",
}


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def fnum(value: str | None) -> float:
    try:
        return float(value or 0.0)
    except ValueError:
        return 0.0


def mib(value: str | int | float) -> float:
    return fnum(str(value)) / (1024.0 * 1024.0)


def phase_row(rows: list[dict[str, str]], phase: str) -> dict[str, str]:
    for row in rows:
        if row.get("phase") == phase:
            return row
    return {}


def latency_value(rows: list[dict[str, str]], phase: str, op: str, component: str) -> float:
    for row in rows:
        if row.get("phase") != phase or row.get("op") != op:
            continue
        if component == "ycsb_e2e" and row.get("layer") == "rocksdb" and row.get("component") == component:
            return fnum(row.get("avg_us"))
        if row.get("layer") == "replicated_bdev" and row.get("component") == component:
            return fnum(row.get("avg_us"))
    return 0.0


def io_components(row: dict[str, str]) -> dict[str, dict[str, float]]:
    dominant = row.get("dominant_logical_op")
    ycsb_read = mib(row.get("ycsb_logical_bytes", "0")) if dominant == "read" else 0.0
    ycsb_write = mib(row.get("ycsb_logical_bytes", "0")) if dominant == "write" else 0.0
    parent_read = mib(row.get("parent_read_bytes", "0"))
    parent_write = mib(row.get("parent_write_bytes", "0"))
    parent_range = mib(row.get("parent_range_bytes", "0"))
    replica_write = mib(row.get("replica_write_bytes", "0"))
    replica_range = mib(row.get("replica_range_bytes", "0"))
    return {
        "YCSB KV": {"Read": ycsb_read, "Write": ycsb_write, "Range": 0.0},
        "Parent bdev": {"Read": parent_read, "Write": parent_write, "Range": parent_range},
        "Replica fanout": {"Read": parent_read, "Write": replica_write, "Range": replica_range},
    }


def plot_io(ax, row: dict[str, str], label: str) -> None:
    data = io_components(row)
    categories = list(data.keys())
    x_positions = list(range(len(categories)))
    bottoms = [0.0] * len(categories)
    for stack in ("Read", "Write", "Range"):
        values = [data[category][stack] for category in categories]
        ax.bar(
            x_positions,
            values,
            bottom=bottoms,
            width=0.62,
            label=stack,
            color=COLORS[stack],
            edgecolor="black",
            linewidth=0.35,
        )
        bottoms = [bottom + value for bottom, value in zip(bottoms, values)]
    ymax = max(bottoms, default=0.0)
    if ymax > 0:
        ax.set_ylim(0.0, ymax * 1.18)
    ax.set_xticks(x_positions)
    ax.set_xticklabels(categories, fontsize=8, rotation=12, ha="right")
    ax.set_ylabel("I/O volume (MiB)", fontsize=9)
    ax.grid(axis="y", color="#D6D6D6", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="y", labelsize=8)
    ax.text(0.5, -0.34, label, transform=ax.transAxes, ha="center", va="top", fontsize=10)


def plot_latency(ax, rows: list[dict[str, str]], phase: str, op: str, label: str) -> None:
    data = {
        "YCSB API": latency_value(rows, phase, op, "ycsb_e2e"),
        "Parent bdev": latency_value(rows, phase, op, "parent_latency"),
        "Critical child": latency_value(rows, phase, op, "critical_child_latency"),
        "Replicated overhead": latency_value(rows, phase, op, "replicated_overhead_latency"),
    }
    metrics = list(data.keys())
    x_positions = list(range(len(metrics)))
    ax.bar(
        x_positions,
        [data[metric] for metric in metrics],
        width=0.62,
        color=[COLORS[metric] for metric in metrics],
        edgecolor="black",
        linewidth=0.35,
    )
    ax.set_yscale("log")
    ymax = max(data.values(), default=0.0)
    if ymax > 0:
        ax.set_ylim(0.35, ymax * 1.9)
    ax.set_xticks(x_positions)
    ax.set_xticklabels(metrics, fontsize=7.5, rotation=18, ha="right")
    ax.set_ylabel("Average latency (us)", fontsize=9)
    ax.grid(axis="y", color="#D6D6D6", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="y", labelsize=8)
    ax.text(0.5, -0.42, label, transform=ax.transAxes, ha="center", va="top", fontsize=10)


def write_summary(
    path: Path,
    io_rows: list[dict[str, str]],
    latency_rows: list[dict[str, str]],
) -> None:
    fields = ["phase", "metric_group", "metric", "value", "unit", "note"]
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields)
        writer.writeheader()
        for phase, op, _ in PHASES:
            row = phase_row(io_rows, phase)
            for category, stacks in io_components(row).items():
                for stack, value in stacks.items():
                    if value <= 0:
                        continue
                    writer.writerow(
                        {
                            "phase": phase,
                            "metric_group": "io_volume",
                            "metric": f"{category} {stack}",
                            "value": f"{value:.6f}",
                            "unit": "MiB",
                            "note": row.get("note", ""),
                        }
                    )
            for component, name in (
                ("ycsb_e2e", "YCSB API"),
                ("parent_latency", "Parent bdev"),
                ("critical_child_latency", "Critical child"),
                ("replicated_overhead_latency", "Replicated overhead"),
            ):
                writer.writerow(
                    {
                        "phase": phase,
                        "metric_group": "average_latency",
                        "metric": name,
                        "value": f"{latency_value(latency_rows, phase, op, component):.6f}",
                        "unit": "us",
                        "note": "replicated-bdev averages are low-overhead bucket-midpoint estimates; YCSB API averages are exact YCSB histogram means",
                    }
                )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-id", required=True)
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    iteration_dir = repo_root / "data" / "revision" / EXPERIMENT_ID / "iterations" / args.iteration_id
    metrics_dir = iteration_dir / "metrics"
    io_rows = read_csv(metrics_dir / "blobfs_phase_io_summary.csv")
    latency_rows = read_csv(metrics_dir / "baseline_latency_attribution_by_workload.csv")

    plot_root = repo_root / "plot" / "revision" / EXPERIMENT_ID / "iterations" / args.iteration_id
    figure_dir = plot_root / "figures"
    scratch_dir = plot_root / "scratch_svg"
    table_dir = plot_root / "tables"
    figure_dir.mkdir(parents=True, exist_ok=True)
    scratch_dir.mkdir(parents=True, exist_ok=True)
    table_dir.mkdir(parents=True, exist_ok=True)

    fig, axes = plt.subplots(2, 2, figsize=(6.85, 4.95))
    load_row = phase_row(io_rows, "load")
    run_row = phase_row(io_rows, "run")
    plot_io(axes[0][0], load_row, "(a) Load/write I/O volume")
    plot_io(axes[0][1], run_row, "(b) Run/read I/O volume")
    plot_latency(axes[1][0], latency_rows, "load", "write", "(c) Load/write average latency")
    plot_latency(axes[1][1], latency_rows, "run", "read", "(d) Run/read average latency")

    handles, labels = axes[0][0].get_legend_handles_labels()
    fig.legend(handles, labels, loc="upper center", bbox_to_anchor=(0.5, 1.002), fontsize=7, frameon=False, ncol=3)
    fig.subplots_adjust(left=0.08, right=0.995, top=0.91, bottom=0.13, hspace=0.68, wspace=0.25)

    pdf_path = figure_dir / "blobfs_rocksdb_formal_attribution.pdf"
    svg_path = scratch_dir / "blobfs_rocksdb_formal_attribution.svg"
    table_path = table_dir / "blobfs_rocksdb_formal_attribution_summary.csv"
    fig.savefig(pdf_path, bbox_inches="tight")
    fig.savefig(svg_path, bbox_inches="tight")
    plt.close(fig)
    write_summary(table_path, io_rows, latency_rows)

    print(f"WROTE {pdf_path}")
    print(f"WROTE {svg_path}")
    print(f"WROTE {table_path}")


if __name__ == "__main__":
    main()

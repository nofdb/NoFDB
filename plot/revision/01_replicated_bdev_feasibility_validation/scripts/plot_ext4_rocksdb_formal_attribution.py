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
LEGACY_WORKLOAD_PANELS = [
    ("fillrandom", "write", "Fillrandom"),
    ("readrandom", "read", "Readrandom"),
]
COLORS = {
    "Read traffic": "#4C78A8",
    "Write traffic": "#59A14F",
    "Replica physical write": "#F28E2B",
    "RocksDB API avg": "#4C78A8",
    "NBD read avg": "#9C755F",
    "NBD write avg": "#59A14F",
    "Replicated parent read avg": "#E15759",
    "Replicated parent write avg": "#F28E2B",
}


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def fnum(value: str) -> float:
    try:
        return float(value)
    except (TypeError, ValueError):
        return 0.0


def workload_panels(rows: list[dict[str, str]]) -> list[tuple[str, str, str]]:
    workloads = {row.get("workload") for row in rows}
    if "ycsb" in workloads:
        return [
            ("ycsb", "write", "YCSB load/write"),
            ("ycsb", "read", "YCSB run/read"),
        ]
    return LEGACY_WORKLOAD_PANELS


def io_volume_components_mib(
    rows: list[dict[str, str]], workload: str, dominant_op: str
) -> dict[str, dict[str, float]]:
    data = {
        "RocksDB KV": {"read": 0.0, "write": 0.0, "replica_write": 0.0},
        "NBD boundary": {"read": 0.0, "write": 0.0, "replica_write": 0.0},
        "Replicated parent": {"read": 0.0, "write": 0.0, "replica_write": 0.0},
        "Replica physical": {"read": 0.0, "write": 0.0, "replica_write": 0.0},
    }
    for row in rows:
        if row.get("workload") != workload:
            continue
        layer = row.get("layer")
        component = row.get("component")
        op = row.get("op")
        if (
            layer == "rocksdb"
            and component in {"db_bench_logical_workload", "ycsb_logical_workload"}
        ):
            traffic_op = op if component == "ycsb_logical_workload" else dominant_op
            if traffic_op == dominant_op:
                data["RocksDB KV"][traffic_op] += fnum(row.get("bytes", "0"))
        elif layer == "fs_nbd_boundary" and op == dominant_op:
            data["NBD boundary"][op] += fnum(row.get("bytes", "0"))
        elif layer == "replicated_bdev" and component == "attribution_monitor":
            if op == "read" and dominant_op == "read":
                data["Replicated parent"]["read"] += fnum(row.get("user_bytes", "0"))
            elif op in {"write", "write_zeroes", "unmap"} and dominant_op == "write":
                data["Replicated parent"]["write"] += fnum(row.get("user_bytes", "0"))
                data["Replica physical"]["replica_write"] += fnum(row.get("replicated_bytes", "0"))
    for by_op in data.values():
        for op in by_op:
            by_op[op] /= 1024 * 1024
    return data


def latency_p99_us(rows: list[dict[str, str]], workload: str, dominant_op: str) -> dict[str, float]:
    values = {
        "RocksDB API p99": 0.0,
        "Parent p99": 0.0,
        "Critical child p99": 0.0,
        "Overhead p99": 0.0,
    }
    for row in rows:
        if row.get("workload") != workload:
            continue
        layer = row.get("layer")
        component = row.get("component")
        op = row.get("op")
        if layer == "rocksdb" and component in {"db_bench_e2e", "ycsb_e2e"} and op == dominant_op:
            values["RocksDB API p99"] = max(
                values["RocksDB API p99"], fnum(row.get("p99_us", "0"))
            )
        elif layer == "replicated_bdev" and op == dominant_op:
            if component == "parent_latency":
                values["Parent p99"] = max(values["Parent p99"], fnum(row.get("p99_us", "0")))
            elif component == "critical_child_latency":
                values["Critical child p99"] = max(
                    values["Critical child p99"], fnum(row.get("p99_us", "0"))
                )
            elif component == "replicated_overhead_latency":
                values["Overhead p99"] = max(values["Overhead p99"], fnum(row.get("p99_us", "0")))
    return values


def latency_avg_us(rows: list[dict[str, str]], workload: str, dominant_op: str) -> dict[str, float]:
    values: dict[str, float] = {}
    for row in rows:
        if row.get("workload") != workload:
            continue
        layer = row.get("layer")
        component = row.get("component")
        role = row.get("role")
        op = row.get("op")
        metric_source = row.get("metric_source")
        avg = fnum(row.get("avg_us", "0"))
        if avg <= 0:
            continue
        if layer == "rocksdb" and component in {"db_bench_e2e", "ycsb_e2e"} and op == dominant_op:
            values["RocksDB API avg"] = avg
        elif (
            layer == "fs_nbd_boundary"
            and metric_source == "before_after_aggregate_time"
            and op == dominant_op
        ):
            values[f"NBD {op} avg"] = avg
        elif (
            layer == "client_spdk_bdev"
            and component == "bdev_iostat"
            and role == "replicated_parent"
            and op == dominant_op
        ):
            values[f"Replicated parent {op} avg"] = avg
    return values


def write_summary(
    path: Path,
    io_rows: list[dict[str, str]],
    lat_rows: list[dict[str, str]],
    panels: list[tuple[str, str, str]],
) -> None:
    fields = ["workload", "metric_group", "metric", "value"]
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields)
        writer.writeheader()
        for workload, dominant_op, label in panels:
            io_components = io_volume_components_mib(io_rows, workload, dominant_op)
            for category, by_op in io_components.items():
                for op, value in by_op.items():
                    if value <= 0:
                        continue
                    writer.writerow(
                        {
                            "workload": workload,
                            "metric_group": "io_volume_mib",
                            "metric": f"{category} {op}",
                            "value": f"{value:.6f}",
                        }
                    )
            for metric, value in latency_p99_us(lat_rows, workload, dominant_op).items():
                writer.writerow(
                    {
                        "workload": label,
                        "metric_group": "latency_p99_us",
                        "metric": metric,
                        "value": f"{value:.6f}",
                    }
                )
            for metric, value in latency_avg_us(lat_rows, workload, dominant_op).items():
                writer.writerow(
                    {
                        "workload": label,
                        "metric_group": "latency_avg_us",
                        "metric": metric,
                        "value": f"{value:.6f}",
                    }
                )


def plot_io_components(ax, data: dict[str, dict[str, float]], label: str) -> None:
    categories = list(data.keys())
    x_positions = list(range(len(categories)))
    read = [data[category]["read"] for category in categories]
    write = [data[category]["write"] for category in categories]
    replica = [data[category]["replica_write"] for category in categories]

    ax.bar(
        x_positions,
        read,
        width=0.62,
        label="Read traffic",
        color=COLORS["Read traffic"],
        edgecolor="black",
        linewidth=0.35,
    )
    ax.bar(
        x_positions,
        write,
        width=0.62,
        bottom=read,
        label="Write traffic",
        color=COLORS["Write traffic"],
        edgecolor="black",
        linewidth=0.35,
    )
    ax.bar(
        x_positions,
        replica,
        width=0.62,
        bottom=[r + w for r, w in zip(read, write)],
        label="Replica physical write",
        color=COLORS["Replica physical write"],
        edgecolor="black",
        linewidth=0.35,
    )
    ax.set_xticks(x_positions)
    ax.set_xticklabels(categories, fontsize=7.5, rotation=18, ha="right")
    ymax = max((r + w + p for r, w, p in zip(read, write, replica)), default=0.0)
    if ymax > 0:
        ax.set_ylim(0, ymax * 1.18)
    ax.set_ylabel("I/O traffic (MiB)", fontsize=9)
    ax.grid(axis="y", color="#D6D6D6", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="y", labelsize=8)
    ax.text(
        0.5,
        -0.42,
        label,
        transform=ax.transAxes,
        ha="center",
        va="top",
        fontsize=10,
    )


def plot_latency_avg(ax, data: dict[str, float], label: str) -> None:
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
        ax.set_ylim(0.8, ymax * 1.8)
    ax.set_xticks(x_positions)
    ax.set_xticklabels(metrics, fontsize=7.5, rotation=18, ha="right")
    ax.set_ylabel("Average latency (us)", fontsize=9)
    ax.grid(axis="y", color="#D6D6D6", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="y", labelsize=8)
    ax.text(
        0.5,
        -0.42,
        label,
        transform=ax.transAxes,
        ha="center",
        va="top",
        fontsize=10,
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-id", required=True)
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
    metrics_dir = iteration_dir / "metrics"
    io_rows = read_csv(metrics_dir / "baseline_io_volume_attribution_by_workload.csv")
    lat_rows = read_csv(metrics_dir / "baseline_latency_attribution_by_workload.csv")

    panels = workload_panels(io_rows)
    left_workload, left_op, left_label = panels[0]
    right_workload, right_op, right_label = panels[1]
    io_data = {
        (workload, op): io_volume_components_mib(io_rows, workload, op)
        for workload, op, _ in panels
    }
    lat_data = {
        (workload, op): latency_avg_us(lat_rows, workload, op)
        for workload, op, _ in panels
    }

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

    fig, axes = plt.subplots(2, 2, figsize=(6.85, 4.9))

    plot_io_components(axes[0][0], io_data[(left_workload, left_op)], f"(a) {left_label} I/O traffic")
    plot_io_components(axes[0][1], io_data[(right_workload, right_op)], f"(b) {right_label} I/O traffic")
    plot_latency_avg(axes[1][0], lat_data[(left_workload, left_op)], f"(c) {left_label} average latency")
    plot_latency_avg(axes[1][1], lat_data[(right_workload, right_op)], f"(d) {right_label} average latency")

    handles, labels = axes[0][0].get_legend_handles_labels()
    fig.legend(
        handles,
        labels,
        loc="upper center",
        bbox_to_anchor=(0.5, 1.005),
        fontsize=7,
        frameon=False,
        ncol=3,
    )

    fig.subplots_adjust(left=0.08, right=0.995, top=0.91, bottom=0.12, hspace=0.66, wspace=0.25)

    pdf_path = figure_dir / "ext4_rocksdb_formal_attribution.pdf"
    svg_path = scratch_dir / "ext4_rocksdb_formal_attribution.svg"
    table_path = table_dir / "ext4_rocksdb_formal_attribution_summary.csv"
    fig.savefig(pdf_path, bbox_inches="tight")
    fig.savefig(svg_path, bbox_inches="tight")
    plt.close(fig)
    write_summary(table_path, io_rows, lat_rows, panels)

    print(f"WROTE {pdf_path}")
    print(f"WROTE {svg_path}")
    print(f"WROTE {table_path}")


if __name__ == "__main__":
    main()

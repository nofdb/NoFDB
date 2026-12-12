#!/usr/bin/env python3

import argparse
import csv
import json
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
PERCENTILES = (50.0, 95.0, 99.0, 99.9)


def finite_bucket_upper_us(histogram: dict, index: int) -> float:
    upper_ns = int(histogram["bucket_upper_bounds_ns"][index])
    if upper_ns >= 2**63:
        max_ns = int(histogram.get("max_ns", 0))
        return max(max_ns / 1000.0, 1e-6)
    return max(upper_ns / 1000.0, 1e-6)


def histogram_series(operation: dict, key: str, label: str) -> dict:
    histogram = operation[key]
    buckets = []
    for index, count in enumerate(histogram["counts"]):
        if count <= 0:
            continue
        buckets.append((finite_bucket_upper_us(histogram, index), int(count)))
    return {
        "op": operation["op"],
        "metric": key,
        "label": label,
        "buckets": buckets,
        "count": int(histogram.get("total_count", 0)),
        "max_us": int(histogram.get("max_ns", 0)) / 1000.0,
    }


def cdf_points(series: dict) -> tuple[list[float], list[float]]:
    total = sum(count for _, count in series["buckets"])
    if total <= 0:
        return [], []
    so_far = 0
    xs = []
    ys = []
    for end_us, count in series["buckets"]:
        so_far += count
        xs.append(max(end_us, 1e-6))
        ys.append(so_far * 100.0 / total)
    return xs, ys


def percentile_us(series: dict, percentile: float) -> float:
    total = sum(count for _, count in series["buckets"])
    if total <= 0:
        return 0.0
    threshold = total * percentile / 100.0
    so_far = 0
    for end_us, count in series["buckets"]:
        so_far += count
        if so_far >= threshold:
            return end_us
    return series["buckets"][-1][0]


def write_summary_csv(path: Path, series_list: list[dict]) -> None:
    fieldnames = ["op", "metric", "label", "io_count", "max_us"] + [
        f"p{str(p).replace('.', '_')}_us" for p in PERCENTILES
    ]
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        for series in series_list:
            row = {
                "op": series["op"],
                "metric": series["metric"],
                "label": series["label"],
                "io_count": series["count"],
                "max_us": f"{series['max_us']:.6f}",
            }
            for percentile in PERCENTILES:
                row[f"p{str(percentile).replace('.', '_')}_us"] = (
                    f"{percentile_us(series, percentile):.6f}"
                )
            writer.writerow(row)


def operation_series(monitor: dict, op_name: str) -> list[dict]:
    operations = {operation["op"]: operation for operation in monitor["operations"]}
    operation = operations[op_name]
    metrics = [
        ("parent_latency", "Parent total"),
        ("critical_child_latency", "Critical child"),
        ("replicated_overhead_latency", "Replication overhead"),
    ]
    if op_name == "write":
        metrics.append(("fanout_spread_latency", "Replica fanout spread"))
    return [
        histogram_series(operation, metric_key, label)
        for metric_key, label in metrics
        if int(operation[metric_key].get("total_count", 0)) > 0
    ]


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
    monitor_path = (
        iteration_dir
        / "raw"
        / "client"
        / "ext4_smoke"
        / "performance_breakdown"
        / "replicated_bdev_monitor"
        / "replicated_bdev_monitor_after.json"
    )
    monitor = json.loads(monitor_path.read_text(encoding="utf-8"))

    read_series = operation_series(monitor, "read")
    write_series = operation_series(monitor, "write")
    all_series = read_series + write_series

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

    colors = {
        "Parent total": "#4C78A8",
        "Critical child": "#E15759",
        "Replication overhead": "#59A14F",
        "Replica fanout spread": "#F28E2B",
    }
    linestyles = {
        "Replication overhead": "--",
        "Replica fanout spread": ":",
    }

    fig, axes = plt.subplots(1, 2, figsize=(6.85, 2.55), sharey=True)
    for ax, series_group, panel_label in [
        (axes[0], read_series, "(a) Read path"),
        (axes[1], write_series, "(b) Write path"),
    ]:
        for series in series_group:
            xs, ys = cdf_points(series)
            if not xs:
                continue
            ax.step(
                xs,
                ys,
                where="post",
                label=series["label"],
                color=colors[series["label"]],
                linestyle=linestyles.get(series["label"], "-"),
                linewidth=1.35,
            )
        ax.set_xscale("log")
        ax.set_xlabel("Latency (us)", fontsize=9)
        ax.set_ylim(0, 100.5)
        ax.grid(axis="both", color="#D6D6D6", linewidth=0.55)
        ax.tick_params(axis="both", labelsize=8)
        ax.legend(loc="lower right", fontsize=7, frameon=False, handlelength=2.4)
        ax.text(
            0.5,
            -0.33,
            panel_label,
            transform=ax.transAxes,
            ha="center",
            va="top",
            fontsize=10,
        )

    axes[0].set_ylabel("Cumulative probability (%)", fontsize=9)
    fig.subplots_adjust(left=0.085, right=0.995, top=0.98, bottom=0.30, wspace=0.15)

    pdf_path = figure_dir / "replicated_bdev_attribution_monitor.pdf"
    svg_path = scratch_dir / "replicated_bdev_attribution_monitor.svg"
    csv_path = table_dir / "replicated_bdev_attribution_monitor_summary.csv"
    fig.savefig(pdf_path, bbox_inches="tight")
    fig.savefig(svg_path, bbox_inches="tight")
    plt.close(fig)
    write_summary_csv(csv_path, all_series)

    print(f"WROTE {pdf_path}")
    print(f"WROTE {svg_path}")
    print(f"WROTE {csv_path}")


if __name__ == "__main__":
    main()

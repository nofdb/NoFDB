#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import math
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.patches import Patch
from matplotlib.ticker import MaxNLocator


THREAD = 16
OPERATIONS_KOPS = 1000.0

SYSTEM_ORDER = [
    "cassandra",
    "depart",
    "rubbledb",
    "nofdb_tcp",
    "brpc_rocksdb_rdma",
    "brpc_rocksdb_blobfs_rep_bdev_rdma",
    "brpc_rocksdb_ext4_rep_bdev_rdma",
    "nofdb_rdma",
]

SYSTEM_LABELS = {
    "cassandra": "Cassandra",
    "depart": "DEPART",
    "rubbledb": "RubbleDB",
    "brpc_rocksdb_rdma": "RPC-rep",
    "brpc_rocksdb_blobfs_rep_bdev_rdma": "RocksDB BlobFS/rep-bdev",
    "brpc_rocksdb_ext4_rep_bdev_rdma": "RocksDB ext4/rep-bdev",
    "nofdb_tcp": "NoFDB TCP",
    "nofdb_rdma": "NoFDB RDMA",
}

SYSTEM_STYLES = {
    "cassandra": {"color": "#5F6F7D", "rdma": False},
    "depart": {"color": "#2E8B57", "rdma": False},
    "rubbledb": {"color": "#7A4FA3", "rdma": False},
    "nofdb_tcp": {"color": "#0B63A5", "rdma": False},
    "brpc_rocksdb_rdma": {"color": "#B3342B", "rdma": True},
    "brpc_rocksdb_blobfs_rep_bdev_rdma": {"color": "#D17A22", "rdma": True},
    "brpc_rocksdb_ext4_rep_bdev_rdma": {"color": "#8C6D31", "rdma": True},
    "nofdb_rdma": {"color": "#0B63A5", "rdma": True},
}

GROUPS = [
    ("random_write", 2, "Write\nRF=2"),
    ("random_write", 3, "Write\nRF=3"),
    ("random_read", 2, "Read\nRF=2"),
    ("random_read", 3, "Read\nRF=3"),
]

PLOT_STATUSES = {"ok", "bad_cpu_window", "usable_non_ok_returns"}
FONT_SIZE = 10.8

FIG_W = 7.45
FIG_H = 2.18
AX_LEFT = 0.58
AX_RIGHT = 0.14
AX_GAP = 0.56
AX_BOTTOM = 0.58
AX_H = 1.06

plt.rcParams.update({
    "figure.dpi": 150,
    "savefig.dpi": 300,
    "pdf.fonttype": 42,
    "ps.fonttype": 42,
    "font.family": "serif",
    "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
    "font.size": FONT_SIZE,
    "axes.labelsize": FONT_SIZE,
    "axes.titlesize": FONT_SIZE,
    "legend.fontsize": FONT_SIZE,
    "xtick.labelsize": FONT_SIZE,
    "ytick.labelsize": FONT_SIZE,
    "axes.linewidth": 0.8,
    "xtick.major.width": 0.75,
    "ytick.major.width": 0.75,
    "xtick.direction": "out",
    "ytick.direction": "out",
    "hatch.linewidth": 0.75,
})


def repo_root() -> Path:
    return Path(__file__).resolve().parents[4]


def to_float(value: str) -> float:
    if value == "":
        return math.nan
    return float(value)


def load_rows(path: Path) -> dict[tuple[str, str, int, int], dict[str, object]]:
    rows = {}
    with path.open(newline="") as fh:
        reader = csv.DictReader(fh, delimiter="\t")
        for row in reader:
            if row.get("status") not in PLOT_STATUSES:
                continue
            key = (row["system"], row["workload"], int(row["rf"]), int(row["threads"]))
            rows[key] = {
                "system": row["system"],
                "workload": row["workload"],
                "rf": int(row["rf"]),
                "threads": int(row["threads"]),
                "status": row["status"],
                "throughput_kops": to_float(row["throughput_kops"]),
                "server_cpu_time_core_seconds": to_float(row["server_cpu_time_core_seconds"]),
            }
    return rows


def style_axis(ax) -> None:
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, axis="y", which="major", color="#dedede", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="both", which="major", pad=1.6, length=3.0)
    ax.yaxis.set_major_locator(MaxNLocator(nbins=5))


def metric_values(
    rows: dict[tuple[str, str, int, int], dict[str, object]],
    metric: str,
) -> list[list[float]]:
    values = []
    for workload, rf, _label in GROUPS:
        group_values = []
        for system in SYSTEM_ORDER:
            row = rows.get((system, workload, rf, THREAD))
            if not row:
                group_values.append(math.nan)
                continue
            cpu_time = float(row["server_cpu_time_core_seconds"])
            if metric == "cpu_time_1k_core_seconds":
                group_values.append(cpu_time / 1000.0)
            elif metric == "cpu_efficiency":
                group_values.append(OPERATIONS_KOPS / cpu_time if cpu_time > 0 else math.nan)
            else:
                raise ValueError(metric)
        values.append(group_values)
    return values


def draw_bar(ax, x: float, height: float, width: float, system: str) -> None:
    if math.isnan(height):
        return
    style = SYSTEM_STYLES[system]
    color = style["color"]
    ax.bar(
        x,
        height,
        width=width,
        color=color,
        edgecolor=color,
        linewidth=0.65,
        zorder=3,
    )
    if style["rdma"]:
        ax.bar(
            x,
            height,
            width=width,
            facecolor=(1, 1, 1, 0),
            edgecolor="white",
            linewidth=0.01,
            hatch="///",
            zorder=4,
        )
        ax.bar(
            x,
            height,
            width=width,
            facecolor=(1, 1, 1, 0),
            edgecolor=color,
            linewidth=0.65,
            zorder=5,
        )


def plot_grouped_bars(ax, rows, metric: str) -> None:
    values = metric_values(rows, metric)
    group_step = 1.0
    bar_w = 0.085
    inner_step = bar_w * 1.03
    group_centers = [idx * group_step for idx in range(len(GROUPS))]
    span = inner_step * (len(SYSTEM_ORDER) - 1)

    for group_idx, group_values in enumerate(values):
        center = group_centers[group_idx]
        start = center - span / 2.0
        for system_idx, system in enumerate(SYSTEM_ORDER):
            x = start + system_idx * inner_step
            draw_bar(ax, x, group_values[system_idx], bar_w, system)

    ax.set_xticks(group_centers)
    ax.set_xticklabels([label for _workload, _rf, label in GROUPS])
    ax.set_xlim(group_centers[0] - 0.58, group_centers[-1] + 0.58)

    flat_values = [value for group in values for value in group if math.isfinite(value)]
    max_value = max(flat_values, default=1.0)
    ax.set_ylim(0, max_value * 1.16 if max_value > 0 else 1.0)
    style_axis(ax)


def legend_handles() -> list[Patch]:
    handles = []
    for system in SYSTEM_ORDER:
        style = SYSTEM_STYLES[system]
        handles.append(
            Patch(
                facecolor=style["color"],
                edgecolor="white" if style["rdma"] else style["color"],
                hatch="///" if style["rdma"] else None,
                label=SYSTEM_LABELS[system],
            )
        )
    return handles


def plot(input_path: Path, output_path: Path) -> None:
    rows = load_rows(input_path)

    output_path.parent.mkdir(parents=True, exist_ok=True)
    for png in output_path.parent.glob("*.png"):
        png.unlink()

    ax_w = (FIG_W - AX_LEFT - AX_RIGHT - AX_GAP) / 2.0
    fig = plt.figure(figsize=(FIG_W, FIG_H))
    ax_cpu = fig.add_axes([AX_LEFT / FIG_W, AX_BOTTOM / FIG_H, ax_w / FIG_W, AX_H / FIG_H])
    ax_eff = fig.add_axes([
        (AX_LEFT + ax_w + AX_GAP) / FIG_W,
        AX_BOTTOM / FIG_H,
        ax_w / FIG_W,
        AX_H / FIG_H,
    ])

    plot_grouped_bars(ax_cpu, rows, "cpu_time_1k_core_seconds")
    ax_cpu.set_ylabel("Total CPU Time\n(10^3 core-s)", labelpad=1.0)
    ax_cpu.text(
        0.5,
        -0.36,
        "(a) Total CPU Cost",
        ha="center",
        va="top",
        transform=ax_cpu.transAxes,
        fontsize=FONT_SIZE,
        fontweight="normal",
    )

    plot_grouped_bars(ax_eff, rows, "cpu_efficiency")
    ax_eff.set_ylabel("CPU Efficiency\n(KOPS/core)", labelpad=1.0)
    ax_eff.text(
        0.5,
        -0.36,
        "(b) CPU Efficiency",
        ha="center",
        va="top",
        transform=ax_eff.transAxes,
        fontsize=FONT_SIZE,
        fontweight="normal",
    )

    fig.legend(
        handles=legend_handles(),
        loc="lower center",
        bbox_to_anchor=(0.5, (AX_BOTTOM + AX_H + 0.05) / FIG_H),
        ncol=4,
        frameon=False,
        columnspacing=0.74,
        handlelength=1.20,
        handletextpad=0.34,
        labelspacing=0.10,
        borderpad=0.0,
        borderaxespad=0.0,
    )

    fig.savefig(output_path)
    plt.close(fig)
    print(f"figure={output_path}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--input",
        type=Path,
        default=(
            repo_root()
            / "plot/evaluation/04_overall_performance/tables/"
            / "20260625_topology_fixed_full8_merged_r02/observed_all_status_summary_by_rf.tsv"
        ),
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=(
            repo_root()
            / "plot/evaluation/04_overall_performance/figures/"
            / "20260625_topology_fixed_full8_merged_r02/overall_cpu_t16.pdf"
        ),
    )
    args = parser.parse_args()
    plot(args.input, args.output)


if __name__ == "__main__":
    main()

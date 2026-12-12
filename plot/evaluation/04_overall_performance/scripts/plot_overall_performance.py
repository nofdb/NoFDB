#!/usr/bin/env python3

import argparse
import csv
import math
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.legend_handler import HandlerTuple
from matplotlib.lines import Line2D


SYSTEM_ORDER = [
    "cassandra",
    "depart",
    "rubbledb",
    "brpc_rocksdb_rdma",
    "brpc_rocksdb_blobfs_rep_bdev_rdma",
    "brpc_rocksdb_ext4_rep_bdev_rdma",
    "nofdb_tcp",
    "nofdb_rdma",
    "nofdb",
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
    "nofdb": "NoFDB",
}
SYSTEM_STYLES = {
    "cassandra": {"color": "#5F6F7D", "marker": "o", "linestyle": "-", "overlay_marker": None},
    "depart": {"color": "#2E8B57", "marker": "s", "linestyle": "-", "overlay_marker": None},
    "rubbledb": {"color": "#7A4FA3", "marker": "h", "linestyle": "-", "overlay_marker": None},
    "brpc_rocksdb_rdma": {
        "color": "#B3342B",
        "marker": "p",
        "linestyle": (0, (3.8, 2.0)),
        "overlay_marker": "o",
    },
    "brpc_rocksdb_blobfs_rep_bdev_rdma": {
        "color": "#D17A22",
        "marker": "P",
        "linestyle": (0, (3.8, 2.0)),
        "overlay_marker": "o",
    },
    "brpc_rocksdb_ext4_rep_bdev_rdma": {
        "color": "#8C6D31",
        "marker": "X",
        "linestyle": (0, (3.8, 2.0)),
        "overlay_marker": "o",
    },
    "nofdb_tcp": {"color": "#0B63A5", "marker": "D", "linestyle": "-", "overlay_marker": None},
    "nofdb_rdma": {
        "color": "#0B63A5",
        "marker": "D",
        "linestyle": (0, (3.8, 2.0)),
        "overlay_marker": "o",
    },
    "nofdb": {"color": "#0B63A5", "marker": "D", "linestyle": "-", "overlay_marker": None},
}
PLOT_STATUSES = {"ok", "usable_non_ok_returns"}

SCENARIOS = [
    ("random_read", 2, "Random Read, RF=2"),
    ("random_read", 3, "Random Read, RF=3"),
    ("random_write", 2, "Random Write, RF=2"),
    ("random_write", 3, "Random Write, RF=3"),
]
PLOT_ROWS = [
    ("p99_latency_us", "p99 Latency (µs)"),
    ("server_cpu_time_core_seconds", "Server CPU Time (core-s)"),
]
NUMERIC_FIELDS = [
    "throughput_kops",
    "p99_latency_us",
    "server_cpu_utilization_percent",
    "server_cpu_user_time_core_seconds",
    "server_cpu_system_time_core_seconds",
    "server_cpu_time_core_seconds",
]
THREAD_ORDER = [1, 2, 4, 8, 16]
PLOT_FONT_SIZE = 9.8

plt.rcParams.update({
    "figure.dpi": 150,
    "savefig.dpi": 300,
    "pdf.fonttype": 42,
    "ps.fonttype": 42,
    "font.family": "serif",
    "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
    "font.size": PLOT_FONT_SIZE,
    "axes.labelsize": PLOT_FONT_SIZE,
    "axes.titlesize": PLOT_FONT_SIZE,
    "legend.fontsize": PLOT_FONT_SIZE,
    "xtick.labelsize": PLOT_FONT_SIZE,
    "ytick.labelsize": PLOT_FONT_SIZE,
    "axes.linewidth": 0.75,
    "xtick.major.width": 0.7,
    "ytick.major.width": 0.7,
    "xtick.direction": "out",
    "ytick.direction": "out",
})


def repo_root() -> Path:
    return Path(__file__).resolve().parents[4]


def to_float(value: str) -> float:
    if value == "":
        return math.nan
    return float(value)


def load_rows(path: Path) -> list[dict[str, object]]:
    rows = []
    with path.open(newline="") as fh:
        reader = csv.DictReader(fh, delimiter="\t")
        for row in reader:
            converted = dict(row)
            converted["replication_factor"] = int(row["replication_factor"])
            converted["client_threads"] = int(row["client_threads"])
            for key in NUMERIC_FIELDS:
                converted[key] = to_float(row.get(key, ""))
            rows.append(converted)
    return rows


def row_index(rows: list[dict[str, object]]) -> dict[tuple[str, str, int, int], dict[str, object]]:
    return {
        (
            str(row["system"]),
            str(row["workload"]),
            int(row["replication_factor"]),
            int(row["client_threads"]),
        ): row
        for row in rows
        if row.get("status") in PLOT_STATUSES
    }


def style_axis(ax):
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, which="major", color="#dedede", linewidth=0.5)
    ax.set_axisbelow(True)
    ax.tick_params(axis="both", which="major", pad=1.5, length=3.0)


def subplot_label(index: int, title: str) -> str:
    return f"({chr(ord('a') + index)}) {title}"


def plot(input_path: Path, output_path: Path) -> None:
    rows = load_rows(input_path)
    indexed = row_index(rows)
    present_systems = [
        system
        for system in SYSTEM_ORDER
        if any(row["system"] == system and row.get("status") in PLOT_STATUSES for row in rows)
    ]

    fig, axes = plt.subplots(len(PLOT_ROWS), len(SCENARIOS), figsize=(7.25, 4.25))

    for row_idx, (y_key, y_label) in enumerate(PLOT_ROWS):
        for scenario_idx, (workload, rf, title) in enumerate(SCENARIOS):
            ax = axes[row_idx][scenario_idx]
            style_axis(ax)
            ax.set_xlabel("Throughput (KOPS)", labelpad=1)
            ax.set_ylabel(y_label, labelpad=1)
            ax.text(
                0.5,
                -0.39,
                subplot_label(row_idx * len(SCENARIOS) + scenario_idx, title),
                ha="center",
                va="top",
                transform=ax.transAxes,
                clip_on=False,
            )

            for system in present_systems:
                x_values = []
                y_values = []
                for threads in THREAD_ORDER:
                    row = indexed.get((system, workload, rf, threads))
                    if row:
                        x_values.append(row["throughput_kops"])
                        y_values.append(row[y_key])
                    else:
                        x_values.append(math.nan)
                        y_values.append(math.nan)
                style = SYSTEM_STYLES[system]
                ax.plot(
                    x_values,
                    y_values,
                    color=style["color"],
                    linestyle=style["linestyle"],
                    linewidth=1.25,
                    marker=style["marker"],
                    markersize=3.5,
                    markerfacecolor="white",
                    markeredgecolor=style["color"],
                    markeredgewidth=1.0,
                    label=SYSTEM_LABELS[system],
                    zorder=3,
                )
                if style["overlay_marker"]:
                    ax.plot(
                        x_values,
                        y_values,
                        color=style["color"],
                        linestyle="None",
                        marker=style["overlay_marker"],
                        markersize=1.25,
                        markerfacecolor=style["color"],
                        markeredgecolor=style["color"],
                        markeredgewidth=0.6,
                        zorder=3,
                    )

    handles = []
    labels = []
    for system in present_systems:
        style = SYSTEM_STYLES[system]
        handle = Line2D(
            [0],
            [0],
            color=style["color"],
            linestyle=style["linestyle"],
            linewidth=1.25,
            marker=style["marker"],
            markersize=4.2,
            markerfacecolor="white",
            markeredgecolor=style["color"],
            markeredgewidth=1.0,
        )
        if style["overlay_marker"]:
            inner = Line2D(
                [0],
                [0],
                color=style["color"],
                linestyle="None",
                marker=style["overlay_marker"],
                markersize=1.35,
                markerfacecolor=style["color"],
                markeredgecolor=style["color"],
                markeredgewidth=0.6,
            )
            handle = (handle, inner)
        handles.append(handle)
        labels.append(SYSTEM_LABELS[system])

    if handles:
        fig.legend(
            handles,
            labels,
            loc="upper center",
            bbox_to_anchor=(0.5, 0.985),
            ncol=max(1, len(handles)),
            frameon=False,
            handlelength=1.55,
            columnspacing=1.05,
            handletextpad=0.45,
            handler_map={tuple: HandlerTuple(ndivide=1, pad=0.0)},
        )
    fig.subplots_adjust(left=0.065, right=0.995, bottom=0.14, top=0.88, wspace=0.42, hspace=0.75)
    output_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(output_path, bbox_inches="tight", pad_inches=0.01)
    plt.close(fig)
    print(f"wrote {output_path}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--input",
        type=Path,
        default=repo_root() / "data/evaluation/04_overall_performance/paper_current/metrics.tsv",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=repo_root() / "plot/evaluation/04_overall_performance/figures/paper_current/overall_performance_matrix.pdf",
    )
    args = parser.parse_args()
    plot(args.input, args.output)


if __name__ == "__main__":
    main()

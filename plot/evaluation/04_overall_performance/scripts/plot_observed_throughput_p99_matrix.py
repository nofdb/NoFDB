#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import math
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.legend_handler import HandlerTuple
from matplotlib.lines import Line2D
from matplotlib.ticker import MaxNLocator


THREAD_ORDER = [1, 2, 4, 8, 16]

TCP_SYSTEMS = ["cassandra", "depart", "rubbledb", "nofdb_tcp"]
RDMA_SYSTEMS = [
    "brpc_rocksdb_rdma",
    "brpc_rocksdb_blobfs_rep_bdev_rdma",
    "brpc_rocksdb_ext4_rep_bdev_rdma",
    "nofdb_rdma",
]
RDMA_LEGEND_SYSTEMS = [
    "brpc_rocksdb_rdma",
    "nofdb_rdma",
    "brpc_rocksdb_ext4_rep_bdev_rdma",
    "brpc_rocksdb_blobfs_rep_bdev_rdma",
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
}

WORKLOAD_ROWS = [
    ("random_write", "Random Write"),
    ("random_read", "Random Read"),
]
RF_COLUMNS = [2, 3]

FONT_SIZE = 10.8
LINE_ALPHA = 0.58

AX_W = 1.32
AX_H = AX_W * 0.80
AX_LEFT = 0.62
AX_RIGHT = 0.16
AX_GAP = 0.46
AX_BOTTOM = 0.58
AX_ROW_GAP = 0.70
AX_TOP_PAD = 0.38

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
            rows.append({
                "system": row["system"],
                "workload": row["workload"],
                "rf": int(row["rf"]),
                "threads": int(row["threads"]),
                "status": row["status"],
                "throughput_kops": to_float(row["throughput_kops"]),
                "p99_latency_us": to_float(row["p99_latency_us"]),
            })
    return rows


def style_axis(ax, show_ylabel: bool, y_label: str) -> None:
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, which="major", color="#dedede", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="both", which="major", pad=1.6, length=3.0)
    ax.xaxis.set_major_locator(MaxNLocator(nbins=5))
    ax.yaxis.set_major_locator(MaxNLocator(nbins=5))
    ax.set_xlabel("Throughput (KOPS)", labelpad=1.0)
    if show_ylabel:
        ax.set_ylabel(y_label, labelpad=1.0)
    else:
        ax.set_ylabel("")


def plot_system(ax, rows: list[dict[str, object]], system: str, y_scale: float) -> None:
    points = [r for r in rows if r["system"] == system]
    by_thread = {int(r["threads"]): r for r in points}
    xs = []
    ys = []
    for thread in THREAD_ORDER:
        row = by_thread.get(thread)
        if row is None:
            xs.append(math.nan)
            ys.append(math.nan)
        else:
            xs.append(float(row["throughput_kops"]))
            ys.append(float(row["p99_latency_us"]) * y_scale)

    style = SYSTEM_STYLES[system]
    line_style = {
        "color": style["color"],
        "linestyle": style["linestyle"],
        "linewidth": 1.35,
        "alpha": LINE_ALPHA,
        "zorder": 2,
    }
    marker_style = {
        "color": style["color"],
        "linestyle": "None",
        "marker": style["marker"],
        "markersize": 4.8,
        "markerfacecolor": "white",
        "markeredgecolor": style["color"],
        "markeredgewidth": 1.05,
        "clip_on": False,
        "zorder": 4,
    }
    ax.plot(
        xs,
        ys,
        **line_style,
    )
    ax.plot(
        xs,
        ys,
        **marker_style,
    )
    if style["overlay_marker"]:
        ax.plot(
            xs,
            ys,
            color=style["color"],
            linestyle="None",
            marker=style["overlay_marker"],
            markersize=1.45,
            markerfacecolor=style["color"],
            markeredgecolor=style["color"],
            markeredgewidth=0.65,
            clip_on=False,
            zorder=marker_style["zorder"],
        )


def scenario_rows(
    rows: list[dict[str, object]], workload: str, rf: int, transport: str
) -> list[dict[str, object]]:
    systems = TCP_SYSTEMS if transport == "tcp" else RDMA_SYSTEMS
    return [
        r for r in rows
        if r["workload"] == workload and int(r["rf"]) == rf and r["system"] in systems
    ]


def scale_axis(ax, rows: list[dict[str, object]], y_scale: float) -> None:
    xs = [float(r["throughput_kops"]) for r in rows if math.isfinite(float(r["throughput_kops"]))]
    ys = [
        float(r["p99_latency_us"]) * y_scale
        for r in rows
        if math.isfinite(float(r["p99_latency_us"]))
    ]
    max_x = max(xs, default=1.0)
    max_y = max(ys, default=1.0)
    ax.set_xlim(0, max_x * 1.08 if max_x > 0 else 1.0)
    ax.set_ylim(0, max_y * 1.12 if max_y > 0 else 1.0)


def legend_handle(system: str) -> Line2D:
    style = SYSTEM_STYLES[system]
    base = Line2D(
        [0],
        [0],
        color=style["color"],
        linestyle=style["linestyle"],
        linewidth=1.35,
        marker=style["marker"],
        markersize=5.0,
        markerfacecolor="white",
        markeredgecolor=style["color"],
        markeredgewidth=1.05,
    )
    if not style["overlay_marker"]:
        return base
    inner = Line2D(
        [0],
        [0],
        color=style["color"],
        linestyle="None",
        marker=style["overlay_marker"],
        markersize=1.55,
        markerfacecolor=style["color"],
        markeredgecolor=style["color"],
        markeredgewidth=0.65,
    )
    return (base, inner)


def plot_transport_matrix(rows: list[dict[str, object]], transport: str, output_path: Path) -> None:
    systems = TCP_SYSTEMS if transport == "tcp" else RDMA_SYSTEMS
    y_scale = 0.001 if transport == "tcp" else 1.0
    y_label = "p99 Latency (ms)" if transport == "tcp" else "p99 Latency (µs)"

    output_path.parent.mkdir(parents=True, exist_ok=True)
    for png in output_path.parent.glob("*.png"):
        png.unlink()

    fig_w = AX_LEFT + (AX_W * 2) + AX_GAP + AX_RIGHT
    fig_h = AX_BOTTOM + (AX_H * 2) + AX_ROW_GAP + AX_TOP_PAD
    fig = plt.figure(figsize=(fig_w, fig_h))

    row_y = {
        0: AX_BOTTOM + AX_H + AX_ROW_GAP,
        1: AX_BOTTOM,
    }
    for row_idx, (workload, title) in enumerate(WORKLOAD_ROWS):
        for col_idx, rf in enumerate(RF_COLUMNS):
            left = AX_LEFT + col_idx * (AX_W + AX_GAP)
            bottom = row_y[row_idx]
            ax = fig.add_axes([left / fig_w, bottom / fig_h, AX_W / fig_w, AX_H / fig_h])
            style_axis(ax, show_ylabel=(col_idx == 0), y_label=y_label)

            subset = scenario_rows(rows, workload, rf, transport)
            for system in systems:
                plot_system(ax, subset, system, y_scale)
            scale_axis(ax, subset, y_scale)

            subfigure_index = row_idx * len(RF_COLUMNS) + col_idx
            ax.text(
                0.5,
                -0.39,
                f"({chr(ord('a') + subfigure_index)}) {title}, RF={rf}",
                ha="center",
                va="top",
                transform=ax.transAxes,
                clip_on=False,
                fontsize=FONT_SIZE,
                fontweight="normal",
            )

    legend_systems = RDMA_LEGEND_SYSTEMS if transport == "rdma" else systems
    fig.legend(
        [legend_handle(system) for system in legend_systems],
        [SYSTEM_LABELS[system] for system in legend_systems],
        loc="lower center",
        bbox_to_anchor=(0.5, (AX_BOTTOM + 2 * AX_H + AX_ROW_GAP + 0.04) / fig_h),
        ncol=2,
        frameon=False,
        columnspacing=0.48,
        handlelength=1.15,
        handletextpad=0.28,
        labelspacing=0.10,
        borderpad=0.0,
        borderaxespad=0.0,
        handler_map={tuple: HandlerTuple(ndivide=1, pad=0.0)},
    )

    fig.savefig(output_path)
    plt.close(fig)
    print(f"figure={output_path}")


def split_output_paths(output_path: Path) -> tuple[Path, Path]:
    if output_path.suffix.lower() == ".pdf":
        return (
            output_path.with_name(f"{output_path.stem}_tcp.pdf"),
            output_path.with_name(f"{output_path.stem}_rdma.pdf"),
        )
    return (
        output_path / "overall_throughput_p99_matrix_tcp.pdf",
        output_path / "overall_throughput_p99_matrix_rdma.pdf",
    )


def plot(
    input_path: Path,
    output_path: Path,
    output_tcp: Path | None = None,
    output_rdma: Path | None = None,
) -> tuple[Path, Path]:
    rows = load_rows(input_path)
    if output_tcp is None or output_rdma is None:
        default_tcp, default_rdma = split_output_paths(output_path)
        output_tcp = output_tcp or default_tcp
        output_rdma = output_rdma or default_rdma

    plot_transport_matrix(rows, "tcp", output_tcp)
    plot_transport_matrix(rows, "rdma", output_rdma)
    if output_path.suffix.lower() == ".pdf" and output_path not in {output_tcp, output_rdma}:
        output_path.unlink(missing_ok=True)
    return output_tcp, output_rdma


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--input",
        type=Path,
        default=(
            repo_root()
            / "data/evaluation/04_overall_performance/paper_current/"
            / "observed_all_status_summary_by_rf.tsv"
        ),
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=(
            repo_root()
            / "plot/evaluation/04_overall_performance/figures/paper_current/"
            / "overall_throughput_p99_matrix.pdf"
        ),
    )
    parser.add_argument("--output-tcp", type=Path, default=None)
    parser.add_argument("--output-rdma", type=Path, default=None)
    args = parser.parse_args()
    plot(args.input, args.output, args.output_tcp, args.output_rdma)


if __name__ == "__main__":
    main()

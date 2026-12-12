#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import math
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.lines import Line2D
from matplotlib.patches import Patch
from matplotlib.ticker import MaxNLocator


METHOD_ORDER = [
    "rocksdb_native",
    "rocksdb_ext4_spdk",
    "rocksdb_blobfs_spdk",
    "nofdb_local_owner",
    "local_spdk_bdev",
]

BREAKDOWN_METHODS = METHOD_ORDER

METHOD_LABELS = {
    "rocksdb_native": "Original RocksDB",
    "rocksdb_ext4_spdk": "RocksDB ext4/SPDK",
    "rocksdb_blobfs_spdk": "RocksDB BlobFS/SPDK",
    "nofdb_local_owner": "NoFDB",
    "local_spdk_bdev": "Local SPDK bdev",
}

BREAKDOWN_LABELS = {
    "rocksdb_native": "RocksDB",
    "rocksdb_ext4_spdk": "ext4",
    "rocksdb_blobfs_spdk": "BlobFS",
    "nofdb_local_owner": "NoFDB",
    "local_spdk_bdev": "bdev",
}

COMBINED_METHOD_LABELS = {
    "rocksdb_native": "Original RocksDB",
    "rocksdb_ext4_spdk": "RocksDB ext4/SPDK",
    "rocksdb_blobfs_spdk": "RocksDB BlobFS/SPDK",
    "nofdb_local_owner": "NoFDB",
    "local_spdk_bdev": "SPDK bdev",
}

COMBINED_BAR_LABELS = {
    "rocksdb_native": "RDB",
    "rocksdb_ext4_spdk": "ext4",
    "rocksdb_blobfs_spdk": "BlobFS",
    "nofdb_local_owner": "NoFDB",
    "local_spdk_bdev": "bdev",
}

METHOD_STYLES = {
    "rocksdb_native": {"color": "#5F6F7D", "marker": "o"},
    "rocksdb_ext4_spdk": {"color": "#8C6D31", "marker": "X"},
    "rocksdb_blobfs_spdk": {"color": "#D17A22", "marker": "P"},
    "nofdb_local_owner": {"color": "#0B63A5", "marker": "D"},
    "local_spdk_bdev": {"color": "#2B2B2B", "marker": "H"},
}

SIZE_ORDER = ["1KiB", "4KiB"]
SIZE_BY_TOTAL = {"1024": "1KiB", "4096": "4KiB"}
WORKLOAD_LABELS = {
    "random_write": "Random Write",
    "random_read": "Random Read",
}
THREAD_ORDER = [1, 2, 4, 8]
LINE_ALPHA = 0.58

FONT_SIZE = 10.8

plt.rcParams.update(
    {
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
    }
)


def to_float(value: str | None) -> float:
    if value is None or value == "":
        return math.nan
    try:
        return float(value)
    except ValueError:
        return math.nan


def to_int(value: str | None) -> int | None:
    if value is None or value == "":
        return None
    try:
        return int(float(value))
    except ValueError:
        return None


def load_rows(path: Path) -> list[dict[str, str]]:
    if not path.exists():
        return []
    with path.open(newline="") as fh:
        return list(csv.DictReader(fh, delimiter="\t"))


def size_label(row: dict[str, str]) -> str:
    return SIZE_BY_TOTAL.get(row.get("total_kv_size_bytes", ""), row.get("total_kv_size_bytes", ""))


def style_axis(ax) -> None:
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, which="major", color="#dedede", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="both", which="major", pad=1.6, length=3.0)


def pick_best_rows(rows: list[dict[str, str]], workload: str, total_size: str) -> dict[str, list[dict[str, str]]]:
    selected: dict[str, list[dict[str, str]]] = {}
    for method in METHOD_ORDER:
        points = [
            r
            for r in rows
            if r.get("method") == method
            and r.get("workload") == workload
            and r.get("total_kv_size_bytes") == total_size
            and r.get("status") == "ok"
        ]
        by_thread: dict[int, dict[str, str]] = {}
        for row in points:
            thread = to_int(row.get("threads"))
            if thread is None:
                continue
            by_thread[thread] = row
        selected[method] = [by_thread[t] for t in THREAD_ORDER if t in by_thread]
    return selected


def plot_throughput_p99(rows: list[dict[str, str]], workload: str, out_path: Path) -> None:
    fig, axes = plt.subplots(1, 2, figsize=(6.9, 3.65), sharey=False)
    for panel, (ax, total_size) in enumerate(zip(axes, ["1024", "4096"])):
        style_axis(ax)
        data = pick_best_rows(rows, workload, total_size)
        max_x = 1.0
        max_y = 1.0
        for method in METHOD_ORDER:
            points = data.get(method, [])
            if not points:
                continue
            xs = [to_float(r.get("throughput_kops")) for r in points]
            ys = [to_float(r.get("p99_latency_us")) for r in points]
            pairs = [(x, y) for x, y in zip(xs, ys) if math.isfinite(x) and math.isfinite(y)]
            if not pairs:
                continue
            xs, ys = zip(*pairs)
            max_x = max(max_x, max(xs))
            max_y = max(max_y, max(ys))
            style = METHOD_STYLES[method]
            ax.plot(
                xs,
                ys,
                color=style["color"],
                marker=style["marker"],
                markersize=4.8,
                markerfacecolor="white",
                markeredgecolor=style["color"],
                markeredgewidth=1.0,
                linewidth=1.35,
                zorder=3,
            )
        ax.set_xlim(0, max_x * 1.08)
        ax.set_ylim(0, max_y * 1.12)
        ax.xaxis.set_major_locator(MaxNLocator(nbins=5))
        ax.yaxis.set_major_locator(MaxNLocator(nbins=5))
        ax.set_xlabel("Throughput (KOPS)", labelpad=1.0)
        ax.text(
            0.5,
            -0.28,
            f"({chr(ord('a') + panel)}) {size_label({'total_kv_size_bytes': total_size})}",
            transform=ax.transAxes,
            ha="center",
            va="top",
        )
    axes[0].set_ylabel("p99 Latency (µs)", labelpad=1.0)
    handles = [
        Line2D(
            [0],
            [0],
            color=METHOD_STYLES[m]["color"],
            marker=METHOD_STYLES[m]["marker"],
            markerfacecolor="white",
            markeredgecolor=METHOD_STYLES[m]["color"],
            markeredgewidth=1.0,
            linewidth=1.35,
            markersize=5.0,
            label=METHOD_LABELS[m],
        )
        for m in METHOD_ORDER
    ]
    fig.legend(
        handles=handles,
        loc="upper center",
        bbox_to_anchor=(0.5, 0.995),
        ncol=3,
        frameon=False,
        handlelength=1.6,
        columnspacing=1.0,
        handletextpad=0.45,
        borderaxespad=0.0,
    )
    fig.subplots_adjust(left=0.085, right=0.985, bottom=0.20, top=0.79, wspace=0.30)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, bbox_inches="tight", pad_inches=0.015)
    plt.close(fig)


def breakdown_row(rows: list[dict[str, str]], method: str, workload: str, total_size: str) -> dict[str, str] | None:
    candidates = [
        r
        for r in rows
        if r.get("method") == method
        and r.get("workload") == workload
        and r.get("total_kv_size_bytes") == total_size
        and r.get("threads") == "1"
        and r.get("status") == "ok"
    ]
    if not candidates:
        return None
    return candidates[-1]


def lighten(hex_color: str, amount: float) -> str:
    hex_color = hex_color.lstrip("#")
    rgb = [int(hex_color[i : i + 2], 16) for i in (0, 2, 4)]
    out = [int(c + (255 - c) * amount) for c in rgb]
    return "#" + "".join(f"{c:02X}" for c in out)


def plot_latency_breakdown(rows: list[dict[str, str]], out_path: Path) -> None:
    scenarios = [
        ("random_write", "1024", "(a) 1KiB Random Write"),
        ("random_write", "4096", "(b) 4KiB Random Write"),
        ("random_read", "1024", "(c) 1KiB Random Read"),
        ("random_read", "4096", "(d) 4KiB Random Read"),
    ]
    fig, axes = plt.subplots(2, 2, figsize=(6.9, 3.65), sharey=False)
    for ax, (workload, total_size, title) in zip(axes.ravel(), scenarios):
        style_axis(ax)
        x = list(range(len(BREAKDOWN_METHODS)))
        lsm_values = []
        storage_values = []
        for method in BREAKDOWN_METHODS:
            row = breakdown_row(rows, method, workload, total_size)
            if method == "local_spdk_bdev":
                lsm_values.append(0.0 if row else math.nan)
                storage_values.append(to_float(row.get("avg_latency_us")) if row else math.nan)
            else:
                lsm_values.append(to_float(row.get("avg_lsm_internal_us")) if row else math.nan)
                storage_values.append(to_float(row.get("avg_storage_fg_us")) if row else math.nan)
        width = 0.54
        for idx, method in enumerate(BREAKDOWN_METHODS):
            lsm = 0.0 if not math.isfinite(lsm_values[idx]) else lsm_values[idx]
            storage = 0.0 if not math.isfinite(storage_values[idx]) else storage_values[idx]
            lsm_color = ["#5AAE61", "#6CBA70", "#7BC67F", "#4D9E58", "#7A7A7A"][idx]
            storage_color = ["#4F8FC6", "#609DCF", "#72AAD8", "#3E7FB6", "#6B6B6B"][idx]
            if method != "local_spdk_bdev":
                ax.bar(idx, lsm, width=width, color=lsm_color, edgecolor="white", linewidth=0.8, zorder=3)
            ax.bar(
                idx,
                storage,
                width=width,
                bottom=lsm,
                color=storage_color,
                edgecolor="white",
                linewidth=0.8,
                hatch="///",
                zorder=3,
            )
        ax.set_xticks(x)
        ax.set_xticklabels([BREAKDOWN_LABELS[m] for m in BREAKDOWN_METHODS], rotation=16, ha="right")
        ax.yaxis.set_major_locator(MaxNLocator(nbins=4))
        ax.set_ylabel("Avg Latency (µs)", labelpad=1.0)
        ax.text(0.5, -0.35, title, transform=ax.transAxes, ha="center", va="top")
    handles = [
        Patch(facecolor="#6CBA70", edgecolor="white", label="LSM-tree"),
        Patch(facecolor="#609DCF", edgecolor="white", hatch="///", label="Storage interface"),
    ]
    fig.legend(
        handles=handles,
        loc="upper center",
        bbox_to_anchor=(0.5, 0.995),
        ncol=2,
        frameon=False,
        handlelength=1.4,
        columnspacing=1.4,
        borderaxespad=0.0,
    )
    fig.subplots_adjust(left=0.075, right=0.985, bottom=0.15, top=0.85, wspace=0.27, hspace=0.72)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, bbox_inches="tight", pad_inches=0.015)
    plt.close(fig)


def throughput_points(
    rows: list[dict[str, str]],
    method: str,
    workload: str,
    total_size: str,
) -> list[dict[str, str]]:
    points = [
        r
        for r in rows
        if r.get("method") == method
        and r.get("workload") == workload
        and r.get("total_kv_size_bytes") == total_size
        and r.get("status") == "ok"
    ]
    by_thread: dict[int, dict[str, str]] = {}
    for row in points:
        thread = to_int(row.get("threads"))
        if thread is None:
            continue
        by_thread[thread] = row
    return [by_thread[t] for t in THREAD_ORDER if t in by_thread]


def plot_combined_latency_panel(ax, rows: list[dict[str, str]]) -> None:
    style_axis(ax)
    total_size = "1024"
    workloads = [("random_write", "Write"), ("random_read", "Read")]
    group_centers = [0.0, 1.0]
    width = 0.115
    offsets = [(-2 + idx) * width * 1.18 for idx in range(len(BREAKDOWN_METHODS))]
    for group_idx, (workload, _) in enumerate(workloads):
        center = group_centers[group_idx]
        for idx, method in enumerate(BREAKDOWN_METHODS):
            row = breakdown_row(rows, method, workload, total_size)
            if row is None:
                continue
            style = METHOD_STYLES[method]
            base_color = style["color"]
            if method == "local_spdk_bdev":
                lsm = 0.0
                storage = to_float(row.get("avg_latency_us"))
            else:
                lsm = to_float(row.get("avg_lsm_internal_us"))
                storage = to_float(row.get("avg_storage_fg_us"))
            lsm = 0.0 if not math.isfinite(lsm) else lsm
            storage = 0.0 if not math.isfinite(storage) else storage
            x = center + offsets[idx]
            ax.bar(
                x,
                storage,
                width=width,
                color=base_color,
                edgecolor="white",
                linewidth=0.0,
                hatch="///",
                zorder=3,
            )
            if method != "local_spdk_bdev":
                ax.bar(
                    x,
                    lsm,
                    width=width,
                    bottom=storage,
                    color=lighten(base_color, 0.58),
                    edgecolor=base_color,
                    linewidth=0.0,
                    zorder=3,
                )
    ax.set_xlim(-0.42, 1.42)
    ax.set_xticks(group_centers)
    ax.set_xticklabels([label for _, label in workloads])
    ax.set_xlabel("Workload\n(a) Local latency", labelpad=0.8)
    ax.set_ylabel("Avg Latency (µs)", labelpad=1.0)
    _, y_max = ax.get_ylim()
    ax.set_ylim(0, y_max * 1.12)
    ax.yaxis.set_major_locator(MaxNLocator(nbins=4))
    ax.legend(
        handles=[
            Patch(facecolor="#BFC8D1", edgecolor="white", linewidth=0.0, label="LSM-tree"),
            Patch(facecolor="#66788A", edgecolor="white", linewidth=0.0, hatch="///", label="Storage"),
        ],
        loc="upper left",
        bbox_to_anchor=(0.02, 1.03),
        ncol=2,
        frameon=False,
        handlelength=0.72,
        columnspacing=0.42,
        handletextpad=0.20,
        borderaxespad=0.0,
        prop={"size": FONT_SIZE},
    )


def plot_combined_scaling_panel(
    ax,
    rows: list[dict[str, str]],
    workload: str,
    panel_title: str,
    use_4k_bdev_for_write: bool = False,
) -> None:
    style_axis(ax)
    max_x = 1.0
    max_y = 1.0
    for method in METHOD_ORDER:
        total_size = "1024"
        if use_4k_bdev_for_write and method == "local_spdk_bdev":
            total_size = "4096"
        points = throughput_points(rows, method, workload, total_size)
        if not points:
            continue
        xs = [to_float(r.get("throughput_kops")) for r in points]
        ys = [to_float(r.get("p99_latency_us")) for r in points]
        pairs = [(x, y) for x, y in zip(xs, ys) if math.isfinite(x) and math.isfinite(y)]
        if not pairs:
            continue
        xs, ys = zip(*pairs)
        max_x = max(max_x, max(xs))
        max_y = max(max_y, max(ys))
        style = METHOD_STYLES[method]
        line_style = {
            "color": style["color"],
            "linestyle": "-",
            "linewidth": 1.12,
            "alpha": LINE_ALPHA,
            "zorder": 2,
        }
        marker_style = {
            "color": style["color"],
            "linestyle": "None",
            "marker": style["marker"],
            "markersize": 4.9,
            "markerfacecolor": "white",
            "markeredgecolor": style["color"],
            "markeredgewidth": 1.02,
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
    ax.set_xlim(0, max_x * 1.08)
    ax.set_ylim(0, max_y * 1.12)
    ax.xaxis.set_major_locator(MaxNLocator(nbins=4))
    ax.yaxis.set_major_locator(MaxNLocator(nbins=4))
    ax.set_xlabel(f"Throughput (KOPS)\n{panel_title}", labelpad=0.8)
    if use_4k_bdev_for_write:
        pass


def plot_single_node_combined(rows: list[dict[str, str]], out_path: Path) -> None:
    fig, axes = plt.subplots(
        1,
        3,
        figsize=(7.14, 2.18),
        gridspec_kw={"width_ratios": [1.08, 1.0, 1.0]},
    )
    plot_combined_latency_panel(axes[0], rows)
    plot_combined_scaling_panel(
        axes[1],
        rows,
        "random_write",
        "(b) Random write scalability",
        use_4k_bdev_for_write=True,
    )
    plot_combined_scaling_panel(axes[2], rows, "random_read", "(c) Random read scalability")
    axes[1].set_ylabel("p99 Latency (µs)", labelpad=1.0)
    axes[2].set_ylabel("p99 Latency (µs)", labelpad=1.0)
    legend_handles = [
        Patch(facecolor=METHOD_STYLES[m]["color"], edgecolor="white", label=COMBINED_METHOD_LABELS[m])
        for m in METHOD_ORDER
    ]
    fig.legend(
        handles=legend_handles,
        loc="upper center",
        bbox_to_anchor=(0.50, 0.985),
        ncol=5,
        frameon=False,
        handlelength=0.55,
        columnspacing=0.56,
        handletextpad=0.18,
        borderaxespad=0.0,
        prop={"size": FONT_SIZE},
    )
    fig.subplots_adjust(left=0.058, right=0.995, bottom=0.26, top=0.86, wspace=0.50)
    out_path.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out_path, bbox_inches="tight", pad_inches=0.012)
    plt.close(fig)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--table-dir", type=Path, required=True)
    parser.add_argument("--figure-dir", type=Path, required=True)
    args = parser.parse_args()

    summary_rows = load_rows(args.table_dir / "eval09_summary.tsv")
    if not summary_rows:
        print(f"Eval09 plot skipped: no rows in {args.table_dir / 'eval09_summary.tsv'}")
        return
    plot_single_node_combined(summary_rows, args.figure_dir / "single_node_lsm_tree.pdf")


if __name__ == "__main__":
    main()

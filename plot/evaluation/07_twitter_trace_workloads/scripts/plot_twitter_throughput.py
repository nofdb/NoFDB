#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import math
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.patches import Patch, Rectangle
from matplotlib.ticker import MaxNLocator


TRACE_ORDER = ["cluster12", "cluster15", "cluster19", "cluster27", "cluster31"]
TRACE_LABELS = {
    "cluster12": "C12",
    "cluster15": "C15",
    "cluster19": "C19",
    "cluster27": "C27",
    "cluster31": "C31",
}
RF_ORDER = [2, 3]

TCP_METHODS = ["Cassandra", "DEPART", "RubbleDB", "NoFDB TCP"]
RDMA_METHODS = ["RPC-rep", "ext4 rep-bdev", "BlobFS rep-bdev", "NoFDB RDMA"]
ALL_METHODS = TCP_METHODS + RDMA_METHODS
TCP_LEGEND_ORDER = ["Cassandra", "RubbleDB", "DEPART", "NoFDB TCP"]
RDMA_LEGEND_ORDER = ["RPC-rep", "NoFDB RDMA", "ext4 rep-bdev", "BlobFS rep-bdev"]
METHOD_LABELS = {
    "Cassandra": "Cassandra",
    "DEPART": "DEPART",
    "RubbleDB": "RubbleDB",
    "RPC-rep": "RPC-rep",
    "ext4 rep-bdev": "RocksDB ext4/rep-bdev",
    "BlobFS rep-bdev": "RocksDB BlobFS/rep-bdev",
    "NoFDB TCP": "NoFDB TCP",
    "NoFDB RDMA": "NoFDB RDMA",
}

METHOD_COLORS = {
    "Cassandra": "#596B79",
    "DEPART": "#238A5A",
    "RubbleDB": "#8B4DB3",
    "RPC-rep": "#C43A31",
    "ext4 rep-bdev": "#9A6A2A",
    "BlobFS rep-bdev": "#E07A1F",
    "NoFDB TCP": "#0868B7",
    "NoFDB RDMA": "#0868B7",
}
METHOD_HATCHES = {
    "Cassandra": "\\\\",
    "DEPART": "\\\\",
    "RubbleDB": "\\\\",
    "NoFDB TCP": "\\\\",
    "RPC-rep": "///",
    "ext4 rep-bdev": "///",
    "BlobFS rep-bdev": "///",
    "NoFDB RDMA": "///",
}

FONT_SIZE = 10.8
FIG_W = 7.34
FIG_H = 2.34
AX_LEFT = 0.54
AX_RIGHT = 0.10
AX_GAP = 0.40
AX_BOTTOM = 0.56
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


def method_name(row: dict[str, str]) -> str:
    method = row["method"]
    transport = row["transport"].upper()
    if method == "NoFDB":
        return "NoFDB RDMA" if transport == "RDMA" else "NoFDB TCP"
    return method


def to_float(value: str) -> float:
    if value in {"", "NA", "nan", "-nan"}:
        return math.nan
    return float(value)


def load_rows(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def normalize_rows(summary_path: Path) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for row in load_rows(summary_path):
        if row["phase"] != "run" or row["operation_section"] != "OVERALL":
            continue
        method = method_name(row)
        if method not in ALL_METHODS:
            continue
        trace = row["trace"]
        if trace not in TRACE_ORDER:
            continue
        try:
            rf = int(row["replication_factor"])
        except ValueError:
            continue
        if rf not in RF_ORDER:
            continue
        rows.append({
            "transport": row["transport"].upper(),
            "method": method,
            "replication_factor": str(rf),
            "trace": trace,
            "trace_label": TRACE_LABELS[trace],
            "throughput_kops": f"{to_float(row['throughput_ops_per_sec']) / 1000.0:.6f}",
            "source_run_id": row["source_run_id"],
            "source_path": row["source_path"],
        })
    rows.sort(key=lambda row: (
        row["transport"],
        ALL_METHODS.index(row["method"]),
        int(row["replication_factor"]),
        TRACE_ORDER.index(row["trace"]),
    ))
    return rows


def write_normalized(path: Path, rows: list[dict[str, str]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fields = [
        "transport",
        "method",
        "replication_factor",
        "trace",
        "trace_label",
        "throughput_kops",
        "source_run_id",
        "source_path",
    ]
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, delimiter="\t")
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def index_rows(rows: list[dict[str, str]]) -> dict[tuple[str, str, int, str], float]:
    indexed: dict[tuple[str, str, int, str], float] = {}
    for row in rows:
        indexed[
            (
                row["transport"],
                row["method"],
                int(row["replication_factor"]),
                row["trace"],
            )
        ] = float(row["throughput_kops"])
    return indexed


def x_positions() -> tuple[list[float], list[str], dict[tuple[int, str], float], float]:
    centers: list[float] = []
    labels: list[str] = []
    mapping: dict[tuple[int, str], float] = {}
    rf_gap = 0.55
    for rf_idx, rf in enumerate(RF_ORDER):
        base = rf_idx * (len(TRACE_ORDER) + rf_gap)
        for trace_idx, trace in enumerate(TRACE_ORDER):
            x = base + trace_idx
            centers.append(x)
            labels.append(TRACE_LABELS[trace])
            mapping[(rf, trace)] = x
    separator = len(TRACE_ORDER) - 0.5 + rf_gap / 2.0
    return centers, labels, mapping, separator


def style_axis(ax, title: str, y_label: bool) -> None:
    ax.set_title("")
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.grid(True, axis="y", which="major", color="#dedede", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.yaxis.set_major_locator(MaxNLocator(nbins=5))
    ax.tick_params(axis="x", which="major", pad=1.3, length=2.5)
    ax.tick_params(axis="y", which="major", pad=1.5, length=3.0)
    if y_label:
        ax.set_ylabel("Throughput (KOPS)", labelpad=1.0)
    else:
        ax.set_ylabel("")
    ax.text(
        0.5,
        -0.34,
        title,
        ha="center",
        va="top",
        transform=ax.transAxes,
        clip_on=False,
        fontsize=FONT_SIZE,
        fontweight="normal",
    )


def draw_bars(
    ax,
    indexed: dict[tuple[str, str, int, str], float],
    transport: str,
    methods: list[str],
) -> None:
    centers, labels, mapping, separator = x_positions()
    bar_width = 0.17
    offsets = [(idx - (len(methods) - 1) / 2.0) * bar_width for idx in range(len(methods))]
    ymax = 0.0

    for method, offset in zip(methods, offsets):
        color = METHOD_COLORS[method]
        xs: list[float] = []
        ys: list[float] = []
        for rf in RF_ORDER:
            for trace in TRACE_ORDER:
                xs.append(mapping[(rf, trace)] + offset)
                ys.append(indexed.get((transport, method, rf, trace), math.nan))
        finite = [value for value in ys if math.isfinite(value)]
        if finite:
            ymax = max(ymax, max(finite))

        bars = ax.bar(
            xs,
            ys,
            width=bar_width * 0.88,
            color=color,
            edgecolor=color,
            linewidth=0.55,
            zorder=3,
        )
        hatch_edge = "#f4f4f4" if transport == "TCP" else "#f2f2f2"
        for bar in bars:
            height = bar.get_height()
            if not math.isfinite(height):
                continue
            x = bar.get_x()
            width = bar.get_width()
            ax.add_patch(Rectangle(
                (x, 0),
                width,
                height,
                facecolor="none",
                edgecolor=hatch_edge,
                hatch=METHOD_HATCHES[method],
                linewidth=0.0,
                zorder=3.2,
            ))
            ax.add_patch(Rectangle(
                (x, 0),
                width,
                height,
                facecolor="none",
                edgecolor=color,
                linewidth=0.55,
                zorder=3.3,
            ))

    ax.plot(
        [separator, separator],
        [-0.25, -0.02],
        color="#cfcfcf",
        linewidth=0.7,
        transform=ax.get_xaxis_transform(),
        clip_on=False,
        zorder=4,
    )
    ax.set_xticks(centers)
    ax.set_xticklabels(labels)
    left = min(centers) - 0.65
    right = max(centers) + 0.65
    ax.set_xlim(left, right)
    ax.set_ylim(0, ymax * 1.13 if ymax > 0 else 1.0)

    rf2_center = sum(mapping[(2, trace)] for trace in TRACE_ORDER) / len(TRACE_ORDER)
    rf3_center = sum(mapping[(3, trace)] for trace in TRACE_ORDER) / len(TRACE_ORDER)
    ax.text(rf2_center, -0.215, "RF=2", ha="center", va="top", transform=ax.get_xaxis_transform())
    ax.text(rf3_center, -0.215, "RF=3", ha="center", va="top", transform=ax.get_xaxis_transform())


def legend_handles(methods: list[str]) -> list[Patch]:
    handles: list[Patch] = []
    for method in methods:
        color = METHOD_COLORS[method]
        hatch_edge = "#f2f2f2" if method in RDMA_METHODS else "#f4f4f4"
        handles.append(Patch(
            facecolor=color,
            edgecolor=hatch_edge,
            hatch=METHOD_HATCHES[method],
            linewidth=0.0,
        ))
    return handles


def plot(rows: list[dict[str, str]], output_path: Path) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    for png in output_path.parent.glob("*.png"):
        png.unlink()

    indexed = index_rows(rows)
    ax_w = (FIG_W - AX_LEFT - AX_RIGHT - AX_GAP) / 2.0
    fig = plt.figure(figsize=(FIG_W, FIG_H))
    tcp_ax = fig.add_axes([AX_LEFT / FIG_W, AX_BOTTOM / FIG_H, ax_w / FIG_W, AX_H / FIG_H])
    rdma_ax = fig.add_axes([
        (AX_LEFT + ax_w + AX_GAP) / FIG_W,
        AX_BOTTOM / FIG_H,
        ax_w / FIG_W,
        AX_H / FIG_H,
    ])

    style_axis(tcp_ax, "(a) TCP-based Methods", y_label=True)
    style_axis(rdma_ax, "(b) RDMA-based Methods", y_label=False)
    draw_bars(tcp_ax, indexed, "TCP", TCP_METHODS)
    draw_bars(rdma_ax, indexed, "RDMA", RDMA_METHODS)

    legend_kwargs = {
        "loc": "lower center",
        "ncol": 2,
        "frameon": False,
        "handlelength": 0.78,
        "handletextpad": 0.25,
        "columnspacing": 0.54,
        "labelspacing": 0.10,
        "borderpad": 0.0,
        "borderaxespad": 0.0,
    }
    tcp_ax.legend(
        legend_handles(TCP_LEGEND_ORDER),
        [METHOD_LABELS[method] for method in TCP_LEGEND_ORDER],
        bbox_to_anchor=(0.5, 1.03),
        **legend_kwargs,
    )
    rdma_ax.legend(
        legend_handles(RDMA_LEGEND_ORDER),
        [METHOD_LABELS[method] for method in RDMA_LEGEND_ORDER],
        bbox_to_anchor=(0.5, 1.03),
        **legend_kwargs,
    )
    fig.savefig(output_path, bbox_inches="tight", pad_inches=0.03)
    plt.close(fig)
    print(f"figure={output_path}")


def main() -> None:
    parser = argparse.ArgumentParser()
    root = repo_root()
    parser.add_argument(
        "--summary",
        type=Path,
        default=root / "data/evaluation/07_twitter_trace_workloads/paper_current/twitter_summary.tsv",
    )
    parser.add_argument(
        "--normalized-out",
        type=Path,
        default=root / "data/evaluation/07_twitter_trace_workloads/paper_current/twitter_throughput_overall.tsv",
    )
    parser.add_argument(
        "--output",
        type=Path,
        default=root / "plot/evaluation/07_twitter_trace_workloads/figures/paper_current/twitter_throughput.pdf",
    )
    args = parser.parse_args()

    rows = normalize_rows(args.summary)
    write_normalized(args.normalized_out, rows)
    print(f"normalized={args.normalized_out}")
    plot(rows, args.output)


if __name__ == "__main__":
    main()

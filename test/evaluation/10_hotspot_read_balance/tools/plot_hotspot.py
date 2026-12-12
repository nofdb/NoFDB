#!/usr/bin/env python3

import argparse
import csv
from collections import defaultdict
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.gridspec import GridSpec
from matplotlib.patches import Patch


SKEWS = [
    ("uniform", "uni."),
    ("zipf_0p70", "0.70"),
    ("zipf_0p80", "0.80"),
    ("zipf_0p90", "0.90"),
    ("zipf_0p99", "0.99"),
]
HANDLERS = ["0", "1", "2"]
COLORS = {
    "0": "#4477AA",
    "1": "#CC6677",
    "2": "#228833",
}
FONT_SIZE = 10.8
FIG_W = 7.34
FIG_H = 2.12


def repo_root() -> Path:
    return Path(__file__).resolve().parents[4]


def parse_args():
    parser = argparse.ArgumentParser()
    root = repo_root()
    parser.add_argument(
        "--summary",
        default=root / "data/evaluation/10_hotspot_read_balance/paper_current/hotspot_handler_latency.tsv",
    )
    parser.add_argument(
        "--out",
        default=root / "plot/evaluation/10_hotspot_read_balance/figures/paper_current/hotspot_handler_balance_latency.pdf",
    )
    parser.add_argument("--transport", default="")
    return parser.parse_args()


def load_rows(path):
    with Path(path).open("r", encoding="utf-8", newline="") as fh:
        return list(csv.DictReader(fh, delimiter="\t"))


def as_float(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def choose_transport(rows, requested):
    transports = sorted({row.get("transport", "") for row in rows if row.get("transport", "")})
    if requested:
        return requested
    if "rdma" in transports:
        return "rdma"
    return transports[0] if transports else ""


def row_index(rows):
    index = {}
    for row in rows:
        if row.get("operation") not in ("READ", "read", ""):
            continue
        key = (
            row.get("transport", ""),
            row.get("cache_mode", ""),
            row.get("skew", ""),
            row.get("handler_id", ""),
        )
        index[key] = row
    return index


def values(index, transport, cache_mode, handler, column):
    out = []
    for skew, _label in SKEWS:
        row = index.get((transport, cache_mode, skew, handler))
        out.append(as_float(row.get(column)) if row else None)
    return out


def clean_values(series):
    return [0.0 if value is None else value for value in series]


def plot_request_share_bars(ax, x, index, transport):
    width = 0.205
    offsets = {"0": -width, "1": 0.0, "2": width}
    for handler in HANDLERS[:3]:
        share = values(index, transport, "cacheon", handler, "request_share_percent")
        if all(value is None for value in share):
            share = values(index, transport, "cacheoff", handler, "request_share_percent")
        ax.bar(
            [pos + offsets[handler] for pos in x],
            clean_values(share),
            width=width,
            color=COLORS[handler],
            linewidth=0,
            zorder=3,
        )


def plot_latency_bars(ax, x, index, transport, column):
    bar_width = 0.12
    cache_offsets = {"cacheoff": -0.225, "cacheon": 0.225}
    handler_offsets = {"0": -bar_width, "1": 0.0, "2": bar_width}
    for cache_mode in ("cacheoff", "cacheon"):
        for handler in HANDLERS:
            series = values(index, transport, cache_mode, handler, column)
            bars = [
                (pos + cache_offsets[cache_mode] + handler_offsets[handler], value)
                for pos, value in zip(x, series)
                if value is not None
            ]
            if not bars:
                continue
            ax.bar(
                [bar[0] for bar in bars],
                [bar[1] for bar in bars],
                width=bar_width,
                color=COLORS[handler],
                edgecolor="white",
                linewidth=0,
                hatch="////" if cache_mode == "cacheon" else None,
                zorder=3,
            )


def configure_axis(ax, ylabel):
    ax.set_ylabel(ylabel, labelpad=1.0)
    ax.grid(axis="y", color="#d8d8d8", linewidth=0.55, alpha=0.75)
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.tick_params(axis="both", direction="out", pad=1.5)


def configure_latency_ticks(avg_ax, p99_ax):
    avg_ax.set_yticks([0, 25, 50, 75, 100])
    p99_ax.set_yticks([0, 50, 100, 150])


def main():
    args = parse_args()
    rows = load_rows(args.summary)
    transport = choose_transport(rows, args.transport)
    if not transport:
        raise SystemExit("no transport rows found")
    rows = [row for row in rows if row.get("transport", "") == transport]
    index = row_index(rows)

    plt.rcParams.update({
        "font.family": "serif",
        "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
        "font.size": FONT_SIZE,
        "axes.labelsize": FONT_SIZE,
        "xtick.labelsize": FONT_SIZE,
        "ytick.labelsize": FONT_SIZE,
        "legend.fontsize": FONT_SIZE,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "hatch.linewidth": 0.6,
    })

    x = list(range(len(SKEWS)))
    xticklabels = [label for _skew, label in SKEWS]
    fig = plt.figure(figsize=(FIG_W, FIG_H), constrained_layout=False)
    grid = GridSpec(1, 3, figure=fig, width_ratios=[0.76, 1.20, 1.20])
    axes = [fig.add_subplot(grid[0, i]) for i in range(3)]

    plot_request_share_bars(axes[0], x, index, transport)
    configure_axis(axes[0], "Request Share (%)")

    plot_latency_bars(axes[1], x, index, transport, "avg_latency_us")
    plot_latency_bars(axes[2], x, index, transport, "p99_latency_us")
    configure_axis(axes[1], "Avg Latency (µs)")
    configure_axis(axes[2], "p99 Latency (µs)")
    configure_latency_ticks(axes[1], axes[2])

    titles = [
        "(a) Handler Request Share",
        "(b) Handler Avg Latency",
        "(c) Handler p99 Latency",
    ]
    for ax, title in zip(axes, titles):
        ax.set_xticks(x)
        ax.set_xticklabels(xticklabels)
        ax.set_xlabel(title, labelpad=4.5)
        ax.xaxis.set_label_position("bottom")
        ax.margins(x=0.02 if ax is axes[0] else 0.005)

    handler_legend = [
        Patch(facecolor=COLORS["0"], edgecolor="white", linewidth=0.35, label="Handler 0"),
        Patch(facecolor=COLORS["1"], edgecolor="white", linewidth=0.35, label="Handler 1"),
        Patch(facecolor=COLORS["2"], edgecolor="white", linewidth=0.35, label="Handler 2"),
        Patch(facecolor="#777777", edgecolor="white", linewidth=0.35, label="w/o cache"),
        Patch(facecolor="#777777", edgecolor="white", linewidth=0.35, hatch="////", label="w/ cache"),
    ]
    fig.legend(
        handles=handler_legend,
        loc="upper center",
        bbox_to_anchor=(0.5, 0.97),
        ncol=5,
        frameon=False,
        handlelength=1.05,
        columnspacing=0.46,
        handletextpad=0.35,
    )
    fig.subplots_adjust(left=0.071, right=0.997, top=0.80, bottom=0.265, wspace=0.28)

    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(out, bbox_inches="tight", pad_inches=0.01)


if __name__ == "__main__":
    main()

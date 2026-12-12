#!/usr/bin/env python3
"""Plot the Eval10 random versus single-key throughput comparison."""

from __future__ import annotations

import argparse
import csv
import io
import math
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
from matplotlib.patches import Patch


WORKLOADS = ("read", "write")
DISTRIBUTIONS = ("uniform_random", "single_hot")
CACHE_MODES = ("cache_off", "cache_on")
THREADS = (1, 2, 4, 8, 16)

COLORS = {"uniform_random": "#4477AA", "single_hot": "#CC6677"}
LABELS = {"uniform_random": "Random", "single_hot": "Single key"}
CACHE_LABELS = {"cache_off": "w/o cache", "cache_on": "w/ cache"}
BAR_HATCH = "////"
# Figure 17 uses four slashes before a 0.7267 LaTeX scale. Six slashes here
# compensate for this figure's 1.0205 scale and match the displayed spacing.
LEGEND_HATCH = "//////"

# Figure 17 is rendered at 0.95\textwidth from a 517.437 bp-wide PDF.
# Match its displayed 7.9 pt typography and 1.34 in height at 0.60\textwidth.
FIG_W = 3.38
FIG_H = 1.28
FONT_SIZE = 7.7


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input", required=True, type=Path)
    parser.add_argument("--pdf", required=True, type=Path)
    parser.add_argument("--png", type=Path)
    return parser.parse_args()


def load_rows(path: Path):
    metadata = {}
    data_lines = []
    for raw in path.read_text(encoding="utf-8").splitlines():
        if raw.startswith("#"):
            item = raw[1:].strip()
            if "=" in item:
                key, value = item.split("=", 1)
                metadata[key.strip()] = value.strip()
            continue
        if raw.strip():
            data_lines.append(raw)

    reader = csv.DictReader(io.StringIO("\n".join(data_lines)), delimiter="\t")
    required = {
        "workload", "distribution", "cache_mode", "client_threads", "throughput_kops"
    }
    if reader.fieldnames is None or not required.issubset(reader.fieldnames):
        raise SystemExit(f"missing required columns: {sorted(required)}")

    rows = []
    for row in reader:
        rows.append(
            {
                "workload": row["workload"],
                "distribution": row["distribution"],
                "cache_mode": row["cache_mode"],
                "client_threads": int(row["client_threads"]),
                "throughput_kops": float(row["throughput_kops"]),
            }
        )
    return metadata, rows


def index_rows(rows):
    summary = {}
    for row in rows:
        key = (
            row["workload"], row["distribution"], row["cache_mode"],
            row["client_threads"],
        )
        if key in summary:
            raise SystemExit(f"duplicate condition: {key}")
        value = row["throughput_kops"]
        if value <= 0:
            raise SystemExit(f"non-positive throughput for {key}")
        summary[key] = value

    cache_modes = {row["cache_mode"] for row in rows}
    if not cache_modes or not cache_modes.issubset(CACHE_MODES):
        raise SystemExit(f"invalid cache modes: {sorted(cache_modes)}")
    expected = {
        (workload, distribution, cache_mode, threads)
        for workload in WORKLOADS
        for distribution in DISTRIBUTIONS
        for cache_mode in cache_modes
        for threads in THREADS
    }
    missing = sorted(expected - set(summary))
    extra = sorted(set(summary) - expected)
    if missing or extra:
        raise SystemExit(f"unexpected matrix: missing={missing}, extra={extra}")
    return summary, tuple(mode for mode in CACHE_MODES if mode in cache_modes)


def set_style():
    plt.rcParams.update(
        {
            "font.family": "serif",
            "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
            "font.size": FONT_SIZE,
            "axes.labelsize": FONT_SIZE,
            "xtick.labelsize": FONT_SIZE,
            "ytick.labelsize": FONT_SIZE,
            "legend.fontsize": FONT_SIZE,
            "axes.linewidth": 0.58,
            "hatch.linewidth": 0.44,
            "pdf.fonttype": 42,
            "ps.fonttype": 42,
        }
    )


def plot_panel(
    ax, summary, cache_modes, workload, panel_label, ylim, yticks, show_ylabel
):
    x = np.arange(len(THREADS), dtype=float)
    width = 0.17 if len(cache_modes) == 2 else 0.28
    series = [
        (distribution, cache_mode)
        for distribution in DISTRIBUTIONS
        for cache_mode in cache_modes
    ]
    center = (len(series) - 1) / 2

    for index, (distribution, cache_mode) in enumerate(series):
        values = [
            summary[(workload, distribution, cache_mode, t)] for t in THREADS
        ]
        cache_on = cache_mode == "cache_on"
        ax.bar(
            x + (index - center) * width,
            values,
            width=width,
            color=COLORS[distribution],
            edgecolor="white" if cache_on else "none",
            linewidth=0.30 if cache_on else 0,
            hatch=BAR_HATCH if cache_on else None,
            zorder=3,
        )

    ax.set_xticks(x)
    ax.set_xticklabels([str(value) for value in THREADS])
    ax.set_xlim(-0.48, len(THREADS) - 0.52)
    ax.set_ylim(*ylim)
    ax.set_yticks(yticks)
    ax.set_xlabel(f"Client Threads\n{panel_label}", labelpad=1.2, linespacing=1.18)
    if show_ylabel:
        ax.set_ylabel("Throughput (KOPS)", labelpad=0.8)
    ax.grid(axis="y", color="#d8d8d8", linewidth=0.40, alpha=0.75)
    ax.set_axisbelow(True)
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    for spine_name in ("bottom", "left"):
        ax.spines[spine_name].set_zorder(6)
        ax.spines[spine_name].set_linewidth(0.58)
    ax.tick_params(axis="both", direction="out", pad=1.2)


def main():
    args = parse_args()
    metadata, rows = load_rows(args.input)
    if metadata.get("data_class") == "placeholder" and "paper_current" in args.pdf.parts:
        raise SystemExit("placeholder input cannot write to paper_current")
    if (
        metadata.get("contains_measured_data", "").lower() == "false"
        and "paper_current" in args.pdf.parts
    ):
        raise SystemExit("illustrative input cannot write to paper_current")

    summary, cache_modes = index_rows(rows)
    set_style()

    # Keep the established 500-KOPS scale when possible, but never clip a
    # recorded or illustrative bar.  Round expanded limits to 100 KOPS so the
    # three major ticks remain easy to decode at the paper's small print size.
    max_read = max(
        value for (workload, _distribution, _cache_mode, _threads), value
        in summary.items() if workload == "read"
    )
    read_ymax = max(500.0, math.ceil(max_read / 100.0) * 100.0)
    read_yticks = np.linspace(0.0, read_ymax, 3)

    fig, axes = plt.subplots(1, 2, figsize=(FIG_W, FIG_H), sharey=False)
    plot_panel(
        axes[0], summary, cache_modes, "read", "(a) Read", (0, read_ymax),
        read_yticks, True,
    )
    plot_panel(
        axes[1], summary, cache_modes, "write", "(b) Write", (0, 350),
        [0, 100, 200, 300], False,
    )

    distribution_handles = [
        Patch(
            facecolor=COLORS[distribution],
            edgecolor="none",
            linewidth=0,
            label=LABELS[distribution],
        )
        for distribution in DISTRIBUTIONS
    ]
    cache_handles = [
        Patch(
            facecolor="#777777",
            edgecolor="white" if cache_mode == "cache_on" else "none",
            linewidth=0.30 if cache_mode == "cache_on" else 0,
            hatch=LEGEND_HATCH if cache_mode == "cache_on" else None,
            label=CACHE_LABELS[cache_mode],
        )
        for cache_mode in cache_modes
    ]
    fig.legend(
        handles=distribution_handles + cache_handles,
        loc="upper center",
        bbox_to_anchor=(0.52, 0.97),
        ncol=2 + len(cache_modes),
        frameon=False,
        handlelength=1.05,
        columnspacing=0.46,
        handletextpad=0.35,
        borderaxespad=0.0,
    )
    fig.subplots_adjust(left=0.145, right=0.995, top=0.80, bottom=0.27, wspace=0.24)

    args.pdf.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(
        args.pdf,
        bbox_inches="tight",
        pad_inches=0.01,
        metadata={"Title": "Random and single-key throughput"},
    )
    if args.png:
        args.png.parent.mkdir(parents=True, exist_ok=True)
        fig.savefig(args.png, bbox_inches="tight", pad_inches=0.01, dpi=300)
    plt.close(fig)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from pathlib import Path

import matplotlib.pyplot as plt
from matplotlib.patches import Patch, Rectangle
from matplotlib.ticker import MaxNLocator


TRANSPORTS = ("TCP", "RDMA")
RFS = (2, 3)
WORKLOADS = ("random_write", "hotspot_write", "random_read", "hotspot_read")
WORKLOAD_LABELS = {
    "random_write": "Rand.\nwrite",
    "hotspot_write": "Hot.\nwrite",
    "random_read": "Rand.\nread",
    "hotspot_read": "Hot.\nread",
}
VARIANTS = ("default", "no_read_cache", "wal_buffer")
VARIANT_LABELS = {
    "default": "Default NoFDB",
    "no_read_cache": "w/o read cache",
    "wal_buffer": "w/ WAL buffer",
}
COLORS = {
    "default": "#0868B7",
    "no_read_cache": "#67A9CF",
    "wal_buffer": "#084081",
}
HATCHES = {"default": "", "no_read_cache": "\\\\", "wal_buffer": "///"}

FONT_SIZE = 10.8
FIG_W = 7.34
FIG_H = 2.34
AX_LEFT = 0.54
AX_RIGHT = 0.10
AX_GAP = 0.40
AX_BOTTOM = 0.74
AX_H = 1.05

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
    "hatch.linewidth": 0.65,
})


def load_metrics(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as handle:
        rows = list(csv.DictReader(handle))
    expected = {
        (transport, rf, variant, workload)
        for transport in TRANSPORTS
        for rf in RFS
        for workload in WORKLOADS
        for variant in VARIANTS
    }
    actual = {
        (row["transport"], int(row["rf"]), row["variant"], row["workload"])
        for row in rows
    }
    if len(rows) != 48 or actual != expected:
        raise ValueError("metrics must contain exactly the complete 48-point matrix")
    return rows


def positions() -> tuple[dict[tuple[int, str], float], float]:
    mapping: dict[tuple[int, str], float] = {}
    rf_gap = 0.52
    for rf_idx, rf in enumerate(RFS):
        base = rf_idx * (len(WORKLOADS) + rf_gap)
        for workload_idx, workload in enumerate(WORKLOADS):
            mapping[(rf, workload)] = base + workload_idx
    separator = len(WORKLOADS) - 0.5 + rf_gap / 2.0
    return mapping, separator


def draw_panel(ax, rows: list[dict[str, str]], transport: str, ymax: float) -> None:
    index = {
        (int(row["rf"]), row["workload"], row["variant"]): float(row["throughput_kops"])
        for row in rows
        if row["transport"] == transport
    }
    mapping, separator = positions()
    bar_step = 0.205
    width = bar_step * 0.86
    offsets = (-bar_step, 0.0, bar_step)
    for variant, offset in zip(VARIANTS, offsets):
        xs = [mapping[(rf, workload)] + offset for rf in RFS for workload in WORKLOADS]
        ys = [index[(rf, workload, variant)] for rf in RFS for workload in WORKLOADS]
        bars = ax.bar(
            xs, ys, width=width, color=COLORS[variant], edgecolor=COLORS[variant],
            linewidth=0.55, zorder=3,
        )
        if HATCHES[variant]:
            for bar in bars:
                ax.add_patch(Rectangle(
                    (bar.get_x(), 0), bar.get_width(), bar.get_height(),
                    facecolor="none", edgecolor="#f4f4f4",
                    hatch=HATCHES[variant], linewidth=0.0, zorder=3.2,
                ))
                ax.add_patch(Rectangle(
                    (bar.get_x(), 0), bar.get_width(), bar.get_height(),
                    facecolor="none", edgecolor=COLORS[variant],
                    linewidth=0.55, zorder=3.3,
                ))

    centers = [mapping[(rf, workload)] for rf in RFS for workload in WORKLOADS]
    ax.set_xticks(centers)
    ax.set_xticklabels([WORKLOAD_LABELS[workload] for rf in RFS for workload in WORKLOADS])
    ax.set_xlim(min(centers) - 0.58, max(centers) + 0.58)
    ax.set_ylim(0, ymax)
    ax.yaxis.set_major_locator(MaxNLocator(nbins=5))
    ax.grid(True, axis="y", color="#dedede", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.tick_params(axis="x", pad=1.2, length=2.4)
    ax.tick_params(axis="y", pad=1.5, length=3.0)
    ax.plot(
        [separator, separator], [-0.27, -0.02], color="#cfcfcf", linewidth=0.7,
        transform=ax.get_xaxis_transform(), clip_on=False, zorder=4,
    )
    for rf in RFS:
        rf_center = sum(mapping[(rf, workload)] for workload in WORKLOADS) / len(WORKLOADS)
        ax.text(rf_center, -0.365, f"RF={rf}", ha="center", va="top",
                transform=ax.get_xaxis_transform())
    ax.text(0.5, -0.58, f"({'a' if transport == 'TCP' else 'b'}) {transport}",
            ha="center", va="top", transform=ax.transAxes, clip_on=False)


def legend_handles() -> list[Patch]:
    handles: list[Patch] = []
    for variant in VARIANTS:
        handles.append(Patch(
            facecolor=COLORS[variant],
            edgecolor="#f4f4f4" if HATCHES[variant] else COLORS[variant],
            hatch=HATCHES[variant],
            linewidth=0.0 if HATCHES[variant] else 0.55,
        ))
    return handles


def plot(rows: list[dict[str, str]], output: Path) -> None:
    measured_values = {
        transport: [
            float(row["throughput_kops"])
            for row in rows
            if row["transport"] == transport and row["data_status"] == "measured"
        ]
        for transport in TRANSPORTS
    }
    if any(not values for values in measured_values.values()):
        raise ValueError("metrics contain no measured throughput")
    ymax = {
        transport: max(values) * 1.14
        for transport, values in measured_values.items()
    }
    ax_w = (FIG_W - AX_LEFT - AX_RIGHT - AX_GAP) / 2.0
    fig = plt.figure(figsize=(FIG_W, FIG_H))
    tcp_ax = fig.add_axes([AX_LEFT / FIG_W, AX_BOTTOM / FIG_H, ax_w / FIG_W, AX_H / FIG_H])
    rdma_ax = fig.add_axes([
        (AX_LEFT + ax_w + AX_GAP) / FIG_W, AX_BOTTOM / FIG_H,
        ax_w / FIG_W, AX_H / FIG_H,
    ])
    draw_panel(tcp_ax, rows, "TCP", ymax["TCP"])
    draw_panel(rdma_ax, rows, "RDMA", ymax["RDMA"])
    tcp_ax.set_ylabel("Throughput (KOPS)", labelpad=1.0)

    fig.legend(
        legend_handles(), [VARIANT_LABELS[variant] for variant in VARIANTS],
        loc="upper center", bbox_to_anchor=(0.5, 0.88), ncol=3,
        frameon=False, handlelength=1.05, handletextpad=0.30,
        columnspacing=0.85, borderpad=0.0, borderaxespad=0.0,
    )
    output.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(output, bbox_inches="tight", pad_inches=0.03)
    plt.close(fig)
    print(f"figure={output}")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--metrics", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    plot(load_metrics(args.metrics), args.output)


if __name__ == "__main__":
    main()

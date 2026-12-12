#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from collections import defaultdict
from pathlib import Path

import matplotlib as mpl
import matplotlib.pyplot as plt
import numpy as np


METHODS = [
    ("rocksdb_ext4", "RocksDB ext4/SPDK"),
    ("rocksdb_blobfs", "RocksDB BlobFS/SPDK"),
    ("nofdb", "NoFDB"),
]

METHOD_COLORS = {
    "rocksdb_ext4": "#8C6D31",
    "rocksdb_blobfs": "#D17A22",
    "nofdb": "#0B63A5",
}

COMPONENTS = [
    ("filesystem", "File system", ("filesystem_open",), 0.46, "////"),
    (
        "lsm_tree",
        "LSM-tree",
        ("rocksdb_open", "metadata_recovery", "wal_replay", "other_open"),
        0.08,
        "",
    ),
]


def read_tsv(path: Path):
    with path.open(newline="", encoding="utf-8") as fh:
        yield from csv.DictReader(fh, delimiter="\t")


def record_label(records: int) -> str:
    if records % 1_000_000 == 0:
        return f"{records // 1_000_000}M"
    return str(records)


def lighten(hex_color: str, amount: float) -> str:
    hex_color = hex_color.lstrip("#")
    rgb = [int(hex_color[i : i + 2], 16) for i in (0, 2, 4)]
    out = [int(c + (255 - c) * amount) for c in rgb]
    return "#" + "".join(f"{c:02X}" for c in out)


def setup_matplotlib() -> None:
    mpl.rcParams.update(
        {
            "font.family": "Times New Roman",
            "font.size": 10.8,
            "axes.labelsize": 10.8,
            "xtick.labelsize": 10.8,
            "ytick.labelsize": 10.8,
            "legend.fontsize": 10.8,
            "pdf.fonttype": 42,
            "ps.fonttype": 42,
            "hatch.linewidth": 0.45,
        }
    )


def plot_recovery(ax, summary_rows, segment_rows) -> None:
    record_counts = sorted({int(r["record_count"]) for r in summary_rows})
    segment_map = defaultdict(float)
    for row in segment_rows:
        segment_map[(row["method"], int(row["record_count"]), row["segment"])] += float(
            row["duration_ms"]
        )

    x = np.arange(len(record_counts), dtype=float)
    bar_width = 0.18
    offsets = np.linspace(-bar_width * 1.15, bar_width * 1.15, len(METHODS))

    for method_idx, (method, _) in enumerate(METHODS):
        bottom = np.zeros(len(record_counts))
        xpos = x + offsets[method_idx]
        for _, _, segments, tone, hatch in COMPONENTS:
            values = np.array(
                [
                    sum(segment_map.get((method, records, segment), 0.0) for segment in segments)
                    for records in record_counts
                ]
            )
            if np.all(values == 0):
                continue
            base_color = METHOD_COLORS[method]
            ax.bar(
                xpos,
                values,
                bar_width,
                bottom=bottom,
                color=lighten(base_color, tone),
                edgecolor="#4A4A4A" if hatch else base_color,
                linewidth=0.0,
                hatch=hatch,
                zorder=2,
            )
            bottom += values

    ax.set_xticks(x)
    ax.set_xticklabels([record_label(r) for r in record_counts])
    ax.set_xlabel("Data Scales")
    ax.set_ylabel("Recovery Time (ms)")
    ax.grid(axis="y", color="#dddddd", linewidth=0.55, zorder=0)
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.tick_params(axis="x", pad=1.5)
    ax.tick_params(axis="y", pad=1.5)

    _, y_max = ax.get_ylim()
    ax.set_ylim(0, y_max * 1.12)
    ax.yaxis.set_major_locator(mpl.ticker.MultipleLocator(1000))
    ax.spines["bottom"].set_zorder(6)
    ax.spines["left"].set_zorder(6)

def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--summary", required=True)
    parser.add_argument("--segments", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()

    summary_rows = list(read_tsv(Path(args.summary)))
    segment_rows = list(read_tsv(Path(args.segments)))

    setup_matplotlib()
    fig, ax = plt.subplots(figsize=(3.65, 2.05))
    plot_recovery(ax, summary_rows, segment_rows)
    method_handles = [
        mpl.patches.Patch(facecolor=METHOD_COLORS[method], edgecolor="white", label=label)
        for method, label in METHODS
    ]
    fig.legend(
        handles=method_handles,
        ncol=3,
        loc="upper center",
        bbox_to_anchor=(0.50, 0.995),
        frameon=False,
        fontsize=9.2,
        handlelength=1.0,
        columnspacing=0.42,
        handletextpad=0.25,
        borderaxespad=0.0,
    )
    component_handles = [
        mpl.patches.Patch(
            facecolor="#E5E8EC",
            edgecolor="#4A4A4A",
            linewidth=0.0,
            hatch="////",
            label="File system",
        ),
        mpl.patches.Patch(
            facecolor="#66788A",
            edgecolor="white",
            label="LSM-tree",
        ),
    ]
    fig.legend(
        handles=component_handles,
        ncol=2,
        loc="upper center",
        bbox_to_anchor=(0.50, 0.925),
        frameon=False,
        fontsize=9.2,
        handlelength=1.15,
        columnspacing=0.75,
        handletextpad=0.3,
        borderaxespad=0.0,
    )
    fig.subplots_adjust(left=0.17, right=0.985, bottom=0.260, top=0.810)

    output = Path(args.output)
    output.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(output, bbox_inches="tight", pad_inches=0.015)
    plt.close(fig)


if __name__ == "__main__":
    main()

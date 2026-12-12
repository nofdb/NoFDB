#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from pathlib import Path

import matplotlib.pyplot as plt
import numpy as np


EXPERIMENT_ID = "02_rocksdb_replicated_block_motivation"


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def as_float(row: dict[str, str], key: str) -> float:
    value = row.get(key, "")
    return float(value) if value not in {"", None} else 0.0


def plot_scaling(rows: list[dict[str, str]], pdf: Path, svg: Path) -> None:
    plt.rcParams.update({
        "font.family": "Times New Roman",
        "font.size": 6.5,
        "axes.labelsize": 7,
        "xtick.labelsize": 6.5,
        "ytick.labelsize": 6.5,
        "legend.fontsize": 6.2,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
    })

    order = [
        ("rep_bdev", "rep bdev", "#8C8C8C", "o"),
        ("ext4", "ext4", "#4C78A8", "s"),
        ("blobfs", "BlobFS", "#F58518", "^"),
    ]
    by_system = {name: [] for name, _, _, _ in order}
    for row in rows:
        system = row.get("system", "")
        if system in by_system:
            by_system[system].append(row)
    for values in by_system.values():
        values.sort(key=lambda row: int(row["threads"]))

    fig, ax = plt.subplots(1, 1, figsize=(2.35, 1.30))

    for system, label, color, marker in order:
        values = by_system[system]
        if not values:
            continue
        x = np.array([int(row["threads"]) for row in values], dtype=float)
        y = np.array([as_float(row, "throughput_kops") for row in values], dtype=float)
        ax.plot(
            x,
            y,
            label=label,
            color=color,
            linewidth=1.1,
            marker=marker,
            markersize=2.8,
            markeredgewidth=0.0,
        )

    ax.set_xlabel("Threads", labelpad=0)
    ax.set_ylabel("Throughput (Kops/s)", labelpad=1)
    ax.set_xticks(range(1, 9))
    ax.grid(axis="y", color="#dddddd", linewidth=0.5)
    ax.set_axisbelow(True)
    for spine in ("top", "right"):
        ax.spines[spine].set_visible(False)
    ax.tick_params(axis="both", pad=1)
    ax.legend(
        ncol=1,
        frameon=False,
        loc="upper left",
        bbox_to_anchor=(0.01, 0.99),
        borderaxespad=0.0,
        labelspacing=0.15,
        handlelength=1.2,
        handletextpad=0.35,
    )
    ax.text(0.5, -0.36, "(c) Throughput scaling", transform=ax.transAxes,
            ha="center", va="top", fontsize=6.8)
    fig.subplots_adjust(left=0.20, right=0.99, top=0.97, bottom=0.33)

    pdf.parent.mkdir(parents=True, exist_ok=True)
    svg.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(pdf)
    fig.savefig(svg)
    plt.close(fig)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-prefix", required=True)
    args = parser.parse_args()

    repo = Path(args.repo_root)
    data_root = repo / "data" / "revision" / EXPERIMENT_ID
    plot_root = repo / "plot" / "revision" / EXPERIMENT_ID
    metrics_csv = data_root / "iterations" / args.iteration_prefix / "metrics" / "m2_concurrency_scaling.csv"
    paper_csv = data_root / "paper_current" / "m2_concurrency_scaling.csv"
    rows = read_rows(metrics_csv if metrics_csv.exists() else paper_csv)

    iter_pdf = plot_root / "iterations" / args.iteration_prefix / "figures" / "m2_concurrency_scaling.pdf"
    iter_svg = plot_root / "iterations" / args.iteration_prefix / "scratch_svg" / "m2_concurrency_scaling.svg"
    current_pdf = plot_root / "paper_current" / "figures" / "m2_concurrency_scaling.pdf"
    current_svg = plot_root / "paper_current" / "scratch_svg" / "m2_concurrency_scaling.svg"
    plot_scaling(rows, iter_pdf, iter_svg)
    plot_scaling(rows, current_pdf, current_svg)
    print(current_pdf)


if __name__ == "__main__":
    main()

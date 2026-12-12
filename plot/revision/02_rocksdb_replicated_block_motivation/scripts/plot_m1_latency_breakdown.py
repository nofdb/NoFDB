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


def write_table_copy(src: Path, dst: Path) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_text(src.read_text(encoding="utf-8"), encoding="utf-8")


def plot_budget(rows: list[dict[str, str]], pdf: Path, svg: Path) -> None:
    order = ["M1-bdev-write", "M1-bdev-durable", "M1-ext4", "M1-BlobFS"]
    by_system = {row["system"]: row for row in rows}
    systems = [name for name in order if name in by_system]

    rocksdb = np.array([as_float(by_system[s], "rocksdb_residual_us") for s in systems])
    fs = np.array([as_float(by_system[s], "fs_env_residual_us") for s in systems])
    block_write = np.array([as_float(by_system[s], "block_write_us") for s in systems])
    block_flush = np.array([as_float(by_system[s], "block_flush_us") for s in systems])

    labels = {
        "M1-bdev-write": "bdev\nwrite",
        "M1-bdev-durable": "bdev\nwrite+flush",
        "M1-ext4": "ext4",
        "M1-BlobFS": "BlobFS",
    }
    x = np.arange(len(systems))

    plt.rcParams.update({
        "font.family": "Times New Roman",
        "font.size": 7,
        "axes.labelsize": 8,
        "xtick.labelsize": 7,
        "ytick.labelsize": 7,
        "legend.fontsize": 6.5,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
    })

    fig, ax = plt.subplots(figsize=(3.35, 2.10))
    bottom = np.zeros(len(systems))
    ax.bar(x, block_write, 0.62, label="replicated write", color="#4C78A8")
    bottom += block_write
    ax.bar(x, block_flush, 0.62, bottom=bottom, label="replicated flush", color="#72B7B2")
    bottom += block_flush
    ax.bar(x, fs, 0.62, bottom=bottom, label="FS/Env residual", color="#F58518")
    bottom += fs
    ax.bar(x, rocksdb, 0.62, bottom=bottom, label="RocksDB residual", color="#54A24B")

    ax.set_ylabel("Average latency (us)")
    ax.set_xticks(x)
    ax.set_xticklabels([labels[s] for s in systems])
    ax.grid(axis="y", color="#dddddd", linewidth=0.5)
    ax.set_axisbelow(True)
    ax.legend(
        ncol=2,
        frameon=False,
        loc="lower center",
        bbox_to_anchor=(0.5, 1.02),
        handlelength=1.3,
        columnspacing=0.9,
        handletextpad=0.5,
    )
    ax.text(0.5, -0.48, "(a) Average latency budget", transform=ax.transAxes,
            ha="center", va="top", fontsize=8)
    fig.subplots_adjust(left=0.17, right=0.99, top=0.72, bottom=0.42)
    pdf.parent.mkdir(parents=True, exist_ok=True)
    svg.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(pdf, bbox_inches="tight")
    fig.savefig(svg, bbox_inches="tight")
    plt.close(fig)


def plot_percentiles(rows: list[dict[str, str]], pdf: Path, svg: Path) -> None:
    wanted = [
        ("M1-bdev-write", "fio"),
        ("M1-bdev-durable", "fio"),
        ("M1-ext4", "kv"),
        ("M1-BlobFS", "kv"),
    ]
    selected = []
    for system, layer in wanted:
        for row in rows:
            if row.get("system") == system and row.get("layer") == layer:
                selected.append(row)
                break
    if not selected:
        return
    labels = ["bdev\nwrite", "bdev\nwrite+flush", "ext4", "BlobFS"][:len(selected)]
    x = np.arange(len(selected))
    width = 0.24

    avg = np.array([as_float(row, "avg_us") or as_float(row, "combined_avg_us") for row in selected])
    p50 = np.array([as_float(row, "p50_us") for row in selected])
    p99 = np.array([as_float(row, "p99_us") for row in selected])

    plt.rcParams.update({
        "font.family": "Times New Roman",
        "font.size": 7,
        "axes.labelsize": 8,
        "xtick.labelsize": 7,
        "ytick.labelsize": 7,
        "legend.fontsize": 6.5,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
    })
    fig, ax = plt.subplots(figsize=(3.35, 2.05))
    ax.bar(x - width, avg, width, label="avg", color="#4C78A8")
    ax.bar(x, p50, width, label="p50", color="#F58518")
    ax.bar(x + width, p99, width, label="p99", color="#54A24B")
    ax.set_ylabel("Latency (us)")
    ax.set_xticks(x)
    ax.set_xticklabels(labels)
    ax.grid(axis="y", color="#dddddd", linewidth=0.5)
    ax.set_axisbelow(True)
    ax.legend(
        ncol=3,
        frameon=False,
        loc="lower center",
        bbox_to_anchor=(0.5, 1.02),
        handlelength=1.3,
        columnspacing=1.0,
        handletextpad=0.5,
    )
    ax.text(0.5, -0.48, "(b) End-to-end latency percentiles", transform=ax.transAxes,
            ha="center", va="top", fontsize=8)
    fig.subplots_adjust(left=0.17, right=0.99, top=0.75, bottom=0.42)
    fig.savefig(pdf, bbox_inches="tight")
    fig.savefig(svg, bbox_inches="tight")
    plt.close(fig)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-prefix", required=True)
    args = parser.parse_args()

    repo = Path(args.repo_root)
    data_root = repo / "data" / "revision" / EXPERIMENT_ID
    plot_root = repo / "plot" / "revision" / EXPERIMENT_ID
    metrics_dir = data_root / "iterations" / args.iteration_prefix / "metrics"
    paper_data = data_root / "paper_current"
    paper_plot = plot_root / "paper_current"

    budget_csv = metrics_dir / "latency_budget.csv"
    percentile_csv = metrics_dir / "latency_percentiles.csv"
    budget_rows = read_rows(budget_csv)
    percentile_rows = read_rows(percentile_csv)

    write_table_copy(budget_csv, paper_plot / "tables" / "m1_latency_budget.csv")
    write_table_copy(percentile_csv, paper_plot / "tables" / "m1_latency_percentiles.csv")
    write_table_copy(paper_data / "source_manifest.csv", paper_plot / "tables" / "source_manifest.csv")

    plot_budget(
        budget_rows,
        paper_plot / "figures" / "m1_average_latency_budget.pdf",
        paper_plot / "scratch_svg" / "m1_average_latency_budget.svg",
    )
    plot_percentiles(
        percentile_rows,
        paper_plot / "figures" / "m1_latency_percentiles.pdf",
        paper_plot / "scratch_svg" / "m1_latency_percentiles.svg",
    )
    print(f"WROTE {paper_plot / 'figures' / 'm1_average_latency_budget.pdf'}")


if __name__ == "__main__":
    main()

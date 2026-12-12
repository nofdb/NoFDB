#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from pathlib import Path

import matplotlib.pyplot as plt
import numpy as np


EXPERIMENT_ID = "03_motivation_native_method"
FONT_SIZE = 12.96
LEGEND_FONT_SIZE = 10.5
LEGEND_HANDLE_LENGTH = 0.65
LEGEND_HANDLE_HEIGHT = 0.65


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def as_float(row: dict[str, str], key: str) -> float:
    value = row.get(key, "")
    return float(value) if value not in {"", None} else 0.0


def grouped_by_system(rows: list[dict[str, str]]) -> dict[str, list[dict[str, str]]]:
    result: dict[str, list[dict[str, str]]] = {}
    for row in rows:
        result.setdefault(row["system"], []).append(row)
    for values in result.values():
        values.sort(key=lambda row: int(row["threads"]))
    return result


def row_system(row: dict[str, str]) -> str:
    system = row.get("system", "")
    if system:
        return system
    variant = row.get("variant", "").lower()
    if "ext4" in variant:
        return "ext4"
    if "blobfs" in variant:
        return "blobfs"
    if "rep_bdev" in variant or "replicated_bdev" in variant or "bdev" in variant:
        return "rep_bdev"
    return variant


def system_order(row: dict[str, str]) -> int:
    order = {
        "ext4": 0,
        "blobfs": 1,
        "replicated_bdev": 2,
        "rep_bdev": 2,
    }
    return order.get(row_system(row), 99)


def full_system_label(system: str, *, multiline: bool) -> str:
    labels = {
        "ext4": "RocksDB\next4/rep-bdev" if multiline else "RocksDB ext4/rep-bdev",
        "blobfs": "RocksDB\nBlobFS/rep-bdev" if multiline else "RocksDB BlobFS/rep-bdev",
        "replicated_bdev": "rep-bdev",
        "rep_bdev": "rep-bdev",
    }
    return labels.get(system, system)


def legend_handles(
    colors: dict[str, str],
    labels: list[str],
    hatches: dict[str, str] | None = None,
) -> list[plt.Rectangle]:
    hatches = hatches or {}
    handles = []
    for label in labels:
        hatch = hatches.get(label)
        handles.append(
            plt.Rectangle(
                (0, 0),
                1,
                1,
                facecolor=colors[label],
                edgecolor="white" if hatch else colors[label],
                hatch=hatch,
                linewidth=0,
            )
        )
    return handles


def format_latency(value: float) -> str:
    return f"{value:.0f}" if value >= 100 else f"{value:.1f}"


def place_bottom_title(ax, title: str, *, title_x: float = 0.5) -> None:
    ax.xaxis.set_label_coords(0.5, -0.15)
    ax.text(
        title_x,
        -0.29,
        title,
        transform=ax.transAxes,
        ha="center",
        va="top",
        fontsize=FONT_SIZE,
    )


def plot_combined(
    latency_rows: list[dict[str, str]],
    breakdown_rows: list[dict[str, str]],
    breakdown_end_to_end_rows: list[dict[str, str]],
    scaling_rows: list[dict[str, str]],
    pdf: Path,
    svg: Path,
) -> None:
    colors = {
        "Avg": "#BDBDBD",
        "End-to-end": "#BDBDBD",
        "p99": "#7F7F7F",
        "WAL total": "#D9A441",
        "Data writes": "#5AAE61",
        "File meta": "#CC79A7",
        "Data": "#5AAE61",
        "Metadata": "#8C6D31",
        "Barrier": "#E45756",
        "rep_bdev": "#0B63A5",
        "replicated_bdev": "#0B63A5",
        "ext4": "#C15A2E",
        "blobfs": "#7A4FA3",
    }

    plt.rcParams.update({
        "font.family": "Times New Roman",
        "font.size": FONT_SIZE,
        "axes.labelsize": FONT_SIZE,
        "xtick.labelsize": FONT_SIZE,
        "ytick.labelsize": FONT_SIZE,
        "legend.fontsize": LEGEND_FONT_SIZE,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "hatch.color": "white",
        "hatch.linewidth": 0.75,
    })

    fig = plt.figure(figsize=(9.82, 2.05))
    axes = [
        fig.add_axes([1.72 / 9.82, 0.25, 1.45 / 9.82, 0.70]),
        fig.add_axes([4.65 / 9.82, 0.25, 1.45 / 9.82, 0.70]),
        fig.add_axes([6.82 / 9.82, 0.25, 2.78 / 9.82, 0.70]),
    ]

    ax = axes[0]
    latency_rows = sorted(latency_rows, key=system_order)
    latency_labels = [full_system_label(row["system"], multiline=True) for row in latency_rows]
    group_centers = np.arange(len(latency_rows)) * 0.82
    stat_labels = ["p99", "Avg"]
    bar_size = 0.24
    offsets = [-0.12, 0.12]
    xmax = max(
        [as_float(row, "avg_us") for row in latency_rows]
        + [as_float(row, "p99_us") for row in latency_rows]
        + [1.0]
    )
    for stat, offset in zip(stat_labels, offsets):
        key = "avg_us" if stat == "Avg" else "p99_us"
        ax.barh(
            group_centers + offset,
            [as_float(row, key) for row in latency_rows],
            height=bar_size,
            label=stat,
            color=colors[stat],
            linewidth=0,
        )
        for row, y_pos in zip(latency_rows, group_centers + offset):
            value = as_float(row, key)
            ax.text(
                value + xmax * 0.025,
                y_pos,
                format_latency(value),
                ha="left",
                va="center",
                fontsize=FONT_SIZE - 2.0,
            )
    ax.set_yticks(group_centers)
    ax.set_yticklabels(latency_labels)
    ax.invert_yaxis()
    ax.set_xlabel("Latency (µs)", labelpad=-1)
    ax.grid(axis="x", color="#dddddd", linewidth=0.45)
    ax.set_axisbelow(True)
    for spine in ("top", "right"):
        ax.spines[spine].set_visible(False)
    ax.tick_params(axis="both", pad=1)
    ax.set_xlim(0, xmax * 1.18)
    ax.legend(
        legend_handles(colors, stat_labels),
        stat_labels,
        ncol=1,
        frameon=False,
        loc="lower right",
        bbox_to_anchor=(0.99, 0.02),
        borderaxespad=0.0,
        handlelength=LEGEND_HANDLE_LENGTH,
        handleheight=LEGEND_HANDLE_HEIGHT,
        labelspacing=0.03,
        handletextpad=0.25,
        fontsize=LEGEND_FONT_SIZE,
    )
    place_bottom_title(ax, "(a) End-to-end latency")

    ax = axes[1]
    breakdown_rows = sorted(breakdown_rows, key=system_order)
    end_to_end_avg_by_system = {
        row_system(row): as_float(row, "avg_us") for row in breakdown_end_to_end_rows
    }
    sync_labels = ["End-to-end", "WAL total", "Data", "File meta"]
    sync_hatches = {"Data": "///", "File meta": "\\\\\\"}
    group_centers = np.arange(len(breakdown_rows)) * 0.82
    bar_size = 0.15
    offsets = np.linspace(-0.225, 0.225, len(sync_labels))
    for label, offset in zip(sync_labels, offsets):
        values = []
        for row in breakdown_rows:
            if label == "End-to-end":
                values.append(end_to_end_avg_by_system.get(row_system(row), 0.0))
            elif label == "WAL total":
                values.append(as_float(row, "sync_total_avg_us"))
            elif label == "Data":
                values.append(as_float(row, "data_write_avg_us"))
            else:
                values.append(as_float(row, "metadata_journal_avg_us"))
        ax.barh(
            group_centers + offset,
            values,
            height=bar_size,
            label=label,
            color=colors[label],
            edgecolor="white" if label in sync_hatches else colors[label],
            hatch=sync_hatches.get(label),
            linewidth=0,
        )
    ax.set_yticks(group_centers)
    ax.set_yticklabels([full_system_label(row_system(row), multiline=True) for row in breakdown_rows])
    ax.invert_yaxis()
    ax.set_xlabel("Latency (µs)", labelpad=-1)
    ax.grid(axis="x", color="#dddddd", linewidth=0.45)
    ax.set_axisbelow(True)
    for spine in ("top", "right"):
        ax.spines[spine].set_visible(False)
    ax.tick_params(axis="both", pad=1)
    breakdown_max = max(
        [end_to_end_avg_by_system.get(row_system(row), 0.0) for row in breakdown_rows]
        +
        [as_float(row, "sync_total_avg_us") for row in breakdown_rows]
        + [as_float(row, "data_write_avg_us") for row in breakdown_rows]
        + [as_float(row, "metadata_journal_avg_us") for row in breakdown_rows]
        + [1.0]
    )
    ax.set_xlim(0, breakdown_max * 1.55)
    ax.legend(
        legend_handles(colors, sync_labels, sync_hatches),
        sync_labels,
        ncol=1,
        frameon=False,
        loc="lower right",
        bbox_to_anchor=(0.99, 0.02),
        borderaxespad=0.0,
        handlelength=LEGEND_HANDLE_LENGTH,
        handleheight=LEGEND_HANDLE_HEIGHT,
        labelspacing=0.03,
        handletextpad=0.25,
        fontsize=LEGEND_FONT_SIZE,
    )
    place_bottom_title(ax, "(b) Latency breakdown", title_x=0.362)

    ax = axes[2]
    by_system = grouped_by_system(scaling_rows)
    systems = [
        ("ext4", full_system_label("ext4", multiline=False)),
        ("blobfs", full_system_label("blobfs", multiline=False)),
        ("rep_bdev", full_system_label("rep_bdev", multiline=False)),
    ]
    thread_values = [1, 2, 3, 4]
    group_step = 0.58
    x = np.arange(len(thread_values), dtype=float) * group_step
    width = 0.16
    offsets = [-width, 0.0, width]
    for (system, label), offset in zip(systems, offsets):
        values = [
            row for row in by_system.get(system, [])
            if int(row["threads"]) in thread_values
        ]
        y_values = [as_float(row, "throughput_kops") for row in values]
        ax.bar(
            x + offset,
            y_values,
            width=width,
            label=label,
            color=colors[system],
            linewidth=0,
        )
    ax.set_xlabel("Threads", labelpad=-1)
    ax.set_ylabel("Throughput (KOPS)", labelpad=0)
    ax.yaxis.set_label_coords(-0.125, 0.47)
    ax.set_xticks(x)
    ax.set_xticklabels([str(value) for value in thread_values])
    ax.set_xlim(x[0] - 0.34, x[-1] + 0.34)
    ax.set_ylim(0, 320)
    ax.set_yticks([0, 100, 200, 300])
    ax.grid(axis="y", color="#dddddd", linewidth=0.45)
    ax.set_axisbelow(True)
    for spine in ("top", "right"):
        ax.spines[spine].set_visible(False)
    ax.tick_params(axis="x", pad=1)
    ax.tick_params(axis="y", pad=0)
    system_labels = [label for _, label in systems]
    ax.legend(
        legend_handles(colors, [system for system, _ in systems]),
        system_labels,
        ncol=1,
        frameon=False,
        loc="upper left",
        bbox_to_anchor=(0.01, 0.99),
        borderaxespad=0.0,
        handlelength=LEGEND_HANDLE_LENGTH,
        handleheight=LEGEND_HANDLE_HEIGHT,
        labelspacing=0.03,
        handletextpad=0.25,
        fontsize=LEGEND_FONT_SIZE,
    )
    place_bottom_title(ax, "(c) Throughput scaling")

    pdf.parent.mkdir(parents=True, exist_ok=True)
    svg.parent.mkdir(parents=True, exist_ok=True)
    fig.savefig(pdf, bbox_inches="tight", pad_inches=0.005)
    fig.savefig(svg, bbox_inches="tight", pad_inches=0.005)
    plt.close(fig)


def write_plot_tables(
    latency_rows: list[dict[str, str]],
    breakdown_rows: list[dict[str, str]],
    breakdown_end_to_end_rows: list[dict[str, str]],
    scaling_rows: list[dict[str, str]],
    table_root: Path,
) -> None:
    table_root.mkdir(parents=True, exist_ok=True)
    outputs = [
        ("m1_latency_avg_p99.csv", latency_rows),
        ("m1_wal_sync_breakdown.csv", breakdown_rows),
        ("m1_wal_sync_breakdown_end_to_end.csv", breakdown_end_to_end_rows),
        (
            "m2_concurrency_scaling_plotted_1_4.csv",
            [row for row in scaling_rows if int(row["threads"]) <= 4],
        ),
    ]
    for name, rows in outputs:
        if not rows:
            continue
        with (table_root / name).open("w", encoding="utf-8", newline="") as handle:
            writer = csv.DictWriter(handle, fieldnames=list(rows[0].keys()))
            writer.writeheader()
            writer.writerows(rows)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    args = parser.parse_args()

    repo = Path(args.repo_root)
    data_root = repo / "data" / "evaluation" / EXPERIMENT_ID / "paper_current"
    plot_root = repo / "plot" / "evaluation" / EXPERIMENT_ID / "paper_current"
    latency_rows = read_rows(data_root / "m1_latency_avg_p99.csv")
    breakdown_rows = read_rows(data_root / "m1_wal_sync_breakdown.csv")
    breakdown_end_to_end_rows = read_rows(data_root / "m1_wal_sync_breakdown_end_to_end.csv")
    scaling_rows = read_rows(data_root / "m2_concurrency_scaling.csv")
    write_plot_tables(
        latency_rows,
        breakdown_rows,
        breakdown_end_to_end_rows,
        scaling_rows,
        plot_root / "tables",
    )
    plot_combined(
        latency_rows,
        breakdown_rows,
        breakdown_end_to_end_rows,
        scaling_rows,
        plot_root / "figures" / "motivation_native_method.pdf",
        plot_root / "scratch_svg" / "motivation_native_method.svg",
    )
    print(plot_root / "figures" / "motivation_native_method.pdf")


if __name__ == "__main__":
    main()

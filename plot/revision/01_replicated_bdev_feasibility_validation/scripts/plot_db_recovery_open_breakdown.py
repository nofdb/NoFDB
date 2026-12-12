#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt


plt.rcParams.update(
    {
        "font.family": "Times New Roman",
        "font.size": 8,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "axes.unicode_minus": False,
    }
)

EXPERIMENT_ID = "01_replicated_bdev_feasibility_validation"

SEGMENT_ORDER = [
    "filesystem_open",
    "db_open",
]

SEGMENT_COLORS = {
    "filesystem_open": "#59A14F",
    "db_open": "#F28E2B",
}

LABELS = {
    "filesystem_open": "Filesystem open",
    "db_open": "DB open",
}

PLOTTED_SEGMENTS = set(SEGMENT_ORDER)

SEGMENT_ALIASES = {
    "fs_open": "filesystem_open",
}


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def fnum(value: str | None) -> float:
    try:
        return float(value or 0.0)
    except ValueError:
        return 0.0


def annotate_total(ax: plt.Axes, x: float, total: float) -> None:
    ax.text(
        x,
        total * 1.015 if total > 0 else 0.05,
        f"{total:.2f} ms",
        ha="center",
        va="bottom",
        fontsize=8,
    )


def read_iteration(iter_dir: Path) -> tuple[list[str], dict[tuple[str, str], float], dict[str, float]]:
    attribution_path = iter_dir / "metrics/recovery_open_attribution.csv"
    attribution_rows = read_csv(attribution_path)
    stacks: list[str] = []
    values: dict[tuple[str, str], float] = {}
    totals: dict[str, float] = {}
    for row in attribution_rows:
        stack = row.get("stack", "unknown")
        replica = row.get("replica_alias", "")
        label = stack
        if label not in stacks:
            stacks.append(label)
        segment = SEGMENT_ALIASES.get(row.get("segment", ""), row.get("segment", ""))
        values[(label, segment)] = (
            values.get((label, segment), 0.0)
            + fnum(row.get("duration_ms"))
        )
        if segment in PLOTTED_SEGMENTS:
            totals[label] = totals.get(label, 0.0) + fnum(row.get("duration_ms"))
    if not stacks:
        raise SystemExit(f"empty attribution: {attribution_path}")
    return stacks, values, totals


def plot(iter_dirs: list[Path], output_dir: Path) -> tuple[Path, Path]:
    stacks: list[str] = []
    values: dict[tuple[str, str], float] = {}
    totals: dict[str, float] = {}
    for iter_dir in iter_dirs:
        iter_stacks, iter_values, iter_totals = read_iteration(iter_dir)
        for label in iter_stacks:
            if label not in stacks:
                stacks.append(label)
        for key, value in iter_values.items():
            values[key] = values.get(key, 0.0) + value
        for label, total in iter_totals.items():
            totals[label] = totals.get(label, 0.0) + total

    fig_width = 3.45 if len(stacks) <= 2 else 4.4
    fig, ax = plt.subplots(1, 1, figsize=(fig_width, 2.25))

    x_positions = list(range(len(stacks)))
    bottoms = {label: 0.0 for label in stacks}
    drawn_totals = {label: 0.0 for label in stacks}
    max_total = max(totals.values()) if totals else 0.0

    for segment in SEGMENT_ORDER:
        heights = [values.get((label, segment), 0.0) for label in stacks]
        if not any(value > 0 for value in heights):
            continue
        ax.bar(
            x_positions,
            heights,
            bottom=[bottoms[label] for label in stacks],
            width=0.44,
            color=SEGMENT_COLORS[segment],
            edgecolor="black",
            linewidth=0.4,
            label=LABELS[segment],
        )
        for x, label, value in zip(x_positions, stacks, heights):
            if value > 0 and value >= max(max_total, 1e-9) * 0.08:
                ax.text(
                    x,
                    bottoms[label] + value / 2.0,
                    f"{value:.1f}",
                    ha="center",
                    va="center",
                    fontsize=8,
                )
            bottoms[label] += value
            drawn_totals[label] += value

    for x, label in zip(x_positions, stacks):
        annotate_total(ax, x, drawn_totals[label])

    ax.set_xticks(x_positions)
    ax.set_xticklabels(stacks)
    ax.set_ylabel("FS + DB open time (ms)", fontsize=9)
    ax.set_ylim(0, max(max(drawn_totals.values()) * 1.2, 1.0))
    ax.grid(axis="y", linestyle=":", linewidth=0.5, alpha=0.55)
    ax.legend(frameon=False, fontsize=7, loc="lower center", bbox_to_anchor=(0.5, 1.02), ncol=2)
    ax.set_xlabel("(a) Filesystem and DB open", fontsize=9)
    ax.tick_params(axis="both", labelsize=8)
    for spine in ("top", "right"):
        ax.spines[spine].set_visible(False)

    output_dir.mkdir(parents=True, exist_ok=True)
    pdf_path = output_dir / "recovery_open_attribution.pdf"
    svg_path = output_dir / "recovery_open_attribution.svg"
    fig.savefig(pdf_path, bbox_inches="tight", pad_inches=0.02)
    fig.savefig(svg_path, bbox_inches="tight", pad_inches=0.02)
    plt.close(fig)
    return pdf_path, svg_path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("iteration_id", nargs="+")
    parser.add_argument(
        "--output-iteration",
        help="Directory name under plot/revision/.../iterations for combined output.",
    )
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=Path(__file__).resolve().parents[4],
    )
    args = parser.parse_args()

    repo_root = args.repo_root.resolve()
    iter_dirs = [
        repo_root
        / "data/revision"
        / EXPERIMENT_ID
        / "iterations"
        / iteration_id
        for iteration_id in args.iteration_id
    ]
    output_iteration = args.output_iteration or args.iteration_id[0]
    output_dir = (
        repo_root
        / "plot/revision"
        / EXPERIMENT_ID
        / "iterations"
        / output_iteration
        / "figures"
    )
    pdf_path, svg_path = plot(iter_dirs, output_dir)
    print(f"PDF {pdf_path}")
    print(f"SVG {svg_path}")


if __name__ == "__main__":
    main()

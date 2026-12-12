#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.patches import Patch


plt.rcParams.update(
    {
        "font.family": "Times New Roman",
        "font.size": 8,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "svg.fonttype": "none",
        "axes.unicode_minus": False,
    }
)

EXPERIMENT_ID = "01_replicated_bdev_feasibility_validation"
STACK_ORDER = ["ext4", "blobfs"]
STACK_LABELS = {
    "ext4": "ext4",
    "blobfs": "BlobFS",
}
ACTIVATION_SEGMENTS = [
    ("filesystem_open_ms", "Filesystem activation", "#59A14F"),
    ("db_open_ms", "DB open", "#F28E2B"),
]


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def fnum(value: str | None) -> float:
    try:
        return float(value or 0.0)
    except ValueError:
        return 0.0


def parse_meta(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    if not path.exists():
        return values
    with path.open("r", encoding="utf-8") as handle:
        for line in handle:
            if "=" not in line:
                continue
            key, value = line.rstrip("\n").split("=", 1)
            values[key] = value
    return values


def format_count(count: int) -> str:
    if count >= 1_000_000 and count % 1_000_000 == 0:
        return f"{count // 1_000_000}M"
    if count >= 1_000 and count % 1_000 == 0:
        return f"{count // 1_000}K"
    return str(count)


def load_rows(repo_root: Path, iteration_ids: list[str]) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for iteration_id in iteration_ids:
        summary_path = (
            repo_root
            / "data/revision"
            / EXPERIMENT_ID
            / "iterations"
            / iteration_id
            / "metrics/db_recovery_open_summary.csv"
        )
        if not summary_path.exists():
            raise SystemExit(f"missing recovery summary: {summary_path}")
        for row in read_csv(summary_path):
            row["iteration_id"] = row.get("iteration_id") or iteration_id
            row["cold_state_normalization_ms"] = f"{load_cold_state_normalization_ms(repo_root, row):.6f}"
            rows.append(row)
    if not rows:
        raise SystemExit("no recovery rows loaded")
    return rows


def load_cold_state_normalization_ms(repo_root: Path, row: dict[str, str]) -> float:
    stack = row.get("stack", "").lower()
    if stack != "ext4":
        return 0.0
    iteration_id = row.get("iteration_id", "")
    replica_alias = row.get("replica_alias", "")
    if not iteration_id or not replica_alias:
        return 0.0
    meta_path = (
        repo_root
        / "data/revision"
        / EXPERIMENT_ID
        / "iterations"
        / iteration_id
        / "raw/recovery/ext4"
        / replica_alias
        / "cache_prepare_before_mount.meta"
    )
    meta = parse_meta(meta_path)
    if meta.get("status") == "SKIPPED":
        return 0.0
    return fnum(meta.get("duration_ms"))


def storage_runtime_status(row: dict[str, str]) -> str:
    stack = row.get("stack", "").lower()
    value = fnum(row.get("storage_runtime_open_ms"))
    if stack == "ext4":
        return "unmeasured"
    if value > 0:
        return "measured"
    return "not_applicable_or_zero"


def write_activation_table(rows: list[dict[str, str]], table_path: Path) -> None:
    fields = [
        "iteration_id",
        "stack",
        "record_count",
        "cold_state_normalization_ms",
        "storage_runtime_measurement_status",
        "storage_runtime_open_ms",
        "filesystem_activation_ms",
        "db_open_ms",
        "activation_path_ms",
        "diagnostic_total_with_measured_storage_and_cold_state_ms",
        "status",
    ]
    table_path.parent.mkdir(parents=True, exist_ok=True)
    with table_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields)
        writer.writeheader()
        for row in rows:
            storage = fnum(row.get("storage_runtime_open_ms"))
            filesystem = fnum(row.get("filesystem_open_ms"))
            db_open = fnum(row.get("db_open_ms"))
            cold = fnum(row.get("cold_state_normalization_ms"))
            activation = filesystem + db_open
            storage_status = storage_runtime_status(row)
            measured_storage = storage if storage_status == "measured" else 0.0
            writer.writerow(
                {
                    "iteration_id": row.get("iteration_id", ""),
                    "stack": row.get("stack", ""),
                    "record_count": row.get("record_count", ""),
                    "cold_state_normalization_ms": f"{cold:.6f}",
                    "storage_runtime_measurement_status": storage_status,
                    "storage_runtime_open_ms": f"{storage:.6f}",
                    "filesystem_activation_ms": f"{filesystem:.6f}",
                    "db_open_ms": f"{db_open:.6f}",
                    "activation_path_ms": f"{activation:.6f}",
                    "diagnostic_total_with_measured_storage_and_cold_state_ms": f"{(activation + measured_storage + cold):.6f}",
                    "status": row.get("status", ""),
                }
            )


def plot(rows: list[dict[str, str]], output_dir: Path) -> tuple[Path, Path, Path]:
    by_key: dict[tuple[int, str], dict[str, str]] = {}
    counts: list[int] = []
    for row in rows:
        count = int(fnum(row.get("record_count") or row.get("expected_records")))
        stack = row.get("stack", "").lower()
        if count <= 0 or stack not in STACK_LABELS:
            continue
        by_key[(count, stack)] = row
        if count not in counts:
            counts.append(count)
    counts.sort()
    if not counts:
        raise SystemExit("no plottable recovery rows found")

    fig_width = max(3.45, 0.95 * len(counts) + 1.6)
    fig, ax = plt.subplots(1, 1, figsize=(fig_width, 2.35))

    group_width = 0.72
    bar_width = group_width / len(STACK_ORDER)
    x_centers = list(range(len(counts)))
    max_total = 0.0

    for stack_idx, stack in enumerate(STACK_ORDER):
        x_offsets = [
            center - group_width / 2 + bar_width / 2 + stack_idx * bar_width
            for center in x_centers
        ]
        bottoms = [0.0 for _ in counts]
        for segment_idx, (field, label, color) in enumerate(ACTIVATION_SEGMENTS):
            heights: list[float] = []
            for count in counts:
                row = by_key.get((count, stack), {})
                heights.append(fnum(row.get(field)))
            if not any(height > 0 for height in heights):
                continue
            ax.bar(
                x_offsets,
                heights,
                bottom=bottoms,
                width=bar_width * 0.82,
                color=color,
                edgecolor="black",
                linewidth=0.4,
            )
            for idx, height in enumerate(heights):
                bottoms[idx] += height
                max_total = max(max_total, bottoms[idx])

        for x, total in zip(x_offsets, bottoms):
            if total <= 0:
                continue
            ax.text(
                x,
                total * 1.015,
                f"{total:.1f}",
                ha="center",
                va="bottom",
                fontsize=7,
            )

    for stack_idx, stack in enumerate(STACK_ORDER):
        x_offsets = [
            center - group_width / 2 + bar_width / 2 + stack_idx * bar_width
            for center in x_centers
        ]
        for x in x_offsets:
            ax.text(
                x,
                -0.08,
                STACK_LABELS[stack],
                transform=ax.get_xaxis_transform(),
                ha="center",
                va="top",
                fontsize=7,
            )

    ax.set_xticks(x_centers)
    ax.set_xticklabels([format_count(count) for count in counts])
    ax.tick_params(axis="x", pad=16)
    ax.set_ylabel("Activation path time (ms)", fontsize=9)
    ax.set_ylim(0, max(max_total * 1.22, 1.0))
    ax.grid(axis="y", linestyle=":", linewidth=0.5, alpha=0.55)
    legend_handles = [
        Patch(facecolor=color, edgecolor="black", linewidth=0.4, label=label)
        for _, label, color in ACTIVATION_SEGMENTS
    ]
    ax.legend(
        handles=legend_handles,
        frameon=False,
        fontsize=7,
        loc="lower center",
        bbox_to_anchor=(0.5, 1.02),
        ncol=2,
        columnspacing=0.9,
        handlelength=1.3,
    )
    ax.set_xlabel("(a) Recovery activation path", fontsize=9)
    ax.tick_params(axis="both", labelsize=8)
    for spine in ("top", "right"):
        ax.spines[spine].set_visible(False)

    output_dir.mkdir(parents=True, exist_ok=True)
    table_path = output_dir.parent / "tables" / "recovery_activation_path_attribution.csv"
    write_activation_table(rows, table_path)
    pdf_path = output_dir / "recovery_activation_path_attribution.pdf"
    svg_path = output_dir / "recovery_activation_path_attribution.svg"
    fig.savefig(pdf_path, bbox_inches="tight", pad_inches=0.02)
    fig.savefig(svg_path, bbox_inches="tight", pad_inches=0.02)
    plt.close(fig)
    return pdf_path, svg_path, table_path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("iteration_id", nargs="+")
    parser.add_argument(
        "--output-iteration",
        default="record_scale_recovery_open_comparison",
        help="Directory name under plot/revision/.../iterations for combined output.",
    )
    parser.add_argument(
        "--repo-root",
        type=Path,
        default=Path(__file__).resolve().parents[4],
    )
    args = parser.parse_args()

    repo_root = args.repo_root.resolve()
    rows = load_rows(repo_root, args.iteration_id)
    output_dir = (
        repo_root
        / "plot/revision"
        / EXPERIMENT_ID
        / "iterations"
        / args.output_iteration
        / "figures"
    )
    pdf_path, svg_path, table_path = plot(rows, output_dir)
    print(f"PDF {pdf_path}")
    print(f"SVG {svg_path}")
    print(f"CSV {table_path}")


if __name__ == "__main__":
    main()

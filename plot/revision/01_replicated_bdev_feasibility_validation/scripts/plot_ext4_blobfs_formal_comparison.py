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
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "axes.unicode_minus": False,
    }
)

EXPERIMENT_ID = "01_replicated_bdev_feasibility_validation"
COLORS = {"ext4": "#4C78A8", "BlobFS": "#F28E2B"}
REQUIRED_SYNC = "true"
REQUIRED_USE_FSYNC = "false"


def read_csv(path: Path) -> list[dict[str, str]]:
    with path.open("r", newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def read_key_values(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    if not path.exists():
        return values
    for raw_line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw_line.strip()
        if not line or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key] = value
    return values


def fnum(value: str | None) -> float:
    try:
        return float(value or 0.0)
    except ValueError:
        return 0.0


def mib(value: str | int | float) -> float:
    return fnum(str(value)) / (1024.0 * 1024.0)


def summary_by_phase(rows: list[dict[str, str]]) -> dict[str, dict[str, str]]:
    return {row.get("phase", ""): row for row in rows}


def build_rows(repo_root: Path, ext4_iteration_id: str, blobfs_iteration_id: str) -> list[dict[str, str]]:
    data_root = repo_root / "data" / "revision" / EXPERIMENT_ID / "iterations"
    ext4_dir = data_root / ext4_iteration_id
    blobfs_dir = data_root / blobfs_iteration_id
    ext4_manifest = read_key_values(ext4_dir / "run_manifest.meta")
    blobfs_manifest = read_key_values(blobfs_dir / "run_manifest.meta")
    for label, manifest in (("ext4", ext4_manifest), ("BlobFS", blobfs_manifest)):
        sync = manifest.get("rocksdb_sync", "")
        use_fsync = manifest.get("rocksdb_use_fsync", "")
        if sync != REQUIRED_SYNC or use_fsync != REQUIRED_USE_FSYNC:
            raise SystemExit(
                f"{label} iteration is not canonical: "
                f"rocksdb_sync={sync}, rocksdb_use_fsync={use_fsync}; "
                f"required sync={REQUIRED_SYNC}, use_fsync={REQUIRED_USE_FSYNC}"
            )
    ext4_rocksdb = read_csv(ext4_dir / "metrics" / "rocksdb_summary.csv")
    blobfs_rocksdb = read_csv(blobfs_dir / "metrics" / "rocksdb_summary.csv")
    blobfs_io = summary_by_phase(read_csv(blobfs_dir / "metrics" / "blobfs_phase_io_summary.csv"))

    rows: list[dict[str, str]] = []
    for label, filesystem, iteration_id, manifest, rocksdb_rows in (
        ("ext4", "ext4", ext4_iteration_id, ext4_manifest, ext4_rocksdb),
        ("BlobFS", "blobfs", blobfs_iteration_id, blobfs_manifest, blobfs_rocksdb),
    ):
        for row in rocksdb_rows:
            phase = row.get("phase", "")
            logical_op = row.get("logical_op", "")
            comparison_row = {
                "baseline": label,
                "filesystem": filesystem,
                "iteration_id": iteration_id,
                "phase": phase,
                "logical_op": logical_op,
                "ops": row.get("ops", ""),
                "avg_us": row.get("avg_us", ""),
                "p99_us": row.get("p99_us", ""),
                "throughput_kops": row.get("throughput_kops", ""),
                "ops_sec": row.get("ops_sec", ""),
                "sync": manifest.get("rocksdb_sync", row.get("sync", "")),
                "use_fsync": manifest.get("rocksdb_use_fsync", row.get("use_fsync", "")),
                "key_size": manifest.get("rocksdb_key_size", row.get("key_size", "")),
                "value_size": manifest.get("rocksdb_value_size", row.get("value_size", "")),
                "total_kv_size": manifest.get("rocksdb_total_kv_size", row.get("total_kv_size", "")),
                "config_note": "",
                "io_note": "",
            }
            if label == "BlobFS":
                phase_io = blobfs_io.get(phase, {})
                comparison_row.update(
                    {
                        "parent_total_mib": f"{mib(phase_io.get('parent_total_bytes', '0')):.6f}",
                        "replica_total_mib": f"{mib(phase_io.get('replica_total_bytes', '0')):.6f}",
                        "parent_read_mib": f"{mib(phase_io.get('parent_read_bytes', '0')):.6f}",
                        "parent_write_mib": f"{mib(phase_io.get('parent_write_bytes', '0')):.6f}",
                        "parent_range_mib": f"{mib(phase_io.get('parent_range_bytes', '0')):.6f}",
                        "write_replication_factor": phase_io.get("write_replication_factor", ""),
                        "range_replication_factor": phase_io.get("range_replication_factor", ""),
                        "io_note": phase_io.get("note", ""),
                    }
                )
            rows.append(comparison_row)

    for row in rows:
        row["config_note"] = "canonical filesystem/RocksDB baseline: sync=true,use_fsync=false"
    return rows


def value(rows: list[dict[str, str]], baseline: str, phase: str, field: str) -> float:
    for row in rows:
        if row.get("baseline") == baseline and row.get("phase") == phase:
            if field == "throughput_kops" and not row.get(field):
                return fnum(row.get("ops_sec")) / 1000.0
            return fnum(row.get(field))
    return 0.0


def plot_metric(ax, rows: list[dict[str, str]], phase: str, field: str, ylabel: str, label: str, yscale: str = "linear") -> None:
    baselines = ["ext4", "BlobFS"]
    x_positions = list(range(len(baselines)))
    values = [value(rows, baseline, phase, field) for baseline in baselines]
    ax.bar(
        x_positions,
        values,
        width=0.56,
        color=[COLORS[baseline] for baseline in baselines],
        edgecolor="black",
        linewidth=0.35,
    )
    if yscale == "log":
        ax.set_yscale("log")
        positive = [v for v in values if v > 0]
        if positive:
            ax.set_ylim(max(min(positive) * 0.55, 0.1), max(positive) * 1.8)
    else:
        ymax = max(values, default=0.0)
        if ymax > 0:
            ax.set_ylim(0.0, ymax * 1.22)
    ax.set_xticks(x_positions)
    ax.set_xticklabels(["ext4\nsync=true", "BlobFS\nsync=true"], fontsize=8)
    ax.set_ylabel(ylabel, fontsize=9)
    ax.grid(axis="y", color="#D6D6D6", linewidth=0.55)
    ax.set_axisbelow(True)
    ax.tick_params(axis="y", labelsize=8)
    ax.text(0.5, -0.34, label, transform=ax.transAxes, ha="center", va="top", fontsize=10)


def write_summary(path: Path, rows: list[dict[str, str]]) -> None:
    fields = [
        "baseline",
        "filesystem",
        "iteration_id",
        "phase",
        "logical_op",
        "ops",
        "avg_us",
        "p99_us",
        "throughput_kops",
        "ops_sec",
        "sync",
        "use_fsync",
        "key_size",
        "value_size",
        "total_kv_size",
        "parent_total_mib",
        "replica_total_mib",
        "parent_read_mib",
        "parent_write_mib",
        "parent_range_mib",
        "write_replication_factor",
        "range_replication_factor",
        "config_note",
        "io_note",
    ]
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--ext4-iteration-id", required=True)
    parser.add_argument("--blobfs-iteration-id", required=True)
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    rows = build_rows(repo_root, args.ext4_iteration_id, args.blobfs_iteration_id)
    plot_root = repo_root / "plot" / "revision" / EXPERIMENT_ID / "iterations" / args.blobfs_iteration_id
    figure_dir = plot_root / "figures"
    scratch_dir = plot_root / "scratch_svg"
    table_dir = plot_root / "tables"
    figure_dir.mkdir(parents=True, exist_ok=True)
    scratch_dir.mkdir(parents=True, exist_ok=True)
    table_dir.mkdir(parents=True, exist_ok=True)

    fig, axes = plt.subplots(2, 2, figsize=(6.85, 4.85))
    plot_metric(axes[0][0], rows, "load", "avg_us", "Average latency (us)", "(a) Load/write latency", "log")
    plot_metric(axes[0][1], rows, "run", "avg_us", "Average latency (us)", "(b) Run/read latency", "log")
    plot_metric(axes[1][0], rows, "load", "throughput_kops", "Throughput (KOPS)", "(c) Load/write throughput")
    plot_metric(axes[1][1], rows, "run", "throughput_kops", "Throughput (KOPS)", "(d) Run/read throughput")
    fig.subplots_adjust(left=0.09, right=0.995, top=0.985, bottom=0.13, hspace=0.58, wspace=0.28)

    pdf_path = figure_dir / "ext4_blobfs_formal_comparison.pdf"
    svg_path = scratch_dir / "ext4_blobfs_formal_comparison.svg"
    table_path = table_dir / "ext4_blobfs_formal_comparison_summary.csv"
    fig.savefig(pdf_path, bbox_inches="tight")
    fig.savefig(svg_path, bbox_inches="tight")
    plt.close(fig)
    write_summary(table_path, rows)

    print(f"WROTE {pdf_path}")
    print(f"WROTE {svg_path}")
    print(f"WROTE {table_path}")


if __name__ == "__main__":
    main()

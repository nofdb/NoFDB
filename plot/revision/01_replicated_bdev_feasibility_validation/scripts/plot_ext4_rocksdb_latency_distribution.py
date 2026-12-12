#!/usr/bin/env python3

import argparse
import base64
import csv
import json
import re
import struct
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
DEFAULT_ITERATION = "20260611_r46_ext4_rocksdb_1k_breakdown_readcheck"
PERCENTILES = (50.0, 95.0, 99.0, 99.9)


def parse_rocksdb_histogram(stdout_path: Path, label: str) -> dict:
    bucket_re = re.compile(r"^\s*[\[\(]\s*([0-9.]+),\s*([0-9.]+)\s*\]\s+([0-9]+)")
    buckets = []
    for line in stdout_path.read_text(encoding="utf-8").splitlines():
        match = bucket_re.match(line)
        if not match:
            continue
        start_us = float(match.group(1))
        end_us = float(match.group(2))
        count = int(match.group(3))
        if count > 0:
            buckets.append((start_us, end_us, count))
    if not buckets:
        raise SystemExit(f"no RocksDB histogram buckets found in {stdout_path}")
    return {
        "source": "rocksdb",
        "label": label,
        "buckets": buckets,
        "path": stdout_path,
    }


def parse_spdk_histogram(json_path: Path, label: str) -> dict:
    obj = json.loads(json_path.read_text(encoding="utf-8"))
    histogram = base64.b64decode(obj["histogram"])
    bucket_shift = int(obj["bucket_shift"])
    tsc_rate = float(obj["tsc_rate"])
    buckets = []
    bucket = 0
    for i in range(0, 64 - bucket_shift):
        for j in range(0, 1 << bucket_shift):
            index = (((i << bucket_shift) + j) * 8)
            if index + 8 > len(histogram):
                continue
            count = struct.unpack_from("<Q", histogram, index)[0]
            last_bucket = bucket
            if i > 0:
                bucket = (1 << (i + bucket_shift - 1))
                bucket += ((j + 1) << (i - 1))
            else:
                bucket = j + 1
            if count > 0:
                start_us = last_bucket * 1_000_000.0 / tsc_rate
                end_us = bucket * 1_000_000.0 / tsc_rate
                buckets.append((start_us, end_us, count))
    if not buckets:
        raise SystemExit(f"no SPDK histogram buckets found in {json_path}")
    return {
        "source": "spdk",
        "label": label,
        "buckets": buckets,
        "path": json_path,
    }


def cdf_points(series: dict) -> tuple[list[float], list[float]]:
    total = sum(count for _, _, count in series["buckets"])
    so_far = 0
    xs = []
    ys = []
    for _, end_us, count in series["buckets"]:
        so_far += count
        xs.append(max(end_us, 1e-6))
        ys.append(so_far * 100.0 / total)
    return xs, ys


def percentile_us(series: dict, percentile: float) -> float:
    total = sum(count for _, _, count in series["buckets"])
    threshold = total * percentile / 100.0
    so_far = 0
    for _, end_us, count in series["buckets"]:
        so_far += count
        if so_far >= threshold:
            return end_us
    return series["buckets"][-1][1]


def write_summary_csv(path: Path, all_series: list[dict]) -> None:
    fieldnames = ["group", "label", "source_file", "io_count"] + [
        f"p{str(p).replace('.', '_')}_us" for p in PERCENTILES
    ]
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        for series in all_series:
            row = {
                "group": series["source"],
                "label": series["label"],
                "source_file": str(series["path"]),
                "io_count": sum(count for _, _, count in series["buckets"]),
            }
            for p in PERCENTILES:
                row[f"p{str(p).replace('.', '_')}_us"] = f"{percentile_us(series, p):.6f}"
            writer.writerow(row)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-id", default=DEFAULT_ITERATION)
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    iteration_dir = (
        repo_root
        / "data"
        / "revision"
        / EXPERIMENT_ID
        / "iterations"
        / args.iteration_id
    )
    client_dir = iteration_dir / "raw" / "client" / "ext4_smoke"
    perf_dir = client_dir / "performance_breakdown"
    target_dir = iteration_dir / "raw" / "targets"

    rocksdb_series = [
        parse_rocksdb_histogram(client_dir / "ext4_fillrandom.stdout", "RocksDB write"),
        parse_rocksdb_histogram(client_dir / "ext4_readrandom.stdout", "RocksDB read"),
    ]
    spdk_series = [
        parse_spdk_histogram(
            perf_dir / "client_bdev_ReplicatedBdev0_histogram_after.json",
            "Replicated bdev",
        ),
        parse_spdk_histogram(
            perf_dir / "client_bdev_Ext4RepNvmf1n1_histogram_after.json",
            "Client NVMe-oF child",
        ),
        parse_spdk_histogram(
            target_dir
            / "rev-node-a_nvmf"
            / "performance_breakdown"
            / "target_bdev_histogram_after.json",
            "Target NVMe A",
        ),
        parse_spdk_histogram(
            target_dir
            / "rev-node-b_nvmf"
            / "performance_breakdown"
            / "target_bdev_histogram_after.json",
            "Target NVMe B",
        ),
        parse_spdk_histogram(
            target_dir
            / "rev-node-c_nvmf"
            / "performance_breakdown"
            / "target_bdev_histogram_after.json",
            "Target NVMe C",
        ),
    ]

    plot_root = (
        repo_root
        / "plot"
        / "revision"
        / EXPERIMENT_ID
        / "iterations"
        / args.iteration_id
    )
    figure_dir = plot_root / "figures"
    scratch_dir = plot_root / "scratch_svg"
    table_dir = plot_root / "tables"
    figure_dir.mkdir(parents=True, exist_ok=True)
    scratch_dir.mkdir(parents=True, exist_ok=True)
    table_dir.mkdir(parents=True, exist_ok=True)

    fig, axes = plt.subplots(1, 2, figsize=(6.85, 2.55), sharey=True)
    colors = {
        "RocksDB write": "#4C78A8",
        "RocksDB read": "#E15759",
        "Replicated bdev": "#E15759",
        "Client NVMe-oF child": "#4C78A8",
        "Target NVMe A": "#59A14F",
        "Target NVMe B": "#B07AA1",
        "Target NVMe C": "#F28E2B",
    }
    linestyles = {
        "Target NVMe B": "--",
        "Target NVMe C": "--",
    }

    for ax, series_group, panel_label in [
        (axes[0], rocksdb_series, "(a) RocksDB operations"),
        (axes[1], spdk_series, "(b) SPDK bdev layers"),
    ]:
        for series in series_group:
            xs, ys = cdf_points(series)
            ax.step(
                xs,
                ys,
                where="post",
                label=series["label"],
                color=colors[series["label"]],
                linestyle=linestyles.get(series["label"], "-"),
                linewidth=1.35,
            )
        ax.set_xscale("log")
        ax.set_xlabel("Latency (us)", fontsize=9)
        ax.set_ylim(0, 100.5)
        ax.grid(axis="both", color="#D6D6D6", linewidth=0.55)
        ax.tick_params(axis="both", labelsize=8)
        ax.legend(loc="lower right", fontsize=7, frameon=False, handlelength=2.4)
        ax.text(
            0.5,
            -0.33,
            panel_label,
            transform=ax.transAxes,
            ha="center",
            va="top",
            fontsize=10,
        )

    axes[0].set_ylabel("Cumulative probability (%)", fontsize=9)
    fig.subplots_adjust(left=0.085, right=0.995, top=0.98, bottom=0.30, wspace=0.15)

    pdf_path = figure_dir / "ext4_rocksdb_latency_distribution.pdf"
    svg_path = scratch_dir / "ext4_rocksdb_latency_distribution.svg"
    csv_path = table_dir / "ext4_rocksdb_latency_distribution_summary.csv"
    fig.savefig(pdf_path, bbox_inches="tight")
    fig.savefig(svg_path, bbox_inches="tight")
    plt.close(fig)
    write_summary_csv(csv_path, rocksdb_series + spdk_series)

    print(f"WROTE {pdf_path}")
    print(f"WROTE {svg_path}")
    print(f"WROTE {csv_path}")


if __name__ == "__main__":
    main()

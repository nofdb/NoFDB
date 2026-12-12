#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import json
import math
import re
from pathlib import Path
from typing import Any


EXPERIMENT_ID = "02_rocksdb_replicated_block_motivation"


def read_json(path: Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def glob_one(root: Path, pattern: str) -> Path | None:
    matches = sorted(root.glob(pattern))
    return matches[0] if matches else None


def write_csv(path: Path, rows: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    fields: list[str] = []
    for row in rows:
        for key in row:
            if key not in fields:
                fields.append(key)
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def percentile_from_histogram_csv(path: Path, percentile: float) -> float:
    rows = list(csv.DictReader(path.open("r", encoding="utf-8")))
    if not rows:
        return 0.0
    total = float(rows[0].get("total_count") or 0.0)
    if total <= 0:
        return 0.0
    target = total * percentile / 100.0
    cumulative = 0.0
    prev_bound = 0.0
    for row in rows:
        count = float(row.get("count") or 0.0)
        bound = float(row.get("bucket_upper_us") or 0.0)
        next_cumulative = cumulative + count
        if next_cumulative >= target:
            if count <= 0:
                return prev_bound
            fraction = (target - cumulative) / count
            return prev_bound + (bound - prev_bound) * fraction
        cumulative = next_cumulative
        prev_bound = bound
    return prev_bound


def ycsb_hist_summary(path: Path) -> dict[str, float]:
    rows = list(csv.DictReader(path.open("r", encoding="utf-8")))
    if not rows:
        return {"avg_us": 0.0, "p50_us": 0.0, "p99_us": 0.0, "ops": 0.0}
    first = rows[0]
    return {
        "avg_us": float(first.get("avg_us") or 0.0),
        "p50_us": percentile_from_histogram_csv(path, 50.0),
        "p99_us": percentile_from_histogram_csv(path, 99.0),
        "ops": float(first.get("total_count") or 0.0),
    }


def ycsb_export_summary(path: Path) -> dict[str, float]:
    if not path.exists():
        return {"throughput_kops": 0.0, "duration_sec": 0.0, "ops": 0.0}
    text = path.read_text(encoding="utf-8", errors="replace")
    duration = 0.0
    ops = 0.0
    throughput = 0.0
    match = re.search(r"# Load duration \(sec\):\s*([0-9.]+)", text)
    if match:
        duration = float(match.group(1))
    match = re.search(r"# Loading records:\s*(\d+)", text)
    if match:
        ops = float(match.group(1))
    match = re.search(r"# Load throughput \(KOPS\):\s*([0-9.]+)", text)
    if match:
        throughput = float(match.group(1))
    if throughput <= 0.0 and duration > 0.0 and ops > 0.0:
        throughput = ops / duration / 1000.0
    return {"throughput_kops": throughput, "duration_sec": duration, "ops": ops}


def fio_summary(path: Path) -> dict[str, float]:
    payload = read_json(path)
    jobs = payload.get("jobs") or []
    total_iops = 0.0
    total_ios = 0.0
    total_runtime_ms = 0.0
    weighted_lat_ns = 0.0
    p50_values: list[float] = []
    p99_values: list[float] = []
    for job in jobs:
        write = job.get("write") or {}
        clat = write.get("clat_ns") or {}
        pct = clat.get("percentile") or {}
        iops = float(write.get("iops") or 0.0)
        ios = float(write.get("total_ios") or 0.0)
        runtime = float(write.get("runtime") or 0.0)
        mean_ns = float(clat.get("mean") or 0.0)
        total_iops += iops
        total_ios += ios
        total_runtime_ms = max(total_runtime_ms, runtime)
        weighted_lat_ns += mean_ns * ios
        p50_raw = pct.get("50.000000") or pct.get("50.000000%")
        p99_raw = pct.get("99.000000") or pct.get("99.000000%")
        if p50_raw is not None:
            p50_values.append(float(p50_raw) / 1000.0)
        if p99_raw is not None:
            p99_values.append(float(p99_raw) / 1000.0)
    avg_us = weighted_lat_ns / total_ios / 1000.0 if total_ios > 0 else 0.0
    return {
        "throughput_kops": total_iops / 1000.0,
        "avg_us": avg_us,
        "p50_us": max(p50_values) if p50_values else 0.0,
        "p99_us": max(p99_values) if p99_values else 0.0,
        "ops": total_ios,
        "duration_sec": total_runtime_ms / 1000.0 if total_runtime_ms > 0 else 0.0,
    }


def read_meta(path: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    if not path.exists():
        return result
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            result[key.strip()] = value.strip()
    return result


def add_bdev_rows(repo: Path, data_root: Path, prefix: str, rows: list[dict[str, Any]]) -> None:
    iteration = f"{prefix}_rep_bdev"
    iter_dir = data_root / "iterations" / iteration
    for json_path in sorted(iter_dir.glob("raw/fio/replicated_bdev/replicated_bdev_write_jobs*.json")):
        match = re.search(r"jobs(\d+)\.json$", json_path.name)
        if not match:
            continue
        threads = int(match.group(1))
        summary = fio_summary(json_path)
        meta = read_meta(json_path.with_suffix(".meta"))
        rows.append({
            "system": "rep_bdev",
            "label": "rep bdev",
            "threads": threads,
            "throughput_kops": f"{summary['throughput_kops']:.6f}",
            "avg_us": f"{summary['avg_us']:.6f}",
            "p50_us": f"{summary['p50_us']:.6f}",
            "p99_us": f"{summary['p99_us']:.6f}",
            "ops": f"{summary['ops']:.0f}",
            "duration_sec": f"{summary['duration_sec']:.6f}",
            "workload": meta.get("workload", "write"),
            "concurrency_semantics": "fio_numjobs",
            "source_iteration": iteration,
            "source": str(json_path.relative_to(repo)),
        })


def add_ycsb_rows(
    repo: Path,
    data_root: Path,
    prefix: str,
    system: str,
    label: str,
    hist_pattern: str,
    export_pattern: str,
    rows: list[dict[str, Any]],
) -> None:
    for threads in range(1, 9):
        iteration = f"{prefix}_{system}_t{threads}"
        iter_dir = data_root / "iterations" / iteration
        hist_path = glob_one(iter_dir, hist_pattern)
        export_path = glob_one(iter_dir, export_pattern)
        if not hist_path or not export_path:
            continue
        hist = ycsb_hist_summary(hist_path)
        export = ycsb_export_summary(export_path)
        ops = export["ops"] if export["ops"] > 0 else hist["ops"]
        rows.append({
            "system": system,
            "label": label,
            "threads": threads,
            "throughput_kops": f"{export['throughput_kops']:.6f}",
            "avg_us": f"{hist['avg_us']:.6f}",
            "p50_us": f"{hist['p50_us']:.6f}",
            "p99_us": f"{hist['p99_us']:.6f}",
            "ops": f"{ops:.0f}",
            "duration_sec": f"{export['duration_sec']:.6f}",
            "workload": "ycsb_load_insert",
            "concurrency_semantics": "ycsb_client_threads",
            "source_iteration": iteration,
            "source": str(export_path.relative_to(repo)),
            "histogram_source": str(hist_path.relative_to(repo)),
        })


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-prefix", required=True)
    args = parser.parse_args()

    repo = Path(args.repo_root)
    data_root = repo / "data" / "revision" / EXPERIMENT_ID
    prefix = args.iteration_prefix
    group_dir = data_root / "iterations" / prefix
    metrics_dir = group_dir / "metrics"
    paper_current = data_root / "paper_current"

    rows: list[dict[str, Any]] = []
    add_bdev_rows(repo, data_root, prefix, rows)
    add_ycsb_rows(
        repo,
        data_root,
        prefix,
        "ext4",
        "ext4",
        "raw/client/ext4_smoke/kv_write_latency_histogram.csv",
        "raw/client/ext4_smoke/ext4_ycsb_export.txt",
        rows,
    )
    add_ycsb_rows(
        repo,
        data_root,
        prefix,
        "blobfs",
        "BlobFS",
        "raw/client/blobfs_direct_formal/blobfs_ycsb_load_export_histogram.csv",
        "raw/client/blobfs_direct_formal/blobfs_ycsb_load_export.txt",
        rows,
    )

    rows.sort(key=lambda row: (str(row["system"]), int(row["threads"])))
    write_csv(metrics_dir / "m2_concurrency_scaling.csv", rows)
    write_csv(paper_current / "m2_concurrency_scaling.csv", rows)

    systems = ",".join(sorted({str(row["system"]) for row in rows}))
    threads = ",".join(str(value) for value in sorted({int(row["threads"]) for row in rows}))
    run_meta = read_meta(group_dir / "scaling_run.meta")
    manifest_rows = [
        {
            "artifact": "m2_concurrency_scaling.csv",
            "iteration_prefix": prefix,
            "systems": systems,
            "threads": threads,
            "runtime_sec": run_meta.get("runtime_sec", "20"),
            "key_size": run_meta.get("key_size", ""),
            "value_size": run_meta.get("value_size", ""),
            "kv_size": str(
                int(run_meta.get("key_size", "0") or 0)
                + int(run_meta.get("value_size", "0") or 0)
            ) if run_meta.get("key_size") and run_meta.get("value_size") else "",
            "rep_bdev_flush": "false",
            "y_axis": "throughput_kops",
        }
    ]
    write_csv(metrics_dir / "m2_concurrency_scaling_source_manifest.csv", manifest_rows)
    write_csv(paper_current / "m2_concurrency_scaling_source_manifest.csv", manifest_rows)

    print(metrics_dir / "m2_concurrency_scaling.csv")


if __name__ == "__main__":
    main()

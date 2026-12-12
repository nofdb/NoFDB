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


def read_meta(path: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    if not path.exists():
        return result
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            result[key.strip()] = value.strip()
    return result


def first_existing(paths: list[Path]) -> Path | None:
    for path in paths:
        if path.exists():
            return path
    return None


def glob_one(root: Path, pattern: str) -> Path | None:
    matches = sorted(root.glob(pattern))
    return matches[0] if matches else None


def finite_bound(value: float) -> float:
    if math.isfinite(value):
        return value
    return 0.0


def histogram_total_us(hist: dict[str, Any]) -> float:
    bounds = hist.get("bucket_upper_bounds_ns") or []
    counts = hist.get("counts") or []
    total = 0.0
    prev = 0.0
    for raw_bound, raw_count in zip(bounds, counts):
        count = float(raw_count or 0)
        if count <= 0:
            prev = float(raw_bound) if math.isfinite(float(raw_bound)) else prev
            continue
        bound = float(raw_bound)
        if not math.isfinite(bound) or bound > 1e18:
            midpoint = prev
        else:
            midpoint = (prev + bound) / 2.0
            prev = bound
        total += (midpoint / 1000.0) * count
    return total


def histogram_percentile_us(hist: dict[str, Any], percentile: float) -> float:
    bounds = hist.get("bucket_upper_bounds_ns") or []
    counts = hist.get("counts") or []
    total_count = sum(float(c or 0) for c in counts)
    if total_count <= 0:
        return 0.0
    target = total_count * percentile / 100.0
    cumulative = 0.0
    prev = 0.0
    for raw_bound, raw_count in zip(bounds, counts):
        count = float(raw_count or 0)
        bound = float(raw_bound)
        next_cumulative = cumulative + count
        if next_cumulative >= target:
            if count <= 0:
                return prev / 1000.0
            if not math.isfinite(bound) or bound > 1e18:
                return prev / 1000.0
            fraction = (target - cumulative) / count
            return (prev + (bound - prev) * fraction) / 1000.0
        cumulative = next_cumulative
        if math.isfinite(bound) and bound <= 1e18:
            prev = bound
    return prev / 1000.0


def ycsb_hist_summary(path: Path) -> dict[str, float]:
    rows = list(csv.DictReader(path.open("r", encoding="utf-8")))
    if not rows:
        return {"avg_us": 0.0, "p50_us": 0.0, "p95_us": 0.0, "p99_us": 0.0, "ops": 0.0}
    total_count = float(rows[0].get("total_count") or 0)
    avg = float(rows[0].get("avg_us") or 0)
    buckets = []
    for row in rows:
        buckets.append((float(row["bucket_upper_us"]), float(row["count"])))

    def pct(p: float) -> float:
        if total_count <= 0:
            return 0.0
        target = total_count * p / 100.0
        cumulative = 0.0
        prev = 0.0
        for bound, count in buckets:
            next_cumulative = cumulative + count
            if next_cumulative >= target:
                if count <= 0:
                    return prev
                fraction = (target - cumulative) / count
                return prev + (bound - prev) * fraction
            cumulative = next_cumulative
            prev = bound
        return prev

    return {
        "avg_us": avg,
        "p50_us": pct(50.0),
        "p95_us": pct(95.0),
        "p99_us": pct(99.0),
        "ops": total_count,
    }


def fio_summary(path: Path) -> dict[str, float]:
    payload = read_json(path)
    jobs = payload.get("jobs") or []
    if not jobs:
        return {"write_avg_us": 0.0, "sync_avg_us": 0.0, "combined_avg_us": 0.0, "iops": 0.0, "p50_us": 0.0, "p95_us": 0.0, "p99_us": 0.0}
    job = jobs[0]
    write = job.get("write") or {}
    sync = job.get("sync") or {}
    clat = write.get("clat_ns") or {}
    sync_lat = sync.get("lat_ns") or sync.get("clat_ns") or {}
    pct = clat.get("percentile") or {}
    write_avg = float(clat.get("mean") or 0.0) / 1000.0
    sync_avg = float(sync_lat.get("mean") or 0.0) / 1000.0
    return {
        "write_avg_us": write_avg,
        "sync_avg_us": sync_avg,
        "combined_avg_us": write_avg + sync_avg,
        "iops": float(write.get("iops") or 0.0),
        "p50_us": float(pct.get("50.000000") or pct.get("50.000000%") or 0.0) / 1000.0,
        "p95_us": float(pct.get("95.000000") or pct.get("95.000000%") or 0.0) / 1000.0,
        "p99_us": float(pct.get("99.000000") or pct.get("99.000000%") or 0.0) / 1000.0,
    }


def monitor_operations(path: Path) -> dict[str, dict[str, Any]]:
    payload = read_json(path)
    return {op.get("op"): op for op in payload.get("operations", [])}


def env_operations_from_ext4(path: Path) -> dict[str, dict[str, Any]]:
    payload = read_json(path)
    return {op.get("op"): op for op in payload.get("operations", [])}


def env_operations_from_blobfs(path: Path) -> dict[str, dict[str, Any]]:
    payload = read_json(path)
    env = payload.get("blobfs_env_monitor") or {}
    return {op.get("op"): op for op in env.get("operations", [])}


def env_total_us_per_kv(env_ops: dict[str, dict[str, Any]], kv_ops: float) -> float:
    if kv_ops <= 0:
        return 0.0
    total_ns = 0.0
    for name in ("writable_append", "writable_sync", "writable_fsync", "directory_fsync"):
        op = env_ops.get(name) or {}
        total_ns += float(op.get("total_latency_ns") or 0.0)
    return total_ns / 1000.0 / kv_ops


def env_percentile(env_ops: dict[str, dict[str, Any]], name: str, percentile: float) -> float:
    op = env_ops.get(name) or {}
    return histogram_percentile_us(op.get("histogram") or {}, percentile)


def block_total_us_per_kv(monitor_ops: dict[str, dict[str, Any]], kv_ops: float) -> float:
    if kv_ops <= 0:
        return 0.0
    total = 0.0
    for name in ("write", "flush"):
        op = monitor_ops.get(name) or {}
        total += histogram_total_us(op.get("parent_latency") or {})
    return total / kv_ops


def block_op_total_us_per_kv(
    monitor_ops: dict[str, dict[str, Any]], name: str, kv_ops: float
) -> float:
    if kv_ops <= 0:
        return 0.0
    op = monitor_ops.get(name) or {}
    return histogram_total_us(op.get("parent_latency") or {}) / kv_ops


def block_percentile(monitor_ops: dict[str, dict[str, Any]], name: str, percentile: float) -> float:
    op = monitor_ops.get(name) or {}
    return histogram_percentile_us(op.get("parent_latency") or {}, percentile)


def parse_load_ops_from_export(path: Path) -> float:
    if not path.exists():
        return 0.0
    text = path.read_text(encoding="utf-8", errors="replace")
    match = re.search(r"# Loading records:\s*(\d+)", text)
    return float(match.group(1)) if match else 0.0


def write_csv(path: Path, rows: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    fieldnames: list[str] = []
    for row in rows:
        for key in row.keys():
            if key not in fieldnames:
                fieldnames.append(key)
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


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

    bdev_write_dir = data_root / "iterations" / f"{prefix}_bdev_write"
    bdev_durable_dir = data_root / "iterations" / f"{prefix}_bdev_durable"
    ext4_dir = data_root / "iterations" / f"{prefix}_ext4"
    blobfs_dir = data_root / "iterations" / f"{prefix}_blobfs"

    percentile_rows: list[dict[str, Any]] = []
    budget_rows: list[dict[str, Any]] = []

    bdev_write_json = glob_one(bdev_write_dir, "raw/fio/replicated_bdev/*write_jobs1.json")
    if bdev_write_json:
        s = fio_summary(bdev_write_json)
        percentile_rows.append({"system": "M1-bdev-write", "layer": "fio", "operation": "write", **s})
        budget_rows.append({
            "system": "M1-bdev-write",
            "kv_or_block_avg_us": f"{s['write_avg_us']:.6f}",
            "rocksdb_residual_us": "0.000000",
            "fs_env_residual_us": "0.000000",
            "block_write_us": f"{s['write_avg_us']:.6f}",
            "block_flush_us": "0.000000",
            "block_service_us": f"{s['write_avg_us']:.6f}",
            "metric_source": str(bdev_write_json.relative_to(repo)),
        })

    bdev_durable_json = glob_one(bdev_durable_dir, "raw/fio/replicated_bdev/*write_jobs1.json")
    if bdev_durable_json:
        s = fio_summary(bdev_durable_json)
        percentile_rows.append({"system": "M1-bdev-durable", "layer": "fio", "operation": "write+sync", **s})
        budget_rows.append({
            "system": "M1-bdev-durable",
            "kv_or_block_avg_us": f"{s['combined_avg_us']:.6f}",
            "rocksdb_residual_us": "0.000000",
            "fs_env_residual_us": "0.000000",
            "block_write_us": f"{s['write_avg_us']:.6f}",
            "block_flush_us": f"{s['sync_avg_us']:.6f}",
            "block_service_us": f"{s['combined_avg_us']:.6f}",
            "metric_source": str(bdev_durable_json.relative_to(repo)),
        })

    ext4_client = ext4_dir / "raw/client/ext4_smoke"
    ext4_hist = ext4_client / "kv_write_latency_histogram.csv"
    ext4_env = ext4_client / "rocksdb_env_monitor_load.json"
    ext4_mon = first_existing([
        ext4_client / "replicated_bdev_monitor/replicated_bdev_monitor_after.json",
        ext4_client / "performance_breakdown/workloads/ycsb/replicated_bdev_monitor/replicated_bdev_monitor_after.json",
    ])
    if ext4_hist.exists() and ext4_env.exists() and ext4_mon:
        kv = ycsb_hist_summary(ext4_hist)
        kv_ops = kv["ops"] or parse_load_ops_from_export(ext4_client / "ext4_ycsb_export.txt")
        env_ops = env_operations_from_ext4(ext4_env)
        mon_ops = monitor_operations(ext4_mon)
        env_us = env_total_us_per_kv(env_ops, kv_ops)
        block_us = block_total_us_per_kv(mon_ops, kv_ops)
        block_write_us = block_op_total_us_per_kv(mon_ops, "write", kv_ops)
        block_flush_us = block_op_total_us_per_kv(mon_ops, "flush", kv_ops)
        fs_residual = max(env_us - block_us, 0.0)
        rocksdb_residual = max(kv["avg_us"] - env_us, 0.0)
        percentile_rows.append({
            "system": "M1-ext4", "layer": "kv", "operation": "insert", **kv
        })
        percentile_rows.append({
            "system": "M1-ext4", "layer": "env", "operation": "writable_sync",
            "avg_us": env_us, "p50_us": env_percentile(env_ops, "writable_sync", 50.0),
            "p95_us": env_percentile(env_ops, "writable_sync", 95.0),
            "p99_us": env_percentile(env_ops, "writable_sync", 99.0),
            "ops": kv_ops,
        })
        percentile_rows.append({
            "system": "M1-ext4", "layer": "replicated_bdev", "operation": "write",
            "avg_us": block_us, "p50_us": block_percentile(mon_ops, "write", 50.0),
            "p95_us": block_percentile(mon_ops, "write", 95.0),
            "p99_us": block_percentile(mon_ops, "write", 99.0),
            "ops": kv_ops,
        })
        budget_rows.append({
            "system": "M1-ext4",
            "kv_or_block_avg_us": f"{kv['avg_us']:.6f}",
            "rocksdb_residual_us": f"{rocksdb_residual:.6f}",
            "fs_env_residual_us": f"{fs_residual:.6f}",
            "block_write_us": f"{block_write_us:.6f}",
            "block_flush_us": f"{block_flush_us:.6f}",
            "block_service_us": f"{block_us:.6f}",
            "metric_source": f"{ext4_hist.relative_to(repo)};{ext4_env.relative_to(repo)};{ext4_mon.relative_to(repo)}",
        })

    blobfs_client = blobfs_dir / "raw/client/blobfs_direct_formal"
    blobfs_hist = blobfs_client / "blobfs_ycsb_load_export_histogram.csv"
    blobfs_mon = blobfs_client / "replicated_bdev_monitor/replicated_bdev_monitor_load.json"
    if blobfs_hist.exists() and blobfs_mon.exists():
        kv = ycsb_hist_summary(blobfs_hist)
        kv_ops = kv["ops"] or parse_load_ops_from_export(blobfs_client / "blobfs_ycsb_load_export.txt")
        env_ops = env_operations_from_blobfs(blobfs_mon)
        mon_ops = monitor_operations(blobfs_mon)
        env_us = env_total_us_per_kv(env_ops, kv_ops)
        block_us = block_total_us_per_kv(mon_ops, kv_ops)
        block_write_us = block_op_total_us_per_kv(mon_ops, "write", kv_ops)
        block_flush_us = block_op_total_us_per_kv(mon_ops, "flush", kv_ops)
        fs_residual = max(env_us - block_us, 0.0)
        rocksdb_residual = max(kv["avg_us"] - env_us, 0.0)
        percentile_rows.append({
            "system": "M1-BlobFS", "layer": "kv", "operation": "insert", **kv
        })
        percentile_rows.append({
            "system": "M1-BlobFS", "layer": "env", "operation": "writable_sync",
            "avg_us": env_us, "p50_us": env_percentile(env_ops, "writable_sync", 50.0),
            "p95_us": env_percentile(env_ops, "writable_sync", 95.0),
            "p99_us": env_percentile(env_ops, "writable_sync", 99.0),
            "ops": kv_ops,
        })
        percentile_rows.append({
            "system": "M1-BlobFS", "layer": "replicated_bdev", "operation": "write",
            "avg_us": block_us, "p50_us": block_percentile(mon_ops, "write", 50.0),
            "p95_us": block_percentile(mon_ops, "write", 95.0),
            "p99_us": block_percentile(mon_ops, "write", 99.0),
            "ops": kv_ops,
        })
        budget_rows.append({
            "system": "M1-BlobFS",
            "kv_or_block_avg_us": f"{kv['avg_us']:.6f}",
            "rocksdb_residual_us": f"{rocksdb_residual:.6f}",
            "fs_env_residual_us": f"{fs_residual:.6f}",
            "block_write_us": f"{block_write_us:.6f}",
            "block_flush_us": f"{block_flush_us:.6f}",
            "block_service_us": f"{block_us:.6f}",
            "metric_source": f"{blobfs_hist.relative_to(repo)};{blobfs_mon.relative_to(repo)}",
        })

    write_csv(metrics_dir / "latency_percentiles.csv", percentile_rows)
    write_csv(metrics_dir / "latency_budget.csv", budget_rows)
    write_csv(paper_current / "m1_latency_percentiles.csv", percentile_rows)
    write_csv(paper_current / "m1_latency_budget.csv", budget_rows)

    manifest_rows = []
    for name, path in [
        ("M1-bdev-write", bdev_write_dir),
        ("M1-bdev-durable", bdev_durable_dir),
        ("M1-ext4", ext4_dir),
        ("M1-BlobFS", blobfs_dir),
    ]:
        meta = read_meta(path / "run_manifest.meta")
        key_size = meta.get("rocksdb_key_size", "") if name in {"M1-ext4", "M1-BlobFS"} else ""
        value_size = meta.get("rocksdb_value_size", "") if name in {"M1-ext4", "M1-BlobFS"} else ""
        kv_size = meta.get("rocksdb_total_kv_size", "") if name in {"M1-ext4", "M1-BlobFS"} else ""
        manifest_rows.append({
            "paper_dataset": "m1_latency_breakdown",
            "source_experiment": EXPERIMENT_ID,
            "source_iteration": path.name,
            "source_path": str(path.relative_to(repo)),
            "system": name,
            "workload": "20s_load_only_write",
            "threads": "1",
            "record_count": "",
            "runtime_sec": "20",
            "key_size": key_size,
            "value_size": value_size,
            "kv_size": kv_size,
            "block_size": "4096" if name.startswith("M1-bdev") else "",
            "sync": "true" if name in {"M1-ext4", "M1-BlobFS"} else "",
            "use_fsync": "false" if name in {"M1-ext4", "M1-BlobFS"} else "",
            "fio_sync_semantics": "fsync=1" if name == "M1-bdev-durable" else ("write-only" if name == "M1-bdev-write" else ""),
            "notes": "generated_by_normalize_m1_latency_breakdown",
        })
    write_csv(paper_current / "source_manifest.csv", manifest_rows)
    print(f"WROTE {metrics_dir / 'latency_budget.csv'}")


if __name__ == "__main__":
    main()

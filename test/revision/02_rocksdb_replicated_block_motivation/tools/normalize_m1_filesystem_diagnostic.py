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


def read_tsv_kv(path: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    if not path.exists():
        return result
    with path.open("r", encoding="utf-8", errors="replace") as handle:
        reader = csv.reader(handle, delimiter="\t")
        header = next(reader, None)
        if header == ["field", "value"]:
            for row in reader:
                if len(row) >= 2:
                    result[row[0]] = row[1]
        else:
            if header and len(header) >= 2:
                result[header[0]] = header[1]
            for row in reader:
                if len(row) >= 2:
                    result[row[0]] = row[1]
    return result


def read_meta(path: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    if not path.exists():
        return result
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            result[key] = value
    return result


def histogram_percentile_us_from_csv(path: Path, percentile: float) -> float:
    rows = list(csv.DictReader(path.open("r", encoding="utf-8")))
    if not rows:
        return 0.0
    total_count = float(rows[0].get("total_count") or 0)
    if total_count <= 0:
        return 0.0
    target = total_count * percentile / 100.0
    cumulative = 0.0
    prev = 0.0
    for row in rows:
        bound = float(row.get("bucket_upper_us") or 0)
        count = float(row.get("count") or 0)
        next_cumulative = cumulative + count
        if next_cumulative >= target:
            if count <= 0:
                return prev
            fraction = (target - cumulative) / count
            return prev + (bound - prev) * fraction
        cumulative = next_cumulative
        prev = bound
    return prev


def ycsb_hist_summary(path: Path) -> dict[str, float]:
    if not path.exists():
        return {"ops": 0.0, "avg_us": 0.0, "p50_us": 0.0, "p99_us": 0.0}
    rows = list(csv.DictReader(path.open("r", encoding="utf-8")))
    if not rows:
        return {"ops": 0.0, "avg_us": 0.0, "p50_us": 0.0, "p99_us": 0.0}
    return {
        "ops": float(rows[0].get("total_count") or 0),
        "avg_us": float(rows[0].get("avg_us") or 0),
        "p50_us": histogram_percentile_us_from_csv(path, 50.0),
        "p99_us": histogram_percentile_us_from_csv(path, 99.0),
    }


def env_ops_ext4(path: Path) -> dict[str, dict[str, Any]]:
    if not path.exists():
        return {}
    payload = read_json(path)
    return {op.get("op"): op for op in payload.get("operations", [])}


def env_filetype_ops_ext4(path: Path) -> list[dict[str, Any]]:
    if not path.exists():
        return []
    payload = read_json(path)
    return list(payload.get("file_type_operations") or [])


def env_ops_blobfs(path: Path) -> dict[str, dict[str, Any]]:
    if not path.exists():
        return {}
    payload = read_json(path)
    env = payload.get("blobfs_env_monitor") or {}
    return {op.get("op"): op for op in env.get("operations", [])}


def env_filetype_ops_blobfs(path: Path) -> list[dict[str, Any]]:
    if not path.exists():
        return []
    payload = read_json(path)
    env = payload.get("blobfs_env_monitor") or {}
    return list(env.get("file_type_operations") or [])


def blobfs_sync_ops(path: Path) -> tuple[float, dict[str, dict[str, Any]]]:
    if not path.exists():
        return 0.0, {}
    payload = read_json(path)
    monitor = payload.get("blobfs_sync_monitor") or {}
    ticks_hz = float(monitor.get("ticks_hz") or 0)
    return ticks_hz, {op.get("op"): op for op in monitor.get("operations", [])}


def ticks_total_us(op: dict[str, Any], ticks_hz: float) -> float:
    if ticks_hz <= 0:
        return 0.0
    return float(op.get("total_ticks") or 0) * 1_000_000.0 / ticks_hz


def ticks_avg_us_per_sync(op: dict[str, Any], ticks_hz: float, sync_count: float) -> float:
    if sync_count <= 0:
        return 0.0
    return ticks_total_us(op, ticks_hz) / sync_count


def blobfs_frontend_sync_count(kv_ops: float, sync_total_ops: float) -> float:
    """Return the denominator for per-request BlobFS WAL sync cost.

    BlobFS exposes several internal sync/flush sub-operations per foreground
    write.  The paper figure wants the cost paid by one foreground RocksDB/YCSB
    insert, so the denominator must be the frontend operation count rather than
    the internal sync_total counter.
    """
    if kv_ops > 0:
        return kv_ops
    return sync_total_ops


def op_avg_us(op: dict[str, Any]) -> float:
    ops = float(op.get("ops") or 0)
    if ops <= 0:
        return 0.0
    return float(op.get("total_latency_ns") or 0) / ops / 1000.0


def op_total_us_per_kv(op: dict[str, Any], kv_ops: float) -> float:
    if kv_ops <= 0:
        return 0.0
    return float(op.get("total_latency_ns") or 0) / 1000.0 / kv_ops


def monitor_ops(path: Path) -> dict[str, dict[str, Any]]:
    if not path.exists():
        return {}
    payload = read_json(path)
    return {op.get("op"): op for op in payload.get("operations", [])}


def hist_midpoint_total_us(hist: dict[str, Any]) -> float:
    bounds = hist.get("bucket_upper_bounds_ns") or []
    counts = hist.get("counts") or []
    total = 0.0
    prev = 0.0
    for raw_bound, raw_count in zip(bounds, counts):
        count = float(raw_count or 0)
        if count <= 0:
            try:
                bound_value = float(raw_bound)
                if math.isfinite(bound_value):
                    prev = bound_value
            except Exception:
                pass
            continue
        bound = float(raw_bound)
        midpoint = prev if (not math.isfinite(bound) or bound > 1e18) else (prev + bound) / 2.0
        if math.isfinite(bound) and bound <= 1e18:
            prev = bound
        total += midpoint / 1000.0 * count
    return total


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


def foreground_candidate(file_type: str, operation: str) -> str:
    if file_type == "wal" and operation in {
        "writable_append",
        "writable_sync",
        "writable_fsync",
        "writable_flush",
    }:
        return "yes"
    return "no"


def exceeds_total(component_sum: float, total: float) -> str:
    tolerance = max(0.1, total * 0.01)
    return "yes" if component_sum > total + tolerance else "no"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-prefix", required=True)
    parser.add_argument("--ext4-iteration")
    parser.add_argument("--blobfs-iteration")
    args = parser.parse_args()

    repo = Path(args.repo_root)
    root = repo / "data" / "revision" / EXPERIMENT_ID
    group = root / "iterations" / args.iteration_prefix
    metrics = group / "metrics"
    ext4_iteration = args.ext4_iteration or f"{args.iteration_prefix}_ext4"
    blobfs_iteration = args.blobfs_iteration or f"{args.iteration_prefix}_blobfs"
    ext4_client = root / "iterations" / ext4_iteration / "raw/client/ext4_smoke"
    blob_client = root / "iterations" / blobfs_iteration / "raw/client/blobfs_direct_formal"

    rows: list[dict[str, Any]] = []
    component_rows: list[dict[str, Any]] = []
    filetype_rows: list[dict[str, Any]] = []
    pressure_rows: list[dict[str, Any]] = []
    sync_breakdown_rows: list[dict[str, Any]] = []
    capability_rows: list[dict[str, Any]] = []

    variants = [
        {
            "variant": "M1-ext4",
            "client": ext4_client,
            "hist": ext4_client / "kv_write_latency_histogram.csv",
            "env": ext4_client / "rocksdb_env_monitor_load.json",
            "env_loader": env_ops_ext4,
            "env_filetype_loader": env_filetype_ops_ext4,
            "monitor": ext4_client / "performance_breakdown/workloads/ycsb/replicated_bdev_monitor/replicated_bdev_monitor_after.json",
            "trace_summary": ext4_client / "performance_breakdown/workloads/ycsb/filesystem_trace/trace_summary.tsv",
            "sync_window_summary": ext4_client / "performance_breakdown/workloads/ycsb/filesystem_trace/sync_window_summary.tsv",
            "trace_meta": ext4_client / "performance_breakdown/workloads/ycsb/filesystem_trace/tracefs.meta",
        },
        {
            "variant": "M1-BlobFS",
            "client": blob_client,
            "hist": blob_client / "blobfs_ycsb_load_export_histogram.csv",
            "env": blob_client / "replicated_bdev_monitor/replicated_bdev_monitor_load.json",
            "env_loader": env_ops_blobfs,
            "env_filetype_loader": env_filetype_ops_blobfs,
            "monitor": blob_client / "replicated_bdev_monitor/replicated_bdev_monitor_load.json",
            "trace_summary": None,
            "sync_window_summary": None,
            "trace_meta": None,
        },
    ]

    for spec in variants:
        variant = spec["variant"]
        kv = ycsb_hist_summary(spec["hist"])
        kv_ops = kv["ops"]
        rows.append({
            "variant": variant,
            "metric": "kv_end_to_end",
            "ops": f"{kv_ops:.0f}",
            "avg_us": f"{kv['avg_us']:.6f}",
            "p50_us": f"{kv['p50_us']:.6f}",
            "p99_us": f"{kv['p99_us']:.6f}",
            "source": str(spec["hist"].relative_to(repo)) if spec["hist"].exists() else "",
        })

        env_ops = spec["env_loader"](spec["env"])
        filetype_ops = spec["env_filetype_loader"](spec["env"])
        for op_name in ("writable_append", "writable_sync", "writable_fsync", "directory_fsync"):
            op = env_ops.get(op_name) or {}
            component_rows.append({
                "variant": variant,
                "component": op_name,
                "scope": "env_operation_aggregate",
                "ops": op.get("ops", 0),
                "bytes": op.get("bytes", 0),
                "avg_us_per_op": f"{op_avg_us(op):.6f}",
                "budget_us_per_kv": f"{op_total_us_per_kv(op, kv_ops):.6f}",
                "use_in_final_latency_stack": "candidate_only_if_foreground",
                "source": str(spec["env"].relative_to(repo)) if spec["env"].exists() else "",
            })

        for op in filetype_ops:
            operation = str(op.get("op") or "")
            file_type = str(op.get("file_type") or "unknown")
            filetype_rows.append({
                "variant": variant,
                "phase": "load",
                "file_type": file_type,
                "operation": operation,
                "ops": op.get("ops", 0),
                "failed_ops": op.get("failed_ops", 0),
                "bytes": op.get("bytes", 0),
                "avg_us_per_op": f"{op_avg_us(op):.6f}",
                "budget_us_per_kv": f"{op_total_us_per_kv(op, kv_ops):.6f}",
                "foreground_candidate": foreground_candidate(file_type, operation),
                "source": str(spec["env"].relative_to(repo)) if spec["env"].exists() else "",
            })

        mon = monitor_ops(spec["monitor"])
        for op_name in ("write", "flush", "write_zeroes", "unmap"):
            op = mon.get(op_name) or {}
            parent_ops = float(op.get("parent_ops") or 0)
            hist = op.get("parent_latency") or {}
            total_us = hist_midpoint_total_us(hist)
            pressure_rows.append({
                "variant": variant,
                "op": op_name,
                "parent_ops": f"{parent_ops:.0f}",
                "user_bytes": op.get("user_bytes", 0),
                "replicated_bytes": op.get("replicated_bytes", 0),
                "ops_per_kv": f"{(parent_ops / kv_ops) if kv_ops else 0.0:.6f}",
                "budget_us_per_kv": f"{(total_us / kv_ops) if kv_ops else 0.0:.6f}",
                "use_in_final_latency_stack": "false",
                "source": str(spec["monitor"].relative_to(repo)) if spec["monitor"].exists() else "",
            })

        trace_summary = spec.get("trace_summary")
        sync_window_summary = spec.get("sync_window_summary")
        trace_meta = spec.get("trace_meta")
        if trace_summary:
            summary = read_tsv_kv(trace_summary)
            meta = read_meta(trace_meta) if trace_meta else {}
            sync_summary = read_tsv_kv(sync_window_summary) if sync_window_summary else {}
            for key, value in summary.items():
                rows.append({
                    "variant": variant,
                    "metric": f"tracefs_{key}",
                    "value": value,
                    "source": str(trace_summary.relative_to(repo)) if trace_summary.exists() else "",
                })
            capability_rows.append({
                "variant": variant,
                "capability": "ext4_tracefs",
                "status": "present" if trace_summary.exists() else "missing",
                "enabled": meta.get("enabled", ""),
                "enabled_event_count": meta.get("enabled_event_count", ""),
                "source": str(trace_meta.relative_to(repo)) if trace_meta and trace_meta.exists() else "",
            })
            sync_count = float(sync_summary.get("sync_count") or 0)
            if sync_count > 0:
                sync_total = float(sync_summary.get("sync_total_us_avg") or 0)
                block_write = float(sync_summary.get("block_write_span_us_avg") or 0)
                block_flush = float(sync_summary.get("block_flush_span_us_avg") or 0)
                metadata = float(sync_summary.get("jbd2_span_us_avg") or 0)
                residual = max(sync_total - block_write - block_flush - metadata, 0.0)
                sync_breakdown_rows.append({
                    "variant": variant,
                    "phase": "load",
                    "sync_count": f"{sync_count:.0f}",
                    "sync_total_avg_us": f"{sync_total:.6f}",
                    "data_write_avg_us": f"{block_write:.6f}",
                    "metadata_journal_avg_us": f"{metadata:.6f}",
                    "flush_barrier_avg_us": f"{block_flush:.6f}",
                    "residual_avg_us": f"{residual:.6f}",
                    "block_write_events_per_sync": sync_summary.get("block_write_events_per_sync", ""),
                    "block_flush_events_per_sync": sync_summary.get("block_flush_events_per_sync", ""),
                    "jbd2_events_per_sync": sync_summary.get("jbd2_events_per_sync", ""),
                    "evidence_type": "trace_marker_window_span",
                    "component_semantics": "overlapping_spans_not_stackable",
                    "component_sum_avg_us": f"{(block_write + block_flush + metadata):.6f}",
                    "component_sum_exceeds_total": exceeds_total(
                        block_write + block_flush + metadata, sync_total),
                    "source": str(sync_window_summary.relative_to(repo)) if sync_window_summary and sync_window_summary.exists() else "",
                })
            capability_rows.append({
                "variant": variant,
                "capability": "wal_sync_internal_breakdown",
                "status": "present" if sync_count > 0 else "missing",
                "enabled": meta.get("sync_window_trace_enabled", ""),
                "enabled_event_count": f"{sync_count:.0f}" if sync_count else "",
                "source": str(sync_window_summary.relative_to(repo)) if sync_window_summary and sync_window_summary.exists() else "",
                "notes": "" if sync_count > 0 else "missing trace_marker sync windows",
            })
        else:
            ticks_hz, sync_ops = blobfs_sync_ops(spec["env"])
            sync_total = sync_ops.get("sync_total") or {}
            internal_sync_count = float(sync_total.get("ops") or 0)
            sync_count = blobfs_frontend_sync_count(kv_ops, internal_sync_count)
            if sync_count > 0:
                data_flush = sync_ops.get("data_flush") or {}
                metadata_sync = sync_ops.get("metadata_sync") or {}
                flush_barrier = sync_ops.get("flush_barrier") or {}
                sync_total_avg = ticks_avg_us_per_sync(sync_total, ticks_hz, sync_count)
                data_avg = ticks_avg_us_per_sync(data_flush, ticks_hz, sync_count)
                metadata_avg = ticks_avg_us_per_sync(metadata_sync, ticks_hz, sync_count)
                flush_avg = ticks_avg_us_per_sync(flush_barrier, ticks_hz, sync_count)
                residual = max(sync_total_avg - data_avg - metadata_avg - flush_avg, 0.0)
                sync_breakdown_rows.append({
                    "variant": variant,
                    "phase": "load",
                    "sync_count": f"{sync_count:.0f}",
                    "sync_total_avg_us": f"{sync_total_avg:.6f}",
                    "data_write_avg_us": f"{data_avg:.6f}",
                    "metadata_journal_avg_us": f"{metadata_avg:.6f}",
                    "flush_barrier_avg_us": f"{flush_avg:.6f}",
                    "residual_avg_us": f"{residual:.6f}",
                    "block_write_events_per_sync": "",
                    "block_flush_events_per_sync": "",
                    "jbd2_events_per_sync": "",
                    "evidence_type": "blobfs_internal_summary",
                    "component_semantics": (
                        "summary_components_normalized_by_foreground_kv_ops"
                    ),
                    "component_sum_avg_us": f"{(data_avg + metadata_avg + flush_avg):.6f}",
                    "component_sum_exceeds_total": exceeds_total(
                        data_avg + metadata_avg + flush_avg, sync_total_avg),
                    "source": str(spec["env"].relative_to(repo)) if spec["env"].exists() else "",
                })
            capability_rows.append({
                "variant": variant,
                "capability": "blobfs_env_monitor",
                "status": "present" if spec["env"].exists() else "missing",
                "enabled": "",
                "enabled_event_count": "",
                "source": str(spec["env"].relative_to(repo)) if spec["env"].exists() else "",
            })
            capability_rows.append({
                "variant": variant,
                "capability": "wal_sync_internal_breakdown",
                "status": "present" if sync_count > 0 else "missing",
                "enabled": "true" if sync_ops else "",
                "enabled_event_count": f"{sync_count:.0f}" if sync_count else "",
                "source": str(spec["env"].relative_to(repo)) if spec["env"].exists() else "",
                "notes": (
                    f"internal_sync_total_ops={internal_sync_count:.0f}; "
                    "latency normalized by foreground kv ops"
                ) if sync_count > 0 else "monitor JSON has no blobfs_sync_monitor sync_total data",
            })

        capability_rows.append({
            "variant": variant,
            "capability": "env_file_type_classification",
            "status": "present" if filetype_ops else "missing",
            "enabled": "true" if filetype_ops else "",
            "enabled_event_count": len(filetype_ops) if filetype_ops else "",
            "source": str(spec["env"].relative_to(repo)) if spec["env"].exists() else "",
            "notes": "" if filetype_ops else "Env monitor JSON has no file_type_operations",
        })

    blob_ticks_hz, blob_sync_ops = blobfs_sync_ops(blob_client / "replicated_bdev_monitor/replicated_bdev_monitor_load.json")
    blob_data_meta_present = bool(
        blob_ticks_hz > 0
        and (blob_sync_ops.get("data_flush") or {}).get("ops")
        and (blob_sync_ops.get("metadata_sync") or {}).get("ops")
    )
    capability_rows.append({
        "variant": "M1-BlobFS",
        "capability": "blobfs_internal_data_vs_metadata_latency",
        "status": "present" if blob_data_meta_present else "missing",
        "enabled": "true" if blob_sync_ops else "",
        "enabled_event_count": (blob_sync_ops.get("sync_total") or {}).get("ops", ""),
        "source": str((blob_client / "replicated_bdev_monitor/replicated_bdev_monitor_load.json").relative_to(repo))
        if (blob_client / "replicated_bdev_monitor/replicated_bdev_monitor_load.json").exists()
        else "",
        "notes": "" if blob_data_meta_present else "missing BlobFS data_flush or metadata_sync counters",
    })

    write_csv(metrics / "m1_diagnostic_summary.csv", rows)
    write_csv(metrics / "foreground_component_candidates.csv", component_rows)
    write_csv(metrics / "env_filetype_ops.csv", filetype_rows)
    write_csv(metrics / "block_pressure.csv", pressure_rows)
    write_csv(metrics / "sync_window_breakdown.csv", sync_breakdown_rows)
    write_csv(metrics / "diagnostic_capability_matrix.csv", capability_rows)
    print(f"WROTE {metrics}")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import json
from pathlib import Path
from typing import Any


REVISION_EXPERIMENT = "02_rocksdb_replicated_block_motivation"
EVALUATION_EXPERIMENT = "03_motivation_native_method"


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open("r", encoding="utf-8") as handle:
        return list(csv.DictReader(handle))


def write_rows(path: Path, rows: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if not rows:
        path.write_text("", encoding="utf-8")
        return
    fields: list[str] = []
    for row in rows:
        for key in row:
            if key not in fields:
                fields.append(key)
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def read_meta(path: Path) -> dict[str, str]:
    result: dict[str, str] = {}
    if not path.exists():
        return result
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            result[key.strip()] = value.strip()
    return result


def row_float(row: dict[str, str], key: str) -> float:
    value = row.get(key, "")
    return float(value) if value not in {"", None} else 0.0


def find_row(rows: list[dict[str, str]], **filters: str) -> dict[str, str]:
    for row in rows:
        if all(row.get(key) == value for key, value in filters.items()):
            return row
    return {}


def load_json(path: Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def build_latency_rows(
    repo: Path,
    old_eval: Path,
    m1_prefix: str,
    diagnostic_rows: list[dict[str, str]],
) -> list[dict[str, Any]]:
    old_latency = read_rows(old_eval / "m1_latency_avg_p99.csv")
    rep_bdev = find_row(old_latency, system="rep_bdev")
    rows: list[dict[str, Any]] = [rep_bdev]
    for system, variant, label in [
        ("ext4", "M1-ext4", "RocksDB/ext4 on rep-bdev"),
        ("blobfs", "M1-BlobFS", "RocksDB/BlobFS on rep-bdev"),
    ]:
        source = find_row(diagnostic_rows, variant=variant, metric="kv_end_to_end")
        rows.append({
            "system": system,
            "label": label,
            "avg_us": f"{row_float(source, 'avg_us'):.6f}",
            "p99_us": f"{row_float(source, 'p99_us'):.6f}",
            "p99_semantics": "histogram_interpolated",
            "avg_source": source.get("source", ""),
            "p99_source": source.get("source", ""),
        })
    return rows


def build_end_to_end_rows(
    old_eval: Path,
    diagnostic_rows: list[dict[str, str]],
) -> list[dict[str, Any]]:
    old_rows = read_rows(old_eval / "m1_wal_sync_breakdown_end_to_end.csv")
    rep_bdev = find_row(old_rows, system="replicated_bdev")
    rows: list[dict[str, Any]] = [rep_bdev]
    for system, variant, label in [
        ("ext4", "M1-ext4", "ext4"),
        ("blobfs", "M1-BlobFS", "BlobFS"),
    ]:
        source = find_row(diagnostic_rows, variant=variant, metric="kv_end_to_end")
        rows.append({
            "system": system,
            "label": label,
            "avg_us": f"{row_float(source, 'avg_us'):.6f}",
            "source": source.get("source", ""),
        })
    return rows


def build_breakdown_plot_values(repo: Path, sync_rows: list[dict[str, str]]) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    ext4 = find_row(sync_rows, variant="M1-ext4")
    rows.append({
        "system": "ext4",
        "label": "ext4",
        "data_events_per_sync": row_float(ext4, "block_write_events_per_sync"),
        "metadata_events_per_sync": row_float(ext4, "jbd2_events_per_sync"),
        "barrier_events_per_sync": row_float(ext4, "block_flush_events_per_sync"),
        "count_semantics": "tracefs_events_per_wal_sync_window",
        "source": ext4.get("source", ""),
    })

    blobfs = find_row(sync_rows, variant="M1-BlobFS")
    source = blobfs.get("source", "")
    monitor = load_json(repo / source) if source else {}
    sync_monitor = monitor.get("blobfs_sync_monitor") or {}
    ops = {op.get("op"): float(op.get("ops") or 0) for op in sync_monitor.get("operations", [])}
    # sync_rows.sync_count is already normalized to the frontend WAL/KV request
    # count for BlobFS.  The raw BlobFS monitor's sync_total counter includes
    # multiple internal flush/sync sub-operations per foreground write and must
    # not be used as the denominator here.
    sync_count = row_float(blobfs, "sync_count")
    divisor = sync_count if sync_count > 0 else 1.0
    rows.append({
        "system": "blobfs",
        "label": "BlobFS",
        "data_events_per_sync": ops.get("data_flush", 0.0) / divisor,
        "metadata_events_per_sync": ops.get("metadata_sync", 0.0) / divisor,
        "barrier_events_per_sync": ops.get("flush_barrier", 0.0) / divisor,
        "count_semantics": "blobfs_internal_ops_per_wal_sync",
        "source": source,
    })
    return rows


def build_m2_rows(old_eval: Path, m2_rows: list[dict[str, str]]) -> list[dict[str, Any]]:
    old_rows = read_rows(old_eval / "m2_concurrency_scaling.csv")
    rows: list[dict[str, Any]] = [
        row for row in old_rows
        if row.get("system") == "rep_bdev" and int(row.get("threads", "0")) <= 4
    ]
    for row in m2_rows:
        if row.get("system") in {"ext4", "blobfs"} and int(row.get("threads", "0")) <= 4:
            rows.append(row)
    rows.sort(key=lambda row: ({"blobfs": 0, "ext4": 1, "rep_bdev": 2}.get(str(row["system"]), 99), int(row["threads"])))
    return rows


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--m1-prefix", required=True)
    parser.add_argument("--m2-prefix", required=True)
    parser.add_argument("--output-id", default="paper_current")
    args = parser.parse_args()

    repo = Path(args.repo_root)
    eval_root = repo / "data" / "evaluation" / EVALUATION_EXPERIMENT
    old_eval = eval_root / "paper_current"
    out = eval_root / args.output_id
    rev_root = repo / "data" / "revision" / REVISION_EXPERIMENT

    m1_group = rev_root / "iterations" / args.m1_prefix
    m2_group = rev_root / "iterations" / args.m2_prefix
    diagnostic_rows = read_rows(m1_group / "metrics" / "m1_diagnostic_summary.csv")
    sync_rows = read_rows(m1_group / "metrics" / "sync_window_breakdown.csv")
    m2_rows = read_rows(m2_group / "metrics" / "m2_concurrency_scaling.csv")
    m1_meta = read_meta(m1_group / "diagnostic_run.meta")
    m2_meta = read_meta(m2_group / "scaling_run.meta")

    write_rows(out / "m1_latency_avg_p99.csv", build_latency_rows(repo, old_eval, args.m1_prefix, diagnostic_rows))
    write_rows(out / "m1_wal_sync_breakdown.csv", sync_rows)
    write_rows(out / "m1_wal_sync_breakdown_end_to_end.csv", build_end_to_end_rows(old_eval, diagnostic_rows))
    write_rows(out / "m1_wal_sync_breakdown_plot_values.csv", build_breakdown_plot_values(repo, sync_rows))
    write_rows(out / "m2_concurrency_scaling.csv", build_m2_rows(old_eval, m2_rows))

    write_rows(out / "m1_wal_sync_breakdown_source_manifest.csv", [
        {
            "artifact": "m1_wal_sync_breakdown.csv",
            "source_iteration": args.m1_prefix,
            "source_path": str((m1_group / "metrics" / "sync_window_breakdown.csv").relative_to(repo)),
            "notes": "1KiB KV ext4/BlobFS rerun; direct rep-bdev baseline retained from previous paper_current",
        },
        {
            "artifact": "m1_wal_sync_breakdown_end_to_end.csv",
            "source_iteration": args.m1_prefix,
            "source_path": str((m1_group / "metrics" / "m1_diagnostic_summary.csv").relative_to(repo)),
            "notes": "ext4/BlobFS avg latency from 1KiB rerun; rep-bdev row retained",
        },
    ])
    write_rows(out / "m2_concurrency_scaling_source_manifest.csv", [
        {
            "artifact": "m2_concurrency_scaling.csv",
            "iteration_prefix": args.m2_prefix,
            "systems": "rep_bdev,ext4,blobfs",
            "threads": "1,2,3,4",
            "runtime_sec": m2_meta.get("runtime_sec", "20"),
            "key_size": m2_meta.get("key_size", ""),
            "value_size": m2_meta.get("value_size", ""),
            "kv_size": str(int(m2_meta.get("key_size", "0") or 0) + int(m2_meta.get("value_size", "0") or 0)),
            "rep_bdev_flush": "false",
            "y_axis": "throughput_kops",
            "notes": "ext4/BlobFS t1-t4 rerun at 1KiB KV; rep-bdev t1-t4 retained",
        }
    ])

    write_rows(out / "source_manifest.csv", [
        {
            "paper_dataset": "m1_filesystem_diagnostic",
            "source_experiment": REVISION_EXPERIMENT,
            "source_iteration": args.m1_prefix,
            "source_path": str(m1_group.relative_to(repo)),
            "system": "M1-ext4/M1-BlobFS",
            "workload": "20s_load_only_write",
            "threads": "1",
            "record_count": m1_meta.get("record_count", ""),
            "runtime_sec": m1_meta.get("runtime_sec", ""),
            "key_size": m1_meta.get("key_size", ""),
            "value_size": m1_meta.get("value_size", ""),
            "kv_size": m1_meta.get("kv_size", ""),
            "block_size": "",
            "sync": "true",
            "use_fsync": "false",
            "fio_sync_semantics": "",
            "notes": "1KiB KV rerun; direct bdev rows retained from previous paper_current",
        },
        {
            "paper_dataset": "m2_concurrency_scaling",
            "source_experiment": REVISION_EXPERIMENT,
            "source_iteration": args.m2_prefix,
            "source_path": str(m2_group.relative_to(repo)),
            "system": "M2-ext4/M2-BlobFS",
            "workload": "20s_load_only_write",
            "threads": "1,2,3,4",
            "record_count": m2_meta.get("record_count", ""),
            "runtime_sec": m2_meta.get("runtime_sec", ""),
            "key_size": m2_meta.get("key_size", ""),
            "value_size": m2_meta.get("value_size", ""),
            "kv_size": str(int(m2_meta.get("key_size", "0") or 0) + int(m2_meta.get("value_size", "0") or 0)),
            "block_size": "",
            "sync": "true",
            "use_fsync": "false",
            "fio_sync_semantics": "",
            "notes": "1KiB KV t1-t4 rerun; direct bdev t1-t4 retained",
        },
    ])
    write_rows(out / "native_method_source_manifest.csv", [
        {
            "artifact": "motivation_native_method.pdf",
            "artifact_type": "figure",
            "evaluation_path": f"plot/evaluation/{EVALUATION_EXPERIMENT}/{args.output_id}/figures/motivation_native_method.pdf",
            "revision_source": f"{args.m1_prefix};{args.m2_prefix}",
            "source_kind": "1KiB KV rerun",
            "notes": "Generated from evaluation paper_current CSVs after targeted ext4/BlobFS rerun",
        }
    ])
    print(out)


if __name__ == "__main__":
    main()

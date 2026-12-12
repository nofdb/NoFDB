#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import json
import re
from pathlib import Path
from typing import Any


EXPERIMENT_ID = "01_replicated_bdev_feasibility_validation"
PERCENTILES = (50.0, 95.0, 99.0, 99.9)
IOSTAT_COUNTER_FIELDS = (
    "bytes_read",
    "num_read_ops",
    "bytes_written",
    "num_write_ops",
    "bytes_unmapped",
    "num_unmap_ops",
    "bytes_copied",
    "num_copy_ops",
    "read_latency_ticks",
    "write_latency_ticks",
    "unmap_latency_ticks",
    "copy_latency_ticks",
)
NETDEV_COUNTER_FIELDS = (
    "rx_bytes",
    "tx_bytes",
    "rx_packets",
    "tx_packets",
    "rx_errors",
    "tx_errors",
)
MONITOR_COMPONENTS = (
    "parent_latency",
    "critical_child_latency",
    "replicated_overhead_latency",
    "pre_child_latency",
    "post_child_latency",
    "fanout_spread_latency",
)
PHASES = (
    ("load", "write", "before_load", "after_load_before_run", "replicated_bdev_monitor_load.json"),
    ("run", "read", "after_load_before_run", "after_run", "replicated_bdev_monitor_run.json"),
)


def rel(path: Path, repo_root: Path) -> str:
    try:
        return str(path.relative_to(repo_root))
    except ValueError:
        return str(path)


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


def read_json(path: Path) -> Any:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def write_csv(path: Path, rows: list[dict[str, Any]], fields: list[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def safe_int(value: Any) -> int:
    try:
        if value == "":
            return 0
        return int(value)
    except (TypeError, ValueError):
        try:
            return int(float(value))
        except (TypeError, ValueError):
            return 0


def safe_float(value: Any) -> float:
    try:
        if value == "":
            return 0.0
        return float(value)
    except (TypeError, ValueError):
        return 0.0


def ratio_string(numerator: int, denominator: int) -> str:
    return f"{numerator / denominator:.6f}" if denominator else ""


def ticks_to_us(ticks: int, tick_rate: int) -> float:
    if tick_rate <= 0:
        return 0.0
    return ticks * 1_000_000.0 / tick_rate


def parse_ycsb_export(path: Path) -> list[dict[str, Any]]:
    count_re = re.compile(r"^Count:\s+([0-9]+)\s+Average:\s+([0-9.]+)\s+StdDev:\s+([0-9.]+)")
    percentile_re = re.compile(r"(P[0-9.]+):\s+([0-9.]+)")
    summaries: dict[str, dict[str, Any]] = {
        "ycsb_load": {
            "workload": "ycsb_load",
            "phase": "load",
            "logical_op": "write",
            "ops": "",
            "avg_us": "",
            "stddev_us": "",
            "micros_per_op": "",
            "ops_sec": "",
            "throughput_kops": "",
            "source_raw_path": str(path),
        },
        "ycsb_run": {
            "workload": "ycsb_run",
            "phase": "run",
            "logical_op": "read",
            "ops": "",
            "avg_us": "",
            "stddev_us": "",
            "micros_per_op": "",
            "ops_sec": "",
            "throughput_kops": "",
            "source_raw_path": str(path),
        },
    }
    current: str | None = None
    for raw_line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw_line.strip()
        if line.startswith("# Load duration"):
            current = "ycsb_load"
            summaries[current]["duration_sec"] = line.split(":", 1)[1].strip()
            continue
        if line.startswith("# Run duration"):
            current = "ycsb_run"
            summaries[current]["duration_sec"] = line.split(":", 1)[1].strip()
            continue
        if line.startswith("# Loading records:"):
            summaries["ycsb_load"]["ops"] = line.split(":", 1)[1].strip()
            continue
        if line.startswith("# Run operations:"):
            summaries["ycsb_run"]["ops"] = line.split(":", 1)[1].strip()
            continue
        if line.startswith("# Load throughput (KOPS):"):
            value = line.split(":", 1)[1].strip()
            summaries["ycsb_load"]["throughput_kops"] = value
            summaries["ycsb_load"]["ops_sec"] = f"{safe_float(value) * 1000.0:.6f}"
            continue
        if line.startswith("# Run throughput (KOPS):"):
            value = line.split(":", 1)[1].strip()
            summaries["ycsb_run"]["throughput_kops"] = value
            summaries["ycsb_run"]["ops_sec"] = f"{safe_float(value) * 1000.0:.6f}"
            continue
        if current is None:
            continue
        count_match = count_re.match(line)
        if count_match and not summaries[current].get("avg_us"):
            summaries[current]["ops"] = summaries[current].get("ops") or count_match.group(1)
            summaries[current]["avg_us"] = count_match.group(2)
            summaries[current]["micros_per_op"] = count_match.group(2)
            summaries[current]["stddev_us"] = count_match.group(3)
            continue
        if line.startswith("Percentiles(us):") and not summaries[current].get("p50_us"):
            for label, value in percentile_re.findall(line):
                normalized = label.lower().replace(".", "_")
                summaries[current][f"{normalized}_us"] = value
    return [summaries["ycsb_load"], summaries["ycsb_run"]]


def monitor_operation(monitor: dict[str, Any], op: str) -> dict[str, Any]:
    for operation in monitor.get("operations", []):
        if operation.get("op") == op:
            return operation
    return {}


def histogram_intervals_us(histogram: dict[str, Any]) -> list[tuple[float, float, int]]:
    bounds = histogram.get("bucket_upper_bounds_ns", [])
    counts = histogram.get("counts", [])
    max_ns = safe_int(histogram.get("max_ns", 0))
    intervals: list[tuple[float, float, int]] = []
    lower_ns = 0
    for index, count_value in enumerate(counts):
        count = safe_int(count_value)
        upper_ns = safe_int(bounds[index]) if index < len(bounds) else max_ns
        if upper_ns >= 2**63:
            upper_ns = max_ns
        if count > 0:
            effective_upper_ns = max(upper_ns, lower_ns)
            intervals.append((lower_ns / 1000.0, effective_upper_ns / 1000.0, count))
        if upper_ns < 2**63 and upper_ns > lower_ns:
            lower_ns = upper_ns
    return intervals


def percentile_from_intervals(intervals: list[tuple[float, float, int]], percentile: float) -> float:
    total = sum(count for _, _, count in intervals)
    if total <= 0:
        return 0.0
    threshold = total * percentile / 100.0
    so_far = 0
    for _, upper_us, count in intervals:
        so_far += count
        if so_far >= threshold:
            return upper_us
    return intervals[-1][1]


def midpoint_avg_from_intervals(intervals: list[tuple[float, float, int]]) -> float:
    total = sum(count for _, _, count in intervals)
    if total <= 0:
        return 0.0
    weighted_sum = sum(((lower + upper) / 2.0) * count for lower, upper, count in intervals)
    return weighted_sum / total


def histogram_latency_fields(histogram: dict[str, Any]) -> dict[str, Any]:
    intervals = histogram_intervals_us(histogram)
    fields: dict[str, Any] = {
        "io_count": sum(count for _, _, count in intervals),
        "avg_us": "",
        "p50_us": "",
        "p95_us": "",
        "p99_us": "",
        "p99_9_us": "",
        "max_us": "",
    }
    if not intervals:
        return fields
    fields["avg_us"] = f"{midpoint_avg_from_intervals(intervals):.6f}"
    for percentile in PERCENTILES:
        key = f"p{int(percentile)}_us" if float(percentile).is_integer() else f"p{str(percentile).replace('.', '_')}_us"
        fields[key] = f"{percentile_from_intervals(intervals, percentile):.6f}"
    fields["max_us"] = f"{safe_int(histogram.get('max_ns', 0)) / 1000.0:.6f}"
    return fields


def blobfs_env_logical_op(name: str) -> str:
    if name in {
        "sequential_read",
        "sequential_skip",
        "random_read",
        "random_multiread",
        "random_prefetch",
    }:
        return "read"
    if name in {
        "writable_append",
        "writable_positioned_append",
        "writable_truncate",
        "writable_close",
        "writable_flush",
        "writable_sync",
        "writable_fsync",
        "writable_range_sync",
        "writable_allocate",
    }:
        return "write"
    return "metadata"


def iostat_by_bdev(path: Path) -> tuple[int, dict[str, dict[str, Any]]]:
    obj = read_json(path)
    return safe_int(obj.get("tick_rate", 0)), {bdev["name"]: bdev for bdev in obj.get("bdevs", [])}


def target_role(name: str, alias: str) -> str:
    if name.startswith("BlobfsTarget"):
        suffix = name.removeprefix("BlobfsTarget").removesuffix("n1")
        return f"target_nvme_{suffix}"
    return f"{alias}_target_bdev"


def iostat_delta_rows(
    before_path: Path,
    after_path: Path,
    repo_root: Path,
    iteration_id: str,
    phase: str,
    alias: str,
) -> list[dict[str, Any]]:
    before_tick_rate, before = iostat_by_bdev(before_path)
    after_tick_rate, after = iostat_by_bdev(after_path)
    tick_rate = after_tick_rate or before_tick_rate
    rows: list[dict[str, Any]] = []
    for name, after_bdev in sorted(after.items()):
        before_bdev = before.get(name, {})
        counters = {
            field: safe_int(after_bdev.get(field, 0)) - safe_int(before_bdev.get(field, 0))
            for field in IOSTAT_COUNTER_FIELDS
        }
        valid_delta = all(value >= 0 for value in counters.values())
        read_ops = counters["num_read_ops"]
        write_ops = counters["num_write_ops"]
        rows.append(
            {
                "iteration_id": iteration_id,
                "phase": phase,
                "node_alias": alias,
                "side": "target",
                "bdev": name,
                "role": target_role(name, alias),
                "delta_status": "PASS" if valid_delta else "WARN_COUNTER_RESET_OR_RESTART",
                **counters,
                "avg_read_latency_us": f"{ticks_to_us(counters['read_latency_ticks'], tick_rate) / read_ops:.6f}"
                if read_ops > 0 and valid_delta
                else "",
                "avg_write_latency_us": f"{ticks_to_us(counters['write_latency_ticks'], tick_rate) / write_ops:.6f}"
                if write_ops > 0 and valid_delta
                else "",
                "tick_rate": tick_rate,
                "source_before_path": rel(before_path, repo_root),
                "source_after_path": rel(after_path, repo_root),
            }
        )
    return rows


def parse_netdev_stats(path: Path) -> dict[str, int | str]:
    parsed = read_key_values(path)
    values: dict[str, int | str] = {
        "netdev": parsed.get("netdev", ""),
        "collector_semantics": parsed.get("collector_semantics", ""),
    }
    for field in NETDEV_COUNTER_FIELDS:
        values[field] = safe_int(parsed.get(field, "0"))
    return values


def flatten_nvmf_stats(obj: dict[str, Any]) -> dict[str, int]:
    totals: dict[str, int] = {}
    for poll_group in obj.get("poll_groups", []):
        for field in ("admin_qpairs", "io_qpairs", "completed_nvme_io", "pending_bdev_io"):
            totals[field] = totals.get(field, 0) + safe_int(poll_group.get(field, 0))
        for transport in poll_group.get("transports", []):
            for device in transport.get("devices", []):
                for field, value in device.items():
                    if isinstance(value, int):
                        totals[field] = totals.get(field, 0) + value
    return totals


def nvmf_delta_row(
    before_path: Path,
    after_path: Path,
    repo_root: Path,
    iteration_id: str,
    phase: str,
    alias: str,
) -> dict[str, Any]:
    before_obj = read_json(before_path)
    after_obj = read_json(after_path)
    tick_rate = safe_int(after_obj.get("tick_rate", before_obj.get("tick_rate", 0)))
    before = flatten_nvmf_stats(before_obj)
    after = flatten_nvmf_stats(after_obj)
    row: dict[str, Any] = {
        "iteration_id": iteration_id,
        "phase": phase,
        "target_alias": alias,
        "tick_rate": tick_rate,
        "source_before_path": rel(before_path, repo_root),
        "source_after_path": rel(after_path, repo_root),
    }
    for field in sorted(set(before) | set(after)):
        row[f"{field}_delta"] = safe_int(after.get(field, 0)) - safe_int(before.get(field, 0))
    requests = safe_int(row.get("requests_delta", 0))
    request_latency = safe_int(row.get("request_latency_delta", 0))
    row["delta_status"] = "PASS" if all(safe_int(v) >= 0 for k, v in row.items() if k.endswith("_delta")) else "WARN_COUNTER_RESET_OR_RESTART"
    row["avg_request_latency_us"] = f"{ticks_to_us(request_latency, tick_rate) / requests:.6f}" if requests > 0 and row["delta_status"] == "PASS" else ""
    return row


def add_check(rows: list[dict[str, Any]], iteration_id: str, name: str, status: str, expected: Any, observed: Any, note: str) -> None:
    rows.append(
        {
            "iteration_id": iteration_id,
            "check": name,
            "status": status,
            "expected": expected,
            "observed": observed,
            "note": note,
        }
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-id", required=True)
    parser.add_argument("--experiment-id", default=EXPERIMENT_ID)
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    iteration_dir = repo_root / "data" / "revision" / args.experiment_id / "iterations" / args.iteration_id
    client_dir = iteration_dir / "raw" / "client" / "blobfs_direct_formal"
    monitor_dir = client_dir / "replicated_bdev_monitor"
    target_root = iteration_dir / "raw" / "targets"
    metrics_dir = iteration_dir / "metrics"
    metrics_dir.mkdir(parents=True, exist_ok=True)

    run_manifest = read_key_values(iteration_dir / "run_manifest.meta")
    formal_meta = read_key_values(client_dir / "formal.meta")
    client_alias = run_manifest.get("client_alias", formal_meta.get("node_alias", "rev-node-a"))
    ycsb_export_path = client_dir / "blobfs_ycsb_export.txt"
    ycsb_summaries = parse_ycsb_export(ycsb_export_path)
    ycsb_by_phase = {row["phase"]: row for row in ycsb_summaries}
    total_kv_size = safe_int(run_manifest.get("rocksdb_total_kv_size", ""))
    key_size = safe_int(run_manifest.get("rocksdb_key_size", ""))
    value_size = safe_int(run_manifest.get("rocksdb_value_size", ""))

    source_manifest: list[dict[str, Any]] = []
    generated_files: list[str] = []

    def remember(output_path: Path, source_paths: list[Path], description: str) -> None:
        generated_files.append(rel(output_path, repo_root))
        for source_path in source_paths:
            source_manifest.append(
                {
                    "iteration_id": args.iteration_id,
                    "metrics_path": rel(output_path, repo_root),
                    "source_raw_path": rel(source_path, repo_root),
                    "description": description,
                }
            )

    rocksdb_rows: list[dict[str, Any]] = []
    for summary in ycsb_summaries:
        row = {
            **summary,
            "iteration_id": args.iteration_id,
            "filesystem": "blobfs",
            "profile": run_manifest.get("rocksdb_config_profile", "evaluation03_rocksdb_options_1k_kv"),
            "key_size": key_size,
            "value_size": value_size,
            "total_kv_size": total_kv_size,
            "threads": run_manifest.get("rocksdb_threads", ""),
            "sync": run_manifest.get("rocksdb_sync", ""),
            "use_fsync": run_manifest.get("rocksdb_use_fsync", ""),
            "blobfs_cache_size_mb": formal_meta.get("blobfs_cache_size_mb", run_manifest.get("blobfs_cache_size_mb", "")),
            "blobfs_load_cache_size_mb": run_manifest.get("blobfs_load_cache_size_mb", ""),
            "blobfs_run_cache_size_mb": run_manifest.get("blobfs_run_cache_size_mb", ""),
            "source_raw_path": rel(ycsb_export_path, repo_root),
        }
        rocksdb_rows.append(row)
    rocksdb_summary_path = metrics_dir / "rocksdb_summary.csv"
    write_csv(
        rocksdb_summary_path,
        rocksdb_rows,
        [
            "iteration_id",
            "filesystem",
            "profile",
            "workload",
            "phase",
            "logical_op",
            "ops",
            "duration_sec",
            "throughput_kops",
            "micros_per_op",
            "ops_sec",
            "avg_us",
            "stddev_us",
            "p50_us",
            "p90_us",
            "p99_us",
            "p99_9_us",
            "p99_99_us",
            "key_size",
            "value_size",
            "total_kv_size",
            "threads",
            "sync",
            "use_fsync",
            "blobfs_cache_size_mb",
            "blobfs_load_cache_size_mb",
            "blobfs_run_cache_size_mb",
            "source_raw_path",
        ],
    )
    remember(rocksdb_summary_path, [ycsb_export_path], "YCSB/RocksDB BlobFS summary")

    monitor_summary_rows: list[dict[str, Any]] = []
    monitor_latency_rows: list[dict[str, Any]] = []
    blobfs_env_latency_rows: list[dict[str, Any]] = []
    io_volume_rows: list[dict[str, Any]] = []
    latency_rows: list[dict[str, Any]] = []
    phase_summary_rows: list[dict[str, Any]] = []
    monitor_sources: list[Path] = []
    monitors_by_phase: dict[str, dict[str, Any]] = {}
    blobfs_env_monitor_present: dict[str, bool] = {}

    for phase, dominant_op, _, _, monitor_filename in PHASES:
        monitor_path = monitor_dir / monitor_filename
        monitor_sources.append(monitor_path)
        monitor = read_json(monitor_path)
        monitors_by_phase[phase] = monitor
        env_monitor = monitor.get("blobfs_env_monitor", {})
        env_operations = env_monitor.get("operations", []) if isinstance(env_monitor, dict) else []
        blobfs_env_monitor_present[phase] = bool(env_monitor.get("enabled")) and isinstance(env_operations, list)
        ycsb = ycsb_by_phase.get(phase, {})
        ycsb_ops = safe_int(ycsb.get("ops", ""))
        ycsb_logical_bytes = ycsb_ops * total_kv_size if total_kv_size else 0
        collector_window = f"blobfs_{phase}_exported_monitor"

        io_volume_rows.append(
            {
                "iteration_id": args.iteration_id,
                "workload": "ycsb",
                "phase": phase,
                "layer": "rocksdb",
                "component": "ycsb_logical_workload",
                "node_alias": client_alias,
                "op": dominant_op,
                "ops": ycsb_ops,
                "bytes": ycsb_logical_bytes,
                "key_size": key_size,
                "value_size": value_size,
                "total_kv_size": total_kv_size,
                "collector_window": collector_window,
                "network_counter_policy": "sysfs_netdev_annotation_only_not_rdma_traffic_evidence",
                "note": "YCSB logical KV bytes; not block-device traffic",
                "source_raw_path": rel(ycsb_export_path, repo_root),
            }
        )
        latency_rows.append(
            {
                "iteration_id": args.iteration_id,
                "workload": "ycsb",
                "phase": phase,
                "layer": "rocksdb",
                "component": "ycsb_e2e",
                "node_alias": client_alias,
                "op": dominant_op,
                "metric_source": "ycsb_histogram",
                "avg_us": ycsb.get("avg_us", ""),
                "p50_us": ycsb.get("p50_us", ""),
                "p95_us": ycsb.get("p95_us", ""),
                "p99_us": ycsb.get("p99_us", ""),
                "p99_9_us": ycsb.get("p99_9_us", ""),
                "io_count": ycsb_ops,
                "collector_window": collector_window,
                "note": "YCSB/RocksDB end-to-end latency above BlobFS; exact YCSB histogram",
                "source_raw_path": rel(ycsb_export_path, repo_root),
            }
        )

        for operation in env_operations:
            name = str(operation.get("op", ""))
            histogram = operation.get("histogram", {})
            fields = histogram_latency_fields(histogram)
            op_count = safe_int(operation.get("ops", fields.get("io_count", 0)))
            failed_ops = safe_int(operation.get("failed_ops", 0))
            bytes_ = safe_int(operation.get("bytes", 0))
            total_latency_ns = safe_int(operation.get("total_latency_ns", 0))
            if op_count > 0:
                fields["io_count"] = op_count
                fields["avg_us"] = f"{total_latency_ns / op_count / 1000.0:.6f}"
            logical_op = blobfs_env_logical_op(name)
            blobfs_env_latency_rows.append(
                {
                    "iteration_id": args.iteration_id,
                    "phase": phase,
                    "node_alias": client_alias,
                    "source": "blobfs_env_latency_monitor",
                    "name": name,
                    "op": logical_op,
                    "io_count": fields.get("io_count", 0),
                    "failed_ops": failed_ops,
                    "bytes": bytes_,
                    "total_latency_ns": total_latency_ns,
                    "avg_us": fields.get("avg_us", ""),
                    "p50_us": fields.get("p50_us", ""),
                    "p95_us": fields.get("p95_us", ""),
                    "p99_us": fields.get("p99_us", ""),
                    "p99_9_us": fields.get("p99_9_us", ""),
                    "max_us": fields.get("max_us", ""),
                    "source_raw_path": rel(monitor_path, repo_root),
                }
            )
            latency_rows.append(
                {
                    "iteration_id": args.iteration_id,
                    "workload": "ycsb",
                    "phase": phase,
                    "layer": "blobfs_env",
                    "component": name,
                    "node_alias": client_alias,
                    "role": "filesystem_blobfs_env",
                    "bdev": "BlobFS",
                    "op": logical_op,
                    "metric_source": "blobfs_env_latency_monitor_exact_avg_histogram_percentiles",
                    **fields,
                    "collector_window": collector_window,
                    "note": "Env-level BlobFS call latency; includes BlobFS service and any lower bdev wait inside the call, so filesystem overhead should be estimated as residual over replicated_bdev service",
                    "source_raw_path": rel(monitor_path, repo_root),
                }
            )

        phase_parent_bytes: dict[str, int] = {}
        phase_replicated_bytes: dict[str, int] = {}
        phase_parent_ops: dict[str, int] = {}
        for operation in monitor.get("operations", []):
            op = str(operation.get("op", ""))
            parent_ops = safe_int(operation.get("parent_ops", 0))
            parent_failed_ops = safe_int(operation.get("parent_failed_ops", 0))
            user_bytes = safe_int(operation.get("user_bytes", 0))
            replicated_bytes = safe_int(operation.get("replicated_bytes", 0))
            phase_parent_ops[op] = parent_ops
            phase_parent_bytes[op] = user_bytes
            phase_replicated_bytes[op] = replicated_bytes
            for field, value in (
                ("parent_ops", parent_ops),
                ("parent_failed_ops", parent_failed_ops),
                ("user_bytes", user_bytes),
                ("replicated_bytes", replicated_bytes),
            ):
                monitor_summary_rows.append(
                    {
                        "iteration_id": args.iteration_id,
                        "phase": phase,
                        "scope": "operation",
                        "op": op,
                        "replica_index": "all",
                        "field": field,
                        "value": value,
                        "source_raw_path": rel(monitor_path, repo_root),
                    }
                )
            io_volume_rows.append(
                {
                    "iteration_id": args.iteration_id,
                    "workload": "ycsb",
                    "phase": phase,
                    "layer": "replicated_bdev",
                    "component": "attribution_monitor",
                    "node_alias": client_alias,
                    "role": "replicated_parent",
                    "bdev": "ReplicatedBdev0",
                    "op": op,
                    "ops": parent_ops,
                    "user_bytes": user_bytes,
                    "replicated_bytes": replicated_bytes,
                    "replication_factor": ratio_string(replicated_bytes, user_bytes),
                    "collector_window": collector_window,
                    "network_counter_policy": "sysfs_netdev_annotation_only_not_rdma_traffic_evidence",
                    "note": "operation-specific BlobFS/replicated-bdev bytes; unmap/write_zeroes are range commands, not data payload",
                    "source_raw_path": rel(monitor_path, repo_root),
                }
            )
            for component in MONITOR_COMPONENTS:
                histogram = operation.get(component, {})
                fields = histogram_latency_fields(histogram)
                monitor_latency_rows.append(
                    {
                        "iteration_id": args.iteration_id,
                        "phase": phase,
                        "node_alias": client_alias,
                        "side": "client",
                        "source": "replicated_bdev_monitor",
                        "name": op,
                        "role": "replicated_parent",
                        "component": component,
                        **fields,
                        "source_raw_path": rel(monitor_path, repo_root),
                    }
                )
                latency_rows.append(
                    {
                        "iteration_id": args.iteration_id,
                        "workload": "ycsb",
                        "phase": phase,
                        "layer": "replicated_bdev",
                        "component": component,
                        "node_alias": client_alias,
                        "role": "replicated_parent",
                        "bdev": "ReplicatedBdev0",
                        "op": op,
                        "metric_source": "replicated_bdev_attribution_monitor_histogram_midpoint_estimate",
                        **fields,
                        "collector_window": collector_window,
                        "note": "low-overhead histogram; avg_us is bucket-midpoint estimate and is conditional on block I/Os that reached replicated_bdev",
                        "source_raw_path": rel(monitor_path, repo_root),
                    }
                )

        for replica in monitor.get("replica_operations", []):
            op = str(replica.get("op", ""))
            replica_index = safe_int(replica.get("replica_index", 0))
            for field in (
                "child_ops",
                "child_bytes",
                "child_submit_failures",
                "child_completion_failures",
                "read_selected_count",
                "read_retry_count",
            ):
                monitor_summary_rows.append(
                    {
                        "iteration_id": args.iteration_id,
                        "phase": phase,
                        "scope": "replica",
                        "op": op,
                        "replica_index": replica_index,
                        "field": field,
                        "value": safe_int(replica.get(field, 0)),
                        "source_raw_path": rel(monitor_path, repo_root),
                    }
                )

        parent_read_bytes = phase_parent_bytes.get("read", 0)
        parent_write_bytes = phase_parent_bytes.get("write", 0)
        parent_range_bytes = phase_parent_bytes.get("write_zeroes", 0) + phase_parent_bytes.get("unmap", 0)
        replica_write_bytes = phase_replicated_bytes.get("write", 0)
        replica_range_bytes = phase_replicated_bytes.get("write_zeroes", 0) + phase_replicated_bytes.get("unmap", 0)
        phase_summary_rows.append(
            {
                "iteration_id": args.iteration_id,
                "phase": phase,
                "dominant_logical_op": dominant_op,
                "ycsb_ops": ycsb_ops,
                "ycsb_logical_bytes": ycsb_logical_bytes,
                "parent_read_ops": phase_parent_ops.get("read", 0),
                "parent_read_bytes": parent_read_bytes,
                "parent_write_ops": phase_parent_ops.get("write", 0),
                "parent_write_bytes": parent_write_bytes,
                "parent_range_ops": phase_parent_ops.get("write_zeroes", 0) + phase_parent_ops.get("unmap", 0),
                "parent_range_bytes": parent_range_bytes,
                "replica_write_bytes": replica_write_bytes,
                "replica_range_bytes": replica_range_bytes,
                "write_replication_factor": ratio_string(replica_write_bytes, parent_write_bytes),
                "range_replication_factor": ratio_string(replica_range_bytes, parent_range_bytes),
                "parent_total_bytes": parent_read_bytes + parent_write_bytes + parent_range_bytes,
                "replica_total_bytes": parent_read_bytes + replica_write_bytes + replica_range_bytes,
                "collector_window": collector_window,
                "note": "read bytes are selected from one replica; write/range commands are replicated to all three replicas",
                "source_raw_path": rel(monitor_path, repo_root),
            }
        )

    monitor_summary_path = metrics_dir / "replicated_bdev_monitor_summary.csv"
    write_csv(
        monitor_summary_path,
        monitor_summary_rows,
        ["iteration_id", "phase", "scope", "op", "replica_index", "field", "value", "source_raw_path"],
    )
    remember(monitor_summary_path, monitor_sources, "replicated bdev monitor counters by BlobFS formal phase")

    monitor_latency_path = metrics_dir / "replicated_bdev_latency_breakdown.csv"
    write_csv(
        monitor_latency_path,
        monitor_latency_rows,
        [
            "iteration_id",
            "phase",
            "node_alias",
            "side",
            "source",
            "name",
            "role",
            "component",
            "io_count",
            "avg_us",
            "p50_us",
            "p95_us",
            "p99_us",
            "p99_9_us",
            "max_us",
            "source_raw_path",
        ],
    )
    remember(monitor_latency_path, monitor_sources, "replicated bdev latency histograms by BlobFS formal phase")

    blobfs_env_latency_path = metrics_dir / "blobfs_env_latency_breakdown.csv"
    write_csv(
        blobfs_env_latency_path,
        blobfs_env_latency_rows,
        [
            "iteration_id",
            "phase",
            "node_alias",
            "source",
            "name",
            "op",
            "io_count",
            "failed_ops",
            "bytes",
            "total_latency_ns",
            "avg_us",
            "p50_us",
            "p95_us",
            "p99_us",
            "p99_9_us",
            "max_us",
            "source_raw_path",
        ],
    )
    remember(blobfs_env_latency_path, monitor_sources, "BlobFS Env-level latency histograms by formal phase")

    phase_summary_path = metrics_dir / "blobfs_phase_io_summary.csv"
    write_csv(
        phase_summary_path,
        phase_summary_rows,
        [
            "iteration_id",
            "phase",
            "dominant_logical_op",
            "ycsb_ops",
            "ycsb_logical_bytes",
            "parent_read_ops",
            "parent_read_bytes",
            "parent_write_ops",
            "parent_write_bytes",
            "parent_range_ops",
            "parent_range_bytes",
            "replica_write_bytes",
            "replica_range_bytes",
            "write_replication_factor",
            "range_replication_factor",
            "parent_total_bytes",
            "replica_total_bytes",
            "collector_window",
            "note",
            "source_raw_path",
        ],
    )
    remember(phase_summary_path, monitor_sources + [ycsb_export_path], "BlobFS phase-level I/O relationship summary")

    target_iostat_rows: list[dict[str, Any]] = []
    target_nvmf_rows: list[dict[str, Any]] = []
    network_rows: list[dict[str, Any]] = []
    collector_rows: list[dict[str, Any]] = []
    target_sources: list[Path] = []
    for target_dir in sorted(target_root.glob("*_nvmf")):
        alias = target_dir.name.removesuffix("_nvmf")
        collector_root = target_dir / "blobfs_formal_collectors"
        for phase, _, before_window, after_window, _ in PHASES:
            before_dir = collector_root / before_window
            after_dir = collector_root / after_window
            before_iostat = before_dir / "target_bdev_iostat.json"
            after_iostat = after_dir / "target_bdev_iostat.json"
            before_nvmf = before_dir / "nvmf_stats.json"
            after_nvmf = after_dir / "nvmf_stats.json"
            before_netdev = before_dir / "target_netdev_stats.log"
            after_netdev = after_dir / "target_netdev_stats.log"
            target_sources.extend([before_iostat, after_iostat, before_nvmf, after_nvmf, before_netdev, after_netdev])
            required_paths = [before_iostat, after_iostat, before_nvmf, after_nvmf, before_netdev, after_netdev]
            for source_path in required_paths:
                collector_rows.append(
                    {
                        "iteration_id": args.iteration_id,
                        "phase": phase,
                        "target_alias": alias,
                        "collector": source_path.name,
                        "status": "PASS" if source_path.exists() else "FAIL",
                        "required": "yes",
                        "note": rel(source_path, repo_root),
                    }
                )
            if before_iostat.exists() and after_iostat.exists():
                target_iostat_rows.extend(iostat_delta_rows(before_iostat, after_iostat, repo_root, args.iteration_id, phase, alias))
            if before_nvmf.exists() and after_nvmf.exists():
                target_nvmf_rows.append(nvmf_delta_row(before_nvmf, after_nvmf, repo_root, args.iteration_id, phase, alias))
            if before_netdev.exists() and after_netdev.exists():
                before = parse_netdev_stats(before_netdev)
                after = parse_netdev_stats(after_netdev)
                row: dict[str, Any] = {
                    "iteration_id": args.iteration_id,
                    "phase": phase,
                    "node_alias": alias,
                    "side": "target",
                    "netdev": after.get("netdev") or before.get("netdev"),
                    "collector_semantics": after.get("collector_semantics") or before.get("collector_semantics"),
                    "source_before_path": rel(before_netdev, repo_root),
                    "source_after_path": rel(after_netdev, repo_root),
                }
                for field in NETDEV_COUNTER_FIELDS:
                    row[f"{field}_delta"] = safe_int(after.get(field, 0)) - safe_int(before.get(field, 0))
                network_rows.append(row)

    target_iostat_path = metrics_dir / "target_bdev_iostat_by_phase.csv"
    write_csv(
        target_iostat_path,
        target_iostat_rows,
        [
            "iteration_id",
            "phase",
            "node_alias",
            "side",
            "bdev",
            "role",
            "delta_status",
            *IOSTAT_COUNTER_FIELDS,
            "avg_read_latency_us",
            "avg_write_latency_us",
            "tick_rate",
            "source_before_path",
            "source_after_path",
        ],
    )
    remember(target_iostat_path, target_sources, "target SPDK bdev iostat deltas by BlobFS phase")

    nvmf_fields = sorted({field for row in target_nvmf_rows for field in row.keys()})
    preferred_nvmf_fields = [
        "iteration_id",
        "phase",
        "target_alias",
        "delta_status",
        "completed_nvme_io_delta",
        "requests_delta",
        "completions_delta",
        "request_latency_delta",
        "avg_request_latency_us",
        "total_send_wrs_delta",
        "total_recv_wrs_delta",
        "tick_rate",
        "source_before_path",
        "source_after_path",
    ]
    nvmf_fields = preferred_nvmf_fields + [field for field in nvmf_fields if field not in preferred_nvmf_fields]
    target_nvmf_path = metrics_dir / "target_nvmf_stats_by_phase.csv"
    write_csv(target_nvmf_path, target_nvmf_rows, nvmf_fields)
    remember(target_nvmf_path, target_sources, "target NVMf stats deltas by BlobFS phase")

    network_path = metrics_dir / "network_bytes_by_phase.csv"
    write_csv(
        network_path,
        network_rows,
        [
            "iteration_id",
            "phase",
            "node_alias",
            "side",
            "netdev",
            "collector_semantics",
            *[f"{field}_delta" for field in NETDEV_COUNTER_FIELDS],
            "source_before_path",
            "source_after_path",
        ],
    )
    remember(network_path, target_sources, "target sysfs netdev deltas; annotated as not reliable for RDMA traffic")

    collector_path = metrics_dir / "collector_validation.csv"
    write_csv(collector_path, collector_rows, ["iteration_id", "phase", "target_alias", "collector", "status", "required", "note"])
    remember(collector_path, target_sources, "BlobFS formal collector file presence")

    io_volume_path = metrics_dir / "baseline_io_volume_attribution_by_workload.csv"
    write_csv(
        io_volume_path,
        io_volume_rows,
        [
            "iteration_id",
            "workload",
            "phase",
            "layer",
            "component",
            "node_alias",
            "role",
            "bdev",
            "op",
            "ops",
            "bytes",
            "user_bytes",
            "replicated_bytes",
            "key_size",
            "value_size",
            "total_kv_size",
            "replication_factor",
            "collector_window",
            "network_counter_policy",
            "note",
            "source_raw_path",
        ],
    )
    remember(io_volume_path, monitor_sources + [ycsb_export_path], "BlobFS formal I/O volume attribution")

    latency_path = metrics_dir / "baseline_latency_attribution_by_workload.csv"
    write_csv(
        latency_path,
        latency_rows,
        [
            "iteration_id",
            "workload",
            "phase",
            "layer",
            "component",
            "node_alias",
            "role",
            "bdev",
            "op",
            "metric_source",
            "avg_us",
            "p50_us",
            "p95_us",
            "p99_us",
            "p99_9_us",
            "max_us",
            "io_count",
            "collector_window",
            "note",
            "source_raw_path",
        ],
    )
    remember(latency_path, monitor_sources + [ycsb_export_path], "BlobFS formal latency attribution")

    consistency_rows: list[dict[str, Any]] = []
    expected_ops = safe_int(run_manifest.get("rocksdb_num", ""))
    for workload, phase in (("ycsb_load", "load"), ("ycsb_run", "run")):
        observed_ops = safe_int(next((row.get("ops") for row in ycsb_summaries if row["workload"] == workload), 0))
        add_check(
            consistency_rows,
            args.iteration_id,
            f"{workload}_operation_count",
            "PASS" if expected_ops and observed_ops == expected_ops else "FAIL",
            expected_ops,
            observed_ops,
            "YCSB exported phase operation count",
        )
    for phase, _, _, _, _ in PHASES:
        monitor = monitors_by_phase[phase]
        add_check(
            consistency_rows,
            args.iteration_id,
            f"{phase}_blobfs_env_monitor_present",
            "PASS" if blobfs_env_monitor_present.get(phase, False) else "WARN",
            "blobfs_env_monitor.enabled=true",
            monitor.get("blobfs_env_monitor", {}).get("enabled", "missing")
            if isinstance(monitor.get("blobfs_env_monitor", {}), dict)
            else "missing",
            "BlobFS formal attribution should include Env-level latency; WARN allows old iterations to normalize but new formal data must pass",
        )
        env_monitor = monitor.get("blobfs_env_monitor", {})
        env_ops = env_monitor.get("operations", []) if isinstance(env_monitor, dict) else []
        expected_metadata_probe_failures = {
            "env_file_exists": "negative existence probes are part of normal RocksDB metadata flow",
        }
        env_fatal_failed_ops = sum(
            safe_int(op.get("failed_ops", 0))
            for op in env_ops
            if op.get("op") not in expected_metadata_probe_failures
        )
        env_expected_probe_failed_ops = sum(
            safe_int(op.get("failed_ops", 0))
            for op in env_ops
            if op.get("op") in expected_metadata_probe_failures
        )
        add_check(
            consistency_rows,
            args.iteration_id,
            f"{phase}_blobfs_env_failures_zero",
            "PASS" if env_fatal_failed_ops == 0 else "FAIL",
            "fatal_failed_ops=0",
            f"fatal_failed_ops={env_fatal_failed_ops}; expected_metadata_probe_failed_ops={env_expected_probe_failed_ops}",
            "BlobFS Env wrapper records status failures; env_file_exists NotFound probes are tracked but not treated as fatal I/O failures",
        )
        if phase == "load":
            sync_ops = sum(
                safe_int(op.get("ops", 0))
                for op in env_ops
                if op.get("op") in {"writable_sync", "writable_fsync"}
            )
            add_check(
                consistency_rows,
                args.iteration_id,
                "load_blobfs_env_sync_calls_present",
                "PASS" if sync_ops > 0 else "WARN",
                ">0 writable_sync or writable_fsync calls",
                sync_ops,
                "rocksdb_sync=true should normally reach BlobFS Sync/Fsync during write load; WARN requires semantic audit before using data",
            )
        for op in ("write", "write_zeroes", "unmap"):
            operation = monitor_operation(monitor, op)
            user_bytes = safe_int(operation.get("user_bytes", 0))
            replicated_bytes = safe_int(operation.get("replicated_bytes", 0))
            if user_bytes == 0:
                continue
            add_check(
                consistency_rows,
                args.iteration_id,
                f"{phase}_{op}_replication_factor",
                "PASS" if replicated_bytes == user_bytes * 3 else "FAIL",
                user_bytes * 3,
                replicated_bytes,
                "three-replica replicated_bdev fanout in monitor counters",
            )
        for op in ("read", "write", "write_zeroes", "unmap", "flush"):
            operation = monitor_operation(monitor, op)
            add_check(
                consistency_rows,
                args.iteration_id,
                f"{phase}_{op}_parent_failures_zero",
                "PASS" if safe_int(operation.get("parent_failed_ops", 0)) == 0 else "FAIL",
                0,
                safe_int(operation.get("parent_failed_ops", 0)),
                "replicated_bdev parent operation failures",
            )

    validation_path = monitor_dir / "monitor_validation.tsv"
    validation_rows = []
    if validation_path.exists():
        with validation_path.open("r", encoding="utf-8") as handle:
            reader = csv.DictReader(handle, delimiter="\t")
            validation_rows = list(reader)
        bad_rows = [row for row in validation_rows if row.get("status") != "PASS"]
        add_check(
            consistency_rows,
            args.iteration_id,
            "monitor_validation_tsv_all_pass",
            "PASS" if not bad_rows else "FAIL",
            "all PASS",
            f"{len(bad_rows)} non-PASS rows",
            "passthrough validation generated during BlobFS formal run",
        )
    load_control = read_key_values(client_dir / "formal_load_process_control.log")
    run_control = read_key_values(client_dir / "formal_run_process_control.log")
    for phase, control in (("load", load_control), ("run", run_control)):
        accepted_key = f"accepted_after_completed_{phase}"
        add_check(
            consistency_rows,
            args.iteration_id,
            f"{phase}_post_export_teardown_accepted",
            "WARN" if control.get("natural_exit") == "no" and control.get(accepted_key) == "yes" else "PASS",
            "natural_exit=yes or accepted_after_completed=yes",
            f"natural_exit={control.get('natural_exit')}, {accepted_key}={control.get(accepted_key)}, reason={control.get('reason')}",
            "post-export teardown timeout is accepted for this run but should not be interpreted as data-path failure",
        )
    add_check(
        consistency_rows,
        args.iteration_id,
        "target_collector_file_presence",
        "PASS" if all(row["status"] == "PASS" for row in collector_rows) else "FAIL",
        "all required target collector files",
        f"{sum(1 for row in collector_rows if row['status'] == 'PASS')}/{len(collector_rows)} present",
        "target collector snapshots are supporting evidence; client monitor is the authoritative phase source",
    )

    consistency_path = metrics_dir / "consistency_checks.csv"
    write_csv(consistency_path, consistency_rows, ["iteration_id", "check", "status", "expected", "observed", "note"])
    remember(consistency_path, [validation_path, client_dir / "formal_load_process_control.log", client_dir / "formal_run_process_control.log"], "BlobFS formal consistency checks")

    source_manifest_path = metrics_dir / "source_manifest.csv"
    write_csv(source_manifest_path, source_manifest, ["iteration_id", "metrics_path", "source_raw_path", "description"])
    generated_files.append(rel(source_manifest_path, repo_root))

    print("NORMALIZE_BLOBFS_ROCKSDB_BREAKDOWN_PASS")
    for output in generated_files:
        print(f"WROTE {output}")


if __name__ == "__main__":
    main()

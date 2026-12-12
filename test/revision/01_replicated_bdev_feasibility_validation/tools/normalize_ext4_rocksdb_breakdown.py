#!/usr/bin/env python3

from __future__ import annotations

import argparse
import base64
import csv
import json
import re
import struct
from pathlib import Path
from typing import Any, Optional


EXPERIMENT_ID = "01_replicated_bdev_feasibility_validation"
PERCENTILES = (50.0, 95.0, 99.0, 99.9)
NBD_STAT_FIELDS = (
    "read_ios",
    "read_merges",
    "read_sectors",
    "read_ms",
    "write_ios",
    "write_merges",
    "write_sectors",
    "write_ms",
    "in_flight",
    "io_ms",
    "weighted_io_ms",
    "discard_ios",
    "discard_merges",
    "discard_sectors",
    "discard_ms",
)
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


def write_csv(path: Path, rows: list[dict[str, Any]], fields: list[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        writer.writerows(rows)


def read_json(path: Path) -> Any:
    with path.open("r", encoding="utf-8") as handle:
        return json.load(handle)


def parse_rocksdb_stdout(path: Path, workload: str) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    summary_re = re.compile(
        rf"^{workload}\s+:\s+([0-9.]+)\s+micros/op\s+([0-9.]+)\s+ops/sec;\s+"
        r"([0-9.]+)\s+MB/s(?:\s+\((\d+)\s+of\s+(\d+)\s+found\))?"
    )
    count_re = re.compile(r"^Count:\s+([0-9]+)\s+Average:\s+([0-9.]+)\s+StdDev:\s+([0-9.]+)")
    percentile_re = re.compile(r"(P[0-9.]+):\s+([0-9.]+)")
    stat_re = re.compile(r"^(rocksdb\.[^ ]+)\s+COUNT\s+:\s+(-?[0-9]+)")

    summary: dict[str, Any] = {
        "workload": workload,
        "ops": "",
        "avg_us": "",
        "stddev_us": "",
        "micros_per_op": "",
        "ops_sec": "",
        "mb_sec": "",
        "found": "",
        "expected_found": "",
        "source_raw_path": str(path),
    }
    stats_rows: list[dict[str, Any]] = []

    for raw_line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw_line.strip()
        summary_match = summary_re.match(line)
        if summary_match:
            summary["micros_per_op"] = summary_match.group(1)
            summary["ops_sec"] = summary_match.group(2)
            summary["mb_sec"] = summary_match.group(3)
            if summary_match.group(4):
                summary["found"] = summary_match.group(4)
                summary["expected_found"] = summary_match.group(5)
            continue
        count_match = count_re.match(line)
        if count_match:
            summary["ops"] = count_match.group(1)
            summary["avg_us"] = count_match.group(2)
            summary["stddev_us"] = count_match.group(3)
            continue
        if line.startswith("Percentiles:"):
            for label, value in percentile_re.findall(line):
                normalized = label.lower().replace(".", "_")
                summary[f"{normalized}_us"] = value
            continue
        stat_match = stat_re.match(line)
        if stat_match:
            stats_rows.append(
                {
                    "workload": workload,
                    "counter": stat_match.group(1),
                    "value": stat_match.group(2),
                    "unit": "count",
                    "source_raw_path": str(path),
                }
            )

    return summary, stats_rows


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
            "mb_sec": "",
            "found": "",
            "expected_found": "",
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
            "mb_sec": "",
            "found": "",
            "expected_found": "",
            "source_raw_path": str(path),
        },
    }
    current: Optional[str] = None
    for raw_line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw_line.strip()
        if line.startswith("# Load duration"):
            current = "ycsb_load"
            continue
        if line.startswith("# Run duration"):
            current = "ycsb_run"
            continue
        if line.startswith("# Loading records:"):
            summaries["ycsb_load"]["ops"] = line.split(":", 1)[1].strip()
            continue
        if line.startswith("# Run operations:"):
            summaries["ycsb_run"]["ops"] = line.split(":", 1)[1].strip()
            continue
        if line.startswith("# Load throughput (KOPS):"):
            value = line.split(":", 1)[1].strip()
            try:
                summaries["ycsb_load"]["ops_sec"] = f"{float(value) * 1000.0:.6f}"
            except ValueError:
                summaries["ycsb_load"]["ops_sec"] = ""
            continue
        if line.startswith("# Run throughput (KOPS):"):
            value = line.split(":", 1)[1].strip()
            try:
                summaries["ycsb_run"]["ops_sec"] = f"{float(value) * 1000.0:.6f}"
            except ValueError:
                summaries["ycsb_run"]["ops_sec"] = ""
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


def parse_nbd_stat(path: Path) -> dict[str, int]:
    values = [int(value) for value in path.read_text(encoding="utf-8").split()]
    return {
        field: values[index] if index < len(values) else 0
        for index, field in enumerate(NBD_STAT_FIELDS)
    }


def delta_dict(before: dict[str, int], after: dict[str, int], fields: tuple[str, ...]) -> dict[str, int]:
    return {field: int(after.get(field, 0)) - int(before.get(field, 0)) for field in fields}


def iostat_by_bdev(path: Path) -> tuple[int, dict[str, dict[str, Any]]]:
    obj = read_json(path)
    return int(obj.get("tick_rate", 0)), {bdev["name"]: bdev for bdev in obj.get("bdevs", [])}


def ticks_to_us(ticks: int, tick_rate: int) -> float:
    if tick_rate <= 0:
        return 0.0
    return ticks * 1_000_000.0 / tick_rate


def bdev_role(name: str, side: str) -> tuple[str, str]:
    if name == "ReplicatedBdev0":
        return "client", "replicated_parent"
    if name.startswith("Ext4RepNvmf"):
        suffix = name.removeprefix("Ext4RepNvmf").removesuffix("n1")
        return "client", f"replica_child_{suffix}"
    if name.startswith("Ext4NvmeTarget"):
        suffix = name.removeprefix("Ext4NvmeTarget").removesuffix("n1")
        return side, f"target_nvme_{suffix}"
    return side, "unknown"


def normalize_iostat_pair(
    before_path: Path,
    after_path: Path,
    repo_root: Path,
    iteration_id: str,
    node_alias: str,
    side: str,
    collector_scope: str,
) -> list[dict[str, Any]]:
    before_tick_rate, before = iostat_by_bdev(before_path)
    after_tick_rate, after = iostat_by_bdev(after_path)
    tick_rate = after_tick_rate or before_tick_rate
    rows = []
    for name, after_bdev in sorted(after.items()):
        before_bdev = before.get(name, {})
        counters = {
            field: int(after_bdev.get(field, 0)) - int(before_bdev.get(field, 0))
            for field in IOSTAT_COUNTER_FIELDS
        }
        normalized_side, role = bdev_role(name, side)
        read_ops = counters["num_read_ops"]
        write_ops = counters["num_write_ops"]
        rows.append(
            {
                "iteration_id": iteration_id,
                "node_alias": node_alias,
                "side": normalized_side,
                "collector_scope": collector_scope,
                "bdev": name,
                "role": role,
                **counters,
                "avg_read_latency_us": f"{ticks_to_us(counters['read_latency_ticks'], tick_rate) / read_ops:.6f}"
                if read_ops
                else "",
                "avg_write_latency_us": f"{ticks_to_us(counters['write_latency_ticks'], tick_rate) / write_ops:.6f}"
                if write_ops
                else "",
                "max_read_latency_us": f"{ticks_to_us(int(after_bdev.get('max_read_latency_ticks', 0)), tick_rate):.6f}",
                "max_write_latency_us": f"{ticks_to_us(int(after_bdev.get('max_write_latency_ticks', 0)), tick_rate):.6f}",
                "tick_rate": tick_rate,
                "source_before_path": rel(before_path, repo_root),
                "source_after_path": rel(after_path, repo_root),
            }
        )
    return rows


def spdk_histogram_buckets(path: Path) -> list[tuple[float, int]]:
    obj = read_json(path)
    histogram = base64.b64decode(obj["histogram"])
    bucket_shift = int(obj["bucket_shift"])
    tsc_rate = float(obj["tsc_rate"])
    buckets: list[tuple[float, int]] = []
    bucket = 0
    for i in range(0, 64 - bucket_shift):
        for j in range(0, 1 << bucket_shift):
            index = (((i << bucket_shift) + j) * 8)
            if index + 8 > len(histogram):
                continue
            count = struct.unpack_from("<Q", histogram, index)[0]
            if i > 0:
                bucket = (1 << (i + bucket_shift - 1)) + ((j + 1) << (i - 1))
            else:
                bucket = j + 1
            if count > 0:
                buckets.append((max(bucket * 1_000_000.0 / tsc_rate, 1e-9), int(count)))
    return buckets


def monitor_histogram_buckets(histogram: dict[str, Any]) -> list[tuple[float, int]]:
    buckets: list[tuple[float, int]] = []
    bounds = histogram.get("bucket_upper_bounds_ns", [])
    counts = histogram.get("counts", [])
    max_ns = int(histogram.get("max_ns", 0))
    for index, count in enumerate(counts):
        if int(count) <= 0:
            continue
        upper_ns = int(bounds[index]) if index < len(bounds) else max_ns
        if upper_ns >= 2**63:
            upper_ns = max_ns
        buckets.append((max(upper_ns / 1000.0, 1e-9), int(count)))
    return buckets


def percentile_from_buckets(buckets: list[tuple[float, int]], percentile: float) -> float:
    total = sum(count for _, count in buckets)
    if total <= 0:
        return 0.0
    threshold = total * percentile / 100.0
    so_far = 0
    for upper_us, count in buckets:
        so_far += count
        if so_far >= threshold:
            return upper_us
    return buckets[-1][0]


def histogram_summary_row(
    iteration_id: str,
    node_alias: str,
    side: str,
    source: str,
    name: str,
    role: str,
    component: str,
    buckets: list[tuple[float, int]],
    source_raw_path: str,
    max_us: Optional[float] = None,
) -> dict[str, Any]:
    row: dict[str, Any] = {
        "iteration_id": iteration_id,
        "node_alias": node_alias,
        "side": side,
        "source": source,
        "name": name,
        "role": role,
        "component": component,
        "io_count": sum(count for _, count in buckets),
        "max_us": f"{(max_us if max_us is not None else (buckets[-1][0] if buckets else 0.0)):.6f}",
        "source_raw_path": source_raw_path,
    }
    for percentile in PERCENTILES:
        row[f"p{str(percentile).replace('.', '_')}_us"] = f"{percentile_from_buckets(buckets, percentile):.6f}"
    return row


def parse_netdev_stats(path: Path) -> dict[str, int | str]:
    parsed = read_key_values(path)
    values: dict[str, int | str] = {"netdev": parsed.get("netdev", "")}
    for field in NETDEV_COUNTER_FIELDS:
        value = parsed.get(field, "0")
        values[field] = int(value) if value.isdigit() else 0
    return values


def flatten_nvmf_stats(obj: dict[str, Any]) -> dict[str, int]:
    totals: dict[str, int] = {}
    poll_groups = obj.get("poll_groups", [])
    for poll_group in poll_groups:
        for field in ("admin_qpairs", "io_qpairs", "completed_nvme_io", "pending_bdev_io"):
            totals[field] = totals.get(field, 0) + int(poll_group.get(field, 0))
        for transport in poll_group.get("transports", []):
            for device in transport.get("devices", []):
                for field, value in device.items():
                    if isinstance(value, int):
                        totals[field] = totals.get(field, 0) + value
    return totals


def existing_workload_windows(perf_dir: Path) -> list[tuple[str, Path]]:
    workload_root = perf_dir / "workloads"
    if not workload_root.exists():
        return []
    windows = [
        (path.name, path)
        for path in sorted(workload_root.iterdir())
        if path.is_dir()
    ]
    preferred = {"ycsb": 0, "fillrandom": 1, "readrandom": 2}
    return sorted(windows, key=lambda item: (preferred.get(item[0], 100), item[0]))


def bdev_row(rows: list[dict[str, Any]], role: str) -> Optional[dict[str, Any]]:
    for row in rows:
        if row.get("role") == role:
            return row
    return None


def sum_bdev_rows(rows: list[dict[str, Any]], role_prefix: str, field: str) -> int:
    return sum(
        int(row.get(field, 0))
        for row in rows
        if str(row.get("role", "")).startswith(role_prefix)
    )


def monitor_operation(monitor: dict[str, Any], op: str) -> dict[str, Any]:
    for operation in monitor.get("operations", []):
        if operation.get("op") == op:
            return operation
    return {}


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


def ratio_string(numerator: int, denominator: int) -> str:
    return f"{numerator / denominator:.6f}" if denominator else ""


def avg_latency_us_from_ms(total_ms: int, op_count: int) -> str:
    return f"{total_ms * 1000.0 / op_count:.6f}" if op_count else ""


def histogram_latency_fields(
    buckets: list[tuple[float, int]],
    max_us: Optional[float] = None,
) -> dict[str, Any]:
    fields: dict[str, Any] = {
        "io_count": sum(count for _, count in buckets),
        "p50_us": "",
        "p95_us": "",
        "p99_us": "",
        "p99_9_us": "",
        "max_us": "",
    }
    if not buckets:
        return fields
    fields["p50_us"] = f"{percentile_from_buckets(buckets, 50.0):.6f}"
    fields["p95_us"] = f"{percentile_from_buckets(buckets, 95.0):.6f}"
    fields["p99_us"] = f"{percentile_from_buckets(buckets, 99.0):.6f}"
    fields["p99_9_us"] = f"{percentile_from_buckets(buckets, 99.9):.6f}"
    fields["max_us"] = f"{(max_us if max_us is not None else buckets[-1][0]):.6f}"
    return fields


def monitor_latency_fields(operation: dict[str, Any], component: str) -> dict[str, Any]:
    histogram = operation.get(component, {})
    buckets = monitor_histogram_buckets(histogram)
    max_us = safe_int(histogram.get("max_ns", 0)) / 1000.0
    return histogram_latency_fields(buckets, max_us)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--iteration-id", required=True)
    parser.add_argument("--experiment-id", default=EXPERIMENT_ID)
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    iteration_dir = repo_root / "data" / "revision" / args.experiment_id / "iterations" / args.iteration_id
    client_dir = iteration_dir / "raw" / "client" / "ext4_smoke"
    perf_dir = client_dir / "performance_breakdown"
    target_root = iteration_dir / "raw" / "targets"
    metrics_dir = iteration_dir / "metrics"
    metrics_dir.mkdir(parents=True, exist_ok=True)

    run_manifest = read_key_values(iteration_dir / "run_manifest.meta")
    ext4_meta = read_key_values(client_dir / "ext4_smoke.meta")
    client_alias = run_manifest.get("client_alias", ext4_meta.get("node_alias", "rev-node-a"))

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

    rocksdb_summaries: list[dict[str, Any]] = []
    rocksdb_stats: list[dict[str, Any]] = []
    ycsb_export_path = client_dir / "ext4_ycsb_export.txt"
    ycsb_mode = ycsb_export_path.exists()
    rocksdb_source_paths: list[Path] = []
    if ycsb_mode:
        for summary in parse_ycsb_export(ycsb_export_path):
            summary.update(
                {
                    "iteration_id": args.iteration_id,
                    "filesystem": "ext4",
                    "profile": run_manifest.get("rocksdb_config_profile", ""),
                    "key_size": run_manifest.get("rocksdb_key_size", ""),
                    "value_size": run_manifest.get("rocksdb_value_size", ""),
                    "total_kv_size": run_manifest.get("rocksdb_total_kv_size", ""),
                    "threads": run_manifest.get("rocksdb_threads", ""),
                    "source_raw_path": rel(ycsb_export_path, repo_root),
                }
            )
            rocksdb_summaries.append(summary)
        rocksdb_source_paths.append(ycsb_export_path)
    else:
        for workload, filename in (
            ("fillrandom", "ext4_fillrandom.stdout"),
            ("readrandom", "ext4_readrandom.stdout"),
        ):
            source_path = client_dir / filename
            summary, stats = parse_rocksdb_stdout(source_path, workload)
            summary.update(
                {
                    "iteration_id": args.iteration_id,
                    "filesystem": "ext4",
                    "profile": run_manifest.get("rocksdb_config_profile", ""),
                    "key_size": run_manifest.get("rocksdb_key_size", ""),
                    "value_size": run_manifest.get("rocksdb_value_size", ""),
                    "total_kv_size": run_manifest.get("rocksdb_total_kv_size", ""),
                    "threads": run_manifest.get("rocksdb_threads", ""),
                    "source_raw_path": rel(source_path, repo_root),
                }
            )
            for row in stats:
                row.update(
                    {
                        "iteration_id": args.iteration_id,
                        "filesystem": "ext4",
                        "profile": run_manifest.get("rocksdb_config_profile", ""),
                        "source_raw_path": rel(Path(row["source_raw_path"]), repo_root),
                    }
                )
            rocksdb_summaries.append(summary)
            rocksdb_stats.extend(stats)
            rocksdb_source_paths.append(source_path)
    rocksdb_summary_path = metrics_dir / "rocksdb_summary.csv"
    rocksdb_summary_fields = [
        "iteration_id",
        "filesystem",
        "profile",
        "workload",
        "phase",
        "logical_op",
        "ops",
        "micros_per_op",
        "ops_sec",
        "mb_sec",
        "avg_us",
        "stddev_us",
        "p50_us",
        "p75_us",
        "p99_us",
        "p99_9_us",
        "p99_99_us",
        "found",
        "expected_found",
        "key_size",
        "value_size",
        "total_kv_size",
        "threads",
        "source_raw_path",
    ]
    write_csv(rocksdb_summary_path, rocksdb_summaries, rocksdb_summary_fields)
    remember(rocksdb_summary_path, rocksdb_source_paths, "rocksdb/ycsb summary")

    rocksdb_stats_path = metrics_dir / "rocksdb_statistics.csv"
    write_csv(
        rocksdb_stats_path,
        rocksdb_stats,
        ["iteration_id", "filesystem", "profile", "workload", "counter", "value", "unit", "source_raw_path"],
    )
    remember(rocksdb_stats_path, rocksdb_source_paths, "rocksdb ticker counters when available")

    nbd_before_path = perf_dir / "nbd_stat_before.log"
    nbd_after_path = perf_dir / "nbd_stat_after.log"
    nbd_delta = delta_dict(parse_nbd_stat(nbd_before_path), parse_nbd_stat(nbd_after_path), NBD_STAT_FIELDS)
    nbd_delta.update(
        {
            "iteration_id": args.iteration_id,
            "node_alias": client_alias,
            "nbd": Path(run_manifest.get("nbd_device", "/dev/nbd0")).name,
            "read_bytes": nbd_delta["read_sectors"] * 512,
            "write_bytes": nbd_delta["write_sectors"] * 512,
            "source_before_path": rel(nbd_before_path, repo_root),
            "source_after_path": rel(nbd_after_path, repo_root),
        }
    )
    nbd_path = metrics_dir / "nbd_stat_delta.csv"
    write_csv(
        nbd_path,
        [nbd_delta],
        [
            "iteration_id",
            "node_alias",
            "nbd",
            *NBD_STAT_FIELDS,
            "read_bytes",
            "write_bytes",
            "source_before_path",
            "source_after_path",
        ],
    )
    remember(nbd_path, [nbd_before_path, nbd_after_path], "linux nbd stat delta")

    iostat_rows: list[dict[str, Any]] = []
    iostat_rows.extend(
        normalize_iostat_pair(
            perf_dir / "client_bdev_iostat_before.json",
            perf_dir / "client_bdev_iostat_after.json",
            repo_root,
            args.iteration_id,
            client_alias,
            "client",
            "aggregate",
        )
    )
    for bdev in ("ReplicatedBdev0", "Ext4RepNvmf1n1", "Ext4RepNvmf2n1", "Ext4RepNvmf3n1"):
        iostat_rows.extend(
            normalize_iostat_pair(
                perf_dir / f"client_bdev_{bdev}_iostat_before.json",
                perf_dir / f"client_bdev_{bdev}_iostat_after.json",
                repo_root,
                args.iteration_id,
                client_alias,
                "client",
                "per_bdev",
            )
        )
    for target_dir in sorted(target_root.glob("*_nvmf")):
        alias = target_dir.name.removesuffix("_nvmf")
        iostat_rows.extend(
            normalize_iostat_pair(
                target_dir / "performance_breakdown" / "target_bdev_iostat_before.json",
                target_dir / "performance_breakdown" / "target_bdev_iostat_after.json",
                repo_root,
                args.iteration_id,
                alias,
                "target",
                "target_per_bdev",
            )
        )
    iostat_path = metrics_dir / "block_layer_iostat.csv"
    iostat_fields = [
        "iteration_id",
        "node_alias",
        "side",
        "collector_scope",
        "bdev",
        "role",
        *IOSTAT_COUNTER_FIELDS,
        "avg_read_latency_us",
        "avg_write_latency_us",
        "max_read_latency_us",
        "max_write_latency_us",
        "tick_rate",
        "source_before_path",
        "source_after_path",
    ]
    write_csv(iostat_path, iostat_rows, iostat_fields)
    remember(iostat_path, [perf_dir / "client_bdev_iostat_before.json", perf_dir / "client_bdev_iostat_after.json"], "spdk bdev iostat deltas")

    histogram_rows: list[dict[str, Any]] = []
    for hist_path in sorted(perf_dir.glob("client_bdev_*_histogram_after.json")):
        bdev = hist_path.name.removeprefix("client_bdev_").removesuffix("_histogram_after.json")
        side, role = bdev_role(bdev, "client")
        histogram_rows.append(
            histogram_summary_row(
                args.iteration_id,
                client_alias,
                side,
                "spdk_bdev_histogram",
                bdev,
                role,
                "all_io",
                spdk_histogram_buckets(hist_path),
                rel(hist_path, repo_root),
            )
        )
    for target_dir in sorted(target_root.glob("*_nvmf")):
        alias = target_dir.name.removesuffix("_nvmf")
        target_meta = read_key_values(target_dir / "target.meta")
        bdev = target_meta.get("nvme_bdev", target_meta.get("nvme_ctlr", "target_bdev"))
        hist_path = target_dir / "performance_breakdown" / "target_bdev_histogram_after.json"
        if hist_path.exists():
            histogram_rows.append(
                histogram_summary_row(
                    args.iteration_id,
                    alias,
                    "target",
                    "spdk_bdev_histogram",
                    bdev,
                    bdev_role(bdev, "target")[1],
                    "all_io",
                    spdk_histogram_buckets(hist_path),
                    rel(hist_path, repo_root),
                )
            )
    histogram_path = metrics_dir / "block_layer_latency_percentiles.csv"
    histogram_fields = [
        "iteration_id",
        "node_alias",
        "side",
        "source",
        "name",
        "role",
        "component",
        "io_count",
        "p50_0_us",
        "p95_0_us",
        "p99_0_us",
        "p99_9_us",
        "max_us",
        "source_raw_path",
    ]
    write_csv(histogram_path, histogram_rows, histogram_fields)
    remember(histogram_path, sorted(perf_dir.glob("client_bdev_*_histogram_after.json")), "spdk histogram percentiles")

    monitor_path = perf_dir / "replicated_bdev_monitor" / "replicated_bdev_monitor_after.json"
    monitor = read_json(monitor_path)
    monitor_summary_rows: list[dict[str, Any]] = []
    monitor_latency_rows: list[dict[str, Any]] = []
    for operation in monitor.get("operations", []):
        op = operation["op"]
        for field in ("parent_ops", "parent_failed_ops", "user_bytes", "replicated_bytes"):
            monitor_summary_rows.append(
                {
                    "iteration_id": args.iteration_id,
                    "scope": "operation",
                    "op": op,
                    "replica_index": "all",
                    "field": field,
                    "value": operation.get(field, 0),
                    "source_raw_path": rel(monitor_path, repo_root),
                }
            )
        for component in (
            "parent_latency",
            "critical_child_latency",
            "replicated_overhead_latency",
            "pre_child_latency",
            "post_child_latency",
            "fanout_spread_latency",
        ):
            histogram = operation[component]
            buckets = monitor_histogram_buckets(histogram)
            monitor_latency_rows.append(
                histogram_summary_row(
                    args.iteration_id,
                    client_alias,
                    "client",
                    "replicated_bdev_monitor",
                    op,
                    "replicated_parent",
                    component,
                    buckets,
                    rel(monitor_path, repo_root),
                    int(histogram.get("max_ns", 0)) / 1000.0,
                )
            )
    for replica in monitor.get("replica_operations", []):
        op = replica["op"]
        replica_index = replica["replica_index"]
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
                    "scope": "replica",
                    "op": op,
                    "replica_index": replica_index,
                    "field": field,
                    "value": replica.get(field, 0),
                    "source_raw_path": rel(monitor_path, repo_root),
                }
            )
    monitor_summary_path = metrics_dir / "replicated_bdev_monitor_summary.csv"
    write_csv(
        monitor_summary_path,
        monitor_summary_rows,
        ["iteration_id", "scope", "op", "replica_index", "field", "value", "source_raw_path"],
    )
    remember(monitor_summary_path, [monitor_path], "replicated bdev monitor counters")
    monitor_latency_path = metrics_dir / "replicated_bdev_latency_breakdown.csv"
    write_csv(monitor_latency_path, monitor_latency_rows, histogram_fields)
    remember(monitor_latency_path, [monitor_path], "replicated bdev monitor latency percentiles")

    netdev_rows: list[dict[str, Any]] = []
    for side, alias, before_path, after_path in [
        (
            "client",
            client_alias,
            perf_dir / "client_netdev_stats_before.log",
            perf_dir / "client_netdev_stats_after.log",
        )
    ]:
        before = parse_netdev_stats(before_path)
        after = parse_netdev_stats(after_path)
        row = {
            "iteration_id": args.iteration_id,
            "node_alias": alias,
            "side": side,
            "netdev": after.get("netdev") or before.get("netdev"),
            "source_before_path": rel(before_path, repo_root),
            "source_after_path": rel(after_path, repo_root),
        }
        for field in NETDEV_COUNTER_FIELDS:
            row[f"{field}_delta"] = int(after.get(field, 0)) - int(before.get(field, 0))
        netdev_rows.append(row)
    for target_dir in sorted(target_root.glob("*_nvmf")):
        alias = target_dir.name.removesuffix("_nvmf")
        before_path = target_dir / "performance_breakdown" / "target_netdev_stats_before.log"
        after_path = target_dir / "performance_breakdown" / "target_netdev_stats_after.log"
        before = parse_netdev_stats(before_path)
        after = parse_netdev_stats(after_path)
        row = {
            "iteration_id": args.iteration_id,
            "node_alias": alias,
            "side": "target",
            "netdev": after.get("netdev") or before.get("netdev"),
            "source_before_path": rel(before_path, repo_root),
            "source_after_path": rel(after_path, repo_root),
        }
        for field in NETDEV_COUNTER_FIELDS:
            row[f"{field}_delta"] = int(after.get(field, 0)) - int(before.get(field, 0))
        netdev_rows.append(row)
    network_path = metrics_dir / "network_bytes.csv"
    write_csv(
        network_path,
        netdev_rows,
        [
            "iteration_id",
            "node_alias",
            "side",
            "netdev",
            *[f"{field}_delta" for field in NETDEV_COUNTER_FIELDS],
            "source_before_path",
            "source_after_path",
        ],
    )
    remember(network_path, [perf_dir / "client_netdev_stats_before.log", perf_dir / "client_netdev_stats_after.log"], "netdev counter deltas")

    nvmf_rows: list[dict[str, Any]] = []
    for target_dir in sorted(target_root.glob("*_nvmf")):
        alias = target_dir.name.removesuffix("_nvmf")
        before_path = target_dir / "performance_breakdown" / "nvmf_stats_before.json"
        after_path = target_dir / "performance_breakdown" / "nvmf_stats_after.json"
        before_obj = read_json(before_path)
        after_obj = read_json(after_path)
        tick_rate = int(after_obj.get("tick_rate", before_obj.get("tick_rate", 0)))
        before = flatten_nvmf_stats(before_obj)
        after = flatten_nvmf_stats(after_obj)
        fields = sorted(set(before) | set(after))
        row = {
            "iteration_id": args.iteration_id,
            "target_alias": alias,
            "tick_rate": tick_rate,
            "source_before_path": rel(before_path, repo_root),
            "source_after_path": rel(after_path, repo_root),
        }
        for field in fields:
            row[f"{field}_delta"] = int(after.get(field, 0)) - int(before.get(field, 0))
        requests = int(row.get("requests_delta", 0))
        request_latency = int(row.get("request_latency_delta", 0))
        row["avg_request_latency_us"] = f"{ticks_to_us(request_latency, tick_rate) / requests:.6f}" if requests else ""
        nvmf_rows.append(row)
    nvmf_fields = sorted({field for row in nvmf_rows for field in row.keys()})
    preferred_nvmf_fields = [
        "iteration_id",
        "target_alias",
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
    nvmf_path = metrics_dir / "target_nvmf_stats.csv"
    write_csv(nvmf_path, nvmf_rows, nvmf_fields)
    remember(nvmf_path, [target_root], "target nvmf stats deltas")

    monitor_ops = {operation["op"]: operation for operation in monitor.get("operations", [])}
    write_op = monitor_ops.get("write", {})
    read_op = monitor_ops.get("read", {})
    client_aggregate_rows = [row for row in iostat_rows if row["collector_scope"] == "aggregate"]
    client_per_bdev_rows = [row for row in iostat_rows if row["collector_scope"] == "per_bdev"]
    aggregate_child_rows = [row for row in client_aggregate_rows if str(row["role"]).startswith("replica_child_")]
    child_rows = [row for row in client_per_bdev_rows if str(row["role"]).startswith("replica_child_")]
    aggregate_parent_rows = [row for row in client_aggregate_rows if row["role"] == "replicated_parent"]
    parent_rows = [row for row in client_per_bdev_rows if row["role"] == "replicated_parent"]
    target_rows = [row for row in iostat_rows if row["collector_scope"] == "target_per_bdev"]
    parent_write_bytes = int(aggregate_parent_rows[0]["bytes_written"]) if aggregate_parent_rows else 0
    per_bdev_parent_write_bytes = int(parent_rows[0]["bytes_written"]) if parent_rows else 0
    aggregate_child_write_bytes_sum = sum(int(row["bytes_written"]) for row in aggregate_child_rows)
    child_write_bytes_sum = sum(int(row["bytes_written"]) for row in child_rows)
    target_write_bytes_sum = sum(int(row["bytes_written"]) for row in target_rows)
    replication_rows = [
        {
            "iteration_id": args.iteration_id,
            "source": "replicated_bdev_monitor",
            "window": "post_mount_workload",
            "user_write_bytes": int(write_op.get("user_bytes", 0)),
            "replicated_write_bytes": int(write_op.get("replicated_bytes", 0)),
            "amplification": f"{int(write_op.get('replicated_bytes', 0)) / int(write_op.get('user_bytes', 1)):.6f}"
            if int(write_op.get("user_bytes", 0))
            else "",
            "note": "monitor write path should be 3x for three replicas",
            "source_raw_path": rel(monitor_path, repo_root),
        },
        {
            "iteration_id": args.iteration_id,
            "source": "client_spdk_iostat",
            "window": "post_mount_workload_aggregate_snapshot",
            "user_write_bytes": parent_write_bytes,
            "replicated_write_bytes": aggregate_child_write_bytes_sum,
            "amplification": f"{aggregate_child_write_bytes_sum / parent_write_bytes:.6f}" if parent_write_bytes else "",
            "note": "single aggregate bdev_get_iostat snapshot after workload",
            "source_raw_path": rel(iostat_path, repo_root),
        },
        {
            "iteration_id": args.iteration_id,
            "source": "client_spdk_iostat_per_bdev",
            "window": "post_mount_workload_sequential_per_bdev_snapshot",
            "user_write_bytes": per_bdev_parent_write_bytes,
            "replicated_write_bytes": child_write_bytes_sum,
            "amplification": f"{child_write_bytes_sum / per_bdev_parent_write_bytes:.6f}" if per_bdev_parent_write_bytes else "",
            "note": "sequential per-bdev snapshots may include late background I/O; use consistency checks",
            "source_raw_path": rel(iostat_path, repo_root),
        },
        {
            "iteration_id": args.iteration_id,
            "source": "target_spdk_iostat",
            "window": "target_start_to_stop",
            "user_write_bytes": parent_write_bytes,
            "replicated_write_bytes": target_write_bytes_sum,
            "amplification": f"{target_write_bytes_sum / parent_write_bytes:.6f}" if parent_write_bytes else "",
            "note": "target window includes mkfs/mount and is not directly comparable to post-mount workload",
            "source_raw_path": rel(iostat_path, repo_root),
        },
    ]
    replication_path = metrics_dir / "replication_amplification.csv"
    write_csv(
        replication_path,
        replication_rows,
        [
            "iteration_id",
            "source",
            "window",
            "user_write_bytes",
            "replicated_write_bytes",
            "amplification",
            "note",
            "source_raw_path",
        ],
    )
    remember(replication_path, [monitor_path, iostat_path], "replication amplification summary")

    consistency_rows: list[dict[str, Any]] = []

    def add_check(name: str, status: str, expected: Any, observed: Any, note: str) -> None:
        consistency_rows.append(
            {
                "iteration_id": args.iteration_id,
                "check": name,
                "status": status,
                "expected": expected,
                "observed": observed,
                "note": note,
            }
        )

    if ycsb_mode:
        ycsb_by_workload = {row["workload"]: row for row in rocksdb_summaries}
        expected_ops = safe_int(run_manifest.get("rocksdb_num", ""))
        for workload in ("ycsb_load", "ycsb_run"):
            observed_ops = safe_int(ycsb_by_workload.get(workload, {}).get("ops", ""))
            add_check(
                f"{workload}_operation_count",
                "PASS" if expected_ops and observed_ops == expected_ops else "FAIL",
                expected_ops,
                observed_ops,
                "YCSB direct backend reports operation count but not read-found count",
            )
    else:
        add_check(
            "rocksdb_read_found_all_keys",
            "PASS" if rocksdb_summaries[1].get("found") == rocksdb_summaries[1].get("expected_found") else "FAIL",
            rocksdb_summaries[1].get("expected_found"),
            rocksdb_summaries[1].get("found"),
            "readrandom correctness gate",
        )
    add_check(
        "monitor_write_replication_factor",
        "PASS" if int(write_op.get("replicated_bytes", 0)) == int(write_op.get("user_bytes", 0)) * 3 else "FAIL",
        int(write_op.get("user_bytes", 0)) * 3,
        int(write_op.get("replicated_bytes", 0)),
        "monitor write bytes should match three replicas",
    )
    add_check(
        "monitor_flush_bytes_zero",
        "PASS" if int(monitor_ops.get("flush", {}).get("user_bytes", 1)) == 0 and int(monitor_ops.get("flush", {}).get("replicated_bytes", 1)) == 0 else "FAIL",
        "0/0",
        f"{monitor_ops.get('flush', {}).get('user_bytes')}/{monitor_ops.get('flush', {}).get('replicated_bytes')}",
        "flush should not be counted as data bytes",
    )
    monitor_read_bytes = int(read_op.get("user_bytes", 0))
    parent_read_bytes = int(aggregate_parent_rows[0]["bytes_read"]) if aggregate_parent_rows else 0
    add_check(
        "monitor_vs_iostat_read_bytes",
        "PASS" if monitor_read_bytes == parent_read_bytes else "WARN",
        parent_read_bytes,
        monitor_read_bytes,
        "read bytes should align between monitor and SPDK bdev iostat",
    )
    monitor_write_bytes = int(write_op.get("user_bytes", 0))
    add_check(
        "monitor_vs_iostat_write_bytes",
        "PASS" if monitor_write_bytes == parent_write_bytes else "WARN",
        parent_write_bytes,
        monitor_write_bytes,
        "r55 shows a write-byte mismatch; keep both metrics separate until root-caused",
    )
    add_check(
        "client_iostat_child_replication_factor",
        "PASS" if aggregate_child_write_bytes_sum == parent_write_bytes * 3 else "WARN",
        parent_write_bytes * 3,
        aggregate_child_write_bytes_sum,
        "client SPDK aggregate bdev iostat write amplification",
    )
    aggregate_by_name = {row["bdev"]: row for row in client_aggregate_rows}
    per_bdev_by_name = {row["bdev"]: row for row in client_per_bdev_rows}
    for bdev, aggregate_row in sorted(aggregate_by_name.items()):
        per_bdev_row = per_bdev_by_name.get(bdev)
        if not per_bdev_row:
            continue
        expected = f"{aggregate_row['bytes_read']}/{aggregate_row['bytes_written']}"
        observed = f"{per_bdev_row['bytes_read']}/{per_bdev_row['bytes_written']}"
        add_check(
            f"aggregate_vs_per_bdev_iostat_{bdev}",
            "PASS" if expected == observed else "WARN",
            expected,
            observed,
            "aggregate snapshot and sequential per-bdev snapshot should be interpreted as separate windows",
        )
    consistency_path = metrics_dir / "consistency_checks.csv"
    write_csv(
        consistency_path,
        consistency_rows,
        ["iteration_id", "check", "status", "expected", "observed", "note"],
    )
    remember(consistency_path, [monitor_path, iostat_path, rocksdb_summary_path], "normalized consistency checks")

    collector_path = metrics_dir / "collector_validation.csv"
    collector_rows = []
    validation_path = perf_dir / "collector_validation.tsv"
    with validation_path.open("r", encoding="utf-8") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for row in reader:
            collector_rows.append({"iteration_id": args.iteration_id, **row})
    write_csv(collector_path, collector_rows, ["iteration_id", "collector", "status", "required", "note"])
    remember(collector_path, [validation_path], "collector validation passthrough")

    io_volume_rows: list[dict[str, Any]] = []
    latency_rows: list[dict[str, Any]] = []
    summary_by_workload = {row["workload"]: row for row in rocksdb_summaries}
    workload_source_paths: list[Path] = []
    workload_window_note = "workload_only_after_ext4_mount_before_cleanup_sync"
    for workload, window_dir in existing_workload_windows(perf_dir):
        workload_source_paths.append(window_dir)
        workload_summary = summary_by_workload.get(workload, {})
        window_monitor_path = window_dir / "replicated_bdev_monitor" / "replicated_bdev_monitor_after.json"
        if not window_monitor_path.exists():
            continue

        window_nbd_delta = delta_dict(
            parse_nbd_stat(window_dir / "nbd_stat_before.log"),
            parse_nbd_stat(window_dir / "nbd_stat_after.log"),
            NBD_STAT_FIELDS,
        )
        client_window_rows: list[dict[str, Any]] = []
        client_window_rows.extend(
            normalize_iostat_pair(
                window_dir / "client_bdev_iostat_before.json",
                window_dir / "client_bdev_iostat_after.json",
                repo_root,
                args.iteration_id,
                client_alias,
                "client",
                f"{workload}_aggregate",
            )
        )
        for bdev in ("ReplicatedBdev0", "Ext4RepNvmf1n1", "Ext4RepNvmf2n1", "Ext4RepNvmf3n1"):
            before_path = window_dir / f"client_bdev_{bdev}_iostat_before.json"
            after_path = window_dir / f"client_bdev_{bdev}_iostat_after.json"
            if before_path.exists() and after_path.exists():
                client_window_rows.extend(
                    normalize_iostat_pair(
                        before_path,
                        after_path,
                        repo_root,
                        args.iteration_id,
                        client_alias,
                        "client",
                        f"{workload}_per_bdev",
                    )
                )

        target_window_rows: list[dict[str, Any]] = []
        for target_dir in sorted(target_root.glob("*_nvmf")):
            alias = target_dir.name.removesuffix("_nvmf")
            target_window_dir = target_dir / "performance_breakdown" / "workloads" / workload
            before_path = target_window_dir / "target_bdev_iostat_before.json"
            after_path = target_window_dir / "target_bdev_iostat_after.json"
            if before_path.exists() and after_path.exists():
                target_window_rows.extend(
                    normalize_iostat_pair(
                        before_path,
                        after_path,
                        repo_root,
                        args.iteration_id,
                        alias,
                        "target",
                        f"{workload}_target_per_bdev",
                    )
                )

        monitor_obj = read_json(window_monitor_path)
        read_monitor = monitor_operation(monitor_obj, "read")
        write_monitor = monitor_operation(monitor_obj, "write")
        write_zeroes_monitor = monitor_operation(monitor_obj, "write_zeroes")
        unmap_monitor = monitor_operation(monitor_obj, "unmap")
        flush_monitor = monitor_operation(monitor_obj, "flush")

        aggregate_rows = [
            row
            for row in client_window_rows
            if row["collector_scope"] == f"{workload}_aggregate"
        ]
        per_bdev_rows = [
            row
            for row in client_window_rows
            if row["collector_scope"] == f"{workload}_per_bdev"
        ]
        parent_row = bdev_row(aggregate_rows, "replicated_parent") or bdev_row(per_bdev_rows, "replicated_parent") or {}
        client_child_write_bytes_sum = sum_bdev_rows(aggregate_rows, "replica_child_", "bytes_written")
        if client_child_write_bytes_sum == 0:
            client_child_write_bytes_sum = sum_bdev_rows(per_bdev_rows, "replica_child_", "bytes_written")
        client_child_read_bytes_sum = sum_bdev_rows(aggregate_rows, "replica_child_", "bytes_read")
        if client_child_read_bytes_sum == 0:
            client_child_read_bytes_sum = sum_bdev_rows(per_bdev_rows, "replica_child_", "bytes_read")
        target_write_bytes_sum = sum(int(row.get("bytes_written", 0)) for row in target_window_rows)
        target_read_bytes_sum = sum(int(row.get("bytes_read", 0)) for row in target_window_rows)
        parent_write_bytes = int(parent_row.get("bytes_written", 0))
        parent_read_bytes = int(parent_row.get("bytes_read", 0))

        def add_io_row(**row: Any) -> None:
            row.setdefault("iteration_id", args.iteration_id)
            row.setdefault("workload", workload)
            row.setdefault("collector_window", workload_window_note)
            row.setdefault("network_counter_policy", "sysfs_netdev_annotation_only_not_rdma_traffic_evidence")
            io_volume_rows.append(row)

        def add_latency_row(**row: Any) -> None:
            row.setdefault("iteration_id", args.iteration_id)
            row.setdefault("workload", workload)
            row.setdefault("collector_window", workload_window_note)
            latency_rows.append(row)

        key_size = safe_int(run_manifest.get("rocksdb_key_size", ""))
        value_size = safe_int(run_manifest.get("rocksdb_value_size", ""))
        total_kv_size = safe_int(run_manifest.get("rocksdb_total_kv_size", ""))
        nbd_name = Path(run_manifest.get("nbd_device", "/dev/nbd0")).name

        if ycsb_mode and workload == "ycsb":
            logical_phases = [
                ("ycsb_load", "write", "YCSB load inserts"),
                ("ycsb_run", "read", "YCSB run reads"),
            ]
            for summary_key, logical_op, note in logical_phases:
                phase_summary = summary_by_workload.get(summary_key, {})
                phase_ops = safe_int(phase_summary.get("ops", ""))
                add_io_row(
                    layer="rocksdb",
                    component="ycsb_logical_workload",
                    node_alias=client_alias,
                    op=logical_op,
                    ops=phase_ops,
                    bytes=phase_ops * total_kv_size if total_kv_size else "",
                    key_size=key_size,
                    value_size=value_size,
                    total_kv_size=total_kv_size,
                    note=f"{note}; logical KV bytes, not block-device traffic",
                    source_raw_path=rel(ycsb_export_path, repo_root),
                )
                add_latency_row(
                    layer="rocksdb",
                    component="ycsb_e2e",
                    node_alias=client_alias,
                    op=logical_op,
                    metric_source="ycsb_histogram",
                    avg_us=phase_summary.get("avg_us", "") or phase_summary.get("micros_per_op", ""),
                    p50_us=phase_summary.get("p50_us", ""),
                    p95_us=phase_summary.get("p95_us", ""),
                    p99_us=phase_summary.get("p99_us", ""),
                    p99_9_us=phase_summary.get("p99_9_us", ""),
                    io_count=phase_ops,
                    note=f"{note}; RocksDB end-to-end latency observed above filesystem",
                    source_raw_path=rel(ycsb_export_path, repo_root),
                )
        else:
            rocksdb_ops = safe_int(workload_summary.get("ops", ""))
            add_io_row(
                layer="rocksdb",
                component="db_bench_logical_workload",
                node_alias=client_alias,
                op=workload,
                ops=rocksdb_ops,
                bytes=rocksdb_ops * total_kv_size if total_kv_size else "",
                key_size=key_size,
                value_size=value_size,
                total_kv_size=total_kv_size,
                note="logical KV bytes, not block-device traffic",
                source_raw_path=rel(client_dir / f"ext4_{workload}.stdout", repo_root),
            )
            add_latency_row(
                layer="rocksdb",
                component="db_bench_e2e",
                node_alias=client_alias,
                op=workload,
                metric_source="db_bench_histogram",
                avg_us=workload_summary.get("avg_us", "") or workload_summary.get("micros_per_op", ""),
                p50_us=workload_summary.get("p50_us", ""),
                p95_us=workload_summary.get("p95_us", ""),
                p99_us=workload_summary.get("p99_us", ""),
                p99_9_us=workload_summary.get("p99_9_us", ""),
                io_count=rocksdb_ops,
                note="RocksDB end-to-end latency observed above filesystem",
                source_raw_path=rel(client_dir / f"ext4_{workload}.stdout", repo_root),
            )

        for op, ios_field, sectors_field, ms_field in (
            ("read", "read_ios", "read_sectors", "read_ms"),
            ("write", "write_ios", "write_sectors", "write_ms"),
            ("discard", "discard_ios", "discard_sectors", "discard_ms"),
        ):
            op_count = safe_int(window_nbd_delta.get(ios_field, 0))
            add_io_row(
                layer="fs_nbd_boundary",
                component="linux_nbd_stat",
                node_alias=client_alias,
                bdev=nbd_name,
                op=op,
                ops=op_count,
                bytes=safe_int(window_nbd_delta.get(sectors_field, 0)) * 512,
                note="boundary below ext4/VFS and above SPDK NBD backend",
                source_raw_path=rel(window_dir / "nbd_stat_after.log", repo_root),
            )
            add_latency_row(
                layer="fs_nbd_boundary",
                component="linux_nbd_stat",
                node_alias=client_alias,
                bdev=nbd_name,
                op=op,
                metric_source="before_after_aggregate_time",
                avg_us=avg_latency_us_from_ms(safe_int(window_nbd_delta.get(ms_field, 0)), op_count),
                io_count=op_count,
                note="aggregate average only; no NBD latency distribution",
                source_raw_path=rel(window_dir / "nbd_stat_after.log", repo_root),
            )

        for row in aggregate_rows:
            for op, ops_field, bytes_field in (
                ("read", "num_read_ops", "bytes_read"),
                ("write", "num_write_ops", "bytes_written"),
                ("unmap", "num_unmap_ops", "bytes_unmapped"),
            ):
                add_io_row(
                    layer="client_spdk_bdev",
                    component="bdev_iostat",
                    node_alias=row["node_alias"],
                    role=row["role"],
                    bdev=row["bdev"],
                    op=op,
                    ops=safe_int(row.get(ops_field)),
                    bytes=safe_int(row.get(bytes_field)),
                    note="client aggregate bdev_get_iostat workload window",
                    source_raw_path=row.get("source_after_path", ""),
                )
            for op, avg_field, op_field in (
                ("read", "avg_read_latency_us", "num_read_ops"),
                ("write", "avg_write_latency_us", "num_write_ops"),
            ):
                add_latency_row(
                    layer="client_spdk_bdev",
                    component="bdev_iostat",
                    node_alias=row["node_alias"],
                    role=row["role"],
                    bdev=row["bdev"],
                    op=op,
                    metric_source="bdev_iostat_average",
                    avg_us=row.get(avg_field, ""),
                    max_us=row.get(f"max_{op}_latency_us", ""),
                    io_count=safe_int(row.get(op_field)),
                    note="SPDK iostat average; use histogram rows for distribution",
                    source_raw_path=row.get("source_after_path", ""),
                )

        for hist_path in sorted(window_dir.glob("client_bdev_*_histogram_after.json")):
            bdev = hist_path.name.removeprefix("client_bdev_").removesuffix("_histogram_after.json")
            side, role = bdev_role(bdev, "client")
            add_latency_row(
                layer="client_spdk_bdev",
                component="bdev_histogram",
                node_alias=client_alias,
                role=role,
                bdev=bdev,
                op="all_io",
                metric_source="spdk_bdev_histogram",
                **histogram_latency_fields(spdk_histogram_buckets(hist_path)),
                note=f"{side} SPDK bdev histogram for workload window",
                source_raw_path=rel(hist_path, repo_root),
            )

        for row in target_window_rows:
            for op, ops_field, bytes_field in (
                ("read", "num_read_ops", "bytes_read"),
                ("write", "num_write_ops", "bytes_written"),
                ("unmap", "num_unmap_ops", "bytes_unmapped"),
            ):
                add_io_row(
                    layer="target_spdk_bdev",
                    component="bdev_iostat",
                    node_alias=row["node_alias"],
                    role=row["role"],
                    bdev=row["bdev"],
                    op=op,
                    ops=safe_int(row.get(ops_field)),
                    bytes=safe_int(row.get(bytes_field)),
                    note="target bdev_get_iostat workload window",
                    source_raw_path=row.get("source_after_path", ""),
                )
            for op, avg_field, op_field in (
                ("read", "avg_read_latency_us", "num_read_ops"),
                ("write", "avg_write_latency_us", "num_write_ops"),
            ):
                add_latency_row(
                    layer="target_spdk_bdev",
                    component="bdev_iostat",
                    node_alias=row["node_alias"],
                    role=row["role"],
                    bdev=row["bdev"],
                    op=op,
                    metric_source="bdev_iostat_average",
                    avg_us=row.get(avg_field, ""),
                    max_us=row.get(f"max_{op}_latency_us", ""),
                    io_count=safe_int(row.get(op_field)),
                    note="target SPDK iostat average; use histogram row for distribution",
                    source_raw_path=row.get("source_after_path", ""),
                )

        for target_dir in sorted(target_root.glob("*_nvmf")):
            alias = target_dir.name.removesuffix("_nvmf")
            target_window_dir = target_dir / "performance_breakdown" / "workloads" / workload
            hist_path = target_window_dir / "target_bdev_histogram_after.json"
            if hist_path.exists():
                target_meta = read_key_values(target_dir / "target.meta")
                bdev = target_meta.get("nvme_bdev", target_meta.get("nvme_ctlr", "target_bdev"))
                add_latency_row(
                    layer="target_spdk_bdev",
                    component="bdev_histogram",
                    node_alias=alias,
                    role=bdev_role(bdev, "target")[1],
                    bdev=bdev,
                    op="all_io",
                    metric_source="spdk_bdev_histogram",
                    **histogram_latency_fields(spdk_histogram_buckets(hist_path)),
                    note="target NVMe bdev histogram for workload window",
                    source_raw_path=rel(hist_path, repo_root),
                )

            nvmf_before_path = target_window_dir / "nvmf_stats_before.json"
            nvmf_after_path = target_window_dir / "nvmf_stats_after.json"
            if nvmf_before_path.exists() and nvmf_after_path.exists():
                before_obj = read_json(nvmf_before_path)
                after_obj = read_json(nvmf_after_path)
                tick_rate = safe_int(after_obj.get("tick_rate", before_obj.get("tick_rate", 0)))
                before_stats = flatten_nvmf_stats(before_obj)
                after_stats = flatten_nvmf_stats(after_obj)
                requests = safe_int(after_stats.get("requests", 0)) - safe_int(before_stats.get("requests", 0))
                request_latency = safe_int(after_stats.get("request_latency", 0)) - safe_int(before_stats.get("request_latency", 0))
                add_latency_row(
                    layer="target_nvmf",
                    component="nvmf_stats",
                    node_alias=alias,
                    op="request",
                    metric_source="nvmf_stats_average",
                    avg_us=f"{ticks_to_us(request_latency, tick_rate) / requests:.6f}" if requests else "",
                    io_count=requests,
                    note="NVMf target average request latency from before/after stats",
                    source_raw_path=rel(nvmf_after_path, repo_root),
                )

        for op, operation in (
            ("read", read_monitor),
            ("write", write_monitor),
            ("write_zeroes", write_zeroes_monitor),
            ("unmap", unmap_monitor),
            ("flush", flush_monitor),
        ):
            add_io_row(
                layer="replicated_bdev",
                component="attribution_monitor",
                node_alias=client_alias,
                role="replicated_parent",
                bdev="ReplicatedBdev0",
                op=op,
                ops=safe_int(operation.get("parent_ops")),
                user_bytes=safe_int(operation.get("user_bytes")),
                replicated_bytes=safe_int(operation.get("replicated_bytes")),
                replication_factor=ratio_string(
                    safe_int(operation.get("replicated_bytes")),
                    safe_int(operation.get("user_bytes")),
                ),
                note="monitor bytes are operation-specific; write_zeroes/unmap are logical range bytes",
                source_raw_path=rel(window_monitor_path, repo_root),
            )
            for component in (
                "parent_latency",
                "critical_child_latency",
                "replicated_overhead_latency",
                "pre_child_latency",
                "post_child_latency",
                "fanout_spread_latency",
            ):
                add_latency_row(
                    layer="replicated_bdev",
                    component=component,
                    node_alias=client_alias,
                    role="replicated_parent",
                    bdev="ReplicatedBdev0",
                    op=op,
                    metric_source="replicated_bdev_attribution_monitor",
                    **monitor_latency_fields(operation, component),
                    note="internal monitor histogram; no per-request event log on formal path",
                    source_raw_path=rel(window_monitor_path, repo_root),
                )

        add_io_row(
            layer="summary",
            component="write_replication_factor",
            node_alias=client_alias,
            op="write",
            bytes=parent_write_bytes,
            replicated_bytes=client_child_write_bytes_sum,
            replication_factor=ratio_string(client_child_write_bytes_sum, parent_write_bytes),
            note="client child write bytes divided by parent write bytes",
            source_raw_path=rel(window_dir / "client_bdev_iostat_after.json", repo_root),
        )
        add_io_row(
            layer="summary",
            component="target_to_parent_write_ratio",
            node_alias=client_alias,
            op="write",
            bytes=parent_write_bytes,
            replicated_bytes=target_write_bytes_sum,
            replication_factor=ratio_string(target_write_bytes_sum, parent_write_bytes),
            note="target write bytes divided by client parent write bytes",
            source_raw_path=rel(window_dir / "client_bdev_iostat_after.json", repo_root),
        )

    if io_volume_rows:
        io_volume_path = metrics_dir / "baseline_io_volume_attribution_by_workload.csv"
        io_volume_fields = [
            "iteration_id",
            "workload",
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
        ]
        write_csv(io_volume_path, io_volume_rows, io_volume_fields)
        remember(
            io_volume_path,
            workload_source_paths,
            "workload-only I/O volume and amplification attribution",
        )

    if latency_rows:
        latency_path = metrics_dir / "baseline_latency_attribution_by_workload.csv"
        latency_fields = [
            "iteration_id",
            "workload",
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
        ]
        write_csv(latency_path, latency_rows, latency_fields)
        remember(
            latency_path,
            workload_source_paths,
            "workload-only latency attribution across RocksDB, NBD, SPDK bdev, replicated_bdev, and NVMf",
        )

    manifest_path = metrics_dir / "source_manifest.csv"
    write_csv(
        manifest_path,
        source_manifest,
        ["iteration_id", "metrics_path", "source_raw_path", "description"],
    )
    generated_files.append(rel(manifest_path, repo_root))

    print("NORMALIZE_EXT4_ROCKSDB_BREAKDOWN_PASS")
    for output in generated_files:
        print(f"WROTE {output}")


if __name__ == "__main__":
    main()

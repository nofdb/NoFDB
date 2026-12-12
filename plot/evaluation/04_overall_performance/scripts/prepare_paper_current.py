#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import math
import re
from pathlib import Path


USABLE_STATUSES = {"ok", "usable_non_ok_returns"}
PREVIEW_STATUSES = {"preview_missing_cpu", "preview_estimated_cpu"}
PAPER_TABLE_STATUSES = USABLE_STATUSES
USABLE_NON_OK_RETURN_THRESHOLD = 0.005
EXPECTED_READ_CONSISTENCY = "ONE"
EXPECTED_WRITE_CONSISTENCY = "ALL"
EXPECTED_RUBBLEDB_NO_CACHE_POLICY = "1"
EXPECTED_RUBBLEDB_READ_FILL_CACHE = "0"
NEGATIVE_CPU_RESIDUAL_ABS_TOLERANCE = 2.0
NEGATIVE_CPU_RESIDUAL_REL_TOLERANCE = 0.05

DEFAULT_SOURCES = [
    {
        "system": "cassandra",
        "source_run_id": "20260619_eval04_baselines_fixed1m_threads1_16_r01",
        "stage": "cassandra_baseline",
        "layout": "combined_phases",
        "notes": "Fixed-total-1M Cassandra baseline collection with read=ONE/write=ALL.",
    },
    {
        "system": "depart",
        "source_run_id": "20260619_eval04_baselines_fixed1m_threads1_16_r01",
        "stage": "depart_baseline",
        "layout": "combined_phases",
        "notes": "Fixed-total-1M DEPART baseline collection with read=ONE/write=ALL.",
    },
    {
        "system": "rubbledb",
        "source_run_id": "20260619_eval04_baselines_fixed1m_threads1_16_r01",
        "stage": "rubbledb_baseline",
        "layout": "split_phases",
        "notes": "Fixed-total-1M RubbleDB split-phase collection: load supplies random_write and run supplies random_read.",
    },
]

WORKLOAD_ORDER = ["random_read", "random_write"]
RF_ORDER = [2, 3]
THREAD_ORDER = [1, 2, 4, 8, 16]
TARGET_KV_SIZE = 1024
BASELINE_STAGE_SPECS = [
    ("cassandra", "cassandra_baseline", "combined_phases"),
    ("depart", "depart_baseline", "combined_phases"),
    ("rubbledb", "rubbledb_baseline", "split_phases"),
]
NOFDB_FULL_RPC_STAGE = "opt14_ycsb_tcp_rdma_load"
BRPC_ROCKSDB_VARIANTS_STAGE = "brpc_rocksdb_variants"
NOFDB_FULL_RPC_PHASES = {
    "random_write": ("load", "INSERT"),
    "random_read": ("run", "READ"),
}
AVERAGED_NUMERIC_FIELDS = [
    "operations",
    "attempted_operations",
    "return_ok_operations",
    "return_failed_operations",
    "return_failed_percent",
    "load_insert_ok_operations",
    "load_insert_failed_operations",
    "load_insert_failed_percent",
    "throughput_ops_per_sec",
    "throughput_kops",
    "avg_latency_us",
    "p99_latency_us",
    "server_cpu_utilization_percent",
    "server_cpu_user_time_core_seconds",
    "server_cpu_system_time_core_seconds",
    "server_cpu_steal_time_core_seconds",
    "server_cpu_time_core_seconds",
    "known_process_cpu_user_time_core_seconds",
    "known_process_cpu_system_time_core_seconds",
    "known_process_cpu_time_core_seconds",
    "kv_server_process_cpu_core_seconds",
    "storage_runtime_process_cpu_core_seconds",
    "replication_runtime_process_cpu_core_seconds",
    "kernel_path_residual_cpu_core_seconds",
    "kernel_path_residual_ratio",
    "server_cpu_accounting_process_count",
    "server_node_cpu_file_count",
    "run_time_ms",
]
COUNT_FIELDS = {
    "operations",
    "attempted_operations",
    "return_ok_operations",
    "return_failed_operations",
    "load_insert_ok_operations",
    "load_insert_failed_operations",
    "run_time_ms",
    "server_cpu_accounting_process_count",
    "server_node_cpu_file_count",
}

EXPECTED_CPU_COMPONENTS = {
    "cassandra": {"kv_server_process"},
    "depart": {"kv_server_process"},
    "rubbledb": {"kv_server_process", "replication_runtime_process"},
    "nofdb_tcp": {"kv_server_process", "storage_runtime_process"},
    "nofdb_rdma": {"kv_server_process", "storage_runtime_process"},
    "brpc_rocksdb_rdma": {"kv_server_process"},
    "brpc_rocksdb_blobfs_rep_bdev_rdma": {"kv_server_process", "storage_runtime_process"},
    "brpc_rocksdb_ext4_rep_bdev_rdma": {"kv_server_process", "storage_runtime_process"},
}

FIELDNAMES = [
    "system",
    "source_run_id",
    "trial_count",
    "workload",
    "raw_workload",
    "measurement_phase",
    "metric_source_file",
    "operation_section",
    "replication_factor",
    "kv_size",
    "client_threads",
    "record_count",
    "operation_count",
    "read_consistency",
    "write_consistency",
    "rubbledb_no_cache_policy",
    "rubbledb_read_fill_cache",
    "operations",
    "attempted_operations",
    "return_ok_operations",
    "return_failed_operations",
    "return_failed_percent",
    "load_insert_ok_operations",
    "load_insert_failed_operations",
    "load_insert_failed_percent",
    "throughput_ops_per_sec",
    "throughput_kops",
    "avg_latency_us",
    "p99_latency_us",
    "server_cpu_utilization_percent",
    "server_cpu_user_time_core_seconds",
    "server_cpu_system_time_core_seconds",
    "server_cpu_steal_time_core_seconds",
    "server_cpu_time_core_seconds",
    "known_process_cpu_user_time_core_seconds",
    "known_process_cpu_system_time_core_seconds",
    "known_process_cpu_time_core_seconds",
    "kv_server_process_cpu_core_seconds",
    "storage_runtime_process_cpu_core_seconds",
    "replication_runtime_process_cpu_core_seconds",
    "kernel_path_residual_cpu_core_seconds",
    "kernel_path_residual_ratio",
    "cpu_efficiency_kops_per_cpu_percent",
    "run_time_ms",
    "server_cpu_file_count",
    "server_cpu_accounting_process_count",
    "server_cpu_accounting_status",
    "server_node_cpu_file_count",
    "server_node_cpu_accounting_status",
    "server_cpu_component_status",
    "status",
    "raw_client_dir",
]


def repo_root() -> Path:
    return Path(__file__).resolve().parents[4]


def parse_env(path: Path) -> dict[str, str]:
    env = {}
    for line in path.read_text(errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        env[key.strip()] = value.strip()
    return env


def parse_ycsb_export(path: Path) -> dict[tuple[str, str], str]:
    metrics = {}
    with path.open(newline="", errors="replace") as fh:
        reader = csv.reader(fh, skipinitialspace=True)
        for row in reader:
            if len(row) < 3:
                continue
            section = row[0].strip().strip("[]")
            metric = row[1].strip()
            value = row[2].strip()
            metrics[(section, metric)] = value
    return metrics


def parse_nofdb_kv_file(path: Path) -> dict[str, str]:
    values = {}
    for line in path.read_text(errors="replace").splitlines():
        line = line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def parse_nofdb_full_rpc_export(path: Path) -> dict[str, dict[str, float]]:
    phases: dict[str, dict[str, float]] = {"load": {}, "run": {}}
    current_phase: str | None = None
    next_count_phase: str | None = None

    for raw_line in path.read_text(errors="replace").splitlines():
        line = raw_line.strip()
        if not line:
            continue

        match = re.match(r"# Load duration \(sec\):\s*([0-9.]+)", line)
        if match:
            phases["load"]["duration_sec"] = float(match.group(1))
            current_phase = "load"
            continue

        match = re.match(r"# Loading records:\s*([0-9]+)", line)
        if match:
            phases["load"]["operations"] = int(match.group(1))
            current_phase = "load"
            continue

        match = re.match(r"# Load throughput \(KOPS\):\s*([0-9.]+)", line)
        if match:
            phases["load"]["throughput_kops"] = float(match.group(1))
            current_phase = "load"
            next_count_phase = "load"
            continue

        match = re.match(r"# Run duration \(sec\):\s*([0-9.]+)", line)
        if match:
            phases["run"]["duration_sec"] = float(match.group(1))
            current_phase = "run"
            continue

        match = re.match(r"# Run operations:\s*([0-9]+)", line)
        if match:
            phases["run"]["reported_operations"] = int(match.group(1))
            current_phase = "run"
            continue

        match = re.match(r"# Run throughput \(KOPS\):\s*([0-9.]+)", line)
        if match:
            phases["run"]["throughput_kops"] = float(match.group(1))
            current_phase = "run"
            next_count_phase = "run"
            continue

        match = re.match(r"Count:\s*([0-9]+)\s+Average:\s*([0-9.]+)", line)
        if match and next_count_phase:
            phases[next_count_phase]["operations"] = int(match.group(1))
            phases[next_count_phase]["avg_latency_us"] = float(match.group(2))
            current_phase = next_count_phase
            next_count_phase = None
            continue

        if line.startswith("Percentiles(us):") and current_phase:
            p99 = re.search(r"\bP99:\s*([0-9.]+)", line)
            if p99:
                phases[current_phase]["p99_latency_us"] = float(p99.group(1))

    return phases


def to_int(value: str | None, default: int = 0) -> int:
    if value in (None, ""):
        return default
    return int(float(value))


def to_float(value: str | None) -> float:
    if value in (None, ""):
        return math.nan
    return float(value)


def read_cpu_average(path: Path) -> float:
    if path.suffix == ".log":
        values = []
        for line in path.read_text(errors="replace").splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                values.append(float(line))
            except ValueError:
                continue
        if not values:
            return math.nan
        return sum(values) / len(values)

    values = []
    with path.open(newline="", errors="replace") as fh:
        reader = csv.DictReader(fh)
        for row in reader:
            value = row.get("cpu_percent")
            if value in (None, ""):
                continue
            values.append(float(value))
    if not values:
        return math.nan
    return sum(values) / len(values)


def read_cpu_samples(path: Path) -> list[tuple[int, float]]:
    samples = []
    with path.open(newline="", errors="replace") as fh:
        reader = csv.DictReader(fh)
        for row in reader:
            timestamp = row.get("timestamp_epoch")
            value = row.get("cpu_percent")
            if timestamp in (None, "") or value in (None, ""):
                continue
            try:
                samples.append((int(float(timestamp)), float(value)))
            except ValueError:
                continue
    samples.sort(key=lambda item: item[0])
    return samples


def mean_window_cpu(
    samples: list[tuple[int, float]],
    start_ts: float,
    end_ts: float,
) -> float:
    values = [value for timestamp, value in samples if start_ts <= timestamp <= end_ts]
    return sum(values) / len(values) if values else math.nan


def median_interval_seconds(samples: list[tuple[int, float]]) -> float:
    intervals = [
        float(next_timestamp - timestamp)
        for (timestamp, _), (next_timestamp, _) in zip(samples, samples[1:])
        if next_timestamp > timestamp
    ]
    if not intervals:
        return 1.0
    intervals.sort()
    return intervals[len(intervals) // 2]


def integrate_cpu_samples(
    samples: list[tuple[int, float]],
    start_ts: float | None = None,
    end_ts: float | None = None,
) -> float:
    if not samples:
        return math.nan
    default_interval = median_interval_seconds(samples)
    total = 0.0
    for idx, (timestamp, cpu_percent) in enumerate(samples):
        segment_start = float(timestamp)
        if idx + 1 < len(samples):
            segment_end = float(samples[idx + 1][0])
        else:
            segment_end = segment_start + default_interval
        if segment_end <= segment_start:
            continue
        overlap_start = max(segment_start, start_ts) if start_ts is not None else segment_start
        overlap_end = min(segment_end, end_ts) if end_ts is not None else segment_end
        if overlap_end <= overlap_start:
            continue
        total += cpu_percent / 100.0 * (overlap_end - overlap_start)
    return total if total > 0.0 else math.nan


def read_cpu_time_core_seconds(path: Path) -> float:
    if path.suffix == ".log":
        values = []
        for line in path.read_text(errors="replace").splitlines():
            line = line.strip()
            if not line:
                continue
            try:
                values.append(float(line))
            except ValueError:
                continue
        if not values:
            return math.nan
        # RubbleDB legacy monitor logs one CPU-percent sample per line.
        return sum(value / 100.0 for value in values)

    return integrate_cpu_samples(read_cpu_samples(path))


def process_group_for_row(row: dict[str, str]) -> str:
    process_class = (row.get("process_class") or "").lower()
    component = (row.get("component") or "").lower()
    process_label = (row.get("process_label") or "").lower()
    if component == "kv_server" or process_label.endswith("_jvm") or process_label in {
        "rocksdb_server_brpc",
        "nofdb_full_server",
        "rubbledb_db_node",
    }:
        return "kv_server_process"
    if process_class in {"storage_stack", "storage_runtime"} or component in {
        "nvmeof_target",
        "storage_runtime",
    }:
        return "storage_runtime_process"
    if process_class in {"replication_stack", "replication_runtime"} or "replicator" in process_label:
        return "replication_runtime_process"
    return "unknown_process"


def empty_cpu_detail() -> dict[str, object]:
    return {
        "user": 0.0,
        "system": 0.0,
        "total": 0.0,
        "rows": 0,
        "errors": [],
        "groups": {
            "kv_server_process": 0.0,
            "storage_runtime_process": 0.0,
            "replication_runtime_process": 0.0,
            "unknown_process": 0.0,
        },
        "groups_user": {
            "kv_server_process": 0.0,
            "storage_runtime_process": 0.0,
            "replication_runtime_process": 0.0,
            "unknown_process": 0.0,
        },
        "groups_system": {
            "kv_server_process": 0.0,
            "storage_runtime_process": 0.0,
            "replication_runtime_process": 0.0,
            "unknown_process": 0.0,
        },
        "present_groups": set(),
    }


def read_cpu_accounting_detail(path: Path) -> dict[str, object]:
    detail = empty_cpu_detail()
    errors: list[str] = detail["errors"]  # type: ignore[assignment]
    groups: dict[str, float] = detail["groups"]  # type: ignore[assignment]
    groups_user: dict[str, float] = detail["groups_user"]  # type: ignore[assignment]
    groups_system: dict[str, float] = detail["groups_system"]  # type: ignore[assignment]
    present_groups: set[str] = detail["present_groups"]  # type: ignore[assignment]
    with path.open(newline="", errors="replace") as fh:
        reader = csv.DictReader(fh, delimiter="\t")
        for row in reader:
            detail["rows"] = int(detail["rows"]) + 1
            group = process_group_for_row(row)
            present_groups.add(group)
            status = row.get("status", "")
            if status and status != "ok":
                errors.append(f"{path}:{status}:{row.get('error', '')}")
                continue
            try:
                user_time = float(row.get("user_cpu_core_seconds", "0") or 0)
                system_time = float(row.get("system_cpu_core_seconds", "0") or 0)
                total_time = float(row.get("cpu_core_seconds", "0") or 0)
                detail["user"] = float(detail["user"]) + user_time
                detail["system"] = float(detail["system"]) + system_time
                detail["total"] = float(detail["total"]) + total_time
                groups_user[group] = groups_user.get(group, 0.0) + user_time
                groups_system[group] = groups_system.get(group, 0.0) + system_time
                groups[group] = groups.get(group, 0.0) + total_time
            except ValueError as exc:
                errors.append(f"{path}:bad_numeric:{exc}")
    return detail


def summarize_cpu_accounting_detail(paths: list[Path]) -> dict[str, object]:
    summary = empty_cpu_detail()
    errors: list[str] = summary["errors"]  # type: ignore[assignment]
    groups: dict[str, float] = summary["groups"]  # type: ignore[assignment]
    groups_user: dict[str, float] = summary["groups_user"]  # type: ignore[assignment]
    groups_system: dict[str, float] = summary["groups_system"]  # type: ignore[assignment]
    present_groups: set[str] = summary["present_groups"]  # type: ignore[assignment]
    for path in paths:
        detail = read_cpu_accounting_detail(path)
        summary["user"] = float(summary["user"]) + float(detail["user"])
        summary["system"] = float(summary["system"]) + float(detail["system"])
        summary["total"] = float(summary["total"]) + float(detail["total"])
        summary["rows"] = int(summary["rows"]) + int(detail["rows"])
        errors.extend(detail["errors"])  # type: ignore[arg-type]
        present_groups.update(detail["present_groups"])  # type: ignore[arg-type]
        for group, value in detail["groups"].items():  # type: ignore[union-attr]
            groups[group] = groups.get(group, 0.0) + float(value)
        for group, value in detail["groups_user"].items():  # type: ignore[union-attr]
            groups_user[group] = groups_user.get(group, 0.0) + float(value)
        for group, value in detail["groups_system"].items():  # type: ignore[union-attr]
            groups_system[group] = groups_system.get(group, 0.0) + float(value)
    if not paths or errors:
        summary["user"] = math.nan
        summary["system"] = math.nan
        summary["total"] = math.nan
    return summary


def read_cpu_accounting(path: Path) -> tuple[float, float, float, int, list[str]]:
    detail = read_cpu_accounting_detail(path)
    return (
        float(detail["user"]),
        float(detail["system"]),
        float(detail["total"]),
        int(detail["rows"]),
        list(detail["errors"]),
    )


def read_node_cpu_accounting(path: Path) -> tuple[float, float, float, float, int, list[str]]:
    user_time = 0.0
    system_time = 0.0
    steal_time = 0.0
    total_time = 0.0
    rows = 0
    errors = []
    with path.open(newline="", errors="replace") as fh:
        reader = csv.DictReader(fh, delimiter="\t")
        for row in reader:
            rows += 1
            status = row.get("status", "")
            if status and status != "ok":
                errors.append(f"{path}:{status}:{row.get('error', '')}")
                continue
            try:
                user_time += float(row.get("user_cpu_core_seconds", "0") or 0)
                system_time += float(row.get("system_cpu_core_seconds", "0") or 0)
                steal_time += float(row.get("steal_cpu_core_seconds", "0") or 0)
                total_time += float(row.get("non_idle_cpu_core_seconds", "0") or 0)
            except ValueError as exc:
                errors.append(f"{path}:bad_numeric:{exc}")
    return user_time, system_time, steal_time, total_time, rows, errors


def read_node_cpu_snapshot(path: Path) -> dict[str, str]:
    with path.open(newline="", errors="replace") as fh:
        reader = csv.DictReader(fh, delimiter="\t")
        for row in reader:
            return dict(row)
    return {}


def diff_node_cpu_snapshots(
    start_path: Path,
    end_path: Path,
) -> tuple[float, float, float, float, int, list[str]]:
    start = read_node_cpu_snapshot(start_path)
    end = read_node_cpu_snapshot(end_path)
    errors = []
    if not start:
        errors.append(f"{start_path}:start_missing:missing start node CPU snapshot")
    if not end:
        errors.append(f"{end_path}:end_missing:missing end node CPU snapshot")
    if errors:
        return math.nan, math.nan, math.nan, math.nan, 0, errors

    for label, row, path in (("start", start, start_path), ("end", end, end_path)):
        status = row.get("status", "")
        if status and status != "ok":
            errors.append(f"{path}:{status}:{row.get('error', '')}")

    try:
        clk = float(start.get("clk_tck", "0") or 0)
        end_clk = float(end.get("clk_tck", "0") or 0)
        if clk <= 0:
            errors.append(f"{start_path}:bad_clk_tck:invalid CLK_TCK")
            clk = 1.0
        if clk != end_clk:
            errors.append(f"{end_path}:clk_tck_changed:CLK_TCK changed between snapshots")

        def delta(name: str) -> float:
            value = float(end.get(name, "0") or 0) - float(start.get(name, "0") or 0)
            if value < 0:
                errors.append(f"{end_path}:negative_delta:{name}")
            return value

        user_jiffies = delta("user_all_jiffies")
        system_jiffies = delta("system_all_jiffies")
        steal_jiffies = delta("steal_jiffies")
        non_idle_jiffies = delta("non_idle_jiffies")
        if not errors and non_idle_jiffies != user_jiffies + system_jiffies + steal_jiffies:
            errors.append(f"{end_path}:non_idle_delta_mismatch")
    except ValueError as exc:
        errors.append(f"{end_path}:bad_numeric:{exc}")
        return math.nan, math.nan, math.nan, math.nan, 1, errors

    if errors:
        return math.nan, math.nan, math.nan, math.nan, 1, errors
    return (
        user_jiffies / clk,
        system_jiffies / clk,
        steal_jiffies / clk,
        non_idle_jiffies / clk,
        1,
        [],
    )


def summarize_node_cpu_accounting(paths: list[Path]) -> tuple[float, float, float, float, int, list[str]]:
    user_time = 0.0
    system_time = 0.0
    steal_time = 0.0
    total_time = 0.0
    row_count = 0
    errors = []
    for path in paths:
        user, system, steal, total, rows, path_errors = read_node_cpu_accounting(path)
        user_time += user
        system_time += system
        steal_time += steal
        total_time += total
        row_count += rows
        errors.extend(path_errors)
    if not paths or errors:
        return math.nan, math.nan, math.nan, math.nan, row_count, errors
    return user_time, system_time, steal_time, total_time, row_count, errors


def find_server_node_cpu_snapshot_pairs(
    stage_root: Path,
    round_name: str,
    measurement_phase: str,
) -> list[tuple[Path, Path]]:
    start_paths = []
    start_paths.extend(stage_root.glob(f"*/{round_name}/server_*/{measurement_phase}_node_cpu_start.tsv"))
    start_paths.extend(stage_root.glob(f"{round_name}/server_*/{measurement_phase}_node_cpu_start.tsv"))
    pairs = []
    for start_path in sorted(dict.fromkeys(start_paths)):
        end_path = start_path.with_name(start_path.name.replace("_start.tsv", "_end.tsv"))
        if end_path.exists():
            pairs.append((start_path, end_path))
    return pairs


def summarize_node_cpu_snapshot_pairs(
    pairs: list[tuple[Path, Path]],
) -> tuple[float, float, float, float, int, list[str]]:
    user_time = 0.0
    system_time = 0.0
    steal_time = 0.0
    total_time = 0.0
    row_count = 0
    errors = []
    for start_path, end_path in pairs:
        user, system, steal, total, rows, path_errors = diff_node_cpu_snapshots(start_path, end_path)
        if not math.isnan(user):
            user_time += user
        if not math.isnan(system):
            system_time += system
        if not math.isnan(steal):
            steal_time += steal
        if not math.isnan(total):
            total_time += total
        row_count += rows
        errors.extend(path_errors)
    if not pairs or errors:
        return math.nan, math.nan, math.nan, math.nan, row_count, errors
    return user_time, system_time, steal_time, total_time, row_count, errors


def summarize_cpu_accounting(paths: list[Path]) -> tuple[float, float, float, int, list[str]]:
    user_time = 0.0
    system_time = 0.0
    total_time = 0.0
    row_count = 0
    errors = []
    for path in paths:
        user, system, total, rows, path_errors = read_cpu_accounting(path)
        user_time += user
        system_time += system
        total_time += total
        row_count += rows
        errors.extend(path_errors)
    if not paths or errors:
        return math.nan, math.nan, math.nan, row_count, errors
    return user_time, system_time, total_time, row_count, errors


def read_nofdb_estimated_phase_cpu_average(
    path: Path,
    phase: str,
    load_duration_sec: float,
    run_duration_sec: float,
    phase_pause_sec: float,
) -> float:
    samples = read_cpu_samples(path)
    if not samples or math.isnan(load_duration_sec) or math.isnan(run_duration_sec):
        return math.nan

    # Current NoFDB raw CPU files cover one combined server lifetime:
    # startup/readiness + load + optional pause + run. They do not contain
    # absolute phase boundaries, so this is a preview estimate anchored at the
    # last collected sample and split by the phase durations reported by YCSB.
    end_ts = float(samples[-1][0])
    run_start_ts = end_ts - run_duration_sec
    load_end_ts = run_start_ts - max(0.0, phase_pause_sec)
    load_start_ts = load_end_ts - load_duration_sec
    if phase == "load":
        return mean_window_cpu(samples, load_start_ts, load_end_ts)
    if phase == "run":
        return mean_window_cpu(samples, run_start_ts, end_ts)
    return math.nan


def read_nofdb_estimated_phase_cpu_time_core_seconds(
    path: Path,
    phase: str,
    load_duration_sec: float,
    run_duration_sec: float,
    phase_pause_sec: float,
) -> float:
    samples = read_cpu_samples(path)
    if not samples or math.isnan(load_duration_sec) or math.isnan(run_duration_sec):
        return math.nan

    end_ts = float(samples[-1][0])
    run_start_ts = end_ts - run_duration_sec
    load_end_ts = run_start_ts - max(0.0, phase_pause_sec)
    load_start_ts = load_end_ts - load_duration_sec
    if phase == "load":
        return integrate_cpu_samples(samples, load_start_ts, load_end_ts)
    if phase == "run":
        return integrate_cpu_samples(samples, run_start_ts, end_ts)
    return math.nan


def find_server_cpu_files(stage_root: Path, round_name: str, measurement_phase: str) -> list[Path]:
    files = []
    files.extend(stage_root.glob(f"*/{round_name}/server_*/{measurement_phase}_process_cpu.csv"))
    files.extend(stage_root.glob(f"{round_name}/server_*/{measurement_phase}_process_cpu.csv"))
    if files:
        return sorted(files)

    # RubbleDB's legacy monitor writes one db_node CPU sample per line.
    files.extend(stage_root.glob(f"*/{round_name}/server_*/monitor-{round_name}.log"))
    files.extend(stage_root.glob(f"{round_name}/server_*/monitor-{round_name}.log"))
    if files:
        return sorted(files)

    files.extend(stage_root.glob(f"*/{round_name}/server_*/monitor-*.log"))
    files.extend(stage_root.glob(f"{round_name}/server_*/monitor-*.log"))
    return sorted(files)


def find_server_cpu_accounting_files(
    stage_root: Path,
    round_name: str,
    measurement_phase: str,
) -> list[Path]:
    files = []
    files.extend(stage_root.glob(f"*/{round_name}/server_*/{measurement_phase}_cpu_accounting.tsv"))
    files.extend(stage_root.glob(f"{round_name}/server_*/{measurement_phase}_cpu_accounting.tsv"))
    files.extend(stage_root.glob(f"*/{round_name}/server_*/cpu_accounting/{measurement_phase}_*_cpu_accounting.tsv"))
    files.extend(stage_root.glob(f"{round_name}/server_*/cpu_accounting/{measurement_phase}_*_cpu_accounting.tsv"))
    files.extend(stage_root.glob(f"*/{round_name}/client/cpu_accounting/{measurement_phase}_*_cpu_accounting.tsv"))
    files.extend(stage_root.glob(f"{round_name}/client/cpu_accounting/{measurement_phase}_*_cpu_accounting.tsv"))
    return sorted(dict.fromkeys(files))


def find_server_node_cpu_files(
    stage_root: Path,
    round_name: str,
    measurement_phase: str,
) -> list[Path]:
    files = []
    files.extend(stage_root.glob(f"*/{round_name}/server_*/{measurement_phase}_node_cpu.tsv"))
    files.extend(stage_root.glob(f"{round_name}/server_*/{measurement_phase}_node_cpu.tsv"))
    files.extend(stage_root.glob(f"*/{round_name}/server_*/node_cpu_accounting/{measurement_phase}_*_node_cpu.tsv"))
    files.extend(stage_root.glob(f"{round_name}/server_*/node_cpu_accounting/{measurement_phase}_*_node_cpu.tsv"))
    files.extend(stage_root.glob(f"*/{round_name}/server_*/node_cpu_accounting/**/{measurement_phase}_*_node_cpu.tsv"))
    files.extend(stage_root.glob(f"{round_name}/server_*/node_cpu_accounting/**/{measurement_phase}_*_node_cpu.tsv"))
    return sorted(dict.fromkeys(files))


def find_nofdb_full_rpc_cpu_files(stage_root: Path, round_name: str) -> list[Path]:
    return sorted(stage_root.glob(f"*/server_*/{round_name}_server_*_cpu.csv"))


def find_nofdb_full_rpc_cpu_accounting_files(
    stage_root: Path,
    round_name: str,
    measurement_phase: str,
) -> list[Path]:
    return sorted(stage_root.glob(f"*/server_*/{round_name}_{measurement_phase}_cpu_accounting.tsv"))


def find_nofdb_full_rpc_node_cpu_files(
    stage_root: Path,
    round_name: str,
    measurement_phase: str,
) -> list[Path]:
    return sorted(stage_root.glob(f"*/server_*/{round_name}_{measurement_phase}_node_cpu.tsv"))


def per_server_cpu_utilization(cpu_values: list[float]) -> float:
    """Return the per-server CPU average for one matrix point."""
    return sum(cpu_values) / len(cpu_values) if cpu_values else math.nan


def pick_ycsb_metrics(client_dir: Path, preferred: str) -> Path:
    candidates = [client_dir / preferred]
    if preferred != "ycsb.out":
        candidates.append(client_dir / "ycsb.out")
    for candidate in candidates:
        if candidate.exists():
            return candidate
    raise FileNotFoundError(f"missing YCSB metrics under {client_dir}")


def metric_policy_for_workload(workload: str) -> tuple[str, str, str]:
    if workload == "random_write":
        return "load", "load.export.log", "INSERT"
    if workload == "random_read":
        return "run", "run.export.log", "READ"
    raise ValueError(f"unknown workload: {workload}")


def source_layout(source: dict[str, str]) -> str:
    return source.get("layout", "combined_phases")


def order_index(order: list[int] | list[str], value: int | str) -> int:
    try:
        return order.index(value)
    except ValueError:
        return len(order)


def split_phase_key(env: dict[str, str]) -> tuple[int, int, int]:
    return (
        to_int(env.get("replication_factor")),
        to_int(env.get("kv_size")),
        to_int(env.get("threads")),
    )


def target_env(env: dict[str, str]) -> bool:
    return (
        to_int(env.get("replication_factor")) in RF_ORDER
        and to_int(env.get("threads")) in THREAD_ORDER
        and to_int(env.get("kv_size")) == TARGET_KV_SIZE
    )


def source_env_matches(source: dict[str, str], env: dict[str, str]) -> bool:
    expected = source.get("env_system", "")
    return not expected or env.get("system", "") == expected


def row_key(row: dict[str, object]) -> tuple[str, str, int, int]:
    return (
        str(row["system"]),
        str(row["workload"]),
        int(row["replication_factor"]),
        int(row["client_threads"]),
    )


def mean(values: list[float]) -> float:
    return sum(values) / len(values)


def maybe_int(field: str, value: float):
    if field in COUNT_FIELDS:
        return int(round(value))
    return value


def cpu_component_status(system: str, present_groups: set[str], cpu_accounting_files: list[Path]) -> str:
    expected = EXPECTED_CPU_COMPONENTS.get(system, set())
    if not expected:
        return "unknown_expected_components"
    if not cpu_accounting_files:
        return "missing_process_accounting"
    missing = sorted(expected - present_groups)
    if missing:
        return "missing_components:" + ",".join(missing)
    return "ok"


def residual_cpu(full_stack_total: float, known_process_total: float) -> tuple[float, float]:
    if math.isnan(full_stack_total) or math.isnan(known_process_total):
        return math.nan, math.nan
    residual = full_stack_total - known_process_total
    ratio = residual / full_stack_total if full_stack_total > 0 else math.nan
    return residual, ratio


def cpu_window_status(full_stack_total: float, residual: float) -> str:
    if math.isnan(full_stack_total) or math.isnan(residual):
        return "ok"
    tolerance = max(
        NEGATIVE_CPU_RESIDUAL_ABS_TOLERANCE,
        NEGATIVE_CPU_RESIDUAL_REL_TOLERANCE * max(full_stack_total, 0.0),
    )
    if residual < -tolerance:
        return "bad_cpu_window"
    return "ok"


def aggregate_repeat_rows(rows: list[dict[str, object]]) -> list[dict[str, object]]:
    grouped: dict[tuple[str, str, int, int], list[dict[str, object]]] = {}
    for row in rows:
        grouped.setdefault(row_key(row), []).append(row)

    aggregated = []
    for key in sorted(grouped):
        group = grouped[key]
        if len(group) == 1:
            row = dict(group[0])
            row["trial_count"] = 1
            aggregated.append(row)
            continue

        row = dict(group[0])
        row["trial_count"] = len(group)
        row["source_run_id"] = ",".join(dict.fromkeys(str(item["source_run_id"]) for item in group))
        row["raw_client_dir"] = ";".join(str(item["raw_client_dir"]) for item in group)
        row["status"] = (
            "ok"
            if all(item["status"] == "ok" for item in group)
            else "usable_non_ok_returns"
        )

        for field in AVERAGED_NUMERIC_FIELDS:
            values = [float(item[field]) for item in group if item.get(field) not in ("", None)]
            if values:
                row[field] = maybe_int(field, mean(values))

        accounting_statuses = list(dict.fromkeys(
            str(item.get("server_cpu_accounting_status", "")) for item in group
            if item.get("server_cpu_accounting_status") not in ("", None)
        ))
        if accounting_statuses:
            row["server_cpu_accounting_status"] = (
                accounting_statuses[0]
                if len(accounting_statuses) == 1
                else ",".join(accounting_statuses)
            )
        node_statuses = list(dict.fromkeys(
            str(item.get("server_node_cpu_accounting_status", "")) for item in group
            if item.get("server_node_cpu_accounting_status") not in ("", None)
        ))
        if node_statuses:
            row["server_node_cpu_accounting_status"] = (
                node_statuses[0]
                if len(node_statuses) == 1
                else ",".join(node_statuses)
            )
        component_statuses = list(dict.fromkeys(
            str(item.get("server_cpu_component_status", "")) for item in group
            if item.get("server_cpu_component_status") not in ("", None)
        ))
        if component_statuses:
            row["server_cpu_component_status"] = (
                component_statuses[0]
                if len(component_statuses) == 1
                else ",".join(component_statuses)
            )

        attempted = float(row["attempted_operations"])
        row["return_failed_percent"] = (
            float(row["return_failed_operations"]) / attempted * 100.0 if attempted else 0.0
        )
        load_attempted = (
            float(row["load_insert_ok_operations"]) + float(row["load_insert_failed_operations"])
        )
        row["load_insert_failed_percent"] = (
            float(row["load_insert_failed_operations"]) / load_attempted * 100.0
            if load_attempted else 0.0
        )
        cpu_util = float(row["server_cpu_utilization_percent"])
        row["cpu_efficiency_kops_per_cpu_percent"] = (
            float(row["throughput_kops"]) / cpu_util if cpu_util else math.nan
        )
        row["server_cpu_file_count"] = sum(int(item["server_cpu_file_count"]) for item in group)
        aggregated.append(row)

    return aggregated


def extract_row(
    source: dict[str, str],
    stage_root: Path,
    env_path: Path,
    workload: str,
    load_env_path: Path | None = None,
) -> dict[str, object]:
    client_dir = env_path.parent
    round_name = client_dir.parent.name
    env = parse_env(env_path)
    load_env_path = load_env_path or env_path
    load_env = parse_env(load_env_path)
    load_client_dir = load_env_path.parent

    measurement_phase, metric_source_file, op_section = metric_policy_for_workload(workload)
    metrics_path = pick_ycsb_metrics(client_dir, metric_source_file)
    load_metrics_path = pick_ycsb_metrics(load_client_dir, "load.export.log")
    metrics = parse_ycsb_export(metrics_path)
    load_metrics = parse_ycsb_export(load_metrics_path)

    raw_workload = env["workload"]
    read_consistency = env.get("read_consistency", load_env.get("read_consistency", ""))
    write_consistency = env.get("write_consistency", load_env.get("write_consistency", ""))
    rubbledb_no_cache_policy = env.get(
        "rubbledb_no_cache_policy",
        load_env.get("rubbledb_no_cache_policy", ""),
    )
    rubbledb_read_fill_cache = env.get(
        "rubbledb_read_fill_cache",
        load_env.get("rubbledb_read_fill_cache", ""),
    )
    operations = to_int(metrics.get((op_section, "Operations")))
    ok_operations = to_int(metrics.get((op_section, "Return=OK")))
    failed_operations = sum(
        to_int(value)
        for (section, metric), value in metrics.items()
        if section == op_section and metric.startswith("Return=") and metric != "Return=OK"
    )
    attempted_operations = ok_operations + failed_operations
    if attempted_operations == 0:
        attempted_operations = operations
    failed_percent = failed_operations / attempted_operations * 100.0 if attempted_operations else 0.0

    load_insert_operations = to_int(load_metrics.get(("INSERT", "Operations")))
    load_insert_ok = to_int(load_metrics.get(("INSERT", "Return=OK")))
    load_insert_failed = sum(
        to_int(value)
        for (section, metric), value in load_metrics.items()
        if section == "INSERT" and metric.startswith("Return=") and metric != "Return=OK"
    )
    load_attempted = load_insert_ok + load_insert_failed
    if load_attempted == 0:
        load_attempted = load_insert_operations
    load_failed_percent = load_insert_failed / load_attempted * 100.0 if load_attempted else 0.0

    throughput_ops = to_float(metrics.get(("OVERALL", "Throughput(ops/sec)")))
    throughput_kops = throughput_ops / 1000.0
    avg_latency_us = to_float(metrics.get((op_section, "AverageLatency(us)")))
    p99_latency_us = to_float(metrics.get((op_section, "99thPercentileLatency(us)")))
    run_time_ms = to_int(metrics.get(("OVERALL", "RunTime(ms)")))

    text_phase_metrics = parse_nofdb_full_rpc_export(metrics_path).get(measurement_phase, {})
    if attempted_operations == 0 and text_phase_metrics.get("operations"):
        operations = to_int(str(text_phase_metrics.get("operations", 0)))
        ok_operations = operations
        failed_operations = 0
        attempted_operations = operations
        failed_percent = 0.0
    if math.isnan(throughput_ops) and text_phase_metrics.get("throughput_kops") is not None:
        throughput_kops = float(text_phase_metrics["throughput_kops"])
        throughput_ops = throughput_kops * 1000.0
    if math.isnan(avg_latency_us) and text_phase_metrics.get("avg_latency_us") is not None:
        avg_latency_us = float(text_phase_metrics["avg_latency_us"])
    if math.isnan(p99_latency_us) and text_phase_metrics.get("p99_latency_us") is not None:
        p99_latency_us = float(text_phase_metrics["p99_latency_us"])
    if run_time_ms == 0 and text_phase_metrics.get("duration_sec") is not None:
        run_time_ms = int(round(float(text_phase_metrics["duration_sec"]) * 1000.0))

    load_text_metrics = parse_nofdb_full_rpc_export(load_metrics_path).get("load", {})
    if load_attempted == 0 and load_text_metrics.get("operations"):
        load_insert_operations = to_int(str(load_text_metrics.get("operations", 0)))
        load_insert_ok = load_insert_operations
        load_insert_failed = 0
        load_attempted = load_insert_operations
        load_failed_percent = 0.0
    cpu_accounting_files = find_server_cpu_accounting_files(stage_root, round_name, measurement_phase)
    cpu_detail = summarize_cpu_accounting_detail(cpu_accounting_files)
    known_process_user_time = float(cpu_detail["user"])
    known_process_system_time = float(cpu_detail["system"])
    known_process_time = float(cpu_detail["total"])
    cpu_accounting_row_count = int(cpu_detail["rows"])
    cpu_accounting_errors = list(cpu_detail["errors"])
    process_groups: dict[str, float] = cpu_detail["groups"]  # type: ignore[assignment]
    process_groups_user: dict[str, float] = cpu_detail["groups_user"]  # type: ignore[assignment]
    process_groups_system: dict[str, float] = cpu_detail["groups_system"]  # type: ignore[assignment]
    present_process_groups: set[str] = cpu_detail["present_groups"]  # type: ignore[assignment]
    component_status = cpu_component_status(
        source["system"],
        present_process_groups,
        cpu_accounting_files,
    )
    node_cpu_files = find_server_node_cpu_files(stage_root, round_name, measurement_phase)
    (
        server_cpu_user_time,
        server_cpu_system_time,
        server_cpu_steal_time,
        server_cpu_time,
        node_cpu_row_count,
        node_cpu_errors,
    ) = summarize_node_cpu_accounting(node_cpu_files)
    node_cpu_snapshot_pairs: list[tuple[Path, Path]] = []
    if not node_cpu_files:
        node_cpu_snapshot_pairs = find_server_node_cpu_snapshot_pairs(
            stage_root,
            round_name,
            measurement_phase,
        )
        (
            server_cpu_user_time,
            server_cpu_system_time,
            server_cpu_steal_time,
            server_cpu_time,
            node_cpu_row_count,
            node_cpu_errors,
        ) = summarize_node_cpu_snapshot_pairs(node_cpu_snapshot_pairs)
    if not node_cpu_files:
        node_cpu_status = (
            "ok" if node_cpu_snapshot_pairs and not node_cpu_errors
            else "bad_node_cpu" if node_cpu_snapshot_pairs
            else "missing_node_cpu"
        )
    elif node_cpu_errors:
        node_cpu_status = "bad_node_cpu"
    else:
        node_cpu_status = "ok"
    if source["system"] == "rubbledb" and cpu_accounting_files:
        # RubbleDB's Java Replicator runs on the client/replicator node, so
        # client-node /proc/stat cannot be used without also counting YCSB.
        # Add only the Replicator process CPU to the measured server-node
        # full-stack total.
        replicator_user_time = process_groups_user.get("replication_runtime_process", 0.0)
        replicator_system_time = process_groups_system.get("replication_runtime_process", 0.0)
        replicator_time = process_groups.get("replication_runtime_process", 0.0)
        if not math.isnan(server_cpu_user_time):
            server_cpu_user_time += replicator_user_time
        if not math.isnan(server_cpu_system_time):
            server_cpu_system_time += replicator_system_time
        if not math.isnan(server_cpu_time):
            server_cpu_time += replicator_time
    kernel_residual, kernel_residual_ratio = residual_cpu(server_cpu_time, known_process_time)
    cpu_window_gate = cpu_window_status(server_cpu_time, kernel_residual)
    cpu_files = find_server_cpu_files(stage_root, round_name, measurement_phase)
    cpu_values = [read_cpu_average(path) for path in cpu_files]
    cpu_values = [value for value in cpu_values if not math.isnan(value)]
    if not cpu_accounting_files:
        known_process_user_time = math.nan
        known_process_system_time = math.nan
        known_process_time = math.nan
        cpu_accounting_status = "missing"
        cpu_accounting_process_count = 0
    elif cpu_accounting_errors:
        cpu_accounting_status = "bad_cpu_accounting"
        cpu_accounting_process_count = cpu_accounting_row_count
    else:
        cpu_accounting_status = "ok"
        cpu_accounting_process_count = cpu_accounting_row_count
    server_cpu_util = per_server_cpu_utilization(cpu_values)
    cpu_efficiency = (
        throughput_kops / server_cpu_util
        if server_cpu_util and not math.isnan(server_cpu_util)
        else math.nan
    )

    record_count = to_int(env.get("record_count"))
    operation_count = to_int(env.get("operation_count"))
    load_record_count = to_int(load_env.get("record_count"), record_count)
    expected_operations = record_count if workload == "random_write" else operation_count
    load_complete = load_insert_ok == load_record_count and load_insert_failed == 0
    low_non_ok_read_rate = (
        workload == "random_read"
        and failed_operations > 0
        and failed_operations / attempted_operations <= USABLE_NON_OK_RETURN_THRESHOLD
        and attempted_operations == expected_operations
        and load_complete
    )

    status = "ok"
    if attempted_operations != expected_operations:
        status = "incomplete_operations"
    if failed_operations:
        status = "usable_non_ok_returns" if low_non_ok_read_rate else "non_ok_returns"
    if not load_complete:
        status = "bad_load_returns"
    if read_consistency != EXPECTED_READ_CONSISTENCY or write_consistency != EXPECTED_WRITE_CONSISTENCY:
        status = "wrong_consistency"
    if cpu_accounting_errors:
        status = "bad_cpu_accounting"
    if component_status != "ok":
        status = "missing_cpu_components"
    if node_cpu_status != "ok":
        status = node_cpu_status
    if cpu_window_gate != "ok":
        status = cpu_window_gate
    if not cpu_values and not cpu_accounting_files:
        status = "missing_cpu"
    if source["system"] == "rubbledb" and (
        rubbledb_no_cache_policy != EXPECTED_RUBBLEDB_NO_CACHE_POLICY
        or rubbledb_read_fill_cache != EXPECTED_RUBBLEDB_READ_FILL_CACHE
    ):
        status = "stale_rubbledb_cache_policy"

    return {
        "system": source["system"],
        "source_run_id": source["source_run_id"],
        "trial_count": 1,
        "workload": workload,
        "raw_workload": raw_workload,
        "measurement_phase": measurement_phase,
        "metric_source_file": metrics_path.name,
        "operation_section": op_section,
        "replication_factor": to_int(env.get("replication_factor")),
        "kv_size": to_int(env.get("kv_size")),
        "client_threads": to_int(env.get("threads")),
        "record_count": record_count,
        "operation_count": operation_count,
        "read_consistency": read_consistency,
        "write_consistency": write_consistency,
        "rubbledb_no_cache_policy": rubbledb_no_cache_policy,
        "rubbledb_read_fill_cache": rubbledb_read_fill_cache,
        "operations": operations,
        "attempted_operations": attempted_operations,
        "return_ok_operations": ok_operations,
        "return_failed_operations": failed_operations,
        "return_failed_percent": failed_percent,
        "load_insert_ok_operations": load_insert_ok,
        "load_insert_failed_operations": load_insert_failed,
        "load_insert_failed_percent": load_failed_percent,
        "throughput_ops_per_sec": throughput_ops,
        "throughput_kops": throughput_kops,
        "avg_latency_us": avg_latency_us,
        "p99_latency_us": p99_latency_us,
        "server_cpu_utilization_percent": server_cpu_util,
        "server_cpu_user_time_core_seconds": server_cpu_user_time,
        "server_cpu_system_time_core_seconds": server_cpu_system_time,
        "server_cpu_steal_time_core_seconds": server_cpu_steal_time,
        "server_cpu_time_core_seconds": server_cpu_time,
        "known_process_cpu_user_time_core_seconds": known_process_user_time,
        "known_process_cpu_system_time_core_seconds": known_process_system_time,
        "known_process_cpu_time_core_seconds": known_process_time,
        "kv_server_process_cpu_core_seconds": process_groups.get("kv_server_process", 0.0),
        "storage_runtime_process_cpu_core_seconds": process_groups.get("storage_runtime_process", 0.0),
        "replication_runtime_process_cpu_core_seconds": process_groups.get("replication_runtime_process", 0.0),
        "kernel_path_residual_cpu_core_seconds": kernel_residual,
        "kernel_path_residual_ratio": kernel_residual_ratio,
        "cpu_efficiency_kops_per_cpu_percent": cpu_efficiency,
        "run_time_ms": run_time_ms,
        "server_cpu_file_count": len(cpu_accounting_files) if cpu_accounting_files else len(cpu_values),
        "server_cpu_accounting_process_count": cpu_accounting_process_count,
        "server_cpu_accounting_status": cpu_accounting_status,
        "server_node_cpu_file_count": len(node_cpu_files) if node_cpu_files else node_cpu_row_count,
        "server_node_cpu_accounting_status": node_cpu_status,
        "server_cpu_component_status": component_status,
        "status": status,
        "raw_client_dir": str(client_dir),
    }


def collect_combined_phase_rows(
    source: dict[str, str],
    stage_root: Path,
    env_paths: list[Path],
) -> list[dict[str, object]]:
    source_rows = []
    for env_path in env_paths:
        env = parse_env(env_path)
        if not source_env_matches(source, env):
            continue
        if env.get("workload") != "random_read":
            continue
        if not target_env(env):
            continue
        source_rows.append(extract_row(source, stage_root, env_path, "random_read"))
        source_rows.append(extract_row(source, stage_root, env_path, "random_write"))
    return source_rows


def collect_split_phase_rows(
    source: dict[str, str],
    stage_root: Path,
    env_paths: list[Path],
) -> list[dict[str, object]]:
    phase_envs: dict[tuple[int, int, int], dict[str, Path]] = {}
    for env_path in env_paths:
        env = parse_env(env_path)
        if not source_env_matches(source, env):
            continue
        phase = env.get("phase", "")
        if phase not in {"load", "run"}:
            continue
        raw_workload = env.get("workload", "")
        if phase == "load" and raw_workload not in {"random_write", "random_read"}:
            continue
        if phase == "run" and raw_workload != "random_read":
            continue
        if not target_env(env):
            continue
        phase_envs.setdefault(split_phase_key(env), {})[phase] = env_path

    source_rows = []
    for key in sorted(phase_envs):
        phases = phase_envs[key]
        load_env_path = phases.get("load")
        run_env_path = phases.get("run")
        if load_env_path:
            source_rows.append(
                extract_row(source, stage_root, load_env_path, "random_write", load_env_path)
            )
        if run_env_path:
            source_rows.append(
                extract_row(source, stage_root, run_env_path, "random_read", load_env_path)
            )
    return source_rows


def extract_nofdb_full_rpc_row(
    source: dict[str, str],
    stage_root: Path,
    export_path: Path,
    workload: str,
) -> dict[str, object]:
    stem = export_path.name.removesuffix(".export.log")
    meta_path = export_path.with_name(f"{stem}.meta")
    spec_path = export_path.with_name(f"{stem}.spec")
    meta = parse_nofdb_kv_file(meta_path) if meta_path.exists() else {}
    spec = parse_nofdb_kv_file(spec_path) if spec_path.exists() else {}
    parsed = parse_nofdb_full_rpc_export(export_path)
    phase, op_section = NOFDB_FULL_RPC_PHASES[workload]
    phase_metrics = parsed[phase]

    record_count = to_int(meta.get("recordcount", spec.get("recordcount")))
    operation_count = to_int(meta.get("operationcount", spec.get("operationcount")))
    operations = to_int(str(phase_metrics.get("operations", 0)))
    reported_operations = to_int(str(phase_metrics.get("reported_operations", operations)))
    throughput_kops = float(phase_metrics.get("throughput_kops", math.nan))
    avg_latency = float(phase_metrics.get("avg_latency_us", math.nan))
    p99_latency = float(phase_metrics.get("p99_latency_us", math.nan))
    owner_threads = to_int(meta.get("owner_threads_per_server"), 1)
    global_owner_count = to_int(meta.get("global_owner_count"))
    replication_factor = to_int(meta.get("replication_factor"))
    if replication_factor == 0 and owner_threads:
        replication_factor = global_owner_count // owner_threads
    if replication_factor == 0:
        replication_factor = int(source.get("replication_factor", 3))

    cpu_files = find_nofdb_full_rpc_cpu_files(stage_root, stem)
    load_duration_sec = float(parsed["load"].get("duration_sec", math.nan))
    run_duration_sec = float(parsed["run"].get("duration_sec", math.nan))
    phase_pause_sec = to_float(meta.get("phase_pause_seconds", spec.get("phase_pause_seconds", "0")))
    if math.isnan(phase_pause_sec):
        phase_pause_sec = 0.0
    cpu_accounting_files = find_nofdb_full_rpc_cpu_accounting_files(stage_root, stem, phase)
    cpu_detail = summarize_cpu_accounting_detail(cpu_accounting_files)
    known_process_user_time = float(cpu_detail["user"])
    known_process_system_time = float(cpu_detail["system"])
    known_process_time = float(cpu_detail["total"])
    cpu_accounting_row_count = int(cpu_detail["rows"])
    cpu_accounting_errors = list(cpu_detail["errors"])
    process_groups: dict[str, float] = cpu_detail["groups"]  # type: ignore[assignment]
    present_process_groups: set[str] = cpu_detail["present_groups"]  # type: ignore[assignment]
    component_status = cpu_component_status(
        source["system"],
        present_process_groups,
        cpu_accounting_files,
    )
    node_cpu_files = find_nofdb_full_rpc_node_cpu_files(stage_root, stem, phase)
    (
        server_cpu_user_time,
        server_cpu_system_time,
        server_cpu_steal_time,
        server_cpu_time,
        node_cpu_row_count,
        node_cpu_errors,
    ) = summarize_node_cpu_accounting(node_cpu_files)
    if not node_cpu_files:
        node_cpu_status = "missing_node_cpu"
    elif node_cpu_errors:
        node_cpu_status = "bad_node_cpu"
    else:
        node_cpu_status = "ok"
    kernel_residual, kernel_residual_ratio = residual_cpu(server_cpu_time, known_process_time)
    cpu_window_gate = cpu_window_status(server_cpu_time, kernel_residual)
    cpu_values = [
        read_nofdb_estimated_phase_cpu_average(
            path,
            phase,
            load_duration_sec,
            run_duration_sec,
            phase_pause_sec,
        )
        for path in cpu_files
    ]
    cpu_values = [value for value in cpu_values if not math.isnan(value)]
    if not cpu_accounting_files:
        known_process_user_time = math.nan
        known_process_system_time = math.nan
        known_process_time = math.nan
        cpu_time_values = [
            read_nofdb_estimated_phase_cpu_time_core_seconds(
                path,
                phase,
                load_duration_sec,
                run_duration_sec,
                phase_pause_sec,
            )
            for path in cpu_files
        ]
        cpu_time_values = [value for value in cpu_time_values if not math.isnan(value)]
        if not node_cpu_files:
            server_cpu_user_time = math.nan
            server_cpu_system_time = math.nan
            server_cpu_steal_time = math.nan
            server_cpu_time = sum(cpu_time_values) if cpu_time_values else math.nan
        cpu_accounting_status = "preview_estimated_cpu" if cpu_time_values else "preview_missing_cpu"
        cpu_accounting_process_count = 0
    elif cpu_accounting_errors:
        cpu_accounting_status = "bad_cpu_accounting"
        cpu_accounting_process_count = cpu_accounting_row_count
    else:
        cpu_accounting_status = "ok"
        cpu_accounting_process_count = cpu_accounting_row_count
    server_cpu_util = per_server_cpu_utilization(cpu_values)
    cpu_efficiency = (
        throughput_kops / server_cpu_util
        if server_cpu_util and not math.isnan(server_cpu_util)
        else math.nan
    )

    expected_operations = record_count if workload == "random_write" else operation_count
    status = "ok"
    if not node_cpu_files and not cpu_accounting_files:
        status = "preview_estimated_cpu" if not math.isnan(server_cpu_time) else "preview_missing_cpu"
    if cpu_accounting_errors:
        status = "bad_cpu_accounting"
    if component_status != "ok":
        status = "missing_cpu_components"
    if node_cpu_status != "ok" and status == "ok":
        status = node_cpu_status
    if cpu_window_gate != "ok" and status == "ok":
        status = cpu_window_gate
    if operations != expected_operations:
        status = "incomplete_operations"

    duration_sec = float(phase_metrics.get("duration_sec", math.nan))

    return {
        "system": source["system"],
        "source_run_id": source["source_run_id"],
        "trial_count": 1,
        "workload": workload,
        "raw_workload": "random_read",
        "measurement_phase": phase,
        "metric_source_file": export_path.name,
        "operation_section": op_section,
        "replication_factor": replication_factor,
        "kv_size": TARGET_KV_SIZE,
        "client_threads": to_int(meta.get("client_threads")),
        "record_count": record_count,
        "operation_count": operation_count,
        "read_consistency": EXPECTED_READ_CONSISTENCY,
        "write_consistency": EXPECTED_WRITE_CONSISTENCY,
        "operations": operations,
        "attempted_operations": operations,
        "return_ok_operations": reported_operations,
        "return_failed_operations": max(0, operations - reported_operations),
        "return_failed_percent": (
            max(0, operations - reported_operations) / operations * 100.0
            if operations else 0.0
        ),
        "load_insert_ok_operations": record_count,
        "load_insert_failed_operations": 0,
        "load_insert_failed_percent": 0.0,
        "throughput_ops_per_sec": throughput_kops * 1000.0,
        "throughput_kops": throughput_kops,
        "avg_latency_us": avg_latency,
        "p99_latency_us": p99_latency,
        "server_cpu_utilization_percent": server_cpu_util,
        "server_cpu_user_time_core_seconds": server_cpu_user_time,
        "server_cpu_system_time_core_seconds": server_cpu_system_time,
        "server_cpu_steal_time_core_seconds": server_cpu_steal_time,
        "server_cpu_time_core_seconds": server_cpu_time,
        "known_process_cpu_user_time_core_seconds": known_process_user_time,
        "known_process_cpu_system_time_core_seconds": known_process_system_time,
        "known_process_cpu_time_core_seconds": known_process_time,
        "kv_server_process_cpu_core_seconds": process_groups.get("kv_server_process", 0.0),
        "storage_runtime_process_cpu_core_seconds": process_groups.get("storage_runtime_process", 0.0),
        "replication_runtime_process_cpu_core_seconds": process_groups.get("replication_runtime_process", 0.0),
        "kernel_path_residual_cpu_core_seconds": kernel_residual,
        "kernel_path_residual_ratio": kernel_residual_ratio,
        "cpu_efficiency_kops_per_cpu_percent": cpu_efficiency,
        "run_time_ms": int(round(duration_sec * 1000.0)) if not math.isnan(duration_sec) else 0,
        "server_cpu_file_count": len(cpu_accounting_files) if cpu_accounting_files else len(cpu_values),
        "server_cpu_accounting_process_count": cpu_accounting_process_count,
        "server_cpu_accounting_status": cpu_accounting_status,
        "server_node_cpu_file_count": len(node_cpu_files) if node_cpu_files else node_cpu_row_count,
        "server_node_cpu_accounting_status": node_cpu_status,
        "server_cpu_component_status": component_status,
        "status": status,
        "raw_client_dir": str(export_path.parent),
    }


def collect_nofdb_full_rpc_rows(source: dict[str, str], stage_root: Path) -> list[dict[str, object]]:
    transport = source["transport"]
    export_paths = sorted(stage_root.glob(f"*/client/{transport}_load_run_*ct_*owners_*rec_*ops.export.log"))
    rows = []
    for export_path in export_paths:
        rows.append(extract_nofdb_full_rpc_row(source, stage_root, export_path, "random_write"))
        rows.append(extract_nofdb_full_rpc_row(source, stage_root, export_path, "random_read"))
    return [
        row for row in rows
        if int(row["client_threads"]) in THREAD_ORDER and int(row["replication_factor"]) in RF_ORDER
    ]


def collect_source_rows(source: dict[str, str], stage_root: Path) -> list[dict[str, object]]:
    env_paths = sorted(stage_root.glob("*/**/client*/round.env"))
    layout = source_layout(source)
    if layout == "nofdb_full_rpc_text":
        return collect_nofdb_full_rpc_rows(source, stage_root)
    if layout == "combined_phases":
        return collect_combined_phase_rows(source, stage_root, env_paths)
    if layout == "split_phases":
        return collect_split_phase_rows(source, stage_root, env_paths)
    raise ValueError(f"unknown source layout for {source['system']}: {layout}")


def collect_rows(raw_root: Path, sources: list[dict[str, str]]) -> tuple[list[dict[str, object]], list[dict[str, object]]]:
    rows = []
    manifest = []
    for source in sources:
        stage_root = raw_root / source["source_run_id"] / source["stage"]
        remote_stage_root = raw_root / source["source_run_id"] / "remote_outputs" / source["stage"]
        if (
            remote_stage_root.exists()
            and not list(stage_root.glob("*/**/client*/round.env"))
            and list(remote_stage_root.glob("*/**/client*/round.env"))
        ):
            stage_root = remote_stage_root
        source_rows = collect_source_rows(source, stage_root)
        rows.extend(row for row in source_rows if row["status"] in PAPER_TABLE_STATUSES)
        ok_points = sum(1 for row in source_rows if row["status"] in USABLE_STATUSES)
        preview_points = sum(1 for row in source_rows if row["status"] in PREVIEW_STATUSES)
        included_points = ok_points + preview_points
        manifest.append({
            "system": source["system"],
            "source_run_id": source["source_run_id"],
            "stage": source["stage"],
            "layout": source_layout(source),
            "raw_root": str(stage_root),
            "points": len(source_rows),
            "ok_points": ok_points,
            "preview_points": preview_points,
            "status": (
                "plot_ready" if source_rows and ok_points == len(source_rows)
                else "preview_only" if source_rows and included_points == len(source_rows)
                else "needs_review"
            ),
            "notes": source["notes"],
        })

    rows = aggregate_repeat_rows(rows)
    system_order = []
    for source in sources:
        if source["system"] not in system_order:
            system_order.append(source["system"])
    order = {name: idx for idx, name in enumerate(system_order)}
    rows.sort(key=lambda row: (
        order.get(str(row["system"]), 99),
        order_index(WORKLOAD_ORDER, str(row["workload"])),
        int(row["replication_factor"]),
        order_index(THREAD_ORDER, int(row["client_threads"])),
    ))
    return rows, manifest


def write_tsv(path: Path, rows: list[dict[str, object]], fieldnames: list[str] | None = None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    if not rows:
        path.write_text("")
        return
    if fieldnames is None:
        fieldnames = []
        for row in rows:
            for key in row.keys():
                if key not in fieldnames:
                    fieldnames.append(key)
    with path.open("w", newline="") as fh:
        writer = csv.DictWriter(
            fh,
            fieldnames=fieldnames,
            delimiter="\t",
            lineterminator="\n",
        )
        writer.writeheader()
        writer.writerows(rows)


def write_readme(path: Path, rows: list[dict[str, object]], manifest: list[dict[str, object]]) -> None:
    systems = ", ".join(dict.fromkeys(row["system"] for row in manifest))
    ok_rows = sum(1 for row in rows if row["status"] in USABLE_STATUSES)
    text = f"""# Paper-Current Data

This directory is the canonical plotting input for experiment 04.

Current included systems: {systems}.

Generated files:

| File | Purpose |
| --- | --- |
| `metrics.tsv` | One plot-ready row per system/workload/RF/thread point after repeat aggregation. |
| `source_manifest.tsv` | Raw run ids and extraction status for included systems. |
| `validation_summary.md` | Completeness summary for the current extraction. |

Metric policy:

- `random_write` is measured by the YCSB load phase: throughput and latency come from `load.export.log` section `INSERT`.
- `random_read` is measured by the YCSB run phase: throughput and latency come from `run.export.log` section `READ`.
- `server_cpu_utilization_percent` keeps the legacy per-server average process CPU percentage for traceability.
- `server_cpu_user_time_core_seconds`, `server_cpu_system_time_core_seconds`, `server_cpu_steal_time_core_seconds`, and `server_cpu_time_core_seconds` are read from node-level `/proc/stat` start/end accounting when `*_node_cpu.tsv` files are present. The total is full-stack non-idle CPU, summed across measured server/storage nodes.
- `known_process_cpu_*` and `*_process_cpu_core_seconds` fields come from exact `/proc/<pid>/task/*/stat` start/end accounting. They are component breakdown fields, not the final full-stack total.
- `kernel_path_residual_cpu_core_seconds` is `server_cpu_time_core_seconds - known_process_cpu_time_core_seconds` and remains visible for auditability.
- `server_cpu_accounting_process_count`, `server_cpu_accounting_status`, `server_node_cpu_file_count`, `server_node_cpu_accounting_status`, and `server_cpu_component_status` record whether the full-stack and process/component accounting gates passed.
- Legacy CPU CSV or RubbleDB monitor logs are fallback-only inputs for old raw data. Rows without valid node CPU or required process components are excluded from `metrics.tsv`.
- CPU efficiency is retained as `throughput_kops / server_cpu_utilization_percent` for legacy inspection; the plotted CPU row uses `server_cpu_time_core_seconds`.
- The active data scale is `recordcount = operationcount = 1000000` for every thread count.
- The active thread sweep is `1, 2, 4, 8, 16`; intermediate thread rows from older exploratory runs are intentionally excluded from the paper matrix.
- The formal paper matrix should use three independent trials per point. `metrics.tsv` stores the mean row and records the number of contributing trials in `trial_count`.
- The paper consistency policy is `read=ONE` and `write=ALL`.
- RubbleDB rows must record `rubbledb_no_cache_policy=1` and `rubbledb_read_fill_cache=0`; older cache-audit data is excluded from `metrics.tsv`.
- Rows with status `preview_missing_cpu` or `preview_estimated_cpu` are reported
  in `source_manifest.tsv` and `validation_summary.md`, but are excluded from
  `metrics.tsv`.

Do not plot directly from raw run directories. Plotting code should consume `metrics.tsv` only, so RubbleDB and NoFDB can be added later by appending rows with the same schema.

Extraction status: {ok_rows}/{len(rows)} points are plot-ready.
"""
    path.write_text(text)


def write_validation(path: Path, rows: list[dict[str, object]], manifest: list[dict[str, object]]) -> None:
    lines = ["# Validation Summary", ""]
    for source in manifest:
        lines.append(f"## {source['system']}")
        lines.append("")
        lines.append(f"- Source run: `{source['source_run_id']}`")
        lines.append(f"- Stage: `{source['stage']}`")
        preview_points = int(source.get("preview_points", 0))
        lines.append(
            f"- Points: {source['ok_points']}/{source['points']} plot-ready"
            + (f"; {preview_points} preview-only" if preview_points else "")
        )
        if source["ok_points"] + preview_points != source["points"]:
            lines.append(
                "- Non-plot-ready rows from this source are excluded from "
                "`metrics.tsv`; later sources may fill the same matrix point."
            )
        if preview_points:
            lines.append(
                "- Preview-only rows are excluded from `metrics.tsv`; retest "
                "with node-level full-stack CPU accounting before paper use."
            )
        lines.append("")

        system_rows = [row for row in rows if row["system"] == source["system"]]
        lines.append("Combined system coverage:")
        seen = {
            (row["workload"], int(row["replication_factor"]), int(row["client_threads"]))
            for row in system_rows
        }
        missing = []
        for workload in WORKLOAD_ORDER:
            for rf in RF_ORDER:
                for threads in THREAD_ORDER:
                    if (workload, rf, threads) not in seen:
                        missing.append((workload, rf, threads))
        if missing:
            lines.append("Missing points:")
            lines.extend(f"- {workload}, RF={rf}, threads={threads}" for workload, rf, threads in missing)
        else:
            lines.append("No missing workload/RF/thread points.")
        lines.append("")

        trial_counts = sorted({int(row.get("trial_count", 1)) for row in system_rows})
        if trial_counts:
            lines.append("Trial aggregation:")
            lines.append(f"- `trial_count` values present: {', '.join(str(value) for value in trial_counts)}")
            lines.append("")

        wrong_consistency = [row for row in system_rows if row["status"] == "wrong_consistency"]
        if wrong_consistency:
            combos = sorted({
                (row["read_consistency"], row["write_consistency"])
                for row in wrong_consistency
            })
            combo_text = ", ".join(f"read={read}/write={write}" for read, write in combos)
            lines.append("Consistency mismatch:")
            lines.append(
                f"- {len(wrong_consistency)} rows use {combo_text}; expected "
                f"read={EXPECTED_READ_CONSISTENCY}/write={EXPECTED_WRITE_CONSISTENCY}."
            )
            lines.append("")

        bad = [
            row for row in system_rows
            if row["status"] not in PAPER_TABLE_STATUSES and row["status"] != "wrong_consistency"
        ]
        if bad:
            lines.append("Rows needing review:")
            for row in bad:
                lines.append(
                    f"- {row['workload']}, RF={row['replication_factor']}, "
                    f"threads={row['client_threads']}: {row['status']}"
                )
            lines.append("")
        usable_non_ok = [row for row in system_rows if row["status"] == "usable_non_ok_returns"]
        if usable_non_ok:
            lines.append("Plot-ready rows with non-OK return notes:")
            for row in usable_non_ok:
                lines.append(
                    f"- {row['workload']}, RF={row['replication_factor']}, "
                    f"threads={row['client_threads']}: "
                    f"{row['return_failed_operations']} non-OK returns "
                    f"({float(row['return_failed_percent']):.4f}%)"
                )
            lines.append("")
    path.write_text("\n".join(lines) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw-root", type=Path, default=repo_root() / "data/evaluation/04_overall_performance/raw")
    parser.add_argument("--output-dir", type=Path, default=repo_root() / "data/evaluation/04_overall_performance/paper_current")
    parser.add_argument(
        "--baseline-run-id",
        action="append",
        default=[],
        help=(
            "Use a raw run id that contains Cassandra, DEPART, and RubbleDB. "
            "Repeat this option for multiple trials; rows with the same "
            "system/workload/RF/thread key are averaged."
        ),
    )
    parser.add_argument(
        "--include-rubbledb-run-id",
        action="append",
        default=[],
        help="Append a RubbleDB split-phase raw run id from stage rubbledb_baseline.",
    )
    parser.add_argument(
        "--include-nofdb-full-rpc-tcp-run-id",
        action="append",
        default=[],
        help=(
            "Append a NoFDB full-RPC TCP raw run id. The run must contain "
            f"{NOFDB_FULL_RPC_STAGE}/<client>/client/*export.log."
        ),
    )
    parser.add_argument(
        "--include-nofdb-full-rpc-rdma-run-id",
        action="append",
        default=[],
        help=(
            "Append a NoFDB full-RPC RDMA raw run id. The run must contain "
            f"{NOFDB_FULL_RPC_STAGE}/<client>/client/*export.log."
        ),
    )
    parser.add_argument(
        "--include-brpc-rocksdb-rdma-run-id",
        action="append",
        default=[],
        help="Append a bRPC+RocksDB RDMA raw run id from stage brpc_rocksdb_variants.",
    )
    parser.add_argument(
        "--include-brpc-rocksdb-blobfs-rep-bdev-rdma-run-id",
        action="append",
        default=[],
        help="Append a bRPC+RocksDB+BlobFS+rep-bdev RDMA raw run id from stage brpc_rocksdb_variants.",
    )
    parser.add_argument(
        "--include-brpc-rocksdb-ext4-rep-bdev-rdma-run-id",
        action="append",
        default=[],
        help="Append a bRPC+RocksDB+ext4+rep-bdev RDMA raw run id from stage brpc_rocksdb_variants.",
    )
    args = parser.parse_args()

    sources = []
    if args.baseline_run_id:
        for run_id in args.baseline_run_id:
            for system, stage, layout in BASELINE_STAGE_SPECS:
                sources.append({
                    "system": system,
                    "source_run_id": run_id,
                    "stage": stage,
                    "layout": layout,
                    "notes": (
                        "Fixed-total-1M anchor-thread baseline trial. "
                        "Repeated trials are averaged by system/workload/RF/thread."
                    ),
                })
    else:
        sources = [dict(source) for source in DEFAULT_SOURCES]

    for run_id in args.include_rubbledb_run_id:
        sources.append({
            "system": "rubbledb",
            "source_run_id": run_id,
            "stage": "rubbledb_baseline",
            "layout": "split_phases",
            "notes": "RubbleDB split-phase collection: load supplies random_write and run supplies random_read.",
        })

    for run_id in args.include_nofdb_full_rpc_tcp_run_id:
        sources.append({
            "system": "nofdb_tcp",
            "source_run_id": run_id,
            "stage": NOFDB_FULL_RPC_STAGE,
            "layout": "nofdb_full_rpc_text",
            "transport": "tcp",
            "notes": (
                "NoFDB full-RPC TCP import. Throughput and p99 latency are "
                "parsed from text exports. Exact phase CPU accounting is used "
                "when *_cpu_accounting.tsv files are present; otherwise the row "
                "remains a preview estimated from legacy CPU CSVs."
            ),
        })

    for run_id in args.include_nofdb_full_rpc_rdma_run_id:
        sources.append({
            "system": "nofdb_rdma",
            "source_run_id": run_id,
            "stage": NOFDB_FULL_RPC_STAGE,
            "layout": "nofdb_full_rpc_text",
            "transport": "rdma",
            "notes": (
                "NoFDB full-RPC RDMA import. Throughput and p99 latency are "
                "parsed from text exports. Exact phase CPU accounting is used "
                "when *_cpu_accounting.tsv files are present; otherwise the row "
                "remains a preview estimated from legacy CPU CSVs."
            ),
        })

    for run_id in args.include_brpc_rocksdb_rdma_run_id:
        sources.append({
            "system": "brpc_rocksdb_rdma",
            "env_system": "brpc_rocksdb_rdma",
            "source_run_id": run_id,
            "stage": BRPC_ROCKSDB_VARIANTS_STAGE,
            "layout": "split_phases",
            "notes": "bRPC+RocksDB RDMA with upstream Apache bRPC 1.11.0 and server-side RPC replication.",
        })

    for run_id in args.include_brpc_rocksdb_blobfs_rep_bdev_rdma_run_id:
        sources.append({
            "system": "brpc_rocksdb_blobfs_rep_bdev_rdma",
            "env_system": "brpc_rocksdb_blobfs_rep_bdev_rdma",
            "source_run_id": run_id,
            "stage": BRPC_ROCKSDB_VARIANTS_STAGE,
            "layout": "split_phases",
            "notes": "bRPC+RocksDB+BlobFS+rep-bdev RDMA with storage-layer replication.",
        })

    for run_id in args.include_brpc_rocksdb_ext4_rep_bdev_rdma_run_id:
        sources.append({
            "system": "brpc_rocksdb_ext4_rep_bdev_rdma",
            "env_system": "brpc_rocksdb_ext4_rep_bdev_rdma",
            "source_run_id": run_id,
            "stage": BRPC_ROCKSDB_VARIANTS_STAGE,
            "layout": "split_phases",
            "notes": "bRPC+RocksDB+ext4+rep-bdev RDMA with storage-layer replication.",
        })

    rows, manifest = collect_rows(args.raw_root, sources)
    write_tsv(args.output_dir / "metrics.tsv", rows, FIELDNAMES)
    write_tsv(args.output_dir / "source_manifest.tsv", manifest)
    write_readme(args.output_dir / "README.md", rows, manifest)
    write_validation(args.output_dir / "validation_summary.md", rows, manifest)
    print(f"wrote {len(rows)} rows to {args.output_dir / 'metrics.tsv'}")


if __name__ == "__main__":
    main()

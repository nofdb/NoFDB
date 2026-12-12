#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import math
from dataclasses import dataclass
from pathlib import Path


@dataclass
class CpuTotals:
    user: float = 0.0
    system: float = 0.0
    steal: float = 0.0
    total: float = 0.0
    wall_seconds: float = 0.0
    files: int = 0
    rows: int = 0
    server_count: int = 0
    source: str = "missing"
    status: str = "missing"
    detail: str = ""


def read_rows(path: Path) -> list[dict[str, str]]:
    with path.open(newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle, delimiter="\t"))


def parse_float(row: dict[str, str], key: str) -> float:
    value = row.get(key, "")
    if value in {"", "NA", "nan", "-nan"}:
        return math.nan
    try:
        return float(value)
    except ValueError:
        return math.nan


def finite_or_zero(value: float) -> float:
    return value if math.isfinite(value) else 0.0


def add_cpu_file(totals: CpuTotals, path: Path, source: str, *, count_as_server: bool = True) -> None:
    rows = read_rows(path)
    if not rows:
        totals.detail = append_detail(totals.detail, f"empty:{path}")
        totals.status = "warn" if totals.files else "missing"
        return

    max_duration = 0.0
    for row in rows:
        status = row.get("status", "")
        if status and status != "ok":
            totals.status = "warn"
            totals.detail = append_detail(totals.detail, f"{status}:{path}")

        user = finite_or_zero(parse_float(row, "user_cpu_core_seconds"))
        system = finite_or_zero(parse_float(row, "system_cpu_core_seconds"))
        steal = finite_or_zero(parse_float(row, "steal_cpu_core_seconds"))
        total = parse_float(row, "non_idle_cpu_core_seconds")
        if not math.isfinite(total):
            total = parse_float(row, "cpu_core_seconds")
        if not math.isfinite(total):
            total = user + system + steal

        totals.user += user
        totals.system += system
        totals.steal += steal
        totals.total += finite_or_zero(total)
        totals.rows += 1

        start_ns = parse_float(row, "start_timestamp_epoch_ns")
        end_ns = parse_float(row, "end_timestamp_epoch_ns")
        if math.isfinite(start_ns) and math.isfinite(end_ns) and end_ns > start_ns:
            max_duration = max(max_duration, (end_ns - start_ns) / 1_000_000_000.0)

    totals.wall_seconds = max(totals.wall_seconds, max_duration)
    totals.files += 1
    if count_as_server:
        totals.server_count += 1
    totals.source = source if totals.source == "missing" else f"{totals.source}+{source}"
    if totals.status == "missing":
        totals.status = "ok"


def append_detail(detail: str, item: str) -> str:
    if not detail:
        return item
    if detail.count(";") >= 6:
        return detail
    return f"{detail};{item}"


def sum_cpu_files(files: list[Path], source: str, *, count_as_server: bool = True) -> CpuTotals:
    totals = CpuTotals(source=source, status="missing")
    for path in sorted(set(files)):
        add_cpu_file(totals, path, source, count_as_server=count_as_server)
    if totals.files == 0:
        totals.source = source
        totals.status = "missing"
    return totals


def raw_root_from_source(source_path: Path) -> Path:
    parts = source_path.parts
    try:
        raw_idx = parts.index("raw")
    except ValueError as exc:
        raise FileNotFoundError(f"source_path has no raw component: {source_path}") from exc
    if raw_idx + 1 >= len(parts):
        raise FileNotFoundError(f"source_path has no raw run id: {source_path}")
    return Path(*parts[: raw_idx + 2])


def nofdb_phase_label(source_path: Path) -> str:
    name = source_path.name
    if name.endswith(".export.log"):
        name = name[: -len(".export.log")]
    return name.replace(".", "_")


def point_dir_from_source(source_path: Path) -> Path:
    return source_path.parent.parent


def cpu_for_nofdb(source_path: Path) -> CpuTotals:
    raw_root = raw_root_from_source(source_path)
    label = nofdb_phase_label(source_path)
    files = list(raw_root.glob(f"opt14_ycsb_tcp_rdma_load/**/server_*/{label}_cpu_accounting.tsv"))
    return sum_cpu_files(files, "process_cpu")


def cpu_for_brpc(source_path: Path) -> CpuTotals:
    raw_root = raw_root_from_source(source_path)
    point_name = point_dir_from_source(source_path).name
    files = list(raw_root.glob(
        f"brpc_rocksdb_variants/**/{point_name}/server_*/run_twitter_trace_cpu_accounting.tsv"
    ))
    return sum_cpu_files(files, "process_cpu")


def cpu_for_cassandra_depart(source_path: Path) -> CpuTotals:
    raw_root = raw_root_from_source(source_path)
    point_name = point_dir_from_source(source_path).name
    stage = "cassandra_twitter_trace_sequence" if point_name.startswith("cassandra_") else "depart_twitter_trace_sequence"
    files = list(raw_root.glob(f"{stage}/**/{point_name}/server_*/run_cpu_accounting.tsv"))
    return sum_cpu_files(files, "process_cpu")


def cpu_for_rubbledb(source_path: Path) -> CpuTotals:
    raw_root = raw_root_from_source(source_path)
    point_name = point_dir_from_source(source_path).name
    base = f"rubbledb_twitter_trace_sequence/**/{point_name}"
    server_files = list(raw_root.glob(f"{base}/server_*/node_cpu_accounting/run_server_*_node_cpu.tsv"))
    totals = sum_cpu_files(server_files, "node_cpu")

    replicator_files = list(raw_root.glob(f"{base}/client/cpu_accounting/run_replicator*_cpu_accounting.tsv"))
    # RubbleDB's replicator files contribute to CPU consumption but do not add
    # server nodes to the per-server denominator.
    replicator_totals = sum_cpu_files(replicator_files, "replicator_process_cpu", count_as_server=False)
    if replicator_totals.files:
        totals.user += replicator_totals.user
        totals.system += replicator_totals.system
        totals.steal += replicator_totals.steal
        totals.total += replicator_totals.total
        totals.wall_seconds = max(totals.wall_seconds, replicator_totals.wall_seconds)
        totals.files += replicator_totals.files
        totals.rows += replicator_totals.rows
        totals.server_count += replicator_totals.server_count
        totals.source = (
            f"{totals.source}+{replicator_totals.source}"
            if totals.source != "missing"
            else replicator_totals.source
        )
        if replicator_totals.status != "ok":
            totals.status = "warn"
            totals.detail = append_detail(totals.detail, replicator_totals.detail)
    elif totals.files and totals.status == "ok":
        totals.status = "ok_no_replicator_cpu"
    return totals


def compute_cpu(row: dict[str, str]) -> CpuTotals:
    source_path = Path(row["source_path"])
    method = row["method"]
    try:
        if method in {"NoFDB TCP", "NoFDB RDMA"}:
            return cpu_for_nofdb(source_path)
        if method in {"RPC-rep", "ext4 rep-bdev", "BlobFS rep-bdev"}:
            return cpu_for_brpc(source_path)
        if method in {"Cassandra", "DEPART"}:
            return cpu_for_cassandra_depart(source_path)
        if method == "RubbleDB":
            return cpu_for_rubbledb(source_path)
    except OSError as exc:
        return CpuTotals(status="missing", detail=str(exc))
    except FileNotFoundError as exc:
        return CpuTotals(status="missing", detail=str(exc))
    return CpuTotals(status="missing", detail=f"unsupported_method:{method}")


def to_float(value: str) -> float:
    if value in {"", "NA", "nan", "-nan"}:
        return math.nan
    try:
        return float(value)
    except ValueError:
        return math.nan


def build_rows(throughput_rows: list[dict[str, str]]) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for row in throughput_rows:
        totals = compute_cpu(row)
        throughput_kops = to_float(row.get("throughput_kops", "NA"))
        avg_cpu_cores = (
            totals.total / totals.wall_seconds
            if totals.files and totals.wall_seconds > 0
            else math.nan
        )
        avg_cpu_cores_per_server = (
            avg_cpu_cores / totals.server_count
            if math.isfinite(avg_cpu_cores) and totals.server_count > 0
            else math.nan
        )
        cpu_efficiency = (
            throughput_kops / avg_cpu_cores_per_server
            if math.isfinite(throughput_kops)
            and math.isfinite(avg_cpu_cores_per_server)
            and avg_cpu_cores_per_server > 0
            else math.nan
        )
        rows.append({
            "transport": row["transport"],
            "method": row["method"],
            "replication_factor": row["replication_factor"],
            "trace": row["trace"],
            "trace_label": row["trace_label"],
            "total_cpu_core_seconds": f"{totals.total:.6f}" if totals.files else "NA",
            "user_cpu_core_seconds": f"{totals.user:.6f}" if totals.files else "NA",
            "system_cpu_core_seconds": f"{totals.system:.6f}" if totals.files else "NA",
            "steal_cpu_core_seconds": f"{totals.steal:.6f}" if totals.files else "NA",
            "phase_wall_seconds": f"{totals.wall_seconds:.6f}" if totals.files and totals.wall_seconds > 0 else "NA",
            "avg_cpu_cores": f"{avg_cpu_cores:.6f}" if math.isfinite(avg_cpu_cores) else "NA",
            "server_count": str(totals.server_count) if totals.server_count else "NA",
            "avg_cpu_cores_per_server": f"{avg_cpu_cores_per_server:.6f}" if math.isfinite(avg_cpu_cores_per_server) else "NA",
            "cpu_efficiency_kops_per_core": f"{cpu_efficiency:.6f}" if math.isfinite(cpu_efficiency) else "NA",
            "cpu_file_count": str(totals.files),
            "cpu_row_count": str(totals.rows),
            "cpu_source": totals.source,
            "cpu_status": totals.status,
            "cpu_detail": totals.detail,
            "throughput_kops": row.get("throughput_kops", "NA"),
            "source_run_id": row["source_run_id"],
            "source_path": row["source_path"],
        })
    return rows


def write_rows(path: Path, rows: list[dict[str, str]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fields = [
        "transport",
        "method",
        "replication_factor",
        "trace",
        "trace_label",
        "total_cpu_core_seconds",
        "user_cpu_core_seconds",
        "system_cpu_core_seconds",
        "steal_cpu_core_seconds",
        "phase_wall_seconds",
        "avg_cpu_cores",
        "server_count",
        "avg_cpu_cores_per_server",
        "cpu_efficiency_kops_per_core",
        "cpu_file_count",
        "cpu_row_count",
        "cpu_source",
        "cpu_status",
        "cpu_detail",
        "throughput_kops",
        "source_run_id",
        "source_path",
    ]
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, delimiter="\t")
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--throughput", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    rows = build_rows(read_rows(args.throughput))
    write_rows(args.output, rows)
    missing = [row for row in rows if row["cpu_status"] == "missing"]
    warn = [row for row in rows if row["cpu_status"].startswith("warn")]
    print(f"rows={len(rows)} output={args.output}")
    print(f"missing={len(missing)} warn={len(warn)}")
    if missing[:5]:
        for row in missing[:5]:
            print(f"missing_row={row['transport']} {row['method']} RF={row['replication_factor']} {row['trace']} {row['cpu_detail']}")


if __name__ == "__main__":
    main()

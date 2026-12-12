#!/usr/bin/env python3
"""Summarize Experiment 06 YCSB raw outputs into one TSV table."""

from __future__ import annotations

import argparse
import csv
import re
from pathlib import Path


FIELDS = [
    "method",
    "transport",
    "source_run_id",
    "status",
    "workload",
    "phase",
    "replication_factor",
    "kv_size",
    "threads",
    "record_count",
    "operation_count",
    "runtime_ms",
    "throughput_ops_per_sec",
    "operation_section",
    "operations",
    "return_ok_operations",
    "avg_latency_us",
    "p99_latency_us",
    "source_path",
]


def parse_float(text: str | None) -> str:
    if text is None:
        return "NA"
    text = text.strip()
    if not text or text.lower() == "nan" or text.lower() == "-nan":
        return "NA"
    return text


def parse_ycsb_csv_export(path: Path) -> dict[str, dict[str, str]]:
    metrics: dict[str, dict[str, str]] = {}
    with path.open("r", encoding="utf-8", errors="replace") as handle:
        reader = csv.reader(handle)
        for row in reader:
            if len(row) < 3:
                continue
            section = row[0].strip().strip("[]")
            metric = row[1].strip()
            value = row[2].strip()
            metrics.setdefault(section, {})[metric] = value
    return metrics


def strip_run_prefix(label: str) -> str:
    if label.startswith("run_"):
        return label[len("run_") :]
    return label


def section_rows_from_ycsb_metrics(
    method: str,
    transport: str,
    source_run_id: str,
    workload: str,
    phase: str,
    rf: str,
    kv_size: str,
    threads: str,
    record_count: str,
    operation_count: str,
    source_path: Path,
    metrics: dict[str, dict[str, str]],
) -> list[dict[str, str]]:
    overall = metrics.get("OVERALL", {})
    runtime_ms = parse_float(overall.get("RunTime(ms)"))
    throughput = parse_float(overall.get("Throughput(ops/sec)"))
    rows: list[dict[str, str]] = []
    for section in ("INSERT", "READ", "UPDATE", "READ-MODIFY-WRITE"):
        values = metrics.get(section)
        if not values:
            continue
        ops = parse_float(values.get("Operations"))
        return_ok = parse_float(values.get("Return=OK"))
        if return_ok == "NA":
            return_ok = ops
        rows.append(
            {
                "method": method,
                "transport": transport,
                "source_run_id": source_run_id,
                "status": "ok" if ops != "NA" and throughput != "NA" else "missing_metric",
                "workload": workload,
                "phase": phase,
                "replication_factor": rf,
                "kv_size": kv_size,
                "threads": threads,
                "record_count": record_count,
                "operation_count": operation_count,
                "runtime_ms": runtime_ms,
                "throughput_ops_per_sec": throughput,
                "operation_section": section,
                "operations": ops,
                "return_ok_operations": return_ok,
                "avg_latency_us": parse_float(values.get("AverageLatency(us)")),
                "p99_latency_us": parse_float(
                    values.get("99thPercentileLatency(us)")
                ),
                "source_path": str(source_path),
            }
        )
    return rows


NOFDB_NAME_RE = re.compile(
    r"(?P<transport>tcp|rdma)_load_run_rf(?P<rf>\d+)_"
    r"(?P<threads>\d+)ct_\d+owners_(?P<records>\d+)rec_"
    r"(?P<ops>\d+)ops\.(?P<label>load|run_[^.]+)\.export\.log$"
)


def parse_nofdb_hist_sections(path: Path) -> dict[str, dict[str, str]]:
    text = path.read_text(encoding="utf-8", errors="replace")
    sections: dict[str, dict[str, str]] = {}

    load = re.search(r"# Load throughput \(KOPS\):\s*([0-9.]+)", text)
    run = re.search(r"# Run throughput \(KOPS\):\s*([0-9.]+)", text)
    runtime = re.search(r"# (?:Load|Run) duration \(sec\):\s*([0-9.]+)", text)
    ops = re.search(r"# (?:Loading records|Run operations):\s*([0-9]+)", text)
    sections["OVERALL"] = {
        "throughput_kops": parse_float((load or run).group(1) if (load or run) else None),
        "runtime_ms": str(float(runtime.group(1)) * 1000.0) if runtime else "NA",
        "operations": ops.group(1) if ops else "NA",
    }

    current = "OVERALL"
    for line in text.splitlines():
        if line.startswith("Read info"):
            current = "READ"
            continue
        if line.startswith("Write info"):
            current = "WRITE"
            continue
        count = re.match(r"Count:\s*([0-9]+)\s+Average:\s*([0-9.]+)", line)
        if count:
            sections.setdefault(current, {})
            sections[current]["operations"] = count.group(1)
            sections[current]["avg_latency_us"] = count.group(2)
            continue
        pct = re.match(
            r"Percentiles\(us\):\s*P50:\s*[-0-9.nan]+\s*"
            r"P90:\s*[-0-9.nan]+\s*P99:\s*([-0-9.nan]+)",
            line,
        )
        if pct:
            sections.setdefault(current, {})["p99_latency_us"] = parse_float(
                pct.group(1)
            )
    return sections


def write_section_for_workload(phase: str, workload: str) -> str:
    normalized = workload.lower()
    if phase == "load":
        return "INSERT"
    if normalized in {"workloadd", "d"}:
        return "INSERT"
    if normalized in {"workloadf", "f"}:
        return "READ-MODIFY-WRITE"
    if normalized in {"workloada", "a", "workloadb", "b", "workloadg", "g", "random_write"}:
        return "UPDATE"
    return "WRITE"


def operation_section_for_hist_section(phase: str, workload: str, section: str) -> str:
    if section == "OVERALL" and phase == "load":
        return "INSERT"
    if section == "WRITE":
        return write_section_for_workload(phase, workload)
    return section


def summarize_nofdb(root: Path, source_run_id: str) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for path in sorted(root.glob("**/*.export.log")):
        match = NOFDB_NAME_RE.search(path.name)
        if not match:
            continue
        label = match.group("label")
        phase = "load" if label == "load" else "run"
        workload = "load" if label == "load" else strip_run_prefix(label)
        sections = parse_nofdb_hist_sections(path)
        overall = sections.get("OVERALL", {})
        throughput = overall.get("throughput_kops", "NA")
        if throughput != "NA":
            throughput = str(float(throughput) * 1000.0)
        section_order = ["OVERALL"]
        if "READ" in sections:
            section_order.append("READ")
        if "WRITE" in sections:
            section_order.append("WRITE")
        for section in section_order:
            values = sections.get(section, {})
            op_section = operation_section_for_hist_section(phase, workload, section)
            rows.append(
                {
                    "method": "NoFDB",
                    "transport": match.group("transport").upper(),
                    "source_run_id": source_run_id,
                    "status": "ok",
                    "workload": workload,
                    "phase": phase,
                    "replication_factor": match.group("rf"),
                    "kv_size": "1024",
                    "threads": match.group("threads"),
                    "record_count": match.group("records"),
                    "operation_count": match.group("ops"),
                    "runtime_ms": overall.get("runtime_ms", "NA"),
                    "throughput_ops_per_sec": throughput,
                    "operation_section": op_section,
                    "operations": values.get("operations", overall.get("operations", "NA")),
                    "return_ok_operations": values.get("operations", overall.get("operations", "NA")),
                    "avg_latency_us": values.get("avg_latency_us", "NA"),
                    "p99_latency_us": values.get("p99_latency_us", "NA"),
                    "source_path": str(path),
                }
            )
    return rows


BASELINE_PATH_RE = re.compile(
    r"(?P<method>cassandra|depart)_workload-(?P<workload>[^_]+)_"
    r"rf-(?P<rf>\d+)_kv-(?P<kv>\d+)_threads-(?P<threads>\d+)/client/"
    r"(?P<phase>load|run)\.export\.log$"
)


BRPC_VARIANT_METHOD = {
    "brpc_rocksdb_rdma": "RPC-rep",
    "brpc_rocksdb_ext4_rep_bdev_rdma": "ext4 rep-bdev",
    "brpc_rocksdb_blobfs_rep_bdev_rdma": "BlobFS rep-bdev",
}

BRPC_VARIANT_PATH_RE = re.compile(
    r"brpc_rocksdb_variants/(?:.+/)?"
    r"(?P<variant>brpc_rocksdb(?:_ext4_rep_bdev|_blobfs_rep_bdev)?_rdma)_"
    r"rf(?P<rf>\d+)_t(?P<threads>\d+)/client_"
    r"(?P<label>load|run_[^/]+)/(?P=label)\.export\.log$"
)


def summarize_brpc_rocksdb_variants(root: Path, source_run_id: str) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for path in sorted(root.glob("brpc_rocksdb_variants/**/*.export.log")):
        match = BRPC_VARIANT_PATH_RE.search(path.as_posix())
        if not match:
            continue
        variant = match.group("variant")
        label = match.group("label")
        phase = "load" if label == "load" else "run"
        workload = "load" if label == "load" else strip_run_prefix(label)
        sections = parse_nofdb_hist_sections(path)
        overall = sections.get("OVERALL", {})
        throughput = overall.get("throughput_kops", "NA")
        if throughput != "NA":
            throughput = str(float(throughput) * 1000.0)
        operation_count = overall.get("operations", "NA")
        section_order = ["OVERALL"]
        if "READ" in sections:
            section_order.append("READ")
        if "WRITE" in sections:
            section_order.append("WRITE")
        for section in section_order:
            values = sections.get(section, {})
            op_section = operation_section_for_hist_section(phase, workload, section)
            rows.append(
                {
                    "method": BRPC_VARIANT_METHOD.get(variant, variant),
                    "transport": "RDMA",
                    "source_run_id": source_run_id,
                    "status": "ok" if throughput != "NA" else "missing_metric",
                    "workload": workload,
                    "phase": phase,
                    "replication_factor": match.group("rf"),
                    "kv_size": "1024",
                    "threads": match.group("threads"),
                    "record_count": "10000000",
                    "operation_count": operation_count,
                    "runtime_ms": overall.get("runtime_ms", "NA"),
                    "throughput_ops_per_sec": throughput,
                    "operation_section": op_section,
                    "operations": values.get("operations", operation_count),
                    "return_ok_operations": values.get("operations", operation_count),
                    "avg_latency_us": values.get("avg_latency_us", "NA"),
                    "p99_latency_us": values.get("p99_latency_us", "NA"),
                    "source_path": str(path),
                }
            )
    return rows


def summarize_cassandra_depart(root: Path, source_run_id: str) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for path in sorted(root.glob("**/*.export.log")):
        match = BASELINE_PATH_RE.search(path.as_posix())
        if not match:
            continue
        metrics = parse_ycsb_csv_export(path)
        rows.extend(
            section_rows_from_ycsb_metrics(
                method=match.group("method").capitalize()
                if match.group("method") == "cassandra"
                else "DEPART",
                transport="TCP",
                source_run_id=source_run_id,
                workload=match.group("workload"),
                phase=match.group("phase"),
                rf=match.group("rf"),
                kv_size=match.group("kv"),
                threads=match.group("threads"),
                record_count="10000000",
                operation_count="10000000",
                source_path=path,
                metrics=metrics,
            )
        )
    return rows


def summarize_rubbledb(root: Path, source_run_id: str) -> list[dict[str, str]]:
    summary = root / "rubbledb_ycsb_sequence" / "summary.tsv"
    if not summary.exists():
        return []
    rows: list[dict[str, str]] = []
    with summary.open("r", encoding="utf-8", errors="replace", newline="") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        for row in reader:
            rows.append(
                {
                    "method": "RubbleDB",
                    "transport": "TCP",
                    "source_run_id": source_run_id,
                    "status": row.get("status", "NA"),
                    "workload": row.get("workload", "NA"),
                    "phase": row.get("phase", "NA"),
                    "replication_factor": row.get("replication_factor", "NA"),
                    "kv_size": row.get("kv_size", "NA"),
                    "threads": row.get("threads", "NA"),
                    "record_count": row.get("record_count", "NA"),
                    "operation_count": row.get("operation_count", "NA"),
                    "runtime_ms": row.get("ycsb_runtime_ms", "NA"),
                    "throughput_ops_per_sec": row.get("throughput_ops_per_sec", "NA"),
                    "operation_section": row.get("operation_section", "NA"),
                    "operations": row.get("operations", "NA"),
                    "return_ok_operations": row.get("return_ok_operations", "NA"),
                    "avg_latency_us": row.get("avg_latency_us", "NA"),
                    "p99_latency_us": row.get("p99_latency_us", "NA"),
                    "source_path": str(summary),
                }
            )
    return rows


def write_tsv(path: Path, rows: list[dict[str, str]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=FIELDS, delimiter="\t")
        writer.writeheader()
        for row in rows:
            writer.writerow({field: row.get(field, "NA") for field in FIELDS})


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--nofdb-root", type=Path, required=True)
    parser.add_argument("--baselines-root", type=Path)
    parser.add_argument("--source-run-id", required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()

    rows: list[dict[str, str]] = []
    rows.extend(summarize_nofdb(args.nofdb_root, args.source_run_id))
    if args.baselines_root is not None:
        rows.extend(summarize_cassandra_depart(args.baselines_root, args.source_run_id))
        rows.extend(summarize_rubbledb(args.baselines_root, args.source_run_id))
        rows.extend(summarize_brpc_rocksdb_variants(args.baselines_root, args.source_run_id))
    rows.sort(
        key=lambda r: (
            int(r["replication_factor"]) if r["replication_factor"].isdigit() else 99,
            r["workload"],
            r["method"],
            r["operation_section"],
        )
    )
    write_tsv(args.out, rows)
    print(f"wrote {len(rows)} rows to {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

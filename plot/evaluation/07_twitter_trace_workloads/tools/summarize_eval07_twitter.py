#!/usr/bin/env python3
"""Summarize Evaluation 07 Twitter trace raw outputs into one TSV table."""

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
    "trace",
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

TRACE_ORDER = ["cluster12", "cluster15", "cluster19", "cluster27", "cluster31"]
PHASE_ORDER = {"load": 0, "run": 1}
SECTION_ORDER = {
    "OVERALL": 0,
    "INSERT": 1,
    "WRITE": 2,
    "READ": 3,
    "UPDATE": 4,
    "READ-MODIFY-WRITE": 5,
}
METHOD_ORDER = {
    "Cassandra": 0,
    "DEPART": 1,
    "RubbleDB": 2,
    "NoFDB": 3,
    "RPC-rep": 4,
    "ext4 rep-bdev": 5,
    "BlobFS rep-bdev": 6,
}


def parse_float(text: str | None) -> str:
    if text is None:
        return "NA"
    text = text.strip()
    if not text or text.lower() in {"nan", "-nan"}:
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


def parse_hist_export(path: Path) -> dict[str, dict[str, str]]:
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
            sections.setdefault(current, {})["p99_latency_us"] = parse_float(pct.group(1))
    return sections


def ycsb_rows(
    *,
    method: str,
    transport: str,
    source_run_id: str,
    trace: str,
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
    total_ops = 0
    rows: list[dict[str, str]] = []
    for section in ("INSERT", "READ", "UPDATE", "READ-MODIFY-WRITE"):
        values = metrics.get(section)
        if not values:
            continue
        ops = parse_float(values.get("Operations"))
        if ops != "NA":
            try:
                total_ops += int(float(ops))
            except ValueError:
                pass
        return_ok = parse_float(values.get("Return=OK"))
        if return_ok == "NA":
            return_ok = ops
        rows.append({
            "method": method,
            "transport": transport,
            "source_run_id": source_run_id,
            "status": "ok" if ops != "NA" and throughput != "NA" else "missing_metric",
            "trace": trace,
            "workload": "twitter_trace",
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
            "p99_latency_us": parse_float(values.get("99thPercentileLatency(us)")),
            "source_path": str(source_path),
        })
    if throughput != "NA":
        rows.insert(0, {
            "method": method,
            "transport": transport,
            "source_run_id": source_run_id,
            "status": "ok",
            "trace": trace,
            "workload": "twitter_trace",
            "phase": phase,
            "replication_factor": rf,
            "kv_size": kv_size,
            "threads": threads,
            "record_count": record_count,
            "operation_count": operation_count,
            "runtime_ms": runtime_ms,
            "throughput_ops_per_sec": throughput,
            "operation_section": "OVERALL",
            "operations": str(total_ops) if total_ops else operation_count,
            "return_ok_operations": str(total_ops) if total_ops else operation_count,
            "avg_latency_us": "NA",
            "p99_latency_us": "NA",
            "source_path": str(source_path),
        })
    return rows


def hist_rows(
    *,
    method: str,
    transport: str,
    source_run_id: str,
    trace: str,
    phase: str,
    rf: str,
    threads: str,
    record_count: str,
    operation_count: str,
    source_path: Path,
    sections: dict[str, dict[str, str]],
) -> list[dict[str, str]]:
    overall = sections.get("OVERALL", {})
    throughput = overall.get("throughput_kops", "NA")
    if throughput != "NA":
        throughput = str(float(throughput) * 1000.0)
    rows: list[dict[str, str]] = []
    for section in ("OVERALL", "READ", "WRITE"):
        values = sections.get(section)
        if not values:
            continue
        rows.append({
            "method": method,
            "transport": transport,
            "source_run_id": source_run_id,
            "status": "ok" if throughput != "NA" else "missing_metric",
            "trace": trace,
            "workload": "twitter_trace",
            "phase": phase,
            "replication_factor": rf,
            "kv_size": "1024",
            "threads": threads,
            "record_count": record_count,
            "operation_count": operation_count,
            "runtime_ms": overall.get("runtime_ms", "NA"),
            "throughput_ops_per_sec": throughput,
            "operation_section": section,
            "operations": values.get("operations", overall.get("operations", "NA")),
            "return_ok_operations": values.get("operations", overall.get("operations", "NA")),
            "avg_latency_us": values.get("avg_latency_us", "NA"),
            "p99_latency_us": values.get("p99_latency_us", "NA"),
            "source_path": str(source_path),
        })
    return rows


NOFDB_RE = re.compile(
    r"(?P<transport>tcp|rdma)_trace-(?P<trace>cluster\d+)_load_run_"
    r"rf(?P<rf>\d+)_(?P<threads>\d+)ct_\d+owners_"
    r"(?P<records>\d+)rec_(?P<ops>\d+)ops\."
    r"(?P<label>load|run_twitter_trace)\.export\.log$"
)

BASELINE_RE = re.compile(
    r"(?P<method>cassandra|depart)_workload-twitter_trace_trace-(?P<trace>cluster\d+)_"
    r"rf-(?P<rf>\d+)_kv-(?P<kv>\d+)_threads-(?P<threads>\d+)/client/"
    r"(?P<phase>load|run)\.export\.log$"
)

RUBBLE_RE = re.compile(
    r"rubbledb_workload-twitter_trace_trace-(?P<trace>cluster\d+)_phase-(?P<phase>load|run)_"
    r"rf-(?P<rf>\d+)_kv-(?P<kv>\d+)_threads-(?P<threads>\d+)/client/ycsb\.out$"
)

BRPC_METHOD = {
    "brpc_rocksdb_rdma": "RPC-rep",
    "brpc_rocksdb_ext4_rep_bdev_rdma": "ext4 rep-bdev",
    "brpc_rocksdb_blobfs_rep_bdev_rdma": "BlobFS rep-bdev",
}

BRPC_RE = re.compile(
    r"brpc_rocksdb_variants/(?:[^/]+/)?"
    r"(?P<variant>brpc_rocksdb(?:_ext4_rep_bdev|_blobfs_rep_bdev)?_rdma)_"
    r"trace-(?P<trace>cluster\d+)_rf(?P<rf>\d+)_t(?P<threads>\d+)/client_"
    r"(?P<label>load|run_twitter_trace)/(?P=label)\.export\.log$"
)


def summarize_run(root: Path, source_run_id: str) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []
    for path in sorted(root.glob("**/*.export.log")):
        rel = path.relative_to(root).as_posix()
        match = NOFDB_RE.search(path.name)
        if match:
            label = match.group("label")
            rows.extend(hist_rows(
                method="NoFDB",
                transport=match.group("transport").upper(),
                source_run_id=source_run_id,
                trace=match.group("trace"),
                phase="load" if label == "load" else "run",
                rf=match.group("rf"),
                threads=match.group("threads"),
                record_count=match.group("records"),
                operation_count=match.group("ops"),
                source_path=path,
                sections=parse_hist_export(path),
            ))
            continue
        match = BASELINE_RE.search(rel)
        if match:
            rows.extend(ycsb_rows(
                method="Cassandra" if match.group("method") == "cassandra" else "DEPART",
                transport="TCP",
                source_run_id=source_run_id,
                trace=match.group("trace"),
                phase=match.group("phase"),
                rf=match.group("rf"),
                kv_size=match.group("kv"),
                threads=match.group("threads"),
                record_count="1000000",
                operation_count="1000000",
                source_path=path,
                metrics=parse_ycsb_csv_export(path),
            ))
            continue
        match = BRPC_RE.search(rel)
        if match:
            label = match.group("label")
            rows.extend(hist_rows(
                method=BRPC_METHOD.get(match.group("variant"), match.group("variant")),
                transport="RDMA",
                source_run_id=source_run_id,
                trace=match.group("trace"),
                phase="load" if label == "load" else "run",
                rf=match.group("rf"),
                threads=match.group("threads"),
                record_count="1000000",
                operation_count="1000000",
                source_path=path,
                sections=parse_hist_export(path),
            ))
    for path in sorted(root.glob("**/ycsb.out")):
        rel = path.relative_to(root).as_posix()
        match = RUBBLE_RE.search(rel)
        if not match:
            continue
        rows.extend(ycsb_rows(
            method="RubbleDB",
            transport="TCP",
            source_run_id=source_run_id,
            trace=match.group("trace"),
            phase=match.group("phase"),
            rf=match.group("rf"),
            kv_size=match.group("kv"),
            threads=match.group("threads"),
            record_count="1000000",
            operation_count="1000000",
            source_path=path,
            metrics=parse_ycsb_csv_export(path),
        ))
    return rows


def sort_key(row: dict[str, str]) -> tuple[int, int, int, int, int, str]:
    try:
        rf = int(row.get("replication_factor", "99"))
    except ValueError:
        rf = 99
    return (
        rf,
        TRACE_ORDER.index(row["trace"]) if row.get("trace") in TRACE_ORDER else 99,
        METHOD_ORDER.get(row.get("method", ""), 99),
        PHASE_ORDER.get(row.get("phase", ""), 99),
        SECTION_ORDER.get(row.get("operation_section", ""), 99),
        row.get("source_path", ""),
    )


def dedupe(rows: list[dict[str, str]]) -> list[dict[str, str]]:
    keyed: dict[tuple[str, str, str, str, str, str, str, str], dict[str, str]] = {}
    for row in rows:
        key = (
            row["method"],
            row["transport"],
            row["trace"],
            row["phase"],
            row["replication_factor"],
            row["threads"],
            row["operation_section"],
            row["source_path"].split("/raw/", 1)[-1].split("/", 1)[0],
        )
        keyed[key] = row
    # Prefer later input runs for the same logical point, regardless of source path.
    logical: dict[tuple[str, str, str, str, str, str, str], dict[str, str]] = {}
    for row in keyed.values():
        key = (
            row["method"],
            row["transport"],
            row["trace"],
            row["phase"],
            row["replication_factor"],
            row["threads"],
            row["operation_section"],
        )
        logical[key] = row
    return sorted(logical.values(), key=sort_key)


def write_tsv(path: Path, rows: list[dict[str, str]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=FIELDS, delimiter="\t")
        writer.writeheader()
        for row in rows:
            writer.writerow({field: row.get(field, "NA") for field in FIELDS})


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw-root", type=Path, required=True)
    parser.add_argument("--run-id", action="append", required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()

    rows: list[dict[str, str]] = []
    for run_id in args.run_id:
        root = args.raw_root / run_id
        if not root.exists():
            raise FileNotFoundError(root)
        rows.extend(summarize_run(root, run_id))
    rows = dedupe(rows)
    write_tsv(args.out, rows)
    print(f"wrote {len(rows)} rows to {args.out}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

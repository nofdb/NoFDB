#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import re
from pathlib import Path


VARIANTS = ("default", "no_read_cache", "wal_buffer")
PHASE_ORDER = ("random_write", "random_read", "hotspot_read", "hotspot_write")
FILE_PHASES = {
    "load": "random_write",
    "run_random_read": "random_read",
    "run_hotspot_read": "hotspot_read",
    "run_hotspot_write": "hotspot_write",
}
THROUGHPUT_RE = re.compile(r"^# (?:Load|Run) throughput \(KOPS\):\s*([0-9.]+)$", re.MULTILINE)
OPS_RE = re.compile(r"^# (?:Loading records|Run operations):\s*([0-9]+)$", re.MULTILINE)
AVG_RE = re.compile(r"^Count:\s*[0-9]+\s+Average:\s*([0-9.]+)", re.MULTILINE)
P99_RE = re.compile(r"^Percentiles\(us\):.*?P99:\s*([0-9.]+)", re.MULTILINE)
ROUND_RE = re.compile(r"^(tcp|rdma)_load_run_rf(\d+)_([0-9]+)ct_")

COUNTER_FIELDS = (
    "cache_lookup",
    "cache_hit",
    "cache_miss",
    "wal_records_buffered",
    "wal_client_payload_bytes",
    "wal_pages_sealed",
    "wal_pages_submitted",
    "wal_pages_completed",
    "wal_pages_failed",
)


def parse_tsv_sum(path: Path, fields: tuple[str, ...]) -> dict[str, int]:
    if not path.is_file():
        raise FileNotFoundError(f"missing stats file: {path}")
    totals = {field: 0 for field in fields}
    with path.open(newline="", encoding="utf-8") as handle:
        rows = list(csv.DictReader(handle, delimiter="\t"))
    if not rows:
        raise ValueError(f"empty stats file: {path}")
    for row in rows:
        for field in fields:
            totals[field] += int(row[field])
    return totals


def stats_path(export_path: Path, suffix: str) -> Path:
    name = export_path.name
    if name.endswith(".load.export.log"):
        stem = name[: -len(".load.export.log")]
    elif name.endswith(".export.log"):
        stem = name[: -len(".export.log")]
    else:
        raise ValueError(f"unexpected export path: {export_path}")
    return export_path.with_name(f"{stem}.{suffix}")


def phase_from_name(name: str) -> str | None:
    if name.endswith(".load.export.log"):
        return "random_write"
    for file_phase, phase in FILE_PHASES.items():
        if file_phase == "load":
            continue
        if name.endswith(f".{file_phase}.export.log"):
            return phase
    return None


def parse_export(path: Path) -> dict[str, float | int]:
    text = path.read_text(encoding="utf-8", errors="replace")
    throughput = THROUGHPUT_RE.search(text)
    operations = OPS_RE.search(text)
    average = AVG_RE.search(text)
    p99 = P99_RE.search(text)
    if not all((throughput, operations, average, p99)):
        raise ValueError(f"incomplete YCSB export: {path}")
    return {
        "throughput_kops": float(throughput.group(1)),
        "operations": int(operations.group(1)),
        "avg_latency_us": float(average.group(1)),
        "p99_latency_us": float(p99.group(1)),
    }


def load_snapshot(export_path: Path) -> tuple[dict[str, int], bool]:
    cache_path = stats_path(export_path, "read_cache_stats.tsv")
    wal_path = stats_path(export_path, "wal_buffer_stats.tsv")
    cache = parse_tsv_sum(cache_path, ("lookup", "hit", "miss"))
    with wal_path.open(newline="", encoding="utf-8") as handle:
        wal_rows = list(csv.DictReader(handle, delimiter="\t"))
    if not wal_rows:
        raise ValueError(f"empty WAL buffer stats file: {wal_path}")
    enabled_values = {int(row["enabled"]) for row in wal_rows}
    if len(enabled_values) != 1:
        raise ValueError(f"mixed WAL buffer enabled state: {wal_path}")
    wal_fields = (
        "records_buffered",
        "client_payload_bytes",
        "pages_sealed",
        "pages_submitted",
        "pages_completed",
        "pages_failed",
    )
    wal = {field: sum(int(row[field]) for row in wal_rows) for field in wal_fields}
    return {
        "cache_lookup": cache["lookup"],
        "cache_hit": cache["hit"],
        "cache_miss": cache["miss"],
        "wal_records_buffered": wal["records_buffered"],
        "wal_client_payload_bytes": wal["client_payload_bytes"],
        "wal_pages_sealed": wal["pages_sealed"],
        "wal_pages_submitted": wal["pages_submitted"],
        "wal_pages_completed": wal["pages_completed"],
        "wal_pages_failed": wal["pages_failed"],
    }, bool(next(iter(enabled_values)))


def counter_delta(current: dict[str, int], previous: dict[str, int]) -> dict[str, int]:
    delta: dict[str, int] = {}
    for field in COUNTER_FIELDS:
        value = current[field] - previous[field]
        if value < 0:
            raise ValueError(f"counter regressed: {field} {previous[field]} -> {current[field]}")
        delta[field] = value
    return delta


def normalize_variant(data_root: Path, run_id: str, transport: str, variant: str) -> list[dict[str, object]]:
    raw_root = data_root / "raw" / f"{run_id}_{variant}"
    exports: dict[str, Path] = {}
    for path in raw_root.rglob("*.export.log"):
        phase = phase_from_name(path.name)
        if phase is None:
            continue
        if not path.name.startswith(f"{transport}_"):
            continue
        if phase in exports:
            raise ValueError(f"duplicate {variant}/{phase} exports: {exports[phase]} and {path}")
        exports[phase] = path
    missing = [phase for phase in PHASE_ORDER if phase not in exports]
    if missing:
        raise ValueError(f"missing {variant} phases under {raw_root}: {missing}")

    rows: list[dict[str, object]] = []
    previous = {field: 0 for field in COUNTER_FIELDS}
    expected_rf: int | None = None
    for phase in PHASE_ORDER:
        export_path = exports[phase]
        round_match = ROUND_RE.match(export_path.name)
        if round_match is None:
            raise ValueError(f"cannot parse round metadata: {export_path.name}")
        file_transport, rf_raw, threads_raw = round_match.groups()
        rf = int(rf_raw)
        if file_transport != transport or rf not in (2, 3) or int(threads_raw) != 16:
            raise ValueError(f"unexpected point in {export_path}")
        if expected_rf is None:
            expected_rf = rf
        elif rf != expected_rf:
            raise ValueError(
                f"mixed replication factors in {run_id}/{variant}: "
                f"expected={expected_rf} actual={rf} path={export_path}"
            )
        metrics = parse_export(export_path)
        if metrics["operations"] != 1_000_000:
            raise ValueError(f"unexpected operation count in {export_path}: {metrics['operations']}")
        cumulative, wal_enabled = load_snapshot(export_path)
        delta = counter_delta(cumulative, previous)
        previous = cumulative
        expected_wal_enabled = variant == "wal_buffer"
        if wal_enabled != expected_wal_enabled:
            raise ValueError(
                f"WAL buffer state mismatch for {variant}/{phase}: "
                f"expected={int(expected_wal_enabled)} actual={int(wal_enabled)}"
            )
        if delta["wal_pages_failed"] != 0:
            raise ValueError(f"WAL buffer failures in {variant}/{phase}")
        rows.append({
            "transport": transport.upper(),
            "rf": rf,
            "variant": variant,
            "workload": phase,
            "client_threads": 16,
            "record_count": 1_000_000,
            "operation_count": metrics["operations"],
            "kv_size_bytes": 1024,
            "zipfian_constant": 0.99 if phase.startswith("hotspot") else 0.0,
            "throughput_kops": metrics["throughput_kops"],
            "avg_latency_us": metrics["avg_latency_us"],
            "p99_latency_us": metrics["p99_latency_us"],
            "read_cache_enabled": int(variant != "no_read_cache"),
            "wal_buffer_enabled": int(wal_enabled),
            **delta,
            "data_status": "measured",
            "source_run_id": f"{run_id}_{variant}",
            "source_path": str(export_path),
        })

    if variant == "no_read_cache" and any(
        row["cache_lookup"] or row["cache_hit"] or row["cache_miss"] for row in rows
    ):
        raise ValueError("read-cache-off variant recorded cache lookups")
    if variant == "wal_buffer":
        writes = [row for row in rows if row["workload"] in {"random_write", "hotspot_write"}]
        if any(int(row["wal_records_buffered"]) == 0 for row in writes):
            raise ValueError("WAL-buffer write phase recorded no buffered records")
    return rows


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--data-root", type=Path, required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--transport", choices=("tcp", "rdma"), required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    rows: list[dict[str, object]] = []
    for variant in VARIANTS:
        rows.extend(normalize_variant(args.data_root, args.run_id, args.transport, variant))
    if len(rows) != 12:
        raise ValueError(f"expected 12 measured rows, found {len(rows)}")
    rfs = {int(row["rf"]) for row in rows}
    if len(rfs) != 1:
        raise ValueError(f"expected one replication factor, found {sorted(rfs)}")

    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(
            handle, fieldnames=list(rows[0]), delimiter="\t", lineterminator="\n"
        )
        writer.writeheader()
        writer.writerows(rows)
    print(f"measured_rows={len(rows)} output={args.output}")


if __name__ == "__main__":
    main()

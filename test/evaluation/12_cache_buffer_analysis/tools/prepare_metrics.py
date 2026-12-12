#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from pathlib import Path


TRANSPORTS = ("TCP", "RDMA")
RFS = (2, 3)
VARIANTS = ("default", "no_read_cache", "wal_buffer")
WORKLOADS = ("random_write", "hotspot_write", "random_read", "hotspot_read")
OBJECT_LABELS = {
    "default": "Default NoFDB",
    "no_read_cache": "w/o read cache",
    "wal_buffer": "w/ WAL buffer",
}


def load_rows(path: Path) -> list[dict[str, str]]:
    delimiter = "\t" if path.suffix == ".tsv" else ","
    with path.open(newline="", encoding="utf-8") as handle:
        return list(csv.DictReader(handle, delimiter=delimiter))


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--tcp", type=Path, required=True)
    parser.add_argument("--rdma", type=Path, required=True)
    parser.add_argument("--base", type=Path)
    parser.add_argument("--measured", type=Path, action="append", default=[])
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    measured: dict[tuple[str, int, str, str], dict[str, str]] = {}
    if args.base is not None:
        for row in load_rows(args.base):
            if row["data_status"] != "measured":
                continue
            key = (row["transport"], int(row["rf"]), row["variant"], row["workload"])
            measured[key] = row

    current_keys: set[tuple[str, int, str, str]] = set()
    for path in (args.tcp, args.rdma, *args.measured):
        for row in load_rows(path):
            key = (row["transport"], int(row["rf"]), row["variant"], row["workload"])
            if key in current_keys:
                raise ValueError(f"duplicate current measured point: {key}")
            current_keys.add(key)
            measured[key] = row
    if len(current_keys) < 24:
        raise ValueError(f"expected at least 24 current measured rows, found {len(current_keys)}")

    output_rows: list[dict[str, str]] = []
    numeric_fields = (
        "throughput_kops", "avg_latency_us", "p99_latency_us",
        "cache_lookup", "cache_hit", "cache_miss",
        "wal_records_buffered", "wal_client_payload_bytes",
        "wal_pages_sealed", "wal_pages_submitted", "wal_pages_completed",
        "wal_pages_failed",
    )
    for transport in TRANSPORTS:
        for rf in RFS:
            for workload in WORKLOADS:
                for variant in VARIANTS:
                    key = (transport, rf, variant, workload)
                    source = measured.get(key)
                    row = {
                        "transport": transport,
                        "rf": str(rf),
                        "object": OBJECT_LABELS[variant],
                        "variant": variant,
                        "workload": workload,
                        "client_threads": "16",
                        "record_count": "1000000",
                        "operation_count": "1000000",
                        "kv_size_bytes": "1024",
                        "zipfian_constant": "0.99" if workload.startswith("hotspot") else "0",
                        "read_cache_enabled": "0" if variant == "no_read_cache" else "1",
                        "wal_buffer_enabled": "1" if variant == "wal_buffer" else "0",
                    }
                    for field in numeric_fields:
                        row[field] = source[field] if source is not None else "0"
                    row["data_status"] = source["data_status"] if source is not None else "placeholder_zero"
                    row["source_run_id"] = source["source_run_id"] if source is not None else ""
                    row["source_path"] = source["source_path"] if source is not None else ""
                    output_rows.append(row)

    if len(output_rows) != 48:
        raise AssertionError(f"expected 48 output rows, found {len(output_rows)}")
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(
            handle, fieldnames=list(output_rows[0]), lineterminator="\n"
        )
        writer.writeheader()
        writer.writerows(output_rows)
    measured_count = sum(row["data_status"] == "measured" for row in output_rows)
    print(f"rows={len(output_rows)} measured={measured_count} placeholders={48-measured_count} output={args.output}")


if __name__ == "__main__":
    main()

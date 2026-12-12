#!/usr/bin/env python3
"""Preflight scan for Experiment 07 Twitter traces.

The scanner intentionally reads only the requested prefix and writes a compact
manifest. Large trace files remain in the fixed trace root.
"""

from __future__ import annotations

import argparse
import csv
import os
import socket
import sys
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable


DEFAULT_TRACES = [
    "cluster12.sort.sample100",
    "cluster15.sort.sample100",
    "cluster19.sort.sample100",
    "cluster27.sort.sample100",
    "cluster31.sort.sample100",
]

KNOWN_OPS = {
    "get",
    "gets",
    "set",
    "add",
    "replace",
    "cas",
    "append",
    "prepend",
    "delete",
    "incr",
    "decr",
}

READ_OPS = {"get", "gets"}
DELETE_OPS = {"delete"}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trace-root", required=True, help="Directory containing decompressed traces")
    parser.add_argument("--output", required=True, help="TSV manifest path to write")
    parser.add_argument("--gate", choices=("smoke", "formal"), default="smoke")
    parser.add_argument("--limit", type=int, default=None, help="Prefix length; overrides gate default")
    parser.add_argument("--trace", action="append", dest="traces", help="Trace filename; repeatable")
    parser.add_argument(
        "--allow-unknown-ops",
        action="store_true",
        help="Do not fail on unknown operations; still records them. Not for formal data.",
    )
    return parser.parse_args()


def gate_limit(gate: str) -> int:
    if gate == "smoke":
        return 10_000
    return 5_000_000


def scan_trace(path: Path, limit: int) -> dict[str, object]:
    raw_counts: Counter[str] = Counter()
    malformed = 0
    invalid_size = 0
    valid = 0
    min_key_size = None
    max_key_size = None
    min_value_size = None
    max_value_size = None

    with path.open("r", encoding="utf-8", errors="replace", newline="") as fh:
      reader = csv.reader(fh)
      for row in reader:
        if valid >= limit:
          break
        if len(row) < 6:
          malformed += 1
          continue
        op = row[5].strip().lower()
        raw_counts[op] += 1
        try:
          key_size = int(row[2])
          value_size = int(row[3])
        except (TypeError, ValueError):
          invalid_size += 1
          continue
        min_key_size = key_size if min_key_size is None else min(min_key_size, key_size)
        max_key_size = key_size if max_key_size is None else max(max_key_size, key_size)
        min_value_size = value_size if min_value_size is None else min(min_value_size, value_size)
        max_value_size = value_size if max_value_size is None else max(max_value_size, value_size)
        valid += 1

    read_ops = sum(raw_counts[op] for op in READ_OPS)
    delete_ops = sum(raw_counts[op] for op in DELETE_OPS)
    unknown_ops = sum(count for op, count in raw_counts.items() if op not in KNOWN_OPS)
    write_ops = valid - read_ops

    return {
        "trace": path.name,
        "path": str(path),
        "prefix_entries": limit,
        "valid_entries": valid,
        "malformed_entries": malformed,
        "invalid_size_entries": invalid_size,
        "read_ops": read_ops,
        "write_ops": write_ops,
        "delete_ops": delete_ops,
        "unknown_ops": unknown_ops,
        "min_key_size": "" if min_key_size is None else min_key_size,
        "max_key_size": "" if max_key_size is None else max_key_size,
        "min_value_size": "" if min_value_size is None else min_value_size,
        "max_value_size": "" if max_value_size is None else max_value_size,
        "raw_counts": raw_counts,
    }


def op_counts_string(counts: Counter[str]) -> str:
    return ",".join(f"{op}:{counts[op]}" for op in sorted(counts))


def main() -> int:
    args = parse_args()
    trace_root = Path(args.trace_root)
    traces = args.traces or DEFAULT_TRACES
    limit = args.limit if args.limit is not None else gate_limit(args.gate)
    output = Path(args.output)

    rows = []
    failures = []
    for trace in traces:
        path = trace_root / trace
        if not path.is_file():
            failures.append(f"missing trace: {path}")
            continue
        row = scan_trace(path, limit)
        if int(row["valid_entries"]) < limit:
            failures.append(f"{trace}: only {row['valid_entries']} valid entries, need {limit}")
        if int(row["unknown_ops"]) > 0 and not args.allow_unknown_ops:
            failures.append(f"{trace}: unknown operations present: {row['unknown_ops']}")
        if int(row["malformed_entries"]) > 0:
            failures.append(f"{trace}: malformed lines in prefix: {row['malformed_entries']}")
        if int(row["invalid_size_entries"]) > 0:
            failures.append(f"{trace}: invalid key/value sizes in prefix: {row['invalid_size_entries']}")
        rows.append(row)

    output.parent.mkdir(parents=True, exist_ok=True)
    scanned_at = datetime.now(timezone.utc).isoformat()
    host = socket.getfqdn() or socket.gethostname()
    with output.open("w", encoding="utf-8", newline="") as fh:
        writer = csv.writer(fh, delimiter="\t")
        writer.writerow(
            [
                "gate",
                "trace",
                "trace_path",
                "prefix_entries",
                "valid_entries",
                "read_ops",
                "write_ops",
                "delete_ops",
                "unknown_ops",
                "malformed_entries",
                "invalid_size_entries",
                "min_key_size",
                "max_key_size",
                "min_value_size",
                "max_value_size",
                "raw_operation_counts",
                "scanned_at",
                "host",
            ]
        )
        for row in rows:
            writer.writerow(
                [
                    args.gate,
                    row["trace"],
                    row["path"],
                    row["prefix_entries"],
                    row["valid_entries"],
                    row["read_ops"],
                    row["write_ops"],
                    row["delete_ops"],
                    row["unknown_ops"],
                    row["malformed_entries"],
                    row["invalid_size_entries"],
                    row["min_key_size"],
                    row["max_key_size"],
                    row["min_value_size"],
                    row["max_value_size"],
                    op_counts_string(row["raw_counts"]),
                    scanned_at,
                    host,
                ]
            )

    if failures:
        for failure in failures:
            print(f"[twitter-preflight] ERROR: {failure}", file=sys.stderr)
        print(f"[twitter-preflight] wrote manifest with failures: {output}", file=sys.stderr)
        return 1

    print(f"[twitter-preflight] ok: {output}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

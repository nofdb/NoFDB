#!/usr/bin/env python3
"""Merge Eval06 TCP summary rows after a partial rerun.

The TCP pool can be rerun for a subset of methods, for example NoFDB TCP and
RubbleDB after a bug fix, while Cassandra and DEPART keep their existing valid
data.  This helper replaces selected methods from an older TCP summary with
rows from the partial rerun summary and writes one paper-facing TCP table.
"""

from __future__ import annotations

import argparse
import csv
from pathlib import Path


DEFAULT_REPLACE_METHODS = ("NoFDB", "RubbleDB")

WORKLOAD_ORDER = {
    "load": 0,
    "workloada": 1,
    "workloadb": 2,
    "workloadc": 3,
    "workloadd": 4,
    "workloadf": 5,
}

METHOD_ORDER = {
    "Cassandra": 0,
    "DEPART": 1,
    "RubbleDB": 2,
    "NoFDB": 3,
}

SECTION_ORDER = {
    "OVERALL": 0,
    "INSERT": 1,
    "MIXED": 2,
    "READ": 3,
    "UPDATE": 4,
    "READ-MODIFY-WRITE": 5,
    "WRITE": 6,
}


def read_rows(path: Path) -> tuple[list[str], list[dict[str, str]]]:
    with path.open(newline="", encoding="utf-8") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        return list(reader.fieldnames or []), list(reader)


def sort_key(row: dict[str, str]) -> tuple[int, int, int, int, str]:
    try:
        rf = int(row.get("replication_factor", "0"))
    except ValueError:
        rf = 0
    return (
        rf,
        WORKLOAD_ORDER.get(row.get("workload", ""), 99),
        METHOD_ORDER.get(row.get("method", ""), 99),
        SECTION_ORDER.get(row.get("operation_section", ""), 99),
        row.get("source_path", ""),
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", required=True, type=Path)
    parser.add_argument("--replacement", required=True, type=Path)
    parser.add_argument("--out", required=True, type=Path)
    parser.add_argument(
        "--replace-method",
        action="append",
        dest="replace_methods",
        default=[],
        help="method name to replace; can be specified multiple times",
    )
    args = parser.parse_args()

    base_fields, base_rows = read_rows(args.base)
    repl_fields, repl_rows = read_rows(args.replacement)
    if not base_fields:
        raise SystemExit(f"empty or invalid base summary: {args.base}")
    if base_fields != repl_fields:
        raise SystemExit(
            "summary schemas differ:\n"
            f"base={base_fields}\n"
            f"replacement={repl_fields}"
        )

    replace_methods = set(args.replace_methods or DEFAULT_REPLACE_METHODS)
    def group_key(row: dict[str, str]) -> tuple[str, str, str, str, str, str, str]:
        return (
            row.get("method", ""),
            row.get("transport", ""),
            row.get("workload", ""),
            row.get("phase", ""),
            row.get("replication_factor", ""),
            row.get("kv_size", ""),
            row.get("threads", ""),
        )

    replacement_groups: dict[
        tuple[str, str, str, str, str, str, str], list[dict[str, str]]
    ] = {}
    for row in repl_rows:
        if row.get("method", "") in replace_methods:
            replacement_groups.setdefault(group_key(row), []).append(row)

    merged = [
        row
        for row in base_rows
        if not (
            row.get("method", "") in replace_methods
            and group_key(row) in replacement_groups
        )
    ]
    for rows in replacement_groups.values():
        merged.extend(rows)
    merged.sort(key=sort_key)

    args.out.parent.mkdir(parents=True, exist_ok=True)
    with args.out.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=base_fields, delimiter="\t")
        writer.writeheader()
        writer.writerows(merged)

    counts: dict[str, int] = {}
    for row in merged:
        counts[row.get("method", "")] = counts.get(row.get("method", ""), 0) + 1
    print(f"merged={args.out}")
    print("rows=" + str(len(merged)))
    replaced = sum(1 for row in repl_rows if row.get("method", "") in replace_methods)
    print("methods=" + ", ".join(f"{k}:{counts[k]}" for k in sorted(counts)))
    print(f"replacement_rows_seen={replaced}")


if __name__ == "__main__":
    main()

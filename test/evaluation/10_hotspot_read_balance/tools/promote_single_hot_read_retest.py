#!/usr/bin/env python3
"""Replace the ten paper-current single-hot READ rows with validated retests."""

from __future__ import annotations

import argparse
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True

from eval10_matrix import points  # noqa: E402
from promote_random_single_hot import (  # noqa: E402
    read_table,
    validate_measured_table,
    write_table,
)


KEY_FIELDS = ("workload", "distribution", "cache_mode", "client_threads")
NEW_FIELDS = (
    "pre_run_update_constant_key",
    "method_version",
    "source_run_id",
)


def condition(row: dict[str, str]) -> tuple[str, ...]:
    return tuple(row[field] for field in KEY_FIELDS)


def source_run_id_from_path(row: dict[str, str]) -> str:
    parts = Path(row.get("source_export", "")).parts
    try:
        return parts[parts.index("raw") + 1]
    except (ValueError, IndexError):
        return "unknown"


def validate_replacement(
    path: Path,
) -> tuple[dict[str, str], list[dict[str, str]]]:
    metadata, rows = read_table(path)
    if metadata.get("data_class") != "measured":
        raise ValueError(f"refusing non-measured replacement: {path}")
    if metadata.get("measurement_count_per_condition") != "1":
        raise ValueError(f"replacement must contain one run per condition: {path}")
    required = {
        "point_id",
        "workload",
        "distribution",
        "cache_mode",
        "client_threads",
        "successful_operations",
        "throughput_kops",
        *NEW_FIELDS,
    }
    if not rows or not required.issubset(rows[0]):
        raise ValueError(f"replacement has an incomplete schema: {path}")
    for row in rows:
        if row["workload"] != "read" or row["distribution"] != "single_hot":
            raise ValueError(f"replacement contains a non-single-hot READ row: {row}")
        if row["pre_run_update_constant_key"] != "1":
            raise ValueError(f"replacement lacks the pre-run UPDATE: {row['point_id']}")
        if row["method_version"] != "post_load_update_v2":
            raise ValueError(f"replacement has the wrong method version: {row['point_id']}")
        if int(row["successful_operations"]) != 1_000_000:
            raise ValueError(f"replacement point is incomplete: {row['point_id']}")
        if float(row["throughput_kops"]) <= 0:
            raise ValueError(f"replacement point has invalid throughput: {row['point_id']}")
    return metadata, rows


def replace_rows(
    base_path: Path,
    replacement_paths: list[Path],
) -> tuple[dict[str, str], list[dict[str, str]], list[str]]:
    base_metadata, base_rows, _modes = validate_measured_table(base_path)
    expected_targets = {
        condition({field: str(point[field]) for field in KEY_FIELDS})
        for point in points("all")
        if point["workload"] == "read" and point["distribution"] == "single_hot"
    }

    replacements: dict[tuple[str, ...], dict[str, str]] = {}
    replacement_run_ids: list[str] = []
    replacement_fields: list[str] = []
    for path in replacement_paths:
        metadata, rows = validate_replacement(path)
        replacement_run_ids.append(metadata.get("run_id", path.stem))
        for field in rows[0]:
            if field not in replacement_fields:
                replacement_fields.append(field)
        for row in rows:
            key = condition(row)
            if key not in expected_targets:
                raise ValueError(f"unexpected replacement condition: {key}")
            if key in replacements:
                raise ValueError(f"duplicate replacement condition: {key}")
            replacements[key] = row
    if set(replacements) != expected_targets:
        raise ValueError(
            "replacement set is incomplete: "
            f"missing={sorted(expected_targets - set(replacements))}"
        )

    fieldnames = list(base_rows[0])
    for field in replacement_fields:
        if field not in fieldnames:
            fieldnames.append(field)
    for field in NEW_FIELDS:
        if field not in fieldnames:
            fieldnames.append(field)

    combined: list[dict[str, str]] = []
    for base_row in base_rows:
        key = condition(base_row)
        if key in replacements:
            row = dict(replacements[key])
        else:
            row = dict(base_row)
            row.setdefault("pre_run_update_constant_key", "0")
            row.setdefault("method_version", "original_v1")
            row.setdefault("source_run_id", source_run_id_from_path(row))
        combined.append({field: row.get(field, "") for field in fieldnames})

    prior_run_ids = [
        item
        for item in base_metadata.get("source_run_ids", "").split(",")
        if item
    ]
    all_run_ids = prior_run_ids + replacement_run_ids
    metadata = {
        "data_class": "measured",
        "run_id": "+".join(all_run_ids),
        "source_run_ids": ",".join(all_run_ids),
        "cache_modes": "cache_off,cache_on",
        "measurement_count_per_condition": "1",
        "single_hot_read_method": "one post-load unmeasured UPDATE; cache state retained",
    }
    return metadata, combined, fieldnames


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--base", type=Path, required=True)
    parser.add_argument("--replacement", type=Path, action="append", required=True)
    parser.add_argument("--data-output", type=Path, required=True)
    parser.add_argument("--pdf-output", type=Path, required=True)
    parser.add_argument("--plot-script", type=Path, required=True)
    args = parser.parse_args()

    if "paper_current" not in args.data_output.parts:
        raise ValueError("data output must be inside paper_current")
    if "paper_current" not in args.pdf_output.parts:
        raise ValueError("PDF output must be inside paper_current")

    metadata, rows, fieldnames = replace_rows(args.base, args.replacement)
    with tempfile.TemporaryDirectory(prefix="nofdb-eval10-replace-") as temp:
        merged = Path(temp) / "random_single_hot_overall_metrics.tsv"
        write_table(merged, metadata, rows, fieldnames)
        subprocess.run(
            [
                sys.executable,
                str(args.plot_script),
                "--input",
                str(merged),
                "--pdf",
                str(args.pdf_output),
            ],
            check=True,
        )
        write_table(args.data_output, metadata, rows, fieldnames)
    print(f"replaced 10 single-hot READ rows in {args.data_output}")


if __name__ == "__main__":
    main()

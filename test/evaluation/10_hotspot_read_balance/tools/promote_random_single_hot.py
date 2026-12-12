#!/usr/bin/env python3
"""Merge validated Eval10 cache campaigns and regenerate the paper figure."""

from __future__ import annotations

import argparse
import csv
import io
import subprocess
import sys
import tempfile
from pathlib import Path

sys.dont_write_bytecode = True

from eval10_matrix import CACHE_MODES, points  # noqa: E402


def read_table(path: Path) -> tuple[dict[str, str], list[dict[str, str]]]:
    metadata: dict[str, str] = {}
    lines: list[str] = []
    for raw in path.read_text(encoding="utf-8").splitlines():
        if raw.startswith("#"):
            item = raw[1:].strip()
            if "=" in item:
                key, value = item.split("=", 1)
                metadata[key.strip()] = value.strip()
        elif raw.strip():
            lines.append(raw)
    rows = list(csv.DictReader(io.StringIO("\n".join(lines)), delimiter="\t"))
    return metadata, rows


def validate_measured_table(
    path: Path,
) -> tuple[dict[str, str], list[dict[str, str]], tuple[str, ...]]:
    metadata, rows = read_table(path)
    if metadata.get("data_class") != "measured":
        raise ValueError(f"refusing to promote non-measured input: {path}")
    if metadata.get("measurement_count_per_condition") != "1":
        raise ValueError("formal table must contain one measurement per condition")
    required = {
        "point_id", "workload", "distribution", "cache_mode", "client_threads",
        "successful_operations", "throughput_kops",
    }
    if not rows or not required.issubset(rows[0]):
        raise ValueError(f"formal table has an incomplete schema: {path}")
    actual_modes = {row["cache_mode"] for row in rows}
    if not actual_modes or not actual_modes.issubset(CACHE_MODES):
        raise ValueError(f"formal table has invalid cache modes: {sorted(actual_modes)}")
    ordered_modes = tuple(mode for mode in CACHE_MODES if mode in actual_modes)
    matrix = [point for point in points("all") if point["cache_mode"] in actual_modes]
    expected = {
        (
            str(point["workload"]),
            str(point["distribution"]),
            str(point["cache_mode"]),
            str(point["client_threads"]),
        )
        for point in matrix
    }
    expected_point_ids = {str(point["point_id"]) for point in matrix}
    actual = {
        (row["workload"], row["distribution"], row["cache_mode"], row["client_threads"])
        for row in rows
    }
    if len(rows) != len(expected) or actual != expected:
        raise ValueError(
            f"formal matrix is incomplete: rows={len(rows)} "
            f"missing={sorted(expected - actual)} extra={sorted(actual - expected)}"
        )
    actual_point_ids = {row["point_id"] for row in rows}
    if actual_point_ids != expected_point_ids:
        raise ValueError("formal point ids are incomplete or unexpected")
    for row in rows:
        if int(row["successful_operations"]) != 1_000_000:
            raise ValueError(f"formal point is incomplete: {row['point_id']}")
        if float(row["throughput_kops"]) <= 0:
            raise ValueError(f"formal point has invalid throughput: {row['point_id']}")
    return metadata, rows, ordered_modes


def merge_measured_tables(
    paths: list[Path],
) -> tuple[dict[str, str], list[dict[str, str]], list[str]]:
    if not paths:
        raise ValueError("at least one measured input is required")
    rows_by_condition: dict[tuple[str, str, str, str], dict[str, str]] = {}
    run_ids: list[str] = []
    fieldnames: list[str] | None = None
    for path in paths:
        metadata, rows, _modes = validate_measured_table(path)
        run_ids.append(metadata.get("run_id", path.stem))
        current_fields = list(rows[0])
        if fieldnames is None:
            fieldnames = current_fields
        elif set(current_fields) != set(fieldnames):
            raise ValueError(f"input schemas differ: {path}")
        for row in rows:
            key = (
                row["workload"], row["distribution"], row["cache_mode"],
                row["client_threads"],
            )
            if key in rows_by_condition:
                raise ValueError(f"duplicate condition across inputs: {key}")
            rows_by_condition[key] = row

    matrix = points("all")
    expected = {
        (
            str(point["workload"]), str(point["distribution"]),
            str(point["cache_mode"]), str(point["client_threads"]),
        )
        for point in matrix
    }
    actual = set(rows_by_condition)
    if actual != expected:
        raise ValueError(
            f"combined matrix is incomplete: rows={len(actual)} "
            f"missing={sorted(expected - actual)} extra={sorted(actual - expected)}"
        )
    ordered_rows = [
        rows_by_condition[
            (
                str(point["workload"]), str(point["distribution"]),
                str(point["cache_mode"]), str(point["client_threads"]),
            )
        ]
        for point in matrix
    ]
    merged_metadata = {
        "data_class": "measured",
        "run_id": "+".join(run_ids),
        "source_run_ids": ",".join(run_ids),
        "cache_modes": "cache_off,cache_on",
        "measurement_count_per_condition": "1",
    }
    if fieldnames is None:
        raise ValueError("measured inputs contain no rows")
    return merged_metadata, ordered_rows, fieldnames


def write_table(
    path: Path,
    metadata: dict[str, str],
    rows: list[dict[str, str]],
    fieldnames: list[str],
) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="") as handle:
        for key, value in metadata.items():
            handle.write(f"# {key}={value}\n")
        writer = csv.DictWriter(handle, fieldnames=fieldnames, delimiter="\t")
        writer.writeheader()
        writer.writerows(rows)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input", type=Path, required=True, action="append")
    parser.add_argument("--data-output", type=Path, required=True)
    parser.add_argument("--pdf-output", type=Path, required=True)
    parser.add_argument("--plot-script", type=Path, required=True)
    args = parser.parse_args()

    if "paper_current" not in args.data_output.parts:
        raise ValueError("data output must be inside paper_current")
    if "paper_current" not in args.pdf_output.parts:
        raise ValueError("PDF output must be inside paper_current")

    metadata, rows, fieldnames = merge_measured_tables(args.input)
    with tempfile.TemporaryDirectory(prefix="nofdb-eval10-promote-") as temp:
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
    print(f"promoted {args.data_output} and generated {args.pdf_output}")


if __name__ == "__main__":
    main()

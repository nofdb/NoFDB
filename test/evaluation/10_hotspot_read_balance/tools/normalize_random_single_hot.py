#!/usr/bin/env python3
"""Normalize and validate the camera-ready Eval10 throughput matrix."""

from __future__ import annotations

import argparse
import csv
import re
import subprocess
import sys
from pathlib import Path

sys.dont_write_bytecode = True

from eval10_matrix import CACHE_MODES, points, validate  # noqa: E402


POINT_RE = re.compile(
    r"^rdma_.*_rf(?P<rf>[0-9]+)_(?P<threads>[0-9]+)ct_.*"
    r"_point-(?P<point>[A-Za-z0-9_.-]+)\.run_(?P<profile>[A-Za-z0-9_.-]+)"
    r"\.export\.log$"
)
RUN_DURATION_RE = re.compile(r"^# Run duration \(sec\):\s*([0-9.]+)$", re.MULTILINE)
RUN_OPERATIONS_RE = re.compile(r"^# Run operations:\s*([0-9]+)$", re.MULTILINE)
THROUGHPUT_RE = re.compile(r"^# Run throughput \(KOPS\):\s*([0-9.]+)$", re.MULTILINE)
AVERAGE_RE = re.compile(r"^Count:\s*[0-9]+\s+Average:\s*([0-9.]+)", re.MULTILINE)
P99_RE = re.compile(r"^Percentiles\(us\):.*?P99:\s*([0-9.]+)", re.MULTILINE)
ERROR_RE = re.compile(
    r"NoFDB owner route mismatch|NoFDB full backend .*failed|"
    r"TimedOut|Segmentation fault|Assertion .*failed|terminate called|\[ERROR\]",
    re.IGNORECASE,
)


PROFILE_CONTRACT = {
    "random_read": ("read", "uniform_random", "uniform", "1", "0"),
    "single_hot_read": ("read", "single_hot", "constant", "1", "0"),
    "random_write": ("write", "uniform_random", "uniform", "0", "1"),
    "single_hot_write": ("write", "single_hot", "constant", "0", "1"),
}


def parse_properties(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def parse_export(path: Path) -> dict[str, float | int]:
    text = path.read_text(encoding="utf-8", errors="replace")
    fields = {
        "duration_sec": RUN_DURATION_RE.search(text),
        "successful_operations": RUN_OPERATIONS_RE.search(text),
        "throughput_kops": THROUGHPUT_RE.search(text),
        "avg_latency_us": AVERAGE_RE.search(text),
        "p99_latency_us": P99_RE.search(text),
    }
    missing = [name for name, match in fields.items() if match is None]
    if missing:
        raise ValueError(f"incomplete YCSB export {path}: missing={missing}")
    return {
        "duration_sec": float(fields["duration_sec"].group(1)),
        "successful_operations": int(fields["successful_operations"].group(1)),
        "throughput_kops": float(fields["throughput_kops"].group(1)),
        "avg_latency_us": float(fields["avg_latency_us"].group(1)),
        "p99_latency_us": float(fields["p99_latency_us"].group(1)),
    }


def adjacent(path: Path, suffix: str) -> Path:
    base = path.name[: -len(".export.log")]
    return path.with_name(base + suffix)


def require_equal(values: dict[str, str], key: str, expected: str, path: Path) -> None:
    actual = values.get(key)
    if actual != expected:
        raise ValueError(
            f"spec mismatch in {path}: {key} expected={expected!r} actual={actual!r}"
        )


def check_spec(
    path: Path,
    point: dict[str, object],
    profile: str,
    expected_operations: int,
    cache_mode: str,
) -> None:
    if not path.is_file():
        raise ValueError(f"missing generated workload spec: {path}")
    values = parse_properties(path)
    workload, distribution, request_distribution, read_prop, update_prop = (
        PROFILE_CONTRACT[profile]
    )
    if workload != point["workload"] or distribution != point["distribution"]:
        raise ValueError(f"profile does not match point contract: {profile} {point}")
    expected = {
        "recordcount": "1000000",
        "operationcount": str(expected_operations),
        "readproportion": read_prop,
        "updateproportion": update_prop,
        "scanproportion": "0",
        "insertproportion": "0",
        "readmodifywriteproportion": "0",
        "requestdistribution": request_distribution,
        "requestkey": "0",
        "pre_run_update_constant_key": (
            "true" if profile == "single_hot_read" else "false"
        ),
        "eval_point_id": str(point["point_id"]),
        "eval_client_threads": str(point["client_threads"]),
        "eval_replication_factor": "3",
        "eval_read_cache_enabled": "1" if cache_mode == "cache_on" else "0",
        "nofdb_full_transport": "rdma",
        "nofdb_wal_buffered_nvmeof_mode": "0",
        "nofdb_full_special_before_run": "",
    }
    for key, value in expected.items():
        require_equal(values, key, value, path)


def revision(repo_root: Path, relative: str = ".") -> str:
    target = repo_root / relative
    try:
        return subprocess.check_output(
            ["git", "-C", str(target), "rev-parse", "HEAD"],
            text=True,
            stderr=subprocess.DEVNULL,
        ).strip()
    except (OSError, subprocess.CalledProcessError):
        return "unknown"


def write_tsv(path: Path, fieldnames: list[str], rows: list[dict[str, object]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames, delimiter="\t")
        writer.writeheader()
        writer.writerows(rows)


def normalize(
    raw_dir: Path,
    out_dir: Path,
    run_id: str,
    repo_root: Path,
    expected_operations: int = 1_000_000,
    cache_mode: str = "cache_on",
    point_ids: set[str] | None = None,
) -> list[dict[str, object]]:
    if cache_mode not in CACHE_MODES:
        raise ValueError(f"invalid cache mode: {cache_mode}")
    full_matrix = points(cache_mode)
    validate(full_matrix)
    known_ids = {str(row["point_id"]) for row in full_matrix}
    if point_ids is None:
        matrix = full_matrix
    else:
        unknown = point_ids - known_ids
        if unknown:
            raise ValueError(f"unknown formal point ids: {sorted(unknown)}")
        matrix = [row for row in full_matrix if str(row["point_id"]) in point_ids]
        if not matrix:
            raise ValueError("formal point subset is empty")
    expected_by_id = {str(row["point_id"]): row for row in matrix}
    exports: dict[str, tuple[Path, str, int]] = {}

    for path in sorted(raw_dir.rglob("*.export.log")):
        match = POINT_RE.match(path.name)
        if match is None:
            continue
        point_id = match.group("point")
        if point_id not in expected_by_id:
            raise ValueError(f"unexpected formal point {point_id}: {path}")
        if int(match.group("rf")) != 3:
            raise ValueError(f"unexpected replication factor in {path}")
        if point_id in exports:
            raise ValueError(f"duplicate formal point {point_id}: {exports[point_id][0]} and {path}")
        exports[point_id] = (path, match.group("profile"), int(match.group("threads")))

    missing = [point_id for point_id in expected_by_id if point_id not in exports]
    if missing:
        raise ValueError(f"missing formal points: {missing}")

    rows: list[dict[str, object]] = []
    for point in matrix:
        point_id = str(point["point_id"])
        export_path, profile, filename_threads = exports[point_id]
        if profile != point["profile"]:
            raise ValueError(
                f"profile mismatch for {point_id}: expected={point['profile']} actual={profile}"
            )
        if filename_threads != point["client_threads"]:
            raise ValueError(
                f"thread mismatch for {point_id}: expected={point['client_threads']} "
                f"actual={filename_threads}"
            )
        spec_path = adjacent(export_path, ".spec")
        log_path = adjacent(export_path, ".log")
        check_spec(spec_path, point, profile, expected_operations, cache_mode)
        if not log_path.is_file():
            raise ValueError(f"missing YCSB run log: {log_path}")
        log_text = log_path.read_text(encoding="utf-8", errors="replace")
        error = ERROR_RE.search(log_text)
        if error is not None:
            raise ValueError(f"data-path error in {log_path}: {error.group(0)}")
        update_marker = "# Pre-run constant-key update:"
        if profile == "single_hot_read":
            if update_marker not in log_text or "status=ok" not in log_text:
                raise ValueError(
                    f"missing successful pre-run constant-key update in {log_path}"
                )
        elif update_marker in log_text:
            raise ValueError(f"unexpected pre-run constant-key update in {log_path}")

        metrics = parse_export(export_path)
        if metrics["successful_operations"] != expected_operations:
            raise ValueError(
                f"unexpected successful operation count in {export_path}: "
                f"{metrics['successful_operations']}"
            )
        if metrics["duration_sec"] <= 0 or metrics["throughput_kops"] <= 0:
            raise ValueError(f"non-positive duration or throughput in {export_path}")
        rows.append(
            {
                "point_id": point_id,
                "workload": point["workload"],
                "distribution": point["distribution"],
                "cache_mode": cache_mode,
                "client_threads": point["client_threads"],
                "successful_operations": metrics["successful_operations"],
                "duration_sec": f"{metrics['duration_sec']:.9g}",
                "throughput_kops": f"{metrics['throughput_kops']:.9g}",
                "avg_latency_us": f"{metrics['avg_latency_us']:.9g}",
                "p99_latency_us": f"{metrics['p99_latency_us']:.9g}",
                "pre_run_update_constant_key": (
                    "1" if profile == "single_hot_read" else "0"
                ),
                "method_version": (
                    "post_load_update_v2"
                    if profile == "single_hot_read"
                    else "original_v1"
                ),
                "source_run_id": run_id,
                "source_export": str(export_path),
                "source_run_log": str(log_path),
                "source_spec": str(spec_path),
            }
        )

    overall_path = out_dir / "random_single_hot_overall_metrics.tsv"
    overall_path.parent.mkdir(parents=True, exist_ok=True)
    with overall_path.open("w", encoding="utf-8", newline="") as handle:
        handle.write("# data_class=measured\n")
        handle.write(f"# run_id={run_id}\n")
        handle.write(f"# cache_mode={cache_mode}\n")
        handle.write(
            "# point_scope="
            + ("full" if point_ids is None else ",".join(sorted(point_ids)))
            + "\n"
        )
        handle.write("# measurement_count_per_condition=1\n")
        writer = csv.DictWriter(handle, fieldnames=list(rows[0]), delimiter="\t")
        writer.writeheader()
        writer.writerows(rows)

    metadata = [
        {
            "run_id": run_id,
            "data_class": "measured",
            "point_count": len(rows),
            "source_revision": revision(repo_root),
            "ycsb_revision": revision(repo_root, "deps/ycsb-nofdb"),
            "transport": "rdma",
            "replication_factor": 3,
            "record_count": 1_000_000,
            "operation_count": expected_operations,
            "kv_size_bytes": 1024,
            "request_key": 0,
            "pre_run_update_constant_key": 1,
            "read_cache_enabled": 1 if cache_mode == "cache_on" else 0,
            "wal_buffer_enabled": 0,
        }
    ]
    write_tsv(out_dir / "run_metadata.tsv", list(metadata[0]), metadata)
    return rows


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw-dir", type=Path, required=True)
    parser.add_argument("--out-dir", type=Path, required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--repo-root", type=Path, required=True)
    parser.add_argument("--expected-operations", type=int, default=1_000_000)
    parser.add_argument("--cache-mode", choices=CACHE_MODES, default="cache_on")
    parser.add_argument("--point-id", action="append")
    args = parser.parse_args()
    rows = normalize(
        args.raw_dir,
        args.out_dir,
        args.run_id,
        args.repo_root,
        args.expected_operations,
        args.cache_mode,
        set(args.point_id) if args.point_id else None,
    )
    print(f"normalized {len(rows)} Eval10 formal points into {args.out_dir}")


if __name__ == "__main__":
    main()

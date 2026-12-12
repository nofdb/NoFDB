#!/usr/bin/env python3
"""Summarize NoFDB request-level latency TSV files on the CloudLab node.

The full request traces are useful for disputed samples, but pulling every raw
TSV back to the local workstation makes long diagnostics painfully slow. This
tool emits small per-host summary tables that are enough for stage attribution
reports while leaving raw traces on the remote node.
"""

from __future__ import annotations

import argparse
import csv
import math
import os
import socket
import statistics
from collections import defaultdict
from pathlib import Path


def percentile(values: list[float], p: float) -> float | None:
    if not values:
        return None
    ordered = sorted(values)
    if len(ordered) == 1:
        return ordered[0]
    k = (len(ordered) - 1) * (p / 100.0)
    lo = math.floor(k)
    hi = math.ceil(k)
    if lo == hi:
        return ordered[int(k)]
    return ordered[lo] * (hi - k) + ordered[hi] * (k - lo)


def fmt(value: float | None) -> str:
    return "" if value is None else f"{value:.3f}"


def detect_inputs(root: Path) -> list[tuple[str, str, Path]]:
    inputs: list[tuple[str, str, Path]] = []
    for path in root.rglob("*.tsv"):
        if "remote_summary" in path.parts:
            continue
        name = path.name
        if name.endswith(".client_latency.tsv"):
            inputs.append(("client", "client", path))
        elif "breakdown" in path.parts and name.startswith("server_owner_"):
            role = "server"
            for part in path.parent.parts:
                if part.startswith("server_"):
                    role = part
            inputs.append(("server", role, path))
    return sorted(inputs, key=lambda item: str(item[2]))


def summarize_file(
    root: Path,
    host: str,
    kind: str,
    role: str,
    path: Path,
    summary_writer: csv.writer,
    counts_writer: csv.writer,
    routes_writer: csv.writer,
    manifest_writer: csv.writer,
) -> None:
    relative = path.relative_to(root).as_posix()
    values: dict[tuple[str, str, str], list[float]] = defaultdict(list)
    counts: dict[tuple[str, str], int] = defaultdict(int)
    routes: dict[tuple[str, str, str], int] = defaultdict(int)
    rows = 0

    with path.open(newline="") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        fieldnames = reader.fieldnames or []
        metrics = [name for name in fieldnames if name.endswith("_us")]
        for row in reader:
            rows += 1
            op = (row.get("op") or "unknown").lower()
            owner = ""
            if kind == "server":
                owner = row.get("local_owner_id") or row.get("route_owner_id") or ""
            route = row.get("route_owner_id") or ""
            counts[(op, owner)] += 1
            if route:
                routes[(op, owner, route)] += 1
            for metric in metrics:
                raw = row.get(metric, "")
                if raw in ("", None):
                    continue
                try:
                    value = float(raw)
                except ValueError:
                    continue
                if value < 0:
                    continue
                values[(op, owner, metric)].append(value)

    manifest_writer.writerow(
        [
            kind,
            host,
            role,
            relative,
            os.path.getsize(path),
            rows,
            ",".join(sorted({metric for _, _, metric in values})),
        ]
    )

    for (op, owner, metric), metric_values in sorted(values.items()):
        summary_writer.writerow(
            [
                kind,
                host,
                role,
                relative,
                op,
                owner,
                metric,
                len(metric_values),
                fmt(statistics.fmean(metric_values) if metric_values else None),
                fmt(percentile(metric_values, 50)),
                fmt(percentile(metric_values, 90)),
                fmt(percentile(metric_values, 99)),
                fmt(percentile(metric_values, 99.9)),
                fmt(max(metric_values) if metric_values else None),
            ]
        )

    for (op, owner), count in sorted(counts.items()):
        counts_writer.writerow([kind, host, role, relative, op, owner, count])

    for (op, owner, route), count in sorted(routes.items()):
        routes_writer.writerow([kind, host, role, relative, op, owner, route, count])


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", required=True, help="remote stage directory")
    parser.add_argument("--out-dir", help="summary output directory")
    parser.add_argument("--host", default=socket.gethostname().split(".")[0])
    args = parser.parse_args()

    root = Path(args.root).resolve()
    out_dir = Path(args.out_dir).resolve() if args.out_dir else root / "remote_summary"
    out_dir.mkdir(parents=True, exist_ok=True)

    summary_path = out_dir / "latency_summary.tsv"
    counts_path = out_dir / "latency_counts.tsv"
    routes_path = out_dir / "latency_routes.tsv"
    manifest_path = out_dir / "latency_raw_manifest.tsv"

    inputs = detect_inputs(root)
    with summary_path.open("w", newline="") as summary_file, \
            counts_path.open("w", newline="") as counts_file, \
            routes_path.open("w", newline="") as routes_file, \
            manifest_path.open("w", newline="") as manifest_file:
        summary_writer = csv.writer(summary_file, delimiter="\t")
        counts_writer = csv.writer(counts_file, delimiter="\t")
        routes_writer = csv.writer(routes_file, delimiter="\t")
        manifest_writer = csv.writer(manifest_file, delimiter="\t")

        summary_writer.writerow(
            [
                "kind",
                "host",
                "role",
                "source_file",
                "op",
                "owner",
                "metric",
                "count",
                "mean_us",
                "p50_us",
                "p90_us",
                "p99_us",
                "p999_us",
                "max_us",
            ]
        )
        counts_writer.writerow(["kind", "host", "role", "source_file", "op", "owner", "count"])
        routes_writer.writerow(
            ["kind", "host", "role", "source_file", "op", "owner", "route_owner", "count"]
        )
        manifest_writer.writerow(
            ["kind", "host", "role", "source_file", "size_bytes", "rows", "metrics"]
        )

        for kind, role, path in inputs:
            summarize_file(
                root,
                args.host,
                kind,
                role,
                path,
                summary_writer,
                counts_writer,
                routes_writer,
                manifest_writer,
            )

    print(summary_path)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

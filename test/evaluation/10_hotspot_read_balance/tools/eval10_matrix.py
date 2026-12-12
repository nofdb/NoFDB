#!/usr/bin/env python3
"""Generate the fixed Eval10 random/single-hot point order."""

from __future__ import annotations

import argparse
import csv
import sys


THREADS = (1, 2, 4, 8, 16)
CACHE_MODES = ("cache_off", "cache_on")
WORKLOADS = (
    ("read", "random_read", "single_hot_read"),
    ("write", "random_write", "single_hot_write"),
)


def points(cache_mode: str = "cache_on") -> list[dict[str, object]]:
    if cache_mode not in (*CACHE_MODES, "all"):
        raise ValueError(f"invalid cache mode: {cache_mode}")
    cache_modes = CACHE_MODES if cache_mode == "all" else (cache_mode,)
    rows: list[dict[str, object]] = []
    order = 0
    for current_cache_mode in cache_modes:
        cache_suffix = "" if current_cache_mode == "cache_on" else "_cacheoff"
        for workload_index, (workload, uniform_profile, hot_profile) in enumerate(WORKLOADS):
            for thread_index, threads in enumerate(THREADS):
                pair = (
                    ("uniform_random", "uniform", uniform_profile),
                    ("single_hot", "singlehot", hot_profile),
                )
                if (workload_index + thread_index) % 2 == 1:
                    pair = tuple(reversed(pair))
                for distribution, point_distribution, profile in pair:
                    order += 1
                    rows.append(
                        {
                            "order": order,
                            "pair_id": f"{workload}{cache_suffix}_t{threads:02d}",
                            "point_id": (
                                f"{workload}_{point_distribution}{cache_suffix}_t{threads:02d}"
                            ),
                            "workload": workload,
                            "distribution": distribution,
                            "cache_mode": current_cache_mode,
                            "client_threads": threads,
                            "profile": profile,
                        }
                    )
    return rows


def validate(rows: list[dict[str, object]]) -> None:
    cache_modes = {str(row["cache_mode"]) for row in rows}
    if not cache_modes or not cache_modes.issubset(CACHE_MODES):
        raise ValueError(f"invalid cache modes: {sorted(cache_modes)}")
    expected_count = 20 * len(cache_modes)
    if len(rows) != expected_count:
        raise ValueError(f"expected {expected_count} points, found {len(rows)}")
    point_ids = [str(row["point_id"]) for row in rows]
    if len(set(point_ids)) != len(point_ids):
        raise ValueError("point ids are not unique")
    conditions = {
        (
            str(row["workload"]),
            str(row["distribution"]),
            str(row["cache_mode"]),
            int(row["client_threads"]),
        )
        for row in rows
    }
    expected = {
        (workload, distribution, cache_mode, threads)
        for workload, _, _ in WORKLOADS
        for distribution in ("uniform_random", "single_hot")
        for cache_mode in cache_modes
        for threads in THREADS
    }
    if conditions != expected:
        raise ValueError(
            f"matrix mismatch: missing={sorted(expected - conditions)} "
            f"extra={sorted(conditions - expected)}"
        )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--format", choices=("tsv", "shell-plan"), default="tsv")
    parser.add_argument(
        "--cache-mode", choices=(*CACHE_MODES, "all"), default="cache_on"
    )
    args = parser.parse_args()

    rows = points(args.cache_mode)
    validate(rows)
    if args.format == "shell-plan":
        print(
            ",".join(
                f"{row['point_id']}|{row['profile']}|{row['client_threads']}"
                for row in rows
            )
        )
        return

    writer = csv.DictWriter(sys.stdout, fieldnames=list(rows[0]), delimiter="\t")
    writer.writeheader()
    writer.writerows(rows)


if __name__ == "__main__":
    main()

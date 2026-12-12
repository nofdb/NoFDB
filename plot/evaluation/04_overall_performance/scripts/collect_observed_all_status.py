#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from collections import Counter
from pathlib import Path

import prepare_paper_current as pc


SUMMARY_FIELDS = [
    "system",
    "workload",
    "rf",
    "threads",
    "status",
    "throughput_kops",
    "p99_latency_us",
    "server_cpu_time_core_seconds",
    "known_process_cpu_time_core_seconds",
    "kernel_path_residual_cpu_core_seconds",
]


def add_source(
    sources: list[dict[str, str]],
    *,
    system: str,
    run_id: str,
    stage: str,
    layout: str,
    notes: str,
    transport: str | None = None,
    env_system: str | None = None,
) -> None:
    source = {
        "system": system,
        "source_run_id": run_id,
        "stage": stage,
        "layout": layout,
        "notes": notes,
    }
    if transport:
        source["transport"] = transport
    if env_system:
        source["env_system"] = env_system
    sources.append(source)


def build_sources(args: argparse.Namespace) -> list[dict[str, str]]:
    sources: list[dict[str, str]] = []

    for run_id in args.include_cassandra_run_id:
        add_source(
            sources,
            system="cassandra",
            run_id=run_id,
            stage="cassandra_baseline",
            layout="combined_phases",
            notes="Observed all-status Cassandra import.",
        )
    for run_id in args.include_depart_run_id:
        add_source(
            sources,
            system="depart",
            run_id=run_id,
            stage="depart_baseline",
            layout="combined_phases",
            notes="Observed all-status DEPART import.",
        )
    for run_id in args.include_rubbledb_run_id:
        add_source(
            sources,
            system="rubbledb",
            run_id=run_id,
            stage="rubbledb_baseline",
            layout="split_phases",
            notes="Observed all-status RubbleDB import.",
        )
    for run_id in args.include_nofdb_full_rpc_tcp_run_id:
        add_source(
            sources,
            system="nofdb_tcp",
            run_id=run_id,
            stage=pc.NOFDB_FULL_RPC_STAGE,
            layout="nofdb_full_rpc_text",
            transport="tcp",
            notes="Observed all-status NoFDB TCP import. Rows remain diagnostic while the TCP-tail task is open.",
        )
    for run_id in args.include_nofdb_full_rpc_rdma_run_id:
        add_source(
            sources,
            system="nofdb_rdma",
            run_id=run_id,
            stage=pc.NOFDB_FULL_RPC_STAGE,
            layout="nofdb_full_rpc_text",
            transport="rdma",
            notes="Observed all-status NoFDB RDMA import.",
        )
    for run_id in args.include_brpc_rocksdb_rdma_run_id:
        add_source(
            sources,
            system="brpc_rocksdb_rdma",
            env_system="brpc_rocksdb_rdma",
            run_id=run_id,
            stage=pc.BRPC_ROCKSDB_VARIANTS_STAGE,
            layout="split_phases",
            notes="Observed all-status bRPC+RocksDB RPC-rep RDMA import.",
        )
    for run_id in args.include_brpc_rocksdb_blobfs_rep_bdev_rdma_run_id:
        add_source(
            sources,
            system="brpc_rocksdb_blobfs_rep_bdev_rdma",
            env_system="brpc_rocksdb_blobfs_rep_bdev_rdma",
            run_id=run_id,
            stage=pc.BRPC_ROCKSDB_VARIANTS_STAGE,
            layout="split_phases",
            notes="Observed all-status bRPC+RocksDB+BlobFS+rep-bdev RDMA import.",
        )
    for run_id in args.include_brpc_rocksdb_ext4_rep_bdev_rdma_run_id:
        add_source(
            sources,
            system="brpc_rocksdb_ext4_rep_bdev_rdma",
            env_system="brpc_rocksdb_ext4_rep_bdev_rdma",
            run_id=run_id,
            stage=pc.BRPC_ROCKSDB_VARIANTS_STAGE,
            layout="split_phases",
            notes="Observed all-status bRPC+RocksDB+ext4+rep-bdev RDMA import.",
        )

    return sources


def collect_all_rows(raw_root: Path, sources: list[dict[str, str]]) -> tuple[list[dict[str, object]], list[dict[str, object]]]:
    rows: list[dict[str, object]] = []
    manifest: list[dict[str, object]] = []

    for source in sources:
        stage_root = raw_root / source["source_run_id"] / source["stage"]
        remote_stage_root = raw_root / source["source_run_id"] / "remote_outputs" / source["stage"]
        if (
            remote_stage_root.exists()
            and not list(stage_root.glob("*/**/client*/round.env"))
            and list(remote_stage_root.glob("*/**/client*/round.env"))
        ):
            stage_root = remote_stage_root

        source_rows = pc.collect_source_rows(source, stage_root)
        rows.extend(source_rows)
        counts = Counter(str(row["status"]) for row in source_rows)
        manifest.append({
            "system": source["system"],
            "source_run_id": source["source_run_id"],
            "stage": source["stage"],
            "rows": len(source_rows),
            "status_counts": ",".join(f"{status}={count}" for status, count in sorted(counts.items())),
        })

    system_order = [
        "cassandra",
        "depart",
        "rubbledb",
        "brpc_rocksdb_rdma",
        "brpc_rocksdb_blobfs_rep_bdev_rdma",
        "brpc_rocksdb_ext4_rep_bdev_rdma",
        "nofdb_tcp",
        "nofdb_rdma",
    ]
    order = {system: idx for idx, system in enumerate(system_order)}
    rows.sort(key=lambda row: (
        int(row["replication_factor"]),
        pc.order_index(pc.WORKLOAD_ORDER, str(row["workload"])),
        order.get(str(row["system"]), 99),
        pc.order_index(pc.THREAD_ORDER, int(row["client_threads"])),
    ))
    return rows, manifest


def summary_row(row: dict[str, object]) -> dict[str, object]:
    return {
        "system": row["system"],
        "workload": row["workload"],
        "rf": row["replication_factor"],
        "threads": row["client_threads"],
        "status": row["status"],
        "throughput_kops": row["throughput_kops"],
        "p99_latency_us": row["p99_latency_us"],
        "server_cpu_time_core_seconds": row["server_cpu_time_core_seconds"],
        "known_process_cpu_time_core_seconds": row["known_process_cpu_time_core_seconds"],
        "kernel_path_residual_cpu_core_seconds": row["kernel_path_residual_cpu_core_seconds"],
    }


def write_markdown_summary(path: Path, rows: list[dict[str, object]], manifest: list[dict[str, object]]) -> None:
    status_counts = Counter(str(row["status"]) for row in rows)
    lines = [
        "# Observed All-Status Summary",
        "",
        "This table is for Experiment 04 observed-matrix inspection. It preserves all parser statuses, including `bad_cpu_window` and cleanup annotations, and does not replace strict paper-current promotion gates.",
        "",
        f"- Rows: {len(rows)}",
        "- Status counts: " + ", ".join(f"`{k}={v}`" for k, v in sorted(status_counts.items())),
        "",
        "## Sources",
        "",
        "| system | source_run_id | rows | status_counts |",
        "| --- | --- | ---: | --- |",
    ]
    for item in manifest:
        lines.append(
            f"| {item['system']} | `{item['source_run_id']}` | {item['rows']} | `{item['status_counts']}` |"
        )
    lines.append("")
    path.write_text("\n".join(lines) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw-root", type=Path, default=pc.repo_root() / "data/evaluation/04_overall_performance/raw")
    parser.add_argument("--output-dir", type=Path, required=True)
    parser.add_argument("--include-cassandra-run-id", action="append", default=[])
    parser.add_argument("--include-depart-run-id", action="append", default=[])
    parser.add_argument("--include-rubbledb-run-id", action="append", default=[])
    parser.add_argument("--include-nofdb-full-rpc-tcp-run-id", action="append", default=[])
    parser.add_argument("--include-nofdb-full-rpc-rdma-run-id", action="append", default=[])
    parser.add_argument("--include-brpc-rocksdb-rdma-run-id", action="append", default=[])
    parser.add_argument("--include-brpc-rocksdb-blobfs-rep-bdev-rdma-run-id", action="append", default=[])
    parser.add_argument("--include-brpc-rocksdb-ext4-rep-bdev-rdma-run-id", action="append", default=[])
    args = parser.parse_args()

    sources = build_sources(args)
    rows, manifest = collect_all_rows(args.raw_root, sources)

    args.output_dir.mkdir(parents=True, exist_ok=True)
    pc.write_tsv(args.output_dir / "observed_all_status_metrics.tsv", rows, pc.FIELDNAMES)
    pc.write_tsv(args.output_dir / "observed_all_status_manifest.tsv", manifest)
    summary = [summary_row(row) for row in rows]
    pc.write_tsv(args.output_dir / "observed_all_status_summary.tsv", summary, SUMMARY_FIELDS)
    pc.write_tsv(args.output_dir / "observed_all_status_summary_by_rf.tsv", summary, SUMMARY_FIELDS)
    write_markdown_summary(args.output_dir / "observed_all_status_summary.md", rows, manifest)
    print(f"wrote {len(rows)} observed rows to {args.output_dir}")


if __name__ == "__main__":
    main()

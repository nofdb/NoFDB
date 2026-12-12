#!/usr/bin/env python3

import argparse
import csv
from pathlib import Path


STATUS_CHECKS = [
    ("internal_ip_status", "internal_ip"),
    ("target_bdf_status", "target_bdf_seen"),
    ("target_bdf_safe_status", "target_bdf_safe"),
    ("setup_config_status", "revision_config_synced"),
    ("spdk_root_exists", "spdk_root_exists"),
    ("pyelftools_status", "pyelftools_available"),
    ("stale_dpdk_build_status", "no_stale_dpdk_build_tmp"),
    ("hugepages_status", "hugepages_configured"),
]


NORMALIZED_FIELDS = [
    "experiment_id",
    "iteration_id",
    "node_alias",
    "manifest_node",
    "hostname",
    "timestamp",
    "expected_internal_ip",
    "detected_internal_ips",
    "internal_ip_status",
    "target_bdf",
    "target_bdf_status",
    "target_bdf_safe_status",
    "target_bdf_line",
    "target_block_devices",
    "target_mounts",
    "root_source",
    "nvme_inventory",
    "block_inventory",
    "hugemem_mb",
    "hugepages_total",
    "hugepages_free",
    "hugepages_rsvd",
    "hugepages_status",
    "spdk_root",
    "spdk_root_exists",
    "spdk_git",
    "meson_version",
    "ninja_version",
    "pyelftools_status",
    "stale_dpdk_build_status",
    "setup_config_status",
    "formal_data_test",
]


def parse_env_file(path: Path) -> dict:
    record = {}
    with path.open("r", encoding="utf-8") as handle:
        for raw_line in handle:
            line = raw_line.rstrip("\n")
            if not line or "=" not in line:
                continue
            key, value = line.split("=", 1)
            record[key] = value
    return record


def status_to_value(status: str) -> int:
    return 1 if status == "PASS" else 0


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo-root", required=True)
    parser.add_argument("--experiment-id", required=True)
    parser.add_argument("--iteration-id", required=True)
    args = parser.parse_args()

    repo_root = Path(args.repo_root)
    data_root = repo_root / "data" / "revision" / args.experiment_id
    iter_dir = data_root / "iterations" / args.iteration_id
    raw_dir = iter_dir / "raw" / "preflight"
    normalized_dir = iter_dir / "normalized"
    metrics_dir = iter_dir / "metrics"
    paper_current_dir = data_root / "paper_current"

    normalized_dir.mkdir(parents=True, exist_ok=True)
    metrics_dir.mkdir(parents=True, exist_ok=True)
    paper_current_dir.mkdir(parents=True, exist_ok=True)

    raw_paths = sorted(raw_dir.glob("*.env"))
    if not raw_paths:
        raise SystemExit(f"no preflight env files found under {raw_dir}")

    records = []
    for path in raw_paths:
        record = parse_env_file(path)
        record.setdefault("experiment_id", args.experiment_id)
        record.setdefault("iteration_id", args.iteration_id)
        record["source_raw_path"] = str(path.relative_to(repo_root))
        records.append(record)

    normalized_path = normalized_dir / "preflight_node_status.csv"
    with normalized_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=NORMALIZED_FIELDS)
        writer.writeheader()
        for record in records:
            writer.writerow({field: record.get(field, "") for field in NORMALIZED_FIELDS})

    metric_fields = [
        "source_row_id",
        "experiment_id",
        "iteration_id",
        "node_alias",
        "check",
        "value",
        "unit",
        "caveat",
    ]
    metric_rows = []
    source_rows = []
    row_id = 1
    for record in records:
        caveat = "preflight_only_not_formal_data"
        for key, check_name in STATUS_CHECKS:
            status = record.get(key, "FAIL")
            source_row_id = f"preflight_{row_id:04d}"
            metric_rows.append(
                {
                    "source_row_id": source_row_id,
                    "experiment_id": args.experiment_id,
                    "iteration_id": args.iteration_id,
                    "node_alias": record.get("node_alias", ""),
                    "check": check_name,
                    "value": status_to_value(status),
                    "unit": "pass=1",
                    "caveat": caveat,
                }
            )
            source_rows.append(
                {
                    "source_row_id": source_row_id,
                    "experiment_id": args.experiment_id,
                    "iteration_id": args.iteration_id,
                    "source_raw_path": record.get("source_raw_path", ""),
                    "source_normalized_path": str(normalized_path.relative_to(repo_root)),
                    "source_metrics_path": str(
                        (metrics_dir / "preflight_pipeline_metrics.csv").relative_to(repo_root)
                    ),
                    "node_alias": record.get("node_alias", ""),
                    "check": check_name,
                    "selection_reason": "pipeline_preflight_only",
                    "caveat": caveat,
                }
            )
            row_id += 1

    metrics_path = metrics_dir / "preflight_pipeline_metrics.csv"
    with metrics_path.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=metric_fields)
        writer.writeheader()
        writer.writerows(metric_rows)

    paper_current_metrics = paper_current_dir / "preflight_pipeline_check.csv"
    with paper_current_metrics.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=metric_fields)
        writer.writeheader()
        writer.writerows(metric_rows)

    manifest_fields = [
        "source_row_id",
        "experiment_id",
        "iteration_id",
        "source_raw_path",
        "source_normalized_path",
        "source_metrics_path",
        "node_alias",
        "check",
        "selection_reason",
        "caveat",
    ]
    paper_current_manifest = paper_current_dir / "preflight_source_manifest.csv"
    with paper_current_manifest.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=manifest_fields)
        writer.writeheader()
        writer.writerows(source_rows)

    print(f"WROTE {normalized_path}")
    print(f"WROTE {metrics_path}")
    print(f"WROTE {paper_current_metrics}")
    print(f"WROTE {paper_current_manifest}")


if __name__ == "__main__":
    main()

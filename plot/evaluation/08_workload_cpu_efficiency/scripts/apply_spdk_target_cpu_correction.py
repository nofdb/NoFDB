#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import json
import math
import shlex
import shutil
import subprocess
from pathlib import Path, PurePosixPath
from typing import Any


AFFECTED_METHODS = {"NoFDB TCP", "NoFDB RDMA", "ext4 rep-bdev", "BlobFS rep-bdev"}
BRPC_VARIANTS = {
    "ext4 rep-bdev": "brpc_rocksdb_ext4_rep_bdev_rdma",
    "BlobFS rep-bdev": "brpc_rocksdb_blobfs_rep_bdev_rdma",
}
REMOTE_PREFIX = "/users/cooliang/setups/NoFDB"


REMOTE_SUMMARY_CODE = r"""
import csv, glob, json, math, sys

requests = json.load(sys.stdin)

def to_float(value):
    try:
        if value in ("", "NA", None):
            return math.nan
        return float(value)
    except Exception:
        return math.nan

def summarize(pattern, fallback_wall):
    out = {
        "pattern": pattern,
        "files": 0,
        "target_rows": 0,
        "target_original_user": 0.0,
        "target_original_system": 0.0,
        "target_original_steal": 0.0,
        "target_original_total": 0.0,
        "target_corrected_user": 0.0,
        "target_corrected_system": 0.0,
        "target_corrected_steal": 0.0,
        "target_corrected_total": 0.0,
    }
    for path in sorted(glob.glob(pattern, recursive=True)):
        out["files"] += 1
        with open(path, newline="", encoding="utf-8") as handle:
            for row in csv.DictReader(handle, delimiter="\t"):
                if row.get("process_label") != "spdk_nvmf_target":
                    continue
                out["target_rows"] += 1
                user = to_float(row.get("user_cpu_core_seconds"))
                system = to_float(row.get("system_cpu_core_seconds"))
                steal = to_float(row.get("steal_cpu_core_seconds"))
                total = to_float(row.get("cpu_core_seconds"))
                if not math.isfinite(user): user = 0.0
                if not math.isfinite(system): system = 0.0
                if not math.isfinite(steal): steal = 0.0
                if not math.isfinite(total): total = user + system + steal
                start_ns = to_float(row.get("start_timestamp_epoch_ns"))
                end_ns = to_float(row.get("end_timestamp_epoch_ns"))
                duration = (end_ns - start_ns) / 1_000_000_000.0 if math.isfinite(start_ns) and math.isfinite(end_ns) and end_ns > start_ns else fallback_wall
                cap = min(total, duration) if math.isfinite(duration) and duration > 0 else total
                ratio = cap / total if total > 0 else 1.0
                out["target_original_user"] += user
                out["target_original_system"] += system
                out["target_original_steal"] += steal
                out["target_original_total"] += total
                out["target_corrected_user"] += user * ratio
                out["target_corrected_system"] += system * ratio
                out["target_corrected_steal"] += steal * ratio
                out["target_corrected_total"] += cap
    return out

print(json.dumps([summarize(item["pattern"], float(item.get("fallback_wall") or 0.0)) for item in requests]))
"""


def repo_root() -> Path:
    return Path(__file__).resolve().parents[4]


def read_rows(path: Path) -> tuple[list[str], list[dict[str, str]]]:
    with path.open(newline="", encoding="utf-8") as handle:
        reader = csv.DictReader(handle, delimiter="\t")
        return list(reader.fieldnames or []), list(reader)


def write_rows(path: Path, fields: list[str], rows: list[dict[str, str]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    with tmp.open("w", newline="", encoding="utf-8") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, delimiter="\t")
        writer.writeheader()
        writer.writerows(rows)
    tmp.replace(path)


def to_float(value: str | None) -> float:
    try:
        if value in {"", "NA", "nan", "-nan", None}:
            return math.nan
        return float(value)
    except ValueError:
        return math.nan


def format_float(value: float) -> str:
    return f"{value:.6f}" if math.isfinite(value) else "NA"


def raw_root_from_source(source_path: str) -> str:
    marker = "/raw/"
    if marker not in source_path:
        raise ValueError(f"source_path has no raw component: {source_path}")
    before, after = source_path.split(marker, 1)
    run_id = after.split("/", 1)[0]
    return before + marker + run_id


def localize(path: str, root: Path) -> str:
    if path.startswith(REMOTE_PREFIX):
        return str(root) + path[len(REMOTE_PREFIX):]
    return path


def remotize(path: str, root: Path) -> str:
    root_text = str(root)
    if path.startswith(root_text):
        return REMOTE_PREFIX + path[len(root_text):]
    return path


def nofdb_label(source_path: str) -> str:
    name = PurePosixPath(source_path).name
    if name.endswith(".export.log"):
        name = name[: -len(".export.log")]
    return name.replace(".", "_")


def parse_threads(source_path: str, default: int = 16) -> int:
    name = source_path
    import re

    for pattern in (r"_t(\d+)(?:/|$)", r"threads-(\d+)", r"_(\d+)ct_"):
        match = re.search(pattern, name)
        if match:
            return int(match.group(1))
    return default


def cpu_pattern(row: dict[str, str], experiment: str, root: Path, remote: bool) -> str:
    source = row["source_path"]
    source = remotize(source, root) if remote else localize(source, root)
    raw_root = raw_root_from_source(source)
    method = row["method"]
    if method in {"NoFDB TCP", "NoFDB RDMA"}:
        label = nofdb_label(source)
        return f"{raw_root}/opt14_ycsb_tcp_rdma_load/**/server_*/{label}_cpu_accounting.tsv"

    variant = BRPC_VARIANTS[method]
    if experiment == "06_ycsb":
        workload = row["workload"]
        phase_label = "load" if workload == "load" else f"run_{workload}"
        rf = row["replication_factor"]
        threads = parse_threads(source)
        return f"{raw_root}/brpc_rocksdb_variants/**/{variant}_rf{rf}_t{threads}/server_*/{phase_label}_cpu_accounting.tsv"

    point_name = PurePosixPath(source).parent.parent.name
    return f"{raw_root}/brpc_rocksdb_variants/**/{point_name}/server_*/run_twitter_trace_cpu_accounting.tsv"


def summarize_files(paths: list[Path], fallback_wall: float) -> dict[str, Any]:
    out: dict[str, Any] = {
        "files": len(paths),
        "target_rows": 0,
        "target_original_user": 0.0,
        "target_original_system": 0.0,
        "target_original_steal": 0.0,
        "target_original_total": 0.0,
        "target_corrected_user": 0.0,
        "target_corrected_system": 0.0,
        "target_corrected_steal": 0.0,
        "target_corrected_total": 0.0,
    }
    for path in sorted(paths):
        with path.open(newline="", encoding="utf-8") as handle:
            for row in csv.DictReader(handle, delimiter="\t"):
                if row.get("process_label") != "spdk_nvmf_target":
                    continue
                out["target_rows"] += 1
                user = to_float(row.get("user_cpu_core_seconds"))
                system = to_float(row.get("system_cpu_core_seconds"))
                steal = to_float(row.get("steal_cpu_core_seconds"))
                total = to_float(row.get("cpu_core_seconds"))
                user = user if math.isfinite(user) else 0.0
                system = system if math.isfinite(system) else 0.0
                steal = steal if math.isfinite(steal) else 0.0
                total = total if math.isfinite(total) else user + system + steal
                start_ns = to_float(row.get("start_timestamp_epoch_ns"))
                end_ns = to_float(row.get("end_timestamp_epoch_ns"))
                duration = (
                    (end_ns - start_ns) / 1_000_000_000.0
                    if math.isfinite(start_ns) and math.isfinite(end_ns) and end_ns > start_ns
                    else fallback_wall
                )
                cap = min(total, duration) if math.isfinite(duration) and duration > 0 else total
                ratio = cap / total if total > 0 else 1.0
                out["target_original_user"] += user
                out["target_original_system"] += system
                out["target_original_steal"] += steal
                out["target_original_total"] += total
                out["target_corrected_user"] += user * ratio
                out["target_corrected_system"] += system * ratio
                out["target_corrected_steal"] += steal * ratio
                out["target_corrected_total"] += cap
    return out


def collect_summaries(
    rows: list[tuple[str, dict[str, str]]],
    root: Path,
    remote_host: str,
) -> dict[tuple[str, str], dict[str, Any]]:
    local_results: dict[tuple[str, str], dict[str, Any]] = {}
    remote_requests: list[dict[str, Any]] = []
    for experiment, row in rows:
        key = (experiment, row["source_path"])
        fallback_wall = to_float(row.get("phase_wall_seconds"))
        fallback_wall = fallback_wall if math.isfinite(fallback_wall) else 0.0
        local_pattern = cpu_pattern(row, experiment, root, remote=False)
        local_files = [Path(path) for path in sorted(Path().glob(local_pattern))] if not local_pattern.startswith("/") else [Path(path) for path in sorted(__import__("glob").glob(local_pattern, recursive=True))]
        if local_files:
            local_results[key] = summarize_files(local_files, fallback_wall)
            local_results[key]["pattern"] = local_pattern
            local_results[key]["location"] = "local"
            continue
        remote_pattern = cpu_pattern(row, experiment, root, remote=True)
        remote_requests.append({"key": list(key), "pattern": remote_pattern, "fallback_wall": fallback_wall})

    if remote_requests:
        try:
            proc = subprocess.run(
                [
                    "ssh",
                    "-o",
                    "BatchMode=yes",
                    "-o",
                    "ConnectTimeout=10",
                    remote_host,
                    "python3 -c " + shlex.quote(REMOTE_SUMMARY_CODE),
                ],
                input=json.dumps(remote_requests),
                text=True,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                check=True,
            )
        except subprocess.CalledProcessError as exc:
            raise SystemExit(
                "remote CPU summary failed\n"
                f"returncode={exc.returncode}\n"
                f"stdout={exc.stdout}\n"
                f"stderr={exc.stderr}\n"
            ) from exc
        remote_summaries = json.loads(proc.stdout)
        for request, summary in zip(remote_requests, remote_summaries):
            key = tuple(request["key"])  # type: ignore[arg-type]
            summary["location"] = "remote"
            local_results[key] = summary
    return local_results


def ensure_fields(fields: list[str]) -> list[str]:
    out = list(fields)
    inserts = [
        ("spdk_target_original_cpu_core_seconds", "cpu_detail"),
        ("spdk_target_corrected_cpu_core_seconds", "spdk_target_original_cpu_core_seconds"),
        ("spdk_target_cpu_core_seconds_delta", "spdk_target_corrected_cpu_core_seconds"),
        ("cpu_correction_status", "spdk_target_cpu_core_seconds_delta"),
        ("cpu_correction_detail", "cpu_correction_status"),
    ]
    for field, after in inserts:
        if field in out:
            continue
        idx = out.index(after) + 1 if after in out else len(out)
        out.insert(idx, field)
    return out


def apply_correction_to_table(
    experiment: str,
    table_path: Path,
    summaries: dict[tuple[str, str], dict[str, Any]],
) -> tuple[list[dict[str, str]], list[dict[str, str]]]:
    fields, rows = read_rows(table_path)
    fields = ensure_fields(fields)
    audit: list[dict[str, str]] = []
    for row in rows:
        if row["method"] not in AFFECTED_METHODS:
            row["cpu_correction_status"] = row.get("cpu_correction_status") or "not_applicable"
            row["cpu_correction_detail"] = row.get("cpu_correction_detail") or "no_spdk_nvmf_target"
            continue
        if row.get("cpu_correction_status") == "spdk_target_cap_1core":
            audit.append({
                "source_experiment": experiment,
                "method": row["method"],
                "replication_factor": row["replication_factor"],
                "workload": row.get("workload") or row.get("trace") or "",
                "throughput_kops": row.get("throughput_kops", "NA"),
                "phase_wall_seconds": row.get("phase_wall_seconds", "NA"),
                "server_count": row.get("server_count", "NA"),
                "original_total_cpu_core_seconds": "already_corrected",
                "target_original_cpu_core_seconds": row.get("spdk_target_original_cpu_core_seconds", "NA"),
                "target_corrected_cpu_core_seconds": row.get("spdk_target_corrected_cpu_core_seconds", "NA"),
                "target_cpu_core_seconds_delta": row.get("spdk_target_cpu_core_seconds_delta", "NA"),
                "corrected_total_cpu_core_seconds": row.get("total_cpu_core_seconds", "NA"),
                "corrected_avg_cpu_cores": row.get("avg_cpu_cores", "NA"),
                "corrected_avg_cpu_cores_per_server": row.get("avg_cpu_cores_per_server", "NA"),
                "corrected_cpu_efficiency_kops_per_core": row.get("cpu_efficiency_kops_per_core", "NA"),
                "target_rows": "already_corrected",
                "cpu_files": "already_corrected",
                "location": "already_corrected",
                "source_run_id": row.get("source_run_id", ""),
                "source_path": row.get("source_path", ""),
            })
            continue
        key = (experiment, row["source_path"])
        summary = summaries.get(key)
        if not summary or int(summary.get("target_rows") or 0) == 0:
            raise SystemExit(f"missing spdk target accounting for {experiment} {row['method']} {row['source_path']}")

        original_total = to_float(row.get("total_cpu_core_seconds"))
        original_user = to_float(row.get("user_cpu_core_seconds"))
        original_system = to_float(row.get("system_cpu_core_seconds"))
        original_steal = to_float(row.get("steal_cpu_core_seconds"))
        wall = to_float(row.get("phase_wall_seconds"))
        throughput = to_float(row.get("throughput_kops"))
        server_count = int(row.get("server_count") or 0)
        target_original = float(summary["target_original_total"])
        target_corrected = float(summary["target_corrected_total"])
        delta_total = target_original - target_corrected
        delta_user = float(summary["target_original_user"]) - float(summary["target_corrected_user"])
        delta_system = float(summary["target_original_system"]) - float(summary["target_corrected_system"])
        delta_steal = float(summary["target_original_steal"]) - float(summary["target_corrected_steal"])

        corrected_total = original_total - delta_total
        corrected_user = original_user - delta_user if math.isfinite(original_user) else math.nan
        corrected_system = original_system - delta_system if math.isfinite(original_system) else math.nan
        corrected_steal = original_steal - delta_steal if math.isfinite(original_steal) else math.nan
        avg_cpu = corrected_total / wall if math.isfinite(corrected_total) and math.isfinite(wall) and wall > 0 else math.nan
        avg_cpu_per_server = avg_cpu / server_count if math.isfinite(avg_cpu) and server_count > 0 else math.nan
        efficiency = throughput / avg_cpu_per_server if math.isfinite(throughput) and math.isfinite(avg_cpu_per_server) and avg_cpu_per_server > 0 else math.nan

        row["total_cpu_core_seconds"] = format_float(corrected_total)
        row["user_cpu_core_seconds"] = format_float(corrected_user)
        row["system_cpu_core_seconds"] = format_float(corrected_system)
        row["steal_cpu_core_seconds"] = format_float(corrected_steal)
        row["avg_cpu_cores"] = format_float(avg_cpu)
        row["avg_cpu_cores_per_server"] = format_float(avg_cpu_per_server)
        row["cpu_efficiency_kops_per_core"] = format_float(efficiency)
        row["spdk_target_original_cpu_core_seconds"] = format_float(target_original)
        row["spdk_target_corrected_cpu_core_seconds"] = format_float(target_corrected)
        row["spdk_target_cpu_core_seconds_delta"] = format_float(delta_total)
        row["cpu_correction_status"] = "spdk_target_cap_1core"
        row["cpu_correction_detail"] = f"{summary.get('location','unknown')} target_rows={summary['target_rows']} files={summary['files']}"

        audit.append({
            "source_experiment": experiment,
            "method": row["method"],
            "replication_factor": row["replication_factor"],
            "workload": row.get("workload") or row.get("trace") or "",
            "throughput_kops": row.get("throughput_kops", "NA"),
            "phase_wall_seconds": row.get("phase_wall_seconds", "NA"),
            "server_count": row.get("server_count", "NA"),
            "original_total_cpu_core_seconds": format_float(original_total),
            "target_original_cpu_core_seconds": format_float(target_original),
            "target_corrected_cpu_core_seconds": format_float(target_corrected),
            "target_cpu_core_seconds_delta": format_float(delta_total),
            "corrected_total_cpu_core_seconds": format_float(corrected_total),
            "corrected_avg_cpu_cores": row["avg_cpu_cores"],
            "corrected_avg_cpu_cores_per_server": row["avg_cpu_cores_per_server"],
            "corrected_cpu_efficiency_kops_per_core": row["cpu_efficiency_kops_per_core"],
            "target_rows": str(summary["target_rows"]),
            "cpu_files": str(summary["files"]),
            "location": str(summary.get("location", "")),
            "source_run_id": row.get("source_run_id", ""),
            "source_path": row.get("source_path", ""),
        })
    write_rows(table_path, fields, rows)
    return rows, audit


def write_audit(path: Path, rows: list[dict[str, str]]) -> None:
    fields = [
        "source_experiment",
        "method",
        "replication_factor",
        "workload",
        "throughput_kops",
        "phase_wall_seconds",
        "server_count",
        "original_total_cpu_core_seconds",
        "target_original_cpu_core_seconds",
        "target_corrected_cpu_core_seconds",
        "target_cpu_core_seconds_delta",
        "corrected_total_cpu_core_seconds",
        "corrected_avg_cpu_cores",
        "corrected_avg_cpu_cores_per_server",
        "corrected_cpu_efficiency_kops_per_core",
        "target_rows",
        "cpu_files",
        "location",
        "source_run_id",
        "source_path",
    ]
    write_rows(path, fields, rows)


def main() -> None:
    root = repo_root()
    parser = argparse.ArgumentParser()
    parser.add_argument("--remote-host", default="root@clnode382.clemson.cloudlab.us")
    parser.add_argument("--ycsb-table", type=Path, default=root / "data/evaluation/06_ycsb_twitter_workloads/paper_current/ycsb_cpu_efficiency.tsv")
    parser.add_argument("--ycsb-data-copy", type=Path, default=None)
    parser.add_argument("--twitter-table", type=Path, default=root / "data/evaluation/07_twitter_trace_workloads/paper_current/twitter_cpu_efficiency.tsv")
    parser.add_argument("--audit-out", type=Path, default=root / "data/evaluation/08_workload_cpu_efficiency/paper_current/spdk_target_cpu_mask_correction_audit.tsv")
    args = parser.parse_args()

    table_specs = [
        ("06_ycsb", args.ycsb_table),
        ("07_twitter", args.twitter_table),
    ]
    affected: list[tuple[str, dict[str, str]]] = []
    for experiment, path in table_specs:
        _, rows = read_rows(path)
        affected.extend((experiment, row) for row in rows if row["method"] in AFFECTED_METHODS)

    summaries = collect_summaries(affected, root, args.remote_host)
    audit_rows: list[dict[str, str]] = []
    for experiment, path in table_specs:
        _, audit = apply_correction_to_table(experiment, path, summaries)
        audit_rows.extend(audit)
        print(f"corrected_table={path}")
    if args.ycsb_data_copy:
        args.ycsb_data_copy.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(args.ycsb_table, args.ycsb_data_copy)
        print(f"synced_ycsb_data_copy={args.ycsb_data_copy}")
    write_audit(args.audit_out, audit_rows)
    print(f"audit={args.audit_out}")
    print(f"corrected_rows={len(audit_rows)}")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3

import argparse
import csv
import json
import re
from pathlib import Path


def fail(message):
    raise SystemExit(f"[s3-decompose] ERROR: {message}")


def read_text(path):
    return path.read_text(errors="replace")


def first_match(text, pattern, cast=float):
    match = re.search(pattern, text, re.MULTILINE)
    if not match:
        return None
    value = match.group(1)
    if cast is None:
        return value
    return cast(value)


def parse_latency_line(text, label):
    pattern = (
        rf"{re.escape(label)} \(us\):\s*([0-9.]+),\s*"
        r"P90 \(us\):\s*([0-9.]+),\s*"
        r"P99 \(us\):\s*([0-9.]+),\s*"
        r"P99\.9 \(us\):\s*([0-9.]+)"
    )
    match = re.search(pattern, text)
    if not match:
        return {}
    return {
        "avg_us": float(match.group(1)),
        "p90_us": float(match.group(2)),
        "p99_us": float(match.group(3)),
        "p999_us": float(match.group(4)),
    }


def parse_percentiles(text):
    match = re.search(
        r"Percentiles\(us\):\s*P50:\s*([0-9.]+)\s*"
        r"P90:\s*([0-9.]+)\s*P99:\s*([0-9.]+)\s*"
        r"P99\.9:\s*([0-9.]+)\s*P99\.99:\s*([0-9.]+)",
        text,
    )
    if not match:
        return {}
    return {
        "p50_us": float(match.group(1)),
        "p90_us": float(match.group(2)),
        "p99_us": float(match.group(3)),
        "p999_us": float(match.group(4)),
        "p9999_us": float(match.group(5)),
    }


def round_name_from_path(path):
    name = path.name
    for suffix in (
        ".export.log",
        "_process_cpu.csv",
        ".nofdb_diag.request_trace.csv",
        ".request_trace.csv",
        ".nofdb_diag.csv",
        ".log",
    ):
        if name.endswith(suffix):
            return name[: -len(suffix)]
    return path.stem


def path_part(path, prefix):
    for part in path.parts:
        if part.startswith(prefix):
            return part
    return ""


def parse_client_export(path, stage_dir):
    text = read_text(path)
    metrics = {
        "role": "client",
        "host": path.relative_to(stage_dir).parts[0],
        "round": round_name_from_path(path),
        "path": str(path),
        "db": None,
        "workload_file": None,
        "threads": None,
        "load_duration_sec": first_match(text, r"# Load duration \(sec\):\s*([0-9.]+)"),
        "load_records": first_match(text, r"# Loading records:\s*([0-9]+)", int),
        "target_duration_sec": first_match(text, r"# Load target duration \(sec\):\s*([0-9.]+)"),
        "throughput_kops": first_match(text, r"# Load throughput \(KOPS\):\s*([0-9.]+)"),
        "op_count": first_match(text, r"Count:\s*([0-9]+)", int),
        "avg_us": first_match(text, r"Count:\s*[0-9]+\s+Average:\s*([0-9.]+)"),
        "stddev_us": first_match(text, r"StdDev:\s*([0-9.]+)"),
    }
    first_line = text.splitlines()[1] if text.startswith("\n") and len(text.splitlines()) > 1 else text.splitlines()[0] if text.splitlines() else ""
    parts = first_line.split()
    if len(parts) >= 3:
        metrics["db"] = parts[0]
        metrics["workload_file"] = parts[1]
        try:
            metrics["threads"] = int(parts[2])
        except ValueError:
            metrics["threads"] = parts[2]
    metrics.update(parse_percentiles(text))
    return metrics


def parse_server_log(path, stage_dir):
    text = read_text(path)
    db_latency = parse_latency_line(text, "Avg DB latency")
    process_latency = parse_latency_line(text, "Avg process latency")
    write_latency = parse_latency_line(text, "Avg write (insert, update) latency")
    server_dir = path_part(path, "server_")
    metrics = {
        "role": "server",
        "host": path.relative_to(stage_dir).parts[0],
        "server": server_dir,
        "round": round_name_from_path(path),
        "path": str(path),
        "total_requests": first_match(text, r"Total requests:\s*([0-9]+)", int),
        "total_bytes": first_match(text, r"Total bytes:\s*([0-9]+)", int),
        "avg_db_us": db_latency.get("avg_us"),
        "p90_db_us": db_latency.get("p90_us"),
        "p99_db_us": db_latency.get("p99_us"),
        "p999_db_us": db_latency.get("p999_us"),
        "avg_process_us": process_latency.get("avg_us"),
        "p90_process_us": process_latency.get("p90_us"),
        "p99_process_us": process_latency.get("p99_us"),
        "p999_process_us": process_latency.get("p999_us"),
        "avg_write_us": write_latency.get("avg_us"),
        "p99_write_us": write_latency.get("p99_us"),
        "avg_cpu_log_percent": first_match(text, r"Avg CPU utilization \(percent\):\s*([0-9.]+)"),
        "elapsed_sec": first_match(text, r"Eplased time \(sec\):\s*([0-9.]+)"),
        "throughput_mbs": first_match(text, r"Throughput \(MB/s\):\s*([0-9.]+)"),
        "qps_k": first_match(text, r"QPS \(k\):\s*([0-9.]+)"),
        "opened": "[INFO] NoFDB opened successfully" in text,
        "stage_end": "===== Stage End =====" in text,
    }
    for pct in ("avg", "p90", "p99", "p999"):
        process = metrics.get(f"{pct}_process_us")
        db = metrics.get(f"{pct}_db_us")
        metrics[f"{pct}_dispatch_us"] = round(process - db, 6) if process is not None and db is not None else None
    return metrics


def parse_cpu_csv(path, stage_dir):
    samples = []
    with path.open(newline="") as handle:
        for row in csv.DictReader(handle):
            try:
                samples.append(
                    {
                        "timestamp_epoch": int(float(row.get("timestamp_epoch", "0"))),
                        "pid": int(row.get("pid", "0")),
                        "cpu_percent": float(row.get("cpu_percent", "0")),
                        "rss_kb": int(float(row.get("rss_kb", "0"))),
                        "vsz_kb": int(float(row.get("vsz_kb", "0"))),
                    }
                )
            except ValueError:
                continue
    server_dir = path_part(path, "server_")
    if not samples:
        return {
            "host": path.relative_to(stage_dir).parts[0],
            "server": server_dir,
            "round": round_name_from_path(path),
            "path": str(path),
            "cpu_samples": 0,
        }
    cpu_values = [sample["cpu_percent"] for sample in samples]
    return {
        "host": path.relative_to(stage_dir).parts[0],
        "server": server_dir,
        "round": round_name_from_path(path),
        "path": str(path),
        "cpu_samples": len(samples),
        "cpu_avg_percent": sum(cpu_values) / len(cpu_values),
        "cpu_max_percent": max(cpu_values),
        "cpu_last_percent": samples[-1]["cpu_percent"],
        "rss_last_kb": samples[-1]["rss_kb"],
        "rss_max_kb": max(sample["rss_kb"] for sample in samples),
        "first_timestamp_epoch": samples[0]["timestamp_epoch"],
        "last_timestamp_epoch": samples[-1]["timestamp_epoch"],
    }


def parse_target_logs(raw_dir):
    target_root = raw_dir / "prepare_nof_targets"
    targets = []
    if not target_root.exists():
        return targets
    for meta in sorted(target_root.glob("*/server_*/target.meta")):
        text = read_text(meta)
        nvmf_log = meta.parent / "nvmf_tgt.log"
        setup_status = meta.parent / "setup_status.log"
        targets.append(
            {
                "host": meta.relative_to(target_root).parts[0],
                "server": path_part(meta, "server_"),
                "target_meta": str(meta),
                "nvmf_log": str(nvmf_log) if nvmf_log.exists() else None,
                "setup_status": str(setup_status) if setup_status.exists() else None,
                "bdf": first_match(text, r"^bdf=(.+)$", None),
                "nvme_ctlr": first_match(text, r"^nvme_ctlr=(.+)$", None),
                "target_ip": first_match(text, r"^target_ip=(.+)$", None),
                "nqn": first_match(text, r"^nqn=(.+)$", None),
                "nvmf_log_bytes": nvmf_log.stat().st_size if nvmf_log.exists() else 0,
            }
        )
    return targets


def merge_cpu(servers, cpus):
    by_key = {(cpu.get("host"), cpu.get("server"), cpu.get("round")): cpu for cpu in cpus}
    for server in servers:
        cpu = by_key.get((server.get("host"), server.get("server"), server.get("round")))
        if cpu:
            server.update({key: value for key, value in cpu.items() if key not in ("host", "server", "round", "path")})
            server["cpu_csv_path"] = cpu.get("path")


def summarize_values(values):
    if not values:
        return {
            "count": 0,
            "avg_us": None,
            "p50_us": None,
            "p90_us": None,
            "p99_us": None,
            "p999_us": None,
            "max_us": None,
        }
    values = sorted(values)

    def pct(percent):
        if not values:
            return None
        index = round((percent / 100.0) * (len(values) - 1))
        return values[int(index)]

    return {
        "count": len(values),
        "avg_us": sum(values) / len(values),
        "p50_us": pct(50.0),
        "p90_us": pct(90.0),
        "p99_us": pct(99.0),
        "p999_us": pct(99.9),
        "max_us": values[-1],
    }


def parse_server_diag_csv(path, stage_dir):
    rows = []
    with path.open(newline="") as handle:
        reader = csv.reader(handle)
        for raw in reader:
            if len(raw) < 11 or raw[0] == "source":
                continue
            try:
                rows.append(
                    {
                        "kind": "histogram",
                        "host": path.relative_to(stage_dir).parts[0],
                        "server": path_part(path, "server_"),
                        "round": round_name_from_path(path),
                        "path": str(path),
                        "source": raw[0],
                        "stage": raw[1],
                        "count": int(float(raw[2])),
                        "avg_us": float(raw[3]),
                        "stddev_us": float(raw[4]),
                        "min_us": float(raw[5]),
                        "p50_us": float(raw[6]),
                        "p90_us": float(raw[7]),
                        "p99_us": float(raw[8]),
                        "p999_us": float(raw[9]),
                        "max_us": float(raw[10]),
                    }
                )
            except ValueError:
                continue
    return rows


def parse_server_request_trace(path, stage_dir):
    values_by_stage = {}
    event_count = 0
    request_ids = set()
    with path.open(newline="") as handle:
        for row in csv.DictReader(handle):
            stage = row.get("stage") or ""
            source = row.get("source") or "nofdb"
            if not stage:
                continue
            try:
                value = float(row.get("value_us") or 0)
            except ValueError:
                continue
            event_count += 1
            if row.get("request_id"):
                request_ids.add(row["request_id"])
            values_by_stage.setdefault((source, stage), []).append(value)

    rows = []
    for (source, stage), values in sorted(values_by_stage.items()):
        summary = summarize_values(values)
        rows.append(
            {
                "kind": "request_trace_sample",
                "host": path.relative_to(stage_dir).parts[0],
                "server": path_part(path, "server_"),
                "round": round_name_from_path(path),
                "path": str(path),
                "source": source,
                "stage": stage,
                "trace_events": event_count,
                "traced_requests": len(request_ids),
                **summary,
            }
        )
    return rows


def write_server_diag_csv(path, rows, aggregate_diag=None):
    fieldnames = [
        "kind",
        "host",
        "server",
        "round",
        "source",
        "stage",
        "count",
        "avg_us",
        "stddev_us",
        "min_us",
        "p50_us",
        "p90_us",
        "p99_us",
        "p999_us",
        "max_us",
        "trace_events",
        "traced_requests",
        "path",
    ]
    with path.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        for row in rows:
            writer.writerow({key: row.get(key) for key in fieldnames})
        for stage, item in (aggregate_diag or {}).items():
            if not item:
                continue
            row = {
                "kind": item.get("kind"),
                "host": "aggregate",
                "server": "all",
                "source": "weighted",
                "stage": stage,
                "count": item.get("count"),
                "avg_us": item.get("avg_us"),
                "p99_us": item.get("p99_us"),
            }
            writer.writerow({key: row.get(key) for key in fieldnames})


def weighted_diag(rows, stage):
    matches = [
        row
        for row in rows
        if row.get("stage") == stage and row.get("avg_us") is not None and row.get("count")
    ]
    if not matches:
        return {}
    total = sum(row["count"] for row in matches)
    if total == 0:
        return {}
    return {
        "count": total,
        "avg_us": sum(row["avg_us"] * row["count"] for row in matches) / total,
        "p99_us": sum((row.get("p99_us") or 0) * row["count"] for row in matches) / total,
        "kind": matches[0].get("kind"),
    }


def weighted_average(rows, value_key, weight_key="total_requests"):
    values = []
    for row in rows:
        value = row.get(value_key)
        weight = row.get(weight_key)
        if value is None or weight in (None, 0):
            continue
        values.append((value, weight))
    if not values:
        return None
    total_weight = sum(weight for _, weight in values)
    return sum(value * weight for value, weight in values) / total_weight


def build_aggregate(clients, servers, targets):
    client = clients[0] if clients else {}
    total_requests = sum(server.get("total_requests") or 0 for server in servers)
    aggregate = {
        "client_avg_us": client.get("avg_us"),
        "client_p99_us": client.get("p99_us"),
        "client_throughput_kops": client.get("throughput_kops"),
        "client_load_duration_sec": client.get("load_duration_sec"),
        "server_total_requests": total_requests,
        "server_weighted_avg_db_us": weighted_average(servers, "avg_db_us"),
        "server_weighted_p99_db_us": weighted_average(servers, "p99_db_us"),
        "server_weighted_avg_process_us": weighted_average(servers, "avg_process_us"),
        "server_weighted_p99_process_us": weighted_average(servers, "p99_process_us"),
        "server_weighted_avg_dispatch_us": weighted_average(servers, "avg_dispatch_us"),
        "server_weighted_p99_dispatch_us": weighted_average(servers, "p99_dispatch_us"),
        "server_total_qps_k": sum(server.get("qps_k") or 0 for server in servers),
        "target_count": len(targets),
    }
    if aggregate["client_avg_us"] is not None and aggregate["server_weighted_avg_process_us"] is not None:
        aggregate["client_rpc_network_avg_us_est"] = aggregate["client_avg_us"] - aggregate["server_weighted_avg_process_us"]
    aggregate["client_rpc_network_p99_us_est"] = None
    return aggregate


def write_summary_csv(path, clients, servers, aggregate, targets):
    fieldnames = [
        "role",
        "host",
        "server",
        "round",
        "requests",
        "throughput_kops",
        "avg_us",
        "p90_us",
        "p99_us",
        "avg_db_us",
        "p99_db_us",
        "avg_process_us",
        "p99_process_us",
        "avg_dispatch_us",
        "p99_dispatch_us",
        "avg_cpu_log_percent",
        "cpu_avg_percent",
        "cpu_max_percent",
        "rss_last_kb",
        "elapsed_sec",
        "path",
    ]
    with path.open("w", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fieldnames)
        writer.writeheader()
        for client in clients:
            writer.writerow(
                {
                    "role": "client",
                    "host": client.get("host"),
                    "round": client.get("round"),
                    "requests": client.get("op_count") or client.get("load_records"),
                    "throughput_kops": client.get("throughput_kops"),
                    "avg_us": client.get("avg_us"),
                    "p90_us": client.get("p90_us"),
                    "p99_us": client.get("p99_us"),
                    "elapsed_sec": client.get("load_duration_sec"),
                    "path": client.get("path"),
                }
            )
        for server in servers:
            writer.writerow(
                {
                    "role": "server",
                    "host": server.get("host"),
                    "server": server.get("server"),
                    "round": server.get("round"),
                    "requests": server.get("total_requests"),
                    "avg_db_us": server.get("avg_db_us"),
                    "p99_db_us": server.get("p99_db_us"),
                    "avg_process_us": server.get("avg_process_us"),
                    "p99_process_us": server.get("p99_process_us"),
                    "avg_dispatch_us": server.get("avg_dispatch_us"),
                    "p99_dispatch_us": server.get("p99_dispatch_us"),
                    "avg_cpu_log_percent": server.get("avg_cpu_log_percent"),
                    "cpu_avg_percent": server.get("cpu_avg_percent"),
                    "cpu_max_percent": server.get("cpu_max_percent"),
                    "rss_last_kb": server.get("rss_last_kb"),
                    "elapsed_sec": server.get("elapsed_sec"),
                    "path": server.get("path"),
                }
            )
        writer.writerow(
            {
                "role": "aggregate",
                "requests": aggregate.get("server_total_requests"),
                "throughput_kops": aggregate.get("client_throughput_kops"),
                "avg_us": aggregate.get("client_avg_us"),
                "p99_us": aggregate.get("client_p99_us"),
                "avg_db_us": aggregate.get("server_weighted_avg_db_us"),
                "p99_db_us": aggregate.get("server_weighted_p99_db_us"),
                "avg_process_us": aggregate.get("server_weighted_avg_process_us"),
                "p99_process_us": aggregate.get("server_weighted_p99_process_us"),
                "avg_dispatch_us": aggregate.get("server_weighted_avg_dispatch_us"),
                "p99_dispatch_us": aggregate.get("server_weighted_p99_dispatch_us"),
                "elapsed_sec": aggregate.get("client_load_duration_sec"),
            }
        )
        for target in targets:
            writer.writerow(
                {
                    "role": "spdk_target",
                    "host": target.get("host"),
                    "server": target.get("server"),
                    "path": target.get("nvmf_log"),
                }
            )


def fmt(value, unit="", digits=2):
    if value is None:
        return "n/a"
    if isinstance(value, int):
        return f"{value}{unit}"
    return f"{value:.{digits}f}{unit}"


def write_markdown(path, clients, servers, aggregate, targets, warnings, raw_dir, stage):
    client = clients[0] if clients else {}
    lines = [
        f"# S3 NoFDB Performance Decomposition: {raw_dir.name}",
        "",
        f"Stage: `{stage}`",
        "",
        "## Load Summary",
        "",
        "| Metric | Value |",
        "| --- | ---: |",
        f"| Client throughput | {fmt(client.get('throughput_kops'), ' KOPS')} |",
        f"| Client avg latency | {fmt(client.get('avg_us'), ' us')} |",
        f"| Client p99 latency | {fmt(client.get('p99_us'), ' us')} |",
        f"| Load duration | {fmt(client.get('load_duration_sec'), ' s')} |",
        f"| Loaded records | {fmt(client.get('load_records'), '')} |",
        f"| Server total requests | {fmt(aggregate.get('server_total_requests'), '')} |",
        "",
        "## Path Breakdown",
        "",
        "| Component | Avg (us) | P99 (us) | Notes |",
        "| --- | ---: | ---: | --- |",
        f"| Client observed load op | {fmt(aggregate.get('client_avg_us'))} | {fmt(aggregate.get('client_p99_us'))} | YCSB end-to-end insert latency |",
        f"| Server process | {fmt(aggregate.get('server_weighted_avg_process_us'))} | {fmt(aggregate.get('server_weighted_p99_process_us'))} | RPC arrival to reply completion, weighted by requests |",
        f"| NoFDB DB Put | {fmt(aggregate.get('server_weighted_avg_db_us'))} | {fmt(aggregate.get('server_weighted_p99_db_us'))} | Server-side Put/Get region |",
        f"| Server dispatch overhead | {fmt(aggregate.get('server_weighted_avg_dispatch_us'))} | {fmt(aggregate.get('server_weighted_p99_dispatch_us'))} | Server process minus DB region |",
        f"| Client + RPC + network estimate | {fmt(aggregate.get('client_rpc_network_avg_us_est'))} | {fmt(aggregate.get('client_rpc_network_p99_us_est'))} | Avg only; percentiles cannot be subtracted across distributions |",
        "",
        "## Server-Side Internal Breakdown",
        "",
        "| Component | Avg (us) | P99 (us) | Count | Source | Notes |",
        "| --- | ---: | ---: | ---: | --- | --- |",
    ]
    for label, stage_name, note in [
        ("Server request total", "server_request_total_us", "Sampled full server request wall time"),
        ("Server handler total", "server_handler_total_us", "Sampled handler execution inside server"),
        ("Server DB Put call", "server_db_put_call_us", "Sampled call into rocksdb-nofdb"),
        ("NoFDB Put total", "nofdb_put_total_us", "Internal NoFDB write path"),
        ("NoFDB WAL", "nofdb_put_wal_us", "NoFDB WAL portion inside Put"),
        ("WAL submit/sync", "wal_submit_sync_us", "Lower WAL submit/wait portion"),
        ("RF wait-all", "nof_op_wait_all_us", "RF=3 completion wait"),
        ("Replica subop", "nof_subop_us", "Per-replica NVMe-oF sub-operation"),
    ]:
        item = aggregate.get("diag", {}).get(stage_name, {})
        lines.append(
            f"| {label} | {fmt(item.get('avg_us'))} | {fmt(item.get('p99_us'))} | "
            f"{fmt(item.get('count'), '')} | {item.get('kind') or 'n/a'} | {note} |"
        )
    lines.extend([
        "",
        "## Server Detail",
        "",
        "| Server | Host | Requests | Avg DB (us) | P99 DB (us) | Avg process (us) | P99 process (us) | Avg dispatch (us) | CPU log (%) | CPU CSV avg (%) | RSS last (KiB) |",
        "| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ])
    for server in servers:
        lines.append(
            "| {server} | {host} | {req} | {avg_db} | {p99_db} | {avg_proc} | {p99_proc} | {avg_disp} | {cpu_log} | {cpu_csv} | {rss} |".format(
                server=server.get("server") or "",
                host=server.get("host") or "",
                req=fmt(server.get("total_requests"), ""),
                avg_db=fmt(server.get("avg_db_us")),
                p99_db=fmt(server.get("p99_db_us")),
                avg_proc=fmt(server.get("avg_process_us")),
                p99_proc=fmt(server.get("p99_process_us")),
                avg_disp=fmt(server.get("avg_dispatch_us")),
                cpu_log=fmt(server.get("avg_cpu_log_percent")),
                cpu_csv=fmt(server.get("cpu_avg_percent")),
                rss=fmt(server.get("rss_last_kb"), ""),
            )
        )
    lines.extend(
        [
            "",
            "## SPDK Target Log Coverage",
            "",
            "| Server | Host | Target IP | BDF | Controller | Target log bytes |",
            "| --- | --- | --- | --- | --- | ---: |",
        ]
    )
    for target in targets:
        lines.append(
            f"| {target.get('server') or ''} | {target.get('host') or ''} | {target.get('target_ip') or ''} | {target.get('bdf') or ''} | {target.get('nvme_ctlr') or ''} | {target.get('nvmf_log_bytes') or 0} |"
        )
    if warnings:
        lines.extend(["", "## Warnings", ""])
        for warning in warnings:
            lines.append(f"- {warning}")
    lines.append("")
    path.write_text("\n".join(lines))


def main():
    parser = argparse.ArgumentParser(description="Summarize NoFDB S3 smoke decomposition logs.")
    parser.add_argument("--raw-dir", required=True, type=Path)
    parser.add_argument("--metrics-dir", required=True, type=Path)
    parser.add_argument("--stage", default="nofdb_s3_decomposition")
    args = parser.parse_args()

    raw_dir = args.raw_dir.resolve()
    stage_dir = raw_dir / args.stage
    metrics_dir = args.metrics_dir.resolve()
    metrics_dir.mkdir(parents=True, exist_ok=True)

    if not raw_dir.exists():
        fail(f"raw dir not found: {raw_dir}")
    if not stage_dir.exists():
        fail(f"stage dir not found: {stage_dir}")

    client_paths = sorted(stage_dir.glob("*/client/*.export.log"))
    server_paths = sorted(stage_dir.glob("*/server_*/*.log"))
    server_paths = [path for path in server_paths if not path.name.endswith("_process_cpu.log")]
    cpu_paths = sorted(stage_dir.glob("*/server_*/*_process_cpu.csv"))
    diag_paths = sorted(stage_dir.glob("*/server_*/*.nofdb_diag.csv"))
    trace_paths = sorted(stage_dir.glob("*/server_*/*.request_trace.csv"))

    clients = [parse_client_export(path, stage_dir) for path in client_paths]
    servers = [parse_server_log(path, stage_dir) for path in server_paths]
    cpus = [parse_cpu_csv(path, stage_dir) for path in cpu_paths]
    merge_cpu(servers, cpus)
    diag_rows = []
    for path in diag_paths:
        diag_rows.extend(parse_server_diag_csv(path, stage_dir))
    for path in trace_paths:
        diag_rows.extend(parse_server_request_trace(path, stage_dir))
    targets = parse_target_logs(raw_dir)

    warnings = []
    if len(clients) != 1:
        warnings.append(f"expected one client export log, found {len(clients)}")
    if len(servers) != 3:
        warnings.append(f"expected three server logs, found {len(servers)}")
    if len(cpus) != len(servers):
        warnings.append(f"expected CPU CSV for each server, found {len(cpus)} for {len(servers)} servers")
    if clients:
        client_records = clients[0].get("load_records") or clients[0].get("op_count")
        server_requests = sum(server.get("total_requests") or 0 for server in servers)
        if client_records is not None and server_requests != client_records:
            warnings.append(
                f"client loaded {client_records} records but server stats counted {server_requests}; "
                "use client export for correctness and server stats for approximate performance weighting"
            )
    for server in servers:
        if not server.get("opened"):
            warnings.append(f"{server.get('server')} on {server.get('host')} did not log successful NoFDB open")
        if not server.get("stage_end"):
            warnings.append(f"{server.get('server')} on {server.get('host')} did not log stage end")
        if server.get("avg_process_us") is None or server.get("avg_db_us") is None:
            warnings.append(f"{server.get('server')} on {server.get('host')} is missing latency summary")
    if len(targets) != 3:
        warnings.append(f"expected three SPDK target metadata files, found {len(targets)}")
    if not diag_rows:
        warnings.append("no NoFDB server diagnostic CSV or request trace files were found")

    if not clients:
        fail("no client export log parsed")
    if not servers:
        fail("no server log parsed")

    aggregate = build_aggregate(clients, servers, targets)
    aggregate["diag"] = {
        stage_name: weighted_diag(diag_rows, stage_name)
        for stage_name in [
            "server_request_total_us",
            "server_handler_total_us",
            "server_db_put_call_us",
            "nofdb_put_total_us",
            "nofdb_make_room_us",
            "nofdb_put_wal_us",
            "wal_append_total_us",
            "wal_submit_sync_us",
            "nof_op_wait_all_us",
            "nof_subop_us",
        ]
    }
    summary = {
        "run_id": raw_dir.name,
        "stage": args.stage,
        "client": clients,
        "servers": servers,
        "server_diagnostics": diag_rows,
        "aggregate": aggregate,
        "spdk_targets": targets,
        "warnings": warnings,
    }

    json_path = metrics_dir / "s3_decomposition_summary.json"
    csv_path = metrics_dir / "s3_decomposition_summary.csv"
    md_path = metrics_dir / "s3_decomposition_summary.md"
    diag_csv_path = metrics_dir / "s3_server_diag_breakdown.csv"

    json_path.write_text(json.dumps(summary, indent=2, sort_keys=True))
    write_summary_csv(csv_path, clients, servers, aggregate, targets)
    write_server_diag_csv(diag_csv_path, diag_rows, aggregate.get("diag"))
    write_markdown(md_path, clients, servers, aggregate, targets, warnings, raw_dir, args.stage)

    print(f"[s3-decompose] wrote {json_path}")
    print(f"[s3-decompose] wrote {csv_path}")
    print(f"[s3-decompose] wrote {diag_csv_path}")
    print(f"[s3-decompose] wrote {md_path}")
    if warnings:
        for warning in warnings:
            print(f"[s3-decompose] WARNING: {warning}")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3

import argparse
import csv
import json
import re
import sys
from pathlib import Path


BREAKDOWN_STAGES = [
    ("YCSB build", "ycsb_key_value_build_us"),
    ("YCSB DB call", "ycsb_db_call_us"),
    ("Backend insert", "backend_insert_total_us"),
    ("Backend Put", "backend_put_call_us"),
    ("NoFDB Put", "nofdb_put_total_us"),
    ("Make room", "nofdb_make_room_us"),
    ("WAL append", "wal_append_total_us"),
    ("RF wait", "nof_op_wait_all_us"),
    ("Replica subop", "nof_subop_us"),
]


def first_match(text, pattern, default=None, cast=float):
    match = re.search(pattern, text, re.MULTILINE)
    if not match:
        return default
    value = match.group(1)
    if cast is None:
        return value
    try:
        return cast(value)
    except ValueError:
        return default


def round_id_from(path, suffix):
    name = path.name
    if name.endswith(suffix):
        return name[: -len(suffix)]
    return path.stem


def parse_thread_count(round_id):
    match = re.search(r"_ct-([0-9]+)_", round_id)
    return int(match.group(1)) if match else None


def parse_owner_threads(round_id):
    match = re.search(r"_owners-([0-9]+)_", round_id)
    return int(match.group(1)) if match else None


def parse_iodepth(round_id):
    match = re.search(r"_iodepth-([0-9]+)_", round_id)
    return int(match.group(1)) if match else None


def parse_histograms(text):
    pattern = re.compile(
        r"Count:\s*[0-9.]+\s+Average:\s*([0-9.]+).*?"
        r"P50:\s*([0-9.]+).*?"
        r"P90:\s*([0-9.]+).*?"
        r"P99:\s*([0-9.]+).*?"
        r"P99\.9:\s*([0-9.]+)",
        re.DOTALL,
    )
    return [
        {
            "avg_us": float(match.group(1)),
            "p50_us": float(match.group(2)),
            "p90_us": float(match.group(3)),
            "p99_us": float(match.group(4)),
            "p999_us": float(match.group(5)),
        }
        for match in pattern.finditer(text)
    ]


def parse_foreground_read_latency_stages(text):
    pattern = re.compile(
        r"^# Foreground read latency stage:\s*([^\t]+)"
        r"\tcount:\s*([0-9]+)"
        r"\ttotal_ns:\s*([0-9]+)"
        r"\tavg_us:\s*([0-9.]+)"
        r"\tmax_us:\s*([0-9.]+)",
        re.MULTILINE,
    )
    rows = []
    for match in pattern.finditer(text):
        rows.append({
            "name": match.group(1),
            "count": int(match.group(2)),
            "total_ns": int(match.group(3)),
            "avg_us": float(match.group(4)),
            "max_us": float(match.group(5)),
        })
    return rows


def parse_export(path):
    text = path.read_text(errors="replace")
    round_id = round_id_from(path, ".export.log")
    hists = parse_histograms(text)
    load_hist = hists[0] if hists else {}
    read_hist = hists[1] if len(hists) > 1 else {}
    update_hist = hists[2] if len(hists) > 2 else {}
    info = {
        "round_id": round_id,
        "owner_threads": parse_owner_threads(round_id),
        "thread_count": parse_thread_count(round_id),
        "iodepth": parse_iodepth(round_id),
        "path": str(path),
        "load_duration_sec": first_match(text, r"# Load duration \(sec\):\s*([0-9.]+)"),
        "load_records": first_match(text, r"# Loading records:\s*([0-9]+)", cast=int),
        "target_duration_sec": first_match(text, r"# Load target duration \(sec\):\s*([0-9.]+)"),
        "throughput_kops": first_match(text, r"# Load throughput \(KOPS\):\s*([0-9.]+)"),
        "avg_us": load_hist.get("avg_us"),
        "p50_us": load_hist.get("p50_us"),
        "p90_us": load_hist.get("p90_us"),
        "p99_us": load_hist.get("p99_us"),
        "p999_us": load_hist.get("p999_us"),
        "run_duration_sec": first_match(text, r"# Run duration \(sec\):\s*([0-9.]+)"),
        "run_operations": first_match(text, r"# Run operations:\s*([0-9]+)", cast=int),
        "run_target_duration_sec": first_match(text, r"# Run target duration \(sec\):\s*([0-9.]+)"),
        "run_throughput_kops": first_match(text, r"# Run throughput \(KOPS\):\s*([0-9.]+)"),
        "read_duration_sec": first_match(text, r"# Run read duration \(sec\):\s*([0-9.]+)"),
        "read_operations": first_match(text, r"# Run read operations:\s*([0-9]+)", cast=int),
        "read_target_duration_sec": first_match(text, r"# Run read target duration \(sec\):\s*([0-9.]+)"),
        "read_throughput_kops": first_match(text, r"# Run read throughput \(KOPS\):\s*([0-9.]+)"),
        "read_notfound": first_match(text, r"# Run read notfound:\s*([0-9]+)", cast=int),
        "read_avg_us": read_hist.get("avg_us"),
        "read_p50_us": read_hist.get("p50_us"),
        "read_p90_us": read_hist.get("p90_us"),
        "read_p99_us": read_hist.get("p99_us"),
        "read_p999_us": read_hist.get("p999_us"),
        "update_operations": first_match(text, r"# Run update operations:\s*([0-9]+)", cast=int),
        "update_throughput_kops": first_match(text, r"# Run update throughput \(KOPS\):\s*([0-9.]+)"),
        "update_avg_us": update_hist.get("avg_us"),
        "update_p50_us": update_hist.get("p50_us"),
        "update_p90_us": update_hist.get("p90_us"),
        "update_p99_us": update_hist.get("p99_us"),
        "update_p999_us": update_hist.get("p999_us"),
        "foreground_read_submitted": first_match(text, r"# Foreground read submitted:\s*([0-9]+)", cast=int),
        "foreground_read_completed": first_match(text, r"# Foreground read completed:\s*([0-9]+)", cast=int),
        "foreground_read_memtable_completed": first_match(text, r"# Foreground read memtable completed:\s*([0-9]+)", cast=int),
        "foreground_read_deleted_index_entry_completed": first_match(text, r"# Foreground read deleted-index-entry completed:\s*([0-9]+)", cast=int),
        "foreground_read_value_io_submitted": first_match(text, r"# Foreground read value-IO submitted:\s*([0-9]+)", cast=int),
        "foreground_read_failed": first_match(text, r"# Foreground read failed:\s*([0-9]+)", cast=int),
        "read_kv_cache_completed": first_match(text, r"# Foreground read-kv-cache completed:\s*([0-9]+)", cast=int),
        "read_kv_cache_lookup": first_match(text, r"# ReadKVCache lookup:\s*([0-9]+)", cast=int),
        "read_kv_cache_hit": first_match(text, r"# ReadKVCache hit:\s*([0-9]+)", cast=int),
        "read_kv_cache_miss": first_match(text, r"# ReadKVCache miss:\s*([0-9]+)", cast=int),
        "read_kv_cache_read_insert": first_match(text, r"# ReadKVCache read insert:\s*([0-9]+)", cast=int),
        "read_kv_cache_put_update_hit": first_match(text, r"# ReadKVCache put update hit:\s*([0-9]+)", cast=int),
        "read_kv_cache_put_update_miss_noop": first_match(text, r"# ReadKVCache put update miss noop:\s*([0-9]+)", cast=int),
        "read_kv_cache_recent_write_insert": first_match(text, r"# ReadKVCache recent-write insert:\s*([0-9]+)", cast=int),
        "read_kv_cache_recent_write_hit": first_match(text, r"# ReadKVCache recent-write hit:\s*([0-9]+)", cast=int),
        "read_kv_cache_recent_write_promote": first_match(text, r"# ReadKVCache recent-write promote:\s*([0-9]+)", cast=int),
        "read_kv_cache_put_stale_ignored": first_match(text, r"# ReadKVCache put stale ignored:\s*([0-9]+)", cast=int),
        "read_kv_cache_invalidate": first_match(text, r"# ReadKVCache invalidate:\s*([0-9]+)", cast=int),
        "read_kv_cache_evict": first_match(text, r"# ReadKVCache evict:\s*([0-9]+)", cast=int),
        "read_kv_cache_read_partition_evict": first_match(text, r"# ReadKVCache read-partition evict:\s*([0-9]+)", cast=int),
        "read_kv_cache_recent_write_partition_evict": first_match(text, r"# ReadKVCache recent-write-partition evict:\s*([0-9]+)", cast=int),
        "read_kv_cache_entries": first_match(text, r"# ReadKVCache entries:\s*([0-9]+)", cast=int),
        "read_kv_cache_read_partition_entries": first_match(text, r"# ReadKVCache read-partition entries:\s*([0-9]+)", cast=int),
        "read_kv_cache_recent_write_partition_entries": first_match(text, r"# ReadKVCache recent-write-partition entries:\s*([0-9]+)", cast=int),
        "read_latency_stages": parse_foreground_read_latency_stages(text),
    }
    required_read_fields = (
        "read_duration_sec",
        "read_operations",
        "read_throughput_kops",
        "read_avg_us",
        "read_p99_us",
        "foreground_read_submitted",
        "foreground_read_completed",
        "foreground_read_failed",
    )
    info["read_complete"] = int(
        all(info.get(field) is not None for field in required_read_fields)
    )
    return info


def parse_cpu(path):
    if path is None or not path.exists():
        return {"samples": 0}
    rows = []
    with path.open(newline="") as f:
        rows.extend(csv.DictReader(f))
    if not rows:
        return {"samples": 0, "path": str(path)}
    cpus = [float(r.get("cpu_percent") or 0) for r in rows]
    rss = [int(float(r.get("rss_kb") or 0)) for r in rows]
    return {
        "samples": len(rows),
        "avg_cpu_percent": sum(cpus) / len(cpus),
        "max_cpu_percent": max(cpus),
        "max_rss_kb": max(rss),
        "path": str(path),
    }


def parse_request_trace(path):
    if path is None or not path.exists():
        return {"path": None, "event_count": 0, "request_count": 0, "top": []}

    events = []
    per_request = {}
    with path.open(newline="") as f:
        for row in csv.DictReader(f):
            events.append(row)
            req = row.get("request_id") or ""
            if not req:
                continue
            stage = row.get("stage") or ""
            value = float(row.get("value_us") or 0)
            item = per_request.setdefault(req, {
                "request_id": req,
                "thread_id": row.get("thread_id") or "",
                "stages": {},
            })
            item["stages"][stage] = max(item["stages"].get(stage, 0), value)

    interesting = [
        "ycsb_op_total_us",
        "ycsb_key_value_build_us",
        "ycsb_db_call_us",
        "backend_insert_total_us",
        "backend_put_call_us",
        "nofdb_put_total_us",
        "nofdb_make_room_us",
        "nofdb_put_wal_us",
        "wal_append_total_us",
        "nof_op_wait_all_us",
        "nof_subop_us",
        "replica_0_subop_us",
        "replica_1_subop_us",
        "replica_2_subop_us",
    ]
    rows = []
    for req in per_request.values():
        row = {
            "request_id": req["request_id"],
            "thread_id": req["thread_id"],
        }
        for stage in interesting:
            row[stage] = req["stages"].get(stage)
        replica_values = [
            req["stages"].get("replica_0_subop_us") or 0,
            req["stages"].get("replica_1_subop_us") or 0,
            req["stages"].get("replica_2_subop_us") or 0,
        ]
        row["max_replica_subop_us"] = max(replica_values)
        rows.append(row)

    rows.sort(key=lambda r: r.get("ycsb_op_total_us") or 0, reverse=True)
    return {
        "path": str(path),
        "event_count": len(events),
        "request_count": len(per_request),
        "top": rows[:20],
    }


def fmt(value, suffix=""):
    if value is None:
        return "NA"
    if isinstance(value, int):
        return f"{value}{suffix}"
    try:
        return f"{float(value):.2f}{suffix}"
    except (TypeError, ValueError):
        return str(value)


def load_diag(path):
    if path is None or not path.exists():
        return {}
    try:
        return json.loads(path.read_text())
    except json.JSONDecodeError:
        return {}


def parse_nofdb_write_bytes(path):
    if path is None or not path.exists():
        return {}
    text = path.read_text(errors="replace")
    return {
        "path": str(path),
        "client_write_bytes": first_match(text, r"^Client Write Bytes:\s*([0-9]+)", cast=int),
        "wal_write_bytes": first_match(text, r"^Wal Write Bytes:\s*([0-9]+)", cast=int),
        "flush_write_bytes": first_match(text, r"^Flush Write Bytes:\s*([0-9]+)", cast=int),
        "compaction_write_bytes": first_match(text, r"^Compaction Write Bytes:\s*([0-9]+)", cast=int),
        "all_disk_write_bytes": first_match(text, r"^All Disk Write Bytes:\s*([0-9]+)", cast=int),
        "write_amplification": first_match(text, r"^Write Amplification:\s*([0-9.]+)"),
    }


def parse_ioengine_breakdown(path):
    if path is None or not path.exists():
        return {"path": None, "rows": []}
    rows = []
    with path.open(newline="") as f:
        for row in csv.DictReader(f):
            try:
                duration_sec = float(row.get("duration_sec") or 0)
                user_ops = int(float(row.get("user_ops") or 0))
                user_bytes = int(float(row.get("user_bytes") or 0))
                submitted_ops = int(float(row.get("submitted_ops") or 0))
                submitted_bytes = int(float(row.get("submitted_bytes") or 0))
                completed_ops = int(float(row.get("completed_ops") or 0))
                completed_bytes = int(float(row.get("completed_bytes") or 0))
                failed_ops = int(float(row.get("failed_ops") or 0))
            except ValueError:
                continue
            mb_s = completed_bytes / duration_sec / (1024.0 * 1024.0) if duration_sec > 0 else None
            user_mb_s = user_bytes / duration_sec / (1024.0 * 1024.0) if duration_sec > 0 else None
            rows.append({
                "path": str(path),
                "phase": row.get("phase") or "",
                "duration_sec": duration_sec,
                "user_ops": user_ops,
                "user_bytes": user_bytes,
                "user_mb_s": user_mb_s,
                "direction": row.get("direction") or "",
                "source": row.get("source") or "",
                "submitted_ops": submitted_ops,
                "submitted_bytes": submitted_bytes,
                "completed_ops": completed_ops,
                "completed_bytes": completed_bytes,
                "failed_ops": failed_ops,
                "mb_s": mb_s,
            })
    return {"path": str(path), "rows": rows}


def _first_bdev_stat(data):
    if not isinstance(data, dict):
        return {}
    bdevs = data.get("bdevs")
    if isinstance(bdevs, list) and bdevs:
        return bdevs[0] if isinstance(bdevs[0], dict) else {}
    if any(key in data for key in ("bytes_read", "bytes_written", "num_read_ops", "num_write_ops")):
        return data
    return {}


def _load_iostat_file(path):
    if path is None or not path.exists():
        return {}
    try:
        return _first_bdev_stat(json.loads(path.read_text()))
    except json.JSONDecodeError:
        return {}


def _event_json_path(monitor_dir, json_file):
    direct = monitor_dir / json_file
    if direct.exists():
        return direct
    sample = monitor_dir / "samples" / json_file
    if sample.exists():
        return sample
    return direct


def _delta_stat(start, end, dt):
    if dt <= 0:
        return None
    out = {"duration_sec": dt}
    for key in ("bytes_read", "bytes_written", "num_read_ops", "num_write_ops"):
        out[key] = max(0, int(end.get(key) or 0) - int(start.get(key) or 0))
    out["read_kops"] = out["num_read_ops"] / dt / 1000.0
    out["write_kops"] = out["num_write_ops"] / dt / 1000.0
    out["read_mb_s"] = out["bytes_read"] / dt / (1024.0 * 1024.0)
    out["write_mb_s"] = out["bytes_written"] / dt / (1024.0 * 1024.0)
    return out


def parse_spdk_bdev_monitor(monitor_dir, load_duration_sec):
    events_path = monitor_dir / "iostat_events.csv"
    if not events_path.exists():
        return {"path": str(monitor_dir), "samples": 0}

    points = []
    with events_path.open(newline="") as f:
        for row in csv.DictReader(f):
            if row.get("rc") != "0":
                continue
            json_path = _event_json_path(monitor_dir, row.get("json_file") or "")
            stat = _load_iostat_file(json_path)
            if not stat:
                continue
            try:
                ts = int(float(row.get("timestamp_epoch") or 0))
            except ValueError:
                continue
            points.append({"phase": row.get("phase"), "ts": ts, "stat": stat})
    points.sort(key=lambda p: (p["ts"], p.get("phase") or ""))
    if len(points) < 2:
        return {"path": str(monitor_dir), "samples": len(points)}

    before = next((p for p in points if p.get("phase") == "before"), points[0])
    after = next((p for p in reversed(points) if p.get("phase") == "after"), points[-1])
    full = _delta_stat(before["stat"], after["stat"], after["ts"] - before["ts"]) or {}

    load_deltas = []
    sample_deltas = []
    load_end = before["ts"] + float(load_duration_sec or 0)
    for prev, cur in zip(points, points[1:]):
        delta = _delta_stat(prev["stat"], cur["stat"], cur["ts"] - prev["ts"])
        if not delta:
            continue
        delta["phase"] = cur.get("phase")
        delta["ts"] = cur.get("ts")
        sample_deltas.append(delta)
        if load_duration_sec and cur["ts"] <= load_end + 1:
            load_deltas.append(delta)

    def sum_deltas(deltas):
        duration = sum(d["duration_sec"] for d in deltas)
        if duration <= 0:
            return {}
        out = {"duration_sec": duration}
        for key in ("bytes_read", "bytes_written", "num_read_ops", "num_write_ops"):
            out[key] = sum(d[key] for d in deltas)
        out["read_kops"] = out["num_read_ops"] / duration / 1000.0
        out["write_kops"] = out["num_write_ops"] / duration / 1000.0
        out["read_mb_s"] = out["bytes_read"] / duration / (1024.0 * 1024.0)
        out["write_mb_s"] = out["bytes_written"] / duration / (1024.0 * 1024.0)
        return out

    load = sum_deltas(load_deltas) if load_deltas else {}
    max_sample_write_kops = max((d["write_kops"] for d in load_deltas or sample_deltas), default=None)
    max_sample_write_mb_s = max((d["write_mb_s"] for d in load_deltas or sample_deltas), default=None)

    server_idx = None
    for part in monitor_dir.parts:
        match = re.match(r"server_([0-9]+)$", part)
        if match:
            server_idx = int(match.group(1))
    meta = {}
    meta_path = monitor_dir / "monitor.meta"
    if meta_path.exists():
        for line in meta_path.read_text(errors="replace").splitlines():
            if "=" in line:
                key, value = line.split("=", 1)
                meta[key] = value

    return {
        "path": str(monitor_dir),
        "server_idx": server_idx,
        "bdev_name": meta.get("bdev_name"),
        "samples": len(points),
        "full": full,
        "load": load,
        "sample_deltas": sample_deltas,
        "max_sample_write_kops": max_sample_write_kops,
        "max_sample_write_mb_s": max_sample_write_mb_s,
    }


def aggregate_iostat(monitors):
    valid = [m for m in monitors if m.get("samples", 0) >= 2]
    if not valid:
        return {"target_count": 0}

    def aggregate_window(name):
        windows = [m.get(name) or {} for m in valid if m.get(name)]
        if not windows:
            return {}
        return {
            "duration_sec_avg": sum(w.get("duration_sec") or 0 for w in windows) / len(windows),
            "read_kops_sum": sum(w.get("read_kops") or 0 for w in windows),
            "write_kops_sum": sum(w.get("write_kops") or 0 for w in windows),
            "read_mb_s_sum": sum(w.get("read_mb_s") or 0 for w in windows),
            "write_mb_s_sum": sum(w.get("write_mb_s") or 0 for w in windows),
            "read_ops_sum": sum(w.get("num_read_ops") or 0 for w in windows),
            "write_ops_sum": sum(w.get("num_write_ops") or 0 for w in windows),
            "read_bytes_sum": sum(w.get("bytes_read") or 0 for w in windows),
            "write_bytes_sum": sum(w.get("bytes_written") or 0 for w in windows),
        }

    sample_sums = {}
    for monitor in valid:
        for delta in monitor.get("sample_deltas") or []:
            phase = delta.get("phase")
            if not phase:
                continue
            entry = sample_sums.setdefault(
                phase, {"write_kops": 0.0, "write_mb_s": 0.0}
            )
            entry["write_kops"] += delta.get("write_kops") or 0
            entry["write_mb_s"] += delta.get("write_mb_s") or 0

    return {
        "target_count": len(valid),
        "full": aggregate_window("full"),
        "load": aggregate_window("load"),
        "max_target_load_write_kops": max(
            (m.get("load") or {}).get("write_kops") or 0 for m in valid
        ),
        "max_1s_target_write_kops": max(m.get("max_sample_write_kops") or 0 for m in valid),
        "max_1s_sum_write_kops": max(
            (entry.get("write_kops") or 0 for entry in sample_sums.values()),
            default=0,
        ),
        "max_1s_sum_write_mb_s": max(
            (entry.get("write_mb_s") or 0 for entry in sample_sums.values()),
            default=0,
        ),
        "target_paths": ";".join(m.get("path") or "" for m in valid),
    }


def build_rounds(stage_dir):
    exports = sorted(stage_dir.glob("*/client/*.export.log"))
    if not exports:
        raise SystemExit(f"expected at least one queued export log under {stage_dir}")

    diag_by_round = {
        round_id_from(p, ".nofdb_diag.json"): p
        for p in sorted(stage_dir.glob("*/client/*.nofdb_diag.json"))
    }
    cpu_by_round = {
        round_id_from(p, "_process_cpu.csv"): p
        for p in sorted(stage_dir.glob("*/client/*_process_cpu.csv"))
    }
    trace_by_round = {
        round_id_from(p, ".nofdb_diag.request_trace.csv"): p
        for p in sorted(stage_dir.glob("*/client/*.request_trace.csv"))
    }
    log_by_round = {
        round_id_from(p, ".log"): p
        for p in sorted(stage_dir.glob("*/client/*.log"))
    }
    ioengine_by_round = {
        round_id_from(p, ".ioengine.csv"): p
        for p in sorted(stage_dir.glob("*/client/*.ioengine.csv"))
    }
    monitor_by_round = {}
    for monitor_dir in sorted(stage_dir.glob("*/server_*/*_spdk_bdev")):
        if monitor_dir.is_dir() and monitor_dir.name.endswith("_spdk_bdev"):
            round_id = monitor_dir.name[: -len("_spdk_bdev")]
            monitor_by_round.setdefault(round_id, []).append(monitor_dir)

    rounds = []
    for export in exports:
        info = parse_export(export)
        round_id = info["round_id"]
        diag = load_diag(diag_by_round.get(round_id))
        monitors = [
            parse_spdk_bdev_monitor(path, info.get("load_duration_sec"))
            for path in monitor_by_round.get(round_id, [])
        ]
        rounds.append({
            "round_id": round_id,
            "owner_threads": info.get("owner_threads"),
            "thread_count": info.get("thread_count"),
            "iodepth": info.get("iodepth"),
            "export": info,
            "diag": diag,
            "cpu": parse_cpu(cpu_by_round.get(round_id)),
            "trace": parse_request_trace(trace_by_round.get(round_id)),
            "write_bytes": parse_nofdb_write_bytes(log_by_round.get(round_id)),
            "ioengine": parse_ioengine_breakdown(ioengine_by_round.get(round_id)),
            "iostat_targets": monitors,
            "iostat": aggregate_iostat(monitors),
        })

    rounds.sort(
        key=lambda r: (
            r.get("owner_threads") or 0,
            r.get("thread_count") or 0,
            r.get("iodepth") or 0,
            r["round_id"],
        )
    )
    return rounds


def stage_rows(rounds):
    rows = []
    for item in rounds:
        for stage in item["export"].get("read_latency_stages") or []:
            rows.append({
                "round_id": item["round_id"],
                "owner_threads": item.get("owner_threads"),
                "thread_count": item.get("thread_count"),
                "iodepth": item.get("iodepth"),
                "source": "nofdb_read",
                "name": stage.get("name"),
                "count": stage.get("count"),
                "avg_us": stage.get("avg_us"),
                "p50_us": None,
                "p90_us": None,
                "p99_us": None,
                "p999_us": None,
                "max_us": stage.get("max_us"),
            })
        diag = item["diag"]
        nofdb_internal = diag.get("nofdb_internal") or {}
        sources = [
            ("ycsb", diag.get("histograms") or {}),
            ("nofdb", nofdb_internal.get("histograms") or {}),
        ]
        for source, hists in sources:
            for name, hist in sorted(hists.items()):
                rows.append({
                    "round_id": item["round_id"],
                    "owner_threads": item.get("owner_threads"),
                    "thread_count": item.get("thread_count"),
                    "iodepth": item.get("iodepth"),
                    "source": source,
                    "name": name,
                    "count": hist.get("count"),
                    "avg_us": hist.get("avg_us"),
                    "p50_us": hist.get("p50_us"),
                    "p90_us": hist.get("p90_us"),
                    "p99_us": hist.get("p99_us"),
                    "p999_us": hist.get("p999_us"),
                    "max_us": hist.get("max_us"),
                })
    return rows


def write_csvs(metrics_dir, rounds, rows):
    metrics_dir.mkdir(parents=True, exist_ok=True)

    load_path = metrics_dir / "queued_load_summary.csv"
    with load_path.open("w", newline="") as f:
        fieldnames = [
            "round_id", "owner_threads", "thread_count", "iodepth",
            "load_duration_sec", "load_records",
            "throughput_kops", "avg_us", "p50_us", "p90_us", "p99_us",
            "p999_us", "avg_cpu_percent", "max_cpu_percent", "max_rss_kb",
            "trace_events", "traced_requests",
        ]
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        for item in rounds:
            export = item["export"]
            cpu = item["cpu"]
            trace = item["trace"]
            writer.writerow({
                "round_id": item["round_id"],
                "owner_threads": item.get("owner_threads"),
                "thread_count": item.get("thread_count"),
                "iodepth": item.get("iodepth"),
                "load_duration_sec": export.get("load_duration_sec"),
                "load_records": export.get("load_records"),
                "throughput_kops": export.get("throughput_kops"),
                "avg_us": export.get("avg_us"),
                "p50_us": export.get("p50_us"),
                "p90_us": export.get("p90_us"),
                "p99_us": export.get("p99_us"),
                "p999_us": export.get("p999_us"),
                "avg_cpu_percent": cpu.get("avg_cpu_percent"),
                "max_cpu_percent": cpu.get("max_cpu_percent"),
                "max_rss_kb": cpu.get("max_rss_kb"),
                "trace_events": trace.get("event_count"),
                "traced_requests": trace.get("request_count"),
            })

    read_path = metrics_dir / "queued_read_summary.csv"
    with read_path.open("w", newline="") as f:
        fieldnames = [
            "round_id", "owner_threads", "thread_count", "iodepth", "read_complete",
            "run_duration_sec", "run_operations", "run_throughput_kops",
            "read_duration_sec", "read_operations", "read_throughput_kops",
            "read_avg_us", "read_p50_us", "read_p90_us", "read_p99_us",
            "read_p999_us", "read_notfound", "update_operations",
            "update_throughput_kops", "update_avg_us", "update_p50_us",
            "update_p90_us", "update_p99_us", "update_p999_us",
            "foreground_read_submitted",
            "foreground_read_completed", "foreground_read_memtable_completed",
            "foreground_read_deleted_index_entry_completed",
            "foreground_read_value_io_submitted",
            "foreground_read_failed",
            "read_kv_cache_completed", "read_kv_cache_lookup",
            "read_kv_cache_hit", "read_kv_cache_miss",
            "read_kv_cache_read_insert", "read_kv_cache_put_update_hit",
            "read_kv_cache_put_update_miss_noop", "read_kv_cache_invalidate",
            "read_kv_cache_recent_write_insert",
            "read_kv_cache_recent_write_hit",
            "read_kv_cache_recent_write_promote",
            "read_kv_cache_put_stale_ignored",
            "read_kv_cache_evict", "read_kv_cache_read_partition_evict",
            "read_kv_cache_recent_write_partition_evict",
            "read_kv_cache_entries", "read_kv_cache_read_partition_entries",
            "read_kv_cache_recent_write_partition_entries",
            "avg_cpu_percent", "max_cpu_percent", "max_rss_kb",
        ]
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        for item in rounds:
            export = item["export"]
            cpu = item["cpu"]
            writer.writerow({
                "round_id": item["round_id"],
                "owner_threads": item.get("owner_threads"),
                "thread_count": item.get("thread_count"),
                "iodepth": item.get("iodepth"),
                "read_complete": export.get("read_complete"),
                "run_duration_sec": export.get("run_duration_sec"),
                "run_operations": export.get("run_operations"),
                "run_throughput_kops": export.get("run_throughput_kops"),
                "read_duration_sec": export.get("read_duration_sec"),
                "read_operations": export.get("read_operations"),
                "read_throughput_kops": export.get("read_throughput_kops"),
                "read_avg_us": export.get("read_avg_us"),
                "read_p50_us": export.get("read_p50_us"),
                "read_p90_us": export.get("read_p90_us"),
                "read_p99_us": export.get("read_p99_us"),
                "read_p999_us": export.get("read_p999_us"),
                "read_notfound": export.get("read_notfound"),
                "update_operations": export.get("update_operations"),
                "update_throughput_kops": export.get("update_throughput_kops"),
                "update_avg_us": export.get("update_avg_us"),
                "update_p50_us": export.get("update_p50_us"),
                "update_p90_us": export.get("update_p90_us"),
                "update_p99_us": export.get("update_p99_us"),
                "update_p999_us": export.get("update_p999_us"),
                "foreground_read_submitted": export.get("foreground_read_submitted"),
                "foreground_read_completed": export.get("foreground_read_completed"),
                "foreground_read_memtable_completed": export.get("foreground_read_memtable_completed"),
                "foreground_read_deleted_index_entry_completed": export.get("foreground_read_deleted_index_entry_completed"),
                "foreground_read_value_io_submitted": export.get("foreground_read_value_io_submitted"),
                "foreground_read_failed": export.get("foreground_read_failed"),
                "read_kv_cache_completed": export.get("read_kv_cache_completed"),
                "read_kv_cache_lookup": export.get("read_kv_cache_lookup"),
                "read_kv_cache_hit": export.get("read_kv_cache_hit"),
                "read_kv_cache_miss": export.get("read_kv_cache_miss"),
                "read_kv_cache_read_insert": export.get("read_kv_cache_read_insert"),
                "read_kv_cache_put_update_hit": export.get("read_kv_cache_put_update_hit"),
                "read_kv_cache_put_update_miss_noop": export.get("read_kv_cache_put_update_miss_noop"),
                "read_kv_cache_recent_write_insert": export.get("read_kv_cache_recent_write_insert"),
                "read_kv_cache_recent_write_hit": export.get("read_kv_cache_recent_write_hit"),
                "read_kv_cache_recent_write_promote": export.get("read_kv_cache_recent_write_promote"),
                "read_kv_cache_put_stale_ignored": export.get("read_kv_cache_put_stale_ignored"),
                "read_kv_cache_invalidate": export.get("read_kv_cache_invalidate"),
                "read_kv_cache_evict": export.get("read_kv_cache_evict"),
                "read_kv_cache_read_partition_evict": export.get("read_kv_cache_read_partition_evict"),
                "read_kv_cache_recent_write_partition_evict": export.get("read_kv_cache_recent_write_partition_evict"),
                "read_kv_cache_entries": export.get("read_kv_cache_entries"),
                "read_kv_cache_read_partition_entries": export.get("read_kv_cache_read_partition_entries"),
                "read_kv_cache_recent_write_partition_entries": export.get("read_kv_cache_recent_write_partition_entries"),
                "avg_cpu_percent": cpu.get("avg_cpu_percent"),
                "max_cpu_percent": cpu.get("max_cpu_percent"),
                "max_rss_kb": cpu.get("max_rss_kb"),
            })

    stage_path = metrics_dir / "queued_stage_summary.csv"
    with stage_path.open("w", newline="") as f:
        fieldnames = [
            "round_id", "owner_threads", "thread_count", "iodepth",
            "source", "name", "count", "avg_us",
            "p50_us", "p90_us", "p99_us", "p999_us", "max_us",
        ]
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        writer.writerows(rows)

    trace_path = metrics_dir / "queued_request_trace_top.csv"
    trace_columns = [
        "round_id",
        "owner_threads",
        "thread_count",
        "iodepth",
        "request_id",
        "trace_thread_id",
        "ycsb_op_total_us",
        "ycsb_key_value_build_us",
        "ycsb_db_call_us",
        "backend_insert_total_us",
        "backend_put_call_us",
        "nofdb_put_total_us",
        "nofdb_make_room_us",
        "nofdb_put_wal_us",
        "wal_append_total_us",
        "nof_op_wait_all_us",
        "nof_subop_us",
        "max_replica_subop_us",
        "replica_0_subop_us",
        "replica_1_subop_us",
        "replica_2_subop_us",
    ]
    with trace_path.open("w", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=trace_columns)
        writer.writeheader()
        for item in rounds:
            for row in item["trace"].get("top") or []:
                out = {
                    "round_id": item["round_id"],
                    "owner_threads": item.get("owner_threads"),
                    "thread_count": item.get("thread_count"),
                    "iodepth": item.get("iodepth"),
                    "request_id": row.get("request_id"),
                    "trace_thread_id": row.get("thread_id"),
                }
                for key in trace_columns[5:]:
                    out[key] = row.get(key)
                writer.writerow(out)

    write_bytes_path = metrics_dir / "queued_write_bytes_summary.csv"
    with write_bytes_path.open("w", newline="") as f:
        fieldnames = [
            "round_id", "owner_threads", "thread_count", "iodepth", "client_write_bytes",
            "wal_write_bytes", "flush_write_bytes", "compaction_write_bytes",
            "all_disk_write_bytes", "write_amplification", "source_log",
        ]
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        for item in rounds:
            stats = item.get("write_bytes") or {}
            writer.writerow({
                "round_id": item["round_id"],
                "owner_threads": item.get("owner_threads"),
                "thread_count": item.get("thread_count"),
                "iodepth": item.get("iodepth"),
                "client_write_bytes": stats.get("client_write_bytes"),
                "wal_write_bytes": stats.get("wal_write_bytes"),
                "flush_write_bytes": stats.get("flush_write_bytes"),
                "compaction_write_bytes": stats.get("compaction_write_bytes"),
                "all_disk_write_bytes": stats.get("all_disk_write_bytes"),
                "write_amplification": stats.get("write_amplification"),
                "source_log": stats.get("path"),
            })

    ioengine_path = metrics_dir / "queued_ioengine_summary.csv"
    with ioengine_path.open("w", newline="") as f:
        fieldnames = [
            "round_id", "owner_threads", "thread_count", "iodepth", "phase", "direction",
            "source", "duration_sec", "user_ops", "user_bytes", "user_mb_s",
            "submitted_ops", "submitted_bytes", "completed_ops",
            "completed_bytes", "failed_ops", "mb_s",
            "phase_direction_total_mb_s", "phase_direction_amplification",
            "source_csv",
        ]
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        for item in rounds:
            ioengine = item.get("ioengine") or {}
            rows_for_round = ioengine.get("rows") or []
            totals = {}
            for row in rows_for_round:
                key = (row.get("phase"), row.get("direction"))
                totals[key] = totals.get(key, 0.0) + float(row.get("mb_s") or 0.0)
            for row in rows_for_round:
                key = (row.get("phase"), row.get("direction"))
                total_mb_s = totals.get(key, 0.0)
                user_mb_s = row.get("user_mb_s")
                amplification = (
                    total_mb_s / user_mb_s
                    if user_mb_s is not None and user_mb_s > 0
                    else None
                )
                writer.writerow({
                    "round_id": item["round_id"],
                    "owner_threads": item.get("owner_threads"),
                    "thread_count": item.get("thread_count"),
                    "iodepth": item.get("iodepth"),
                    "phase": row.get("phase"),
                    "direction": row.get("direction"),
                    "source": row.get("source"),
                    "duration_sec": row.get("duration_sec"),
                    "user_ops": row.get("user_ops"),
                    "user_bytes": row.get("user_bytes"),
                    "user_mb_s": user_mb_s,
                    "submitted_ops": row.get("submitted_ops"),
                    "submitted_bytes": row.get("submitted_bytes"),
                    "completed_ops": row.get("completed_ops"),
                    "completed_bytes": row.get("completed_bytes"),
                    "failed_ops": row.get("failed_ops"),
                    "mb_s": row.get("mb_s"),
                    "phase_direction_total_mb_s": total_mb_s,
                    "phase_direction_amplification": amplification,
                    "source_csv": ioengine.get("path"),
                })

    iostat_path = metrics_dir / "queued_spdk_iostat_summary.csv"
    with iostat_path.open("w", newline="") as f:
        fieldnames = [
            "round_id", "owner_threads", "thread_count", "iodepth", "target_count",
            "load_duration_sec_avg", "load_write_kops_sum", "load_write_mb_s_sum",
            "load_read_kops_sum", "load_read_mb_s_sum",
            "load_write_ops_sum", "load_write_bytes_sum",
            "full_duration_sec_avg", "full_write_kops_sum", "full_write_mb_s_sum",
            "full_read_kops_sum", "full_read_mb_s_sum",
            "full_write_ops_sum", "full_write_bytes_sum",
            "max_target_load_write_kops", "max_1s_target_write_kops",
            "max_1s_sum_write_kops", "max_1s_sum_write_mb_s",
            "target_paths",
        ]
        writer = csv.DictWriter(f, fieldnames=fieldnames)
        writer.writeheader()
        for item in rounds:
            iostat = item.get("iostat") or {}
            load = iostat.get("load") or {}
            full = iostat.get("full") or {}
            writer.writerow({
                "round_id": item["round_id"],
                "owner_threads": item.get("owner_threads"),
                "thread_count": item.get("thread_count"),
                "iodepth": item.get("iodepth"),
                "target_count": iostat.get("target_count"),
                "load_duration_sec_avg": load.get("duration_sec_avg"),
                "load_write_kops_sum": load.get("write_kops_sum"),
                "load_write_mb_s_sum": load.get("write_mb_s_sum"),
                "load_read_kops_sum": load.get("read_kops_sum"),
                "load_read_mb_s_sum": load.get("read_mb_s_sum"),
                "load_write_ops_sum": load.get("write_ops_sum"),
                "load_write_bytes_sum": load.get("write_bytes_sum"),
                "full_duration_sec_avg": full.get("duration_sec_avg"),
                "full_write_kops_sum": full.get("write_kops_sum"),
                "full_write_mb_s_sum": full.get("write_mb_s_sum"),
                "full_read_kops_sum": full.get("read_kops_sum"),
                "full_read_mb_s_sum": full.get("read_mb_s_sum"),
                "full_write_ops_sum": full.get("write_ops_sum"),
                "full_write_bytes_sum": full.get("write_bytes_sum"),
                "max_target_load_write_kops": iostat.get("max_target_load_write_kops"),
                "max_1s_target_write_kops": iostat.get("max_1s_target_write_kops"),
                "max_1s_sum_write_kops": iostat.get("max_1s_sum_write_kops"),
                "max_1s_sum_write_mb_s": iostat.get("max_1s_sum_write_mb_s"),
                "target_paths": iostat.get("target_paths"),
            })


def write_markdown(metrics_dir, raw_dir, stage, rounds, rows):
    md_path = metrics_dir / "queued_summary.md"
    lines = [
        "# Queued NoFDB YCSB Summary",
        "",
        "## Inputs",
        "",
        f"- Raw dir: `{raw_dir}`",
        f"- Stage: `{stage}`",
        "",
        "## Load Results",
        "",
        "| Owners | Threads | Iodepth | Records | Duration s | Throughput KOPS | Avg us | P99 us | Avg CPU % | Trace events | Traced requests |",
        "| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ]
    for item in rounds:
        export = item["export"]
        cpu = item["cpu"]
        trace = item["trace"]
        lines.append(
            f"| {fmt(item.get('owner_threads'))} | {fmt(item.get('thread_count'))} | "
            f"{fmt(item.get('iodepth'))} | {fmt(export.get('load_records'))} | "
            f"{fmt(export.get('load_duration_sec'))} | {fmt(export.get('throughput_kops'))} | "
            f"{fmt(export.get('avg_us'))} | {fmt(export.get('p99_us'))} | "
            f"{fmt(cpu.get('avg_cpu_percent'))} | {fmt(trace.get('event_count'))} | "
            f"{fmt(trace.get('request_count'))} |"
        )

    lines.extend([
        "",
        "## Read Results",
        "",
        "| Owners | Threads | Iodepth | Complete | Ops | Duration s | Throughput KOPS | Avg us | P99 us | NotFound | Updates | Update KOPS | Update Avg us | Update P99 us | Failed | Memtable | Deleted index | ReadKV hit | ReadKV lookup | Lower |",
        "| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ])
    for item in rounds:
        export = item["export"]
        lines.append(
            f"| {fmt(item.get('owner_threads'))} | {fmt(item.get('thread_count'))} | "
            f"{fmt(item.get('iodepth'))} | "
            f"{fmt(export.get('read_complete'))} | "
            f"{fmt(export.get('read_operations'))} | {fmt(export.get('read_duration_sec'))} | "
            f"{fmt(export.get('read_throughput_kops'))} | {fmt(export.get('read_avg_us'))} | "
            f"{fmt(export.get('read_p99_us'))} | {fmt(export.get('read_notfound'))} | "
            f"{fmt(export.get('update_operations'))} | {fmt(export.get('update_throughput_kops'))} | "
            f"{fmt(export.get('update_avg_us'))} | {fmt(export.get('update_p99_us'))} | "
            f"{fmt(export.get('foreground_read_failed'))} | "
            f"{fmt(export.get('foreground_read_memtable_completed'))} | "
            f"{fmt(export.get('foreground_read_deleted_index_entry_completed'))} | "
            f"{fmt(export.get('read_kv_cache_hit'))} | "
            f"{fmt(export.get('read_kv_cache_lookup'))} | "
            f"{fmt(export.get('foreground_read_value_io_submitted'))} |"
        )

    lines.extend([
        "",
        "## Legacy Client Log Write Bytes",
        "",
        "This table is retained only as a compatibility check. WAL, flush, compaction, and metadata traffic should be interpreted from the NoF IO engine breakdown below.",
        "",
        "| Owners | Threads | Iodepth | Client MiB | WAL MiB | Flush MiB | Compaction MiB | Disk MiB | WA |",
        "| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ])
    for item in rounds:
        stats = item.get("write_bytes") or {}
        def mib(key):
            value = stats.get(key)
            return None if value is None else float(value) / (1024.0 * 1024.0)
        lines.append(
            f"| {fmt(item.get('owner_threads'))} | {fmt(item.get('thread_count'))} | "
            f"{fmt(item.get('iodepth'))} | "
            f"{fmt(mib('client_write_bytes'))} | {fmt(mib('wal_write_bytes'))} | "
            f"{fmt(mib('flush_write_bytes'))} | {fmt(mib('compaction_write_bytes'))} | "
            f"{fmt(mib('all_disk_write_bytes'))} | {fmt(stats.get('write_amplification'))} |"
        )

    lines.extend([
        "",
        "## NoF IO Engine Breakdown",
        "",
        "This table is the authoritative source for traffic breakdown. It uses source-aware IO engine counters and is the basis for WAL/flush/compaction amplification analysis.",
        "",
        "| Owners | Threads | Iodepth | Phase | Direction | User MiB/s | IO Engine MiB/s | Amplification | Failed Ops |",
        "| ---: | ---: | ---: | --- | --- | ---: | ---: | ---: | ---: |",
    ])
    for item in rounds:
        groups = {}
        for row in (item.get("ioengine") or {}).get("rows") or []:
            key = (row.get("phase"), row.get("direction"))
            entry = groups.setdefault(key, {
                "user_mb_s": row.get("user_mb_s"),
                "total_mb_s": 0.0,
                "failed_ops": 0,
            })
            entry["total_mb_s"] += row.get("mb_s") or 0.0
            entry["failed_ops"] += row.get("failed_ops") or 0
        for (phase, direction), entry in sorted(groups.items()):
            user_mb_s = entry.get("user_mb_s")
            amplification = (
                entry["total_mb_s"] / user_mb_s
                if user_mb_s is not None and user_mb_s > 0
                else None
            )
            lines.append(
                f"| {fmt(item.get('owner_threads'))} | {fmt(item.get('thread_count'))} | "
                f"{fmt(item.get('iodepth'))} | "
                f"{phase} | {direction} | {fmt(user_mb_s)} | "
                f"{fmt(entry['total_mb_s'])} | {fmt(amplification)} | "
                f"{fmt(entry['failed_ops'])} |"
            )

    lines.extend([
        "",
        "## SPDK Target Bdev I/O",
        "",
        "| Owners | Threads | Iodepth | Targets | Load Write KOPS sum | Load Write MiB/s sum | Load Read KOPS sum | Full Write KOPS sum | Full Read KOPS sum | Max Target Load Write KOPS | Max 1s Sum Write KOPS |",
        "| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ])
    for item in rounds:
        iostat = item.get("iostat") or {}
        load = iostat.get("load") or {}
        full = iostat.get("full") or {}
        lines.append(
            f"| {fmt(item.get('owner_threads'))} | {fmt(item.get('thread_count'))} | "
            f"{fmt(item.get('iodepth'))} | "
            f"{fmt(iostat.get('target_count'))} | {fmt(load.get('write_kops_sum'))} | "
            f"{fmt(load.get('write_mb_s_sum'))} | {fmt(load.get('read_kops_sum'))} | "
            f"{fmt(full.get('write_kops_sum'))} | {fmt(full.get('read_kops_sum'))} | "
            f"{fmt(iostat.get('max_target_load_write_kops'))} | "
            f"{fmt(iostat.get('max_1s_sum_write_kops'))} |"
        )

    lines.extend([
        "",
        "## Key Latency Distributions",
        "",
        "| Owners | Threads | Iodepth | Source | Stage | Count | Avg us | P50 us | P90 us | P99 us | P99.9 us | Max us |",
        "| ---: | ---: | ---: | --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |",
    ])
    for row in rows:
        lines.append(
            f"| {fmt(row.get('owner_threads'))} | {fmt(row['thread_count'])} | "
            f"{fmt(row.get('iodepth'))} | {row['source']} | `{row['name']}` | "
            f"{fmt(row['count'])} | {fmt(row['avg_us'])} | {fmt(row['p50_us'])} | "
            f"{fmt(row['p90_us'])} | {fmt(row['p99_us'])} | {fmt(row['p999_us'])} | "
            f"{fmt(row['max_us'])} |"
        )

    lines.extend([
        "",
        "## Output Files",
        "",
        f"- Load table: `{metrics_dir / 'queued_load_summary.csv'}`",
        f"- Read table: `{metrics_dir / 'queued_read_summary.csv'}`",
        f"- Stage table: `{metrics_dir / 'queued_stage_summary.csv'}`",
        f"- Slow request table: `{metrics_dir / 'queued_request_trace_top.csv'}`",
        f"- Legacy write byte source table: `{metrics_dir / 'queued_write_bytes_summary.csv'}`",
        f"- Authoritative IO engine breakdown table: `{metrics_dir / 'queued_ioengine_summary.csv'}`",
        f"- SPDK bdev I/O table: `{metrics_dir / 'queued_spdk_iostat_summary.csv'}`",
    ])
    md_path.write_text("\n".join(lines) + "\n")


def make_breakdown_plot(figure_dir, rows):
    selected = [
        row for row in rows
        if row.get("name") in {stage for _, stage in BREAKDOWN_STAGES}
        and row.get("avg_us") is not None
    ]
    if not selected:
        return None

    try:
        import matplotlib.pyplot as plt
    except Exception as exc:
        figure_dir.mkdir(parents=True, exist_ok=True)
        error_path = figure_dir / "queued_sampled_breakdown_plot_error.txt"
        error_path.write_text(f"matplotlib import failed: {exc}\n")
        return None

    by_thread = {}
    for row in selected:
        key = (row.get("owner_threads"), row.get("thread_count"), row.get("iodepth"))
        by_thread.setdefault(key, {})[row.get("name")] = float(row.get("avg_us") or 0)
    threads = sorted(k for k in by_thread if k[1] is not None)
    if not threads:
        return None

    plt.rcParams.update({
        "font.family": "Times New Roman",
        "font.size": 13,
        "axes.linewidth": 0.8,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
    })
    colors = [
        "#4C78A8",
        "#72B7B2",
        "#54A24B",
        "#ECA82C",
        "#F58518",
        "#B279A2",
        "#E45756",
        "#8C6D31",
        "#6B6ECF",
    ]

    stage_labels = [label for label, stage in BREAKDOWN_STAGES if any(by_thread[t].get(stage, 0.0) for t in threads)]
    stage_names = [stage for label, stage in BREAKDOWN_STAGES if any(by_thread[t].get(stage, 0.0) for t in threads)]
    y_positions = list(range(len(stage_names)))
    offsets = [-0.12, 0.12] if len(threads) == 2 else [0.0 for _ in threads]
    if len(threads) > 2:
        step = 0.24 / max(len(threads) - 1, 1)
        offsets = [-0.12 + i * step for i in range(len(threads))]

    # Stage timers are nested, so plotting them as a stack would double count time.
    fig, ax = plt.subplots(figsize=(6.8, 4.4))
    thread_styles = [
        ("#2F5597", "o"),
        ("#C43C39", "s"),
        ("#4B8B3B", "^"),
        ("#7E57A0", "D"),
    ]
    for pos, stage in zip(y_positions, stage_names):
        values = [by_thread[thread].get(stage, 0.0) for thread in threads]
        if values:
            ax.hlines(pos, min(values), max(values), color="#CFCFCF",
                      linewidth=0.8, zorder=1)

    for idx, thread in enumerate(threads):
        color, marker = thread_styles[idx % len(thread_styles)]
        values = [by_thread[thread].get(stage, 0.0) for stage in stage_names]
        y = [pos + offsets[idx] for pos in y_positions]
        owner_threads, thread_count, iodepth = thread
        ax.scatter(values, y, s=38, marker=marker, color=color, edgecolor="white",
                   linewidth=0.7, zorder=3,
                   label=(
                       f"{owner_threads} owner{'s' if owner_threads != 1 else ''}, "
                       f"{thread_count} client{'s' if thread_count != 1 else ''}, "
                       f"QD {iodepth}"
                   ))

    ax.set_xlabel("Average Stage Latency (us)", labelpad=2)
    ax.set_ylabel("")
    ax.set_yticks(y_positions)
    ax.set_yticklabels(stage_labels)
    ax.invert_yaxis()
    ax.grid(axis="x", color="#D8D8D8", linewidth=0.6)
    ax.set_axisbelow(True)
    ax.spines["top"].set_visible(False)
    ax.spines["right"].set_visible(False)
    ax.legend(ncol=min(len(threads), 2), loc="upper center", bbox_to_anchor=(0.5, 1.18),
              frameon=False, columnspacing=1.2, handlelength=1.5)
    fig.text(0.5, 0.035, "Queued NoFDB Sampled Latency Breakdown",
             ha="center", va="bottom")
    fig.subplots_adjust(left=0.30, right=0.98, top=0.84, bottom=0.20)

    figure_dir.mkdir(parents=True, exist_ok=True)
    out = figure_dir / "queued_sampled_breakdown.pdf"
    fig.savefig(out, bbox_inches="tight", pad_inches=0.04)
    plt.close(fig)
    return out


def make_ioengine_breakdown_plot(figure_dir, rounds):
    io_rows = []
    for item in rounds:
        for row in (item.get("ioengine") or {}).get("rows") or []:
            io_rows.append({
                **row,
                "round_id": item["round_id"],
                "owner_threads": item.get("owner_threads"),
                "thread_count": item.get("thread_count"),
                "iodepth": item.get("iodepth"),
            })
    if not io_rows:
        return None

    try:
        import matplotlib.pyplot as plt
    except Exception as exc:
        figure_dir.mkdir(parents=True, exist_ok=True)
        error_path = figure_dir / "queued_ioengine_breakdown_plot_error.txt"
        error_path.write_text(f"matplotlib import failed: {exc}\n")
        return None

    cases = sorted(
        {
            (
                r.get("owner_threads"),
                r.get("thread_count"),
                r.get("iodepth"),
                r.get("round_id"),
            )
            for r in io_rows
        },
        key=lambda x: (x[0] or 0, x[1] or 0, x[2] or 0, x[3] or ""),
    )
    if not cases:
        return None

    source_order = ["wal", "flush", "compaction", "metadata", "user", "other", "unknown"]
    source_labels = {
        "wal": "WAL",
        "flush": "Flush",
        "compaction": "Compaction",
        "metadata": "Metadata",
        "user": "User Read",
        "other": "Other",
        "unknown": "Unknown",
    }
    colors = {
        "wal": "#B73535",
        "flush": "#D98C2B",
        "compaction": "#4F8A5B",
        "metadata": "#4C8C9B",
        "user": "#2F65A7",
        "other": "#8A8A8A",
        "unknown": "#C9C9C9",
    }

    def raw_ioengine_limits():
        root = Path(__file__).resolve().parents[4]
        metrics_path = (
            root
            / "data/nofdb/optimizations/OPT-0011-wal-no-buffer-io-engine"
            / "runs/20260611_sync_io_r01_qd1_8/metrics_summary.csv"
        )
        if not metrics_path.exists():
            return {}

        raw_by_qd = {}
        try:
            with metrics_path.open(newline="") as fh:
                for row in csv.DictReader(fh):
                    if (
                        row.get("status") != "ok"
                        or row.get("io_size") != "4096"
                        or row.get("group") not in {"raw_remote1", "raw_remote2"}
                    ):
                        continue
                    pattern = row.get("pattern")
                    queue_depth = row.get("queue_depth")
                    if pattern not in {"write", "read"} or not queue_depth:
                        continue
                    raw_by_qd.setdefault((pattern, queue_depth), []).append(
                        float(row.get("mib_s") or 0.0)
                    )
        except (OSError, ValueError):
            return {}

        limits = {}
        for (pattern, _queue_depth), values in raw_by_qd.items():
            if len(values) < 2:
                continue
            limits[pattern] = max(limits.get(pattern, 0.0), sum(values) / len(values))
        return limits

    def phase_data(phase):
        by_case = {
            case: {
                "write": {src: 0.0 for src in source_order},
                "read": {src: 0.0 for src in source_order},
            }
            for case in cases
        }
        user_by_case = {case: None for case in cases}
        for row in io_rows:
            direction = row.get("direction")
            if row.get("phase") != phase or direction not in {"write", "read"}:
                continue
            case = (
                row.get("owner_threads"),
                row.get("thread_count"),
                row.get("iodepth"),
                row.get("round_id"),
            )
            source = row.get("source") if row.get("source") in source_order else "unknown"
            by_case.setdefault(
                case,
                {
                    "write": {src: 0.0 for src in source_order},
                    "read": {src: 0.0 for src in source_order},
                },
            )
            by_case[case][direction][source] = (
                by_case[case][direction].get(source, 0.0) + (row.get("mb_s") or 0.0)
            )
            if row.get("user_mb_s") is not None:
                user_by_case[case] = row.get("user_mb_s")
        active_sources = []
        for src in source_order:
            if any(
                (by_case.get(case) or {}).get(direction, {}).get(src, 0.0) > 0
                for case in cases
                for direction in ("write", "read")
            ):
                active_sources.append(src)
        return by_case, user_by_case, active_sources

    phase_order = ["load", "run", "read"]
    phase_labels = {
        "load": "Load workload traffic breakdown",
        "run": "Run workload traffic breakdown",
        "read": "Read workload traffic breakdown",
    }
    phases_with_data = []
    for phase in phase_order:
        has_data = any(
            row.get("phase") == phase
            and row.get("direction") in {"write", "read"}
            and (row.get("mb_s") or 0.0) > 0
            for row in io_rows
        )
        if has_data:
            phases_with_data.append(phase)
    for row in io_rows:
        phase = row.get("phase")
        if phase and phase not in phases_with_data and phase not in phase_order:
            if any(
                other.get("phase") == phase
                and other.get("direction") in {"write", "read"}
                and (other.get("mb_s") or 0.0) > 0
                for other in io_rows
            ):
                phases_with_data.append(phase)
    if not phases_with_data:
        phases_with_data = ["load"]
    panels = [
        (f"({chr(ord('a') + index)}) {phase_labels.get(phase, phase + ' workload traffic breakdown')}", phase)
        for index, phase in enumerate(phases_with_data)
    ]
    raw_limits = raw_ioengine_limits()

    plt.rcParams.update({
        "figure.dpi": 150,
        "savefig.dpi": 300,
        "font.family": "serif",
        "font.serif": ["Times New Roman", "Times", "DejaVu Serif"],
        "font.size": 11,
        "axes.labelsize": 11,
        "axes.titlesize": 11,
        "legend.fontsize": 10.5,
        "xtick.labelsize": 10.5,
        "ytick.labelsize": 10.5,
        "axes.linewidth": 0.8,
        "pdf.fonttype": 42,
        "ps.fonttype": 42,
        "xtick.direction": "out",
        "ytick.direction": "out",
    })
    panel_count = len(panels)
    fig_width = 5.35 if panel_count == 1 else 4.65 * panel_count
    fig, axes = plt.subplots(1, panel_count, figsize=(fig_width, 3.9), sharey=True)
    if panel_count == 1:
        axes = [axes]
    x = list(range(len(cases)))
    xlabels = [
        f"{case[0]}O/{case[1]}T/QD{case[2]}"
        if case[0] is not None and case[1] is not None and case[2] is not None
        else case[3]
        for case in cases
    ]
    direction_offsets = {"write": -0.18, "read": 0.18}
    direction_hatches = {"write": "", "read": "////"}
    direction_labels = {"write": "Write side", "read": "Read side"}

    legend_handles = []
    legend_labels = []
    direction_handles = []
    direction_legend_labels = []
    limit_handles = []
    limit_labels = []
    for ax, (title, phase) in zip(axes, panels):
        by_case, user_by_case, active_sources = phase_data(phase)
        for direction in ("write", "read"):
            bar_x = [pos + direction_offsets[direction] for pos in x]
            bottom = [0.0 for _ in cases]
            for source in active_sources:
                values = [
                    (by_case.get(case) or {}).get(direction, {}).get(source, 0.0)
                    for case in cases
                ]
                if not any(v > 0 for v in values):
                    continue
                bars = ax.bar(
                    bar_x, values, bottom=bottom, width=0.30,
                    color=colors.get(source, "#9A9A9A"),
                    edgecolor="#2F2F2F" if direction == "read" else "white",
                    linewidth=0.45,
                    hatch=direction_hatches[direction],
                    label=source_labels.get(source, source),
                )
                bottom = [b + v for b, v in zip(bottom, values)]
                if source_labels.get(source, source) not in legend_labels:
                    legend_handles.append(bars[0])
                    legend_labels.append(source_labels.get(source, source))

        user_values = [user_by_case.get(case) for case in cases]
        marker_y = [v if v is not None else float("nan") for v in user_values]
        user_handle = ax.scatter(
            x, marker_y, marker="D", s=28, facecolor="black",
            edgecolor="white", linewidth=0.45, zorder=4,
            label="User Visible",
        )
        if "User Visible" not in legend_labels:
            legend_handles.append(user_handle)
            legend_labels.append("User Visible")

        if raw_limits.get("write"):
            line = ax.axhline(
                raw_limits["write"], color="#9B2F2F",
                linestyle=(0, (5.0, 2.2)), linewidth=1.0, zorder=1,
            )
            if "Raw NoF Write Limit" not in limit_labels:
                limit_handles.append(line)
                limit_labels.append("Raw NoF Write Limit")
        if raw_limits.get("read"):
            line = ax.axhline(
                raw_limits["read"], color="#2F5F9B",
                linestyle=(0, (1.4, 1.8)), linewidth=1.0, zorder=1,
            )
            if "Raw NoF Read Limit" not in limit_labels:
                limit_handles.append(line)
                limit_labels.append("Raw NoF Read Limit")

        ax.text(0.5, -0.32, title, transform=ax.transAxes, ha="center", va="top")
        ax.set_xticks(x)
        ax.set_xticklabels(xlabels, rotation=0, ha="center")
        ax.set_xlabel("Owner Threads / Client Threads / Iodepth", labelpad=2)
        ax.set_ylabel("IO Engine Throughput (MB/s)", labelpad=2)
        ax.grid(axis="y", color="#D9D9D9", linewidth=0.6)
        ax.set_axisbelow(True)
        ax.spines["top"].set_visible(False)
        ax.spines["right"].set_visible(False)
        if not active_sources:
            ax.text(0.5, 0.5, "No data", transform=ax.transAxes,
                    ha="center", va="center", color="#777777")
        ymax = max(
            [raw_limits.get("write", 0.0), raw_limits.get("read", 0.0)]
            + [
                sum((by_case.get(case) or {}).get(direction, {}).values())
                for case in cases
                for direction in ("write", "read")
            ]
            + [v for v in user_values if v is not None]
        )
        if ymax > 0:
            ax.set_ylim(0, ymax * 1.12)

    from matplotlib.patches import Patch
    direction_handles.extend([
        Patch(facecolor="white", edgecolor="#2F2F2F", linewidth=0.7, label=direction_labels["write"]),
        Patch(facecolor="white", edgecolor="#2F2F2F", linewidth=0.7, hatch=direction_hatches["read"], label=direction_labels["read"]),
    ])
    direction_legend_labels.extend([direction_labels["write"], direction_labels["read"]])

    fig.legend(
        legend_handles + direction_handles + limit_handles,
        legend_labels + direction_legend_labels + limit_labels,
        loc="upper center", ncol=4,
        frameon=False, bbox_to_anchor=(0.5, 1.015),
        columnspacing=1.0, handlelength=1.4,
    )
    fig.subplots_adjust(left=0.085, right=0.995, top=0.76, bottom=0.28, wspace=0.16)

    figure_dir.mkdir(parents=True, exist_ok=True)
    out = figure_dir / "queued_ioengine_traffic_breakdown.pdf"
    fig.savefig(out, bbox_inches="tight", pad_inches=0.02)
    plt.close(fig)
    return out


def require_complete_reads(rounds):
    missing = [
        (
            f"{item['round_id']}(owners={item.get('owner_threads')},"
            f"threads={item.get('thread_count')},iodepth={item.get('iodepth')})"
        )
        for item in rounds
        if not item["export"].get("read_complete")
    ]
    if missing:
        print(
            "missing queued read result sections: " + ", ".join(missing),
            file=sys.stderr,
        )
        return 1
    return 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw-dir", required=True, type=Path)
    parser.add_argument("--metrics-dir", required=True, type=Path)
    parser.add_argument("--figure-dir", type=Path)
    parser.add_argument("--stage", required=True)
    parser.add_argument("--require-read", action="store_true")
    args = parser.parse_args()

    stage_dir = args.raw_dir / args.stage
    rounds = build_rounds(stage_dir)
    rows = stage_rows(rounds)
    write_csvs(args.metrics_dir, rounds, rows)
    write_markdown(args.metrics_dir, args.raw_dir, args.stage, rounds, rows)
    if args.figure_dir is not None:
        make_breakdown_plot(args.figure_dir, rows)
        make_ioengine_breakdown_plot(args.figure_dir, rounds)
    if args.require_read:
        return require_complete_reads(rounds)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

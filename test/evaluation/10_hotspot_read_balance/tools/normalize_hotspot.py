#!/usr/bin/env python3

import argparse
import csv
import re
import sys
from collections import defaultdict
from pathlib import Path


POINT_RE = re.compile(r"(?:^|[.])run_hotspot_(cacheon|cacheoff)_(uniform|zipf_0p[0-9]+)")
SKEW_ORDER = {
    "uniform": 0,
    "zipf_0p60": 1,
    "zipf_0p70": 2,
    "zipf_0p80": 3,
    "zipf_0p90": 4,
    "zipf_0p95": 5,
    "zipf_0p99": 6,
}
CACHE_ORDER = {"cacheoff": 0, "cacheon": 1}


def parse_args():
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw-dir", required=True)
    parser.add_argument("--out-dir", required=True)
    return parser.parse_args()


def parse_meta(path):
    values = {}
    if path is None or not path.exists():
        return values
    with path.open("r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line or "=" not in line:
                continue
            key, value = line.split("=", 1)
            values[key] = value
    return values


def point_from_path(path):
    match = POINT_RE.search(path.name)
    if match is None:
        return None
    cache_mode = match.group(1)
    skew = match.group(2)
    theta = ""
    if skew.startswith("zipf_"):
        theta = skew.removeprefix("zipf_").replace("p", ".")
    return cache_mode, skew, theta


def sibling(path, suffix):
    stem = path.name
    if stem.endswith(".handler_latency.tsv"):
        stem = stem[: -len(".handler_latency.tsv")]
    elif stem.endswith(".read_cache_stats.tsv"):
        stem = stem[: -len(".read_cache_stats.tsv")]
    else:
        stem = path.stem
    candidate = path.with_name(stem + suffix)
    return candidate if candidate.exists() else None


def read_tsv(path):
    with path.open("r", encoding="utf-8", errors="replace", newline="") as fh:
        reader = csv.DictReader(fh, delimiter="\t")
        for row in reader:
            if row:
                yield row


def as_float(value, default=0.0):
    try:
        return float(value)
    except (TypeError, ValueError):
        return default


def as_int(value, default=0):
    try:
        return int(float(value))
    except (TypeError, ValueError):
        return default


def normalize_handler_latency(raw_dir):
    rows = []
    validations = []
    for path in sorted(raw_dir.rglob("*.handler_latency.tsv")):
        point = point_from_path(path)
        if point is None:
            continue
        cache_mode, skew, theta = point
        meta_path = sibling(path, ".meta")
        meta = parse_meta(meta_path)
        transport = meta.get("case", "")
        workload = meta.get("workload", "")
        rf = meta.get("replication_factor", "")
        client_threads = meta.get("client_threads", "")
        recordcount = meta.get("recordcount", "")
        operationcount = meta.get("operationcount", "")
        requestdistribution = meta.get("requestdistribution", "")
        zipfianconstant = meta.get("zipfianconstant", theta)
        total_handlers = 0
        total_overall = None
        handler_sum = 0
        handler_ids = set()
        for row in read_tsv(path):
            handler_id = row.get("handler_id", "")
            requests = as_int(row.get("requests"))
            request_share = as_float(row.get("request_share"))
            if handler_id == "overall":
                total_overall = requests
            else:
                handler_sum += requests
                handler_ids.add(handler_id)
            rows.append({
                "transport": transport,
                "cache_mode": cache_mode,
                "skew": skew,
                "theta": theta,
                "phase": row.get("phase", ""),
                "operation": row.get("operation", ""),
                "handler_id": handler_id,
                "requests": str(requests),
                "request_share": f"{request_share:.12g}",
                "request_share_percent": f"{request_share * 100.0:.6f}",
                "avg_latency_us": row.get("avg_latency_us", ""),
                "p99_latency_us": row.get("p99_latency_us", ""),
                "rf": rf,
                "client_threads": client_threads,
                "recordcount": recordcount,
                "operationcount": operationcount,
                "workload": workload,
                "requestdistribution": requestdistribution,
                "zipfianconstant": zipfianconstant,
                "source_file": str(path),
                "source_meta_file": str(meta_path or ""),
            })
        total_handlers = len(handler_ids)
        ok = True
        reason = "ok"
        if total_overall is None:
            ok = False
            reason = "missing_overall_row"
        elif handler_sum != total_overall:
            ok = False
            reason = f"handler_sum_{handler_sum}_ne_overall_{total_overall}"
        elif total_handlers != 3:
            ok = False
            reason = f"handler_count_{total_handlers}_ne_3"
        validations.append({
            "transport": transport,
            "cache_mode": cache_mode,
            "skew": skew,
            "check": "handler_requests",
            "ok": "1" if ok else "0",
            "detail": reason,
            "source_file": str(path),
        })
    return rows, validations


def normalize_cache_stats(raw_dir):
    rows = []
    validations = []
    for path in sorted(raw_dir.rglob("*.read_cache_stats.tsv")):
        point = point_from_path(path)
        if point is None:
            continue
        cache_mode, skew, theta = point
        meta_path = sibling(path, ".meta")
        meta = parse_meta(meta_path)
        transport = meta.get("case", "")
        total_hits = 0
        for row in read_tsv(path):
            hit = as_int(row.get("hit"))
            total_hits += hit
            out = {
                "transport": transport,
                "cache_mode": cache_mode,
                "skew": skew,
                "theta": theta,
                "rf": meta.get("replication_factor", ""),
                "client_threads": meta.get("client_threads", ""),
                "source_file": str(path),
                "source_meta_file": str(meta_path or ""),
            }
            out.update(row)
            rows.append(out)
        ok = not (cache_mode == "cacheoff" and total_hits != 0)
        validations.append({
            "transport": transport,
            "cache_mode": cache_mode,
            "skew": skew,
            "check": "cacheoff_hits",
            "ok": "1" if ok else "0",
            "detail": "ok" if ok else f"cacheoff_hit_sum_{total_hits}",
            "source_file": str(path),
        })
    return rows, validations


def write_table(path, rows, fieldnames):
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=fieldnames, delimiter="\t", extrasaction="ignore")
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def main():
    args = parse_args()
    raw_dir = Path(args.raw_dir)
    out_dir = Path(args.out_dir)
    handler_rows, handler_validations = normalize_handler_latency(raw_dir)
    cache_rows, cache_validations = normalize_cache_stats(raw_dir)
    validations = handler_validations + cache_validations

    if not handler_rows:
        print(f"no Eval10 handler latency files found under {raw_dir}", file=sys.stderr)
        return 2

    handler_rows.sort(key=lambda r: (
        r["transport"],
        CACHE_ORDER.get(r["cache_mode"], 99),
        SKEW_ORDER.get(r["skew"], 99),
        r["handler_id"],
    ))
    cache_rows.sort(key=lambda r: (
        r["transport"],
        CACHE_ORDER.get(r["cache_mode"], 99),
        SKEW_ORDER.get(r["skew"], 99),
        r.get("handler_id", ""),
    ))

    write_table(
        out_dir / "hotspot_handler_latency.tsv",
        handler_rows,
        [
            "transport", "cache_mode", "skew", "theta", "phase", "operation",
            "handler_id", "requests", "request_share", "request_share_percent",
            "avg_latency_us", "p99_latency_us", "rf", "client_threads",
            "recordcount", "operationcount", "workload", "requestdistribution",
            "zipfianconstant", "source_file", "source_meta_file",
        ],
    )
    if cache_rows:
        cache_fieldnames = sorted({key for row in cache_rows for key in row.keys()})
        write_table(out_dir / "hotspot_cache_stats.tsv", cache_rows, cache_fieldnames)
    write_table(
        out_dir / "validation.tsv",
        validations,
        ["transport", "cache_mode", "skew", "check", "ok", "detail", "source_file"],
    )

    bad = [row for row in validations if row.get("ok") != "1"]
    if bad:
        for row in bad:
            print(f"validation failed: {row}", file=sys.stderr)
        return 3
    return 0


if __name__ == "__main__":
    raise SystemExit(main())


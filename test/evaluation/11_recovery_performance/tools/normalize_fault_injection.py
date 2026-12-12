#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
import re
from pathlib import Path
from typing import Dict, Iterable, List, Optional


def parse_qps(path: Path) -> List[Dict[str, str]]:
    rows: List[Dict[str, str]] = []
    sample_idx = 0
    qps_format = "v1"
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line:
            continue
        if line.startswith("#"):
            if "qps_format=v2" in line:
                qps_format = "v2"
            continue
        if line.endswith("QPS:"):
            qps_format = "v1"
            continue
        if qps_format == "v2":
            if line.startswith("sample_idx"):
                continue
            parts = re.split(r"\s+", line)
            if len(parts) < 4:
                continue
            try:
                sample = int(parts[0])
                steady_elapsed_ms = int(parts[1])
                system_time_ns = int(parts[2])
                ops = int(parts[3])
            except ValueError:
                continue
            rows.append(
                {
                    "sample_idx": str(sample),
                    "time_s": str(sample),
                    "steady_elapsed_ms": str(steady_elapsed_ms),
                    "system_time_ns": str(system_time_ns),
                    "ops": str(ops),
                    "throughput_kops": f"{ops / 1000.0:.6f}",
                    "qps_format": "v2",
                    "source": str(path),
                }
            )
            sample_idx = max(sample_idx, sample)
            continue
        if not re.fullmatch(r"-?\d+", line):
            continue
        sample_idx += 1
        ops = int(line)
        rows.append(
            {
                "sample_idx": str(sample_idx),
                "time_s": str(sample_idx),
                "steady_elapsed_ms": "",
                "system_time_ns": "",
                "ops": str(ops),
                "throughput_kops": f"{ops / 1000.0:.6f}",
                "qps_format": "v1",
                "source": str(path),
            }
        )
    if not rows:
        raise ValueError(f"no QPS samples in {path}")
    return rows


def align_qps_times(
    qps_rows: List[Dict[str, str]],
    events: List[Dict[str, str]],
    fault_after_seconds: float,
) -> List[Dict[str, str]]:
    injection_ns = first_ns(events, "injected", "kill_term", "kill_kill")
    if injection_ns is None:
        return qps_rows
    aligned: List[Dict[str, str]] = []
    for row in qps_rows:
        out = dict(row)
        system_time_ns = out.get("system_time_ns", "")
        if system_time_ns.isdigit():
            time_s = fault_after_seconds + (
                int(system_time_ns) - injection_ns
            ) / 1_000_000_000.0
            out["time_s"] = f"{time_s:.6f}"
        aligned.append(out)
    return aligned


def read_client_event(path: Path) -> List[Dict[str, str]]:
    rows: List[Dict[str, str]] = []
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = raw.rstrip("\n").split("\t", 2)
        if len(parts) < 2 or not parts[0].isdigit():
            continue
        rows.append(
            {
                "ns": parts[0],
                "event": parts[1],
                "detail": parts[2] if len(parts) > 2 else "",
                "source": str(path),
            }
        )
    return rows


def read_server_event(path: Path) -> List[Dict[str, str]]:
    rows: List[Dict[str, str]] = []
    for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
        parts = raw.rstrip("\n").split("\t", 3)
        if len(parts) < 2 or not parts[0].isdigit():
            continue
        detail = parts[3] if len(parts) > 3 else ""
        if len(parts) > 2:
            detail = f"instance_id={parts[2]} {detail}".strip()
        rows.append(
            {
                "ns": parts[0],
                "event": parts[1],
                "detail": detail,
                "source": str(path),
            }
        )
    return rows


def read_fault_event(path: Path) -> List[Dict[str, str]]:
    rows: List[Dict[str, str]] = []
    with path.open(newline="", encoding="utf-8", errors="replace") as fh:
        reader = csv.DictReader(fh, delimiter="\t")
        for row in reader:
            event = (row.get("event") or "").strip()
            ns = (row.get("ns") or "").strip()
            if not event or not ns.isdigit():
                continue
            detail = f"phase={row.get('phase', '')} pid={row.get('pid', '')}".strip()
            rows.append(
                {
                    "ns": ns,
                    "event": event,
                    "detail": detail,
                    "source": str(path),
                }
            )
    return rows


def find_one(paths: Iterable[Path], label: str) -> Path:
    candidates = sorted(paths)
    if not candidates:
        raise FileNotFoundError(f"missing {label}")
    return candidates[0]


def first_ns(events: List[Dict[str, str]], *names: str) -> Optional[int]:
    name_set = set(names)
    values = [int(row["ns"]) for row in events if row["event"] in name_set and row["ns"].isdigit()]
    return min(values) if values else None


def first_event_time(by_event: Dict[str, float], *names: str) -> float:
    for name in names:
        value = by_event.get(name)
        if value is not None:
            return value
    return 0.0


def normalize_event_times(
    events: List[Dict[str, str]], fault_after_seconds: float
) -> List[Dict[str, str]]:
    injection_ns = first_ns(events, "injected", "kill_term", "kill_kill")
    normalized: List[Dict[str, str]] = []
    for row in events:
        ns = int(row["ns"])
        if injection_ns is None:
            time_s = fault_after_seconds
        else:
            time_s = fault_after_seconds + (ns - injection_ns) / 1_000_000_000.0
        normalized.append(
            {
                "event": row["event"],
                "time_s": f"{time_s:.6f}",
                "ns": row["ns"],
                "detail": row.get("detail", ""),
                "source": row.get("source", ""),
            }
        )
    return sorted(normalized, key=lambda row: (float(row["time_s"]), row["event"]))


def write_tsv(path: Path, rows: List[Dict[str, str]], fields: List[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, delimiter="\t", fieldnames=fields)
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--raw-dir", required=True)
    parser.add_argument("--normalized-dir", required=True)
    parser.add_argument("--table-dir", required=True)
    parser.add_argument("--fault-after-seconds", type=float, default=30.0)
    args = parser.parse_args()

    raw_dir = Path(args.raw_dir)
    normalized_dir = Path(args.normalized_dir)
    table_dir = Path(args.table_dir)

    qps_path = find_one(raw_dir.glob("**/*.run.qps.log"), "run QPS log")
    qps_rows = parse_qps(qps_path)

    events: List[Dict[str, str]] = []
    for path in sorted(raw_dir.glob("**/*.fault_injection.tsv")):
        events.extend(read_fault_event(path))
    for path in sorted(raw_dir.glob("**/*.eval11_client_events.tsv")):
        events.extend(read_client_event(path))
    for path in sorted(raw_dir.glob("**/*.eval11_server_events.tsv")):
        events.extend(read_server_event(path))
    if not events:
        raise FileNotFoundError(f"no Eval11 event files under {raw_dir}")
    qps_rows = align_qps_times(qps_rows, events, args.fault_after_seconds)
    event_rows = normalize_event_times(events, args.fault_after_seconds)

    by_event: Dict[str, float] = {}
    for row in event_rows:
        by_event.setdefault(row["event"], float(row["time_s"]))
    injection_t = first_event_time(
        by_event, "injected", "kill_term", "kill_kill"
    ) or args.fault_after_seconds
    prepare_request_t = first_event_time(by_event, "prepare_request")
    prepare_done_t = first_event_time(by_event, "prepare_done")
    replacement_prepare_ready_t = first_event_time(
        by_event, "replacement_prepare_ready"
    )
    recover_request_t = first_event_time(by_event, "recover_request")
    replacement_reuse_t = first_event_time(by_event, "replacement_reuse")
    owner_replacement_ready_t = first_event_time(
        by_event, "owner_replacement_ready"
    )
    replacement_ready_t = first_event_time(
        by_event, "owner_replacement_ready", "replacement_ready",
        "replacement_reuse"
    )
    thread_endpoint_refreshed_t = first_event_time(
        by_event, "thread_endpoint_refreshed"
    )
    recover_done_t = first_event_time(by_event, "recover_done")
    summary_rows = [
        {
            "run_raw_dir": str(raw_dir),
            "qps_source": str(qps_path),
            "samples": str(len(qps_rows)),
            "fault_injection_s": f"{injection_t:.6f}",
            "prepare_request_s": f"{prepare_request_t:.6f}",
            "prepare_done_s": f"{prepare_done_t:.6f}",
            "replacement_prepare_ready_s": f"{replacement_prepare_ready_t:.6f}",
            "recover_request_s": f"{recover_request_t:.6f}",
            "replacement_reuse_s": f"{replacement_reuse_t:.6f}",
            "owner_replacement_ready_s": f"{owner_replacement_ready_t:.6f}",
            "replacement_ready_s": f"{replacement_ready_t:.6f}",
            "thread_endpoint_refreshed_s": f"{thread_endpoint_refreshed_t:.6f}",
            "recover_done_s": f"{recover_done_t:.6f}",
            "prepare_ms": (
                f"{(prepare_done_t - prepare_request_t) * 1000.0:.6f}"
                if prepare_request_t and prepare_done_t
                else ""
            ),
            "server_prepare_ms": (
                f"{(replacement_prepare_ready_t - prepare_request_t) * 1000.0:.6f}"
                if prepare_request_t and replacement_prepare_ready_t
                else ""
            ),
            "monitor_recovery_ms": (
                f"{(recover_done_t - recover_request_t) * 1000.0:.6f}"
                if recover_request_t and recover_done_t
                else ""
            ),
            "route_update_ms": (
                f"{(thread_endpoint_refreshed_t - owner_replacement_ready_t) * 1000.0:.6f}"
                if owner_replacement_ready_t and thread_endpoint_refreshed_t
                else ""
            ),
            "service_recovery_ms": (
                f"{(recover_done_t - injection_t) * 1000.0:.6f}"
                if recover_done_t
                else ""
            ),
        }
    ]

    write_tsv(
        normalized_dir / "fault_injection_timeseries.tsv",
        qps_rows,
        [
            "sample_idx",
            "time_s",
            "steady_elapsed_ms",
            "system_time_ns",
            "ops",
            "throughput_kops",
            "qps_format",
            "source",
        ],
    )
    write_tsv(
        normalized_dir / "fault_injection_events.tsv",
        event_rows,
        ["event", "time_s", "ns", "detail", "source"],
    )
    write_tsv(
        table_dir / "fault_injection_summary.tsv",
        summary_rows,
        [
            "run_raw_dir",
            "qps_source",
            "samples",
            "fault_injection_s",
            "prepare_request_s",
            "prepare_done_s",
            "replacement_prepare_ready_s",
            "recover_request_s",
            "replacement_reuse_s",
            "owner_replacement_ready_s",
            "replacement_ready_s",
            "thread_endpoint_refreshed_s",
            "recover_done_s",
            "prepare_ms",
            "server_prepare_ms",
            "monitor_recovery_ms",
            "route_update_ms",
            "service_recovery_ms",
        ],
    )


if __name__ == "__main__":
    main()

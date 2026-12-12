#!/usr/bin/env python3

from __future__ import annotations

import argparse
import csv
from pathlib import Path
from typing import Dict, Iterable, List, Optional


def read_csv_one(path: Path) -> Dict[str, str]:
    if not path.exists():
        raise FileNotFoundError(path)
    with path.open(newline="", encoding="utf-8") as fh:
        rows = list(csv.DictReader(fh))
    if not rows:
        raise ValueError(f"empty CSV: {path}")
    return rows[0]


def read_tsv_rows(path: Path) -> List[Dict[str, str]]:
    if not path.exists():
        raise FileNotFoundError(path)
    with path.open(newline="", encoding="utf-8") as fh:
        return list(csv.DictReader(fh, delimiter="\t"))


def fnum(row: Dict[str, str], key: str, default: float = 0.0) -> float:
    raw = row.get(key, "")
    if raw in ("", None):
      return default
    return float(raw)


def find_summary_row(
    raw_dir: Path,
    method: str,
    records: int,
    required: bool = True,
) -> Optional[Dict[str, str]]:
    candidates = sorted(raw_dir.glob(f"*/{method}/summary.tsv"))
    for path in candidates:
        for row in read_tsv_rows(path):
            if row.get("record_count") == str(records):
                row = dict(row)
                row["_summary_path"] = str(path)
                return row
    if required:
        raise FileNotFoundError(f"No Eval11 summary row for method={method} records={records} under {raw_dir}")
    return None


def add_direct_rocksdb(
    raw_dir: Path,
    method: str,
    records: int,
    summary_rows: List[Dict[str, str]],
    segment_rows: List[Dict[str, str]],
) -> None:
    row = find_summary_row(raw_dir, method, records)
    assert row is not None
    filesystem_ms = fnum(row, "filesystem_open_ms")
    storage_runtime_ms = fnum(row, "storage_runtime_open_ms")
    db_open_ms = fnum(row, "rocksdb_open_ms")
    total_ms = fnum(row, "recovery_open_ms")
    if total_ms <= 0:
        total_ms = filesystem_ms + storage_runtime_ms + db_open_ms
    db_recovery_ms = filesystem_ms + db_open_ms

    summary_rows.append(
        {
            "method": method,
            "record_count": str(records),
            "logical_kv_gib": f"{records * 1024 / (1024**3):.6f}",
            "recovery_open_ms": f"{db_recovery_ms:.6f}",
            "total_open_ms": f"{total_ms:.6f}",
            "storage_runtime_open_ms": f"{storage_runtime_ms:.6f}",
            "status": row.get("status", ""),
            "source": row.get("recovery_meta") or row.get("_summary_path", ""),
        }
    )

    segment_rows.append(
        {
            "method": method,
            "record_count": str(records),
            "segment": "filesystem_open",
            "duration_ms": f"{filesystem_ms:.6f}",
            "kind": "storage",
        }
    )
    segment_rows.append(
        {
            "method": method,
            "record_count": str(records),
            "segment": "rocksdb_open",
            "duration_ms": f"{db_open_ms:.6f}",
            "kind": "db",
        }
    )


def add_nofdb(
    raw_dir: Path,
    records: int,
    summary_rows: List[Dict[str, str]],
    segment_rows: List[Dict[str, str]],
) -> None:
    summary_row = find_summary_row(raw_dir, "nofdb", records, required=False)
    candidates = sorted(raw_dir.glob(f"*/nofdb/records_{records}/recovery_open.tsv"))
    if not candidates and summary_row is not None:
        candidate = summary_row.get("recovery_open_tsv", "")
        if candidate:
            candidates = [Path(candidate)]
    if not candidates:
        raise FileNotFoundError(f"No NoFDB recovery_open.tsv for records={records} under {raw_dir}")
    path = candidates[0]
    row = read_tsv_rows(path)[0]
    total_open_ms = fnum(row, "open_total_us") / 1000.0
    if total_open_ms <= 0:
        total_open_ms = fnum(row, "open_wall_us") / 1000.0
    storage_runtime_ms = fnum(row, "init_nof_us") / 1000.0
    init_db_ms = fnum(row, "init_db_us") / 1000.0
    recover_total_ms = fnum(row, "recover_total_us") / 1000.0
    db_recovery_ms = init_db_ms + recover_total_ms
    if db_recovery_ms <= 0 and total_open_ms > 0:
        db_recovery_ms = max(total_open_ms - storage_runtime_ms, 0.0)
    metadata_ms = (
        fnum(row, "manifest_recover_us")
        or fnum(row, "version_manifest_recover_us")
    ) / 1000.0
    wal_ms = fnum(row, "wal_replay_us") / 1000.0
    other_ms = max(db_recovery_ms - metadata_ms - wal_ms, 0.0)

    summary_rows.append(
        {
            "method": "nofdb",
            "record_count": str(records),
            "logical_kv_gib": f"{records * 1024 / (1024**3):.6f}",
            "recovery_open_ms": f"{db_recovery_ms:.6f}",
            "total_open_ms": f"{total_open_ms:.6f}",
            "storage_runtime_open_ms": f"{storage_runtime_ms:.6f}",
            "status": "ok",
            "source": str(path),
        }
    )
    for segment, duration, kind in [
        ("metadata_recovery", metadata_ms, "metadata"),
        ("wal_replay", wal_ms, "wal"),
        ("other_open", other_ms, "db"),
    ]:
        segment_rows.append(
            {
                "method": "nofdb",
                "record_count": str(records),
                "segment": segment,
                "duration_ms": f"{duration:.6f}",
                "kind": kind,
            }
        )


def write_tsv(path: Path, rows: Iterable[Dict[str, str]], fields: List[str]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", newline="", encoding="utf-8") as fh:
        writer = csv.DictWriter(fh, delimiter="\t", fieldnames=fields)
        writer.writeheader()
        for row in rows:
            writer.writerow(row)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--raw-dir", required=True)
    parser.add_argument("--normalized-dir", required=True)
    parser.add_argument("--table-dir", required=True)
    parser.add_argument("--record-counts", nargs="+", type=int, required=True)
    args = parser.parse_args()

    repo = Path(args.repo)
    raw_dir = Path(args.raw_dir)
    normalized_dir = Path(args.normalized_dir)
    table_dir = Path(args.table_dir)
    summary_rows: List[Dict[str, str]] = []
    segment_rows: List[Dict[str, str]] = []

    for records in args.record_counts:
        add_direct_rocksdb(raw_dir, "rocksdb_ext4", records, summary_rows, segment_rows)
        add_direct_rocksdb(raw_dir, "rocksdb_blobfs", records, summary_rows, segment_rows)
        add_nofdb(raw_dir, records, summary_rows, segment_rows)

    method_order = {"rocksdb_ext4": 0, "rocksdb_blobfs": 1, "nofdb": 2}
    summary_rows.sort(key=lambda r: (int(r["record_count"]), method_order.get(r["method"], 99)))
    segment_rows.sort(key=lambda r: (int(r["record_count"]), method_order.get(r["method"], 99)))

    summary_fields = [
        "method",
        "record_count",
        "logical_kv_gib",
        "recovery_open_ms",
        "total_open_ms",
        "storage_runtime_open_ms",
        "status",
        "source",
    ]
    segment_fields = ["method", "record_count", "segment", "duration_ms", "kind"]
    write_tsv(normalized_dir / "recovery_summary.tsv", summary_rows, summary_fields)
    write_tsv(normalized_dir / "recovery_segments.tsv", segment_rows, segment_fields)
    write_tsv(table_dir / "recovery_summary.tsv", summary_rows, summary_fields)
    write_tsv(table_dir / "recovery_segments.tsv", segment_rows, segment_fields)


if __name__ == "__main__":
    main()

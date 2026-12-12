#!/usr/bin/env python3
"""Generate a Cassandra/DEPART cassandra.yaml for the active CloudLab run.

This intentionally avoids a YAML dependency. Cassandra's distributed sample
configuration is stable enough for the small set of top-level scalar/block
replacements we need here.
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys


SCALAR_KEYS = {
    "cluster_name",
    "listen_address",
    "broadcast_address",
    "rpc_address",
    "broadcast_rpc_address",
    "storage_port",
    "ssl_storage_port",
    "native_transport_port",
    "num_tokens",
    "start_native_transport",
    "start_rpc",
    "auto_bootstrap",
    "endpoint_snitch",
    "initial_token",
    "hints_directory",
    "commitlog_directory",
    "commitlog_sync",
    "commitlog_sync_batch_window_in_ms",
    "commitlog_sync_period_in_ms",
    "saved_caches_directory",
    "cdc_raw_directory",
    "disk_access_mode",
    "key_cache_size_in_mb",
    "row_cache_size_in_mb",
    "counter_cache_size_in_mb",
    "file_cache_size_in_mb",
    "memtable_heap_space_in_mb",
    "memtable_offheap_space_in_mb",
    "memtable_allocation_type",
}


def allowed_ip(ip: str, prefixes: list[str]) -> bool:
    return any(ip.startswith(prefix) for prefix in prefixes)


def yaml_quote(value: str) -> str:
    escaped = value.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def scalar_line(key: str, value: str) -> str:
    if key in {
        "storage_port",
        "ssl_storage_port",
        "native_transport_port",
        "num_tokens",
        "start_native_transport",
        "start_rpc",
        "auto_bootstrap",
        "commitlog_sync_batch_window_in_ms",
        "commitlog_sync_period_in_ms",
        "disk_access_mode",
        "key_cache_size_in_mb",
        "row_cache_size_in_mb",
        "counter_cache_size_in_mb",
        "file_cache_size_in_mb",
        "memtable_heap_space_in_mb",
        "memtable_offheap_space_in_mb",
        "memtable_allocation_type",
    }:
        return f"{key}: {value}\n"
    return f"{key}: {yaml_quote(value)}\n"


def is_key_line(line: str, key: str) -> bool:
    return re.match(rf"^\s*#?\s*{re.escape(key)}\s*:", line) is not None


def skip_yaml_value_block(lines: list[str], start: int) -> int:
    """Skip indented/commented list entries after a top-level key replacement."""
    i = start + 1
    while i < len(lines):
        stripped = lines[i].lstrip()
        if stripped == "":
            i += 1
            continue
        if lines[i].startswith(" ") or lines[i].startswith("\t"):
            i += 1
            continue
        if stripped.startswith("#") and re.match(r"^#\s+[-A-Za-z0-9_]", stripped):
            i += 1
            continue
        break
    return i


def configure(lines: list[str], replacements: dict[str, str], data_dir: str) -> list[str]:
    out: list[str] = []
    replaced = set()
    i = 0

    while i < len(lines):
        line = lines[i]

        if is_key_line(line, "data_file_directories"):
            out.append("data_file_directories:\n")
            out.append(f"    - {data_dir}\n")
            replaced.add("data_file_directories")
            i = skip_yaml_value_block(lines, i)
            continue

        matched_key = None
        for key in SCALAR_KEYS:
            if is_key_line(line, key):
                matched_key = key
                break

        if matched_key and matched_key in replacements:
            out.append(scalar_line(matched_key, replacements[matched_key]))
            replaced.add(matched_key)
            i += 1
            continue

        if re.search(r"-\s*seeds\s*:", line):
            indent = re.match(r"^(\s*)", line).group(1)
            out.append(f"{indent}- seeds: {yaml_quote(replacements['seeds'])}\n")
            replaced.add("seeds")
            i += 1
            continue

        out.append(line)
        i += 1

    missing_scalars = [key for key in replacements if key not in replaced and key != "seeds"]
    if missing_scalars or "data_file_directories" not in replaced:
        out.append("\n# NoFDB generated path/network overrides.\n")
    if "data_file_directories" not in replaced:
        out.append("data_file_directories:\n")
        out.append(f"    - {data_dir}\n")
    for key in missing_scalars:
        out.append(scalar_line(key, replacements[key]))
    if "seeds" not in replaced:
        out.append("seed_provider:\n")
        out.append("    - class_name: org.apache.cassandra.locator.SimpleSeedProvider\n")
        out.append("      parameters:\n")
        out.append(f"          - seeds: {yaml_quote(replacements['seeds'])}\n")

    return out


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--input", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--cluster-name", required=True)
    parser.add_argument("--listen-ip", required=True)
    parser.add_argument("--seed-ips", required=True)
    parser.add_argument("--allowed-prefix", action="append", default=[])
    parser.add_argument("--data-root", required=True)
    parser.add_argument("--storage-port", default="6000")
    parser.add_argument("--ssl-storage-port", default="7001")
    parser.add_argument("--native-port", default="9042")
    parser.add_argument("--num-tokens")
    parser.add_argument("--initial-token")
    parser.add_argument("--auto-bootstrap")
    parser.add_argument("--commitlog-sync", choices=["batch", "periodic"])
    parser.add_argument("--commitlog-sync-batch-window-ms")
    parser.add_argument("--commitlog-sync-period-ms")
    args = parser.parse_args()

    seed_ips = [ip.strip() for ip in args.seed_ips.split(",") if ip.strip()]
    if not seed_ips:
        print("at least one seed IP is required", file=sys.stderr)
        return 2

    prefixes = args.allowed_prefix
    if prefixes:
        for label, ip in [("listen IP", args.listen_ip), *[(f"seed IP {i}", ip) for i, ip in enumerate(seed_ips)]]:
            if not allowed_ip(ip, prefixes):
                print(f"{label} is outside allowed prefixes: {ip} not in {prefixes}", file=sys.stderr)
                return 3

    input_path = pathlib.Path(args.input)
    output_path = pathlib.Path(args.output)
    lines = input_path.read_text(encoding="utf-8").splitlines(keepends=True)

    data_root = pathlib.Path(args.data_root)
    replacements = {
        "cluster_name": args.cluster_name,
        "listen_address": args.listen_ip,
        "broadcast_address": args.listen_ip,
        "rpc_address": args.listen_ip,
        "broadcast_rpc_address": args.listen_ip,
        "storage_port": args.storage_port,
        "ssl_storage_port": args.ssl_storage_port,
        "native_transport_port": args.native_port,
        "start_native_transport": "true",
        "start_rpc": "false",
        "endpoint_snitch": "SimpleSnitch",
        "hints_directory": str(data_root / "hints"),
        "commitlog_directory": str(data_root / "commitlog"),
        "saved_caches_directory": str(data_root / "saved_caches"),
        "cdc_raw_directory": str(data_root / "cdc_raw"),
        "disk_access_mode": "standard",
        "key_cache_size_in_mb": "0",
        "row_cache_size_in_mb": "0",
        "counter_cache_size_in_mb": "0",
        "file_cache_size_in_mb": "0",
        "memtable_heap_space_in_mb": "192",
        "memtable_offheap_space_in_mb": "0",
        "memtable_allocation_type": "heap_buffers",
        "seeds": ",".join(seed_ips),
    }

    if args.num_tokens is not None:
        try:
            num_tokens = int(args.num_tokens)
        except ValueError:
            print(f"num_tokens must be an integer: {args.num_tokens}", file=sys.stderr)
            return 5
        if num_tokens < 1:
            print(f"num_tokens must be >= 1: {num_tokens}", file=sys.stderr)
            return 5
        replacements["num_tokens"] = str(num_tokens)
    if args.initial_token is not None:
        replacements["initial_token"] = args.initial_token
    if args.auto_bootstrap is not None:
        auto_bootstrap = args.auto_bootstrap.lower()
        if auto_bootstrap not in {"true", "false"}:
            print(f"auto_bootstrap must be true or false: {args.auto_bootstrap}", file=sys.stderr)
            return 5
        replacements["auto_bootstrap"] = auto_bootstrap
    if args.commitlog_sync is not None:
        replacements["commitlog_sync"] = args.commitlog_sync
        if args.commitlog_sync == "batch":
            batch_window = args.commitlog_sync_batch_window_ms or "1"
            try:
                batch_value = float(batch_window)
            except ValueError:
                print(f"commitlog sync batch window must be numeric: {batch_window}", file=sys.stderr)
                return 5
            if batch_value <= 0:
                print(f"commitlog sync batch window must be positive: {batch_window}", file=sys.stderr)
                return 5
            replacements["commitlog_sync_batch_window_in_ms"] = batch_window
            # Cassandra requires this to be absent or zero in batch mode. Setting
            # it to zero is simpler and keeps the replacement idempotent.
            replacements["commitlog_sync_period_in_ms"] = "0"
        else:
            sync_period = args.commitlog_sync_period_ms or "10000"
            try:
                period_value = int(sync_period)
            except ValueError:
                print(f"commitlog sync period must be an integer: {sync_period}", file=sys.stderr)
                return 5
            if period_value <= 0:
                print(f"commitlog sync period must be positive: {sync_period}", file=sys.stderr)
                return 5
            replacements["commitlog_sync_period_in_ms"] = sync_period
            # Cassandra requires the batch window to be unset/NaN in periodic
            # mode. The NoFDB harness only uses explicit commitlog-sync for
            # ack-durable batch mode, so periodic mode does not rewrite the
            # batch-window key.

    output = configure(lines, replacements, str(data_root / "data"))
    rendered = "".join(output)
    forbidden = ["100.0.0.8", "10.0.0.23"]
    for value in forbidden:
        if value in rendered:
            print(f"generated cassandra.yaml still contains forbidden legacy address: {value}", file=sys.stderr)
            return 4

    output_path.write_text(rendered, encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())

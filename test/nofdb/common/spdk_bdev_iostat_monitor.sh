#!/usr/bin/env bash

set -euo pipefail

if [[ $# -lt 6 ]]; then
  echo "Usage: $0 <output-dir> <max-seconds> <interval-seconds> <spdk-root> <rpc-sock> <bdev-name> [label]" >&2
  exit 2
fi

output_dir="$1"
max_seconds="$2"
interval_seconds="$3"
spdk_root="$4"
rpc_sock="$5"
bdev_name="$6"
label="${7:-bdev}"

mkdir -p "$output_dir/samples"
events_csv="$output_dir/iostat_events.csv"
meta_file="$output_dir/monitor.meta"
log_file="$output_dir/monitor_internal.log"

printf 'phase,timestamp_epoch,json_file,rc\n' > "$events_csv"
{
  printf 'label=%s\n' "$label"
  printf 'spdk_root=%s\n' "$spdk_root"
  printf 'rpc_sock=%s\n' "$rpc_sock"
  printf 'bdev_name=%s\n' "$bdev_name"
  printf 'max_seconds=%s\n' "$max_seconds"
  printf 'interval_seconds=%s\n' "$interval_seconds"
  printf 'host=%s\n' "$(hostname -f 2>/dev/null || hostname)"
} > "$meta_file"

rpc_py="$spdk_root/scripts/rpc.py"
if [[ ! -x "$rpc_py" ]]; then
  echo "missing SPDK rpc.py: $rpc_py" >&2
  exit 3
fi

finished=0

capture_iostat() {
  local phase="$1"
  local file="$2"
  local ts rc
  ts="$(date +%s)"
  set +e
  sudo "$rpc_py" -s "$rpc_sock" bdev_get_iostat -b "$bdev_name" > "$file" 2>> "$log_file"
  rc=$?
  set -e
  printf '%s,%s,%s,%s\n' "$phase" "$ts" "$(basename "$file")" "$rc" >> "$events_csv"
  return "$rc"
}

finish() {
  if [[ "$finished" == "1" ]]; then
    return
  fi
  finished=1
  capture_iostat after "$output_dir/iostat_after.json" >/dev/null 2>&1 || true
  printf 'end_epoch=%s\n' "$(date +%s)" >> "$meta_file"
}

trap finish EXIT INT TERM

printf 'start_epoch=%s\n' "$(date +%s)" >> "$meta_file"
capture_iostat before "$output_dir/iostat_before.json" >/dev/null 2>&1 || true

start_ts="$(date +%s)"
end_ts="$((start_ts + max_seconds))"
sample_idx=0

while [[ "$(date +%s)" -lt "$end_ts" ]]; do
  now="$(date +%s)"
  sample_file="$output_dir/samples/sample_${sample_idx}_${now}.json"
  capture_iostat "sample_${sample_idx}" "$sample_file" >/dev/null 2>&1 || true
  sample_idx="$((sample_idx + 1))"
  sleep "$interval_seconds"
done

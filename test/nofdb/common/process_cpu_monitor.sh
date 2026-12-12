#!/usr/bin/env bash

set -euo pipefail

if [[ $# -lt 3 ]]; then
  echo "Usage: $0 <output.csv> <max_seconds> <pid> [interval_seconds]" >&2
  exit 2
fi

output_csv="$1"
max_seconds="$2"
pid="$3"
interval_seconds="${4:-1}"

mkdir -p "$(dirname "$output_csv")"
printf 'timestamp_epoch,pid,cpu_percent,rss_kb,vsz_kb,comm\n' > "$output_csv"

start_ts="$(date +%s)"
end_ts="$((start_ts + max_seconds))"

while [[ "$(date +%s)" -lt "$end_ts" ]]; do
  now="$(date +%s)"
  if ! ps -p "$pid" >/dev/null 2>&1; then
    break
  fi
  proc_stat="$(ps -p "$pid" -o stat= 2>/dev/null | awk 'NF {print $1; exit}')"
  if [[ -z "$proc_stat" || "$proc_stat" == Z* ]]; then
    break
  fi

  sample="$(ps -p "$pid" -o %cpu=,rss=,vsz=,comm= 2>/dev/null || true)"
  if [[ -n "$sample" ]]; then
    read -r cpu_percent rss_kb vsz_kb comm <<< "$sample"
    printf '%s,%s,%s,%s,%s,%s\n' "$now" "$pid" "${cpu_percent:-0}" "${rss_kb:-0}" "${vsz_kb:-0}" "${comm:-unknown}" >> "$output_csv"
  else
    printf '%s,%s,0,0,0,unknown\n' "$now" "$pid" >> "$output_csv"
  fi

  sleep "$interval_seconds"
done

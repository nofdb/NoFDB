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
printf 'timestamp_epoch,pid,tid,cpu_percent,stat,comm\n' > "$output_csv"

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

  ps -T -p "$pid" -o pid=,tid=,pcpu=,stat=,comm= 2>/dev/null |
    awk -v ts="$now" '
      NF >= 5 {
        comm = $5
        for (i = 6; i <= NF; ++i) {
          comm = comm " " $i
        }
        printf "%s,%s,%s,%s,%s,%s\n", ts, $1, $2, $3, $4, comm
      }
    ' >> "$output_csv"

  sleep "$interval_seconds"
done

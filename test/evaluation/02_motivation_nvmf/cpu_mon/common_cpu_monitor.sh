#!/usr/bin/env bash

set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "usage: $0 <output-csv> <duration-seconds>" >&2
  exit 1
fi

OUTPUT="$1"
DURATION="$2"
MODE="${NOFDB_CPU_MONITOR_MODE:-thread}"
PATTERN="${NOFDB_CPU_MONITOR_PATTERN:?missing NOFDB_CPU_MONITOR_PATTERN}"
LABEL="${NOFDB_CPU_MONITOR_LABEL:-target}"
REQUIRE_MATCH="${NOFDB_CPU_MONITOR_REQUIRE_MATCH:-0}"

mkdir -p "$(dirname "$OUTPUT")"
META="${OUTPUT%.csv}.meta"

echo "timestamp,total_cpu_usage_percent" > "$OUTPUT"
{
  printf 'label=%s\n' "$LABEL"
  printf 'mode=%s\n' "$MODE"
  printf 'pattern=%s\n' "$PATTERN"
  printf 'duration=%s\n' "$DURATION"
  printf 'started_at=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')"
  printf 'hz=%s\n' "$(getconf CLK_TCK)"
} > "$META"

HZ="$(getconf CLK_TCK)"
STATE_DIR="$(mktemp -d /tmp/nofdb_cpu_monitor.XXXXXX)"
trap 'rm -rf "$STATE_DIR"' EXIT
SEEN_MATCH=0

list_entities() {
  case "$MODE" in
    process)
      pgrep -f "$PATTERN" 2>/dev/null || true
      ;;
    thread)
      ps -eLo tid=,comm= | awk -v pat="$PATTERN" '$2 ~ pat {print $1}'
      ;;
    *)
      echo "unsupported CPU monitor mode: $MODE" >&2
      exit 2
      ;;
  esac
}

entity_cpu_time() {
  local id="$1"
  local total=0
  case "$MODE" in
    process)
      local tid_path tid utime stime
      for tid_path in /proc/"$id"/task/*; do
        [[ -e "$tid_path" ]] || continue
        tid="${tid_path##*/}"
        read -r utime stime < <(awk '{print $14, $15}' /proc/"$id"/task/"$tid"/stat 2>/dev/null || true)
        if [[ -n "${utime:-}" && -n "${stime:-}" ]]; then
          total=$((total + utime + stime))
        fi
      done
      ;;
    thread)
      total="$(awk '{print $14+$15}' /proc/"$id"/stat 2>/dev/null || true)"
      ;;
  esac
  printf '%s\n' "${total:-0}"
}

describe_entities() {
  local id
  case "$MODE" in
    process)
      for id in "$@"; do
        ps -p "$id" -o pid=,comm=,args= 2>/dev/null || true
      done
      ;;
    thread)
      if [[ "$#" -gt 0 ]]; then
        ps -eLo tid=,comm= | awk -v ids=" $* " 'index(ids, " " $1 " ") {print}'
      fi
      ;;
  esac
}

for ((i = 0; i < DURATION; i++)); do
  NOW="$(date '+%Y-%m-%d %H:%M:%S')"
  IDS=()
  while IFS= read -r id; do
    [[ -n "$id" ]] && IDS+=("$id")
  done < <(list_entities)
  MATCH_COUNT="${#IDS[@]}"
  if [[ "$MATCH_COUNT" -gt 0 ]]; then
    SEEN_MATCH=1
  fi

  if [[ "$i" -lt 3 || "$i" -eq $((DURATION - 1)) ]]; then
    {
      printf '\n[sample %s] timestamp=%s matched=%s\n' "$i" "$NOW" "$MATCH_COUNT"
      if [[ "$MATCH_COUNT" -gt 0 ]]; then
        describe_entities "${IDS[@]}"
      fi
    } >> "$META"
  fi

  TOTAL_CPU=0
  if [[ "$MATCH_COUNT" -gt 0 ]]; then
    for id in "${IDS[@]}"; do
      key="${MODE}:${id}"
      state_file="$STATE_DIR/${key//[^a-zA-Z0-9_.-]/_}"
      CUR="$(entity_cpu_time "$id")"
      if [[ -f "$state_file" && -n "$CUR" ]]; then
        PREV="$(cat "$state_file")"
        DELTA=$((CUR - PREV))
        if [[ "$DELTA" -lt 0 ]]; then
          DELTA=0
        fi
        TOTAL_CPU="$(awk -v total="$TOTAL_CPU" -v delta="$DELTA" -v hz="$HZ" 'BEGIN { printf "%.6f", total + (delta / hz) * 100 }')"
      fi
      printf '%s\n' "$CUR" > "$state_file"
    done
  fi

  printf '%s,%.2f\n' "$NOW" "$TOTAL_CPU" >> "$OUTPUT"
  sleep 1
done

printf '\nfinished_at=%s\nseen_match=%s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$SEEN_MATCH" >> "$META"
cat "$META"

if [[ "$REQUIRE_MATCH" == "1" && "$SEEN_MATCH" == "0" ]]; then
  echo "required CPU monitor target was never matched: $PATTERN" >&2
  exit 3
fi

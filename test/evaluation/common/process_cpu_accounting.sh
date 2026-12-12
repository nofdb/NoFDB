#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage:
  process_cpu_accounting.sh snapshot <pid> <output.tsv> [system] [stage] [round] [phase] [host] [server_index] [process_label] [process_class] [component]
  process_cpu_accounting.sh diff <start.tsv> <end.tsv> <output.tsv>
  process_cpu_accounting.sh snapshot-manifest <manifest.tsv> <output.tsv> <point>

Environment:
  NOFDB_CPU_ACCOUNTING_PROC_ROOT  Override /proc, mainly for tests.
  NOFDB_CPU_ACCOUNTING_CLK_TCK    Override getconf CLK_TCK.
EOF
  exit 2
}

now_epoch_ns() {
  local value
  value="$(date +%s%N 2>/dev/null || true)"
  if [[ "$value" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$value"
  else
    printf '%s000000000\n' "$(date +%s)"
  fi
}

clk_tck() {
  if [[ -n "${NOFDB_CPU_ACCOUNTING_CLK_TCK:-}" ]]; then
    printf '%s\n' "$NOFDB_CPU_ACCOUNTING_CLK_TCK"
  else
    getconf CLK_TCK
  fi
}

sanitize_tsv_field() {
  local value="${1:-}"
  value="${value//$'\t'/ }"
  value="${value//$'\n'/ }"
  printf '%s\n' "$value"
}

parse_task_stat() {
  local stat_file="$1"
  local line rest before comm
  line="$(< "$stat_file")" || return 1
  rest="${line##*) }"
  before="${line%)*}"
  comm="${before#*(}"
  read -r -a fields <<< "$rest"
  [[ "${#fields[@]}" -ge 13 ]] || return 1
  [[ "${fields[11]}" =~ ^[0-9]+$ && "${fields[12]}" =~ ^[0-9]+$ ]] || return 1
  printf '%s\t%s\t%s\n' "$comm" "${fields[11]}" "${fields[12]}"
}

write_snapshot() {
  local pid="$1"
  local output="$2"
  local system="${3:-unknown}"
  local stage="${4:-unknown}"
  local round="${5:-unknown}"
  local phase="${6:-unknown}"
  local host="${7:-unknown}"
  local server_index="${8:-unknown}"
  local process_label="${9:-unknown}"
  local process_class="${10:-application}"
  local component="${11:-kv_engine}"

  local proc_root="${NOFDB_CPU_ACCOUNTING_PROC_ROOT:-/proc}"
  local stat_file="$proc_root/$pid/stat"
  local task_dir="$proc_root/$pid/task"
  local timestamp clock status error
  local comm="" utime=0 stime=0 total=0 thread_count=0
  timestamp="$(now_epoch_ns)"
  clock="$(clk_tck)"
  status="ok"
  error=""

  if [[ ! -r "$stat_file" ]]; then
    status="pid_missing"
    error="missing readable process stat: $stat_file"
  else
    local parsed
    if ! parsed="$(parse_task_stat "$stat_file")"; then
      status="bad_process_stat"
      error="failed to parse process stat: $stat_file"
    else
      IFS=$'\t' read -r comm utime stime <<< "$parsed"
      if [[ -d "$task_dir" ]]; then
        shopt -s nullglob
        local task_stat
        for task_stat in "$task_dir"/*/stat; do
          [[ -r "$task_stat" ]] || continue
          thread_count=$((thread_count + 1))
        done
        shopt -u nullglob
      fi
      if [[ "$thread_count" -eq 0 ]]; then
        thread_count=1
      fi
    fi
  fi

  total=$((utime + stime))
  mkdir -p "$(dirname "$output")"
  {
    printf 'timestamp_epoch_ns\tclk_tck\tsystem\tstage\tround\tphase\thost\tserver_index\tprocess_label\tprocess_class\tcomponent\tpid\tcomm\tutime_jiffies\tstime_jiffies\ttotal_jiffies\tthread_count\tstatus\terror\n'
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$timestamp" \
      "$clock" \
      "$(sanitize_tsv_field "$system")" \
      "$(sanitize_tsv_field "$stage")" \
      "$(sanitize_tsv_field "$round")" \
      "$(sanitize_tsv_field "$phase")" \
      "$(sanitize_tsv_field "$host")" \
      "$(sanitize_tsv_field "$server_index")" \
      "$(sanitize_tsv_field "$process_label")" \
      "$(sanitize_tsv_field "$process_class")" \
      "$(sanitize_tsv_field "$component")" \
      "$(sanitize_tsv_field "$pid")" \
      "$(sanitize_tsv_field "$comm")" \
      "$utime" \
      "$stime" \
      "$total" \
      "$thread_count" \
      "$status" \
      "$(sanitize_tsv_field "$error")"
  } > "$output"

  [[ "$status" == ok ]]
}

write_diff() {
  local start_file="$1"
  local end_file="$2"
  local output="$3"

  mkdir -p "$(dirname "$output")"
  awk -F '\t' '
    function read_header(indexes) {
      delete indexes
      for (i = 1; i <= NF; i++) {
        indexes[$i] = i
      }
    }
    function field(line, indexes, name,    row) {
      split(line, row, FS)
      return row[indexes[name]]
    }
    function opt_field(line, indexes, name, default_value,    row) {
      if (!(name in indexes)) {
        return default_value
      }
      split(line, row, FS)
      return row[indexes[name]]
    }
    function key_for(line, indexes,    row) {
      split(line, row, FS)
      return row[indexes["system"]] SUBSEP row[indexes["stage"]] SUBSEP \
             row[indexes["round"]] SUBSEP row[indexes["phase"]] SUBSEP \
             row[indexes["host"]] SUBSEP row[indexes["server_index"]] SUBSEP \
             row[indexes["process_label"]] SUBSEP row[indexes["pid"]]
    }
    NR == FNR {
      if (FNR == 1) {
        read_header(start_i)
        next
      }
      if (NF > 0) {
        key = key_for($0, start_i)
        start_rows[key] = $0
        keys[key] = 1
      }
      next
    }
    FNR == 1 {
      read_header(end_i)
      next
    }
    NF > 0 {
      key = key_for($0, end_i)
      end_rows[key] = $0
      keys[key] = 1
    }
    END {
      print "system\tstage\tround\tphase\thost\tserver_index\tprocess_label\tprocess_class\tcomponent\tpid\tcomm_start\tcomm_end\tstart_timestamp_epoch_ns\tend_timestamp_epoch_ns\tclk_tck\tstart_utime_jiffies\tend_utime_jiffies\tstart_stime_jiffies\tend_stime_jiffies\tstart_total_jiffies\tend_total_jiffies\tuser_cpu_core_seconds\tsystem_cpu_core_seconds\tcpu_core_seconds\tthread_count_start\tthread_count_end\tstatus\terror"
      bad = 0
      for (key in keys) {
        start_line = start_rows[key]
        end_line = end_rows[key]
        status = "ok"
        error = ""
        if (start_line == "") {
          status = "start_missing"
          error = "missing start snapshot"
          start_line = end_line
        } else if (end_line == "") {
          status = "end_missing"
          error = "missing end snapshot"
          end_line = start_line
        }

        start_status = field(start_line, start_i, "status")
        end_status = field(end_line, end_i, "status")
        if (status == "ok" && start_status != "ok") {
          status = start_status
          error = field(start_line, start_i, "error")
        } else if (status == "ok" && end_status != "ok") {
          status = end_status
          error = field(end_line, end_i, "error")
        }

        pid = field(start_line, start_i, "pid")
        end_pid = field(end_line, end_i, "pid")
        comm_start = field(start_line, start_i, "comm")
        comm_end = field(end_line, end_i, "comm")
        clk = field(start_line, start_i, "clk_tck") + 0
        end_clk = field(end_line, end_i, "clk_tck") + 0
        if (status == "ok" && pid != end_pid) {
          status = "pid_changed"
          error = "PID changed between snapshots"
        }
        if (status == "ok" && comm_start != comm_end) {
          status = "comm_changed"
          error = "comm changed between snapshots"
        }
        if (status == "ok" && clk != end_clk) {
          status = "clk_tck_changed"
          error = "CLK_TCK changed between snapshots"
        }

        start_u = field(start_line, start_i, "utime_jiffies") + 0
        end_u = field(end_line, end_i, "utime_jiffies") + 0
        start_s = field(start_line, start_i, "stime_jiffies") + 0
        end_s = field(end_line, end_i, "stime_jiffies") + 0
        start_t = field(start_line, start_i, "total_jiffies") + 0
        end_t = field(end_line, end_i, "total_jiffies") + 0

        du = end_u - start_u
        ds = end_s - start_s
        dt = end_t - start_t
        if (status == "ok" && (du < 0 || ds < 0 || dt < 0)) {
          status = "negative_delta"
          error = "negative jiffy delta"
        }
        if (status == "ok" && dt != du + ds) {
          status = "total_delta_mismatch"
          error = "total delta does not equal user plus system delta"
        }

        if (clk <= 0) {
          clk = 1
          if (status == "ok") {
            status = "bad_clk_tck"
            error = "invalid CLK_TCK"
          }
        }

        user_sec = du / clk
        system_sec = ds / clk
        total_sec = (du + ds) / clk
        if (status != "ok") {
          bad = 1
        }

        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.9f\t%.9f\t%.9f\t%s\t%s\t%s\t%s\n", \
          field(start_line, start_i, "system"), \
          field(start_line, start_i, "stage"), \
          field(start_line, start_i, "round"), \
          field(start_line, start_i, "phase"), \
          field(start_line, start_i, "host"), \
          field(start_line, start_i, "server_index"), \
          field(start_line, start_i, "process_label"), \
          opt_field(start_line, start_i, "process_class", "application"), \
          opt_field(start_line, start_i, "component", "kv_engine"), \
          pid, comm_start, comm_end, \
          field(start_line, start_i, "timestamp_epoch_ns"), \
          field(end_line, end_i, "timestamp_epoch_ns"), \
          field(start_line, start_i, "clk_tck"), \
          start_u, end_u, start_s, end_s, start_t, end_t, \
          user_sec, system_sec, total_sec, \
          field(start_line, start_i, "thread_count"), \
          field(end_line, end_i, "thread_count"), \
          status, error
      }
      exit bad
    }
  ' "$start_file" "$end_file" > "$output"
}

write_snapshot_manifest() {
  local manifest="$1"
  local output="$2"
  local point="$3"
  local tmp_dir
  tmp_dir="$(mktemp -d)"
  mkdir -p "$(dirname "$output")"
  : > "$output"
  local wrote_header=0
  local line system stage round phase host server_index process_label process_class component pid
  while IFS=$'\t' read -r system stage round phase host server_index process_label process_class component pid; do
    [[ -n "${system:-}" ]] || continue
    [[ "$system" == system || "$system" == \#* ]] && continue
    [[ -n "${pid:-}" ]] || continue
    local tmp_file="$tmp_dir/${process_label}_${pid}_${point}.tsv"
    write_snapshot "$pid" "$tmp_file" "$system" "$stage" "$round" "$phase" "$host" "$server_index" "$process_label" "$process_class" "$component" || true
    if [[ "$wrote_header" -eq 0 ]]; then
      cat "$tmp_file" > "$output"
      wrote_header=1
    else
      tail -n +2 "$tmp_file" >> "$output"
    fi
  done < "$manifest"
  rm -rf "$tmp_dir"
  [[ "$wrote_header" -eq 1 ]]
}

[[ $# -ge 1 ]] || usage
cmd="$1"
shift
case "$cmd" in
  snapshot)
    [[ $# -ge 2 ]] || usage
    write_snapshot "$@"
    ;;
  diff)
    [[ $# -eq 3 ]] || usage
    write_diff "$@"
    ;;
  snapshot-manifest)
    [[ $# -eq 3 ]] || usage
    write_snapshot_manifest "$@"
    ;;
  *)
    usage
    ;;
esac

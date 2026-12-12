#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage:
  node_cpu_accounting.sh snapshot <output.tsv> [system] [stage] [round] [phase] [host] [server_index] [node_role] [point]
  node_cpu_accounting.sh diff <start.tsv> <end.tsv> <output.tsv>

Environment:
  NOFDB_NODE_CPU_ACCOUNTING_PROC_ROOT  Override /proc, mainly for tests.
  NOFDB_NODE_CPU_ACCOUNTING_CLK_TCK    Override getconf CLK_TCK.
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
  if [[ -n "${NOFDB_NODE_CPU_ACCOUNTING_CLK_TCK:-}" ]]; then
    printf '%s\n' "$NOFDB_NODE_CPU_ACCOUNTING_CLK_TCK"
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

write_snapshot() {
  local output="$1"
  local system="${2:-unknown}"
  local stage="${3:-unknown}"
  local round="${4:-unknown}"
  local phase="${5:-unknown}"
  local host="${6:-unknown}"
  local server_index="${7:-unknown}"
  local node_role="${8:-server}"
  local point="${9:-unknown}"

  local proc_root="${NOFDB_NODE_CPU_ACCOUNTING_PROC_ROOT:-/proc}"
  local stat_file="$proc_root/stat"
  local timestamp clock status error
  local cpu_label user nice system_j idle iowait irq softirq steal guest guest_nice
  timestamp="$(now_epoch_ns)"
  clock="$(clk_tck)"
  status="ok"
  error=""
  user=0
  nice=0
  system_j=0
  idle=0
  iowait=0
  irq=0
  softirq=0
  steal=0
  guest=0
  guest_nice=0

  if [[ ! -r "$stat_file" ]]; then
    status="missing_proc_stat"
    error="missing readable proc stat: $stat_file"
  else
    read -r cpu_label user nice system_j idle iowait irq softirq steal guest guest_nice < "$stat_file" || {
      status="bad_proc_stat"
      error="failed to read cpu line from: $stat_file"
    }
    if [[ "$status" == ok && "$cpu_label" != cpu ]]; then
      status="bad_proc_stat"
      error="first /proc/stat line does not start with cpu"
    fi
  fi

  user="${user:-0}"
  nice="${nice:-0}"
  system_j="${system_j:-0}"
  idle="${idle:-0}"
  iowait="${iowait:-0}"
  irq="${irq:-0}"
  softirq="${softirq:-0}"
  steal="${steal:-0}"
  guest="${guest:-0}"
  guest_nice="${guest_nice:-0}"

  local user_all system_all idle_all non_idle total
  user_all=$((user + nice))
  system_all=$((system_j + irq + softirq))
  idle_all=$((idle + iowait))
  non_idle=$((user_all + system_all + steal))
  total=$((idle_all + non_idle))

  mkdir -p "$(dirname "$output")"
  {
    printf 'timestamp_epoch_ns\tclk_tck\tsystem\tstage\tround\tphase\thost\tserver_index\tnode_role\tpoint\tuser_jiffies\tnice_jiffies\tsystem_jiffies\tidle_jiffies\tiowait_jiffies\tirq_jiffies\tsoftirq_jiffies\tsteal_jiffies\tguest_jiffies\tguest_nice_jiffies\tuser_all_jiffies\tsystem_all_jiffies\tidle_all_jiffies\tnon_idle_jiffies\ttotal_jiffies\tstatus\terror\n'
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
      "$timestamp" \
      "$clock" \
      "$(sanitize_tsv_field "$system")" \
      "$(sanitize_tsv_field "$stage")" \
      "$(sanitize_tsv_field "$round")" \
      "$(sanitize_tsv_field "$phase")" \
      "$(sanitize_tsv_field "$host")" \
      "$(sanitize_tsv_field "$server_index")" \
      "$(sanitize_tsv_field "$node_role")" \
      "$(sanitize_tsv_field "$point")" \
      "$user" \
      "$nice" \
      "$system_j" \
      "$idle" \
      "$iowait" \
      "$irq" \
      "$softirq" \
      "$steal" \
      "$guest" \
      "$guest_nice" \
      "$user_all" \
      "$system_all" \
      "$idle_all" \
      "$non_idle" \
      "$total" \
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
    function delta(name,    value) {
      value = (field(end_line, end_i, name) + 0) - (field(start_line, start_i, name) + 0)
      if (value < 0) {
        negative = 1
      }
      return value
    }
    NR == FNR {
      if (FNR == 1) {
        read_header(start_i)
        next
      }
      if (NF > 0 && start_line == "") {
        start_line = $0
      }
      next
    }
    FNR == 1 {
      read_header(end_i)
      next
    }
    NF > 0 && end_line == "" {
      end_line = $0
    }
    END {
      print "system\tstage\tround\tphase\thost\tserver_index\tnode_role\tstart_timestamp_epoch_ns\tend_timestamp_epoch_ns\tclk_tck\tuser_cpu_core_seconds\tsystem_cpu_core_seconds\tsteal_cpu_core_seconds\tnon_idle_cpu_core_seconds\tidle_cpu_core_seconds\tiowait_cpu_core_seconds\ttotal_window_core_seconds\tstatus\terror"
      status = "ok"
      error = ""
      if (start_line == "") {
        status = "start_missing"
        error = "missing start node CPU snapshot"
        start_line = end_line
      }
      if (end_line == "") {
        status = "end_missing"
        error = "missing end node CPU snapshot"
        end_line = start_line
      }
      if (status == "ok" && field(start_line, start_i, "status") != "ok") {
        status = field(start_line, start_i, "status")
        error = field(start_line, start_i, "error")
      }
      if (status == "ok" && field(end_line, end_i, "status") != "ok") {
        status = field(end_line, end_i, "status")
        error = field(end_line, end_i, "error")
      }
      clk = field(start_line, start_i, "clk_tck") + 0
      end_clk = field(end_line, end_i, "clk_tck") + 0
      if (status == "ok" && clk != end_clk) {
        status = "clk_tck_changed"
        error = "CLK_TCK changed between node CPU snapshots"
      }
      if (clk <= 0) {
        clk = 1
        if (status == "ok") {
          status = "bad_clk_tck"
          error = "invalid CLK_TCK"
        }
      }
      negative = 0
      du = delta("user_all_jiffies")
      ds = delta("system_all_jiffies")
      dst = delta("steal_jiffies")
      dni = delta("non_idle_jiffies")
      didle = delta("idle_jiffies")
      diowait = delta("iowait_jiffies")
      dtotal = delta("total_jiffies")
      if (status == "ok" && negative) {
        status = "negative_delta"
        error = "negative node CPU jiffy delta"
      }
      if (status == "ok" && dni != du + ds + dst) {
        status = "non_idle_delta_mismatch"
        error = "non-idle delta does not equal user plus system plus steal"
      }
      printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%.9f\t%.9f\t%.9f\t%.9f\t%.9f\t%.9f\t%.9f\t%s\t%s\n", \
        field(start_line, start_i, "system"), \
        field(start_line, start_i, "stage"), \
        field(start_line, start_i, "round"), \
        field(start_line, start_i, "phase"), \
        field(start_line, start_i, "host"), \
        field(start_line, start_i, "server_index"), \
        field(start_line, start_i, "node_role"), \
        field(start_line, start_i, "timestamp_epoch_ns"), \
        field(end_line, end_i, "timestamp_epoch_ns"), \
        field(start_line, start_i, "clk_tck"), \
        du / clk, ds / clk, dst / clk, dni / clk, didle / clk, diowait / clk, dtotal / clk, \
        status, error
      exit(status == "ok" ? 0 : 1)
    }
  ' "$start_file" "$end_file" > "$output"
}

[[ $# -ge 1 ]] || usage
cmd="$1"
shift
case "$cmd" in
  snapshot)
    [[ $# -ge 1 ]] || usage
    write_snapshot "$@"
    ;;
  diff)
    [[ $# -eq 3 ]] || usage
    write_diff "$@"
    ;;
  *)
    usage
    ;;
esac

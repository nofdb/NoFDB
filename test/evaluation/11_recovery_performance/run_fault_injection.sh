#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

config_path="$SCRIPT_DIR/config.fault_injection_nofdb_rdma.cloudlab"
run_id="$(date -u +%Y%m%d_%H%M%S)_eval11_fault_injection"
case_filter="rdma"
skip_pull=0
skip_build=0
skip_prepare_nof=0

usage() {
  cat <<USAGE
usage: $0 [--config PATH] [--run-id ID] [--case rdma] [--skip-pull] [--skip-build] [--skip-prepare-nof]

Runs Eval11 NoFDB fault-injection throughput variation on CloudLab.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      config_path="$2"
      shift 2
      ;;
    --run-id)
      run_id="$2"
      shift 2
      ;;
    --case)
      case_filter="$2"
      shift 2
      ;;
    --skip-pull)
      skip_pull=1
      shift
      ;;
    --skip-build)
      skip_build=1
      shift
      ;;
    --skip-prepare-nof)
      skip_prepare_nof=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [[ "$case_filter" != "rdma" ]]; then
  echo "Eval11 fault injection currently supports --case rdma only" >&2
  exit 2
fi

runner_args=(
  --config "$config_path"
  --run-id "$run_id"
  --experiment-id "11_recovery_performance"
  --case "$case_filter"
)
[[ "$skip_pull" -eq 0 ]] || runner_args+=(--skip-pull)
[[ "$skip_build" -eq 0 ]] || runner_args+=(--skip-build)
[[ "$skip_prepare_nof" -eq 0 ]] || runner_args+=(--skip-prepare-nof)

"$REPO_ROOT/test/evaluation/04_overall_performance/stages/nofdb_full_rpc/run_ycsb_tcp_rdma_load.sh" \
  "${runner_args[@]}"

raw_dir="$REPO_ROOT/data/evaluation/11_recovery_performance/raw/$run_id"
normalized_dir="$REPO_ROOT/data/evaluation/11_recovery_performance/normalized/$run_id"
table_dir="$REPO_ROOT/plot/evaluation/11_recovery_performance/tables/$run_id"
figure_dir="$REPO_ROOT/plot/evaluation/11_recovery_performance/figures/$run_id"

python3 "$SCRIPT_DIR/tools/normalize_fault_injection.py" \
  --raw-dir "$raw_dir" \
  --normalized-dir "$normalized_dir" \
  --table-dir "$table_dir" \
  --fault-after-seconds 30

python3 "$REPO_ROOT/plot/evaluation/11_recovery_performance/scripts/plot_fault_injection_throughput.py" \
  --timeseries "$normalized_dir/fault_injection_timeseries.tsv" \
  --events "$normalized_dir/fault_injection_events.tsv" \
  --output "$figure_dir/fault_injection_throughput.pdf"

mkdir -p \
  "$REPO_ROOT/plot/evaluation/11_recovery_performance/paper_current" \
  "$REPO_ROOT/data/evaluation/11_recovery_performance/paper_current"
cp "$figure_dir/fault_injection_throughput.pdf" \
  "$REPO_ROOT/plot/evaluation/11_recovery_performance/paper_current/fault_injection_throughput.pdf"
cp "$normalized_dir/fault_injection_timeseries.tsv" \
  "$REPO_ROOT/data/evaluation/11_recovery_performance/paper_current/fault_injection_timeseries.tsv"
cp "$normalized_dir/fault_injection_events.tsv" \
  "$REPO_ROOT/data/evaluation/11_recovery_performance/paper_current/fault_injection_events.tsv"
cp "$table_dir/fault_injection_summary.tsv" \
  "$REPO_ROOT/data/evaluation/11_recovery_performance/paper_current/fault_injection_summary.tsv"

printf '[eval11-fault] completed run_id=%s\n' "$run_id"
printf '[eval11-fault] figure=%s\n' "$figure_dir/fault_injection_throughput.pdf"

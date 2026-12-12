#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/../../.." && pwd)"
run_id="$(date -u +%Y%m%d_%H%M%S)_eval04_rf3_t1_1m_five_methods"
baseline_config="$script_dir/config.rf3_t1_1m_five_methods.cloudlab"
nofdb_config="$script_dir/config.nofdb_full_rpc_rf3_t1_1m.cloudlab"

usage() {
  cat <<USAGE
usage: $0 [--run-id ID] [--baseline-config PATH] [--nofdb-config PATH]

Runs Experiment 04 RF=3/thread=1/1M for Cassandra, DEPART, RubbleDB,
NoFDB TCP, and NoFDB RDMA. The script performs a residual-process check before
the baseline block, between the baseline and NoFDB blocks, and after NoFDB.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --run-id)
      run_id="$2"
      shift 2
      ;;
    --baseline-config)
      baseline_config="$2"
      shift 2
      ;;
    --nofdb-config)
      nofdb_config="$2"
      shift 2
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

source "$baseline_config"

export NOFDB_EVAL_REPO_ROOT="$repo_root"
export NOFDB_EVAL_EXPERIMENT_ID="04_overall_performance"
export NOFDB_EVAL_RUN_ID="$run_id"
export NOFDB_EVAL_TEST_DIR="$script_dir"
export NOFDB_EVAL_DATA_DIR="$repo_root/data/evaluation/04_overall_performance"
export NOFDB_EVAL_PLOT_DIR="$repo_root/plot/evaluation/04_overall_performance"
export NOFDB_EVAL_RAW_DIR="$NOFDB_EVAL_DATA_DIR/raw/$run_id"
export NOFDB_EVAL_NORMALIZED_DIR="$NOFDB_EVAL_DATA_DIR/normalized/$run_id"
export NOFDB_EVAL_METRICS_DIR="$NOFDB_EVAL_DATA_DIR/metrics/$run_id"
export NOFDB_EVAL_FIGURE_DIR="$NOFDB_EVAL_PLOT_DIR/figures/$run_id"
export NOFDB_EVAL_TABLE_DIR="$NOFDB_EVAL_PLOT_DIR/tables/$run_id"

mkdir -p "$NOFDB_EVAL_RAW_DIR" "$NOFDB_EVAL_TABLE_DIR"

source "$repo_root/test/evaluation/common/cloudlab_common.sh"
cloudlab_require_core_config

all_hosts=()
if declare -p NOFDB_EVAL_NODES >/dev/null 2>&1; then
  all_hosts=("${NOFDB_EVAL_NODES[@]}")
else
  all_hosts=("$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}")
fi

clean_remote_state() {
  local label="$1"
  local host

  echo "[eval04-clean] $label"
  for host in "${all_hosts[@]}"; do
    echo "[eval04-clean] host=$host terminate residual experiment processes"
    cloudlab_ssh_root_bash "$host" '
set +e
protected=" $$ $PPID "
parent="$(ps -o ppid= -p "$PPID" 2>/dev/null | tr -d " " || true)"
if [[ -n "$parent" ]]; then
  protected+=" $parent "
fi

kill_by_pattern() {
  local signal="$1"
  local pattern="$2"
  local line pid
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    pid="${line%% *}"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    case "$protected" in
      *" $pid "*) continue ;;
    esac
    kill "-$signal" "$pid" >/dev/null 2>&1 || true
  done < <(pgrep -af "$pattern" 2>/dev/null || true)
}

kill_by_name() {
  local signal="$1"
  local name="$2"
  local pid
  while IFS= read -r pid; do
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    case "$protected" in
      *" $pid "*) continue ;;
    esac
    kill "-$signal" "$pid" >/dev/null 2>&1 || true
  done < <(pgrep -x "$name" 2>/dev/null || true)
}

for pattern in \
  "org.apache.cassandra.service.CassandraDaemon" \
  "site.ycsb" \
  "bin/ycsb.sh" \
  "bash eval.sh" \
  "rocksdb_server_brpc" \
  "nofdb_full_serv" \
  "nvmf_tgt" \
  "spdk.*nvmf"; do
  kill_by_pattern TERM "$pattern"
done
for name in db_node nofdb_full_serv ycsb dstat iostat perf top nethogs; do
  kill_by_name TERM "$name"
done
sleep 2
for pattern in \
  "org.apache.cassandra.service.CassandraDaemon" \
  "site.ycsb" \
  "bin/ycsb.sh" \
  "bash eval.sh" \
  "rocksdb_server_brpc" \
  "nofdb_full_serv" \
  "nvmf_tgt" \
  "spdk.*nvmf"; do
  kill_by_pattern KILL "$pattern"
done
for name in db_node nofdb_full_serv ycsb; do
  kill_by_name KILL "$name"
done
true
'
  done

  for host in "${all_hosts[@]}"; do
    echo "[eval04-clean] host=$host verify residual experiment processes"
    cloudlab_ssh_root_bash "$host" '
set -euo pipefail
residual="$(pgrep -af "Cassandra[D]aemon|[s]ite.ycsb|[b]in/ycsb.sh|[b]ash eval.sh|[d]b_node|[r]ocksdb_server_brpc|[n]ofdb_full_serv|[n]vmf_tgt|[s]pdk.*nvmf" || true)"
if [[ -n "$residual" ]]; then
  echo "$residual" >&2
  exit 20
fi
'
  done
}

echo "[eval04] run_id=$run_id"
echo "[eval04] nodes:"
for host in "${all_hosts[@]}"; do
  echo "  - $host"
done

clean_remote_state "before baselines"

set -o pipefail
"$script_dir/run.sh" \
  --config "$baseline_config" \
  --run-id "$run_id" \
  2>&1 | tee "$NOFDB_EVAL_RAW_DIR/driver.baselines.log"

clean_remote_state "between baselines and NoFDB"

"$script_dir/stages/nofdb_full_rpc/run_ycsb_tcp_rdma_load.sh" \
  --config "$nofdb_config" \
  --run-id "$run_id" \
  --case both \
  2>&1 | tee "$NOFDB_EVAL_RAW_DIR/driver.nofdb_full_rpc.log"

clean_remote_state "after NoFDB"

echo "[eval04] completed run_id=$run_id"

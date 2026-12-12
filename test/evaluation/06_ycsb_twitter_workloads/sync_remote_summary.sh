#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage:
  sync_remote_summary.sh --table-dir DIR --prefix tcp|rdma \
    --source-run-id RUN_ID --nofdb-run-id RAW_ID [--baselines-run-id RAW_ID]

Summarize Experiment 06 raw outputs on the CloudLab controller and copy only the
generated summary TSV back to the local plot table directory.  This avoids
rsyncing thousands of small raw files for routine plotting.

Environment:
  NOFDB_EVAL_REMOTE       default: root@clnode382.clemson.cloudlab.us
  NOFDB_EVAL_REMOTE_REPO  default: /users/cooliang/setups/NoFDB
EOF
}

remote="${NOFDB_EVAL_REMOTE:-root@clnode382.clemson.cloudlab.us}"
remote_repo="${NOFDB_EVAL_REMOTE_REPO:-/users/cooliang/setups/NoFDB}"
table_dir=""
prefix=""
source_run_id=""
nofdb_run_id=""
baselines_run_id=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --table-dir)
      table_dir="${2:-}"; shift 2 ;;
    --prefix)
      prefix="${2:-}"; shift 2 ;;
    --source-run-id)
      source_run_id="${2:-}"; shift 2 ;;
    --nofdb-run-id)
      nofdb_run_id="${2:-}"; shift 2 ;;
    --baselines-run-id)
      baselines_run_id="${2:-}"; shift 2 ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2 ;;
  esac
done

[[ -n "$table_dir" && -n "$prefix" && -n "$source_run_id" && -n "$nofdb_run_id" ]] || {
  usage >&2
  exit 2
}
[[ "$prefix" == "tcp" || "$prefix" == "rdma" ]] || {
  echo "--prefix must be tcp or rdma" >&2
  exit 2
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/../../.." && pwd)"
summary_tool="$repo_root/plot/evaluation/06_ycsb_twitter_workloads/tools/summarize_eval06_ycsb.py"
[[ -f "$summary_tool" ]] || {
  echo "missing summary tool: $summary_tool" >&2
  exit 2
}

remote_tmp="/tmp/nofdb_eval06_summarize_eval06_ycsb.py"
remote_tables="$remote_repo/plot/evaluation/06_ycsb_twitter_workloads/tables/$table_dir"
remote_out="$remote_tables/${prefix}_ycsb_summary.tsv"
local_tables="$repo_root/plot/evaluation/06_ycsb_twitter_workloads/tables/$table_dir"
local_out="$local_tables/${prefix}_ycsb_summary.tsv"

remote_cmd="mkdir -p '$remote_tables' && python3 '$remote_tmp' \
  --nofdb-root '$remote_repo/data/evaluation/06_ycsb_twitter_workloads/raw/$nofdb_run_id' \
  --source-run-id '$source_run_id' \
  --out '$remote_out'"
if [[ -n "$baselines_run_id" ]]; then
  remote_cmd+=" --baselines-root '$remote_repo/data/evaluation/06_ycsb_twitter_workloads/raw/$baselines_run_id'"
fi

scp -q -o BatchMode=yes -o StrictHostKeyChecking=no "$summary_tool" "$remote:$remote_tmp"
ssh -o BatchMode=yes -o StrictHostKeyChecking=no "$remote" "$remote_cmd"

mkdir -p "$local_tables"
rsync -az -e 'ssh -o BatchMode=yes -o StrictHostKeyChecking=no' \
  "$remote:$remote_out" "$local_out"
echo "summary=$local_out"

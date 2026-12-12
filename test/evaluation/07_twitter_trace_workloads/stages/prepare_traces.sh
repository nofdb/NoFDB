#!/usr/bin/env bash

source "$NOFDB_EVAL_TEST_DIR/stages/twitter_trace_common.sh"

if [[ "${NOFDB_EVAL_TWITTER_PREPARE_TRACES:-1}" == "0" ]]; then
  cloudlab_log "skip Evaluation 07 trace prepare; NOFDB_EVAL_TWITTER_PREPARE_TRACES=0"
  return 0
fi

cloudlab_require_core_config
cloudlab_prepare_stage "twitter_trace_prepare"

remote_stage="$(cloudlab_remote_stage_dir twitter_trace_prepare)"
remote_prepare="$remote_stage/prepare_twitter_traces.sh"
trace_root="$(eval07_trace_root)"
runner_trace_root="$(eval07_runner_trace_root)"
manifest="$remote_stage/twitter_trace_download_manifest.tsv"
traces_csv="$(eval07_traces_csv)"
limit="$(eval07_operation_limit)"

cloudlab_scp_to "$NOFDB_EVAL_CLIENT" "$NOFDB_EVAL_TEST_DIR/prepare_twitter_traces.sh" "$remote_prepare"
cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
chmod +x $(cloudlab_q "$remote_prepare")
trace_root=$(cloudlab_q "$trace_root")
mkdir -p \"\$trace_root\"
lock_file=\"\$trace_root/.prepare.lock\"
prepare_cmd=(
  env
  NOFDB_EVAL_DATA_ROOT=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_DATA_ROOT "/users/${NOFDB_EVAL_USER}/data/nofdb_eval")")
  NOFDB_EVAL_TWITTER_TRACE_ROOT=$(cloudlab_q "$trace_root")
  NOFDB_EVAL_TWITTER_TRACE_MANIFEST=$(cloudlab_q "$manifest")
  NOFDB_EVAL_TWITTER_TRACES_CSV=$(cloudlab_q "$traces_csv")
  NOFDB_EVAL_TWITTER_PREPARE_COUNT_LINES=$(cloudlab_q "${NOFDB_EVAL_TWITTER_PREPARE_COUNT_LINES:-0}")
  NOFDB_EVAL_TWITTER_PREPARE_SHA256=$(cloudlab_q "${NOFDB_EVAL_TWITTER_PREPARE_SHA256:-0}")
  bash $(cloudlab_q "$remote_prepare")
)
if command -v flock >/dev/null 2>&1; then
  flock \"\$lock_file\" \"\${prepare_cmd[@]}\"
else
  lock_dir=\"\${lock_file}.d\"
  while ! mkdir \"\$lock_dir\" 2>/dev/null; do sleep 5; done
  trap 'rmdir \"\$lock_dir\" >/dev/null 2>&1 || true' EXIT
  \"\${prepare_cmd[@]}\"
fi
"

if eval07_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_TWITTER_USE_PREFIX_FILES 1)"; then
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
trace_root=$(cloudlab_q "$trace_root")
runner_trace_root=$(cloudlab_q "$runner_trace_root")
traces_csv=$(cloudlab_q "$traces_csv")
limit=$(cloudlab_q "$limit")
mkdir -p \"\$runner_trace_root\"
lock_file=\"\$trace_root/.prepare.lock\"
if command -v flock >/dev/null 2>&1; then
  exec 9>\"\$lock_file\"
  flock 9
fi
IFS=',' read -r -a traces <<< \"\$traces_csv\"
for trace in \"\${traces[@]}\"; do
  [[ -n \"\$trace\" ]] || continue
  src=\"\$trace_root/\$trace\"
  dst=\"\$runner_trace_root/\$trace\"
  [[ -f \"\$src\" ]] || { echo \"missing prepared Twitter trace: \$src\" >&2; exit 80; }
  if [[ ! -s \"\$dst\" ]] || [[ \"\$src\" -nt \"\$dst\" ]]; then
    awk -v limit=\"\$limit\" 'NR <= limit { print } NR >= limit { exit }' \"\$src\" > \"\$dst.tmp\"
    mv \"\$dst.tmp\" \"\$dst\"
  fi
  lines=\"\$(wc -l < \"\$dst\" | tr -d ' ')\"
  if [[ \"\$lines\" -lt \"\$limit\" ]]; then
    echo \"Twitter trace prefix too short: trace=\$trace lines=\$lines limit=\$limit\" >&2
    exit 81
  fi
  printf 'prefix trace=%s limit=%s path=%s lines=%s\\n' \"\$trace\" \"\$limit\" \"\$dst\" \"\$lines\"
done > $(cloudlab_q "$remote_stage/twitter_trace_prefix_files.log")
"
fi

cloudlab_collect_stage_outputs "twitter_trace_prepare"

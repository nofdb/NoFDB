#!/usr/bin/env bash

source "$NOFDB_EVAL_TEST_DIR/stages/twitter_trace_common.sh"

if [[ "${NOFDB_EVAL_TWITTER_PREFLIGHT_TRACES:-1}" == "0" ]]; then
  cloudlab_log "skip Evaluation 07 trace preflight; NOFDB_EVAL_TWITTER_PREFLIGHT_TRACES=0"
  return 0
fi

cloudlab_require_core_config
cloudlab_prepare_stage "twitter_trace_preflight"

remote_stage="$(cloudlab_remote_stage_dir twitter_trace_preflight)"
remote_preflight="$remote_stage/preflight_twitter_traces.py"
trace_root="$(eval07_runner_trace_root)"
manifest="$remote_stage/twitter_trace_preflight_$(eval07_mode).tsv"
limit="$(eval07_operation_limit)"
mode="$(eval07_mode)"

trace_args=()
while IFS= read -r trace; do
  [[ -n "$trace" ]] || continue
  trace_args+=(--trace "$trace")
done < <(eval07_traces)

cloudlab_scp_to "$NOFDB_EVAL_CLIENT" "$NOFDB_EVAL_TEST_DIR/preflight_twitter_traces.py" "$remote_preflight"
cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
chmod +x $(cloudlab_q "$remote_preflight")
python3 $(cloudlab_q "$remote_preflight") \
  --trace-root $(cloudlab_q "$trace_root") \
  --output $(cloudlab_q "$manifest") \
  --gate $(cloudlab_q "$mode") \
  --limit $(cloudlab_q "$limit") \
  $(printf '%q ' "${trace_args[@]}")
"

cloudlab_collect_stage_outputs "twitter_trace_preflight"

#!/usr/bin/env bash

if ! declare -p NOFDB_EVAL_BASELINE_COMMANDS >/dev/null 2>&1; then
  cloudlab_log "skip optional latency_breakdown_baselines command adapter; NOFDB_EVAL_BASELINE_COMMANDS is unset"
elif [[ "$(declare -p NOFDB_EVAL_BASELINE_COMMANDS)" == declare\ -a* || "$(declare -p NOFDB_EVAL_BASELINE_COMMANDS)" == declare\ -ax* ]]; then
  if [[ "${#NOFDB_EVAL_BASELINE_COMMANDS[@]}" -eq 0 ]]; then
    cloudlab_log "skip optional latency_breakdown_baselines command adapter; NOFDB_EVAL_BASELINE_COMMANDS is empty"
  else
    cloudlab_run_configured_commands "latency_breakdown_baselines" "NOFDB_EVAL_BASELINE_COMMANDS"
  fi
elif [[ -z "${NOFDB_EVAL_BASELINE_COMMANDS:-}" ]]; then
  cloudlab_log "skip optional latency_breakdown_baselines command adapter; NOFDB_EVAL_BASELINE_COMMANDS is empty"
else
  cloudlab_run_configured_commands "latency_breakdown_baselines" "NOFDB_EVAL_BASELINE_COMMANDS"
fi

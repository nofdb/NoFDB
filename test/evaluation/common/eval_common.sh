#!/usr/bin/env bash

set -euo pipefail

eval_usage() {
  cat <<'USAGE'
Usage: ./run.sh [--config <path>] [--run-id <id>] [--dry-run] [--list-stages]

Options:
  --config <path>   Source local CloudLab config. Defaults to ./config.example.
  --run-id <id>     Run id such as 20260608_r01. Generated if omitted.
  --dry-run         Print resolved paths and stages without executing.
  --list-stages     Print stage scripts and exit.
USAGE
}

eval_repo_root() {
  local dir="$1"
  while [[ "$dir" != "/" ]]; do
    if [[ -d "$dir/.git" && -d "$dir/test/evaluation" ]]; then
      printf '%s\n' "$dir"
      return 0
    fi
    dir="$(dirname "$dir")"
  done
  return 1
}

eval_default_run_id() {
  printf '%s_r01\n' "$(date +%Y%m%d)"
}

eval_main() {
  local experiment_id="$1"
  shift
  local stages=("${NOFDB_EVAL_STAGES[@]}")

  local script_dir
  script_dir="$(cd "$(dirname "${BASH_SOURCE[1]}")" && pwd)"
  local repo_root
  repo_root="$(eval_repo_root "$script_dir")"
  local config_path="$script_dir/config.example"
  local run_id=""
  local dry_run=0
  local list_stages=0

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
      --dry-run)
        dry_run=1
        shift
        ;;
      --list-stages)
        list_stages=1
        shift
        ;;
      -h|--help)
        eval_usage
        return 0
        ;;
      *)
        echo "Unknown argument: $1" >&2
        eval_usage >&2
        return 2
        ;;
    esac
  done

  if [[ -z "$run_id" ]]; then
    run_id="$(eval_default_run_id)"
  fi

  if [[ ! -f "$config_path" ]]; then
    echo "Config not found: $config_path" >&2
    return 2
  fi
  config_path="$(cd "$(dirname "$config_path")" && pwd)/$(basename "$config_path")"
  # shellcheck disable=SC1090
  source "$config_path"
  stages=("${NOFDB_EVAL_STAGES[@]}")

  export NOFDB_EVAL_REPO_ROOT="$repo_root"
  export NOFDB_EVAL_EXPERIMENT_ID="$experiment_id"
  export NOFDB_EVAL_RUN_ID="$run_id"
  export NOFDB_EVAL_CONFIG_PATH="$config_path"
  export NOFDB_EVAL_TEST_DIR="$repo_root/test/evaluation/$experiment_id"
  export NOFDB_EVAL_DATA_DIR="$repo_root/data/evaluation/$experiment_id"
  export NOFDB_EVAL_PLOT_DIR="$repo_root/plot/evaluation/$experiment_id"
  export NOFDB_EVAL_RAW_DIR="$NOFDB_EVAL_DATA_DIR/raw/$run_id"
  export NOFDB_EVAL_NORMALIZED_DIR="$NOFDB_EVAL_DATA_DIR/normalized/$run_id"
  export NOFDB_EVAL_METRICS_DIR="$NOFDB_EVAL_DATA_DIR/metrics/$run_id"
  export NOFDB_EVAL_FIGURE_DIR="$NOFDB_EVAL_PLOT_DIR/figures/$run_id"
  export NOFDB_EVAL_TABLE_DIR="$NOFDB_EVAL_PLOT_DIR/tables/$run_id"

  if [[ "$list_stages" -eq 1 ]]; then
    printf '%s\n' "${stages[@]}"
    return 0
  fi

  echo "Experiment: $experiment_id"
  echo "Run ID: $run_id"
  echo "Config: $config_path"
  echo "Data dir: $NOFDB_EVAL_DATA_DIR"
  echo "Plot dir: $NOFDB_EVAL_PLOT_DIR"
  echo "Stages:"
  printf '  - %s\n' "${stages[@]}"

  if [[ "$dry_run" -eq 1 ]]; then
    return 0
  fi

  if [[ "${NOFDB_EVAL_SKIP_GLOBAL_POLICY_CHECK:-0}" != "1" ]]; then
    local global_policy_check="$repo_root/setup/evaluation/check_global_policy.sh"
    if [[ -x "$global_policy_check" ]]; then
      "$global_policy_check"
    fi
  fi

  mkdir -p "$NOFDB_EVAL_RAW_DIR" "$NOFDB_EVAL_NORMALIZED_DIR" "$NOFDB_EVAL_METRICS_DIR" \
           "$NOFDB_EVAL_FIGURE_DIR" "$NOFDB_EVAL_TABLE_DIR"

  # shellcheck disable=SC1091
  source "$repo_root/test/evaluation/common/cloudlab_common.sh"
  cloudlab_update_remote_git_checkouts
  export NOFDB_EVAL_REMOTE_GIT_UPDATED=1

  for stage in "${stages[@]}"; do
    local stage_path="$script_dir/$stage"
    if [[ ! -f "$stage_path" ]]; then
      echo "Stage not found: $stage_path" >&2
      return 4
    fi
    echo "Running stage: $stage"
    # Keep config arrays and CloudLab helpers in the same shell.
    # shellcheck disable=SC1090
    source "$stage_path"
  done
}

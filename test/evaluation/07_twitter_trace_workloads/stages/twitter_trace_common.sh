#!/usr/bin/env bash

eval07_set_array_from_config() {
  local target_name="$1"
  local var_name="$2"
  shift 2
  if declare -p "$var_name" >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$target_name" "$var_name"
  else
    eval "$target_name=(\"\$@\")"
  fi
}

eval07_bool_enabled() {
  case "${1:-}" in
    1|true|TRUE|True|yes|YES|Yes|on|ON|On) return 0 ;;
    *) return 1 ;;
  esac
}

eval07_safe_label() {
  local value="$1"
  value="$(basename "$value")"
  value="${value%.zst}"
  value="${value%.sort.sample100}"
  value="${value%.sample100}"
  value="${value//[^A-Za-z0-9_.-]/_}"
  printf '%s\n' "$value"
}

eval07_trace_root() {
  local default_data_root default_root
  default_data_root="$(cloudlab_scalar NOFDB_EVAL_DATA_ROOT "/users/${NOFDB_EVAL_USER:-cooliang}/data/nofdb_eval")"
  default_root="${default_data_root%/}/07_twitter_trace_workloads/inputs/twitter_traces/sample100"
  cloudlab_scalar NOFDB_EVAL_TWITTER_TRACE_ROOT "$default_root"
}

eval07_runner_trace_root() {
  local root limit
  root="$(eval07_trace_root)"
  if eval07_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_TWITTER_USE_PREFIX_FILES 1)"; then
    limit="$(eval07_operation_limit)"
    printf '%s/prefix_%s\n' "$root" "$limit"
  else
    printf '%s\n' "$root"
  fi
}

eval07_trace_file() {
  local trace="$1"
  if [[ "$trace" == /* ]]; then
    printf '%s\n' "$trace"
  else
    printf '%s/%s\n' "$(eval07_runner_trace_root)" "$trace"
  fi
}

eval07_traces() {
  local -a traces=()
  if declare -p NOFDB_EVAL_TWITTER_TRACES >/dev/null 2>&1; then
    cloudlab_set_array_from_config traces NOFDB_EVAL_TWITTER_TRACES
  else
    case "$(eval07_mode)" in
      smoke)
        eval07_set_array_from_config traces NOFDB_EVAL_TWITTER_SMOKE_TRACES \
          cluster12.sort.sample100
        ;;
      formal)
        eval07_set_array_from_config traces NOFDB_EVAL_TWITTER_FORMAL_TRACES \
          cluster12.sort.sample100 \
          cluster15.sort.sample100 \
          cluster19.sort.sample100 \
          cluster27.sort.sample100 \
          cluster31.sort.sample100
        ;;
      *)
        cloudlab_fail "unknown Evaluation 07 mode: $(eval07_mode)"
        ;;
    esac
  fi
  printf '%s\n' "${traces[@]}"
}

eval07_traces_csv() {
  local sep="" trace
  while IFS= read -r trace; do
    [[ -n "$trace" ]] || continue
    printf '%s%s' "$sep" "$trace"
    sep=","
  done < <(eval07_traces)
  printf '\n'
}

eval07_mode() {
  cloudlab_scalar NOFDB_EVAL_TWITTER_MODE smoke
}

eval07_operation_limit() {
  local mode
  mode="$(eval07_mode)"
  case "$mode" in
    smoke)
      cloudlab_scalar NOFDB_EVAL_TWITTER_OPERATION_LIMIT "$(cloudlab_scalar NOFDB_EVAL_TWITTER_SMOKE_OPERATION_LIMIT 10000)"
      ;;
    formal)
      cloudlab_scalar NOFDB_EVAL_TWITTER_OPERATION_LIMIT "$(cloudlab_scalar NOFDB_EVAL_TWITTER_FORMAL_OPERATION_LIMIT 1000000)"
      ;;
    *)
      cloudlab_fail "unknown Evaluation 07 mode: $mode"
      ;;
  esac
}

eval07_patch_java_ycsb_twitter() {
  local stage="$1"
  local host="$2"
  local ycsb_root="$3"
  [[ -n "$ycsb_root" ]] || cloudlab_fail "missing Java YCSB_Twitter root"

  local remote_stage patch_log
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  patch_log="$remote_stage/patch_ycsb_twitter_${host//[^A-Za-z0-9_.-]/_}.log"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
ycsb_root=$(cloudlab_q "$ycsb_root")
patch_log=$(cloudlab_q "$patch_log")
mkdir -p \"\$(dirname \"\$patch_log\")\"
python3 - <<'PY' > \"\$patch_log\" 2>&1
from pathlib import Path

root = Path(r'''$ycsb_root''')
client = root / 'core/src/main/java/site/ycsb/ClientThread.java'
core = root / 'core/src/main/java/site/ycsb/workloads/CoreWorkload.java'
if not client.exists():
    raise SystemExit(f'missing {client}')
if not core.exists():
    raise SystemExit(f'missing {core}')

text = core.read_text()
old = 'return (twittertracefile != TWITTER_TRACE_DEFAULT);'
new = 'return twittertracefile != null && !TWITTER_TRACE_DEFAULT.equals(twittertracefile);'
if old in text:
    text = text.replace(old, new)
core.write_text(text)

text = client.read_text()
write_condition = '''!dotransactions ||
        operation.equals(\"set\") ||
        operation.equals(\"add\") ||
        operation.equals(\"replace\") ||
        operation.equals(\"cas\") ||
        operation.equals(\"append\") ||
        operation.equals(\"prepend\") ||
        operation.equals(\"delete\") ||
        operation.equals(\"incr\") ||
        operation.equals(\"decr\")'''
text = text.replace(
    'if (operation.equals(\"set\") || !dotransactions) {',
    f'if ({write_condition}) {{',
)
text = text.replace(
    'if (!dotransactions || operation.equals(\"set\") || operation.equals(\"add\") || operation.equals(\"replace\") || operation.equals(\"cas\") || operation.equals(\"append\") || operation.equals(\"prepend\") || operation.equals(\"delete\") || operation.equals(\"incr\") || operation.equals(\"decr\")) {',
    f'if ({write_condition}) {{',
)
text = text.replace(
    '} else if (operation.equals(\"get\")) {',
    '} else if (operation.equals(\"get\") || operation.equals(\"gets\")) {',
)
for op in (
    'set', 'add', 'replace', 'cas', 'append', 'prepend', 'delete', 'incr',
    'decr',
):
    text = text.replace(f'operation.equals({op})',
                        f'operation.equals(\"{op}\")')
text = text.replace(
    'System.out.println(\"Unsupported \" + operation + \"!\");',
    'throw new IllegalArgumentException(\"Unsupported Twitter trace operation: \" + operation);',
)
client.write_text(text)
print(f'patched {core}')
print(f'patched {client}')
PY
"
}

eval07_prepare_java_ycsb_twitter_source() {
  local stage="$1"
  local host="$2"
  local ycsb_root="$3"
  local local_root
  local_root="$(cloudlab_scalar NOFDB_EVAL_TWITTER_JAVA_YCSB_LOCAL_ROOT "${HOME}/workspace/YCSB_Twitter")"

  if cloudlab_ssh_bash "$host" "
set -euo pipefail
ycsb_root=$(cloudlab_q "$ycsb_root")
[[ -f \"\$ycsb_root/core/src/main/java/site/ycsb/ClientThread.java\" ]] &&
[[ -f \"\$ycsb_root/core/src/main/java/site/ycsb/workloads/CoreWorkload.java\" ]]
" >/dev/null 2>&1; then
    cloudlab_log "reuse Java Twitter YCSB source on $host: $ycsb_root"
    return 0
  fi

  cloudlab_log "prepare Java Twitter YCSB source on $host: $ycsb_root"
  cloudlab_ssh_bash "$host" "rm -rf $(cloudlab_q "$ycsb_root"); mkdir -p $(cloudlab_q "$(dirname "$ycsb_root")")"

  if [[ -d "$local_root" &&
        -f "$local_root/core/src/main/java/site/ycsb/ClientThread.java" &&
        -f "$local_root/core/src/main/java/site/ycsb/workloads/CoreWorkload.java" ]]; then
    local local_parent local_base remote_parent remote_base
    local_parent="$(dirname "$local_root")"
    local_base="$(basename "$local_root")"
    remote_parent="$(dirname "$ycsb_root")"
    remote_base="$(basename "$ycsb_root")"
    cloudlab_tar_path_to_remote "$host" "$local_parent" "$local_base" "$remote_parent" \
      --exclude="$local_base/.git" \
      --exclude="$local_base/**/target" \
      --exclude="$local_base/.nofdb-prebuilt"
    if [[ "$local_base" != "$remote_base" ]]; then
      cloudlab_ssh_bash "$host" "
set -euo pipefail
remote_parent=$(cloudlab_q "$remote_parent")
local_base=$(cloudlab_q "$local_base")
remote_base=$(cloudlab_q "$remote_base")
rm -rf \"\$remote_parent/\$remote_base\"
mv \"\$remote_parent/\$local_base\" \"\$remote_parent/\$remote_base\"
"
    fi
  else
    cloudlab_ssh_bash "$host" "
set -euo pipefail
parent=$(cloudlab_q "$(dirname "$ycsb_root")")
base=$(cloudlab_q "$(basename "$ycsb_root")")
cd \"\$parent\"
git clone https://github.com/CS0522/YCSB_Twitter.git \"\$base\"
"
  fi

  cloudlab_ssh_bash "$host" "
set -euo pipefail
ycsb_root=$(cloudlab_q "$ycsb_root")
[[ -f \"\$ycsb_root/core/src/main/java/site/ycsb/ClientThread.java\" ]] ||
  { echo \"missing Java Twitter YCSB ClientThread.java after source prepare\" >&2; exit 72; }
[[ -f \"\$ycsb_root/core/src/main/java/site/ycsb/workloads/CoreWorkload.java\" ]] ||
  { echo \"missing Java Twitter YCSB CoreWorkload.java after source prepare\" >&2; exit 73; }
git -C \"\$ycsb_root\" rev-parse --short HEAD 2>/dev/null || true
"
}

eval07_prepare_java_ycsb_twitter() {
  local stage="$1"
  local baseline="$2"
  local ycsb_root
  ycsb_root="$(cloudlab_scalar NOFDB_EVAL_TWITTER_JAVA_YCSB_ROOT "${NOFDB_EVAL_HOME:-/users/cooliang/setups}/YCSB_Twitter")"
  export NOFDB_EVAL_BASELINE_JAVA_YCSB_ROOT="$ycsb_root"
  export NOFDB_EVAL_BASELINE_YCSB_PREBUILD_DIR="${ycsb_root%/}/.nofdb-prebuilt/cassandra-cql-twitter"
  export NOFDB_EVAL_BASELINE_BUILD_YCSB="${NOFDB_EVAL_BASELINE_BUILD_YCSB:-0}"
  export NOFDB_EVAL_BASELINE_YCSB_PREBUILD="${NOFDB_EVAL_BASELINE_YCSB_PREBUILD:-1}"
  export NOFDB_EVAL_BASELINE_YCSB_FORCE_PREBUILD="${NOFDB_EVAL_BASELINE_YCSB_FORCE_PREBUILD:-1}"
  eval07_prepare_java_ycsb_twitter_source "$stage" "$NOFDB_EVAL_CLIENT" "$ycsb_root"
  eval07_patch_java_ycsb_twitter "$stage" "$NOFDB_EVAL_CLIENT" "$ycsb_root"
  cloudlab_log "$baseline Java Twitter YCSB root=$ycsb_root"
}

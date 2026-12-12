#!/usr/bin/env bash

set -euo pipefail

# NoFDB verification CloudLab helpers.
# This file is intentionally owned under test/nofdb/common so NoFDB smoke does
# not depend on evaluation experiment runner internals.

cloudlab_log() {
  printf '[nofdb-cloudlab] %s\n' "$*"
}

cloudlab_fail() {
  printf '[nofdb-cloudlab] ERROR: %s\n' "$*" >&2
  exit 2
}

cloudlab_is_placeholder() {
  local value="${1:-}"
  [[ -z "$value" || "$value" == TODO* || "$value" == *TODO* ]]
}

cloudlab_require_var() {
  local name="$1"
  local value
  eval "value=\"\${${name}:-}\""
  if cloudlab_is_placeholder "$value"; then
    cloudlab_fail "missing CloudLab config: $name"
  fi
}

cloudlab_require_array() {
  local name="$1"
  if ! declare -p "$name" >/dev/null 2>&1; then
    cloudlab_fail "missing CloudLab config array: $name"
  fi
  local count
  eval "count=\"\${#${name}[@]}\""
  if [[ "$count" -eq 0 ]]; then
    cloudlab_fail "empty CloudLab config array: $name"
  fi
}

cloudlab_require_core_config() {
  cloudlab_require_var NOFDB_EVAL_USER
  cloudlab_require_var NOFDB_EVAL_CLIENT
  cloudlab_require_var NOFDB_EVAL_HOME
  cloudlab_require_var NOFDB_EVAL_OUTPUT_ROOT
  cloudlab_require_var NOFDB_EVAL_DATA_ROOT
  cloudlab_require_array NOFDB_EVAL_SERVERS
  cloudlab_require_configured_server_ips
}

cloudlab_set_array_from_config() {
  local dest="$1"
  local src="$2"
  shift 2
  if declare -p "$src" >/dev/null 2>&1; then
    eval "$dest=(\"\${${src}[@]}\")"
  else
    eval "$dest=(\"\$@\")"
  fi
}

cloudlab_scalar() {
  local name="$1"
  local default_value="$2"
  local value
  eval "value=\"\${${name}:-$default_value}\""
  printf '%s\n' "$value"
}

cloudlab_bool_enabled() {
  local value="${1:-0}"
  case "$value" in
    1|true|TRUE|yes|YES|on|ON)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

cloudlab_allowed_test_ip_summary() {
  if declare -p NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES >/dev/null 2>&1; then
    local count
    eval "count=\"\${#NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES[@]}\""
    if [[ "$count" -gt 0 ]]; then
      local i=0
      local prefix
      local summary=""
      while [[ "$i" -lt "$count" ]]; do
        eval "prefix=\"\${NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES[$i]}\""
        if [[ -n "$summary" ]]; then
          summary+=", "
        fi
        summary+="$prefix"
        i=$((i + 1))
      done
      printf '%s\n' "$summary"
      return 0
    fi
  fi
  printf 'NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES is unset\n'
}

cloudlab_test_ip_is_allowed() {
  local ip="$1"
  if declare -p NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES >/dev/null 2>&1; then
    local count
    eval "count=\"\${#NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES[@]}\""
    if [[ "$count" -gt 0 ]]; then
      local i=0
      local prefix
      while [[ "$i" -lt "$count" ]]; do
        eval "prefix=\"\${NOFDB_EVAL_ALLOWED_TEST_IP_PREFIXES[$i]}\""
        if [[ "$ip" == "$prefix"* ]]; then
          return 0
        fi
        i=$((i + 1))
      done
      return 1
    fi
  fi
  return 1
}

cloudlab_require_internal_test_ip() {
  local ip="$1"
  local label="${2:-test IP}"
  if cloudlab_is_placeholder "$ip"; then
    cloudlab_fail "$label is not configured: $ip"
  fi
  if ! cloudlab_test_ip_is_allowed "$ip"; then
    local allowed
    allowed="$(cloudlab_allowed_test_ip_summary)"
    cloudlab_fail "$label must use the CloudLab experiment network from setup/manifest.xml; got '$ip', allowed prefix: $allowed"
  fi
}

cloudlab_require_configured_server_ips() {
  if declare -p NOFDB_EVAL_SERVER_IPS >/dev/null 2>&1; then
    local count
    eval "count=\"\${#NOFDB_EVAL_SERVER_IPS[@]}\""
    local i=0
    local ip
    while [[ "$i" -lt "$count" ]]; do
      eval "ip=\"\${NOFDB_EVAL_SERVER_IPS[$i]}\""
      cloudlab_require_internal_test_ip "$ip" "NOFDB_EVAL_SERVER_IPS[$i]"
      i=$((i + 1))
    done
  fi
}

cloudlab_q() {
  printf '%q' "$1"
}

cloudlab_remote_repo() {
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_REMOTE_REPO "${NOFDB_EVAL_HOME}/NoFDB")"
}

cloudlab_remote_rpc_build_dir() {
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_REMOTE_RPC_BUILD_DIR "$(cloudlab_remote_repo)/build/src/rpc/brpc")"
}

cloudlab_remote_ycsb_root() {
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_REMOTE_YCSB_ROOT "$(cloudlab_remote_repo)/deps/ycsb-nofdb")"
}

cloudlab_remote_ycsb_build_dir() {
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_REMOTE_YCSB_BUILD_DIR "$(cloudlab_remote_ycsb_root)/build")"
}

cloudlab_ycsb_binary() {
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_YCSB_BINARY "$(cloudlab_remote_ycsb_build_dir)/ycsb")"
}

cloudlab_nofdb_binary() {
  local binary_name="$1"
  if [[ "$binary_name" == */* ]]; then
    printf '%s\n' "$binary_name"
  else
    printf '%s/%s\n' "$(cloudlab_remote_rpc_build_dir)" "$binary_name"
  fi
}

cloudlab_workload_spec_name() {
  local workload="$1"
  case "$workload" in
    load)
      printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_LOAD_WORKLOAD_SPEC workloada)"
      ;;
    random_read)
      printf 'workloadc_uniform\n'
      ;;
    random_write)
      printf 'workloadg_uniform\n'
      ;;
    hotspot_read)
      printf 'workloadc_zipfian\n'
      ;;
    hotspot_write)
      printf 'workloadg_zipfian\n'
      ;;
    *)
      printf '%s\n' "$workload"
      ;;
  esac
}

cloudlab_ycsb_workload_file() {
  local workload="$1"
  local spec_name
  spec_name="$(cloudlab_workload_spec_name "$workload")"
  printf '%s/workloads/%s.spec\n' "$(cloudlab_remote_ycsb_root)" "$spec_name"
}

cloudlab_remote_stage_dir() {
  local stage="$1"
  printf '%s/%s/%s/%s\n' "$NOFDB_EVAL_OUTPUT_ROOT" "$NOFDB_EVAL_EXPERIMENT_ID" "$NOFDB_EVAL_RUN_ID" "$stage"
}

cloudlab_ssh_opts_array() {
  local connect_timeout
  connect_timeout="$(cloudlab_scalar NOFDB_EVAL_SSH_CONNECT_TIMEOUT_SECONDS 10)"
  local server_alive_interval
  server_alive_interval="$(cloudlab_scalar NOFDB_EVAL_SSH_SERVER_ALIVE_INTERVAL_SECONDS 30)"
  local server_alive_count
  server_alive_count="$(cloudlab_scalar NOFDB_EVAL_SSH_SERVER_ALIVE_COUNT_MAX 6)"
  CLOUDLAB_SSH_OPTS_ARR=(
    -o BatchMode=yes
    -o ConnectTimeout="$connect_timeout"
    -o ServerAliveInterval="$server_alive_interval"
    -o ServerAliveCountMax="$server_alive_count"
    -o UserKnownHostsFile=/dev/null
    -o StrictHostKeyChecking=no
    -o LogLevel=ERROR
  )
  if [[ -n "${NOFDB_EVAL_SSH_OPTS:-}" ]]; then
    # shellcheck disable=SC2206
    CLOUDLAB_SSH_OPTS_ARR=(${NOFDB_EVAL_SSH_OPTS})
  fi
  if [[ -n "${NOFDB_EVAL_SSH_CONFIG_FILE:-}" ]]; then
    CLOUDLAB_SSH_OPTS_ARR=(-F "$NOFDB_EVAL_SSH_CONFIG_FILE" "${CLOUDLAB_SSH_OPTS_ARR[@]}")
  fi
}

cloudlab_ssh_user_target() {
  local user="$1"
  local host="$2"
  local control_host="$host"
  if declare -p NOFDB_EVAL_NODES >/dev/null 2>&1 &&
     declare -p NOFDB_EVAL_NODE_PUBLIC_IPS >/dev/null 2>&1; then
    local count i node public_ip
    eval "count=\"\${#NOFDB_EVAL_NODES[@]}\""
    for ((i = 0; i < count; i++)); do
      eval "node=\"\${NOFDB_EVAL_NODES[$i]}\""
      if [[ "$node" == "$host" ]]; then
        eval "public_ip=\"\${NOFDB_EVAL_NODE_PUBLIC_IPS[$i]:-}\""
        if [[ -n "$public_ip" ]]; then
          control_host="$public_ip"
        fi
        break
      fi
    done
  fi
  printf '%s@%s\n' "$user" "$control_host"
}

cloudlab_ssh_target() {
  local host="$1"
  cloudlab_ssh_user_target "$NOFDB_EVAL_USER" "$host"
}

cloudlab_transport_should_retry() {
  local status="$1"
  local stderr_file="$2"

  [[ "$status" -eq 255 ]] || return 1
  if grep -Eqi \
    'Permission denied|Host key verification failed|REMOTE HOST IDENTIFICATION HAS CHANGED|Authentication failed|Too many authentication failures' \
    "$stderr_file"; then
    return 1
  fi
  grep -Eqi \
    'Connection timed out during banner exchange|Connection timed out|Operation timed out|connect to host .* port .* timed out|banner exchange|kex_exchange_identification|ssh_exchange_identification|Could not resolve hostname|nodename nor servname provided|Name or service not known|Temporary failure in name resolution|Connection closed' \
    "$stderr_file" && return 0
  return 0
}

cloudlab_transport_run_with_retry() {
  local max_attempts delay attempt stdout_file stderr_file status
  max_attempts="$(cloudlab_scalar NOFDB_EVAL_SSH_RETRY_ATTEMPTS 3)"
  delay="$(cloudlab_scalar NOFDB_EVAL_SSH_RETRY_DELAY_SECONDS 2)"
  [[ "$max_attempts" =~ ^[0-9]+$ ]] || max_attempts=3
  [[ "$delay" =~ ^[0-9]+$ ]] || delay=2
  [[ "$max_attempts" -ge 1 ]] || max_attempts=1

  attempt=1
  while true; do
    stdout_file="$(mktemp)"
    stderr_file="$(mktemp)"
    set +e
    "$@" >"$stdout_file" 2>"$stderr_file"
    status=$?
    set -e
    if [[ "$status" -eq 0 ]]; then
      cat "$stdout_file"
      cat "$stderr_file" >&2
      rm -f "$stdout_file" "$stderr_file"
      return 0
    fi

    if [[ "$attempt" -lt "$max_attempts" ]] && cloudlab_transport_should_retry "$status" "$stderr_file"; then
      printf '[nofdb-cloudlab] retrying SSH transport failure: attempt %s/%s\n' "$attempt" "$max_attempts" >&2
      cat "$stderr_file" >&2
      rm -f "$stdout_file" "$stderr_file"
      sleep "$delay"
      attempt=$((attempt + 1))
      continue
    fi

    cat "$stdout_file"
    cat "$stderr_file" >&2
    rm -f "$stdout_file" "$stderr_file"
    return "$status"
  done
}

cloudlab_ssh_as_bash() {
  local user="$1"
  local host="$2"
  shift 2
  local command="$*"
  cloudlab_ssh_opts_array
  cloudlab_transport_run_with_retry \
    ssh -n "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_user_target "$user" "$host")" "bash -lc $(printf '%q' "$command")"
}

cloudlab_ssh_bash() {
  local host="$1"
  shift
  cloudlab_ssh_as_bash "$NOFDB_EVAL_USER" "$host" "$@"
}

cloudlab_scp_as_from() {
  local user="$1"
  local host="$2"
  local remote_path="$3"
  local local_path="$4"
  cloudlab_ssh_opts_array
  mkdir -p "$local_path"
  cloudlab_transport_run_with_retry \
    scp "${CLOUDLAB_SSH_OPTS_ARR[@]}" -r "$(cloudlab_ssh_user_target "$user" "$host"):${remote_path%/}/." "$local_path/"
}

cloudlab_scp_from() {
  local host="$1"
  local remote_path="$2"
  local local_path="$3"
  cloudlab_scp_as_from "$NOFDB_EVAL_USER" "$host" "$remote_path" "$local_path"
}

cloudlab_scp_as_to() {
  local user="$1"
  local host="$2"
  local local_path="$3"
  local remote_path="$4"
  cloudlab_ssh_opts_array
  cloudlab_ssh_as_bash "$user" "$host" "mkdir -p $(cloudlab_q "$(dirname "$remote_path")")"
  cloudlab_transport_run_with_retry \
    scp "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$local_path" "$(cloudlab_ssh_user_target "$user" "$host"):${remote_path}"
}

cloudlab_scp_to() {
  local host="$1"
  local local_path="$2"
  local remote_path="$3"
  cloudlab_scp_as_to "$NOFDB_EVAL_USER" "$host" "$local_path" "$remote_path"
}

cloudlab_tar_path_to_remote() {
  local host="$1"
  local local_root="$2"
  local local_path="$3"
  local remote_dir="$4"
  shift 4
  local -a tar_extra_args=("$@")
  local -a tar_metadata_args=(--format ustar)
  local attempts delay attempt rc
  if tar --help 2>&1 | grep -q -- '--no-xattrs'; then
    tar_metadata_args+=(--no-xattrs)
  fi
  if tar --help 2>&1 | grep -q -- '--no-mac-metadata'; then
    tar_metadata_args+=(--no-mac-metadata)
  fi
  attempts="$(cloudlab_scalar NOFDB_EVAL_TAR_RETRY_ATTEMPTS "$(cloudlab_scalar NOFDB_EVAL_SCP_RETRY_ATTEMPTS 3)")"
  delay="$(cloudlab_scalar NOFDB_EVAL_TAR_RETRY_DELAY_SECONDS "$(cloudlab_scalar NOFDB_EVAL_SCP_RETRY_DELAY_SECONDS 2)")"
  [[ "$attempts" =~ ^[0-9]+$ ]] || attempts=3
  [[ "$delay" =~ ^[0-9]+$ ]] || delay=2
  [[ "$attempts" -ge 1 ]] || attempts=1
  cloudlab_ssh_opts_array
  attempt=1
  while [[ "$attempt" -le "$attempts" ]]; do
    local -a tar_cmd=(tar)
    if ((${#tar_metadata_args[@]} > 0)); then
      tar_cmd+=("${tar_metadata_args[@]}")
    fi
    if ((${#tar_extra_args[@]} > 0)); then
      tar_cmd+=("${tar_extra_args[@]}")
    fi
    tar_cmd+=(-C "$local_root" -cf - "$local_path")
    set +e
    LC_ALL=C COPYFILE_DISABLE=1 "${tar_cmd[@]}" \
      | ssh "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_target "$host")" "
set -euo pipefail
mkdir -p $(cloudlab_q "$remote_dir")
tar -C $(cloudlab_q "$remote_dir") -xf -
"
    rc=$?
    set -e
    [[ "$rc" -eq 0 ]] && return 0
    cloudlab_log "tar upload retry $attempt/$attempts failed for $local_path to $host rc=$rc"
    [[ "$attempt" -lt "$attempts" ]] && sleep "$delay"
    attempt=$((attempt + 1))
  done
  return "$rc"
}

cloudlab_tar_remote_selection_to_local() {
  local host="$1"
  local remote_dir="$2"
  local local_dir="$3"
  local pre_command="$4"
  local file_list_command="$5"
  local attempts delay attempt rc
  attempts="$(cloudlab_scalar NOFDB_EVAL_TAR_RETRY_ATTEMPTS "$(cloudlab_scalar NOFDB_EVAL_SCP_RETRY_ATTEMPTS 3)")"
  delay="$(cloudlab_scalar NOFDB_EVAL_TAR_RETRY_DELAY_SECONDS "$(cloudlab_scalar NOFDB_EVAL_SCP_RETRY_DELAY_SECONDS 2)")"
  [[ "$attempts" =~ ^[0-9]+$ ]] || attempts=3
  [[ "$delay" =~ ^[0-9]+$ ]] || delay=2
  [[ "$attempts" -ge 1 ]] || attempts=1
  mkdir -p "$local_dir"
  cloudlab_ssh_opts_array
  attempt=1
  while [[ "$attempt" -le "$attempts" ]]; do
    set +e
    ssh -n "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_target "$host")" "
set -euo pipefail
cd $(cloudlab_q "$remote_dir")
$pre_command
$file_list_command | LC_ALL=C tar --null -T - -cf -
" | LC_ALL=C tar -xf - -C "$local_dir"
    rc=$?
    set -e
    [[ "$rc" -eq 0 ]] && return 0
    cloudlab_log "tar download retry $attempt/$attempts failed for $remote_dir from $host rc=$rc"
    [[ "$attempt" -lt "$attempts" ]] && sleep "$delay"
    attempt=$((attempt + 1))
  done
  return "$rc"
}

cloudlab_all_hosts() {
  local host seen=""
  for host in "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}"; do
    case " $seen " in
      *" $host "*)
        ;;
      *)
        printf '%s\n' "$host"
        seen+=" $host"
        ;;
    esac
  done
}

cloudlab_nofdb_server_binary_checks() {
  local -a binaries=(
    nofdb_full_server
  )
  if declare -p NOFDB_EVAL_NOFDB_SERVER_BINARY_CHECKS >/dev/null 2>&1; then
    eval "binaries=(\"\${NOFDB_EVAL_NOFDB_SERVER_BINARY_CHECKS[@]}\")"
  fi
  printf '%s\n' "${binaries[@]}"
}

cloudlab_prepare_stage() {
  local stage="$1"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local host
  for host in $(cloudlab_all_hosts); do
    cloudlab_ssh_bash "$host" "mkdir -p $(cloudlab_q "$remote_stage")"
  done
}

cloudlab_collect_stage_outputs() {
  local stage="$1"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"

  local host
  for host in $(cloudlab_all_hosts); do
    if cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$remote_stage") ]]"; then
      mkdir -p "$local_stage/$host"
      cloudlab_ssh_opts_array
      ssh -n "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_target "$host")" "
cd $(cloudlab_q "$remote_stage")
LC_ALL=C find . -maxdepth 5 -type f \\( \
  -name '*.log' -o \
  -name '*.export.log' -o \
  -name '*.csv' -o \
  -name '*.pid' -o \
  -name '*.rc' -o \
  -name '*.meta' -o \
  -name '*.json' -o \
  -name '*.txt' -o \
  -name '*.out' -o \
  -name '*.err' -o \
  -name '*.sh' \
\\) -print0 | LC_ALL=C tar --null -T - -cf -
" | LC_ALL=C tar -xf - -C "$local_stage/$host"
    fi
  done
}

cloudlab_verify_nofdb_build_profile() {
  local host="${1:-$NOFDB_EVAL_CLIENT}"
  local repo
  repo="$(cloudlab_remote_repo)"
  local diagnostics_build diagnostics_cmake
  diagnostics_build="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAGNOSTICS_BUILD 0)"
  diagnostics_cmake=OFF
  if cloudlab_bool_enabled "$diagnostics_build"; then
    diagnostics_cmake=ON
  fi
  cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
diagnostics_cmake=$(cloudlab_q "$diagnostics_cmake")
fail=0

check_file() {
  local path=\"\$1\"
  local label=\"\$2\"
  if [[ ! -e \"\$path\" ]]; then
    echo \"MISSING \$label: \$path\"
    fail=1
    return
  fi
  echo \"FOUND \$label: \$path\"
}

check_grep() {
  local path=\"\$1\"
  local pattern=\"\$2\"
  local label=\"\$3\"
  if grep -qE \"\$pattern\" \"\$path\"; then
    echo \"PASS \$label\"
  else
    echo \"FAIL \$label\"
    fail=1
  fi
}

check_no_grep() {
  local path=\"\$1\"
  local pattern=\"\$2\"
  local label=\"\$3\"
  if grep -qE \"\$pattern\" \"\$path\"; then
    echo \"FAIL \$label\"
    cat \"\$path\"
    fail=1
  else
    echo \"PASS \$label\"
  fi
}

brpc_cache=\"\$repo/build/deps/brpc-nofdb-rtc-rdma/CMakeCache.txt\"
brpc_config=\"\$repo/build/prefix/common/include/butil/config.h\"
nofdb_server_cache=\"\$repo/build/src/rpc/brpc/CMakeCache.txt\"
ycsb_cache=\"\$repo/build/deps/ycsb-nofdb/CMakeCache.txt\"
nofdb_server=\"\$repo/build/src/rpc/brpc/nofdb_full_server\"
ycsb_bin=\"\$repo/build/deps/ycsb-nofdb/ycsb\"

check_file \"\$brpc_cache\" \"brpc CMake cache\"
check_file \"\$brpc_config\" \"installed brpc config header\"
check_file \"\$nofdb_server_cache\" \"NoFDB server CMake cache\"
check_file \"\$ycsb_cache\" \"YCSB CMake cache\"
check_file \"\$nofdb_server\" \"NoFDB server binary\"
check_file \"\$ycsb_bin\" \"YCSB binary\"

if [[ -e \"\$brpc_cache\" ]]; then
  grep -E '^WITH_(GLOG|RDMA|RTC):' \"\$brpc_cache\" || true
  check_grep \"\$brpc_cache\" '^WITH_GLOG:BOOL=ON$' 'brpc WITH_GLOG=ON'
  check_grep \"\$brpc_cache\" '^WITH_RDMA:BOOL=ON$' 'brpc WITH_RDMA=ON'
  check_grep \"\$brpc_cache\" '^WITH_RTC:BOOL=ON$' 'brpc WITH_RTC=ON'
fi

if [[ -e \"\$brpc_config\" ]]; then
  grep -E 'BRPC_WITH_(GLOG|RTC)' \"\$brpc_config\" || true
  check_grep \"\$brpc_config\" '^#define BRPC_WITH_GLOG 1$' 'generated BRPC_WITH_GLOG=1'
  check_grep \"\$brpc_config\" '^#define BRPC_WITH_RTC 1$' 'generated BRPC_WITH_RTC=1'
fi

if [[ -e \"\$ycsb_cache\" ]]; then
  grep -E '^(YCSB_USE_GLOG|YCSB_NOFDB_BACKEND|YCSB_BRPC_ROCKSDB_BASELINE):' \"\$ycsb_cache\" || true
  check_grep \"\$ycsb_cache\" '^YCSB_USE_GLOG:BOOL=ON$' 'YCSB_USE_GLOG=ON'
  check_grep \"\$ycsb_cache\" '^YCSB_NOFDB_BACKEND:BOOL=ON$' 'YCSB_NOFDB_BACKEND=ON'
  check_grep \"\$ycsb_cache\" '^YCSB_BRPC_ROCKSDB_BASELINE:BOOL=OFF$' 'YCSB_BRPC_ROCKSDB_BASELINE=OFF for NoFDB smoke'
fi

if [[ -e \"\$nofdb_server_cache\" ]]; then
  grep -E '^(NOFDB_ENABLE_DIAGNOSTICS|USE_NOFDB|NOFDB_BRPC_BUILD_SERVERS|NOFDB_LOCAL_PROCESS_PROFILE):' \"\$nofdb_server_cache\" || true
  check_grep \"\$nofdb_server_cache\" \"^NOFDB_ENABLE_DIAGNOSTICS:BOOL=\$diagnostics_cmake$\" \"NoFDB server NOFDB_ENABLE_DIAGNOSTICS=\$diagnostics_cmake\"
  check_grep \"\$nofdb_server_cache\" '^USE_NOFDB:BOOL=ON$' 'NoFDB server USE_NOFDB=ON'
  check_grep \"\$nofdb_server_cache\" '^NOFDB_BRPC_BUILD_SERVERS:BOOL=ON$' 'NoFDB server binaries enabled'
  check_grep \"\$nofdb_server_cache\" '^NOFDB_LOCAL_PROCESS_PROFILE:BOOL=ON$' 'NoFDB server local-process foreground profile enabled'
fi

if [[ -x \"\$nofdb_server\" ]]; then
  timeout 5s \"\$nofdb_server\" --help >/tmp/nofdb_smoke_server_help.log 2>&1 || true
  check_no_grep /tmp/nofdb_smoke_server_help.log \"flag 'v' was defined more than once|bthread_tag requires brpc\" \"NoFDB server flag/profile smoke check\"
fi

if [[ -x \"\$ycsb_bin\" ]]; then
  timeout 5s \"\$ycsb_bin\" --help >/tmp/nofdb_smoke_ycsb_help.log 2>&1 || true
  check_no_grep /tmp/nofdb_smoke_ycsb_help.log \"flag 'v' was defined more than once\" \"YCSB flag/profile smoke check\"
fi

exit \"\$fail\"
"
}

cloudlab_verify_nofdb_binary_consistency() {
  local repo
  repo="$(cloudlab_remote_repo)"
  local -a binaries=()
  while IFS= read -r binary; do
    [[ -n "$binary" ]] && binaries+=("$binary")
  done < <(cloudlab_nofdb_server_binary_checks)
  local fail=0
  local binary ref_sha host sha
  for binary in "${binaries[@]}"; do
    ref_sha="$(cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "sha256sum $(cloudlab_q "$repo/build/src/rpc/brpc/$binary") 2>/dev/null | awk '{print \$1}'")" || ref_sha=""
    if [[ -z "$ref_sha" ]]; then
      echo "FAIL missing reference binary on client: $binary"
      fail=1
      continue
    fi
    echo "REF $binary $NOFDB_EVAL_CLIENT $ref_sha"
    for host in "${NOFDB_EVAL_SERVERS[@]}"; do
      sha="$(cloudlab_ssh_bash "$host" "sha256sum $(cloudlab_q "$repo/build/src/rpc/brpc/$binary") 2>/dev/null | awk '{print \$1}'")" || sha=""
      echo "SERVER $binary $host ${sha:-MISSING}"
      if [[ "$sha" != "$ref_sha" ]]; then
        echo "FAIL binary mismatch: $binary on $host"
        fail=1
      fi
    done
  done
  return "$fail"
}

cloudlab_node_index_for_host() {
  local host="$1"
  declare -p NOFDB_EVAL_NODES >/dev/null 2>&1 || return 1

  local count i value host_short value_short
  eval "count=\"\${#NOFDB_EVAL_NODES[@]}\""
  host_short="${host%%.*}"
  i=0
  while [[ "$i" -lt "$count" ]]; do
    eval "value=\"\${NOFDB_EVAL_NODES[$i]}\""
    value_short="${value%%.*}"
    if [[ "$host" == "$value" || "$host_short" == "$value_short" ]]; then
      printf '%s\n' "$i"
      return 0
    fi
    i=$((i + 1))
  done

  return 1
}

cloudlab_verify_nofdb_post_cleanup() {
  local fail=0
  local host server_idx node_idx
  local repo spdk_root data_bdf data_device
  repo="$(cloudlab_remote_repo)"
  spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$repo/deps/spdk-nofdb")"

  server_idx=0
  for host in "${NOFDB_EVAL_SERVERS[@]}"; do
    node_idx="$server_idx"
    if declare -p NOFDB_SMOKE_SERVER_NODE_INDICES >/dev/null 2>&1; then
      eval "node_idx=\"\${NOFDB_SMOKE_SERVER_NODE_INDICES[$server_idx]}\""
    elif declare -p NOFDB_EVAL_NODES >/dev/null 2>&1; then
      local i
      for i in "${!NOFDB_EVAL_NODES[@]}"; do
        if [[ "${NOFDB_EVAL_NODES[$i]}" == "$host" ]]; then
          node_idx="$i"
          break
        fi
      done
    fi
    data_bdf="${NOFDB_EVAL_NODE_DATA_BDFS[$node_idx]:-${NOFDB_EVAL_DATA_SSD_BDF}}"
    data_device="${NOFDB_EVAL_NODE_DATA_DEVICES[$node_idx]:-${NOFDB_EVAL_DATA_DEVICE}}"
    if ! cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
spdk_root=$(cloudlab_q "$spdk_root")
data_bdf=$(cloudlab_q "$data_bdf")
data_device=$(cloudlab_q "$data_device")
fail=0
echo \"HOST=\$(hostname -f 2>/dev/null || hostname)\"
for proc in nofdb_full_server; do
  if pgrep -a -x \"\$proc\"; then
    echo \"FAIL residual process: \$proc\"
    fail=1
  else
    echo \"PASS no residual process: \$proc\"
  fi
done
residual_nvmf=\"\$(ps -eo pid=,comm=,args= | awk -v self=\"\$\$\" -v spdk=\"\$spdk_root/build/examples/nvmf\" '\$1 != self && \$2 != \"awk\" && index(\$0, spdk) && index(\$0, \"nofdb-smoke\") {print}')\"
if [[ -n \"\$residual_nvmf\" ]]; then
  printf '%s\n' \"\$residual_nvmf\"
  echo \"FAIL residual NoFDB smoke nvmf target\"
  fail=1
else
  echo \"PASS no residual NoFDB smoke nvmf target\"
fi
if [[ ! -e \"/sys/bus/pci/devices/\$data_bdf\" ]]; then
  echo \"FAIL missing data BDF: \$data_bdf\"
  fail=1
else
  driver=\"\$(basename \"\$(readlink -f \"/sys/bus/pci/devices/\$data_bdf/driver\" 2>/dev/null || echo none)\")\"
  echo \"DATA_BDF_DRIVER=\$driver\"
  if [[ \"\$driver\" != \"nvme\" ]]; then
    echo \"FAIL data BDF not returned to kernel nvme driver\"
    fail=1
  else
    echo \"PASS data BDF returned to kernel nvme driver\"
  fi
fi
if [[ -b \"\$data_device\" ]]; then
  echo \"PASS data device visible: \$data_device\"
else
  echo \"FAIL data device not visible: \$data_device\"
  fail=1
fi
exit \"\$fail\"
"; then
      fail=1
    fi
    server_idx=$((server_idx + 1))
  done
  return "$fail"
}

cloudlab_optional_remote_command() {
  local var_name="$1"
  local host="$2"
  local command
  eval "command=\"\${${var_name}:-}\""
  if [[ -n "$command" ]]; then
    cloudlab_log "running $var_name on $host"
    cloudlab_ssh_bash "$host" "$command"
  fi
}

cloudlab_server_ip() {
  local idx="$1"
  local value
  if declare -p NOFDB_EVAL_SERVER_IPS >/dev/null 2>&1; then
    eval "value=\"\${NOFDB_EVAL_SERVER_IPS[$idx]}\""
  else
    value="$(printf '10.10.1.%d\n' "$((idx + 2))")"
  fi
  cloudlab_require_internal_test_ip "$value" "server IP for index $idx"
  printf '%s\n' "$value"
}

cloudlab_server_ports() {
  local idx="$1"
  local thread_num="$2"
  if declare -p NOFDB_EVAL_SERVER_PORTS >/dev/null 2>&1; then
    local value
    eval "value=\"\${NOFDB_EVAL_SERVER_PORTS[$idx]}\""
    printf '%s\n' "$value"
    return 0
  fi

  local base
  base="$(cloudlab_scalar NOFDB_EVAL_SERVER_PORT_BASE 50060)"
  local ports=""
  local i=0
  while [[ "$i" -lt "$thread_num" ]]; do
    if [[ -n "$ports" ]]; then
      ports+=","
    fi
    ports+="$((base + idx * 100 + i))"
    i=$((i + 1))
  done
  printf '%s\n' "$ports"
}

cloudlab_kill_nofdb() {
  local host
  for host in "${NOFDB_EVAL_SERVERS[@]}"; do
    cloudlab_ssh_bash "$host" "timeout 10s sudo -n pkill -x nofdb_full_server >/dev/null 2>&1 || pkill -x nofdb_full_server || true"
  done
}

cloudlab_kill_ycsb() {
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "pkill -x ycsb || true"
}

cloudlab_prepare_nofdb_cpu_monitor() {
  local stage="$1"
  local local_monitor="${NOFDB_EVAL_REPO_ROOT}/test/nofdb/common/process_cpu_monitor.sh"
  [[ -f "$local_monitor" ]] || cloudlab_fail "missing process monitor: $local_monitor"

  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local server
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    cloudlab_ssh_bash "$server" "mkdir -p $(cloudlab_q "$remote_stage/tools")"
    cloudlab_scp_to "$server" "$local_monitor" "$remote_stage/tools/process_cpu_monitor.sh"
  done
}

cloudlab_start_nofdb_cpu_monitor() {
  local server="$1"
  local remote_stage="$2"
  local server_idx="$3"
  local round="$4"
  local max_seconds="$5"
  local interval_seconds="$6"

  local server_round="$remote_stage/server_${server_idx}"
  local monitor_script="$remote_stage/tools/process_cpu_monitor.sh"
  local pid_file="$server_round/${round}.pid"
  local monitor_pid_file="$server_round/${round}.monitor.pid"
  local csv_file="$server_round/${round}_process_cpu.csv"
  local log_file="$server_round/${round}_process_cpu.log"

  cloudlab_ssh_bash "$server" "
set -euo pipefail
monitor_script=$(cloudlab_q "$monitor_script")
pid_file=$(cloudlab_q "$pid_file")
monitor_pid_file=$(cloudlab_q "$monitor_pid_file")
csv_file=$(cloudlab_q "$csv_file")
log_file=$(cloudlab_q "$log_file")
max_seconds=$(cloudlab_q "$max_seconds")
interval_seconds=$(cloudlab_q "$interval_seconds")
if [[ ! -s \"\$pid_file\" ]]; then
  echo \"missing NoFDB pid file: \$pid_file\" > \"\$log_file\"
  exit 2
fi
nohup bash \"\$monitor_script\" \"\$csv_file\" \"\$max_seconds\" \"\$(cat \"\$pid_file\")\" \"\$interval_seconds\" > \"\$log_file\" 2>&1 &
echo \$! > \"\$monitor_pid_file\"
"
}

cloudlab_stop_nofdb_cpu_monitor() {
  local server="$1"
  local remote_stage="$2"
  local server_idx="$3"
  local round="$4"

  local monitor_pid_file="$remote_stage/server_${server_idx}/${round}.monitor.pid"
  cloudlab_ssh_bash "$server" "
monitor_pid_file=$(cloudlab_q "$monitor_pid_file")
if [[ -s \"\$monitor_pid_file\" ]]; then
  kill \"\$(cat \"\$monitor_pid_file\")\" >/dev/null 2>&1 || true
  rm -f \"\$monitor_pid_file\"
fi
"
}

cloudlab_run_nofdb_round() {
  local stage="$1"
  local binary_name="$2"
  local workload="$3"
  local kv_size="$4"
  local client_threads="$5"
  local server_threads="$6"
  local record_count="$7"
  local operation_count="$8"
  local label_suffix="${9:-}"
  local twitter_file="${10:-}"

  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local round="workload-${workload}_kv-${kv_size}_ct-${client_threads}_st-${server_threads}${label_suffix}"
  local key_overhead field_count field_length
  key_overhead="$(cloudlab_scalar NOFDB_EVAL_KEY_OVERHEAD 24)"
  field_count="$(cloudlab_scalar NOFDB_EVAL_FIELD_COUNT 1)"
  field_length=$((kv_size - key_overhead))
  if [[ "$field_length" -lt 1 ]]; then
    cloudlab_fail "kv size $kv_size is too small for key overhead $key_overhead"
  fi

  local binary_path
  binary_path="$(cloudlab_nofdb_binary "$binary_name")"
  local ycsb_bin
  ycsb_bin="$(cloudlab_ycsb_binary)"
  local workload_file
  workload_file="$(cloudlab_ycsb_workload_file "$workload")"
  local db_path_root
  db_path_root="$(cloudlab_scalar NOFDB_EVAL_REMOTE_DB_PATH /tmp/nofdb)"
  local wal_buffer
  wal_buffer="$(cloudlab_scalar NOFDB_EVAL_WAL_BUFFER_SIZE 8)"
  local kvs_num
  kvs_num="$(cloudlab_scalar NOFDB_EVAL_KVS_NUM 1)"
  local startup_wait
  startup_wait="$(cloudlab_scalar NOFDB_EVAL_SERVER_STARTUP_SECONDS 20)"
  local settle_wait
  settle_wait="$(cloudlab_scalar NOFDB_EVAL_SERVER_SETTLE_SECONDS 20)"
  local load_only
  load_only="$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOAD_ONLY "${NOFDB_EVAL_LOAD_ONLY:-0}")"
  local load_seconds
  load_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_LOAD_SECONDS 0)"
  local runtime_seconds
  runtime_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_RUNTIME_SECONDS 0)"
  local ycsb_extra_args
  ycsb_extra_args="$(cloudlab_scalar NOFDB_EVAL_NOFDB_YCSB_EXTRA_ARGS "")"
  if cloudlab_bool_enabled "$load_only"; then
    ycsb_extra_args+=" -load_only true"
  fi
  if [[ -n "$load_seconds" && "$load_seconds" != "0" ]]; then
    ycsb_extra_args+=" -load_seconds $(cloudlab_q "$load_seconds")"
  fi
  if [[ -n "$runtime_seconds" && "$runtime_seconds" != "0" ]]; then
    ycsb_extra_args+=" -runtime_seconds $(cloudlab_q "$runtime_seconds")"
  fi
  local cpu_monitor_enabled=0
  if cloudlab_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_NOFDB_CPU_MONITOR 0)"; then
    cpu_monitor_enabled=1
  fi
  local cpu_monitor_max_seconds
  cpu_monitor_max_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_CPU_MONITOR_MAX_SECONDS 86400)"
  local cpu_monitor_interval_seconds
  cpu_monitor_interval_seconds="$(cloudlab_scalar NOFDB_EVAL_NOFDB_CPU_MONITOR_INTERVAL_SECONDS 1)"
  local server_sudo_enabled
  server_sudo_enabled="$(cloudlab_scalar NOFDB_EVAL_NOFDB_SERVER_SUDO 0)"
  local force_fresh
  force_fresh="$(cloudlab_scalar NOFDB_EVAL_NOFDB_FORCE_FRESH 1)"
  local owner_core_ids owner_affinity_default require_owner_affinity
  local owner_socket_rcvbuf_bytes owner_socket_sndbuf_bytes owner_tcp_nodelay
  local require_owner_affinity_flag owner_tcp_nodelay_flag
  owner_core_ids="$(cloudlab_scalar NOFDB_EVAL_NOFDB_OWNER_CORE_IDS "")"
  if [[ -n "$owner_core_ids" ]]; then
    owner_affinity_default=1
  else
    owner_affinity_default=0
  fi
  require_owner_affinity="$(cloudlab_scalar NOFDB_EVAL_NOFDB_REQUIRE_OWNER_AFFINITY "$owner_affinity_default")"
  owner_socket_rcvbuf_bytes="$(cloudlab_scalar NOFDB_EVAL_NOFDB_OWNER_SOCKET_RCVBUF_BYTES 0)"
  owner_socket_sndbuf_bytes="$(cloudlab_scalar NOFDB_EVAL_NOFDB_OWNER_SOCKET_SNDBUF_BYTES 0)"
  owner_tcp_nodelay="$(cloudlab_scalar NOFDB_EVAL_NOFDB_OWNER_TCP_NODELAY 1)"
  if cloudlab_bool_enabled "$require_owner_affinity"; then
    require_owner_affinity_flag=true
  else
    require_owner_affinity_flag=false
  fi
  if cloudlab_bool_enabled "$owner_tcp_nodelay"; then
    owner_tcp_nodelay_flag=true
  else
    owner_tcp_nodelay_flag=false
  fi

  cloudlab_log "NoFDB round $round"
  cloudlab_kill_ycsb
  cloudlab_kill_nofdb
  cloudlab_optional_remote_command NOFDB_EVAL_PREPARE_NOF_COMMAND "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}"
  if [[ "$cpu_monitor_enabled" -eq 1 ]]; then
    cloudlab_prepare_nofdb_cpu_monitor "$stage"
  fi

  local server_idx=0
  local server
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    local server_ip ports db_path log_path extra_flags binary_base launch_prefix
    server_ip="$(cloudlab_server_ip "$server_idx")"
    ports="$(cloudlab_server_ports "$server_idx" "$server_threads")"
    db_path="$db_path_root/server_${server_idx}"
    log_path="$remote_stage/server_${server_idx}/${round}.log"
    extra_flags="$(cloudlab_scalar NOFDB_EVAL_NOFDB_SERVER_EXTRA_FLAGS "")"
    binary_base="$(basename "$binary_path")"
    launch_prefix=""
    if cloudlab_bool_enabled "$server_sudo_enabled"; then
      launch_prefix="sudo -E"
    fi
    local diag_level request_trace trace_sample_rate trace_max_events diag_export
    diag_level="$(cloudlab_scalar NOFDB_EVAL_NOFDB_DIAG_LEVEL off)"
    request_trace="$(cloudlab_scalar NOFDB_EVAL_NOFDB_REQUEST_TRACE 0)"
    trace_sample_rate="$(cloudlab_scalar NOFDB_EVAL_NOFDB_REQUEST_TRACE_SAMPLE_RATE 1000)"
    trace_max_events="$(cloudlab_scalar NOFDB_EVAL_NOFDB_REQUEST_TRACE_MAX_EVENTS 200000)"
    if [[ "$diag_level" != "off" ]] || cloudlab_bool_enabled "$request_trace"; then
      diag_export="$remote_stage/server_${server_idx}/${round}.nofdb_diag.json"
      extra_flags="$extra_flags --nofdb_diag_export=$(cloudlab_q "$diag_export")"
      extra_flags="$extra_flags --nofdb_diag_level=$(cloudlab_q "$diag_level")"
      extra_flags="$extra_flags --nofdb_request_trace=$(cloudlab_q "$request_trace")"
      extra_flags="$extra_flags --nofdb_request_trace_sample_rate=$(cloudlab_q "$trace_sample_rate")"
      extra_flags="$extra_flags --nofdb_request_trace_max_events=$(cloudlab_q "$trace_max_events")"
    fi
    cloudlab_ssh_bash "$server" \
      "ulimit -HSn 999999; mkdir -p $(cloudlab_q "$remote_stage/server_${server_idx}") $(cloudlab_q "$db_path"); $launch_prefix $(cloudlab_q "$binary_path") --node_id=$(cloudlab_q "$server_idx") --node_ip=$(cloudlab_q "$server_ip") --ports=$(cloudlab_q "$ports") --kvs_num=$(cloudlab_q "$kvs_num") --thread_num=$(cloudlab_q "$server_threads") --wal_buffer_size=$(cloudlab_q "$wal_buffer") --db_path=$(cloudlab_q "$db_path") --nofdb_force_fresh=$(cloudlab_q "$force_fresh") --rdma_device=$(cloudlab_q "${NOFDB_EVAL_MLX_DEVICE:-}") --owner_core_ids=$(cloudlab_q "$owner_core_ids") --require_owner_affinity=$(cloudlab_q "$require_owner_affinity_flag") --owner_socket_rcvbuf_bytes=$(cloudlab_q "$owner_socket_rcvbuf_bytes") --owner_socket_sndbuf_bytes=$(cloudlab_q "$owner_socket_sndbuf_bytes") --owner_tcp_nodelay=$(cloudlab_q "$owner_tcp_nodelay_flag") $extra_flags > $(cloudlab_q "$log_path") 2>&1 & launcher_pid=\$!; sleep 1; actual_pid=\"\$(pgrep -n -x $(cloudlab_q "$binary_base") || true)\"; if [[ -n \"\$actual_pid\" ]]; then echo \"\$actual_pid\" > $(cloudlab_q "$remote_stage/server_${server_idx}/${round}.pid"); else echo \"\$launcher_pid\" > $(cloudlab_q "$remote_stage/server_${server_idx}/${round}.pid"); fi"
    if [[ "$cpu_monitor_enabled" -eq 1 ]]; then
      cloudlab_start_nofdb_cpu_monitor "$server" "$remote_stage" "$server_idx" "$round" "$cpu_monitor_max_seconds" "$cpu_monitor_interval_seconds"
    fi
    server_idx=$((server_idx + 1))
  done

  sleep "$startup_wait"

  local client_log="$remote_stage/client/${round}.log"
  local export_log="$remote_stage/client/${round}.export.log"
  local twitter_arg=""
  if [[ -n "$twitter_file" ]]; then
    workload_file="$(cloudlab_ycsb_workload_file twittertrace)"
    twitter_arg="-twitter_file $(cloudlab_q "$twitter_file")"
  fi

  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" \
    "ulimit -HSn 999999; mkdir -p $(cloudlab_q "$remote_stage/client"); $(cloudlab_q "$ycsb_bin") -db nofdb -threads $(cloudlab_q "$client_threads") $twitter_arg -P $(cloudlab_q "$workload_file") -fieldlength $(cloudlab_q "$field_length") -fieldcount $(cloudlab_q "$field_count") -recordcount $(cloudlab_q "$record_count") -operationcount $(cloudlab_q "$operation_count") -rdma_device $(cloudlab_q "${NOFDB_EVAL_MLX_DEVICE:-}") $ycsb_extra_args -exportfile $(cloudlab_q "$export_log") > $(cloudlab_q "$client_log") 2>&1"

  sleep "$settle_wait"
  if [[ "$cpu_monitor_enabled" -eq 1 ]]; then
    server_idx=0
    for server in "${NOFDB_EVAL_SERVERS[@]}"; do
      cloudlab_stop_nofdb_cpu_monitor "$server" "$remote_stage" "$server_idx" "$round"
      server_idx=$((server_idx + 1))
    done
  fi
  cloudlab_kill_ycsb
  cloudlab_kill_nofdb
}

cloudlab_run_nofdb_ycsb_matrix() {
  local stage="$1"
  local binary_name="${2:-nofdb_full_server}"
  cloudlab_require_core_config
  cloudlab_prepare_stage "$stage"

  local -a workloads kv_sizes client_threads server_threads
  if declare -p NOFDB_EVAL_WORKLOADS >/dev/null 2>&1; then
    cloudlab_set_array_from_config workloads NOFDB_EVAL_WORKLOADS
  elif declare -p NOFDB_EVAL_YCSB_WORKLOADS >/dev/null 2>&1; then
    cloudlab_set_array_from_config workloads NOFDB_EVAL_YCSB_WORKLOADS
  elif [[ -n "${NOFDB_EVAL_WORKLOAD:-}" ]]; then
    workloads=("$NOFDB_EVAL_WORKLOAD")
  else
    workloads=(workloada workloadb workloadc workloadd workloadf)
  fi

  if declare -p NOFDB_EVAL_KV_SIZES >/dev/null 2>&1; then
    cloudlab_set_array_from_config kv_sizes NOFDB_EVAL_KV_SIZES
  else
    kv_sizes=("$(cloudlab_scalar NOFDB_EVAL_KV_SIZE 1024)")
  fi

  if declare -p NOFDB_EVAL_CLIENT_THREAD_SWEEP >/dev/null 2>&1; then
    cloudlab_set_array_from_config client_threads NOFDB_EVAL_CLIENT_THREAD_SWEEP
  else
    client_threads=("$(cloudlab_scalar NOFDB_EVAL_CLIENT_THREADS 32)")
  fi

  if declare -p NOFDB_EVAL_SERVER_THREAD_SWEEP >/dev/null 2>&1; then
    cloudlab_set_array_from_config server_threads NOFDB_EVAL_SERVER_THREAD_SWEEP
  else
    server_threads=("$(cloudlab_scalar NOFDB_EVAL_SERVER_THREADS 32)")
  fi

  local record_count operation_count
  record_count="$(cloudlab_scalar NOFDB_EVAL_RECORD_COUNT 100000000)"
  operation_count="$(cloudlab_scalar NOFDB_EVAL_OPERATION_COUNT 100000000)"

  local workload kv_size client_thread server_thread
  for workload in "${workloads[@]}"; do
    for kv_size in "${kv_sizes[@]}"; do
      for client_thread in "${client_threads[@]}"; do
        for server_thread in "${server_threads[@]}"; do
          cloudlab_run_nofdb_round "$stage" "$binary_name" "$workload" "$kv_size" "$client_thread" "$server_thread" "$record_count" "$operation_count"
        done
      done
    done
  done
  cloudlab_collect_stage_outputs "$stage"
}

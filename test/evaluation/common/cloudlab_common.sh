#!/usr/bin/env bash

set -euo pipefail

cloudlab_log() {
  printf '[cloudlab] %s\n' "$*"
}

cloudlab_fail() {
  printf '[cloudlab] ERROR: %s\n' "$*" >&2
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

cloudlab_set_array_from_csv() {
  local dest="$1"
  local csv="$2"
  local -a values=()
  local item

  IFS=',' read -r -a values <<< "$csv"
  for item in "${!values[@]}"; do
    values[$item]="${values[$item]//[[:space:]]/}"
  done
  eval "$dest=(\"\${values[@]}\")"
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

cloudlab_ipv4_is_private() {
  local ip="$1"
  [[ "$ip" =~ ^10\. ]] && return 0
  [[ "$ip" =~ ^192\.168\. ]] && return 0
  [[ "$ip" =~ ^172\.(1[6-9]|2[0-9]|3[0-1])\. ]] && return 0
  return 1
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
    local manifest_path
    allowed="$(cloudlab_allowed_test_ip_summary)"
    manifest_path="$(cloudlab_scalar NOFDB_EVAL_MANIFEST_PATH setup/manifest.xml)"
    cloudlab_fail "$label must use the CloudLab experiment network from $manifest_path; got '$ip', allowed prefix: $allowed"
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
    local count i node public_ip internal_ip prefer_internal
    prefer_internal="$(cloudlab_scalar NOFDB_EVAL_PREFER_INTERNAL_SSH 0)"
    eval "count=\"\${#NOFDB_EVAL_NODES[@]}\""
    for ((i = 0; i < count; i++)); do
      eval "node=\"\${NOFDB_EVAL_NODES[$i]}\""
      if [[ "$node" == "$host" ]]; then
        internal_ip=""
        if cloudlab_bool_enabled "$prefer_internal" &&
           declare -p NOFDB_EVAL_NODE_INTERNAL_IPS >/dev/null 2>&1; then
          eval "internal_ip=\"\${NOFDB_EVAL_NODE_INTERNAL_IPS[$i]:-}\""
        fi
        if [[ -n "$internal_ip" ]]; then
          control_host="$internal_ip"
        else
          eval "public_ip=\"\${NOFDB_EVAL_NODE_PUBLIC_IPS[$i]:-}\""
          if [[ -n "$public_ip" ]]; then
            control_host="$public_ip"
          fi
        fi
        break
      fi
    done
  fi
  printf '%s@%s\n' "$user" "$control_host"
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
    'Connection timed out during banner exchange|Connection timed out|Operation timed out|connect to host .* port .* timed out|banner exchange|kex_exchange_identification|ssh_exchange_identification|Could not resolve hostname|nodename nor servname provided|Name or service not known|Temporary failure in name resolution' \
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
      printf '[cloudlab] retrying SSH transport failure: attempt %s/%s\n' "$attempt" "$max_attempts" >&2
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

cloudlab_ssh_target() {
  local host="$1"
  cloudlab_ssh_user_target "$NOFDB_EVAL_USER" "$host"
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

cloudlab_ssh_root_bash() {
  local host="$1"
  shift
  cloudlab_ssh_as_bash root "$host" "$@"
}

cloudlab_ssh_root_or_sudo_bash() {
  local host="$1"
  local command="$2"

  if cloudlab_ssh_root_bash "$host" "$command"; then
    return 0
  fi
  cloudlab_log "root SSH failed for $host; retry with ${NOFDB_EVAL_USER:-user} + sudo"
  cloudlab_ssh_bash "$host" "sudo -n bash -c $(printf '%q' "$command")"
}

cloudlab_scp_as_from() {
  local user="$1"
  local host="$2"
  local remote_path="$3"
  local local_path="$4"
  local remote_tmp_dir remote_archive local_archive rc
  mkdir -p "$local_path"
  remote_path="${remote_path%/}"
  remote_tmp_dir="${NOFDB_EVAL_REMOTE_TMPDIR:-/tmp}"
  remote_tmp_dir="${remote_tmp_dir%/}"
  [[ -n "$remote_tmp_dir" ]] || remote_tmp_dir="/tmp"
  remote_archive="${remote_tmp_dir}/nofdb_scp_dir_${NOFDB_EVAL_RUN_ID:-run}_$$_${RANDOM}.tar"
  local_archive="$(mktemp "${TMPDIR:-/tmp}/nofdb_scp_dir.XXXXXX")"

  set +e
  cloudlab_ssh_as_bash "$user" "$host" "
set -euo pipefail
remote_path=$(cloudlab_q "$remote_path")
remote_tmp_dir=$(cloudlab_q "$remote_tmp_dir")
remote_archive=$(cloudlab_q "$remote_archive")
mkdir -p \"\$remote_tmp_dir\"
rm -f \"\$remote_archive\"
tar -C \"\$remote_path\" -cf \"\$remote_archive\" .
"
  rc=$?
  if [[ "$rc" -eq 0 ]]; then
    cloudlab_scp_as_file_from "$user" "$host" "$remote_archive" "$local_archive"
    rc=$?
  fi
  if [[ "$rc" -eq 0 ]]; then
    tar -xf "$local_archive" -C "$local_path"
    rc=$?
  fi
  rm -f "$local_archive"
  cloudlab_ssh_as_bash "$user" "$host" "rm -f $(cloudlab_q "$remote_archive")" >/dev/null 2>&1 || true
  set -e
  return "$rc"
}

cloudlab_scp_from() {
  local host="$1"
  local remote_path="$2"
  local local_path="$3"
  cloudlab_scp_as_from "$NOFDB_EVAL_USER" "$host" "$remote_path" "$local_path"
}

cloudlab_scp_as_file_from() {
  local user="$1"
  local host="$2"
  local remote_file="$3"
  local local_file="$4"
  local tmp_file chunk_file stderr_file max_attempts delay timeout_seconds chunk_bytes
  local remote_size offset chunk_index expected actual attempt status start now pid
  cloudlab_ssh_opts_array
  mkdir -p "$(dirname "$local_file")"
  tmp_file="${local_file}.tmp.$$"
  chunk_file="${local_file}.chunk.$$"
  max_attempts="$(cloudlab_scalar NOFDB_EVAL_SCP_RETRY_ATTEMPTS "$(cloudlab_scalar NOFDB_EVAL_SSH_RETRY_ATTEMPTS 3)")"
  delay="$(cloudlab_scalar NOFDB_EVAL_SCP_RETRY_DELAY_SECONDS "$(cloudlab_scalar NOFDB_EVAL_SSH_RETRY_DELAY_SECONDS 2)")"
  timeout_seconds="$(cloudlab_scalar NOFDB_EVAL_SCP_FILE_TIMEOUT_SECONDS 60)"
  chunk_bytes="$(cloudlab_scalar NOFDB_EVAL_SCP_FILE_CHUNK_BYTES 8388608)"
  [[ "$max_attempts" =~ ^[0-9]+$ ]] || max_attempts=3
  [[ "$delay" =~ ^[0-9]+$ ]] || delay=2
  [[ "$timeout_seconds" =~ ^[0-9]+$ ]] || timeout_seconds=30
  [[ "$chunk_bytes" =~ ^[0-9]+$ ]] || chunk_bytes=65536
  [[ "$max_attempts" -ge 1 ]] || max_attempts=1
  [[ "$chunk_bytes" -ge 4096 ]] || chunk_bytes=4096

  remote_size="$(cloudlab_ssh_as_bash "$user" "$host" "stat -c %s $(printf '%q' "$remote_file")")"
  remote_size="${remote_size//[[:space:]]/}"
  [[ "$remote_size" =~ ^[0-9]+$ ]] || cloudlab_fail "failed to stat remote file size for $host:$remote_file"

  rm -f "$tmp_file" "$chunk_file"
  : >"$tmp_file"
  offset=0
  chunk_index=0
  while [[ "$offset" -lt "$remote_size" ]]; do
    expected="$chunk_bytes"
    if [[ $((remote_size - offset)) -lt "$chunk_bytes" ]]; then
      expected=$((remote_size - offset))
    fi

    attempt=1
    while true; do
      stderr_file="$(mktemp)"
      rm -f "$chunk_file"
      set +e
      ssh -n "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_user_target "$user" "$host")" \
        "dd if=$(printf '%q' "$remote_file") bs=$chunk_bytes skip=$chunk_index count=1 status=none" \
        >"$chunk_file" 2>"$stderr_file" &
      pid=$!
      status=0
      if [[ "$timeout_seconds" -gt 0 ]]; then
        start="$(date +%s)"
        while kill -0 "$pid" 2>/dev/null; do
          now="$(date +%s)"
          if [[ $((now - start)) -ge "$timeout_seconds" ]]; then
            kill "$pid" 2>/dev/null || true
            sleep 1
            kill -9 "$pid" 2>/dev/null || true
            wait "$pid" >/dev/null 2>&1
            status=124
            printf 'file chunk download timed out after %ss: %s:%s offset=%s size=%s\n' \
              "$timeout_seconds" "$(cloudlab_ssh_user_target "$user" "$host")" "$remote_file" "$offset" "$expected" >>"$stderr_file"
            break
          fi
          sleep 1
        done
      fi
      if [[ "$status" -eq 0 ]]; then
        wait "$pid" >/dev/null 2>&1
        status=$?
      fi
      set -e

      actual=0
      if [[ -f "$chunk_file" ]]; then
        actual="$(wc -c <"$chunk_file")"
        actual="${actual//[[:space:]]/}"
      fi
      if [[ "$status" -eq 0 && "$actual" -eq "$expected" ]]; then
        cat "$chunk_file" >>"$tmp_file"
        rm -f "$stderr_file" "$chunk_file"
        break
      fi

      if [[ "$status" -eq 0 ]]; then
        printf 'short file chunk download: %s:%s offset=%s expected=%s actual=%s\n' \
          "$(cloudlab_ssh_user_target "$user" "$host")" "$remote_file" "$offset" "$expected" "$actual" >>"$stderr_file"
        status=65
      fi

      if [[ "$attempt" -lt "$max_attempts" ]] && { [[ "$status" -eq 124 || "$status" -eq 65 ]] || cloudlab_transport_should_retry "$status" "$stderr_file"; }; then
        printf '[cloudlab] retrying file chunk download failure: attempt %s/%s offset=%s\n' "$attempt" "$max_attempts" "$offset" >&2
        cat "$stderr_file" >&2
        rm -f "$stderr_file" "$chunk_file"
        sleep "$delay"
        attempt=$((attempt + 1))
        continue
      fi

      cat "$stderr_file" >&2
      rm -f "$stderr_file" "$chunk_file" "$tmp_file"
      return "$status"
    done

    offset=$((offset + expected))
    chunk_index=$((chunk_index + 1))
  done

  mv "$tmp_file" "$local_file"
  rm -f "$chunk_file"
}

cloudlab_scp_file_from() {
  local host="$1"
  local remote_file="$2"
  local local_file="$3"
  cloudlab_scp_as_file_from "$NOFDB_EVAL_USER" "$host" "$remote_file" "$local_file"
}

cloudlab_copy_internal_file_to_client() {
  local source_ip="$1"
  local remote_file="$2"
  local client_file="$3"
  local internal_key

  cloudlab_require_internal_test_ip "$source_ip" "internal copy source IP"
  internal_key="$(cloudlab_scalar NOFDB_SMOKE_INTERNAL_KEY "/users/${NOFDB_EVAL_USER}/.ssh/nofdb_internal_ed25519")"
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
client_file=$(cloudlab_q "$client_file")
internal_key=$(cloudlab_q "$internal_key")
remote_file=$(cloudlab_q "$remote_file")
mkdir -p \"\$(dirname \"\$client_file\")\"
scp -i \"\$internal_key\" \
  -o BatchMode=yes \
  -o ConnectTimeout=10 \
  -o ServerAliveInterval=30 \
  -o ServerAliveCountMax=6 \
  -o UserKnownHostsFile=/dev/null \
  -o StrictHostKeyChecking=no \
  -o LogLevel=ERROR \
  $(cloudlab_q "${NOFDB_EVAL_USER}@${source_ip}"):\"\$remote_file\" \"\$client_file\"
"
}

cloudlab_scp_root_from() {
  local host="$1"
  local remote_path="$2"
  local local_path="$3"
  cloudlab_scp_as_from root "$host" "$remote_path" "$local_path"
}

cloudlab_scp_as_to() {
  local user="$1"
  local host="$2"
  local local_path="$3"
  local remote_path="$4"
  cloudlab_ssh_opts_array
  ssh "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_user_target "$user" "$host")" "mkdir -p $(printf '%q' "$(dirname "$remote_path")")"
  scp "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$local_path" "$(cloudlab_ssh_user_target "$user" "$host"):${remote_path}"
}

cloudlab_scp_to() {
  local host="$1"
  local local_path="$2"
  local remote_path="$3"
  cloudlab_scp_as_to "$NOFDB_EVAL_USER" "$host" "$local_path" "$remote_path"
}

cloudlab_scp_root_to() {
  local host="$1"
  local local_path="$2"
  local remote_path="$3"
  cloudlab_scp_as_to root "$host" "$local_path" "$remote_path"
}

cloudlab_tar_dir_to_remote() {
  local host="$1"
  local local_dir="$2"
  local remote_dir="$3"
  shift 3
  local -a tar_excludes=("$@")
  local -a tar_args=(--format ustar)
  local exclude
  for exclude in "${tar_excludes[@]}"; do
    tar_args+=(--exclude="$exclude")
  done
  cloudlab_ssh_bash "$host" "rm -rf $(cloudlab_q "$remote_dir"); mkdir -p $(cloudlab_q "$remote_dir")"
  cloudlab_ssh_opts_array
  COPYFILE_DISABLE=1 tar "${tar_args[@]}" -C "$local_dir" -cf - . \
    | ssh "${CLOUDLAB_SSH_OPTS_ARR[@]}" "$(cloudlab_ssh_target "$host")" "cd $(cloudlab_q "$remote_dir"); tar -xf -"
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

cloudlab_run_remote_stage_command() {
  local host="$1"
  local stage="$2"
  local label="$3"
  local command="$4"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
remote_stage=$(cloudlab_q "$remote_stage")
mkdir -p \"\$remote_stage\"
/usr/bin/time -p -o \"\$remote_stage/${label}.time\" \
  bash -lc $(cloudlab_q "$command") \
  > \"\$remote_stage/${label}.stdout.log\" 2> \"\$remote_stage/${label}.stderr.log\"
"
}

cloudlab_all_hosts() {
  printf '%s\n' "$NOFDB_EVAL_CLIENT"
  printf '%s\n' "${NOFDB_EVAL_SERVERS[@]}"
}

cloudlab_remote_git_submodules() {
  if [[ -n "${NOFDB_EVAL_REMOTE_GIT_SUBMODULES:-}" ]]; then
    printf '%s\n' "$NOFDB_EVAL_REMOTE_GIT_SUBMODULES"
  else
    printf '%s\n' "deps/brpc-nofdb deps/ycsb-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/depart-nofdb deps/rubbledb-nofdb"
  fi
}

cloudlab_update_remote_git_checkouts() {
  if cloudlab_bool_enabled "${NOFDB_EVAL_SKIP_REMOTE_GIT_PULL:-0}"; then
    cloudlab_log "diagnostic-only: skipping remote git pull because NOFDB_EVAL_SKIP_REMOTE_GIT_PULL=1"
    return 0
  fi

  local repo submodules host seen=""
  repo="$(cloudlab_remote_repo)"
  submodules="$(cloudlab_remote_git_submodules)"
  for host in $(cloudlab_all_hosts); do
    case " $seen " in
      *" $host "*)
        continue
        ;;
    esac
    seen+=" $host"
    cloudlab_log "update remote Git checkout on $host"
    cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
submodules=$(cloudlab_q "$submodules")
[[ -d \"\$repo/.git\" ]] || {
  echo \"remote repo is not a Git checkout: \$repo\" >&2
  echo \"evaluation code must be committed, pushed, and pulled remotely before running\" >&2
  exit 64
}
git config --global --add safe.directory \"\$repo\" || true
for submodule_path in \$submodules; do
  git config --global --add safe.directory \"\$repo/\$submodule_path\" || true
done
cd \"\$repo\"
checkout_uid=\"\$(id -u)\"
checkout_gid=\"\$(id -g)\"
for repair_path in \
  \"\$repo/data/evaluation\" \
  \"\$repo/plot/evaluation\" \
  \"\$repo/doc/evaluation\"; do
  [[ -e \"\$repair_path\" ]] || continue
  if command -v sudo >/dev/null 2>&1; then
    sudo -n chown -R \"\$checkout_uid:\$checkout_gid\" \"\$repair_path\" 2>/dev/null || true
  else
    chown -R \"\$checkout_uid:\$checkout_gid\" \"\$repair_path\" 2>/dev/null || true
  fi
done
askpass=\"\"
if [[ -e \"\$repo/setup/.github_token\" && ! -r \"\$repo/setup/.github_token\" ]]; then
  echo \"GitHub token exists but is not readable by \$(id -un): \$repo/setup/.github_token\" >&2
  exit 65
fi
if [[ -r \"\$repo/setup/.github_token\" ]]; then
  askpass=\"/tmp/nofdb_git_askpass_\$\$.sh\"
  cat > \"\$askpass\" <<'EOF'
#!/usr/bin/env bash
case \"\$1\" in
  *Username*) printf '%s\n' 'x-access-token' ;;
  *) cat \"\$NOFDB_GIT_TOKEN_FILE\" ;;
esac
EOF
  chmod 700 \"\$askpass\"
  export NOFDB_GIT_TOKEN_FILE=\"\$repo/setup/.github_token\"
  export GIT_ASKPASS=\"\$askpass\"
  export GIT_TERMINAL_PROMPT=0
  trap '[[ -z \"\$askpass\" ]] || rm -f \"\$askpass\"' EXIT
fi
git fetch
if [[ -n \"\$(git status --porcelain --untracked-files=no)\" ]]; then
  git stash push -m \"pre-evaluation-git-pull-\$(date +%Y%m%d%H%M%S)\"
fi
conflict_backup=\"\"
while IFS= read -r untracked_path; do
  if git cat-file -e \"FETCH_HEAD:\$untracked_path\" 2>/dev/null; then
    if [[ -z \"\$conflict_backup\" ]]; then
      conflict_backup=\"\$repo/.nofdb_git_conflict_backup/\$(date +%Y%m%d%H%M%S)-\$\$\"
      mkdir -p \"\$conflict_backup\"
    fi
    mkdir -p \"\$conflict_backup/\$(dirname \"\$untracked_path\")\"
    mv \"\$untracked_path\" \"\$conflict_backup/\$untracked_path\"
    echo \"moved conflicting untracked path before git pull: \$untracked_path -> \$conflict_backup/\$untracked_path\"
  fi
done < <(git ls-files --others --exclude-standard)
git pull --ff-only
if [[ -n \"\$submodules\" ]]; then
  git submodule sync \$submodules
  for submodule_path in \$submodules; do
    if git -C \"\$submodule_path\" rev-parse --git-dir >/dev/null 2>&1; then
      git -C \"\$submodule_path\" config --global --add safe.directory \"\$repo/\$submodule_path\" || true
      if [[ -n \"\$(git -C \"\$submodule_path\" status --porcelain --untracked-files=no)\" ]]; then
        git -C \"\$submodule_path\" stash push -m \"pre-evaluation-submodule-update-\$(date +%Y%m%d%H%M%S)\"
      fi
    fi
  done
  git submodule update --init \$submodules
  git submodule status \$submodules
fi
git status --short
"
  done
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

cloudlab_data_device_for_host() {
  local host="$1"
  local fallback="${2:-}"
  local configured="${NOFDB_EVAL_DATA_DEVICE:-}"
  local value=""
  local idx

  if [[ -n "$configured" && "$configured" != "per-node" ]]; then
    value="$configured"
  else
    if idx="$(cloudlab_node_index_for_host "$host")" &&
       declare -p NOFDB_EVAL_NODE_DATA_DEVICES >/dev/null 2>&1; then
      eval "value=\"\${NOFDB_EVAL_NODE_DATA_DEVICES[$idx]:-}\""
    fi
    if [[ -z "$value" && "$configured" == "per-node" ]]; then
      cloudlab_fail "NOFDB_EVAL_DATA_DEVICE=per-node but no data-device map exists for host $host"
    fi
    value="${value:-$fallback}"
  fi

  [[ -n "$value" ]] || cloudlab_fail "missing data device for host $host"
  [[ "$value" == /dev/* ]] || cloudlab_fail "data device for host $host must be an absolute /dev path, got: $value"
  printf '%s\n' "$value"
}

cloudlab_data_bdf_for_host() {
  local host="$1"
  local fallback="${2:-}"
  local configured="${NOFDB_EVAL_DATA_SSD_BDF:-${NOFDB_EVAL_TARGET_SSD_BDF:-}}"
  local value=""
  local idx

  if [[ -n "$configured" && "$configured" != "per-node" ]]; then
    value="$configured"
  else
    if idx="$(cloudlab_node_index_for_host "$host")" &&
       declare -p NOFDB_EVAL_NODE_DATA_BDFS >/dev/null 2>&1; then
      eval "value=\"\${NOFDB_EVAL_NODE_DATA_BDFS[$idx]:-}\""
    fi
    value="${value:-$fallback}"
  fi

  [[ -n "$value" ]] || cloudlab_fail "missing data BDF for host $host"
  [[ "$value" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\.[0-7]$ ]] ||
    cloudlab_fail "data BDF for host $host is invalid: $value"
  printf '%s\n' "$value"
}

cloudlab_current_data_device_for_host() {
  local host="$1"
  local configured_device
  local data_bdf
  configured_device="$(cloudlab_data_device_for_host "$host")"
  data_bdf="$(cloudlab_data_bdf_for_host "$host")"

  cloudlab_ssh_bash "$host" "
set -euo pipefail
configured_device=$(cloudlab_q "$configured_device")
data_bdf=$(cloudlab_q "$data_bdf")

link=\"\$(find /dev/disk/by-path -maxdepth 1 -name \"pci-\${data_bdf}-nvme-*\" ! -name \"*-part*\" -print -quit 2>/dev/null || true)\"
if [[ -n \"\$link\" ]]; then
  block=\"\$(readlink -f \"\$link\")\"
elif [[ -b \"\$configured_device\" ]]; then
  block=\"\$(readlink -f \"\$configured_device\")\"
else
  echo \"failed to resolve current data device for BDF \$data_bdf (configured \$configured_device)\" >&2
  exit 66
fi
[[ -b \"\$block\" ]] || {
  echo \"resolved data device is not a block device: bdf=\$data_bdf link=\$link block=\$block\" >&2
  exit 67
}
printf '%s\n' \"\$block\"

"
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

cloudlab_ycsb_workload_profile() {
  local workload="$1"
  local read_name="$2"
  local update_name="$3"
  local insert_name="$4"
  local scan_name="$5"
  local rmw_name="$6"
  local dist_name="$7"

  local profile_read_prop profile_update_prop profile_insert_prop profile_scan_prop profile_rmw_prop profile_request_dist
  case "$workload" in
    load|workloada|a)
      profile_read_prop=0.5
      profile_update_prop=0.5
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    workloadb|b)
      profile_read_prop=0.95
      profile_update_prop=0.05
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    random_read)
      profile_read_prop=1
      profile_update_prop=0
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=uniform
      ;;
    workloadc|c)
      profile_read_prop=1
      profile_update_prop=0
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    workloadd|d)
      profile_read_prop=0.95
      profile_update_prop=0
      profile_insert_prop=0.05
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=latest
      ;;
    workloadf|f)
      profile_read_prop=0.5
      profile_update_prop=0
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0.5
      profile_request_dist=zipfian
      ;;
    random_write)
      profile_read_prop=0
      profile_update_prop=1
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=uniform
      ;;
    workloadg|g)
      profile_read_prop=0
      profile_update_prop=1
      profile_insert_prop=0
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    workloadh|h)
      profile_read_prop=0
      profile_update_prop=0
      profile_insert_prop=1
      profile_scan_prop=0
      profile_rmw_prop=0
      profile_request_dist=zipfian
      ;;
    *)
      cloudlab_fail "unknown YCSB workload profile: $workload"
      ;;
  esac

  printf -v "$read_name" '%s' "$profile_read_prop"
  printf -v "$update_name" '%s' "$profile_update_prop"
  printf -v "$insert_name" '%s' "$profile_insert_prop"
  printf -v "$scan_name" '%s' "$profile_scan_prop"
  printf -v "$rmw_name" '%s' "$profile_rmw_prop"
  printf -v "$dist_name" '%s' "$profile_request_dist"
}

cloudlab_ycsb_workload_is_mixed() {
  local workload="$1"
  case "$workload" in
    workloada|a|workloadb|b|workloadd|d|workloadf|f)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

cloudlab_prepare_stage() {
  local stage="$1"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local host
  for host in $(cloudlab_all_hosts); do
    cloudlab_ssh_bash "$host" "mkdir -p '$remote_stage'"
  done
}

cloudlab_kill_nofdb() {
  local host
  for host in "${NOFDB_EVAL_SERVERS[@]}"; do
    cloudlab_ssh_bash "$host" "pkill -f '[n]ofdb' || true"
  done
}

cloudlab_kill_ycsb() {
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "pkill -f '[y]csb' || true"
}

cloudlab_collect_stage_outputs() {
  local stage="$1"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"

  local host
  for host in $(cloudlab_all_hosts); do
    if cloudlab_ssh_bash "$host" "[[ -d '$remote_stage' ]]"; then
      cloudlab_scp_from "$host" "$remote_stage/" "$local_stage/$host"
    fi
  done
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

cloudlab_dispatch_command_entry() {
  local stage="$1"
  local entry="$2"
  local target="${entry%%::*}"
  local command="${entry#*::}"

  if [[ "$target" == "$entry" ]]; then
    target="client"
    command="$entry"
  fi

  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  command="export NOFDB_EVAL_REMOTE_STAGE_DIR='$remote_stage'; $command"

  case "$target" in
    client)
      cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "$command"
      ;;
    server*)
      local idx="${target#server}"
      if [[ -z "$idx" || "$idx" == "$target" ]]; then
        cloudlab_fail "invalid command target '$target'; use client, server0, server1, or all_servers"
      fi
      cloudlab_ssh_bash "${NOFDB_EVAL_SERVERS[$idx]}" "$command"
      ;;
    all_servers)
      local server
      for server in "${NOFDB_EVAL_SERVERS[@]}"; do
        cloudlab_ssh_bash "$server" "$command"
      done
      ;;
    *)
      cloudlab_fail "unknown command target '$target'"
      ;;
  esac
}

cloudlab_run_configured_commands() {
  local stage="$1"
  local var_name="$2"
  cloudlab_require_core_config
  cloudlab_prepare_stage "$stage"

  if ! declare -p "$var_name" >/dev/null 2>&1; then
    cloudlab_fail "$var_name is not configured. Add command entries such as 'client::<command>' to the experiment config."
  fi

  local decl
  decl="$(declare -p "$var_name")"
  if [[ "$decl" == declare\ -a* || "$decl" == declare\ -ax* ]]; then
    local count
    eval "count=\"\${#${var_name}[@]}\""
    if [[ "$count" -eq 0 ]]; then
      cloudlab_fail "$var_name is empty"
    fi
    local i=0
    while [[ "$i" -lt "$count" ]]; do
      local entry
      eval "entry=\"\${${var_name}[$i]}\""
      cloudlab_dispatch_command_entry "$stage" "$entry"
      i=$((i + 1))
    done
  else
    local entry
    eval "entry=\"\${${var_name}}\""
    [[ -n "$entry" ]] || cloudlab_fail "$var_name is empty"
    cloudlab_dispatch_command_entry "$stage" "$entry"
  fi

  cloudlab_collect_stage_outputs "$stage"
}

cloudlab_run_fio_matrix() {
  local stage="$1"
  cloudlab_require_core_config
  cloudlab_prepare_stage "$stage"

  local -a fio_configs fio_threads
  cloudlab_set_array_from_config fio_configs NOFDB_EVAL_FIO_CONFIGS spdk_nof_rdma spdk_nof_tcp
  cloudlab_set_array_from_config fio_threads NOFDB_EVAL_THREAD_SWEEP 1 2 3 4 5 6 7 8

  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local local_fio_dir="$NOFDB_EVAL_TEST_DIR/fio_config"
  local duration
  duration="$(cloudlab_scalar NOFDB_EVAL_FIO_RUNTIME_SECONDS 60)"

  local config_name
  for config_name in "${fio_configs[@]}"; do
    local local_config="$local_fio_dir/${config_name}.fio"
    if [[ ! -f "$local_config" ]]; then
      cloudlab_fail "fio config not found: $local_config"
    fi
    cloudlab_scp_to "$NOFDB_EVAL_CLIENT" "$local_config" "$remote_stage/fio_config/${config_name}.fio"

    local threads
    for threads in "${fio_threads[@]}"; do
      cloudlab_log "fio $config_name threads=$threads"
      cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" \
        "cd '$remote_stage' && fio --runtime='$duration' --numjobs='$threads' --output='$remote_stage/fio-${config_name}-threads_${threads}.log' '$remote_stage/fio_config/${config_name}.fio'"
    done
  done

  cloudlab_collect_stage_outputs "$stage"
}

cloudlab_block_protocol_var_suffix() {
  printf '%s' "$1" | tr '[:lower:]-' '[:upper:]_'
}

cloudlab_block_protocol_transport() {
  case "$1" in
    spdk_nof_rdma)
      printf 'RDMA\n'
      ;;
    spdk_nof_tcp)
      printf 'TCP\n'
      ;;
    *)
      printf '\n'
      ;;
  esac
}

cloudlab_block_is_spdk_protocol() {
  [[ "$1" == spdk_* ]]
}

cloudlab_block_unique_hosts() {
  local -a seen=()
  local pair protocol client target target_ip client_device target_device host exists

  for pair in "${NOFDB_EVAL_BLOCK_PROTOCOL_PAIRS[@]}"; do
    IFS='|' read -r protocol client target target_ip client_device target_device <<< "$pair"
    for host in "$client" "$target"; do
      [[ -n "$host" ]] || continue
      exists=0
      if [[ "${#seen[@]}" -gt 0 ]]; then
        local seen_host
        for seen_host in "${seen[@]}"; do
          if [[ "$seen_host" == "$host" ]]; then
            exists=1
            break
          fi
        done
      fi
      if [[ "$exists" -eq 0 ]]; then
        seen+=("$host")
        printf '%s\n' "$host"
      fi
    done
  done
}

cloudlab_require_block_protocol_config() {
  cloudlab_require_var NOFDB_EVAL_USER
  cloudlab_require_var NOFDB_EVAL_HOME
  cloudlab_require_var NOFDB_EVAL_OUTPUT_ROOT
  cloudlab_require_var NOFDB_EVAL_DATA_ROOT
  cloudlab_require_array NOFDB_EVAL_BLOCK_PROTOCOL_PAIRS
}

cloudlab_prepare_block_stage() {
  local stage="$1"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local host
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "mkdir -p $(cloudlab_q "$remote_stage")"
  done < <(cloudlab_block_unique_hosts)
}

cloudlab_collect_block_stage_outputs() {
  local stage="$1"
  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"

  local host
  while IFS= read -r host; do
    if cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$remote_stage") ]]"; then
      cloudlab_scp_from "$host" "$remote_stage/" "$local_stage/$host"
    fi
  done < <(cloudlab_block_unique_hosts)
}

cloudlab_block_pair_env_exports() {
  local protocol="$1"
  local pair_index="$2"
  local client="$3"
  local target="$4"
  local target_ip="$5"
  local client_device="$6"
  local target_device="$7"
  local remote_stage="$8"
  local remote_pair="$9"

  printf 'export NOFDB_BLOCK_PROTOCOL=%q; ' "$protocol"
  printf 'export NOFDB_BLOCK_PAIR_INDEX=%q; ' "$pair_index"
  printf 'export NOFDB_BLOCK_CLIENT_HOST=%q; ' "$client"
  printf 'export NOFDB_BLOCK_TARGET_HOST=%q; ' "$target"
  printf 'export NOFDB_BLOCK_TARGET_IP=%q; ' "$target_ip"
  printf 'export NOFDB_BLOCK_CLIENT_DEVICE=%q; ' "$client_device"
  printf 'export NOFDB_BLOCK_TARGET_DEVICE=%q; ' "$target_device"
  printf 'export NOFDB_BLOCK_REMOTE_STAGE_DIR=%q; ' "$remote_stage"
  printf 'export NOFDB_BLOCK_REMOTE_PAIR_DIR=%q; ' "$remote_pair"
  printf 'export NOFDB_EVAL_REMOTE_REPO=%q; ' "$(cloudlab_remote_repo)"
  printf 'export NOFDB_EVAL_BLOCK_TARGET_PORT=%q; ' "$(cloudlab_scalar NOFDB_EVAL_BLOCK_TARGET_PORT 4420)"
  printf 'export NOFDB_EVAL_COMMON_CLEANUP_SH=%q; ' "$(cloudlab_scalar NOFDB_EVAL_COMMON_CLEANUP_SH "$(cloudlab_remote_repo)/setup/evaluation/common_cleanup.sh")"
  printf 'export NOFDB_EVAL_SPDK_ROOT=%q; ' "$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")"
  printf 'export NOFDB_EVAL_SPDK_COMMON_SH=%q; ' "$(cloudlab_scalar NOFDB_EVAL_SPDK_COMMON_SH "$(cloudlab_remote_repo)/setup/evaluation/spdk/spdk_common.sh")"
  printf 'export NOFDB_EVAL_SPDK_TARGET_DEVICE=%q; ' "$(cloudlab_scalar NOFDB_EVAL_SPDK_TARGET_DEVICE "${target_device:-}")"
  printf 'export NOFDB_EVAL_SPDK_TARGET_BDF=%q; ' "$(cloudlab_scalar NOFDB_EVAL_SPDK_TARGET_BDF "")"
  printf 'export NOFDB_EVAL_SPDK_FORMAT_TARGET_BEFORE_SETUP=%q; ' "$(cloudlab_scalar NOFDB_EVAL_SPDK_FORMAT_TARGET_BEFORE_SETUP 1)"
}

cloudlab_block_setup_command() {
  local scope="$1"
  local protocol="$2"
  local suffix
  suffix="$(cloudlab_block_protocol_var_suffix "$protocol")"
  local var_name="NOFDB_EVAL_BLOCK_${scope}_SETUP_${suffix}"
  local command
  eval "command=\"\${${var_name}:-}\""
  printf '%s\n' "$command"
}

cloudlab_block_optional_cleanup_command() {
  local scope="$1"
  local var_name="NOFDB_EVAL_BLOCK_${scope}_CLEANUP_COMMAND"
  local command
  eval "command=\"\${${var_name}:-}\""
  printf '%s\n' "$command"
}

cloudlab_run_block_protocol_setup() {
  local stage="$1"
  local pair_index="$2"
  local protocol="$3"
  local client="$4"
  local target="$5"
  local target_ip="$6"
  local client_device="$7"
  local target_device="$8"

  local remote_stage
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local remote_pair="$remote_stage/$protocol"
  local client_dir="$remote_pair/client"
  local target_dir="$remote_pair/target"
  local env_cmd
  env_cmd="$(cloudlab_block_pair_env_exports "$protocol" "$pair_index" "$client" "$target" "$target_ip" "$client_device" "$target_device" "$remote_stage" "$remote_pair")"

  cloudlab_ssh_bash "$client" "mkdir -p $(cloudlab_q "$client_dir") $(cloudlab_q "$client_dir/fio_config")"
  cloudlab_ssh_bash "$target" "mkdir -p $(cloudlab_q "$target_dir")"

  local pair_env
  pair_env="protocol=$protocol
pair_index=$pair_index
client=$client
target=$target
target_ip=$target_ip
client_device=$client_device
target_device=$target_device
run_id=$NOFDB_EVAL_RUN_ID
"
  local q_pair_env
  q_pair_env="$(cloudlab_q "$remote_pair/pair.env")"
  cloudlab_ssh_bash "$client" "cat > $q_pair_env <<'EOF'
$pair_env
EOF"
  cloudlab_ssh_bash "$target" "cat > $q_pair_env <<'EOF'
$pair_env
EOF"

  local skip_setup
  skip_setup="$(cloudlab_scalar NOFDB_EVAL_BLOCK_SKIP_PROTOCOL_SETUP 0)"
  if [[ "$skip_setup" == "1" ]]; then
    cloudlab_log "$protocol setup skipped by config"
    return 0
  fi

  local target_cleanup client_cleanup target_setup client_setup
  target_cleanup="$(cloudlab_block_optional_cleanup_command TARGET)"
  client_cleanup="$(cloudlab_block_optional_cleanup_command CLIENT)"
  target_setup="$(cloudlab_block_setup_command TARGET "$protocol")"
  client_setup="$(cloudlab_block_setup_command CLIENT "$protocol")"

  if [[ -z "$target_setup" ]]; then
    cloudlab_fail "missing target setup command for $protocol"
  fi
  if [[ -z "$client_setup" ]]; then
    cloudlab_fail "missing client setup command for $protocol"
  fi

  if [[ -n "$target_cleanup" ]]; then
    cloudlab_ssh_bash "$target" "$env_cmd ( $target_cleanup ) > $(cloudlab_q "$target_dir/cleanup.log") 2>&1"
  fi
  if [[ -n "$client_cleanup" ]]; then
    cloudlab_ssh_bash "$client" "$env_cmd ( $client_cleanup ) > $(cloudlab_q "$client_dir/cleanup.log") 2>&1"
  fi

  cloudlab_log "$protocol target setup on $target"
  cloudlab_ssh_bash "$target" "$env_cmd ( $target_setup ) > $(cloudlab_q "$target_dir/setup.log") 2>&1"
  cloudlab_log "$protocol client setup on $client"
  cloudlab_ssh_bash "$client" "$env_cmd ( $client_setup ) > $(cloudlab_q "$client_dir/setup.log") 2>&1"
}

cloudlab_fio_filename_for_protocol() {
  local protocol="$1"
  local target_ip="$2"
  local client_device="$3"
  local transport
  transport="$(cloudlab_block_protocol_transport "$protocol")"

  if [[ -n "$transport" ]]; then
    local port
    port="$(cloudlab_scalar NOFDB_EVAL_BLOCK_TARGET_PORT 4420)"
    printf 'trtype=%s adrfam=IPv4 traddr=%s trsvcid=%s ns=1\n' "$transport" "$target_ip" "$port"
  else
    printf '%s\n' "$client_device"
  fi
}

cloudlab_remote_cpu_monitor_complete() {
  local host="$1"
  local cpu_csv="$2"
  local monitor_log="$3"
  local duration="$4"
  local expected_lines
  expected_lines=$((duration + 1))

  cloudlab_ssh_bash "$host" \
    "test -s $(cloudlab_q "$cpu_csv") && grep -q '^finished_at=' $(cloudlab_q "$monitor_log") && awk 'END { exit (NR >= $expected_lines ? 0 : 1) }' $(cloudlab_q "$cpu_csv")"
}

cloudlab_try_remote_cpu_monitor_complete() {
  local host="$1"
  local cpu_csv="$2"
  local monitor_log="$3"
  local duration="$4"

  local check_pid elapsed rc
  cloudlab_remote_cpu_monitor_complete "$host" "$cpu_csv" "$monitor_log" "$duration" &
  check_pid=$!
  elapsed=0
  while kill -0 "$check_pid" >/dev/null 2>&1; do
    if [[ "$elapsed" -ge 20 ]]; then
      kill "$check_pid" >/dev/null 2>&1 || true
      wait "$check_pid" >/dev/null 2>&1 || true
      return 1
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done
  wait "$check_pid"
  rc=$?
  return "$rc"
}

cloudlab_signal_local_process_tree() {
  local signal="$1"
  local root_pid="$2"
  local include_root="${3:-1}"
  local child

  for child in $(pgrep -P "$root_pid" 2>/dev/null || true); do
    cloudlab_signal_local_process_tree "$signal" "$child" 1
  done
  if [[ "$include_root" == "1" ]]; then
    kill "-$signal" "$root_pid" >/dev/null 2>&1 || true
  fi
}

cloudlab_stop_background_remote_command() {
  local root_pid="$1"

  cloudlab_signal_local_process_tree TERM "$root_pid" 0
  sleep 1
  if ps -p "$root_pid" >/dev/null 2>&1; then
    cloudlab_signal_local_process_tree TERM "$root_pid" 1
    sleep 1
  fi
  if ps -p "$root_pid" >/dev/null 2>&1; then
    cloudlab_signal_local_process_tree KILL "$root_pid" 1
  fi
  wait "$root_pid" >/dev/null 2>&1 || true
}

cloudlab_wait_cpu_monitor() {
  local monitor_pid="$1"
  local host="$2"
  local cpu_csv="$3"
  local monitor_log="$4"
  local duration="$5"

  local grace deadline elapsed status rc
  grace="$(cloudlab_scalar NOFDB_EVAL_REMOTE_COMMAND_GRACE_SECONDS 30)"
  deadline=$((duration + grace))
  elapsed=0
  while true; do
    status="$(ps -p "$monitor_pid" -o stat= 2>/dev/null || true)"
    if [[ -z "$status" || "$status" == *Z* ]]; then
      wait "$monitor_pid"
      rc=$?
      return "$rc"
    fi

    if [[ "$elapsed" -ge "$deadline" ]]; then
      if cloudlab_try_remote_cpu_monitor_complete "$host" "$cpu_csv" "$monitor_log" "$duration"; then
        cloudlab_log "CPU monitor SSH did not exit, but remote samples are complete: $cpu_csv"
        cloudlab_stop_background_remote_command "$monitor_pid"
        return 0
      fi
      wait "$monitor_pid"
      rc=$?
      return "$rc"
    fi

    sleep 1
    elapsed=$((elapsed + 1))
  done
}

cloudlab_remote_fio_complete() {
  local host="$1"
  local fio_json="$2"

  cloudlab_ssh_bash "$host" \
    "test -s $(cloudlab_q "$fio_json") && grep -q '\"jobs\"' $(cloudlab_q "$fio_json") && grep -q '\"jobname\"' $(cloudlab_q "$fio_json")"
}

cloudlab_try_remote_fio_complete() {
  local host="$1"
  local fio_json="$2"

  local check_pid elapsed rc
  cloudlab_remote_fio_complete "$host" "$fio_json" &
  check_pid=$!
  elapsed=0
  while kill -0 "$check_pid" >/dev/null 2>&1; do
    if [[ "$elapsed" -ge 20 ]]; then
      kill "$check_pid" >/dev/null 2>&1 || true
      wait "$check_pid" >/dev/null 2>&1 || true
      return 1
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done
  wait "$check_pid"
  rc=$?
  return "$rc"
}

cloudlab_wait_fio_command() {
  local fio_pid="$1"
  local host="$2"
  local fio_json="$3"
  local duration="$4"

  local grace deadline elapsed status rc
  grace="$(cloudlab_scalar NOFDB_EVAL_REMOTE_COMMAND_GRACE_SECONDS 30)"
  deadline=$((duration + grace))
  elapsed=0
  while true; do
    status="$(ps -p "$fio_pid" -o stat= 2>/dev/null || true)"
    if [[ -z "$status" || "$status" == *Z* ]]; then
      wait "$fio_pid"
      rc=$?
      return "$rc"
    fi

    if [[ "$elapsed" -ge "$deadline" ]]; then
      if cloudlab_try_remote_fio_complete "$host" "$fio_json"; then
        cloudlab_log "fio SSH did not exit, but remote JSON is complete: $fio_json"
        cloudlab_stop_background_remote_command "$fio_pid"
        return 0
      fi
      wait "$fio_pid"
      rc=$?
      return "$rc"
    fi

    sleep 1
    elapsed=$((elapsed + 1))
  done
}

cloudlab_run_fio_protocol_round() {
  local stage="$1"
  local protocol="$2"
  local client="$3"
  local target="$4"
  local target_ip="$5"
  local client_device="$6"
  local bs="$7"
  local threads="$8"

  local remote_stage remote_pair client_dir target_dir round
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  remote_pair="$remote_stage/$protocol"
  client_dir="$remote_pair/client"
  target_dir="$remote_pair/target"
  round="fio-${protocol}-bs_${bs}-threads_${threads}"

  local local_config local_monitor local_common_monitor
  local_config="$NOFDB_EVAL_TEST_DIR/fio_config/${protocol}.fio"
  local_monitor="$NOFDB_EVAL_TEST_DIR/cpu_mon/${protocol}.sh"
  local_common_monitor="$NOFDB_EVAL_TEST_DIR/cpu_mon/common_cpu_monitor.sh"
  [[ -f "$local_config" ]] || cloudlab_fail "fio config not found: $local_config"
  [[ -f "$local_monitor" ]] || cloudlab_fail "CPU monitor not found: $local_monitor"
  [[ -f "$local_common_monitor" ]] || cloudlab_fail "common CPU monitor not found: $local_common_monitor"

  local remote_template remote_config remote_monitor remote_common_monitor
  remote_template="$client_dir/fio_config/${protocol}.template.fio"
  remote_config="$client_dir/fio_config/${round}.fio"
  remote_monitor="$target_dir/${protocol}.monitor.sh"
  remote_common_monitor="$target_dir/common_cpu_monitor.sh"
  cloudlab_scp_to "$client" "$local_config" "$remote_template"
  cloudlab_scp_to "$target" "$local_monitor" "$remote_monitor"
  cloudlab_scp_to "$target" "$local_common_monitor" "$remote_common_monitor"

  local fio_filename sed_expr
  fio_filename="$(cloudlab_fio_filename_for_protocol "$protocol" "$target_ip" "$client_device")"
  sed_expr="s#^filename=.*#filename=${fio_filename}#"
  cloudlab_ssh_bash "$client" \
    "cp $(cloudlab_q "$remote_template") $(cloudlab_q "$remote_config") && sed -i -E $(cloudlab_q "$sed_expr") $(cloudlab_q "$remote_config")"

  local duration warmup
  duration="$(cloudlab_scalar NOFDB_EVAL_FIO_RUNTIME_SECONDS 60)"
  warmup="$(cloudlab_scalar NOFDB_EVAL_FIO_MONITOR_WARMUP_SECONDS 1)"

  local cpu_csv monitor_log fio_json stdout_log
  cpu_csv="$target_dir/cpu-${protocol}-bs_${bs}-threads_${threads}.csv"
  monitor_log="$target_dir/cpu-${protocol}-bs_${bs}-threads_${threads}.log"
  fio_json="$client_dir/${round}.json"
  stdout_log="$client_dir/${round}.stdout.log"

  cloudlab_log "$protocol bs=$bs threads=$threads"
  cloudlab_ssh_bash "$target" \
    "timeout $((duration + 15)) bash $(cloudlab_q "$remote_monitor") $(cloudlab_q "$cpu_csv") $(cloudlab_q "$duration") > $(cloudlab_q "$monitor_log") 2>&1" &
  local monitor_pid=$!

  sleep "$warmup"

  local fio_binary fio_command extra_args
  if cloudlab_block_is_spdk_protocol "$protocol"; then
    local spdk_root spdk_preload spdk_ld_library_path
    spdk_root="$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")"
    spdk_preload="$(cloudlab_scalar NOFDB_EVAL_SPDK_FIO_PRELOAD "${spdk_root}/build/fio/spdk_nvme")"
    spdk_ld_library_path="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:/usr/local/lib"
    fio_binary="$(cloudlab_scalar NOFDB_EVAL_SPDK_FIO_BINARY "${NOFDB_EVAL_HOME}/fio-fio-3.37/fio")"
    extra_args="$(cloudlab_scalar NOFDB_EVAL_SPDK_FIO_EXTRA_ARGS "")"
    fio_command="sudo env LD_LIBRARY_PATH=$(cloudlab_q "$spdk_ld_library_path") LD_PRELOAD=$(cloudlab_q "$spdk_preload") $(cloudlab_q "$fio_binary")"
  else
    fio_binary="$(cloudlab_scalar NOFDB_EVAL_FIO_BINARY fio)"
    extra_args="$(cloudlab_scalar NOFDB_EVAL_FIO_EXTRA_ARGS "")"
    fio_command="sudo $(cloudlab_q "$fio_binary")"
  fi

  set +e
  cloudlab_ssh_bash "$client" \
    "cd $(cloudlab_q "$client_dir") && $fio_command $(cloudlab_q "$remote_config") --numjobs=$(cloudlab_q "$threads") --bs=$(cloudlab_q "$bs") --runtime=$(cloudlab_q "${duration}s") --output=$(cloudlab_q "$fio_json") --output-format=json $extra_args > $(cloudlab_q "$stdout_log") 2>&1" &
  local fio_pid=$!
  cloudlab_wait_fio_command "$fio_pid" "$client" "$fio_json" "$duration"
  local fio_rc=$?
  cloudlab_wait_cpu_monitor "$monitor_pid" "$target" "$cpu_csv" "$monitor_log" "$duration"
  local monitor_rc=$?
  set -e

  if [[ "$fio_rc" -ne 0 ]]; then
    cloudlab_fail "$protocol fio failed for bs=$bs threads=$threads"
  fi
  if [[ "$monitor_rc" -ne 0 ]]; then
    cloudlab_fail "$protocol CPU monitor failed for bs=$bs threads=$threads"
  fi
}

cloudlab_run_fio_protocol_pair() {
  local stage="$1"
  local pair_index="$2"
  local pair="$3"

  local protocol client target target_ip client_device target_device
  IFS='|' read -r protocol client target target_ip client_device target_device <<< "$pair"
  if [[ -z "$protocol" || -z "$client" || -z "$target" || -z "$target_ip" || -z "$client_device" ]]; then
    cloudlab_fail "invalid protocol pair entry: $pair"
  fi

  if cloudlab_is_placeholder "$client" || cloudlab_is_placeholder "$target" || cloudlab_is_placeholder "$target_ip"; then
    cloudlab_fail "protocol pair contains placeholder: $pair"
  fi
  cloudlab_require_internal_test_ip "$target_ip" "$protocol target_ip"

  cloudlab_run_block_protocol_setup "$stage" "$pair_index" "$protocol" "$client" "$target" "$target_ip" "$client_device" "${target_device:-}"

  local -a block_sizes fio_threads
  cloudlab_set_array_from_config block_sizes NOFDB_EVAL_BLOCK_SIZES 4k
  cloudlab_fio_threads_for_pair fio_threads "$pair_index"
  cloudlab_log "$protocol pair${pair_index} threads=${fio_threads[*]}"

  local bs threads
  for bs in "${block_sizes[@]}"; do
    for threads in "${fio_threads[@]}"; do
      cloudlab_run_fio_protocol_round "$stage" "$protocol" "$client" "$target" "$target_ip" "$client_device" "$bs" "$threads"
      local round_pause
      round_pause="$(cloudlab_scalar NOFDB_EVAL_FIO_ROUND_PAUSE_SECONDS 10)"
      sleep "$round_pause"
    done
  done
}

cloudlab_fio_threads_for_pair() {
  local dest="$1"
  local pair_index="$2"

  if declare -p NOFDB_EVAL_BLOCK_PAIR_THREAD_ASSIGNMENTS >/dev/null 2>&1; then
    local key csv entry
    local pair_key="pair${pair_index}"
    local count
    eval "count=\"\${#NOFDB_EVAL_BLOCK_PAIR_THREAD_ASSIGNMENTS[@]}\""
    local i=0
    while [[ "$i" -lt "$count" ]]; do
      eval "entry=\"\${NOFDB_EVAL_BLOCK_PAIR_THREAD_ASSIGNMENTS[$i]}\""
      IFS='|' read -r key csv <<< "$entry"
      if [[ "$key" == "$pair_key" || "$key" == "$pair_index" ]]; then
        cloudlab_set_array_from_csv "$dest" "$csv"
        local assigned_count
        eval "assigned_count=\"\${#${dest}[@]}\""
        [[ "$assigned_count" -gt 0 ]] || cloudlab_fail "empty thread assignment for $pair_key"
        return 0
      fi
      i=$((i + 1))
    done
    cloudlab_fail "missing thread assignment for $pair_key"
  fi

  cloudlab_set_array_from_config "$dest" NOFDB_EVAL_THREAD_SWEEP 1 2 3 4 5 6 7 8
}

cloudlab_prepare_nofdb_cpu_monitor() {
  local stage="$1"
  local local_monitor="${NOFDB_EVAL_REPO_ROOT}/test/evaluation/common/process_cpu_monitor.sh"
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

cloudlab_run_fio_protocol_pairs() {
  local stage="$1"
  cloudlab_require_block_protocol_config
  cloudlab_prepare_block_stage "$stage"

  local -a pids=()
  local pair_index=0
  local pair
  for pair in "${NOFDB_EVAL_BLOCK_PROTOCOL_PAIRS[@]}"; do
    cloudlab_run_fio_protocol_pair "$stage" "$pair_index" "$pair" &
    pids+=("$!")
    pair_index=$((pair_index + 1))
  done

  local rc=0
  local pid
  for pid in "${pids[@]}"; do
    if ! wait "$pid"; then
      rc=1
    fi
  done

  cloudlab_collect_block_stage_outputs "$stage"
  if [[ "$rc" -ne 0 ]]; then
    cloudlab_fail "one or more fio protocol pairs failed"
  fi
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

  cloudlab_log "NoFDB round $round"
  cloudlab_kill_ycsb
  cloudlab_kill_nofdb
  cloudlab_optional_remote_command NOFDB_EVAL_PREPARE_NOF_COMMAND "$NOFDB_EVAL_CLIENT"
  if [[ "$cpu_monitor_enabled" -eq 1 ]]; then
    cloudlab_prepare_nofdb_cpu_monitor "$stage"
  fi

  local server_idx=0
  local server
  for server in "${NOFDB_EVAL_SERVERS[@]}"; do
    local server_ip ports db_path log_path extra_flags
    server_ip="$(cloudlab_server_ip "$server_idx")"
    ports="$(cloudlab_server_ports "$server_idx" "$server_threads")"
    db_path="$db_path_root/server_${server_idx}"
    log_path="$remote_stage/server_${server_idx}/${round}.log"
    extra_flags="$(cloudlab_scalar NOFDB_EVAL_NOFDB_SERVER_EXTRA_FLAGS "")"
    if [[ "$binary_name" == "nofdb_server_degrade" || "$binary_name" == */nofdb_server_degrade ]]; then
      extra_flags="$extra_flags --cpu_mask=$(cloudlab_scalar NOFDB_EVAL_CPU_MASK 0xF)"
    fi
    cloudlab_ssh_bash "$server" \
      "ulimit -HSn 999999; mkdir -p '$remote_stage/server_${server_idx}' '$db_path'; '$binary_path' --node_id='${server_idx}' --node_ip='$server_ip' --ports='$ports' --kvs_num='$kvs_num' --thread_num='$server_threads' --wal_buffer_size='$wal_buffer' --db_path='$db_path' --rdma_device='${NOFDB_EVAL_MLX_DEVICE:-}' $extra_flags > '$log_path' 2>&1 & echo \$! > '$remote_stage/server_${server_idx}/${round}.pid'"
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
    twitter_arg="-twitter_file '$twitter_file'"
  fi

  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" \
    "ulimit -HSn 999999; mkdir -p '$remote_stage/client'; '$ycsb_bin' -db nofdb -threads '$client_threads' $twitter_arg -P '$workload_file' -fieldlength '$field_length' -fieldcount '$field_count' -recordcount '$record_count' -operationcount '$operation_count' -rdma_device '${NOFDB_EVAL_MLX_DEVICE:-}' $ycsb_extra_args -exportfile '$export_log' > '$client_log' 2>&1"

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
  local binary_name="${2:-nofdb_server}"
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

cloudlab_run_nofdb_twitter_matrix() {
  local stage="$1"
  cloudlab_require_core_config
  cloudlab_prepare_stage "$stage"

  local -a traces client_threads server_threads kv_sizes retries
  cloudlab_set_array_from_config traces NOFDB_EVAL_TWITTER_TRACES cluster12 cluster15 cluster19 cluster27 cluster31
  cloudlab_set_array_from_config client_threads NOFDB_EVAL_CLIENT_THREAD_SWEEP "$(cloudlab_scalar NOFDB_EVAL_CLIENT_THREADS 32)"
  cloudlab_set_array_from_config server_threads NOFDB_EVAL_SERVER_THREAD_SWEEP "$(cloudlab_scalar NOFDB_EVAL_SERVER_THREADS 32)"
  cloudlab_set_array_from_config kv_sizes NOFDB_EVAL_KV_SIZES "$(cloudlab_scalar NOFDB_EVAL_KV_SIZE 1024)"
  cloudlab_set_array_from_config retries NOFDB_EVAL_RETRIES 1

  local record_count operation_count trace_root trace_suffix
  record_count="$(cloudlab_scalar NOFDB_EVAL_RECORD_COUNT 200000000)"
  operation_count="$(cloudlab_scalar NOFDB_EVAL_OPERATION_COUNT 200000000)"
  trace_root="$(cloudlab_scalar NOFDB_EVAL_TWITTER_TRACE_ROOT "${NOFDB_EVAL_DATA_ROOT}/twitter")"
  trace_suffix="$(cloudlab_scalar NOFDB_EVAL_TWITTER_TRACE_SUFFIX "")"

  local trace retry kv_size client_thread server_thread
  for retry in "${retries[@]}"; do
    for trace in "${traces[@]}"; do
      for kv_size in "${kv_sizes[@]}"; do
        for client_thread in "${client_threads[@]}"; do
          for server_thread in "${server_threads[@]}"; do
            cloudlab_run_nofdb_round "$stage" "nofdb_server" "$trace" "$kv_size" "$client_thread" "$server_thread" "$record_count" "$operation_count" "_try-${retry}" "${trace_root}/${trace}${trace_suffix}"
          done
        done
      done
    done
  done
  cloudlab_collect_stage_outputs "$stage"
}

cloudlab_run_fault_injection_matrix() {
  local stage="$1"
  cloudlab_require_core_config
  cloudlab_prepare_stage "$stage"

  local fault_after finish_after
  fault_after="$(cloudlab_scalar NOFDB_EVAL_FAULT_INJECTION_SECONDS 90)"
  finish_after="$(cloudlab_scalar NOFDB_EVAL_FAULT_OBSERVATION_SECONDS 800)"

  cloudlab_run_nofdb_ycsb_matrix "$stage" "nofdb_server_degrade" &
  local runner_pid=$!
  sleep "$fault_after"
  cloudlab_log "fault injection: stopping server0"
  cloudlab_ssh_bash "${NOFDB_EVAL_SERVERS[0]}" "pkill -f nofdb_server || true"
  sleep "$finish_after"
  cloudlab_kill_ycsb
  cloudlab_kill_nofdb
  wait "$runner_pid" || true
  cloudlab_collect_stage_outputs "$stage"
}

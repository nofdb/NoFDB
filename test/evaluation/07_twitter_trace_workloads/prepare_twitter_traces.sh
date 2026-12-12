#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"

CONFIG_PATH="${NOFDB_EVAL_TWITTER_PREPARE_CONFIG:-}"
TRACE_ROOT=""
MANIFEST_PATH=""
FORCE_DOWNLOAD=0
COUNT_LINES="${NOFDB_EVAL_TWITTER_PREPARE_COUNT_LINES:-0}"
COMPUTE_SHA256="${NOFDB_EVAL_TWITTER_PREPARE_SHA256:-0}"

usage() {
  cat <<'USAGE'
Usage: prepare_twitter_traces.sh [options]

Options:
  --config PATH       Source an Eval07 config before resolving trace knobs.
  --trace-root PATH   Override NOFDB_EVAL_TWITTER_TRACE_ROOT.
  --manifest PATH     Override local/remote preparation manifest path.
  --force             Re-download traces even when decompressed files exist.
  --count-lines       Record full line counts in the manifest.
  --sha256            Record sha256 checksums in the manifest.
  -h, --help          Show this help.

This script downloads Twitter sample100 traces once into a fixed trace root.
It is intentionally separate from smoke/formal runners.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --config)
      CONFIG_PATH="$2"
      shift 2
      ;;
    --trace-root)
      TRACE_ROOT="$2"
      shift 2
      ;;
    --manifest)
      MANIFEST_PATH="$2"
      shift 2
      ;;
    --force)
      FORCE_DOWNLOAD=1
      shift
      ;;
    --count-lines)
      COUNT_LINES=1
      shift
      ;;
    --sha256)
      COMPUTE_SHA256=1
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

default_data_root="$REPO_ROOT/data/evaluation/07_twitter_trace_workloads"
export NOFDB_EVAL_DATA_ROOT="${NOFDB_EVAL_DATA_ROOT:-$default_data_root}"

if [[ -z "$CONFIG_PATH" && -f "$SCRIPT_DIR/config.example" ]]; then
  CONFIG_PATH="$SCRIPT_DIR/config.example"
fi

if [[ -n "$CONFIG_PATH" ]]; then
  [[ -f "$CONFIG_PATH" ]] || { echo "missing config: $CONFIG_PATH" >&2; exit 2; }
  # shellcheck disable=SC1090
  source "$CONFIG_PATH"
fi

if [[ -z "$TRACE_ROOT" ]]; then
  TRACE_ROOT="${NOFDB_EVAL_TWITTER_TRACE_ROOT:-${NOFDB_EVAL_DATA_ROOT%/}/07_twitter_trace_workloads/inputs/twitter_traces/sample100}"
fi
if [[ -z "$MANIFEST_PATH" ]]; then
  MANIFEST_PATH="${NOFDB_EVAL_TWITTER_TRACE_MANIFEST:-${NOFDB_EVAL_DATA_ROOT%/}/inputs/twitter_trace_download_manifest.tsv}"
fi

if declare -p NOFDB_EVAL_TWITTER_TRACES >/dev/null 2>&1; then
  # shellcheck disable=SC2154
  traces=("${NOFDB_EVAL_TWITTER_TRACES[@]}")
elif [[ -n "${NOFDB_EVAL_TWITTER_TRACES_CSV:-}" ]]; then
  IFS=',' read -r -a traces <<< "$NOFDB_EVAL_TWITTER_TRACES_CSV"
elif [[ "${NOFDB_EVAL_TWITTER_MODE:-smoke}" == "smoke" ]] &&
     declare -p NOFDB_EVAL_TWITTER_SMOKE_TRACES >/dev/null 2>&1; then
  # shellcheck disable=SC2154
  traces=("${NOFDB_EVAL_TWITTER_SMOKE_TRACES[@]}")
elif [[ "${NOFDB_EVAL_TWITTER_MODE:-smoke}" == "formal" ]] &&
     declare -p NOFDB_EVAL_TWITTER_FORMAL_TRACES >/dev/null 2>&1; then
  # shellcheck disable=SC2154
  traces=("${NOFDB_EVAL_TWITTER_FORMAL_TRACES[@]}")
elif [[ "${NOFDB_EVAL_TWITTER_MODE:-smoke}" == "smoke" ]]; then
  traces=(
    cluster12.sort.sample100
  )
else
  traces=(
    cluster12.sort.sample100
    cluster15.sort.sample100
    cluster19.sort.sample100
    cluster27.sort.sample100
    cluster31.sort.sample100
  )
fi

base_url="${NOFDB_EVAL_TWITTER_TRACE_BASE_URL:-https://ftp.pdl.cmu.edu/pub/datasets/twemcacheWorkload/open_source/sample100/}"

ensure_zstd() {
  if command -v zstd >/dev/null 2>&1; then
    return 0
  fi
  if command -v apt-get >/dev/null 2>&1; then
    sudo apt-get update
    sudo apt-get install -y zstd
    return 0
  fi
  echo "zstd is required but not installed" >&2
  return 3
}

download_file() {
  local url="$1"
  local output="$2"
  local tries="${NOFDB_EVAL_TWITTER_DOWNLOAD_TRIES:-5}"
  local read_timeout="${NOFDB_EVAL_TWITTER_DOWNLOAD_READ_TIMEOUT_SECONDS:-60}"
  local connect_timeout="${NOFDB_EVAL_TWITTER_DOWNLOAD_CONNECT_TIMEOUT_SECONDS:-30}"
  if command -v wget >/dev/null 2>&1; then
    wget -c -nv \
      --tries="$tries" \
      --read-timeout="$read_timeout" \
      --timeout="$connect_timeout" \
      -O "$output" "$url"
  elif command -v curl >/dev/null 2>&1; then
    curl -fL --retry "$tries" \
      --connect-timeout "$connect_timeout" \
      -C - \
      "$url" -o "$output"
  else
    echo "wget or curl is required to download traces" >&2
    return 4
  fi
}

file_size() {
  local path="$1"
  wc -c < "$path" | tr -d '[:space:]'
}

line_count_or_empty() {
  local path="$1"
  if [[ "$COUNT_LINES" == "1" ]]; then
    wc -l < "$path" | tr -d '[:space:]'
  else
    printf ''
  fi
}

sha256_or_empty() {
  local path="$1"
  if [[ "$COMPUTE_SHA256" != "1" ]]; then
    printf ''
    return 0
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$path" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$path" | awk '{print $1}'
  else
    printf ''
  fi
}

ensure_zstd
mkdir -p "$TRACE_ROOT" "$(dirname "$MANIFEST_PATH")"

tmp_manifest="${MANIFEST_PATH}.tmp"
printf 'trace\tsource_url\tremote_path\tdownloaded_or_reused\tsize_bytes\tline_count\tsha256\tprepared_at\thost\n' > "$tmp_manifest"

host_name="$(hostname -f 2>/dev/null || hostname)"
prepared_at="$(date '+%Y-%m-%dT%H:%M:%S%z')"

for trace in "${traces[@]}"; do
  decompressed="$TRACE_ROOT/$trace"
  compressed="$TRACE_ROOT/${trace}.zst"
  url="${base_url%/}/${trace}.zst"
  status="reused"

  if [[ "$FORCE_DOWNLOAD" == "1" ]]; then
    rm -f "$decompressed" "$compressed"
  fi

  if [[ ! -s "$decompressed" ]]; then
    status="downloaded"
    tmp_decompressed="${decompressed}.tmp.$$"
    if [[ -s "$compressed" ]]; then
      echo "[twitter-trace] resuming $url"
    else
      echo "[twitter-trace] downloading $url"
    fi
    download_file "$url" "$compressed"
    echo "[twitter-trace] decompressing $compressed"
    rm -f "$tmp_decompressed"
    if ! zstd -d -f "$compressed" -o "$tmp_decompressed"; then
      rm -f "$tmp_decompressed"
      echo "[twitter-trace] decompression failed; removing compressed partial for a clean retry: $compressed" >&2
      rm -f "$compressed"
      exit 5
    fi
    mv "$tmp_decompressed" "$decompressed"
    rm -f "$compressed"
  else
    echo "[twitter-trace] reusing $decompressed"
  fi

  size_bytes="$(file_size "$decompressed")"
  line_count="$(line_count_or_empty "$decompressed")"
  sha256="$(sha256_or_empty "$decompressed")"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
    "$trace" "$url" "$decompressed" "$status" "$size_bytes" "$line_count" \
    "$sha256" "$prepared_at" "$host_name" >> "$tmp_manifest"
done

mv "$tmp_manifest" "$MANIFEST_PATH"
echo "[twitter-trace] manifest: $MANIFEST_PATH"

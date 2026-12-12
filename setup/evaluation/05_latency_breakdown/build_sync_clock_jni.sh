#!/usr/bin/env bash
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
output_dir="${script_dir}/build"
java_home="${JAVA_HOME:-}"

has_jni_headers() {
  local candidate="$1"
  [[ -n "$candidate" && -d "$candidate/include" ]]
}

while [[ "$#" -gt 0 ]]; do
  case "$1" in
    --output)
      output_dir="$2"
      shift 2
      ;;
    --java-home)
      java_home="$2"
      shift 2
      ;;
    -h|--help)
      echo "usage: $0 [--output DIR] [--java-home JAVA_HOME]" >&2
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 64
      ;;
  esac
done

if [[ -z "$java_home" ]]; then
  javac_path="$(command -v javac || true)"
  if [[ -n "$javac_path" ]]; then
    javac_real="$(readlink -f "$javac_path" 2>/dev/null || printf '%s\n' "$javac_path")"
    java_home="$(cd "$(dirname "$javac_real")/.." && pwd)"
  fi
fi

if ! has_jni_headers "$java_home"; then
  case "$(uname -s)" in
    Darwin)
      for version in 1.8 8 11 17 ""; do
        if [[ -n "$version" ]]; then
          candidate="$(/usr/libexec/java_home -v "$version" 2>/dev/null || true)"
        else
          candidate="$(/usr/libexec/java_home 2>/dev/null || true)"
        fi
        if has_jni_headers "$candidate"; then
          java_home="$candidate"
          break
        fi
      done
      if ! has_jni_headers "$java_home"; then
        for candidate in /Library/Java/JavaVirtualMachines/*/Contents/Home; do
          if has_jni_headers "$candidate"; then
            java_home="$candidate"
            break
          fi
        done
      fi
      ;;
    Linux)
      for candidate in /usr/lib/jvm/java-*-openjdk-* /usr/lib/jvm/java-* /usr/lib/jvm/default-java; do
        if has_jni_headers "$candidate"; then
          java_home="$candidate"
          break
        fi
      done
      ;;
  esac
fi

[[ -n "$java_home" ]] || { echo "JAVA_HOME is required to build JNI clock helper" >&2; exit 65; }
[[ -d "$java_home/include" ]] || { echo "missing JAVA_HOME/include: $java_home" >&2; exit 66; }

os_include="linux"
case "$(uname -s)" in
  Darwin) os_include="darwin" ;;
  Linux) os_include="linux" ;;
esac
[[ -d "$java_home/include/$os_include" ]] || {
  echo "missing platform JNI include: $java_home/include/$os_include" >&2
  exit 67
}

mkdir -p "$output_dir"
cc="${CC:-gcc}"
"$cc" -O2 -fPIC -shared \
  -I"$java_home/include" \
  -I"$java_home/include/$os_include" \
  -o "$output_dir/libnofdb_eval_sync_clock.so" \
  "$script_dir/nofdb_eval_sync_clock_jni.c"

printf '%s\n' "$output_dir/libnofdb_eval_sync_clock.so"

#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

BASE_DIR="${NOFDB_EVAL_SETUP_BASE:-/users/cooliang/setups}"
REPO_ROOT="${NOFDB_EVAL_REMOTE_REPO:-${NOFDB_REPO_ROOT:-${BASE_DIR}/NoFDB}}"
BUILD_ROOT="${NOFDB_EVAL_COMMON_DEPS_BUILD_ROOT:-${REPO_ROOT}/build/deps}"
DEPS_PREFIX="${NOFDB_EVAL_DEPS_PREFIX:-${REPO_ROOT}/build/prefix/common}"
BRPC_BUILD_DIR="${NOFDB_EVAL_BRPC_COMMON_BUILD_DIR:-${BUILD_ROOT}/brpc-nofdb-common}"
JOBS="${NOFDB_EVAL_BUILD_JOBS:-$(nproc 2>/dev/null || echo 8)}"
LOG_DIR="${BASE_DIR}/nofdb_eval_build_logs"

mkdir -p "$LOG_DIR" "$BUILD_ROOT" "$(dirname "$DEPS_PREFIX")"
exec > >(tee -a "$LOG_DIR/build_common_deps.$(hostname -s).log") 2>&1

echo "[common-deps] host=$(hostname -s) repo=$REPO_ROOT prefix=$DEPS_PREFIX jobs=$JOBS"

bash "$SCRIPT_DIR/install_common_build_deps.sh"

if [[ ! -d "$REPO_ROOT/deps/brpc-nofdb" ]]; then
  echo "[common-deps] missing brpc-nofdb source: $REPO_ROOT/deps/brpc-nofdb" >&2
  exit 10
fi

brpc_needs_build=0
if [[ ! -f "$DEPS_PREFIX/lib/libbrpc.a" || ! -f "$DEPS_PREFIX/include/butil/config.h" ]]; then
  brpc_needs_build=1
elif ! grep -q '^#define BRPC_WITH_GLOG 1$' "$DEPS_PREFIX/include/butil/config.h"; then
  brpc_needs_build=1
elif ! grep -q '^#define BRPC_WITH_RTC 1$' "$DEPS_PREFIX/include/butil/config.h"; then
  brpc_needs_build=1
fi

if [[ "$brpc_needs_build" == "1" ]]; then
  echo "[common-deps] building brpc-nofdb into $DEPS_PREFIX"
  rm -rf "$BRPC_BUILD_DIR"
  cmake -S "$REPO_ROOT/deps/brpc-nofdb" -B "$BRPC_BUILD_DIR" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$DEPS_PREFIX" \
    -DBUILD_BRPC_TOOLS=OFF \
    -DBUILD_UNIT_TESTS=OFF \
    -DBUILD_FUZZ_TESTS=OFF \
    -DDOWNLOAD_GTEST=OFF \
    -DWITH_GLOG=ON \
    -DWITH_RDMA=ON \
    -DWITH_RTC=ON
  cmake --build "$BRPC_BUILD_DIR" --target install -j "$JOBS"
else
  echo "[common-deps] brpc-nofdb already installed"
fi

for path in \
  "$DEPS_PREFIX/lib/libbrpc.a" \
  "$DEPS_PREFIX/include/butil/config.h" \
  "$DEPS_PREFIX/include/brpc/server.h"; do
  [[ -e "$path" ]] || { echo "[common-deps] missing required output: $path" >&2; exit 20; }
done

grep -q '^#define BRPC_WITH_GLOG 1$' "$DEPS_PREFIX/include/butil/config.h" ||
  { echo "[common-deps] installed bRPC config missing BRPC_WITH_GLOG=1" >&2; exit 21; }
grep -q '^#define BRPC_WITH_RTC 1$' "$DEPS_PREFIX/include/butil/config.h" ||
  { echo "[common-deps] installed bRPC config missing BRPC_WITH_RTC=1" >&2; exit 22; }

echo "[common-deps] done"

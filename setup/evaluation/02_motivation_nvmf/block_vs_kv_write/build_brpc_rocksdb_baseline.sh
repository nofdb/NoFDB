#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="${NOFDB_REPO_ROOT:-$(cd "$script_dir/../../../.." && pwd)}"
jobs="${NOFDB_BUILD_JOBS:-$(nproc 2>/dev/null || sysctl -n hw.ncpu 2>/dev/null || echo 8)}"

build_root="${NOFDB_BUILD_ROOT:-$repo_root/build/deps}"
prefix_root="${NOFDB_PREFIX_ROOT:-$repo_root/build/prefix}"
common_prefix="${NOFDB_COMMON_PREFIX:-$prefix_root/common}"
rocksdb_prefix="${NOFDB_NATIVE_ROCKSDB_PREFIX:-$prefix_root/rocksdb-7.0.1}"

brpc_source_kind="${NOFDB_BRPC_SOURCE_KIND:-nofdb}"
upstream_brpc_version="${NOFDB_UPSTREAM_BRPC_VERSION:-1.11.0}"
upstream_brpc_repo="${NOFDB_UPSTREAM_BRPC_REPO:-https://github.com/apache/brpc.git}"
ycsb_use_glog="${NOFDB_YCSB_USE_GLOG:-OFF}"
ycsb_twitter_trace="${NOFDB_YCSB_TWITTER_TRACE:-OFF}"
blobfs_backend="${NOFDB_BRPC_ROCKSDB_ENABLE_BLOBFS_BACKEND:-OFF}"
case "$brpc_source_kind" in
  nofdb)
    brpc_prefix="${NOFDB_BRPC_PREFIX:-${NOFDB_EVAL_BRPC_PREFIX:-$prefix_root/brpc-default-rdma}}"
    brpc_src="$repo_root/deps/brpc-nofdb"
    brpc_build="${NOFDB_BRPC_BUILD_DIR:-$build_root/brpc-default-rdma}"
    ;;
  upstream)
    brpc_prefix="${NOFDB_BRPC_PREFIX:-${NOFDB_EVAL_BRPC_PREFIX:-$prefix_root/brpc-upstream-${upstream_brpc_version}-rdma}}"
    brpc_src="${NOFDB_UPSTREAM_BRPC_SOURCE:-$repo_root/build/src/brpc-upstream-${upstream_brpc_version}}"
    brpc_build="${NOFDB_BRPC_BUILD_DIR:-$build_root/brpc-upstream-${upstream_brpc_version}-rdma}"
    ycsb_use_glog="${NOFDB_YCSB_USE_GLOG:-ON}"
    ;;
  *)
    echo "[build] unsupported NOFDB_BRPC_SOURCE_KIND=$brpc_source_kind" >&2
    exit 2
    ;;
esac

rocksdb_src="${NOFDB_NATIVE_ROCKSDB_SOURCE:-$repo_root/build/src/rocksdb-7.0.1}"
rocksdb_build="$build_root/rocksdb-7.0.1"
ycsb_build="${NOFDB_YCSB_BUILD_DIR:-${NOFDB_EVAL_REMOTE_YCSB_BUILD_DIR:-$build_root/ycsb-brpc-rocksdb}}"
server_build="${NOFDB_BRPC_ROCKSDB_SERVER_BUILD_DIR:-${NOFDB_EVAL_BRPC_ROCKSDB_SERVER_BUILD_DIR:-$build_root/brpc-rocksdb-server}}"

mkdir -p "$build_root" "$prefix_root" "$(dirname "$rocksdb_src")" "$(dirname "$brpc_src")"

echo "[build] repo_root=$repo_root"
echo "[build] jobs=$jobs"
echo "[build] brpc_source_kind=$brpc_source_kind"
echo "[build] brpc_src=$brpc_src"
echo "[build] brpc_prefix=$brpc_prefix"
echo "[build] rocksdb_prefix=$rocksdb_prefix"
echo "[build] common_prefix=$common_prefix"
echo "[build] ycsb_use_glog=$ycsb_use_glog"
echo "[build] ycsb_twitter_trace=$ycsb_twitter_trace"
echo "[build] blobfs_backend=$blobfs_backend"

if [[ "$brpc_source_kind" == "upstream" ]]; then
  if [[ ! -d "$brpc_src/.git" ]]; then
    echo "[build] cloning upstream brpc $upstream_brpc_version"
    rm -rf "$brpc_src"
    git clone --depth 1 --branch "$upstream_brpc_version" "$upstream_brpc_repo" "$brpc_src"
  else
    echo "[build] reusing upstream brpc source at $brpc_src"
    git -C "$brpc_src" fetch --depth 1 origin "refs/tags/${upstream_brpc_version}:refs/tags/${upstream_brpc_version}" || true
    git -C "$brpc_src" checkout -f "$upstream_brpc_version"
  fi
  echo "[build] upstream brpc $upstream_brpc_version, RDMA enabled"
  cmake -S "$brpc_src" -B "$brpc_build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$brpc_prefix" \
    -DWITH_RDMA=ON \
    -DWITH_GLOG=ON
else
  echo "[build] brpc-nofdb default mode, RDMA enabled"
  cmake -S "$brpc_src" -B "$brpc_build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="$brpc_prefix" \
    -DWITH_RTC=OFF \
    -DWITH_RDMA=ON
fi
cmake --build "$brpc_build" --target install -j "$jobs"

if [[ ! -d "$rocksdb_src/.git" && ! -f "$rocksdb_src/CMakeLists.txt" ]]; then
  echo "[build] cloning native RocksDB v7.0.1"
  git clone --depth 1 --branch v7.0.1 https://github.com/facebook/rocksdb.git "$rocksdb_src"
fi

echo "[build] native RocksDB 7.0.1"
cmake -S "$rocksdb_src" -B "$rocksdb_build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$rocksdb_prefix" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DWITH_TESTS=OFF \
  -DWITH_BENCHMARK_TOOLS=OFF \
  -DWITH_TOOLS=OFF \
  -DFAIL_ON_WARNINGS=OFF
cmake --build "$rocksdb_build" --target install -j "$jobs"

cmake_prefix_path="$common_prefix;$brpc_prefix;$rocksdb_prefix"

blobfs_cmake_args=()
blobfs_backend_enabled=0
if [[ "$blobfs_backend" == "1" || "$blobfs_backend" == "ON" || \
      "$blobfs_backend" == "on" || "$blobfs_backend" == "true" || \
      "$blobfs_backend" == "TRUE" || "$blobfs_backend" == "yes" || \
      "$blobfs_backend" == "YES" ]]; then
  blobfs_backend_enabled=1
  spdk_root="${NOFDB_SPDK_ROOT:-$repo_root/deps/spdk-nofdb}"
  echo "[build] ensuring SPDK/BlobFS build for bRPC RocksDB server: $spdk_root"
  NOFDB_EVAL_SPDK_ROOT="$spdk_root" \
    NOFDB_REPO_ROOT="$repo_root" \
    bash "$repo_root/setup/evaluation/spdk/build_spdk_fio.sh"
  echo "[build] ensuring SPDK BlobFS library, replicated-bdev, and BlobFS helper binaries"
  rm -f "$spdk_root/build/lib/libspdk_blobfs.a" \
        "$spdk_root/build/lib/libspdk_blobfs.so" \
        "$spdk_root/build/lib/libspdk_blobfs.so".*
  make -C "$spdk_root/lib/blobfs" -j "$jobs"
  make -C "$spdk_root/module/bdev/replicated" -j "$jobs"
  # SPDK app make dependencies can miss custom bdev module changes when the
  # checkout was previously built without them, so force relink the app/helper.
  rm -f "$spdk_root/build/bin/spdk_tgt" "$spdk_root/test/blobfs/mkfs/mkfs"
  make -C "$spdk_root/app/spdk_tgt" -j "$jobs"
  make -C "$spdk_root/test/blobfs/mkfs" -j "$jobs"
  for required_spdk_output in \
    "$spdk_root/build/bin/spdk_tgt" \
    "$spdk_root/test/blobfs/mkfs/mkfs"; do
    [[ -x "$required_spdk_output" ]] || {
      echo "[build] missing required SPDK BlobFS output: $required_spdk_output" >&2
      exit 4
    }
  done
  if command -v readelf >/dev/null 2>&1; then
    for required_app_lib in \
      "$spdk_root/build/bin/spdk_tgt:libspdk_bdev_replicated" \
      "$spdk_root/build/bin/spdk_tgt:libspdk_bdev_split" \
      "$spdk_root/build/bin/spdk_tgt:libspdk_event_nbd" \
      "$spdk_root/build/bin/spdk_tgt:libspdk_nbd" \
      "$spdk_root/test/blobfs/mkfs/mkfs:libspdk_bdev_replicated" \
      "$spdk_root/test/blobfs/mkfs/mkfs:libspdk_bdev_split"; do
      required_app="${required_app_lib%%:*}"
      required_lib="${required_app_lib#*:}"
      if ! readelf -d "$required_app" | grep -q "$required_lib"; then
        echo "[build] $required_app is not linked with required SPDK library: $required_lib" >&2
        exit 4
      fi
    done
  fi
  for required_rpc_symbol in \
    "$spdk_root/build/lib/libspdk_blobfs.a:spdk_file_read_with_storage_probe" \
    "$spdk_root/build/lib/libspdk_blobfs.so:spdk_file_read_with_storage_probe" \
    "$spdk_root/build/lib/libspdk_bdev_replicated.so:bdev_replicated_create" \
    "$spdk_root/build/lib/libspdk_bdev_replicated.so:bdev_replicated_get_monitor" \
    "$spdk_root/build/lib/libspdk_bdev_replicated.so:bdev_replicated_reset_monitor" \
    "$spdk_root/build/lib/libspdk_bdev_split.so:bdev_split_create" \
    "$spdk_root/build/lib/libspdk_nbd.so:nbd_start_disk"; do
    required_spdk_lib="${required_rpc_symbol%%:*}"
    required_rpc_name="${required_rpc_symbol#*:}"
    if ! nm -A "$required_spdk_lib" 2>/dev/null | grep -q "$required_rpc_name" &&
       ! grep -a -q "$required_rpc_name" "$required_spdk_lib"; then
      echo "[build] $required_spdk_lib does not expose $required_rpc_name" >&2
      exit 4
    fi
  done
  blobfs_cmake_args=(
    -DBRPC_ROCKSDB_BLOBFS_BACKEND=ON
    -DNOFDB_ROOT="$repo_root"
    -DNOFDB_SPDK_ROOT="$spdk_root"
  )
else
  blobfs_cmake_args=(-DBRPC_ROCKSDB_BLOBFS_BACKEND=OFF)
fi

echo "[build] YCSB with bRPC RocksDB baseline backend"
cmake -S "$repo_root/deps/ycsb-nofdb" -B "$ycsb_build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOFDB_ROOT="$repo_root" \
  -DNOFDB_DEPS_PREFIX="$common_prefix" \
  -DYCSB_BRPC_ROCKSDB_BASELINE=ON \
  -DYCSB_NOFDB_BACKEND=OFF \
  -DYCSB_USE_GLOG="$ycsb_use_glog" \
  -DTWITTER_TRACE="$ycsb_twitter_trace" \
  -DCMAKE_PREFIX_PATH="$cmake_prefix_path"
cmake --build "$ycsb_build" --target ycsb -j "$jobs"

echo "[build] bRPC RocksDB baseline server"
if [[ "$blobfs_backend_enabled" == "1" ]]; then
  # SPDK/BlobFS is an external static dependency of the bRPC server target.
  # CMake may not notice when the SPDK fork changes, so force a relink.
  rm -f "$server_build/rocksdb_server_brpc"
fi
cmake -S "$repo_root/deps/ycsb-nofdb/baseline_brpc/brpc_rocksdb" -B "$server_build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOFDB_DEPS_PREFIX="$common_prefix" \
  -DNOFDB_BRPC_PREFIX="$brpc_prefix" \
  -DNOFDB_BRPC_SOURCE_DIR="$brpc_src" \
  -DNOFDB_ROCKSDB_PREFIX="$rocksdb_prefix" \
  -DBUILD_RTC_SERVER=OFF \
  "${blobfs_cmake_args[@]}" \
  -DCMAKE_PREFIX_PATH="$cmake_prefix_path"
cmake --build "$server_build" --target rocksdb_server_brpc -j "$jobs"

if [[ "$blobfs_backend_enabled" == "1" ]]; then
  for required_blobfs_marker in \
    NOFDB_SPDK_BLOBFS_APPEND_SYNC_INTERVAL_MB \
    NOFDB_SPDK_BLOBFS_CACHE_ALLOC_RETRY_MS; do
    if ! grep -a -q "$required_blobfs_marker" "$server_build/rocksdb_server_brpc"; then
      echo "[build] server binary is missing BlobFS marker: $required_blobfs_marker" >&2
      echo "[build] this usually means the server was not relinked against the current SPDK fork" >&2
      exit 5
    fi
  done
fi

cat <<EOF
[build] complete
  ycsb:   $ycsb_build/ycsb
  server: $server_build/rocksdb_server_brpc
EOF

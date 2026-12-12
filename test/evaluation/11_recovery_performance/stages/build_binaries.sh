#!/usr/bin/env bash

# shellcheck source=stages/recovery_common.sh
source "$NOFDB_EVAL_TEST_DIR/stages/recovery_common.sh"

eval11_require_config

stage="build_binaries"

eval11_build_command() {
  cat <<EOF
set -euo pipefail
repo=$(cloudlab_q "$(cloudlab_remote_repo)")
ycsb_root="\$repo/deps/ycsb-nofdb"
deps_prefix=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_DEPS_PREFIX "$(cloudlab_remote_repo)/build/prefix/common")")
rocksdb_prefix=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_ROCKSDB_PREFIX "$(cloudlab_remote_repo)/build/prefix/rocksdb-7.0.1")")
rocksdb_nofdb_build=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_REMOTE_ROCKSDB_NOFDB_BUILD_DIR "$(cloudlab_remote_repo)/build/deps/rocksdb-nofdb")")
spdk_root=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(cloudlab_remote_repo)/deps/spdk-nofdb")")
brpc_root=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROOT "$(cloudlab_remote_repo)/deps/brpc-nofdb")")
direct_build=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_DIRECT_BUILD_DIR "$(cloudlab_remote_repo)/build/deps/ycsb-eval11-direct")")
local_owner_build=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL11_LOCAL_OWNER_BUILD_DIR "$(cloudlab_remote_repo)/build/deps/ycsb-eval11-local-owner")")
jobs=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BUILD_JOBS 16)")

make -C "\$spdk_root" -j "\$jobs"

cmake -S "\$repo/deps/rocksdb-nofdb" -B "\$rocksdb_nofdb_build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DNOFDB_PLUGIN=ON \
  -DNOFDB_ENABLE_DIAGNOSTICS=OFF \
  -DNOFDB_LOCAL_PROCESS_PROFILE=ON \
  -DNOFDB_CALCULATE_WRITE_AMPLIFICATION=ON \
  -DNOFDB_IO_ENGINE_BREAKDOWN_STATS=ON \
  -DNOFDB_WAL_BUFFERED_NVMEOF_MODE=OFF \
  -DNOFDB_BACKGROUND_CHUNKED_WRITE=ON \
  -DNOFDB_DEPS_PREFIX="\$deps_prefix" \
  -DNOFDB_SPDK_ROOT="\$spdk_root" \
  -DNOFDB_BRPC_ROOT="\$brpc_root"
cmake --build "\$rocksdb_nofdb_build" --target rocksdb -j "\$jobs"

cmake -S "\$ycsb_root" -B "\$direct_build" \
  -DNOFDB_ROOT="\$repo" \
  -DNOFDB_DEPS_PREFIX="\$deps_prefix" \
  -DYCSB_DIRECT_ROCKSDB_INCLUDE_DIR="\$rocksdb_prefix/include" \
  -DYCSB_DIRECT_ROCKSDB_LIB="\$rocksdb_prefix/lib/librocksdb.a" \
  -DNOFDB_SPDK_ROOT="\$spdk_root" \
  -DYCSB_NOFDB_BACKEND=OFF \
  -DYCSB_NOFDB_LEGACY_BACKEND=OFF \
  -DYCSB_BRPC_ROCKSDB_BASELINE=OFF \
  -DYCSB_DIRECT_ROCKSDB_BACKEND=ON \
  -DYCSB_BLOBFS_ROCKSDB_BACKEND=ON \
  -DTWITTER_TRACE=OFF \
  -DCMAKE_BUILD_TYPE=Release
cmake --build "\$direct_build" --target ycsb -j "\$jobs"

# Eval11 recovery image construction needs a larger SST slot pool for the 320M
# scale point.  Keep this option only on the isolated local-owner build so
# shared rocksdb-nofdb build directories and other experiments retain the normal
# NoFDB allocator configuration.
rm -rf "\$local_owner_build"
cmake -S "\$ycsb_root" -B "\$local_owner_build" \
  -DNOFDB_ROOT="\$repo" \
  -DNOFDB_DEPS_PREFIX="\$deps_prefix" \
  -DNOFDB_SPDK_ROOT="\$spdk_root" \
  -DYCSB_NOFDB_BACKEND=OFF \
  -DYCSB_NOFDB_LEGACY_BACKEND=OFF \
  -DYCSB_BRPC_ROCKSDB_BASELINE=OFF \
  -DYCSB_NOFDB_LOCAL_OWNER=ON \
  -DUSE_NOFDB_TAG=ON \
  -DNOFDB_LOCAL_PROCESS_PROFILE=ON \
  -DNOFDB_IO_ENGINE_BREAKDOWN_STATS=ON \
  -DNOFDB_BACKGROUND_CHUNKED_WRITE=ON \
  -DNOFDB_WAL_BUFFERED_NVMEOF_MODE=OFF \
  -DNOFDB_EVAL11_RECOVERY_LARGE_SST_POOL=ON \
  -DCMAKE_BUILD_TYPE=Release
cmake --build "\$local_owner_build" --target ycsb_nofdb_local_owner -j "\$jobs"

if [[ ! -x "\$spdk_root/build/bin/spdk_tgt" ]]; then
  make -C "\$spdk_root/app/spdk_tgt" -j "\$jobs"
fi
if [[ ! -x "\$spdk_root/test/blobfs/mkfs/mkfs" ]]; then
  make -C "\$spdk_root/test/blobfs/mkfs" -j "\$jobs"
fi

test -x "\$direct_build/ycsb"
test -x "\$local_owner_build/ycsb_nofdb_local_owner"
test -x "\$spdk_root/build/bin/spdk_tgt"
test -x "\$spdk_root/test/blobfs/mkfs/mkfs"
EOF
}

pids=()
eval11_node_index_list=()
while IFS= read -r idx; do
  eval11_node_index_list+=("$idx")
done < <(eval11_unique_node_indices)
for idx in "${eval11_node_index_list[@]}"; do
  [[ -n "$idx" ]] || continue
  host="$(eval11_node_host_by_index "$idx")"
  node_name="$(eval11_node_name_by_index "$idx")"
  cloudlab_log "Eval11 build binaries on $host ($node_name)"
  cloudlab_run_remote_stage_command "$host" "$stage" "build_eval11_binaries_${node_name}" "$(eval11_build_command)" &
  pids+=("$!")
done

rc=0
for pid in "${pids[@]}"; do
  if ! wait "$pid"; then
    rc=1
  fi
done
[[ "$rc" -eq 0 ]] || cloudlab_fail "Eval11 build failed; see $(cloudlab_remote_stage_dir "$stage")"

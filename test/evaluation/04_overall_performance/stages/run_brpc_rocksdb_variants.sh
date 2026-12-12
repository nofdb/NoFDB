#!/usr/bin/env bash

if [[ "${NOFDB_EVAL_RUN_BRPC_ROCKSDB_VARIANTS:-0}" != "1" ]]; then
  cloudlab_log "skip bRPC/RocksDB variant baselines; enable with NOFDB_EVAL_RUN_BRPC_ROCKSDB_VARIANTS=1"
  return 0
fi

brpc04_bool_enabled() {
  cloudlab_bool_enabled "${1:-0}"
}

brpc04_join_csv() {
  local sep=""
  local value
  for value in "$@"; do
    printf '%s%s' "$sep" "$value"
    sep=","
  done
  printf '\n'
}

brpc04_set_array() {
  local dest="$1"
  local src="$2"
  shift 2
  if declare -p "$src" >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$dest" "$src"
  else
    eval "$dest=(\"\$@\")"
  fi
}

brpc04_variant_mode() {
  case "$1" in
    brpc_rocksdb_rdma)
      printf 'rpc_replicated\n'
      ;;
    brpc_rocksdb_blobfs_rep_bdev_rdma|brpc_rocksdb_ext4_rep_bdev_rdma)
      printf 'storage_replicated\n'
      ;;
    *)
      return 1
      ;;
  esac
}

brpc04_variant_backend() {
  case "$1" in
    brpc_rocksdb_rdma)
      printf 'plain\n'
      ;;
    brpc_rocksdb_ext4_rep_bdev_rdma)
      printf 'ext4\n'
      ;;
    brpc_rocksdb_blobfs_rep_bdev_rdma)
      printf 'blobfs_rep_bdev\n'
      ;;
    *)
      return 1
      ;;
  esac
}

brpc04_variant_supported() {
  case "$1" in
    brpc_rocksdb_rdma|brpc_rocksdb_blobfs_rep_bdev_rdma|brpc_rocksdb_ext4_rep_bdev_rdma)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

brpc04_variant_storage_replicated() {
  [[ "$(brpc04_variant_mode "$1")" == "storage_replicated" ]]
}

brpc04_plain_storage_namespace() {
  printf '%s\n' "${NOFDB_EVAL_EXPERIMENT_ID:-04_overall_performance}"
}

brpc04_ensure_plain_storage_mounts() {
  local count="$1"
  local mount_root owner idx host data_device

  mount_root="$(cloudlab_scalar NOFDB_EVAL_PREWRITE_MOUNT_ROOT "/users/${NOFDB_EVAL_USER}/prewrite_scratch")"
  owner="$(cloudlab_scalar NOFDB_EVAL_USER "")"
  [[ -n "$owner" ]] || cloudlab_fail "NOFDB_EVAL_USER is required to prepare plain bRPC/RocksDB storage mounts"

  for ((idx = 0; idx < count; idx++)); do
    host="${NOFDB_EVAL_SERVERS[$idx]}"
    data_device="$(cloudlab_data_device_for_host "$host")"
    cloudlab_log "bRPC/RocksDB ensure plain storage mount on $host: $mount_root <- $data_device"
    cloudlab_ssh_root_or_sudo_bash "$host" "
set -euo pipefail
mount_root=$(cloudlab_q "$mount_root")
data_device=$(cloudlab_q "$data_device")
owner=$(cloudlab_q "$owner")

[[ \"\$data_device\" =~ ^/dev/nvme[0-9]+n[0-9]+$ ]] || {
  echo \"refusing non-whole-NVMe data device: \$data_device\" >&2
  exit 60
}
[[ -b \"\$data_device\" ]] || {
  echo \"missing data device: \$data_device\" >&2
  exit 61
}
id \"\$owner\" >/dev/null 2>&1 || {
  echo \"missing owner user: \$owner\" >&2
  exit 62
}

owner_group=\"\$(id -gn \"\$owner\" 2>/dev/null || true)\"
if [[ -n \"\$owner_group\" ]]; then
  owner_spec=\"\$owner:\$owner_group\"
else
  owner_spec=\"\$owner\"
fi

source_uses_device() {
  local source=\"\$1\"
  local dev=\"\$2\"
  [[ \"\$source\" == \"\$dev\"* ]]
}

for active_path in / /users /users/$(cloudlab_q "$owner") /users/$(cloudlab_q "$owner")/setups; do
  active_src=\"\$(findmnt -n -T \"\$active_path\" -o SOURCE 2>/dev/null || true)\"
  if source_uses_device \"\$active_src\" \"\$data_device\"; then
    echo \"refusing active system/user device: device=\$data_device path=\$active_path source=\$active_src\" >&2
    exit 63
  fi
done

while read -r swap_src; do
  [[ -n \"\$swap_src\" ]] || continue
  if source_uses_device \"\$swap_src\" \"\$data_device\"; then
    echo \"refusing active swap device: device=\$data_device swap=\$swap_src\" >&2
    exit 64
  fi
done < <(swapon --show --noheadings --output NAME || true)

unmount_path() {
  local mountpoint=\"\$1\"
  [[ -n \"\$mountpoint\" ]] || return 0
  findmnt -rn --mountpoint \"\$mountpoint\" >/dev/null 2>&1 || return 0
  umount \"\$mountpoint\" >/dev/null 2>&1 && return 0
  fuser -km \"\$mountpoint\" >/dev/null 2>&1 || true
  sleep 1
  umount \"\$mountpoint\" >/dev/null 2>&1 && return 0
  umount -l \"\$mountpoint\" >/dev/null 2>&1 || true
}

unmount_data_device_tree() {
  local mountpoint
  while read -r mountpoint; do
    [[ -n \"\$mountpoint\" ]] || continue
    unmount_path \"\$mountpoint\"
  done < <(lsblk -nrpo MOUNTPOINT \"\$data_device\" 2>/dev/null | awk 'NF' | sort -r)
}

current_mount=\"\$(findmnt -rn --mountpoint \"\$mount_root\" -o SOURCE 2>/dev/null || true)\"
if [[ -n \"\$current_mount\" ]]; then
  current_real=\"\$(readlink -f \"\$current_mount\" 2>/dev/null || printf '%s' \"\$current_mount\")\"
  device_real=\"\$(readlink -f \"\$data_device\" 2>/dev/null || printf '%s' \"\$data_device\")\"
  if [[ \"\$current_real\" == \"\$device_real\" ]]; then
    chown \"\$owner_spec\" \"\$mount_root\"
    chmod u+rwx \"\$mount_root\"
    df -h \"\$mount_root\"
    exit 0
  fi
  if [[ \"\$current_real\" == \"\$device_real\"* ]]; then
    unmount_path \"\$mount_root\"
  else
    echo \"refusing to replace unrelated mount at \$mount_root: source=\$current_mount\" >&2
    exit 65
  fi
fi

unmount_data_device_tree
mkdir -p \"\$mount_root\"
fs_type=\"\$(blkid -o value -s TYPE \"\$data_device\" 2>/dev/null || true)\"
if [[ \"\$fs_type\" != ext4 ]]; then
  wipefs -a \"\$data_device\" >/dev/null 2>&1 || true
  blockdev --rereadpt \"\$data_device\" >/dev/null 2>&1 || true
  mkfs.ext4 -F \"\$data_device\" >/dev/null
fi
mount \"\$data_device\" \"\$mount_root\"
chown \"\$owner_spec\" \"\$mount_root\"
chmod u+rwx \"\$mount_root\"
df -h \"\$mount_root\"
"
  done
}

brpc04_require_plain_storage_mounts() {
  local count="$1"
  local mount_root min_avail_kb idx host
  mount_root="$(cloudlab_scalar NOFDB_EVAL_PREWRITE_MOUNT_ROOT "/users/${NOFDB_EVAL_USER}/prewrite_scratch")"
  min_avail_kb="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_PLAIN_MIN_AVAIL_KB 104857600)"
  [[ "$min_avail_kb" =~ ^[0-9]+$ ]] || \
    cloudlab_fail "invalid NOFDB_EVAL_BRPC_ROCKSDB_PLAIN_MIN_AVAIL_KB=$min_avail_kb"

  for ((idx = 0; idx < count; idx++)); do
    host="${NOFDB_EVAL_SERVERS[$idx]}"
    cloudlab_ssh_bash "$host" "
set -euo pipefail
mount_root=$(cloudlab_q "$mount_root")
min_avail_kb=$(cloudlab_q "$min_avail_kb")
target=\"\$(findmnt -n -T \"\$mount_root\" -o TARGET 2>/dev/null || true)\"
source=\"\$(findmnt -n -T \"\$mount_root\" -o SOURCE 2>/dev/null || true)\"
fstype=\"\$(findmnt -n -T \"\$mount_root\" -o FSTYPE 2>/dev/null || true)\"
if [[ \"\$target\" != \"\$mount_root\" ]]; then
  echo \"ERROR: plain bRPC/RocksDB storage root is not a dedicated mounted data disk: root=\$mount_root target=\${target:-none} source=\${source:-none} fstype=\${fstype:-none}\" >&2
  exit 81
fi
avail_kb=\"\$(df -Pk \"\$mount_root\" | awk 'NR==2 {print \$4}')\"
if [[ -z \"\$avail_kb\" || ! \"\$avail_kb\" =~ ^[0-9]+$ || \"\$avail_kb\" -lt \"\$min_avail_kb\" ]]; then
  echo \"ERROR: plain bRPC/RocksDB storage root has insufficient space: root=\$mount_root avail_kb=\${avail_kb:-unknown} min_avail_kb=\$min_avail_kb\" >&2
  exit 82
fi
"
  done
}

brpc04_variant_app_server_count() {
  local variant="$1"
  local rf="$2"
  if brpc04_variant_storage_replicated "$variant"; then
    cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_STORAGE_FRONTEND_COUNT "${#NOFDB_EVAL_SERVERS[@]}"
  else
    printf '%s\n' "$rf"
  fi
}

brpc04_target_spdk_shm_id() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SHARED_SPDK_SHM_ID \
    "${NOFDB_FULL_RPC_SHARED_SPDK_SHM_ID:-100}"
}

brpc04_target_nvmf_cpu_mask() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_NVMF_CPU_MASK 0x1
}

brpc04_target_nvmf_reserved_core_ids() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_NVMF_RESERVED_CORE_IDS ""
}

brpc04_blobfs_spdk_core_mask() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BLOBFS_SPDK_CORE_MASK 0x4
}

brpc04_target_sock() {
  local idx="$1"
  printf '/var/tmp/nofdb-smoke-spdk-%s.sock\n' "$idx"
}

brpc04_target_local_bdev() {
  local idx="$1"
  printf 'NVMe%sn1p%s\n' "$idx" "$idx"
}

brpc04_controller_from_bdev() {
  local bdev="$1"
  case "$bdev" in
    *n1)
      printf '%s\n' "${bdev%n1}"
      ;;
    *n1p*)
      printf '%s\n' "${bdev%%n1p*}"
      ;;
    *)
      cloudlab_fail "cannot derive NVMe controller name from local bdev=$bdev"
      ;;
  esac
}

brpc04_remote_nsid_for_split() {
  local target_idx="$1"
  local local_idx="$2"
  if [[ "$local_idx" -lt "$target_idx" ]]; then
    printf '%s\n' "$((local_idx + 1))"
  elif [[ "$local_idx" -gt "$target_idx" ]]; then
    printf '%s\n' "$local_idx"
  else
    cloudlab_fail "local_idx=$local_idx is not remote from target_idx=$target_idx"
  fi
}

brpc04_any_storage_variant() {
  local variant
  for variant in "$@"; do
    if brpc04_variant_storage_replicated "$variant"; then
      return 0
    fi
  done
  return 1
}

brpc04_ld_library_path() {
  local common_prefix brpc_prefix rocksdb_prefix
  common_prefix="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_COMMON_PREFIX "${NOFDB_EVAL_REMOTE_REPO}/build/prefix/common")"
  brpc_prefix="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BRPC_PREFIX "${NOFDB_EVAL_REMOTE_REPO}/build/prefix/brpc-upstream-1.11.0-rdma")"
  rocksdb_prefix="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_ROCKSDB_PREFIX "${NOFDB_EVAL_REMOTE_REPO}/build/prefix/rocksdb-7.0.1")"
  printf '%s/lib:%s/lib64:%s/lib:%s/lib64:%s/lib:%s/lib64:${LD_LIBRARY_PATH:-}' \
    "$common_prefix" "$common_prefix" "$brpc_prefix" "$brpc_prefix" "$rocksdb_prefix" "$rocksdb_prefix"
}

brpc04_remote_repo() {
  cloudlab_remote_repo
}

brpc04_spdk_root() {
  printf '%s\n' "$(cloudlab_scalar NOFDB_EVAL_SPDK_ROOT "$(brpc04_remote_repo)/deps/spdk-nofdb")"
}

brpc04_source_sync_hosts() {
  local host seen=""
  for host in "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}"; do
    case " $seen " in
      *" $host "*)
        ;;
      *)
        seen+=" $host"
        printf '%s\n' "$host"
        ;;
    esac
  done
}

brpc04_sync_source_path() {
  local path="$1"
  shift
  local repo host
  local -a tar_extra_args=("$@")
  repo="$(brpc04_remote_repo)"
  [[ -e "$NOFDB_EVAL_REPO_ROOT/$path" ]] || cloudlab_fail "missing local bRPC/RocksDB source path: $path"
  cloudlab_log "sync bRPC/RocksDB source path: $path"
  while IFS= read -r host; do
    if ((${#tar_extra_args[@]} > 0)); then
      cloudlab_tar_path_to_remote "$host" "$NOFDB_EVAL_REPO_ROOT" "$path" "$repo" "${tar_extra_args[@]}"
    else
      cloudlab_tar_path_to_remote "$host" "$NOFDB_EVAL_REPO_ROOT" "$path" "$repo"
    fi
  done < <(brpc04_source_sync_hosts)
}

brpc04_clean_remote_spdk_bytecode() {
  local repo host
  repo="$(brpc04_remote_repo)"
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "
set +e
spdk_dir=$(cloudlab_q "$repo/deps/spdk-nofdb")
if [[ -d \"\$spdk_dir\" ]]; then
  find \"\$spdk_dir\" \\( -name __pycache__ -o -name '*.pyc' \\) -print0 2>/dev/null |
    xargs -0 rm -rf >/dev/null 2>&1
  find \"\$spdk_dir\" \\( -name __pycache__ -o -name '*.pyc' \\) -print0 2>/dev/null |
    sudo -n xargs -0 rm -rf >/dev/null 2>&1
fi
exit 0
"
  done < <(brpc04_source_sync_hosts)
}

brpc04_update_remote_git() {
  if [[ "${NOFDB_EVAL_REMOTE_GIT_UPDATED:-0}" == "1" ]]; then
    cloudlab_log "remote Git checkout already updated by evaluation entrypoint; skip bRPC/RocksDB stage pull"
    return 0
  fi

  local repo host
  repo="$(brpc04_remote_repo)"
  while IFS= read -r host; do
    cloudlab_log "update remote git checkout for bRPC/RocksDB variants on $host"
    cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$repo")
[[ -d \"\$repo/.git\" ]] || {
  echo \"remote repo is not a Git checkout: \$repo\" >&2
  echo \"commit/push locally and provision a Git checkout before production-capable evaluation runs\" >&2
  exit 64
}
cd \"\$repo\"
git pull --ff-only
git submodule sync deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb
git submodule update --init deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb
git status --short
git submodule status deps/brpc-nofdb deps/rocksdb-nofdb deps/spdk-nofdb deps/ycsb-nofdb
"
  done < <(brpc04_source_sync_hosts)
}

brpc04_sync_source_closure() {
  local force_sync_default
  force_sync_default=0
  if ! brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_FORCE_SOURCE_SYNC "$force_sync_default")"; then
    return 0
  fi

  local repo host
  repo="$(brpc04_remote_repo)"
  cloudlab_log "diagnostic-only: sync bRPC/RocksDB source closure to stack hosts; remote git pull is bypassed for this stage"
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "mkdir -p $(cloudlab_q "$repo")"
  done < <(brpc04_source_sync_hosts)

  brpc04_sync_source_path setup/evaluation/02_motivation_nvmf/block_vs_kv_write/build_brpc_rocksdb_baseline.sh
  brpc04_sync_source_path setup/evaluation/spdk
  brpc04_sync_source_path setup/evaluation/common_cleanup.sh
  brpc04_sync_source_path setup/evaluation/check_global_policy.sh
  brpc04_sync_source_path setup/evaluation/build_common_deps.sh
  brpc04_sync_source_path setup/evaluation/install_common_build_deps.sh
  brpc04_sync_source_path test/evaluation/common
  brpc04_sync_source_path test/evaluation/04_overall_performance/stages/run_brpc_rocksdb_variants.sh
  if [[ -e "$NOFDB_EVAL_REPO_ROOT/test/evaluation/05_latency_breakdown/tools" ]]; then
    brpc04_sync_source_path test/evaluation/05_latency_breakdown/tools
  fi
  brpc04_sync_source_path test/nofdb/common
  brpc04_sync_source_path test/nofdb/verification/smoke/config.cloudlab
  brpc04_sync_source_path test/nofdb/verification/smoke/prepare_nof_smoke_env.sh
  brpc04_sync_source_path test/nofdb/verification/smoke/prepare_nof_targets.sh
  brpc04_sync_source_path src/storage/blobfs_rocksdb
  brpc04_sync_source_path src/storage/replicated_bdev
  brpc04_sync_source_path deps/ycsb-nofdb \
    --exclude deps/ycsb-nofdb/.git \
    --exclude deps/ycsb-nofdb/build
  brpc04_clean_remote_spdk_bytecode
  brpc04_sync_source_path deps/spdk-nofdb \
    --exclude deps/spdk-nofdb/.git \
    --exclude deps/spdk-nofdb/build \
    --exclude deps/spdk-nofdb/dpdk/build \
    --exclude deps/spdk-nofdb/dpdk/build-tmp \
    --exclude '*/__pycache__' \
    --exclude '*.pyc'
}

brpc04_verify_built_server_flags() {
  local server_binary required_flag require_blobfs_marker variant host
  server_binary="$(brpc04_server_binary)"
  required_flag="rocksdb_block_cache_size_mb"
  require_blobfs_marker=0
  if brpc04_bool_enabled "${NOFDB_EVAL_BRPC_ROCKSDB_ENABLE_BLOBFS_BACKEND:-0}"; then
    require_blobfs_marker=1
  elif declare -p NOFDB_EVAL_BRPC_ROCKSDB_VARIANTS >/dev/null 2>&1; then
    for variant in "${NOFDB_EVAL_BRPC_ROCKSDB_VARIANTS[@]}"; do
      if [[ "$variant" == "brpc_rocksdb_blobfs_rep_bdev_rdma" ]]; then
        require_blobfs_marker=1
        break
      fi
    done
  fi
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "
set -euo pipefail
src=$(cloudlab_q "$(brpc04_remote_repo)/deps/ycsb-nofdb/baseline_brpc/brpc_rocksdb/rocksdb_server_brpc.cc")
server_binary=$(cloudlab_q "$server_binary")
required_flag=$(cloudlab_q "$required_flag")
require_blobfs_marker=$(cloudlab_q "$require_blobfs_marker")
grep -q \"\${required_flag}\" \"\$src\" || {
  echo \"bRPC/RocksDB server source missing required flag: \$required_flag in \$src\" >&2
  exit 65
}
[[ -x \"\$server_binary\" ]] || {
  echo \"missing bRPC/RocksDB server binary: \$server_binary\" >&2
  exit 66
}
grep -a -q \"\${required_flag}\" \"\$server_binary\" || {
  echo \"bRPC/RocksDB server binary missing required flag: \$required_flag in \$server_binary\" >&2
  echo \"source_mtime=\$(stat -c %y \"\$src\" 2>/dev/null || true)\" >&2
  echo \"binary_mtime=\$(stat -c %y \"\$server_binary\" 2>/dev/null || true)\" >&2
  exit 67
}
if [[ \"\$require_blobfs_marker\" == 1 ]]; then
  for marker in NOFDB_SPDK_BLOBFS_APPEND_SYNC_INTERVAL_MB NOFDB_SPDK_BLOBFS_CACHE_ALLOC_RETRY_MS; do
    grep -a -q \"\$marker\" \"\$server_binary\" || {
      echo \"bRPC/RocksDB BlobFS server binary missing required marker: \$marker in \$server_binary\" >&2
      echo \"binary_mtime=\$(stat -c %y \"\$server_binary\" 2>/dev/null || true)\" >&2
      exit 68
    }
  done
fi
"
  done < <(brpc04_source_sync_hosts)
}

brpc04_spdk_ld_library_path() {
  local spdk_root="$1"
  printf '%s/build/lib:%s/dpdk/build/lib:%s/dpdk/build-tmp/lib:%s/isa-l/.libs:%s/isa-l-crypto/.libs:/usr/local/lib:${LD_LIBRARY_PATH:-}' \
    "$spdk_root" "$spdk_root" "$spdk_root" "$spdk_root" "$spdk_root"
}

brpc04_server_ld_library_path() {
  local variant="$1"
  local base_path
  base_path="$(brpc04_ld_library_path)"
  if brpc04_variant_storage_replicated "$variant" ||
     brpc04_bool_enabled "${NOFDB_EVAL_BRPC_ROCKSDB_ENABLE_BLOBFS_BACKEND:-OFF}"; then
    printf '%s:%s\n' "$base_path" "$(brpc04_spdk_ld_library_path "$(brpc04_spdk_root)")"
  else
    printf '%s\n' "$base_path"
  fi
}

brpc04_node_indices_csv_for_count() {
  local count="$1"
  local idx node_idx
  local -a values=()
  if declare -p NOFDB_EVAL_BRPC_ROCKSDB_SERVER_NODE_INDICES >/dev/null 2>&1; then
    [[ "${#NOFDB_EVAL_BRPC_ROCKSDB_SERVER_NODE_INDICES[@]}" -ge "$count" ]] || \
      cloudlab_fail "NOFDB_EVAL_BRPC_ROCKSDB_SERVER_NODE_INDICES has fewer entries than count=$count"
    for ((idx = 0; idx < count; idx++)); do
      values+=("${NOFDB_EVAL_BRPC_ROCKSDB_SERVER_NODE_INDICES[$idx]}")
    done
    brpc04_join_csv "${values[@]}"
    return 0
  fi
  for ((idx = 0; idx < count; idx++)); do
    node_idx="$(cloudlab_node_index_for_host "${NOFDB_EVAL_SERVERS[$idx]}")" || \
      cloudlab_fail "cannot map bRPC/RocksDB server[$idx]=${NOFDB_EVAL_SERVERS[$idx]} to CloudLab node index"
    values+=("$node_idx")
  done
  brpc04_join_csv "${values[@]}"
}

brpc04_node_indices_csv_for_rf() {
  brpc04_node_indices_csv_for_count "$1"
}

brpc04_internal_ips_csv() {
  local count="${1:-${#NOFDB_EVAL_SERVER_IPS[@]}}"
  local -a ips=()
  if [[ -n "${NOFDB_EVAL_CLIENT_IP:-}" ]]; then
    ips+=("$NOFDB_EVAL_CLIENT_IP")
  fi
  local idx
  for ((idx = 0; idx < count; idx++)); do
    ips+=("${NOFDB_EVAL_SERVER_IPS[$idx]}")
  done
  brpc04_join_csv "${ips[@]}"
}

brpc04_source_hosts_for_count() {
  local count="$1"
  local seen="" host idx
  for host in "$NOFDB_EVAL_CLIENT"; do
    case " $seen " in
      *" $host "*) ;;
      *)
        seen+=" $host"
        printf '%s\n' "$host"
        ;;
    esac
  done
  for ((idx = 0; idx < count; idx++)); do
    host="${NOFDB_EVAL_SERVERS[$idx]}"
    case " $seen " in
      *" $host "*) ;;
      *)
        seen+=" $host"
        printf '%s\n' "$host"
        ;;
    esac
  done
}

brpc04_check_internal_network() {
  local label="$1"
  local count="${2:-${#NOFDB_EVAL_SERVERS[@]}}"
  local ips_csv host
  ips_csv="$(brpc04_internal_ips_csv "$count")"
  while IFS= read -r host; do
    cloudlab_ssh_bash "$host" "
set -euo pipefail
label=$(cloudlab_q "$label")
ips_csv=$(cloudlab_q "$ips_csv")
IFS=',' read -r -a ips <<< \"\$ips_csv\"
for target_ip in \"\${ips[@]}\"; do
  if ! timeout 2 bash -c 'exec 3<>/dev/tcp/\$1/22' _ \"\$target_ip\" >/dev/null 2>&1; then
    echo \"internal network gate failed during \$label: host=$(cloudlab_q "$host") target=\$target_ip\" >&2
    exit 61
  fi
done
" || return $?
  done < <(brpc04_source_hosts_for_count "$count")
}

brpc04_check_storage_health() {
  local label="$1"
  local count="${2:-${#NOFDB_EVAL_SERVERS[@]}}"
  local round="${3:-health}"
  local mode="${4:-strict}"
  local remote_stage health_root ips_csv client_rdma_device server_rdma_device rdma_device host safe_host rc attempt attempts delay
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  health_root="$remote_stage/$round/health"
  ips_csv="$(brpc04_internal_ips_csv "$count")"
  client_rdma_device="$(brpc04_client_rdma_device)"
  server_rdma_device="$(brpc04_server_rdma_device)"
  attempts="${NOFDB_EVAL_BRPC_ROCKSDB_HEALTH_RETRY_ATTEMPTS:-3}"
  delay="${NOFDB_EVAL_BRPC_ROCKSDB_HEALTH_RETRY_DELAY_SECONDS:-10}"
  while IFS= read -r host; do
    rdma_device="$server_rdma_device"
    [[ "$host" == "$NOFDB_EVAL_CLIENT" ]] && rdma_device="$client_rdma_device"
    safe_host="$(printf '%s' "$host" | tr -c 'A-Za-z0-9_.-' '_')"
    rc=0
    attempt=1
    while :; do
      rc=0
      cloudlab_ssh_bash "$host" "
	set -euo pipefail
	label=$(cloudlab_q "$label")
	ips_csv=$(cloudlab_q "$ips_csv")
	rdma_device=$(cloudlab_q "$rdma_device")
	health_dir=$(cloudlab_q "$health_root/$safe_host")
	mkdir -p \"\$health_dir\"
	artifact=\"\$health_dir/\${label}.txt\"
	checkpoint_file=\"\$health_dir/dmesg.checkpoint.lines\"
	dmesg_all=\"\$health_dir/\${label}.dmesg.all\"
	dmesg_new=\"\$health_dir/\${label}.dmesg.new\"
	current_dmesg_lines=0
	if sudo -n dmesg >\"\$dmesg_all\" 2>/dev/null || dmesg >\"\$dmesg_all\" 2>/dev/null; then
	  current_dmesg_lines=\"\$(wc -l < \"\$dmesg_all\" | tr -d '[:space:]')\"
	else
	  : >\"\$dmesg_all\"
	fi
	checkpoint_lines=\"\$current_dmesg_lines\"
	if [[ -s \"\$checkpoint_file\" ]]; then
	  checkpoint_lines=\"\$(tr -d '[:space:]' < \"\$checkpoint_file\")\"
	fi
	if [[ ! \"\$checkpoint_lines\" =~ ^[0-9]+$ ]]; then
	  checkpoint_lines=\"\$current_dmesg_lines\"
	fi
	if [[ \"\$current_dmesg_lines\" =~ ^[0-9]+$ && \"\$checkpoint_lines\" =~ ^[0-9]+$ &&
	      \"\$current_dmesg_lines\" -gt \"\$checkpoint_lines\" ]]; then
	  tail -n +\$((checkpoint_lines + 1)) \"\$dmesg_all\" >\"\$dmesg_new\" || : >\"\$dmesg_new\"
	else
	  : >\"\$dmesg_new\"
	fi
	{
	  printf 'label=%s\n' \"\$label\"
	  printf 'host=%s\n' \"\$(hostname -f 2>/dev/null || hostname)\"
	  printf 'timestamp=%s\n' \"\$(date -Is)\"
	  printf 'rdma_device=%s\n' \"\$rdma_device\"
	  printf 'mode=%s\n' $(cloudlab_q "$mode")
	  printf 'dmesg_checkpoint_lines=%s\n' \"\$checkpoint_lines\"
	  printf 'dmesg_current_lines=%s\n' \"\$current_dmesg_lines\"
	  printf '\n[ip_addr]\n'
	  ip -o -4 addr show || true
	  printf '\n[ip_link]\n'
	  ip -o link show || true
  printf '\n[rdma_dev]\n'
  if command -v rdma >/dev/null 2>&1; then
    timeout 5 rdma dev || true
    printf '\n[rdma_link]\n'
    timeout 5 rdma link || true
  else
    printf 'rdma command missing\n'
  fi
  printf '\n[ibv_devices]\n'
	  if command -v ibv_devices >/dev/null 2>&1; then
	    ibv_devices || true
	  else
	    printf 'ibv_devices command missing\n'
	  fi
	  printf '\n[ibv_devinfo]\n'
	  if command -v ibv_devinfo >/dev/null 2>&1; then
	    timeout 8 ibv_devinfo -d \"\$rdma_device\" || true
	  else
	    printf 'ibv_devinfo command missing\n'
	  fi
	  printf '\n[dmesg_new_since_checkpoint]\n'
	  cat \"\$dmesg_new\" || true
	  printf '\n[dmesg_tail]\n'
	  tail -n 240 \"\$dmesg_all\" || true
	} >\"\$artifact\" 2>&1
	IFS=',' read -r -a ips <<< \"\$ips_csv\"
	local_ip=''
	local_iface=''
for ip_value in \"\${ips[@]}\"; do
  iface=\"\$(ip -o -4 addr show | awk -v ip=\"\$ip_value\" '{split(\$4,a,\"/\"); if (a[1] == ip) {print \$2; exit}}')\"
  if [[ -n \"\$iface\" ]]; then
    local_ip=\"\$ip_value\"
    local_iface=\"\$iface\"
    break
  fi
done
if [[ -z \"\$local_ip\" || -z \"\$local_iface\" ]]; then
  echo \"storage health gate failed during \$label: no expected internal IP assigned\" >&2
  cat \"\$artifact\" >&2 || true
  exit 61
fi
if ! ip link show \"\$local_iface\" | grep -q 'state UP'; then
  echo \"storage health gate failed during \$label: iface \$local_iface for \$local_ip is not UP\" >&2
  cat \"\$artifact\" >&2 || true
  exit 61
fi
for target_ip in \"\${ips[@]}\"; do
  if ! timeout 2 bash -c 'exec 3<>/dev/tcp/\$1/22' _ \"\$target_ip\" >/dev/null 2>&1; then
    echo \"storage health gate failed during \$label: target \$target_ip internal tcp/22 unreachable\" >&2
    cat \"\$artifact\" >&2 || true
    exit 61
  fi
done
	if command -v rdma >/dev/null 2>&1; then
	  timeout 5 rdma dev >/dev/null 2>&1 || {
	    echo \"storage health gate failed during \$label: rdma dev failed\" >&2
	    cat \"\$artifact\" >&2 || true
	    printf '%s\n' \"\$current_dmesg_lines\" >\"\$checkpoint_file\"
	    exit 61
	  }
	  timeout 5 rdma link >/dev/null 2>&1 || {
	    echo \"storage health gate failed during \$label: rdma link failed\" >&2
	    cat \"\$artifact\" >&2 || true
	    printf '%s\n' \"\$current_dmesg_lines\" >\"\$checkpoint_file\"
	    exit 61
	  }
	fi
	if command -v ibv_devinfo >/dev/null 2>&1; then
	  if ! timeout 8 ibv_devinfo -d \"\$rdma_device\" >\"\$health_dir/\${label}.ibv_devinfo.check\" 2>&1 ||
	     ! grep -q 'PORT_ACTIVE' \"\$health_dir/\${label}.ibv_devinfo.check\"; then
	    echo \"storage health gate failed during \$label: ibv_devinfo did not report PORT_ACTIVE for \$rdma_device\" >&2
	    cat \"\$artifact\" >&2 || true
	    printf '%s\n' \"\$current_dmesg_lines\" >\"\$checkpoint_file\"
	    exit 61
	  fi
	fi
	if cat \"\$dmesg_new\" |
	   grep -E 'IO_PAGE_FAULT|AMD-Vi: Event logged|firmware fatal|device.*health.*compromised|mlx5_core.*(fatal|syndrome|I/O error|failed)' >/dev/null 2>&1; then
	  echo \"storage health gate failed during \$label: recent kernel log contains NIC/IOMMU error\" >&2
	  cat \"\$artifact\" >&2 || true
	  printf '%s\n' \"\$current_dmesg_lines\" >\"\$checkpoint_file\"
	  exit 61
	fi
	printf '%s\n' \"\$current_dmesg_lines\" >\"\$checkpoint_file\"
	" || rc=$?
      if [[ "$rc" -eq 0 ]]; then
        break
      fi
      if [[ "$mode" == "cleanup_annotation" || "$attempt" -ge "$attempts" ]]; then
        break
      fi
      cloudlab_log "storage health retry: label=$label host=$host rc=$rc attempt=$attempt/$attempts delay=${delay}s"
      sleep "$delay"
      attempt=$((attempt + 1))
    done
    if [[ "$rc" -ne 0 && "$mode" == "cleanup_annotation" ]]; then
      cloudlab_log "storage health cleanup annotation: label=$label host=$host rc=$rc; completed workload data is not invalidated by this cleanup check"
      brpc04_record_cleanup_annotation "$round" "$label" "$host" "$rc"
      continue
    fi
    if [[ "$rc" -ne 0 ]]; then
      return "$rc"
    fi
  done < <(brpc04_source_hosts_for_count "$count")
}

brpc04_record_cleanup_annotation() {
  local round="$1"
  local label="$2"
  local host="$3"
  local rc="$4"
  local status_file="$NOFDB_EVAL_RAW_DIR/brpc_rocksdb_cleanup_annotations.tsv"
  if [[ ! -s "$status_file" ]]; then
    printf 'timestamp_epoch_s\tstage\tround\tlabel\thost\trc\tclassification\n' >"$status_file"
  fi
  printf '%s\tbrpc_rocksdb_variants\t%s\t%s\t%s\t%s\tcleanup_health_annotation\n' \
    "$(date +%s)" "$round" "$label" "$host" "$rc" >>"$status_file"
}

brpc04_recover_storage_rdma() {
  local label="$1"
  local count="${2:-${#NOFDB_EVAL_SERVERS[@]}}"
  local round="${3:-health}"
  brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_AUTO_RDMA_RECOVER 1)" || return 0

  local remote_stage health_root client_rdma_device target_rdma_device rdma_device host safe_host
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  health_root="$remote_stage/$round/health"
  client_rdma_device="$(brpc04_client_rdma_device)"
  target_rdma_device="$(brpc04_target_rdma_device)"
  while IFS= read -r host; do
    rdma_device="$target_rdma_device"
    [[ "$host" == "$NOFDB_EVAL_CLIENT" ]] && rdma_device="$client_rdma_device"
    safe_host="$(printf '%s' "$host" | tr -c 'A-Za-z0-9_.-' '_')"
    cloudlab_ssh_bash "$host" "
set +e
label=$(cloudlab_q "$label")
rdma_device=$(cloudlab_q "$rdma_device")
health_dir=$(cloudlab_q "$health_root/$safe_host")
mkdir -p \"\$health_dir\"
log=\"\$health_dir/\${label}.rdma_recover.log\"
{
  printf 'label=%s\n' \"\$label\"
  printf 'host=%s\n' \"\$(hostname -f 2>/dev/null || hostname)\"
  printf 'timestamp=%s\n' \"\$(date -Is)\"
  printf 'rdma_device=%s\n' \"\$rdma_device\"
  bdf=''
  if [[ -e \"/sys/class/infiniband/\$rdma_device/device\" ]]; then
    bdf=\"\$(basename \"\$(readlink -f \"/sys/class/infiniband/\$rdma_device/device\")\")\"
  fi
  printf 'bdf=%s\n' \"\$bdf\"
  if [[ -n \"\$bdf\" ]] && command -v devlink >/dev/null 2>&1; then
    timeout 8 sudo -n devlink health recover \"pci/\$bdf\" reporter fw_fatal || true
  fi
  sleep 2
  if command -v rdma >/dev/null 2>&1; then
    timeout 5 rdma dev || true
    timeout 5 rdma link || true
  fi
  if command -v ibv_devinfo >/dev/null 2>&1; then
    timeout 8 ibv_devinfo -d \"\$rdma_device\" || true
  fi
} >\"\$log\" 2>&1
exit 0
"
  done < <(brpc04_source_hosts_for_count "$count")
}

brpc04_prepare_common_env() {
  local repo setup_base output_root spdk_root spdk_common prewrite_mount internal_key
  local node_data_devices_csv node_data_bdfs_csv
  repo="$(brpc04_remote_repo)"
  setup_base="$(cloudlab_scalar NOFDB_EVAL_SETUP_BASE "$NOFDB_EVAL_HOME")"
  output_root="$(cloudlab_scalar NOFDB_EVAL_OUTPUT_ROOT "$NOFDB_EVAL_OUTPUT_ROOT")"
  spdk_root="$(brpc04_spdk_root)"
  spdk_common="$(cloudlab_scalar NOFDB_EVAL_SPDK_COMMON_SH "${repo}/setup/evaluation/spdk/spdk_common.sh")"
  prewrite_mount="$(cloudlab_scalar NOFDB_EVAL_PREWRITE_MOUNT_ROOT "/users/${NOFDB_EVAL_USER}/prewrite_scratch")"
  internal_key="$(cloudlab_scalar NOFDB_SMOKE_INTERNAL_KEY "/users/${NOFDB_EVAL_USER}/.ssh/nofdb_internal_ed25519")"
  node_data_devices_csv="$(brpc04_join_csv "${NOFDB_EVAL_NODE_DATA_DEVICES[@]}")"
  node_data_bdfs_csv="$(brpc04_join_csv "${NOFDB_EVAL_NODE_DATA_BDFS[@]}")"

  printf 'NOFDB_PREPARE_REMOTE_REPO_OVERRIDE=%s ' "$(cloudlab_q "$repo")"
  printf 'NOFDB_PREPARE_SETUP_BASE_OVERRIDE=%s ' "$(cloudlab_q "$setup_base")"
  printf 'NOFDB_PREPARE_OUTPUT_ROOT_OVERRIDE=%s ' "$(cloudlab_q "$output_root")"
  printf 'NOFDB_PREPARE_SPDK_ROOT_OVERRIDE=%s ' "$(cloudlab_q "$spdk_root")"
  printf 'NOFDB_PREPARE_SPDK_COMMON_SH_OVERRIDE=%s ' "$(cloudlab_q "$spdk_common")"
  printf 'NOFDB_PREPARE_PREWRITE_MOUNT_ROOT_OVERRIDE=%s ' "$(cloudlab_q "$prewrite_mount")"
  printf 'NOFDB_PREPARE_NODE_DATA_DEVICES_CSV=%s ' "$(cloudlab_q "$node_data_devices_csv")"
  printf 'NOFDB_PREPARE_NODE_DATA_BDFS_CSV=%s ' "$(cloudlab_q "$node_data_bdfs_csv")"
  printf 'NOFDB_SMOKE_INTERNAL_KEY=%s ' "$(cloudlab_q "$internal_key")"
  printf 'NOFDB_SMOKE_ALLOW_UNMOUNT_PREWRITE=%s ' "$(cloudlab_q "${NOFDB_EVAL_BRPC_ROCKSDB_ALLOW_UNMOUNT_PREWRITE:-1}")"
  printf 'NOFDB_SMOKE_ALLOW_UNMOUNT_DATA_MOUNTS=%s ' "$(cloudlab_q "${NOFDB_EVAL_BRPC_ROCKSDB_ALLOW_UNMOUNT_DATA_MOUNTS:-1}")"
  printf 'NOFDB_SMOKE_ALLOW_WIPE_SIGNATURES=%s ' "$(cloudlab_q "${NOFDB_EVAL_BRPC_ROCKSDB_ALLOW_WIPE_SIGNATURES:-1}")"
  printf 'NOFDB_SMOKE_ALLOW_CLEAN_KERNEL_NVMET=%s' "$(cloudlab_q "${NOFDB_EVAL_BRPC_ROCKSDB_ALLOW_CLEAN_KERNEL_NVMET:-1}")"
}

brpc04_build_replicated_bdev_json() {
  local variant="$1"
  local rf="$2"
  local host_ip="$3"
  local prefix="$4"
  local split_count="${5:-0}"
  local nvmf_port="${6:-4420}"
  local local_idx="${7:-0}"
  local local_bdev="${8:-$(brpc04_target_local_bdev "$local_idx")}"
  local local_bdf="${9:-}"
  local topology_count="${10:-$rf}"
  local replica_idx target_idx target_ip controller_name nqn host_svcid base_bdevs preferred base_bdev
  local trace_json trace_sample_rate trace_max_events
  base_bdevs=""
  trace_json="false"
  if brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_REP_BDEV_TRACE 0)"; then
    trace_json="true"
  fi
  trace_sample_rate="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_REP_BDEV_TRACE_SAMPLE_RATE 100)"
  trace_max_events="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_REP_BDEV_TRACE_MAX_EVENTS 200000)"
  [[ "$topology_count" =~ ^[0-9]+$ && "$topology_count" -gt 0 ]] || \
    cloudlab_fail "invalid storage topology count for $variant: $topology_count"
  [[ "$rf" =~ ^[0-9]+$ && "$rf" -gt 0 && "$rf" -le "$topology_count" ]] || \
    cloudlab_fail "invalid storage RF=$rf for topology_count=$topology_count variant=$variant"
  [[ "$local_idx" =~ ^[0-9]+$ && "$local_idx" -lt "$topology_count" ]] || \
    cloudlab_fail "local replica index $local_idx is outside topology_count=$topology_count for $variant"
  cat <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
JSON
  for ((replica_idx = 0; replica_idx < rf; replica_idx++)); do
    target_idx=$(((local_idx + replica_idx) % topology_count))
    controller_name="${prefix}RepNvmf$((target_idx + 1))"
    target_ip="${NOFDB_EVAL_SERVER_IPS[$target_idx]}"
    nqn="nqn.2024-12.io.spdk:${target_idx}"
    host_svcid="$((4430 + target_idx + 1))"
    if [[ "$target_idx" -eq "$local_idx" ]]; then
      if [[ -n "$local_bdf" ]]; then
        controller_name="$(brpc04_controller_from_bdev "$local_bdev")"
        base_bdev="$local_bdev"
        controller_bdev="${controller_name}n1"
        cat <<JSON
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "PCIe",
            "traddr": "${local_bdf}"
          }
        },
JSON
        if [[ "$split_count" =~ ^[0-9]+$ && "$split_count" -gt 1 ]]; then
          cat <<JSON
        {
          "method": "bdev_split_create",
          "params": {
            "base_bdev": "${controller_bdev}",
            "split_count": ${split_count}
          }
        },
JSON
        fi
      else
        base_bdev="$local_bdev"
      fi
      preferred="$base_bdev"
      if [[ -n "$base_bdevs" ]]; then
        base_bdevs+=", "
      fi
      base_bdevs+="\"${base_bdev}\""
      continue
    fi
    if [[ -n "$base_bdevs" ]]; then
      base_bdevs+=", "
    fi
    base_bdev="${controller_name}n$(brpc04_remote_nsid_for_split "$target_idx" "$local_idx")"
    base_bdevs+="\"${base_bdev}\""
    cat <<JSON
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "rdma",
            "adrfam": "IPv4",
            "traddr": "${target_ip}",
            "trsvcid": "${nvmf_port}",
            "subnqn": "${nqn}",
            "hostaddr": "${host_ip}",
            "hostsvcid": "${host_svcid}"
          }
        },
JSON
  done
  cat <<JSON
        {
          "method": "bdev_replicated_create",
          "params": {
            "name": "ReplicatedBdev0",
            "base_bdevs": [${base_bdevs}],
            "preferred_read_replica": "${preferred}",
            "enable_metrics": true,
            "enable_attribution_monitor": true,
            "collect_latency": true,
            "enable_trace": ${trace_json},
            "trace_sample_rate": ${trace_sample_rate},
            "trace_max_events": ${trace_max_events}
          }
        },
JSON
  cat <<JSON
        {
          "method": "bdev_wait_for_examine"
        }
      ]
    }
  ]
}
JSON
}

brpc04_build_on_host() {
  local host="$1"
  local upstream_version="$2"
  local common_prefix="$3"
  local brpc_prefix="$4"
  local rocksdb_prefix="$5"
  local ycsb_build="$6"
  local server_build="$7"

  cloudlab_log "build bRPC/RocksDB baseline with upstream bRPC ${upstream_version} on ${host}"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
repo=$(cloudlab_q "$NOFDB_EVAL_REMOTE_REPO")
env \
  NOFDB_REPO_ROOT=\"\$repo\" \
  NOFDB_BRPC_SOURCE_KIND=upstream \
  NOFDB_UPSTREAM_BRPC_VERSION=$(cloudlab_q "$upstream_version") \
  NOFDB_COMMON_PREFIX=$(cloudlab_q "$common_prefix") \
  NOFDB_BRPC_PREFIX=$(cloudlab_q "$brpc_prefix") \
	  NOFDB_NATIVE_ROCKSDB_PREFIX=$(cloudlab_q "$rocksdb_prefix") \
	  NOFDB_YCSB_BUILD_DIR=$(cloudlab_q "$ycsb_build") \
	  NOFDB_BRPC_ROCKSDB_SERVER_BUILD_DIR=$(cloudlab_q "$server_build") \
	  NOFDB_SPDK_ROOT=$(cloudlab_q "$(brpc04_spdk_root)") \
	  NOFDB_YCSB_TWITTER_TRACE=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE OFF)") \
	  NOFDB_BRPC_ROCKSDB_ENABLE_BLOBFS_BACKEND=$(cloudlab_q "${NOFDB_EVAL_BRPC_ROCKSDB_ENABLE_BLOBFS_BACKEND:-OFF}") \
	  bash \"\$repo/setup/evaluation/02_motivation_nvmf/block_vs_kv_write/build_brpc_rocksdb_baseline.sh\"
"
}

brpc04_build() {
  local force_build upstream_version brpc_prefix common_prefix rocksdb_prefix ycsb_build server_build
  force_build="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_FORCE_BUILD 1)"
  if ! brpc04_bool_enabled "$force_build"; then
    cloudlab_log "skip bRPC/RocksDB upstream build; NOFDB_EVAL_BRPC_ROCKSDB_FORCE_BUILD=0"
    return 0
  fi

  upstream_version="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_UPSTREAM_VERSION 1.11.0)"
  common_prefix="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_COMMON_PREFIX "${NOFDB_EVAL_REMOTE_REPO}/build/prefix/common")"
  brpc_prefix="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BRPC_PREFIX "${NOFDB_EVAL_REMOTE_REPO}/build/prefix/brpc-upstream-${upstream_version}-rdma")"
  rocksdb_prefix="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_ROCKSDB_PREFIX "${NOFDB_EVAL_REMOTE_REPO}/build/prefix/rocksdb-7.0.1")"
  ycsb_build="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_YCSB_BUILD_DIR "${NOFDB_EVAL_REMOTE_REPO}/build/deps/ycsb-brpc-rocksdb-upstream")"
  server_build="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SERVER_BUILD_DIR "${NOFDB_EVAL_REMOTE_REPO}/build/deps/brpc-rocksdb-server-upstream")"

  local -a build_hosts=()
  local host seen="" safe log pid rc parallel idx
  for host in "$NOFDB_EVAL_CLIENT" "${NOFDB_EVAL_SERVERS[@]}"; do
    case " $seen " in
      *" $host "*)
        ;;
      *)
        build_hosts+=("$host")
        seen+=" $host"
        ;;
    esac
  done

  parallel="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_PARALLEL_BUILD 0)"
  if brpc04_bool_enabled "$parallel"; then
    local -a pids=()
    local -a logs=()
    for host in "${build_hosts[@]}"; do
      safe="${host//[^A-Za-z0-9_.-]/_}"
      log="$NOFDB_EVAL_RAW_DIR/build_brpc_rocksdb_${safe}.txt"
      logs+=("$log")
      (
        brpc04_build_on_host "$host" "$upstream_version" "$common_prefix" "$brpc_prefix" "$rocksdb_prefix" "$ycsb_build" "$server_build"
      ) >"$log" 2>&1 &
      pids+=("$!")
    done

    rc=0
    for idx in "${!pids[@]}"; do
      pid="${pids[$idx]}"
      log="${logs[$idx]}"
      if ! wait "$pid"; then
        rc=1
        cloudlab_log "bRPC/RocksDB build failed; tail of $log"
        tail -120 "$log" >&2 || true
      fi
    done
    [[ "$rc" -eq 0 ]] || cloudlab_fail "bRPC/RocksDB build failed on at least one host"
  else
    for host in "${build_hosts[@]}"; do
      safe="${host//[^A-Za-z0-9_.-]/_}"
      log="$NOFDB_EVAL_RAW_DIR/build_brpc_rocksdb_${safe}.txt"
      brpc04_build_on_host "$host" "$upstream_version" "$common_prefix" "$brpc_prefix" "$rocksdb_prefix" "$ycsb_build" "$server_build" >"$log" 2>&1
    done
  fi
}

brpc04_server_binary() {
  printf '%s/rocksdb_server_brpc\n' "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SERVER_BUILD_DIR "${NOFDB_EVAL_REMOTE_REPO}/build/deps/brpc-rocksdb-server-upstream")"
}

brpc04_ycsb_binary() {
  printf '%s/ycsb\n' "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_YCSB_BUILD_DIR "${NOFDB_EVAL_REMOTE_REPO}/build/deps/ycsb-brpc-rocksdb-upstream")"
}

brpc04_rdma_device() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RDMA_DEVICE "$NOFDB_EVAL_MLX_DEVICE"
}

brpc04_client_rdma_device() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_CLIENT_RDMA_DEVICE "$(brpc04_rdma_device)"
}

brpc04_server_rdma_device() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SERVER_RDMA_DEVICE "$(brpc04_rdma_device)"
}

brpc04_target_rdma_device() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_TARGET_RDMA_DEVICE "$(brpc04_server_rdma_device)"
}

brpc04_rdma_pool_initial_mb() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RDMA_POOL_INITIAL_MB 1024
}

brpc04_rdma_pool_increase_mb() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RDMA_POOL_INCREASE_MB 1024
}

brpc04_rdma_pool_max_regions() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RDMA_POOL_MAX_REGIONS 4
}

brpc04_rdma_prepared_qp_cnt() {
  cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RDMA_PREPARED_QP_CNT 1024
}

brpc04_wait_server() {
  local host="$1"
  local pid_file="$2"
  local timeout_seconds wait_host_log rc
  timeout_seconds="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SERVER_READY_TIMEOUT_SECONDS 90)"
  wait_host_log="$(mktemp "${TMPDIR:-/tmp}/brpc04_wait_server.XXXXXX")"
  set +e
  cloudlab_ssh_bash "$host" "
	set +e
	pid_file=$(cloudlab_q "$pid_file")
	timeout_seconds=$(cloudlab_q "$timeout_seconds")
	server_dir=\"\$(dirname \"\$pid_file\")\"
	server_meta=\"\$server_dir/server.meta\"
	server_address=\"\$(awk -F= '\$1==\"server_address\" {print \$2}' \"\$server_meta\" 2>/dev/null | tail -n 1)\"
	stdout_log=\"\$server_dir/server.stdout.log\"
	stderr_log=\"\$server_dir/server.stderr.log\"
	deadline=\$((SECONDS + timeout_seconds))
	while [[ \"\$SECONDS\" -lt \"\$deadline\" ]]; do
	  if [[ -s \"\$pid_file\" ]]; then
	    pid=\"\$(cat \"\$pid_file\")\"
	    if ! kill -0 \"\$pid\" >/dev/null 2>&1 && ! sudo -n kill -0 \"\$pid\" >/dev/null 2>&1; then
	      resolved_pid=''
	      if [[ -n \"\$server_address\" ]]; then
	        resolved_pid=\"\$(ps -eo pid=,comm=,args= | awk -v addr=\"\$server_address\" '\$2 ~ /^rocksdb_server/ && index(\$0, addr) {print \$1; exit}')\"
	      fi
	      if [[ -n \"\$resolved_pid\" ]] && { kill -0 \"\$resolved_pid\" >/dev/null 2>&1 || sudo -n kill -0 \"\$resolved_pid\" >/dev/null 2>&1; }; then
	        printf '%s\n' \"\$resolved_pid\" > \"\$pid_file\"
	        pid=\"\$resolved_pid\"
	      else
	      echo \"bRPC/RocksDB server exited before ready: \$pid_file pid=\$pid\" >&2
	      tail -80 \"\$stdout_log\" >&2 2>/dev/null || true
	      tail -120 \"\$stderr_log\" >&2 2>/dev/null || true
	      exit 70
	      fi
	    fi
	    if grep -Eq 'Server listening on|serving on port' \"\$stdout_log\" \"\$stderr_log\" 2>/dev/null; then
	      printf 'server-ready host=%s pid=%s address=%s\n' \
	        \"\$(hostname -f 2>/dev/null || hostname)\" \"\$pid\" \"\$server_address\"
	      exit 0
	    fi
	  fi
	  sleep 1
	done
	echo \"bRPC/RocksDB server did not become ready: \$pid_file\" >&2
	tail -80 \"\$stdout_log\" >&2 2>/dev/null || true
	tail -120 \"\$stderr_log\" >&2 2>/dev/null || true
	exit 70
	" >"$wait_host_log" 2>&1
  rc=$?
  set -e
  cat "$wait_host_log"
  if grep -q '^server-ready host=' "$wait_host_log"; then
    if [[ "$rc" -ne 0 ]]; then
      cloudlab_log "bRPC/RocksDB wait-server host=$host rc=$rc ignored_after_ready_marker"
    fi
    rm -f "$wait_host_log"
    return 0
  fi
  rm -f "$wait_host_log"
  return "$rc"
}

brpc04_write_round_env() {
  local path="$1"
  local variant="$2"
  local phase="$3"
  local rf="$4"
  local threads="$5"
  local kv_size="$6"
  local record_count="$7"
  local operation_count="$8"
  local replication_mode="$9"
  local storage_backend="${10}"
  local workload_override="${11:-}"
  local workload content
  if [[ -n "$workload_override" ]]; then
    workload="$workload_override"
  else
    case "$phase" in
      load)
        workload="random_write"
        ;;
      run)
        workload="random_read"
        ;;
      *)
        cloudlab_fail "unknown bRPC/RocksDB phase for round.env: $phase"
        ;;
    esac
  fi
  content="system=$variant
workload=$workload
phase=$phase
replication_factor=$rf
kv_size=$kv_size
threads=$threads
record_count=$record_count
operation_count=$operation_count
read_consistency=ONE
write_consistency=ALL
durability_mode=ack_durable
brpc_source=upstream_apache_brpc_1.11.0
server_mode=$replication_mode
storage_backend=$storage_backend
"
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "mkdir -p $(cloudlab_q "$(dirname "$path")"); cat > $(cloudlab_q "$path") <<'NOFDB_REMOTE_ENV'
$content
NOFDB_REMOTE_ENV
	"
}

brpc04_set_array_from_config() {
  local target_name="$1"
  local var_name="$2"
  shift 2
  if declare -p "$var_name" >/dev/null 2>&1; then
    cloudlab_set_array_from_config "$target_name" "$var_name"
  else
    eval "$target_name=(\"\$@\")"
  fi
}

brpc04_run_workloads() {
  local -a values=()
  brpc04_set_array_from_config values NOFDB_EVAL_YCSB_RUN_WORKLOADS workloada workloadb workloadc workloadd workloadf
  printf '%s\n' "${values[@]}"
}

brpc04_phase_label() {
  local phase="$1"
  local workload="${2:-}"
  if [[ "$phase" == "run" && -n "$workload" ]]; then
    printf 'run_%s\n' "$workload"
  else
    printf '%s\n' "$phase"
  fi
}

brpc04_record_step_status() {
  local variant="$1"
  local round="$2"
  local step="$3"
  local rc="$4"
  local status_file="$NOFDB_EVAL_RAW_DIR/brpc_rocksdb_variants_status.tsv"
  local status="ok"
  [[ "$rc" -eq 0 ]] || status="failed"
  if [[ ! -s "$status_file" ]]; then
    printf 'timestamp_epoch_s\tstage\tsystem\tround\tstep\trc\tstatus\n' >"$status_file"
  fi
  printf '%s\tbrpc_rocksdb_variants\t%s\t%s\t%s\t%s\t%s\n' \
    "$(date +%s)" "$variant" "$round" "$step" "$rc" "$status" >>"$status_file"
}

brpc04_run_step() {
  local variant="$1"
  local round="$2"
  local step="$3"
  shift 3
  "$@"
  local rc=$?
  brpc04_record_step_status "$variant" "$round" "$step" "$rc"
  return "$rc"
}

brpc04_ycsb_artifact_complete() {
  local phase="$1"
  local client_phase_dir="$2"
  local expected_count="$3"
  local wrapper_rc="$4"
  local retries retry_sleep

  retries="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_ARTIFACT_COMPLETE_RETRIES 30)"
  retry_sleep="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_ARTIFACT_COMPLETE_RETRY_SLEEP_SEC 1)"

  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
phase=$(cloudlab_q "$phase")
client_phase_dir=$(cloudlab_q "$client_phase_dir")
expected_count=$(cloudlab_q "$expected_count")
wrapper_rc=$(cloudlab_q "$wrapper_rc")
retries=$(cloudlab_q "$retries")
retry_sleep=$(cloudlab_q "$retry_sleep")
rc_file=\"\$client_phase_dir/\${phase}.rc\"
export_file=\"\$client_phase_dir/\${phase}.export.log\"
stderr_file=\"\$client_phase_dir/\${phase}.stderr.log\"
warning_file=\"\$client_phase_dir/\${phase}.wrapper_warning.log\"

attempt=0
remote_rc=\"\"
while true; do
  complete=0
  if [[ -s \"\$rc_file\" ]]; then
    remote_rc=\"\$(tr -d '[:space:]' < \"\$rc_file\")\"
    rc_allows_complete=0
    if [[ \"\$remote_rc\" == \"0\" ]]; then
      rc_allows_complete=1
    elif [[ \"\$phase\" == run* ]] &&
         [[ -s \"\$stderr_file\" ]] &&
         grep -q 'PAUSE after run failed' \"\$stderr_file\"; then
      rc_allows_complete=1
    fi
    if [[ \"\$rc_allows_complete\" == 1 && -s \"\$export_file\" ]]; then
      case \"\$phase\" in
        load)
          if grep -Eq \"^# Loading records:[[:space:]]*\${expected_count}[[:space:]]*$\" \"\$export_file\"; then
            complete=1
          fi
          ;;
        run|run_*)
          if grep -Eq \"^# Run operations:[[:space:]]*\${expected_count}[[:space:]]*$\" \"\$export_file\"; then
            complete=1
          fi
          ;;
        *)
          exit 1
          ;;
      esac
    fi
  fi
  [[ \"\$complete\" -eq 1 ]] && break
  [[ \"\$attempt\" -ge \"\$retries\" ]] && exit 1
  attempt=\$((attempt + 1))
  sleep \"\$retry_sleep\"
done

{
  printf 'classification\\tartifact_complete_after_wrapper_failure\\n'
  printf 'wrapper_rc\\t%s\\n' \"\$wrapper_rc\"
  printf 'remote_rc\\t%s\\n' \"\$remote_rc\"
  printf 'expected_count\\t%s\\n' \"\$expected_count\"
  printf 'artifact_retry_attempts\\t%s\\n' \"\$attempt\"
  printf 'export_file\\t%s\\n' \"\$export_file\"
} > \"\$warning_file\"
"
}

brpc04_start_nof_targets() {
  local variant="$1"
  local round="$2"
  local rf="$3"
  local target_count="${4:-$rf}"
  local remote_stage repo target_log_root target_shm_id command
  local server_hosts_csv server_ips_csv server_node_indices_csv
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  repo="$(brpc04_remote_repo)"
  target_log_root="$remote_stage/$round/prepare_nof_targets"
  target_shm_id="$(brpc04_target_spdk_shm_id)"
  target_split_count=0
  target_skip_local_split_ns=0
  if brpc04_variant_storage_replicated "$variant"; then
    target_count="${4:-$(brpc04_variant_app_server_count "$variant" "$rf")}"
    target_split_count="$target_count"
    target_skip_local_split_ns=1
  fi
  server_hosts_csv="$(brpc04_join_csv "${NOFDB_EVAL_SERVERS[@]:0:target_count}")"
  server_ips_csv="$(brpc04_join_csv "${NOFDB_EVAL_SERVER_IPS[@]:0:target_count}")"
  server_node_indices_csv="$(brpc04_node_indices_csv_for_count "$target_count")"

  cloudlab_log "start NoF targets for $variant round=$round RF=$rf target_count=$target_count target_log_root=$target_log_root"
  brpc04_recover_storage_rdma "recover-pre-${variant}-${round}-nof-targets" "$target_count" "$round"
  brpc04_check_storage_health "pre-${variant}-${round}-nof-targets" "$target_count" "$round" || return $?
  command="env $(brpc04_prepare_common_env) NOFDB_PREPARE_CLIENT_OVERRIDE=$(cloudlab_q "$NOFDB_EVAL_CLIENT") NOFDB_PREPARE_SERVER_HOSTS_CSV=$(cloudlab_q "$server_hosts_csv") NOFDB_PREPARE_SERVER_IPS_CSV=$(cloudlab_q "$server_ips_csv") NOFDB_PREPARE_SERVER_NODE_INDICES_CSV=$(cloudlab_q "$server_node_indices_csv") NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE=0 NOFDB_SMOKE_SPDK_SHM_ID=$(cloudlab_q "$target_shm_id") NOFDB_SMOKE_NVMF_CPU_MASK=$(cloudlab_q "$(brpc04_target_nvmf_cpu_mask)") NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS=$(cloudlab_q "$(brpc04_target_nvmf_reserved_core_ids)") NOFDB_SMOKE_TARGET_APP=spdk_tgt NOFDB_SMOKE_NVMF_TRANSPORT=rdma NOFDB_SMOKE_RDMA_ALLOWED_DEVICES=$(cloudlab_q "$(brpc04_target_rdma_device)") NOFDB_SMOKE_NVMF_SPLIT_COUNT=$(cloudlab_q "$target_split_count") NOFDB_SMOKE_NVMF_SKIP_LOCAL_SPLIT_NS=$(cloudlab_q "$target_skip_local_split_ns") NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") bash $(cloudlab_q "$repo/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") start"
  BRPC04_ACTIVE_TARGET_LOG_ROOT="$target_log_root"
  cloudlab_ssh_bash "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" "$command" || return $?
  brpc04_check_storage_health "post-${variant}-${round}-nof-targets" "$target_count" "$round"
}

brpc04_stop_nof_targets() {
  local round="$1"
  local rf="$2"
  local target_log_root="$3"
  local target_count="${4:-$rf}"
  [[ -n "$target_log_root" ]] || return 0

  local repo target_shm_id command server_hosts_csv server_ips_csv server_node_indices_csv
  repo="$(brpc04_remote_repo)"
  target_shm_id="$(brpc04_target_spdk_shm_id)"
  target_split_count="$target_count"
  server_hosts_csv="$(brpc04_join_csv "${NOFDB_EVAL_SERVERS[@]:0:target_count}")"
  server_ips_csv="$(brpc04_join_csv "${NOFDB_EVAL_SERVER_IPS[@]:0:target_count}")"
  server_node_indices_csv="$(brpc04_node_indices_csv_for_count "$target_count")"

  cloudlab_log "stop NoF targets round=$round RF=$rf target_count=$target_count"
  command="timeout 120s env $(brpc04_prepare_common_env) NOFDB_PREPARE_CLIENT_OVERRIDE=$(cloudlab_q "$NOFDB_EVAL_CLIENT") NOFDB_PREPARE_SERVER_HOSTS_CSV=$(cloudlab_q "$server_hosts_csv") NOFDB_PREPARE_SERVER_IPS_CSV=$(cloudlab_q "$server_ips_csv") NOFDB_PREPARE_SERVER_NODE_INDICES_CSV=$(cloudlab_q "$server_node_indices_csv") NOFDB_PREPARE_SKIP_COLOCATED_TARGET_NVMF_OVERRIDE=0 NOFDB_SMOKE_SPDK_SHM_ID=$(cloudlab_q "$target_shm_id") NOFDB_SMOKE_NVMF_CPU_MASK=$(cloudlab_q "$(brpc04_target_nvmf_cpu_mask)") NOFDB_SMOKE_NVMF_RESERVED_CORE_IDS=$(cloudlab_q "$(brpc04_target_nvmf_reserved_core_ids)") NOFDB_SMOKE_TARGET_APP=spdk_tgt NOFDB_SMOKE_NVMF_TRANSPORT=rdma NOFDB_SMOKE_RDMA_ALLOWED_DEVICES=$(cloudlab_q "$(brpc04_target_rdma_device)") NOFDB_SMOKE_NVMF_SPLIT_COUNT=$(cloudlab_q "$target_split_count") NOFDB_SMOKE_NVMF_SKIP_LOCAL_SPLIT_NS=1 NOFDB_SMOKE_TARGET_LOG_ROOT=$(cloudlab_q "$target_log_root") bash $(cloudlab_q "$repo/test/nofdb/verification/smoke/prepare_nof_smoke_env.sh") stop"
  cloudlab_ssh_bash "${NOFDB_EVAL_NOF_CONTROL_HOST:-$NOFDB_EVAL_CLIENT}" "$command" || true
}

brpc04_wait_shared_spdk_primary() {
  local rf="$1"
  local target_log_root="$2"
  local target_count="${3:-$rf}"
  local target_shm_id spdk_root idx host wait_host_log rc
  target_shm_id="$(brpc04_target_spdk_shm_id)"
  spdk_root="$(brpc04_spdk_root)"

  for ((idx = 0; idx < target_count; idx++)); do
    host="${NOFDB_EVAL_SERVERS[$idx]}"
    wait_host_log="$(mktemp "${TMPDIR:-/tmp}/brpc04_wait_shared_spdk.XXXXXX")"
    set +e
    cloudlab_ssh_bash "$host" "
set -euo pipefail
spdk_root=$(cloudlab_q "$spdk_root")
target_idx=$(cloudlab_q "$idx")
target_shm_id=$(cloudlab_q "$target_shm_id")
target_log_root=$(cloudlab_q "$target_log_root")
sock=\"/var/tmp/nofdb-smoke-spdk-\${target_idx}.sock\"
run_dir=\"/var/run/dpdk/spdk\${target_shm_id}\"
pid_file=\"\$target_log_root/server_\${target_idx}/nvmf_tgt.pid\"
wait_log=\"\$target_log_root/server_\${target_idx}/wait_shared_spdk_primary.log\"
: >\"\$wait_log\"
for _ in \$(seq 1 30); do
  target_alive=0
  if [[ -s \"\$pid_file\" ]]; then
    target_pid=\"\$(cat \"\$pid_file\")\"
    if sudo -n kill -0 \"\$target_pid\" >/dev/null 2>&1 || kill -0 \"\$target_pid\" >/dev/null 2>&1; then
      target_alive=1
    fi
  elif ps -eo pid=,args= | awk -v sock=\"\$sock\" 'index(\$0, sock) && \$2 ~ /(^|\\/)(nvmf|spdk_tgt)$/ && index(\$0, \" -i \") {found=1; exit} END {exit !found}'; then
    target_alive=1
  fi
  run_dir_ready=0
  rpc_ready=0
  sudo -n test -d \"\$run_dir\" >/dev/null 2>&1 && run_dir_ready=1
  sudo -n \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" framework_get_subsystems >/dev/null 2>\"\$wait_log.rpc.err\" && rpc_ready=1
  printf 'attempt=%s target_alive=%s run_dir_ready=%s rpc_ready=%s pid_file=%s sock=%s run_dir=%s\n' \
    \"\$_\" \"\$target_alive\" \"\$run_dir_ready\" \"\$rpc_ready\" \"\$pid_file\" \"\$sock\" \"\$run_dir\" >>\"\$wait_log\"
	  if [[ \"\$run_dir_ready\" == \"1\" && \"\$rpc_ready\" == \"1\" ]]; then
	    printf 'ready host=%s target_idx=%s sock=%s run_dir=%s\n' \
	      \"\$(hostname -f 2>/dev/null || hostname)\" \"\$target_idx\" \"\$sock\" \"\$run_dir\"
	    exit 0
	  fi
  sleep 1
done
echo \"shared SPDK primary is not ready: host=\$(hostname -f 2>/dev/null || hostname) target_idx=\$target_idx sock=\$sock run_dir=\$run_dir\" >&2
tail -n 30 \"\$wait_log\" >&2 || true
tail -n 20 \"\$wait_log.rpc.err\" >&2 || true
ps -eo pid=,comm=,args= | grep -E \"nvmf|spdk_tgt|rocksdb_server_brpc|spdk_mkfs\" | grep -v grep >&2 || true
	sudo -n ls -la \"\$run_dir\" >&2 || true
exit 62
    " >"$wait_host_log" 2>&1
    rc=$?
    set -e
    cat "$wait_host_log"
    if grep -q '^ready host=' "$wait_host_log"; then
      if [[ "$rc" -ne 0 ]]; then
        cloudlab_log "bRPC/RocksDB wait-shared-spdk host=$host target_idx=$idx rc=$rc ignored_after_ready_marker"
      fi
      rm -f "$wait_host_log"
      continue
    fi
    rm -f "$wait_host_log"
    [[ "$rc" -eq 0 ]] || return "$rc"
  done
}

brpc04_prepare_blobfs_backend() {
  local variant="$1"
  local round="$2"
  local rf="$3"
  local idx="$4"
  local host="$5"
  local host_ip="$6"
  local server_dir="$7"
  local config_b64 split_count blobfs_bdev target_shm_id local_bdev local_node_idx local_bdf trace_enabled
  split_count="$(brpc04_variant_app_server_count "$variant" "$rf")"
  blobfs_bdev="ReplicatedBdev0"
  target_shm_id="$(brpc04_target_spdk_shm_id)"
  trace_enabled="0"
  if brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_REP_BDEV_TRACE 0)"; then
    trace_enabled="1"
  fi
  if declare -p NOFDB_EVAL_BRPC_ROCKSDB_SERVER_NODE_INDICES >/dev/null 2>&1; then
    [[ "$idx" -lt "${#NOFDB_EVAL_BRPC_ROCKSDB_SERVER_NODE_INDICES[@]}" ]] || \
      cloudlab_fail "NOFDB_EVAL_BRPC_ROCKSDB_SERVER_NODE_INDICES has no entry for BlobFS server idx=$idx"
    local_node_idx="${NOFDB_EVAL_BRPC_ROCKSDB_SERVER_NODE_INDICES[$idx]}"
  else
    local_node_idx="$(cloudlab_node_index_for_host "$host")" || \
      cloudlab_fail "cannot map BlobFS local host $host to CloudLab node index"
  fi
  local_bdf="${NOFDB_EVAL_NODE_DATA_BDFS[$local_node_idx]:-}"
  [[ -n "$local_bdf" ]] || cloudlab_fail "missing BlobFS local data BDF for host=$host node_index=$local_node_idx"
  local_bdev="$(brpc04_target_local_bdev "$idx")"
  config_b64="$(brpc04_build_replicated_bdev_json "$variant" "$rf" "$host_ip" "BrpcBlobfs" "$split_count" 4420 "$idx" "$local_bdev" "$local_bdf" "$split_count" | base64 | tr -d '\n')"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
spdk_root=$(cloudlab_q "$(brpc04_spdk_root)")
spdk_ld_path=$(cloudlab_q "$(brpc04_spdk_ld_library_path "$(brpc04_spdk_root)")")
rdma_allowed_devices=$(cloudlab_q "$(brpc04_server_rdma_device)")
config_json=\"\$server_dir/replicated_blobfs.json\"
blobfs_bdev=$(cloudlab_q "$blobfs_bdev")
split_count=$(cloudlab_q "$split_count")
target_shm_id=$(cloudlab_q "$target_shm_id")
trace_enabled=$(cloudlab_q "$trace_enabled")
target_sock=$(cloudlab_q "$(brpc04_target_sock "$idx")")
target_run_dir=\"/var/run/dpdk/spdk\${target_shm_id}\"
local_bdev=$(cloudlab_q "$local_bdev")
local_controller=$(cloudlab_q "$(brpc04_controller_from_bdev "$local_bdev")")
mkfs_cpu_mask=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BLOBFS_MKFS_CPU_MASK 0x4)")
mkfs_mem_mb=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BLOBFS_MKFS_MEM_MB 2048)")
mkdir -p \"\$server_dir\"
printf '%s' $(cloudlab_q "$config_b64") | base64 -d > \"\$config_json\"
grep -q '\"trtype\": \"PCIe\"' \"\$config_json\"
	grep -q \"\\\"preferred_read_replica\\\": \\\"\${local_bdev}\\\"\" \"\$config_json\"
	for _ in \$(seq 1 30); do
	  if sudo -n test -d \"\$target_run_dir\" &&
	     sudo -n \"\$spdk_root/scripts/rpc.py\" -s \"\$target_sock\" framework_get_subsystems >/dev/null 2>&1; then
	    break
	  fi
	  sleep 1
	done
	sudo -n test -d \"\$target_run_dir\" || {
	  echo \"missing shared SPDK primary run dir: \$target_run_dir\" >&2
	  exit 79
	}
sudo rm -f /var/tmp/spdk.sock /var/tmp/spdk.sock.lock /var/tmp/spdk_cpu_lock_* >/dev/null 2>&1 || true
sudo env LD_LIBRARY_PATH=\"\$spdk_ld_path\" NOFDB_SPDK_IOVA_MODE=va SPDK_RDMA_ALLOWED_DEVICES=\"\$rdma_allowed_devices\" \
  \"\$spdk_root/test/blobfs/mkfs/mkfs\" \"\$config_json\" \"\$blobfs_bdev\" \
  -i \"\$target_shm_id\" --iova-mode va -m \"\$mkfs_cpu_mask\" -s \"\$mkfs_mem_mb\" \
  >\"\$server_dir/blobfs_mkfs.stdout.log\" 2>\"\$server_dir/blobfs_mkfs.stderr.log\" || {
    cat \"\$server_dir/blobfs_mkfs.stderr.log\" >&2 || true
    exit 80
  }
grep -Fq \"Initializing filesystem on bdev \${blobfs_bdev}...done.\" \"\$server_dir/blobfs_mkfs.stdout.log\" || {
  cat \"\$server_dir/blobfs_mkfs.stdout.log\" >&2 || true
  cat \"\$server_dir/blobfs_mkfs.stderr.log\" >&2 || true
  exit 81
}
{
  printf 'storage_backend=%s\n' 'blobfs_rep_bdev'
  printf 'config_json=%s\n' \"\$config_json\"
  printf 'blobfs_bdev=%s\n' \"\$blobfs_bdev\"
  printf 'monitor_bdev=%s\n' 'ReplicatedBdev0'
  printf 'trace_enabled=%s\n' \"\$trace_enabled\"
  printf 'frontend_bdev=%s\n' \"\$blobfs_bdev\"
  printf 'split_count=%s\n' \"\$split_count\"
  printf 'topology_count=%s\n' \"\$split_count\"
  printf 'target_shm_id=%s\n' \"\$target_shm_id\"
  printf 'local_replica_bdev=%s\n' $(cloudlab_q "$local_bdev")
  printf 'local_replica_bdf=%s\n' $(cloudlab_q "$local_bdf")
  printf 'rf=%s\n' $(cloudlab_q "$rf")
  printf 'server_index=%s\n' $(cloudlab_q "$idx")
} > \"\$server_dir/storage_backend.meta\"
"
}

brpc04_prepare_ext4_backend() {
  local variant="$1"
  local round="$2"
  local rf="$3"
  local idx="$4"
  local host="$5"
  local host_ip="$6"
  local server_dir="$7"
  local config_b64 split_count ext4_bdev local_bdev trace_enabled
  split_count="$(brpc04_variant_app_server_count "$variant" "$rf")"
  ext4_bdev="ReplicatedBdev0"
  local_bdev="$(brpc04_target_local_bdev "$idx")"
  trace_enabled="0"
  if brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_REP_BDEV_TRACE 0)"; then
    trace_enabled="1"
  fi
  config_b64="$(brpc04_build_replicated_bdev_json "$variant" "$rf" "$host_ip" "BrpcExt4" "$split_count" 4420 "$idx" "$local_bdev" "" "$split_count" | base64 | tr -d '\n')"
  cloudlab_ssh_bash "$host" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
spdk_root=$(cloudlab_q "$(brpc04_spdk_root)")
spdk_ld_path=$(cloudlab_q "$(brpc04_spdk_ld_library_path "$(brpc04_spdk_root)")")
config_json=\"\$server_dir/replicated_ext4.json\"
sock=$(cloudlab_q "$(brpc04_target_sock "$idx")")
ext4_bdev=$(cloudlab_q "$ext4_bdev")
split_count=$(cloudlab_q "$split_count")
nbd_device=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_EXT4_NBD_DEVICE /dev/nbd0)")
mount_point=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_EXT4_MOUNT_POINT "/mnt/nofdb_eval04_${round}_server_${idx}")")
trace_enabled=$(cloudlab_q "$trace_enabled")
mkdir -p \"\$server_dir\"
printf '%s' $(cloudlab_q "$config_b64") | base64 -d > \"\$config_json\"
cleanup_existing() {
  set +e
  if findmnt -rno TARGET \"\$mount_point\" >/dev/null 2>&1; then
    sudo umount \"\$mount_point\" >\"\$server_dir/ext4_pre_umount.log\" 2>&1 || true
  fi
  sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" nbd_stop_disk \"\$nbd_device\" \
    >\"\$server_dir/ext4_pre_nbd_stop.log\" 2>&1 || true
  sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" bdev_replicated_delete ReplicatedBdev0 \
    >\"\$server_dir/ext4_pre_replicated_delete.log\" 2>&1 || true
  sleep 1
  set -e
}
cleanup_existing
sudo modprobe nbd max_part=0 >\"\$server_dir/modprobe_nbd.log\" 2>&1
ready=0
for _ in \$(seq 1 30); do
  if sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" framework_get_subsystems \
      >\"\$server_dir/ext4_rpc_ready.log\" 2>&1; then
    ready=1
    break
  fi
  sleep 1
done
if [[ \"\$ready\" != \"1\" ]]; then
  cat \"\$server_dir/ext4_rpc_ready.log\" >&2 || true
  exit 82
fi
sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" rpc_get_methods >\"\$server_dir/ext4_rpc_methods.log\" 2>&1
grep -q 'bdev_replicated_create' \"\$server_dir/ext4_rpc_methods.log\"
grep -q 'bdev_replicated_delete' \"\$server_dir/ext4_rpc_methods.log\"
grep -q 'nbd_start_disk' \"\$server_dir/ext4_rpc_methods.log\"
if [[ \"\$trace_enabled\" == \"1\" ]]; then
  grep -q 'bdev_replicated_get_trace' \"\$server_dir/ext4_rpc_methods.log\"
  grep -q 'bdev_replicated_reset_trace' \"\$server_dir/ext4_rpc_methods.log\"
fi
sudo env LD_LIBRARY_PATH=\"\$spdk_ld_path\" \
  \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" load_config -j \"\$config_json\" \
  >\"\$server_dir/ext4_load_config.log\" 2>&1 || {
    cat \"\$server_dir/ext4_load_config.log\" >&2 || true
    exit 83
  }
sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" bdev_wait_for_examine \
  >\"\$server_dir/ext4_bdev_wait_for_examine.log\" 2>&1 || true
sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" bdev_get_bdevs \
  >\"\$server_dir/ext4_bdevs_after_create.json\" 2>&1
grep -q 'ReplicatedBdev0' \"\$server_dir/ext4_bdevs_after_create.json\"
sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" bdev_replicated_reset_monitor ReplicatedBdev0 \
  >\"\$server_dir/ext4_reset_monitor.log\" 2>&1 || true
if [[ \"\$trace_enabled\" == \"1\" ]]; then
  sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" bdev_replicated_reset_trace ReplicatedBdev0 \
    >\"\$server_dir/ext4_reset_trace.log\" 2>&1 || true
fi
sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" nbd_start_disk \"\$ext4_bdev\" \"\$nbd_device\" \
  >\"\$server_dir/ext4_nbd_start.log\" 2>&1 || {
    cat \"\$server_dir/ext4_nbd_start.log\" >&2 || true
    exit 84
  }
for _ in \$(seq 1 20); do
  [[ -b \"\$nbd_device\" ]] && break
  sleep 1
done
[[ -b \"\$nbd_device\" ]] || { echo \"NBD device did not appear: \$nbd_device\" >&2; exit 85; }
sudo wipefs -a \"\$nbd_device\" >\"\$server_dir/ext4_wipefs.log\" 2>&1
sudo mkfs.ext4 -F \"\$nbd_device\" >\"\$server_dir/ext4_mkfs.log\" 2>&1
sudo mkdir -p \"\$mount_point\"
sudo mount -o noatime \"\$nbd_device\" \"\$mount_point\" >\"\$server_dir/ext4_mount.log\" 2>&1
sudo chown \"\$(id -u):\$(id -g)\" \"\$mount_point\"
mkdir -p \"\$mount_point/rocksdb\"
{
  printf 'storage_backend=%s\n' 'ext4'
  printf 'config_json=%s\n' \"\$config_json\"
  printf 'sock=%s\n' \"\$sock\"
  printf 'nbd_device=%s\n' \"\$nbd_device\"
  printf 'mount_point=%s\n' \"\$mount_point\"
  printf 'db_path=%s\n' \"\$mount_point/rocksdb\"
  printf 'monitor_bdev=%s\n' 'ReplicatedBdev0'
  printf 'trace_enabled=%s\n' \"\$trace_enabled\"
  printf 'frontend_bdev=%s\n' \"\$ext4_bdev\"
  printf 'split_count=%s\n' \"\$split_count\"
  printf 'topology_count=%s\n' \"\$split_count\"
  printf 'local_replica_bdev=%s\n' $(cloudlab_q "$local_bdev")
  printf 'rf=%s\n' $(cloudlab_q "$rf")
  printf 'server_index=%s\n' $(cloudlab_q "$idx")
} > \"\$server_dir/storage_backend.meta\"
"
}

brpc04_prepare_storage_backend() {
  local variant="$1"
  local round="$2"
  local rf="$3"
  local idx="$4"
  local host="$5"
  local host_ip="$6"
  local server_dir="$7"
  case "$(brpc04_variant_backend "$variant")" in
    blobfs_rep_bdev)
      brpc04_prepare_blobfs_backend "$variant" "$round" "$rf" "$idx" "$host" "$host_ip" "$server_dir"
      ;;
    ext4)
      brpc04_prepare_ext4_backend "$variant" "$round" "$rf" "$idx" "$host" "$host_ip" "$server_dir"
      ;;
    plain)
      ;;
    *)
      cloudlab_fail "unknown storage backend for $variant"
      ;;
  esac
}

brpc04_cleanup_storage_backend() {
  local variant="$1"
  local round="$2"
  local app_server_count="$3"
  local remote_stage idx host server_dir
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  for ((idx = 0; idx < app_server_count; idx++)); do
    host="${NOFDB_EVAL_SERVERS[$idx]}"
    server_dir="$remote_stage/$round/server_${idx}"
    case "$(brpc04_variant_backend "$variant")" in
      ext4)
        cloudlab_ssh_bash "$host" "
set +e
server_dir=$(cloudlab_q "$server_dir")
spdk_root=$(cloudlab_q "$(brpc04_spdk_root)")
meta=\"\$server_dir/storage_backend.meta\"
mount_point=\"\$(awk -F= '\$1==\"mount_point\" {print \$2}' \"\$meta\" 2>/dev/null | tail -n 1)\"
nbd_device=\"\$(awk -F= '\$1==\"nbd_device\" {print \$2}' \"\$meta\" 2>/dev/null | tail -n 1)\"
sock=\"\$(awk -F= '\$1==\"sock\" {print \$2}' \"\$meta\" 2>/dev/null | tail -n 1)\"
if [[ -n \"\$mount_point\" ]] && findmnt -rno TARGET \"\$mount_point\" >/dev/null 2>&1; then
  sync
  sudo umount \"\$mount_point\" >\"\$server_dir/ext4_cleanup_umount.log\" 2>&1 || true
fi
if [[ -n \"\$sock\" && -n \"\$nbd_device\" ]]; then
  sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" nbd_stop_disk \"\$nbd_device\" \
    >\"\$server_dir/ext4_cleanup_nbd_stop.log\" 2>&1 || true
fi
if [[ -n \"\$sock\" ]]; then
  sudo \"\$spdk_root/scripts/rpc.py\" -s \"\$sock\" bdev_replicated_delete ReplicatedBdev0 \
    >\"\$server_dir/ext4_cleanup_replicated_delete.log\" 2>&1 || true
fi
"
        ;;
      blobfs_rep_bdev)
        cloudlab_ssh_bash "$host" "
set +e
server_dir=$(cloudlab_q "$server_dir")
db_path=\"\$(awk -F= '\$1==\"db_path\" {print \$2}' \"\$server_dir/server.meta\" 2>/dev/null | tail -n 1)\"
[[ -n \"\$db_path\" ]] && rm -rf \"\$db_path\" >/dev/null 2>&1 || true
sudo rm -f /var/tmp/spdk.sock /var/tmp/spdk.sock.lock /var/tmp/spdk_cpu_lock_* >/dev/null 2>&1 || true
"
        ;;
    esac
  done
}

brpc04_cpu_snapshot() {
  local variant="$1"
  local round="$2"
  local phase="$3"
  local point="$4"
  local app_server_count="$5"
  local target_count="${6:-$app_server_count}"
  local target_log_root="${7:-}"
  brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_CPU_ACCOUNTING 1)" || return 0

  local remote_stage accounting_script idx server server_dir max_count
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  accounting_script="${NOFDB_EVAL_REMOTE_REPO}/test/evaluation/common/process_cpu_accounting.sh"
  max_count="$app_server_count"
  [[ "$target_count" -gt "$max_count" ]] && max_count="$target_count"
  for ((idx = 0; idx < max_count; idx++)); do
    server="${NOFDB_EVAL_SERVERS[$idx]}"
    server_dir="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
accounting_script=$(cloudlab_q "$accounting_script")
target_log_root=$(cloudlab_q "$target_log_root")
manifest_file=\"\$server_dir/${phase}_cpu_manifest.tsv\"
snapshot_file=\"\$server_dir/${phase}_cpu_${point}.tsv\"
pid_file=\"\$server_dir/server.pid\"
host=\"\$(hostname -f 2>/dev/null || hostname)\"
mkdir -p \"\$server_dir\"
{
  printf 'system\tstage\tround\tphase\thost\tserver_index\tprocess_label\tprocess_class\tcomponent\tpid\n'
  if [[ $(cloudlab_q "$idx") -lt $(cloudlab_q "$app_server_count") ]]; then
    [[ -s \"\$pid_file\" ]] || { echo \"missing bRPC/RocksDB server pid: \$pid_file\" >&2; exit 70; }
    printf '%s\tbrpc_rocksdb_variants\t%s\t%s\t%s\t%s\trocksdb_server_brpc\tapplication\tkv_server\t%s\n' \
      $(cloudlab_q "$variant") $(cloudlab_q "$round") $(cloudlab_q "$phase") \"\$host\" $(cloudlab_q "$idx") \"\$(cat \"\$pid_file\")\"
  fi
  target_pid_file=\"\$target_log_root/server_$(cloudlab_q "$idx")/nvmf_tgt.pid\"
  if [[ $(cloudlab_q "$idx") -lt $(cloudlab_q "$target_count") && -s \"\$target_pid_file\" ]]; then
    target_pid=\"\$(cat \"\$target_pid_file\")\"
    target_sock=\"/var/tmp/nofdb-smoke-spdk-$(cloudlab_q "$idx").sock\"
    target_args=\"\$(ps -p \"\$target_pid\" -o args= 2>/dev/null || true)\"
    target_first_arg=\"\${target_args%% *}\"
    target_pid_is_real=0
    case \"\$target_first_arg:\$target_args\" in
      */spdk_tgt:*\"\$target_sock\"*|*/nvmf:*\"\$target_sock\"*)
        target_pid_is_real=1
        ;;
    esac
    if [[ \"\$target_pid_is_real\" != \"1\" ]]; then
      resolved_target_pid=\"\$(ps -eo pid=,args= | awk -v sock=\"\$target_sock\" 'index(\$0, sock) && \$2 ~ /(^|\\/)(nvmf|spdk_tgt)$/ && index(\$0, \" -i \") {print \$1; exit}')\"
      [[ -n \"\$resolved_target_pid\" ]] && target_pid=\"\$resolved_target_pid\"
    fi
    printf '%s\tbrpc_rocksdb_variants\t%s\t%s\t%s\t%s\tspdk_nvmf_target\tstorage_stack\tnvmeof_target\t%s\n' \
      $(cloudlab_q "$variant") $(cloudlab_q "$round") $(cloudlab_q "$phase") \"\$host\" $(cloudlab_q "$idx") \"\$target_pid\"
  fi
} > \"\$manifest_file\"
bash \"\$accounting_script\" snapshot-manifest \"\$manifest_file\" \"\$snapshot_file\" $(cloudlab_q "$point")
"
  done
}

brpc04_cpu_diff() {
  local round="$1"
  local phase="$2"
  local app_server_count="$3"
  local target_count="${4:-$app_server_count}"
  brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_CPU_ACCOUNTING 1)" || return 0

  local remote_stage accounting_script idx server server_dir max_count
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  accounting_script="${NOFDB_EVAL_REMOTE_REPO}/test/evaluation/common/process_cpu_accounting.sh"
  max_count="$app_server_count"
  [[ "$target_count" -gt "$max_count" ]] && max_count="$target_count"
  for ((idx = 0; idx < max_count; idx++)); do
    server="${NOFDB_EVAL_SERVERS[$idx]}"
    server_dir="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
accounting_script=$(cloudlab_q "$accounting_script")
bash \"\$accounting_script\" diff \
  \"\$server_dir/${phase}_cpu_start.tsv\" \
  \"\$server_dir/${phase}_cpu_end.tsv\" \
  \"\$server_dir/${phase}_cpu_accounting.tsv\"
"
  done
}

brpc04_full_stack_cpu_enabled() {
  brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_FULL_STACK_CPU_ACCOUNTING "$(cloudlab_scalar NOFDB_EVAL_FULL_STACK_CPU_ACCOUNTING "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_CPU_ACCOUNTING 1)")")"
}

brpc04_node_cpu_snapshot() {
  local variant="$1"
  local round="$2"
  local phase="$3"
  local point="$4"
  local app_server_count="$5"
  local target_count="${6:-$app_server_count}"
  brpc04_full_stack_cpu_enabled || return 0

  local remote_stage accounting_script idx server server_dir max_count
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  accounting_script="${NOFDB_EVAL_REMOTE_REPO}/test/evaluation/common/node_cpu_accounting.sh"
  max_count="$app_server_count"
  [[ "$target_count" -gt "$max_count" ]] && max_count="$target_count"
  for ((idx = 0; idx < max_count; idx++)); do
    server="${NOFDB_EVAL_SERVERS[$idx]}"
    server_dir="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
accounting_script=$(cloudlab_q "$accounting_script")
variant=$(cloudlab_q "$variant")
round=$(cloudlab_q "$round")
phase=$(cloudlab_q "$phase")
point=$(cloudlab_q "$point")
server_index=$(cloudlab_q "$idx")
mkdir -p \"\$server_dir\"
host=\"\$(hostname -f 2>/dev/null || hostname)\"
bash \"\$accounting_script\" snapshot \"\$server_dir/${phase}_node_cpu_${point}.tsv\" \"\$variant\" brpc_rocksdb_variants \"\$round\" \"\$phase\" \"\$host\" \"\$server_index\" server \"\$point\"
"
  done
}

brpc04_node_cpu_diff() {
  local round="$1"
  local phase="$2"
  local app_server_count="$3"
  local target_count="${4:-$app_server_count}"
  brpc04_full_stack_cpu_enabled || return 0

  local remote_stage accounting_script idx server server_dir max_count
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  accounting_script="${NOFDB_EVAL_REMOTE_REPO}/test/evaluation/common/node_cpu_accounting.sh"
  max_count="$app_server_count"
  [[ "$target_count" -gt "$max_count" ]] && max_count="$target_count"
  for ((idx = 0; idx < max_count; idx++)); do
    server="${NOFDB_EVAL_SERVERS[$idx]}"
    server_dir="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
accounting_script=$(cloudlab_q "$accounting_script")
phase=$(cloudlab_q "$phase")
bash \"\$accounting_script\" diff \
  \"\$server_dir/${phase}_node_cpu_start.tsv\" \
  \"\$server_dir/${phase}_node_cpu_end.tsv\" \
  \"\$server_dir/${phase}_node_cpu.tsv\"
"
  done
}

brpc04_stop_servers() {
  local variant="$1"
  local round="$2"
  local server_count="$3"
  local remote_stage idx server server_dir stop_use_rdma_default stop_use_rdma_value
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  stop_use_rdma_default=1
  if brpc04_variant_storage_replicated "$variant"; then
    # STOP is a cleanup/control RPC, not part of the measured data path.  For
    # storage-replicated variants, especially BlobFS over replicated bdev, avoid
    # creating another RDMA control connection while SPDK/NVMe-oF RDMA resources
    # are being torn down.
    stop_use_rdma_default=0
  fi
  stop_use_rdma_value="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_STOP_USE_RDMA "$stop_use_rdma_default")"
  for ((idx = 0; idx < server_count; idx++)); do
    server="${NOFDB_EVAL_SERVERS[$idx]}"
    server_dir="$remote_stage/$round/server_${idx}"
    cloudlab_ssh_bash "$server" "
set +e
pid_file=$(cloudlab_q "$server_dir/server.pid")
server_dir=$(cloudlab_q "$server_dir")
ycsb_binary=$(cloudlab_q "$(brpc04_ycsb_binary)")
ld_path=$(cloudlab_q "$(brpc04_server_ld_library_path "$variant")")
rdma_device=$(cloudlab_q "$(brpc04_server_rdma_device)")
	stop_use_rdma=$(cloudlab_q "$stop_use_rdma_value")
	stop_timeout_seconds=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_STOP_TIMEOUT_SECONDS 30)")
	stop_wait_seconds=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_STOP_WAIT_SECONDS 30)")
	server_address=\"\$(awk -F= '\$1==\"server_address\" {print \$2}' \"\$server_dir/server.meta\" 2>/dev/null | tail -n 1)\"
	printf 'stop_use_rdma=%s\n' \"\$stop_use_rdma\" >\"\$server_dir/stop_transport.meta\"
	if [[ -s \"\$pid_file\" ]]; then
	  pid=\"\$(cat \"\$pid_file\")\"
	  if (kill -0 \"\$pid\" >/dev/null 2>&1 || sudo -n kill -0 \"\$pid\" >/dev/null 2>&1) && [[ -n \"\$server_address\" && -x \"\$ycsb_binary\" ]]; then
    stop_workload=\"\$server_dir/stop.workload\"
    cat > \"\$stop_workload\" <<'EOF_STOP_WORKLOAD'
recordcount=0
operationcount=0
readproportion=1
updateproportion=0
insertproportion=0
scanproportion=0
requestdistribution=uniform
brpc_rocksdb_latency_breakdown=false
EOF_STOP_WORKLOAD
    stop_transport_args=(-use_rdma false)
    case \"\$stop_use_rdma\" in
      1|true|TRUE|yes|YES|on|ON)
        stop_transport_args=(-use_rdma true -rdma_device \"\$rdma_device\")
        ;;
    esac
	    env LD_LIBRARY_PATH=\"\$ld_path\" \
	      timeout \"\$stop_timeout_seconds\"s \"\$ycsb_binary\" \
	        -db brpc_rocksdb \
        -P \"\$stop_workload\" \
        -threads 1 \
        -server \"\$server_address\" \
        \"\${stop_transport_args[@]}\" \
        -fieldcount 1 \
        -fieldlength 1000 \
        -recordcount 0 \
        -operationcount 0 \
        -load_only false \
        -skip_load true \
        -phase_pause_seconds 0 \
        -send_stop_on_exit true \
        -exportfile \"\$server_dir/stop.export.log\" \
        >\"\$server_dir/stop.stdout.log\" 2>\"\$server_dir/stop.stderr.log\" || true
  fi
	  stop_wait_loops=\$((stop_wait_seconds * 5))
	  [[ \"\$stop_wait_loops\" -gt 0 ]] || stop_wait_loops=1
	  for _ in \$(seq 1 \"\$stop_wait_loops\"); do
	    kill -0 \"\$pid\" >/dev/null 2>&1 || sudo -n kill -0 \"\$pid\" >/dev/null 2>&1 || exit 0
	    sleep 0.2
	  done
	  kill \"\$pid\" >/dev/null 2>&1 || sudo -n kill \"\$pid\" >/dev/null 2>&1 || true
	  for _ in \$(seq 1 50); do
	    kill -0 \"\$pid\" >/dev/null 2>&1 || sudo -n kill -0 \"\$pid\" >/dev/null 2>&1 || exit 0
	    sleep 0.2
  done
  kill -KILL \"\$pid\" >/dev/null 2>&1 || sudo -n kill -KILL \"\$pid\" >/dev/null 2>&1 || true
fi
"
  done
}

brpc04_kill_leftover_servers() {
  local server_count="${1:-${#NOFDB_EVAL_SERVERS[@]}}"
  local idx server
  for ((idx = 0; idx < server_count; idx++)); do
    server="${NOFDB_EVAL_SERVERS[$idx]}"
    cloudlab_ssh_bash "$server" "
set +e
pids=\"\$(ps -eo pid,args | awk '/[r]ocksdb_server_brpc/ {print \$1}')\"
if [[ -n \"\$pids\" ]]; then
  kill \$pids >/dev/null 2>&1 || sudo -n kill \$pids >/dev/null 2>&1 || true
  sleep 1
  kill -KILL \$pids >/dev/null 2>&1 || sudo -n kill -KILL \$pids >/dev/null 2>&1 || true
fi
"
  done
}

brpc04_run_ycsb_phase() {
  local variant="$1"
  local round="$2"
  local phase="$3"
  local rf="$4"
  local threads="$5"
  local kv_size="$6"
  local record_count="$7"
  local operation_count="$8"
  local server_csv="$9"
  local replication_mode="${10}"
  local workload="${11:-}"

  local remote_stage client_phase_dir ycsb_binary field_count field_length key_overhead export_file workload_file
  local expected_count wrapper_rc latency_breakdown breakdown_dir sample_start_op sample_limit send_pause_after_run default_pause_after_run phase_label
  local read_prop update_prop insert_prop scan_prop rmw_prop request_dist
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  if [[ -z "$workload" ]]; then
    if [[ "$phase" == "load" ]]; then
      workload="$(cloudlab_scalar NOFDB_EVAL_YCSB_LOAD_WORKLOAD load)"
    else
      workload="random_read"
    fi
  fi
  phase_label="$(brpc04_phase_label "$phase" "$workload")"
  client_phase_dir="$remote_stage/$round/client_${phase_label}"
  ycsb_binary="$(brpc04_ycsb_binary)"
  field_count="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_FIELD_COUNT 1)"
  key_overhead="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_KEY_OVERHEAD 24)"
  field_length=$((kv_size - key_overhead))
  [[ "$field_length" -gt 0 ]] || cloudlab_fail "bRPC/RocksDB kv_size=$kv_size too small for key_overhead=$key_overhead"
  export_file="$client_phase_dir/${phase_label}.export.log"
  workload_file="$client_phase_dir/${phase_label}.workload"
  latency_breakdown=false
  if brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_LATENCY_BREAKDOWN 0)"; then
    latency_breakdown=true
  fi
  breakdown_dir="$client_phase_dir/breakdown"
  sample_start_op="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SAMPLE_START_OP 1)"
  sample_limit="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SAMPLE_LIMIT 0)"
  default_pause_after_run=0
  [[ "$latency_breakdown" == true ]] && default_pause_after_run=1
  send_pause_after_run=false
  if [[ "$phase" == "run" ]] &&
     brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_SEND_PAUSE_AFTER_RUN "$default_pause_after_run")"; then
    send_pause_after_run=true
  fi
  case "$phase" in
    load)
      expected_count="$record_count"
      read_prop=0
      update_prop=1
      insert_prop=0
      scan_prop=0
      rmw_prop=0
      request_dist=uniform
      ;;
    run)
      expected_count="$operation_count"
      if brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE OFF)"; then
        read_prop=0
        update_prop=1
        insert_prop=0
        scan_prop=0
        rmw_prop=0
        request_dist=uniform
      else
        cloudlab_ycsb_workload_profile "$workload" read_prop update_prop insert_prop scan_prop rmw_prop request_dist
      fi
      ;;
    *)
      cloudlab_fail "unknown bRPC/RocksDB YCSB phase: $phase"
      ;;
  esac

  brpc04_write_round_env "$client_phase_dir/round.env" "$variant" "$phase_label" "$rf" "$threads" "$kv_size" "$record_count" "$operation_count" "$replication_mode" "$(brpc04_variant_backend "$variant")" "$workload"
  wrapper_rc=0
  cloudlab_ssh_bash "$NOFDB_EVAL_CLIENT" "
set -euo pipefail
client_phase_dir=$(cloudlab_q "$client_phase_dir")
workload_file=$(cloudlab_q "$workload_file")
twitter_trace_enabled=$(brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE OFF)" && printf 1 || printf 0)
twitter_trace_file=$(cloudlab_q "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE_FILE "")")
mkdir -p \"\$client_phase_dir\"
mkdir -p $(cloudlab_q "$breakdown_dir")
case $(cloudlab_q "$phase") in
  load)
    load_only=true
    skip_load=false
    ;;
  run)
    load_only=false
    skip_load=true
    ;;
  *)
    echo \"unknown phase\" >&2
    exit 2
    ;;
esac
cat > \"\$workload_file\" <<EOF_WORKLOAD
recordcount=$(cloudlab_q "$record_count")
operationcount=$(cloudlab_q "$operation_count")
readproportion=$(cloudlab_q "$read_prop")
updateproportion=$(cloudlab_q "$update_prop")
insertproportion=$(cloudlab_q "$insert_prop")
scanproportion=$(cloudlab_q "$scan_prop")
readmodifywriteproportion=$(cloudlab_q "$rmw_prop")
requestdistribution=$(cloudlab_q "$request_dist")
brpc_rocksdb_rf=$(cloudlab_q "$rf")
brpc_rocksdb_replication_mode=$(cloudlab_q "$replication_mode")
brpc_rocksdb_latency_breakdown=$(cloudlab_q "$latency_breakdown")
brpc_rocksdb_breakdown_dir=$(cloudlab_q "$breakdown_dir")
brpc_rocksdb_sample_start_op=$(cloudlab_q "$sample_start_op")
brpc_rocksdb_sample_limit=$(cloudlab_q "$sample_limit")
brpc_rocksdb_rdma_pool_initial_mb=$(cloudlab_q "$(brpc04_rdma_pool_initial_mb)")
brpc_rocksdb_rdma_pool_increase_mb=$(cloudlab_q "$(brpc04_rdma_pool_increase_mb)")
brpc_rocksdb_rdma_pool_max_regions=$(cloudlab_q "$(brpc04_rdma_pool_max_regions)")
brpc_rocksdb_rdma_prepared_qp_cnt=$(cloudlab_q "$(brpc04_rdma_prepared_qp_cnt)")
brpc_rocksdb_warmup_replicas=$([[ $(cloudlab_q "$replication_mode") == rpc_replicated ]] && printf true || printf false)
send_pause_after_run=$(cloudlab_q "$send_pause_after_run")
EOF_WORKLOAD
export LD_LIBRARY_PATH=$(cloudlab_q "$(brpc04_server_ld_library_path "$variant")")
twitter_args=()
if [[ \"\$twitter_trace_enabled\" == 1 ]]; then
  [[ -n \"\$twitter_trace_file\" ]] || { echo \"NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE_FILE is required\" >&2; exit 72; }
  [[ -f \"\$twitter_trace_file\" ]] || { echo \"missing Twitter trace: \$twitter_trace_file\" >&2; exit 73; }
  twitter_args=(-twitter_file \"\$twitter_trace_file\")
fi
sudo -n prlimit --pid \$\$ --memlock=unlimited:unlimited 2>/dev/null || true
sudo -n prlimit --pid \$\$ --nofile=1048576:1048576 2>/dev/null || true
ulimit -l unlimited 2>/dev/null || true
ulimit -n 1048576 2>/dev/null || true
send_pause_after_run=$(cloudlab_q "$send_pause_after_run")
cmd=(
  $(cloudlab_q "$ycsb_binary")
  -db brpc_rocksdb
  \"\${twitter_args[@]}\"
  -P \"\$workload_file\"
  -threads $(cloudlab_q "$threads")
  -server $(cloudlab_q "$server_csv")
  -use_rdma true
  -rdma_device $(cloudlab_q "$(brpc04_client_rdma_device)")
  -fieldcount $(cloudlab_q "$field_count")
  -fieldlength $(cloudlab_q "$field_length")
  -recordcount $(cloudlab_q "$record_count")
  -operationcount $(cloudlab_q "$operation_count")
  -load_only \"\$load_only\"
  -skip_load \"\$skip_load\"
  -phase_pause_seconds 0
  -send_pause_after_run \"\$send_pause_after_run\"
  -send_stop_on_exit false
  -exportfile $(cloudlab_q "$export_file")
)
printf '%q ' \"\${cmd[@]}\" > \"\$client_phase_dir/${phase_label}.command.txt\"
printf '\\n' >> \"\$client_phase_dir/${phase_label}.command.txt\"
set +e
\"\${cmd[@]}\" > \"\$client_phase_dir/${phase_label}.stdout.log\" 2> \"\$client_phase_dir/${phase_label}.stderr.log\"
rc=\$?
set -e
printf '%s\\n' \"\$rc\" > \"\$client_phase_dir/${phase_label}.rc\"
exit \"\$rc\"
" || wrapper_rc=$?
  if [[ "$wrapper_rc" -eq 0 ]]; then
    return 0
  fi

  if brpc04_ycsb_artifact_complete "$phase_label" "$client_phase_dir" "$expected_count" "$wrapper_rc"; then
    cloudlab_log "bRPC/RocksDB phase=$phase_label round=$round wrapper rc=$wrapper_rc, but remote YCSB artifacts are complete; continuing"
    return 0
  fi
  return "$wrapper_rc"
}

brpc04_run_point() {
  local variant="$1"
  local rf="$2"
  local threads="$3"
  local kv_size="$4"
  local record_count="$5"
  local operation_count="$6"
  local replication_mode storage_backend remote_stage round server_binary app_server_count target_count
  local twitter_trace_enabled twitter_trace_label trace_round_suffix
  local rocksdb_block_cache_size_mb blobfs_cache_size_mb blobfs_sst_read_storage_probe
  local blobfs_spdk_core_mask
  local blobfs_append_sync_interval_mb blobfs_cache_alloc_retry_ms
  local port_base port server_csv idx target_log_root

  replication_mode="$(brpc04_variant_mode "$variant")"
  storage_backend="$(brpc04_variant_backend "$variant")"
  app_server_count="$(brpc04_variant_app_server_count "$variant" "$rf")"
  [[ "$app_server_count" =~ ^[0-9]+$ && "$app_server_count" -gt 0 ]] || \
    cloudlab_fail "invalid bRPC/RocksDB app server count for $variant: $app_server_count"
  [[ "$app_server_count" -le "${#NOFDB_EVAL_SERVERS[@]}" ]] || \
    cloudlab_fail "app_server_count=$app_server_count exceeds available bRPC/RocksDB servers"
  if brpc04_variant_storage_replicated "$variant" && [[ "$rf" -gt "$app_server_count" ]]; then
    cloudlab_fail "storage-replicated $variant requires RF<=app_server_count so every frontend can keep a local PCIe replica; got app_server_count=$app_server_count RF=$rf"
  fi
  target_count=0
  if brpc04_variant_storage_replicated "$variant"; then
    target_count="$app_server_count"
  fi
  port_base="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_PORT_BASE 53100)"
  port=$((port_base + rf * 100 + threads))
  twitter_trace_enabled="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE OFF)"
  twitter_trace_label="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_TWITTER_TRACE_LABEL "")"
  trace_round_suffix=""
  if brpc04_bool_enabled "$twitter_trace_enabled"; then
    [[ -n "$twitter_trace_label" ]] || twitter_trace_label="twitter"
    trace_round_suffix="_trace-${twitter_trace_label//[^A-Za-z0-9_.-]/_}"
  fi
  round="${variant}${trace_round_suffix}_rf${rf}_t${threads}"
  remote_stage="$(cloudlab_remote_stage_dir brpc_rocksdb_variants)"
  server_binary="$(brpc04_server_binary)"
  rocksdb_block_cache_size_mb="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BLOCK_CACHE_SIZE_MB 1)"
  blobfs_cache_size_mb="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BLOBFS_CACHE_SIZE_MB 512)"
  blobfs_sst_read_storage_probe="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BLOBFS_SST_READ_STORAGE_PROBE 1)"
  blobfs_sst_read_storage_probe="$(brpc04_bool_enabled "$blobfs_sst_read_storage_probe" && printf 1 || printf 0)"
  blobfs_spdk_core_mask="$(brpc04_blobfs_spdk_core_mask)"
  blobfs_append_sync_interval_mb="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BLOBFS_APPEND_SYNC_INTERVAL_MB 64)"
  blobfs_cache_alloc_retry_ms="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_BLOBFS_CACHE_ALLOC_RETRY_MS 30000)"

  local -a server_addrs=()
  for ((idx = 0; idx < app_server_count; idx++)); do
    cloudlab_require_internal_test_ip "${NOFDB_EVAL_SERVER_IPS[$idx]}" "bRPC/RocksDB server[$idx] IP"
    server_addrs+=("${NOFDB_EVAL_SERVER_IPS[$idx]}:${port}")
  done
  server_csv="$(brpc04_join_csv "${server_addrs[@]}")"

  cloudlab_log "bRPC/RocksDB variant=$variant RF=$rf app_servers=$app_server_count storage_targets=$target_count threads=$threads records=$record_count operations=$operation_count"
  brpc04_kill_leftover_servers "$app_server_count"

  if brpc04_variant_storage_replicated "$variant"; then
    brpc04_recover_storage_rdma "recover-pre-${variant}-${round}" "$target_count" "$round"
    brpc04_check_storage_health "pre-${variant}-${round}" "$target_count" "$round" || \
      cloudlab_fail "storage health gate failed before variant=$variant RF=$rf threads=$threads"
    BRPC04_ACTIVE_TARGET_LOG_ROOT=""
    if ! brpc04_start_nof_targets "$variant" "$round" "$rf" "$target_count"; then
      target_log_root="$BRPC04_ACTIVE_TARGET_LOG_ROOT"
      brpc04_stop_nof_targets "$round" "$rf" "$target_log_root" "$target_count" || true
      cloudlab_fail "failed to start NoF targets for bRPC/RocksDB variant=$variant RF=$rf"
    fi
    target_log_root="$BRPC04_ACTIVE_TARGET_LOG_ROOT"
    if [[ "$storage_backend" == "blobfs_rep_bdev" ]]; then
      cloudlab_log "defer BlobFS shared SPDK primary readiness to per-server backend preparation"
    fi
  else
    target_log_root=""
  fi
  if [[ "$storage_backend" == "plain" ]]; then
    brpc04_ensure_plain_storage_mounts "$app_server_count"
    brpc04_require_plain_storage_mounts "$app_server_count"
  fi

  local launch_rc=0
  set +e
  for ((idx = 0; idx < app_server_count; idx++)); do
    local server server_dir db_path node_id blobfs_args child_bdev
    server="${NOFDB_EVAL_SERVERS[$idx]}"
    server_dir="$remote_stage/$round/server_${idx}"
    case "$storage_backend" in
      plain)
        db_path="${NOFDB_EVAL_PREWRITE_MOUNT_ROOT%/}/$(brpc04_plain_storage_namespace)/${variant}/${round}/server_${idx}"
        ;;
      blobfs_rep_bdev)
        db_path="/tmp/nofdb_eval04_${round}_server_${idx}"
        ;;
      ext4)
        db_path=""
        ;;
      *)
        cloudlab_fail "unknown bRPC/RocksDB storage backend: $storage_backend"
        ;;
    esac
    node_id="server_${idx}"
    if brpc04_variant_storage_replicated "$variant"; then
      brpc04_prepare_storage_backend "$variant" "$round" "$rf" "$idx" "$server" "${NOFDB_EVAL_SERVER_IPS[$idx]}" "$server_dir"
      launch_rc=$?
      [[ "$launch_rc" -eq 0 ]] || break
      if [[ "$storage_backend" == "ext4" ]]; then
        db_path="$(cloudlab_ssh_bash "$server" "awk -F= '\$1==\"db_path\" {print \$2}' $(cloudlab_q "$server_dir/storage_backend.meta") | tail -n 1")"
        launch_rc=$?
        [[ "$launch_rc" -eq 0 ]] || break
        [[ -n "$db_path" ]] || cloudlab_fail "missing ext4 db_path in $server_dir/storage_backend.meta"
      fi
    fi
    blobfs_args=""
    latency_breakdown_flag="false"
    if brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_LATENCY_BREAKDOWN 0)"; then
      latency_breakdown_flag="true"
    fi
    if [[ "$storage_backend" == "blobfs_rep_bdev" ]]; then
      child_bdev="ReplicatedBdev0"
      blobfs_args="--blobfs_spdk_json=\$server_dir/replicated_blobfs.json --blobfs_bdev=$child_bdev --blobfs_monitor_bdev=ReplicatedBdev0 --blobfs_cache_size_mb=$blobfs_cache_size_mb --blobfs_sst_read_storage_probe=$([[ "$blobfs_sst_read_storage_probe" == "1" ]] && echo true || echo false) --blobfs_load_monitor_output=\$server_dir/blobfs_monitor_load.json --blobfs_run_monitor_output=\$server_dir/blobfs_monitor_run.json --blobfs_load_trace_output=\$server_dir/blobfs_trace_load.json --blobfs_run_trace_output=\$server_dir/blobfs_trace_run.json"
    fi
    cloudlab_ssh_bash "$server" "
set -euo pipefail
server_dir=$(cloudlab_q "$server_dir")
server_binary=$(cloudlab_q "$server_binary")
db_path=$(cloudlab_q "$db_path")
target_shm_id=$(cloudlab_q "$(brpc04_target_spdk_shm_id)")
storage_backend=$(cloudlab_q "$storage_backend")
ld_path=$(cloudlab_q "$(brpc04_server_ld_library_path "$variant")")
rdma_allowed_devices=$(cloudlab_q "$(brpc04_server_rdma_device)")
mkdir -p \"\$server_dir\"
rm -rf \"\$db_path\"
mkdir -p \"\$db_path\"
{
  printf 'system=%s\n' $(cloudlab_q "$variant")
  printf 'round=%s\n' $(cloudlab_q "$round")
  printf 'server_index=%s\n' $(cloudlab_q "$idx")
  printf 'server_address=%s\n' $(cloudlab_q "${server_addrs[$idx]}")
  printf 'server_mode=%s\n' $(cloudlab_q "$replication_mode")
  printf 'storage_backend=%s\n' $(cloudlab_q "$storage_backend")
  printf 'db_path=%s\n' \"\$db_path\"
  printf 'rocksdb_block_cache_size_mb=%s\n' $(cloudlab_q "$rocksdb_block_cache_size_mb")
  printf 'blobfs_cache_size_mb=%s\n' $(cloudlab_q "$blobfs_cache_size_mb")
  printf 'blobfs_sst_read_storage_probe=%s\n' $(cloudlab_q "$blobfs_sst_read_storage_probe")
  printf 'blobfs_spdk_core_mask=%s\n' $(cloudlab_q "$blobfs_spdk_core_mask")
  printf 'blobfs_append_sync_interval_mb=%s\n' $(cloudlab_q "$blobfs_append_sync_interval_mb")
  printf 'blobfs_cache_alloc_retry_ms=%s\n' $(cloudlab_q "$blobfs_cache_alloc_retry_ms")
  printf 'app_server_count=%s\n' $(cloudlab_q "$app_server_count")
  printf 'storage_target_count=%s\n' $(cloudlab_q "$target_count")
  printf 'target_log_root=%s\n' $(cloudlab_q "$target_log_root")
  if [[ -s \"\$server_dir/storage_backend.meta\" ]]; then
    cat \"\$server_dir/storage_backend.meta\"
  fi
} > \"\$server_dir/server.meta\"
	if [[ \"\$storage_backend\" == \"blobfs_rep_bdev\" ]]; then
	  nofdb_spdk_run_dir=\"/var/run/dpdk/spdk\${target_shm_id}\"
	  sudo -n test -d \"\$nofdb_spdk_run_dir\" || {
	    echo \"BlobFS server refuses to start without shared SPDK primary run dir: \$nofdb_spdk_run_dir\" >&2
	    exit 63
	  }
	fi
sudo -n prlimit --pid \$\$ --memlock=unlimited:unlimited 2>/dev/null || true
sudo -n prlimit --pid \$\$ --nofile=1048576:1048576 2>/dev/null || true
ulimit -l unlimited 2>/dev/null || true
ulimit -n 1048576 2>/dev/null || true
common_args=(
  --server_address=$(cloudlab_q "${server_addrs[$idx]}")
  --is_single=false
  --db_path=\"\$db_path\"
  --use_rdma=true
  --rdma_device=$(cloudlab_q "$(brpc04_server_rdma_device)")
  --wal_enabled=true
  --sync_before_reply=true
  --rocksdb_block_cache_size_mb=$(cloudlab_q "$rocksdb_block_cache_size_mb")
  --latency_breakdown=$(cloudlab_q "$latency_breakdown_flag")
  --server_mode=$(cloudlab_q "$replication_mode")
  --storage_backend=$(cloudlab_q "$storage_backend")
  --node_id=$(cloudlab_q "$node_id")
  --rdma_memory_pool_initial_size_mb=$(cloudlab_q "$(brpc04_rdma_pool_initial_mb)")
  --rdma_memory_pool_increase_size_mb=$(cloudlab_q "$(brpc04_rdma_pool_increase_mb)")
  --rdma_memory_pool_max_regions=$(cloudlab_q "$(brpc04_rdma_pool_max_regions)")
  --rdma_prepared_qp_cnt=$(cloudlab_q "$(brpc04_rdma_prepared_qp_cnt)")
)
if [[ \"\$storage_backend\" == \"blobfs_rep_bdev\" ]]; then
  nohup sudo -n prlimit --memlock=unlimited:unlimited --nofile=1048576:1048576 -- \
    env LD_LIBRARY_PATH=\"\$ld_path\" NOFDB_SPDK_IOVA_MODE=va NOFDB_SPDK_SHM_ID=\"\$target_shm_id\" NOFDB_SPDK_CORE_MASK=$(cloudlab_q "$blobfs_spdk_core_mask") SPDK_RDMA_ALLOWED_DEVICES=\"\$rdma_allowed_devices\" \
    NOFDB_SPDK_BLOBFS_APPEND_SYNC_INTERVAL_MB=$(cloudlab_q "$blobfs_append_sync_interval_mb") \
    NOFDB_SPDK_BLOBFS_CACHE_ALLOC_RETRY_MS=$(cloudlab_q "$blobfs_cache_alloc_retry_ms") \
    \"\$server_binary\" \"\${common_args[@]}\" $blobfs_args \
    > \"\$server_dir/server.stdout.log\" 2> \"\$server_dir/server.stderr.log\" &
else
  nohup env LD_LIBRARY_PATH=\"\$ld_path\" NOFDB_SPDK_IOVA_MODE=va SPDK_RDMA_ALLOWED_DEVICES=\"\$rdma_allowed_devices\" \
    \"\$server_binary\" \"\${common_args[@]}\" $blobfs_args \
    > \"\$server_dir/server.stdout.log\" 2> \"\$server_dir/server.stderr.log\" &
fi
	launcher_pid=\$!
	echo \"\$launcher_pid\" > \"\$server_dir/server.launcher.pid\"
	sleep 1
	actual_pid=\"\$launcher_pid\"
	resolved_pid=\"\$(ps -eo pid=,comm=,args= | awk -v addr=$(cloudlab_q "${server_addrs[$idx]}") '\$2 ~ /^rocksdb_server/ && index(\$0, addr) {print \$1; exit}')\"
	if [[ -z \"\$resolved_pid\" ]]; then
	  resolved_pid=\"\$(ps -eo pid=,ppid=,comm=,args= | awk -v ppid=\"\$launcher_pid\" '\$2 == ppid && \$3 ~ /^rocksdb_server/ {print \$1; exit}')\"
	fi
	if [[ -n \"\$resolved_pid\" ]]; then
	  actual_pid=\"\$resolved_pid\"
	fi
	if ! ps -p \"\$actual_pid\" -o args= 2>/dev/null | grep -q 'rocksdb_server_brpc'; then
	  echo \"failed to resolve rocksdb_server_brpc pid; launcher_pid=\$launcher_pid actual_pid=\$actual_pid\" >&2
	  ps -eo pid=,ppid=,args= | grep -E 'rocksdb_server_brpc|sudo -n prlimit|spdk_tgt|nvmf' | grep -v grep >&2 || true
	  exit 64
	fi
	echo \"\$actual_pid\" > \"\$server_dir/server.pid\"
		"
    launch_rc=$?
    if [[ "$launch_rc" -eq 0 ]]; then
      brpc04_wait_server "$server" "$server_dir/server.pid"
      launch_rc=$?
    fi
    if [[ "$launch_rc" -ne 0 ]]; then
      break
    fi
  done
  set -e
  if [[ "$launch_rc" -ne 0 ]]; then
    brpc04_stop_servers "$variant" "$round" "$app_server_count" || true
    brpc04_cleanup_storage_backend "$variant" "$round" "$app_server_count" || true
    brpc04_stop_nof_targets "$round" "$rf" "$target_log_root" "$target_count" || true
    brpc04_kill_leftover_servers "$app_server_count" || true
    cloudlab_fail "bRPC/RocksDB server launch failed: variant=$variant RF=$rf threads=$threads rc=$launch_rc"
  fi
  if brpc04_variant_storage_replicated "$variant"; then
    brpc04_check_storage_health "post-${variant}-${round}-server-launch" "$target_count" "$round" || \
      cloudlab_fail "storage health gate failed after server launch: variant=$variant RF=$rf threads=$threads"
  fi

  local point_rc=0
  set +e
  brpc04_run_step "$variant" "$round" load_node_cpu_start \
    brpc04_node_cpu_snapshot "$variant" "$round" load start "$app_server_count" "$target_count" || point_rc=$?
  if [[ "$point_rc" -eq 0 ]]; then
    brpc04_run_step "$variant" "$round" load_cpu_start \
      brpc04_cpu_snapshot "$variant" "$round" load start "$app_server_count" "$target_count" "$target_log_root" || point_rc=$?
  fi
  if [[ "$point_rc" -eq 0 ]]; then
    brpc04_run_step "$variant" "$round" load_ycsb \
      brpc04_run_ycsb_phase "$variant" "$round" load "$rf" "$threads" "$kv_size" "$record_count" "$operation_count" "$server_csv" "$replication_mode" || point_rc=$?
  fi
  if [[ "$point_rc" -eq 0 ]]; then
    brpc04_run_step "$variant" "$round" load_cpu_end \
      brpc04_cpu_snapshot "$variant" "$round" load end "$app_server_count" "$target_count" "$target_log_root" || point_rc=$?
  fi
  if [[ "$point_rc" -eq 0 ]]; then
    brpc04_run_step "$variant" "$round" load_cpu_diff \
      brpc04_cpu_diff "$round" load "$app_server_count" "$target_count" || point_rc=$?
  fi
  if [[ "$point_rc" -eq 0 ]]; then
    brpc04_run_step "$variant" "$round" load_node_cpu_end \
      brpc04_node_cpu_snapshot "$variant" "$round" load end "$app_server_count" "$target_count" || point_rc=$?
  fi
  if [[ "$point_rc" -eq 0 ]]; then
    brpc04_run_step "$variant" "$round" load_node_cpu_diff \
      brpc04_node_cpu_diff "$round" load "$app_server_count" "$target_count" || point_rc=$?
  fi
  if [[ "$point_rc" -eq 0 ]] && brpc04_variant_storage_replicated "$variant"; then
    brpc04_run_step "$variant" "$round" load_storage_health \
      brpc04_check_storage_health "post-${variant}-${round}-load" "$target_count" "$round" || point_rc=$?
  fi

  local load_only
  load_only="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_LOAD_ONLY 0)"

  if [[ "$point_rc" -eq 0 ]] && ! brpc04_bool_enabled "$load_only"; then
    local -a run_workloads=()
    local run_workload run_label
    if brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_YCSB_SEQUENCE 0)"; then
      while IFS= read -r run_workload; do
        [[ -n "$run_workload" ]] && run_workloads+=("$run_workload")
      done < <(brpc04_run_workloads)
    else
      run_workloads=("")
    fi

    for run_workload in "${run_workloads[@]}"; do
      run_label="$(brpc04_phase_label run "$run_workload")"
      if [[ "$point_rc" -eq 0 ]]; then
        brpc04_run_step "$variant" "$round" "${run_label}_node_cpu_start" \
          brpc04_node_cpu_snapshot "$variant" "$round" "$run_label" start "$app_server_count" "$target_count" || point_rc=$?
      fi
      if [[ "$point_rc" -eq 0 ]]; then
        brpc04_run_step "$variant" "$round" "${run_label}_cpu_start" \
          brpc04_cpu_snapshot "$variant" "$round" "$run_label" start "$app_server_count" "$target_count" "$target_log_root" || point_rc=$?
      fi
      if [[ "$point_rc" -eq 0 ]]; then
        brpc04_run_step "$variant" "$round" "${run_label}_ycsb" \
          brpc04_run_ycsb_phase "$variant" "$round" run "$rf" "$threads" "$kv_size" "$record_count" "$operation_count" "$server_csv" "$replication_mode" "$run_workload" || point_rc=$?
      fi
      if [[ "$point_rc" -eq 0 ]]; then
        brpc04_run_step "$variant" "$round" "${run_label}_cpu_end" \
          brpc04_cpu_snapshot "$variant" "$round" "$run_label" end "$app_server_count" "$target_count" "$target_log_root" || point_rc=$?
      fi
      if [[ "$point_rc" -eq 0 ]]; then
        brpc04_run_step "$variant" "$round" "${run_label}_cpu_diff" \
          brpc04_cpu_diff "$round" "$run_label" "$app_server_count" "$target_count" || point_rc=$?
      fi
      if [[ "$point_rc" -eq 0 ]]; then
        brpc04_run_step "$variant" "$round" "${run_label}_node_cpu_end" \
          brpc04_node_cpu_snapshot "$variant" "$round" "$run_label" end "$app_server_count" "$target_count" || point_rc=$?
      fi
      if [[ "$point_rc" -eq 0 ]]; then
        brpc04_run_step "$variant" "$round" "${run_label}_node_cpu_diff" \
          brpc04_node_cpu_diff "$round" "$run_label" "$app_server_count" "$target_count" || point_rc=$?
      fi
      if [[ "$point_rc" -eq 0 ]] && brpc04_variant_storage_replicated "$variant"; then
        brpc04_run_step "$variant" "$round" "${run_label}_storage_health" \
          brpc04_check_storage_health "post-${variant}-${round}-${run_label}" "$target_count" "$round" || point_rc=$?
      fi
      [[ "$point_rc" -eq 0 ]] || break
    done
  fi
  set -e

  local cleanup_rc=0
  if brpc04_variant_storage_replicated "$variant"; then
    brpc04_check_storage_health "pre-${variant}-${round}-server-stop" "$target_count" "$round" || cleanup_rc=$?
  fi
  brpc04_stop_servers "$variant" "$round" "$app_server_count" || cleanup_rc=$?
  if brpc04_variant_storage_replicated "$variant"; then
    brpc04_check_storage_health "post-${variant}-${round}-server-stop" "$target_count" "$round" cleanup_annotation || true
  fi
  brpc04_cleanup_storage_backend "$variant" "$round" "$app_server_count" || cleanup_rc=$?
  if brpc04_variant_storage_replicated "$variant"; then
    brpc04_check_storage_health "post-${variant}-${round}-backend-cleanup" "$target_count" "$round" cleanup_annotation || true
  fi
  if brpc04_variant_storage_replicated "$variant"; then
    brpc04_stop_nof_targets "$round" "$rf" "$target_log_root" "$target_count" || cleanup_rc=$?
    brpc04_check_storage_health "post-${variant}-${round}-target-stop" "$target_count" "$round" cleanup_annotation || true
  fi
  [[ "$cleanup_rc" -eq 0 ]] || cloudlab_fail "bRPC/RocksDB cleanup failed: variant=$variant RF=$rf threads=$threads rc=$cleanup_rc"
  [[ "$point_rc" -eq 0 ]] || cloudlab_fail "bRPC/RocksDB point failed: variant=$variant RF=$rf threads=$threads rc=$point_rc"
}

brpc04_collect_stage_outputs_light() {
  local stage="brpc_rocksdb_variants"
  local remote_stage local_stage host file_list_command
  remote_stage="$(cloudlab_remote_stage_dir "$stage")"
  local_stage="$NOFDB_EVAL_RAW_DIR/$stage"
  mkdir -p "$local_stage"

  file_list_command="find . -type f \\( -name 'round.env' -o -name 'harness.env' -o -name '*.export.log' -o -name '*.rc' -o -name '*.command.txt' -o -name '*.workload' -o -name '*.meta' -o -name 'latency_summary.tsv' -o -name 'latency_counts.tsv' -o -path '*/breakdown/*.tsv' \\) -print0"

  for host in $(cloudlab_all_hosts); do
    if ! cloudlab_ssh_bash "$host" "[[ -d $(cloudlab_q "$remote_stage") ]]"; then
      continue
    fi
    cloudlab_tar_remote_selection_to_local "$host" "$remote_stage" "$local_stage/$host" ":" "$file_list_command"
  done
}

cloudlab_require_core_config
if [[ "${NOFDB_EVAL_STACK_REQUIRES_STORAGE_INVENTORY:-0}" == "1" ]]; then
  cloudlab_fail "bRPC/RocksDB selected pool storage inventory is not complete; update selected pool data devices before local RocksDB runs"
fi
cloudlab_prepare_stage "brpc_rocksdb_variants"
brpc04_kill_leftover_servers
brpc04_update_remote_git
brpc04_sync_source_closure

variants=()
rf_values=()
thread_values=()
kv_values=()
brpc04_set_array variants NOFDB_EVAL_BRPC_ROCKSDB_VARIANTS brpc_rocksdb_rdma
brpc04_set_array rf_values NOFDB_EVAL_BRPC_ROCKSDB_REPLICATION_FACTORS 2 3
brpc04_set_array thread_values NOFDB_EVAL_BRPC_ROCKSDB_CLIENT_THREAD_SWEEP 1 2 4 8 16
brpc04_set_array kv_values NOFDB_EVAL_BRPC_ROCKSDB_KV_SIZES 1024

for variant in "${variants[@]}"; do
  if ! brpc04_variant_mode "$variant" >/dev/null; then
    cloudlab_fail "unknown bRPC/RocksDB variant: $variant"
  fi
  if ! brpc04_variant_supported "$variant"; then
    cloudlab_fail "bRPC/RocksDB variant $variant is not supported by this stage"
  fi
done

if brpc04_any_storage_variant "${variants[@]}"; then
  NOFDB_EVAL_BRPC_ROCKSDB_ENABLE_BLOBFS_BACKEND=ON
else
  NOFDB_EVAL_BRPC_ROCKSDB_ENABLE_BLOBFS_BACKEND="${NOFDB_EVAL_BRPC_ROCKSDB_ENABLE_BLOBFS_BACKEND:-OFF}"
fi

brpc04_build

brpc04_verify_built_server_flags

record_count="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_RECORD_COUNT "$(cloudlab_scalar NOFDB_EVAL_BASELINE_RECORD_COUNT 1000000)")"
operation_count="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_OPERATION_COUNT "$(cloudlab_scalar NOFDB_EVAL_BASELINE_OPERATION_COUNT 1000000)")"

for variant in "${variants[@]}"; do
  for rf in "${rf_values[@]}"; do
    [[ "$rf" =~ ^[0-9]+$ ]] || cloudlab_fail "invalid bRPC/RocksDB RF: $rf"
    [[ "$rf" -le "${#NOFDB_EVAL_SERVERS[@]}" ]] || cloudlab_fail "RF=$rf exceeds available bRPC/RocksDB servers"
    for kv_size in "${kv_values[@]}"; do
      for threads in "${thread_values[@]}"; do
        [[ "$threads" =~ ^[0-9]+$ ]] || cloudlab_fail "invalid bRPC/RocksDB thread count: $threads"
        brpc04_run_point "$variant" "$rf" "$threads" "$kv_size" "$record_count" "$operation_count"
      done
    done
  done
done

collect_mode="$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_COLLECT_MODE "")"
if [[ "$collect_mode" == skip || "$collect_mode" == none || "$collect_mode" == off ]]; then
  cloudlab_log "skip local bRPC/RocksDB collection for brpc_rocksdb_variants; raw traces remain on CloudLab for remote metrics aggregation"
elif brpc04_bool_enabled "$(cloudlab_scalar NOFDB_EVAL_BRPC_ROCKSDB_COLLECT_LIGHT 0)"; then
  if [[ "${NOFDB_EVAL_EXPERIMENT_ID:-}" == "05_latency_breakdown" ]]; then
    cloudlab_fail "Experiment 05 bRPC/RocksDB lite collection is removed: raw breakdown traces must stay on CloudLab; use remote plot-ready metrics aggregation instead"
  fi
  brpc04_collect_stage_outputs_light
else
  if [[ "${NOFDB_EVAL_EXPERIMENT_ID:-}" == "05_latency_breakdown" ]]; then
    cloudlab_fail "Experiment 05 bRPC/RocksDB full raw collection is disabled: use NOFDB_EVAL_BRPC_ROCKSDB_COLLECT_MODE=skip and remote plot-ready metrics aggregation"
  fi
  cloudlab_collect_stage_outputs "brpc_rocksdb_variants"
fi

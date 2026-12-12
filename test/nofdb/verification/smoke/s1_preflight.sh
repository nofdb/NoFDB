#!/usr/bin/env bash

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: ./s1_preflight.sh [--config <path>] [--run-id <id>] [--local-only]

Checks NoFDB S1 pre-smoke requirements:
  - static NoFDB config policy;
  - 800 GB-safe LBA/SST layout arithmetic;
  - remote node device, NUMA, hugepage, BDF, and binary-path status.

This script does not prewrite, format, or run a workload.
USAGE
}

log() {
  printf '[nofdb-s1] %s\n' "$*"
}

error() {
  printf '[nofdb-s1] ERROR: %s\n' "$*" >&2
  fail=1
}

die() {
  printf '[nofdb-s1] ERROR: %s\n' "$*" >&2
  exit 2
}

repo_root_from() {
  local dir="$1"
  while [[ "$dir" != "/" ]]; do
    if [[ -d "$dir/.git" && -d "$dir/test/nofdb" ]]; then
      printf '%s\n' "$dir"
      return 0
    fi
    dir="$(dirname "$dir")"
  done
  return 1
}

default_run_id() {
  printf '%s_nofdb_smoke_s1_r01\n' "$(date +%Y%m%d)"
}

const_uint() {
  local name="$1"
  sed -nE "s/^constexpr static (const )?(uint64_t|size_t|uint8_t|int) +${name} = ([0-9]+)U?;.*/\3/p" "$nofdb_header" | head -1
}

const_decl_expr() {
  local name="$1"
  awk -v name="$name" '
    ($0 ~ /^constexpr static/ || $0 ~ /^static constexpr/) &&
    $0 ~ ("[[:space:]]" name "[[:space:]]*=") {
      line = $0
      while (line !~ /;/ && getline > 0) {
        line = line " " $0
      }
      sub(/^.*=[[:space:]]*/, "", line)
      sub(/;.*/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      print line
      exit
    }
  ' "$nofdb_header"
}

const_uint_expr() {
  local name="$1"
  local expr
  expr="$(const_decl_expr "$name")"
  [[ -n "$expr" ]] || return 0
  expr="$(printf '%s\n' "$expr" | sed -E 's/([0-9]+)(ULL|LLU|UL|LU|LL|U|L)/\1/g')"
  expr="${expr//metadata_reserved_bytes/${metadata_reserved_bytes:-}}"
  expr="${expr//wal_block_size/${wal_block_size:-}}"
  if [[ "$expr" =~ ^[[:space:]0-9+\-\*\/\(\)]+$ ]]; then
    printf '%s\n' "$((expr))"
  fi
}

const_bool() {
  local name="$1"
  sed -nE "s/^constexpr static bool ${name} = (true|false);.*/\1/p" "$nofdb_header" | head -1
}

reserve_values() {
  awk '
    /reserve_space_multiplier/ { flag=1; next }
    flag && /};/ { exit }
    flag {
      gsub(/[{},]/, " ")
      for (i = 1; i <= NF; i++) {
        if ($i != "") print $i
      }
    }
  ' "$nofdb_header"
}

layout_check_for_sector() {
  local sector_size="$1"
  local report="$2"
  local rc
  set +e
  awk \
    -v sector="$sector_size" \
    -v node_num="$node_num" \
    -v lba_capacity="$lba_capacity" \
    -v lba_space_end="$lba_space_end" \
    -v manifest="$manifest_blocks" \
    -v blocks_wal="$blocks_foreach_wal" \
    -v wal_count="$wal_count" \
    -v lower="$lower_concurrency" \
    -v l0="$l0_slow_down" \
    -v r0="$reserve0" \
    -v r1="$reserve1" \
    -v r2="$reserve2" \
    -v r3="$reserve3" '
    BEGIN {
      gib = 1024 * 1024 * 1024
      sst_bytes = 16384 * 4096
      start = manifest + blocks_wal * wal_count * lower
      counts0 = int(l0 * r0)
      counts1 = int((4 * 2.56 * gib) / sst_bytes * r1)
      counts2 = int((1.5 * 25.6 * gib) / sst_bytes * r2)
      counts3 = int((256 * gib) / sst_bytes * r3)
      count_total = counts0 + counts1 + counts2 + counts3
      sst_blocks = int((sst_bytes + sector - 1) / sector)
      required_blocks = start + count_total * sst_blocks
      printf("sector_size=%s\n", sector)
      printf("node_num=%s\n", node_num)
      printf("lba_capacity=%s\n", lba_capacity)
      printf("lba_space_end=%s\n", lba_space_end)
      printf("lba_space_end_expected=%s\n", node_num * lba_capacity)
      printf("lba_space_start=%s\n", start)
      printf("sst_count_l0=%s\n", counts0)
      printf("sst_count_l1=%s\n", counts1)
      printf("sst_count_l2=%s\n", counts2)
      printf("sst_count_l3=%s\n", counts3)
      printf("sst_count_total=%s\n", count_total)
      printf("sst_blocks_each=%s\n", sst_blocks)
      printf("required_blocks_per_logical_node=%s\n", required_blocks)
      printf("required_bytes_per_logical_node=%s\n", required_blocks * sector)
      if (lba_space_end != node_num * lba_capacity) {
        printf("layout_status=bad_lba_space_end\n")
        exit 1
      }
      if (required_blocks > lba_capacity) {
        printf("layout_status=insufficient_lba_capacity\n")
        exit 1
      }
      printf("layout_status=ok\n")
      exit 0
    }
  ' > "$report"
  rc=$?
  set -e
  return "$rc"
}

remote_collect_command() {
  local label="$1"
  local internal_ip="$2"
  local nofdb_server="$3"
  local ycsb_bin="$4"
  local remote_header="$5"
  local data_device="$6"
  local data_bdf_value="$7"
  local system_bdf_value="$8"
  cat <<REMOTE
set -euo pipefail
device=$(printf '%q' "$data_device")
data_bdf=$(printf '%q' "$data_bdf_value")
system_bdf=$(printf '%q' "$system_bdf_value")
mlx=$(printf '%q' "$NOFDB_EVAL_MLX_DEVICE")
repo=$(printf '%q' "$NOFDB_EVAL_REMOTE_REPO")
remote_db=$(printf '%q' "$NOFDB_EVAL_REMOTE_DB_PATH")
nofdb_server=$(printf '%q' "$nofdb_server")
ycsb_bin=$(printf '%q' "$ycsb_bin")
remote_header=$(printf '%q' "$remote_header")
devbase=\$(basename "\$device")
sudo_prefix=""
if command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
  sudo_prefix="sudo -n"
fi
run_priv() {
  if [[ -n "\$sudo_prefix" ]]; then
    sudo -n "\$@"
  else
    "\$@"
  fi
}
resolve_bdf() {
  local dev="\$1"
  local block path cur base
  block="\$(basename "\$(readlink -f "\$dev")")"
  path="\$(readlink -f "/sys/class/block/\${block}/device" 2>/dev/null || true)"
  cur="\$path"
  while [[ "\$cur" != "/" && "\$cur" != "." && -n "\$cur" ]]; do
    base="\$(basename "\$cur")"
    if [[ "\$base" =~ ^[0-9a-fA-F]{4}:[0-9a-fA-F]{2}:[0-9a-fA-F]{2}\\.[0-7]$ ]]; then
      printf '%s\n' "\$base"
      return 0
    fi
    cur="\$(dirname "\$cur")"
  done
  return 1
}
echo "NODE_LABEL=$label"
echo "EXPECTED_INTERNAL_IP=$internal_ip"
echo "HOSTNAME=\$(hostname -f 2>/dev/null || hostname)"
echo "DATE_UTC=\$(date -u +%Y-%m-%dT%H:%M:%SZ)"
echo "DATA_DEVICE=\$device"
echo "DATA_DEVICE_EXISTS=\$(test -b "\$device" && echo 1 || echo 0)"
if [[ -b "\$device" ]]; then
  echo "DATA_DEVICE_BDF=\$(resolve_bdf "\$device" 2>/dev/null || echo ERROR)"
  echo "DATA_DEVICE_BYTES=\$(run_priv blockdev --getsize64 "\$device" 2>/dev/null || blockdev --getsize64 "\$device" 2>/dev/null || echo ERROR)"
  echo "DATA_DEVICE_SECTORS=\$(run_priv blockdev --getsz "\$device" 2>/dev/null || blockdev --getsz "\$device" 2>/dev/null || echo ERROR)"
  echo "DATA_DEVICE_SECTOR_SIZE=\$(run_priv blockdev --getss "\$device" 2>/dev/null || blockdev --getss "\$device" 2>/dev/null || cat "/sys/block/\$devbase/queue/logical_block_size" 2>/dev/null || echo ERROR)"
  echo "DATA_DEVICE_MODEL=\$(cat "/sys/block/\$devbase/device/model" 2>/dev/null || true)"
  echo "DATA_DEVICE_SERIAL=\$(cat "/sys/block/\$devbase/device/serial" 2>/dev/null || true)"
fi
echo "DATA_BDF=\$data_bdf"
echo "DATA_BDF_PRESENT=\$(test -e "/sys/bus/pci/devices/\$data_bdf" && echo 1 || echo 0)"
echo "DATA_BDF_NUMA_NODE=\$(cat "/sys/bus/pci/devices/\$data_bdf/numa_node" 2>/dev/null || echo UNKNOWN)"
echo "DATA_BDF_LOCAL_CPULIST=\$(cat "/sys/bus/pci/devices/\$data_bdf/local_cpulist" 2>/dev/null || echo UNKNOWN)"
echo "SYSTEM_BDF=\$system_bdf"
echo "SYSTEM_BDF_PRESENT=\$(test -e "/sys/bus/pci/devices/\$system_bdf" && echo 1 || echo 0)"
echo "SYSTEM_BDF_NUMA_NODE=\$(cat "/sys/bus/pci/devices/\$system_bdf/numa_node" 2>/dev/null || echo UNKNOWN)"
echo "MLX_DEVICE=\$mlx"
echo "MLX_PRESENT=\$(test -e "/sys/class/infiniband/\$mlx" && echo 1 || echo 0)"
echo "MLX_NUMA_NODE=\$(cat "/sys/class/infiniband/\$mlx/device/numa_node" 2>/dev/null || echo UNKNOWN)"
echo "MLX_LOCAL_CPULIST=\$(cat "/sys/class/infiniband/\$mlx/device/local_cpulist" 2>/dev/null || echo UNKNOWN)"
echo "REMOTE_REPO_EXISTS=\$(test -d "\$repo" && echo 1 || echo 0)"
echo "REMOTE_DB_PARENT_EXISTS=\$(test -d "\$(dirname "\$remote_db")" && echo 1 || echo 0)"
echo "NOFDB_SERVER_EXISTS=\$(test -e "\$nofdb_server" && echo 1 || echo 0)"
echo "NOFDB_SERVER_EXECUTABLE=\$(test -x "\$nofdb_server" && echo 1 || echo 0)"
echo "YCSB_EXISTS=\$(test -e "\$ycsb_bin" && echo 1 || echo 0)"
echo "YCSB_EXECUTABLE=\$(test -x "\$ycsb_bin" && echo 1 || echo 0)"
echo "REMOTE_CONFIG_HEADER_EXISTS=\$(test -e "\$remote_header" && echo 1 || echo 0)"
if [[ -e "\$remote_header" ]]; then
  grep -E "constexpr static bool cluster_use_rdma|constexpr static const char\\* server_addrs|constexpr static uint64_t lba_capacity|constexpr static uint64_t lba_space_end|constexpr static int L0_slow_down|reserve_space_multiplier" "\$remote_header" || true
fi
echo "MOUNTPOINTS_FOR_DATA_DEVICE_BEGIN"
findmnt -rn -S "\$device" 2>/dev/null || true
findmnt -rn -S "\${device}p1" 2>/dev/null || true
echo "MOUNTPOINTS_FOR_DATA_DEVICE_END"
echo "ROOT_USERS_SWAP_BEGIN"
findmnt -rn -T / 2>/dev/null || true
findmnt -rn -T /users 2>/dev/null || true
swapon --show=NAME,TYPE,SIZE 2>/dev/null || true
echo "ROOT_USERS_SWAP_END"
echo "LSCPU_NUMA_BEGIN"
lscpu 2>/dev/null | egrep "CPU\\(s\\)|Thread|Core|Socket|NUMA" || true
echo "LSCPU_NUMA_END"
echo "NUMACTL_BEGIN"
if command -v numactl >/dev/null 2>&1; then numactl -H; else echo "numactl_missing=1"; fi
echo "NUMACTL_END"
echo "HUGEPAGES_BEGIN"
grep -H . /sys/kernel/mm/hugepages/hugepages-*/{free_hugepages,nr_hugepages,surplus_hugepages} 2>/dev/null || true
for n in /sys/devices/system/node/node*; do
  [[ -d "\$n" ]] || continue
  echo "NODE_HUGEPAGES \$n"
  grep -H . "\$n"/hugepages/hugepages-*/{free_hugepages,nr_hugepages,surplus_hugepages} 2>/dev/null || true
done
echo "HUGEPAGES_END"
REMOTE
}

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(repo_root_from "$script_dir")"
config_path="$script_dir/config.cloudlab"
run_id=""
local_only=0
fail=0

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
    --local-only)
      local_only=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

[[ -f "$config_path" ]] || die "config not found: $config_path"
if [[ -z "$run_id" ]]; then
  run_id="$(default_run_id)"
fi

# shellcheck source=/dev/null
source "$config_path"

export NOFDB_EVAL_REPO_ROOT="$repo_root"
export NOFDB_EVAL_EXPERIMENT_ID="nofdb_verification_smoke"
export NOFDB_EVAL_RUN_ID="$run_id"
export NOFDB_EVAL_TEST_DIR="$repo_root/test/nofdb/verification/smoke"
export NOFDB_EVAL_DATA_DIR="$repo_root/data/nofdb/verification/smoke"
export NOFDB_EVAL_RAW_DIR="$NOFDB_EVAL_DATA_DIR/raw/$run_id"

# shellcheck source=/dev/null
source "$repo_root/test/nofdb/common/cloudlab_common.sh"

cloudlab_require_core_config
cloudlab_require_configured_server_ips

raw_dir="$NOFDB_EVAL_RAW_DIR/s1_preflight"
mkdir -p "$raw_dir"

nofdb_header="$repo_root/deps/rocksdb-nofdb/db/nofdb/nofdb_config_default.h"
[[ -f "$nofdb_header" ]] || die "missing NoFDB config header: $nofdb_header"

node_num="$(const_uint node_num)"
lba_space_end="$(const_uint lba_space_end)"
lba_capacity="$(const_uint lba_capacity)"
manifest_blocks="$(const_uint manifest_blocks)"
blocks_foreach_wal="$(const_uint blocks_foreach_wal)"
wal_count="$(const_uint wal_count)"
lower_concurrency="$(const_uint lower_concurrency)"
l0_slow_down="$(const_uint L0_slow_down)"
wal_block_size="$(const_uint wal_block_size)"
metadata_reserved_bytes="$(const_uint_expr metadata_reserved_bytes)"
metadata_reserved_blocks="$(const_uint_expr metadata_reserved_blocks)"
cluster_use_rdma="$(const_bool cluster_use_rdma)"
public_use_rdma="$(const_bool public_use_rdma)"

reserves=()
while IFS= read -r reserve_value; do
  reserves+=("$reserve_value")
done < <(reserve_values)
reserve0="${reserves[0]:-}"
reserve1="${reserves[1]:-}"
reserve2="${reserves[2]:-}"
reserve3="${reserves[3]:-}"

{
  echo "config_path=$config_path"
  echo "nofdb_header=$nofdb_header"
  echo "node_num=$node_num"
  echo "lba_space_end=$lba_space_end"
  echo "lba_capacity=$lba_capacity"
  echo "metadata_reserved_blocks=$metadata_reserved_blocks"
  echo "manifest_blocks=$manifest_blocks"
  echo "blocks_foreach_wal=$blocks_foreach_wal"
  echo "wal_count=$wal_count"
  echo "lower_concurrency=$lower_concurrency"
  echo "L0_slow_down=$l0_slow_down"
  echo "reserve_space_multiplier=$reserve0 $reserve1 $reserve2 $reserve3"
  echo "public_use_rdma=$public_use_rdma"
  echo "cluster_use_rdma=$cluster_use_rdma"
  grep -E '^constexpr static const char\* (server_addrs|rpc_server_addrs) =' "$nofdb_header" || true
} > "$raw_dir/static_config.txt"

[[ -n "$node_num" && -n "$lba_space_end" && -n "$lba_capacity" ]] ||
  error "failed to parse NoFDB LBA constants from $nofdb_header"
[[ -n "$metadata_reserved_blocks" && -n "$blocks_foreach_wal" && -n "$wal_count" && -n "$lower_concurrency" ]] ||
  error "failed to parse NoFDB metadata/WAL constants from $nofdb_header"
[[ -n "$reserve0" && -n "$reserve1" && -n "$reserve2" && -n "$reserve3" ]] ||
  error "failed to parse reserve_space_multiplier from $nofdb_header"

expected_cluster_use_rdma="${NOFDB_SMOKE_EXPECT_CLUSTER_USE_RDMA:-0}"
if [[ "$expected_cluster_use_rdma" == "0" ]]; then
  [[ "$cluster_use_rdma" == "false" ]] ||
    error "cluster_use_rdma must be false for default smoke RPC/TCP profile"
else
  [[ "$cluster_use_rdma" == "true" ]] ||
    error "cluster_use_rdma must be true for requested RPC/RDMA profile"
fi
[[ "$public_use_rdma" == "false" ]] ||
  error "public_use_rdma should stay false for smoke"

server_addrs_line="$(grep -E '^constexpr static const char\* server_addrs = ' "$nofdb_header" || true)"
[[ -n "$server_addrs_line" ]] || error "NoFDBConfig::server_addrs must be active"
for idx in "${!NOFDB_EVAL_SERVER_IPS[@]}"; do
  ip="${NOFDB_EVAL_SERVER_IPS[$idx]}"
  node_idx="$idx"
  if declare -p NOFDB_SMOKE_SERVER_NODE_INDICES >/dev/null 2>&1; then
    node_idx="${NOFDB_SMOKE_SERVER_NODE_INDICES[$idx]}"
  fi
  case "${NOFDB_SMOKE_SKIP_COLOCATED_TARGET_NVMF:-0}" in
    1|true|TRUE|yes|YES|on|ON)
      if [[ "${NOFDB_EVAL_SERVERS[$idx]}" == "$NOFDB_EVAL_CLIENT" ]]; then
        expected_bdf="${NOFDB_EVAL_NODE_DATA_BDFS[$node_idx]:-${NOFDB_EVAL_DATA_SSD_BDF}}"
        [[ "$server_addrs_line" == *"${idx},trtype:PCIe traddr:${expected_bdf}"* ]] ||
          error "server_addrs target $idx must use colocated PCIe BDF $expected_bdf"
        continue
      fi
      ;;
  esac
  [[ "$server_addrs_line" == *"${idx},trtype:rdma "*"traddr:${ip} "* ]] ||
    error "server_addrs target $idx must contain RDMA smoke server internal IP $ip"
done

manifest_blocks="$metadata_reserved_blocks"

if ! layout_check_for_sector 512 "$raw_dir/layout_static_sector512.txt"; then
  error "static 512-byte-sector layout is unsafe; see $raw_dir/layout_static_sector512.txt"
fi

nofdb_server="$(cloudlab_nofdb_binary nofdb_full_server)"
ycsb_bin="$(cloudlab_ycsb_binary)"
remote_header="$(cloudlab_scalar NOFDB_SMOKE_NOFDB_CONFIG_HEADER "${NOFDB_EVAL_REMOTE_REPO}/deps/rocksdb-nofdb/db/nofdb/nofdb_config_default.h")"
min_bytes="$(cloudlab_scalar NOFDB_SMOKE_MIN_DATA_DEVICE_BYTES 750000000000)"

if [[ "$local_only" -eq 0 ]]; then
  smoke_hosts=(
    "node0|${NOFDB_EVAL_NOF_CONTROL_HOST:-${NOFDB_EVAL_NODES[0]}}|${NOFDB_EVAL_NODE_INTERNAL_IPS[0]}|control|0"
    "node1|${NOFDB_EVAL_CLIENT}|${NOFDB_EVAL_SERVER_IPS[0]}|client_server|1"
    "node2|${NOFDB_EVAL_SERVERS[1]}|${NOFDB_EVAL_SERVER_IPS[1]}|server|2"
    "node3|${NOFDB_EVAL_SERVERS[2]}|${NOFDB_EVAL_SERVER_IPS[2]}|server|3"
  )

  for entry in "${smoke_hosts[@]}"; do
    IFS='|' read -r label host internal_ip role node_idx <<< "$entry"
    data_device="${NOFDB_EVAL_NODE_DATA_DEVICES[$node_idx]}"
    data_bdf="${NOFDB_EVAL_NODE_DATA_BDFS[$node_idx]}"
    system_bdf="${NOFDB_EVAL_NODE_SYSTEM_BDFS[$node_idx]}"
    out="$raw_dir/${label}_${host}.txt"
    log "collecting $label $host"
    set +e
    cloudlab_ssh_bash "$host" "$(remote_collect_command "$label" "$internal_ip" "$nofdb_server" "$ycsb_bin" "$remote_header" "$data_device" "$data_bdf" "$system_bdf")" > "$out" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]]; then
      error "remote collection failed for $label $host, rc=$rc; see $out"
      continue
    fi

    bytes="$(sed -n 's/^DATA_DEVICE_BYTES=//p' "$out" | tail -1)"
    sectors="$(sed -n 's/^DATA_DEVICE_SECTORS=//p' "$out" | tail -1)"
    sector_size="$(sed -n 's/^DATA_DEVICE_SECTOR_SIZE=//p' "$out" | tail -1)"
    [[ "$bytes" =~ ^[0-9]+$ ]] || {
      error "$label did not report numeric DATA_DEVICE_BYTES; see $out"
      continue
    }
    [[ "$sectors" =~ ^[0-9]+$ ]] || {
      error "$label did not report numeric DATA_DEVICE_SECTORS; see $out"
      continue
    }
    [[ "$sector_size" =~ ^[0-9]+$ ]] || {
      error "$label did not report numeric DATA_DEVICE_SECTOR_SIZE; see $out"
      continue
    }
    (( bytes >= min_bytes )) || error "$label data device smaller than expected: bytes=$bytes min=$min_bytes"
    (( node_num * lba_capacity < sectors )) ||
      error "$label namespace sectors=$sectors cannot hold node_num*lba_capacity=$((node_num * lba_capacity))"
    if ! layout_check_for_sector "$sector_size" "$raw_dir/${label}_layout_sector${sector_size}.txt"; then
      error "$label layout is unsafe for sector size $sector_size; see $raw_dir/${label}_layout_sector${sector_size}.txt"
    fi
    grep -q '^DATA_BDF_PRESENT=1$' "$out" || error "$label data BDF is not present"
    grep -q "^DATA_DEVICE_BDF=${data_bdf}$" "$out" ||
      error "$label data device $data_device does not resolve to configured data BDF $data_bdf"
    if awk '/^MOUNTPOINTS_FOR_DATA_DEVICE_BEGIN$/ {inside=1; next} /^MOUNTPOINTS_FOR_DATA_DEVICE_END$/ {inside=0} inside && NF {found=1} END {exit found ? 0 : 1}' "$out"; then
      error "$label configured data device $data_device or its partitions are mounted"
    fi
    if awk -v dev="$data_device" '/^ROOT_USERS_SWAP_BEGIN$/ {inside=1; next} /^ROOT_USERS_SWAP_END$/ {inside=0} inside && index($0, dev) {found=1} END {exit found ? 0 : 1}' "$out"; then
      error "$label configured data device $data_device backs root/users/swap"
    fi
    grep -q '^MLX_PRESENT=1$' "$out" || error "$label mlx device is not present"
    grep -q '^REMOTE_REPO_EXISTS=1$' "$out" || error "$label remote repo is missing"
    grep -q '^REMOTE_DB_PARENT_EXISTS=1$' "$out" || error "$label remote DB parent path is missing"
    if [[ "$role" != "control" ]]; then
      if ! grep -q '^NOFDB_SERVER_EXECUTABLE=1$' "$out"; then
        log "$label NoFDB server binary is not ready yet; T2 build gate will verify it"
      fi
    fi
    if [[ "$host" == "$NOFDB_EVAL_CLIENT" ]]; then
      if ! grep -q '^YCSB_EXECUTABLE=1$' "$out"; then
        log "$label YCSB binary is not ready yet; T2 build gate will verify it"
      fi
    fi
    grep -q '^REMOTE_CONFIG_HEADER_EXISTS=1$' "$out" || error "$label remote NoFDB config header is missing"
    if grep -q '^REMOTE_CONFIG_HEADER_EXISTS=1$' "$out"; then
      grep -q 'constexpr static bool cluster_use_rdma = false;' "$out" ||
        error "$label remote NoFDB config does not use RPC/TCP cluster profile"
      for ip in "${NOFDB_EVAL_SERVER_IPS[@]}"; do
        grep -q "traddr:${ip} " "$out" ||
          error "$label remote NoFDB config does not contain server IP $ip"
      done
    fi
  done

  log "checking NoFDB build profile on client"
  if ! cloudlab_verify_nofdb_build_profile "$NOFDB_EVAL_CLIENT" > "$raw_dir/build_profile.txt" 2>&1; then
    log "NoFDB build profile is not ready yet; T2 build gate will verify it; see $raw_dir/build_profile.txt"
  fi

  log "checking NoFDB server binary consistency"
  if ! cloudlab_verify_nofdb_binary_consistency > "$raw_dir/binary_consistency.txt" 2>&1; then
    log "NoFDB server binary consistency is not ready yet; T2 build gate will verify it; see $raw_dir/binary_consistency.txt"
  fi

  log "checking pre-run cleanup state"
  if ! cloudlab_verify_nofdb_post_cleanup > "$raw_dir/pre_run_cleanup_state.txt" 2>&1; then
    error "pre-run cleanup state check failed; see $raw_dir/pre_run_cleanup_state.txt"
  fi
else
  log "local-only mode; skipped remote node collection"
fi

if [[ "$fail" -ne 0 ]]; then
  log "S1 preflight failed; raw output: $raw_dir"
  exit 1
fi

log "S1 preflight passed; raw output: $raw_dir"

#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/setup/revision/config.cloudlab"
source "${REPO_ROOT}/test/revision/01_replicated_bdev_feasibility_validation/lib/shared_nof_targets.sh"

EXPERIMENT_ID="${NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE:-01_replicated_bdev_feasibility_validation}"
ITERATION_ID="${1:-$(date +%Y%m%d)_r67_blobfs_rocksdb_direct_aio_smoke}"
MODE="${2:-aio}"
RUN_KIND="${NOFDB_REVISION_BLOBFS_RUN_KIND:-smoke}"
CLIENT_ALIAS="${NOFDB_REVISION_CLIENT_ALIAS}"
CLIENT_HOST="${NOFDB_REVISION_CLIENT_HOST}"
CLIENT_IP="${NOFDB_REVISION_CLIENT_IP}"
TRANSPORT="${NOFDB_REVISION_NVMF_TRANSPORT}"
PORT="${NOFDB_REVISION_NVMF_PORT}"
NQN_BASE="nqn.2026-06.io.nofdb.revision.blobfs"
SPDK_COMMIT="$(git -C "${REPO_ROOT}/deps/spdk-nofdb" rev-parse HEAD 2>/dev/null || echo unavailable)"
TARGET_CPU_MASK="${NOFDB_REVISION_BLOBFS_TARGET_CPU_MASK:-0x2}"
TARGET_MEM_MB="${NOFDB_REVISION_BLOBFS_TARGET_MEM_MB:-2048}"
BLOBFS_MKFS_CPU_MASK="${NOFDB_REVISION_BLOBFS_MKFS_CPU_MASK:-0x4}"
BLOBFS_MKFS_MEM_MB="${NOFDB_REVISION_BLOBFS_MKFS_MEM_MB:-2048}"
SPDK_IOVA_MODE="${NOFDB_REVISION_SPDK_IOVA_MODE:-va}"
USE_SHARED_NOF_TARGETS="${NOFDB_REVISION_USE_SHARED_NOF_TARGETS:-1}"
SHARED_NOF_TARGET_LOG_ROOT=""
SHARED_NOF_TARGET_COUNT="${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"
SHARED_NOF_SPDK_SHM_ID="${NOFDB_REVISION_SHARED_NOF_SPDK_SHM_ID:-230}"
case "${RUN_KIND}" in
  smoke)
    BLOBFS_DEFAULT_RECORD_COUNT="1000"
    BLOBFS_DEFAULT_PHASE_PAUSE_SECONDS="3"
    BLOBFS_DEFAULT_CACHE_SIZE_MB="128"
    BLOBFS_DEFAULT_LOAD_CACHE_SIZE_MB="128"
    BLOBFS_DEFAULT_RUN_CACHE_SIZE_MB="128"
    BLOBFS_REPLICATED_CLIENT_DIR_NAME="blobfs_direct_replicated_smoke"
    BLOBFS_AIO_CLIENT_DIR_NAME="blobfs_direct_aio_smoke"
    BLOBFS_PAPER_CURRENT_ELIGIBLE="no"
    ;;
  formal)
    if [[ "${MODE}" != "replicated" ]]; then
      echo "ERROR: BlobFS formal mode only supports replicated mode" >&2
      exit 2
    fi
    BLOBFS_DEFAULT_RECORD_COUNT="1000000"
    BLOBFS_DEFAULT_PHASE_PAUSE_SECONDS="10"
    BLOBFS_DEFAULT_CACHE_SIZE_MB="128"
    BLOBFS_DEFAULT_LOAD_CACHE_SIZE_MB="2048"
    BLOBFS_DEFAULT_RUN_CACHE_SIZE_MB="2048"
    BLOBFS_REPLICATED_CLIENT_DIR_NAME="blobfs_direct_formal"
    BLOBFS_AIO_CLIENT_DIR_NAME="blobfs_direct_aio_smoke"
    BLOBFS_PAPER_CURRENT_ELIGIBLE="candidate_after_review"
    ;;
  *)
    echo "ERROR: unknown NOFDB_REVISION_BLOBFS_RUN_KIND=${RUN_KIND}; expected smoke or formal" >&2
    exit 2
    ;;
esac
ROCKSDB_NUM="${NOFDB_REVISION_BLOBFS_RECORD_COUNT:-${NOFDB_REVISION_BLOBFS_SMOKE_RECORD_COUNT:-${BLOBFS_DEFAULT_RECORD_COUNT}}}"
ROCKSDB_VALUE_SIZE="${NOFDB_REVISION_ROCKSDB_VALUE_SIZE:-1000}"
ROCKSDB_KEY_SIZE="${NOFDB_REVISION_ROCKSDB_KEY_SIZE:-24}"
ROCKSDB_THREADS="${NOFDB_REVISION_ROCKSDB_THREADS:-1}"
ROCKSDB_LOAD_SECONDS="${NOFDB_REVISION_ROCKSDB_LOAD_SECONDS:-0}"
ROCKSDB_SYNC="${NOFDB_REVISION_ROCKSDB_SYNC:-true}"
ROCKSDB_USE_FSYNC="false"
RECOVERY_PREFILL_MODE="${NOFDB_REVISION_RECOVERY_PREFILL_MODE:-false}"
RECOVERY_PREFILL_COMPACT="${NOFDB_REVISION_RECOVERY_PREFILL_COMPACT:-false}"
BLOBFS_PHASE_PAUSE_SECONDS="${NOFDB_REVISION_BLOBFS_PHASE_PAUSE_SECONDS:-${NOFDB_REVISION_BLOBFS_SMOKE_PHASE_PAUSE_SECONDS:-${BLOBFS_DEFAULT_PHASE_PAUSE_SECONDS}}}"
BLOBFS_CACHE_SIZE_MB="${NOFDB_REVISION_BLOBFS_CACHE_SIZE_MB:-${BLOBFS_DEFAULT_CACHE_SIZE_MB}}"
BLOBFS_LOAD_CACHE_SIZE_MB="${NOFDB_REVISION_BLOBFS_LOAD_CACHE_SIZE_MB:-${NOFDB_REVISION_BLOBFS_CACHE_SIZE_MB:-${BLOBFS_DEFAULT_LOAD_CACHE_SIZE_MB}}}"
BLOBFS_RUN_CACHE_SIZE_MB="${NOFDB_REVISION_BLOBFS_RUN_CACHE_SIZE_MB:-${NOFDB_REVISION_BLOBFS_CACHE_SIZE_MB:-${BLOBFS_DEFAULT_RUN_CACHE_SIZE_MB}}}"
BLOBFS_LOAD_PROCESS_TIMEOUT_SECONDS="${NOFDB_REVISION_BLOBFS_LOAD_PROCESS_TIMEOUT_SECONDS:-300}"
BLOBFS_LOAD_EXIT_GRACE_SECONDS="${NOFDB_REVISION_BLOBFS_LOAD_EXIT_GRACE_SECONDS:-60}"
BLOBFS_ALLOW_POST_EXPORT_TEARDOWN_FAILURE="${NOFDB_REVISION_BLOBFS_ALLOW_POST_EXPORT_TEARDOWN_FAILURE:-true}"
BLOBFS_CLIENT_START_PAUSE_SECONDS="${NOFDB_REVISION_BLOBFS_CLIENT_START_PAUSE_SECONDS:-0}"
BLOBFS_M1_LOAD_ONLY="${NOFDB_REVISION_BLOBFS_M1_LOAD_ONLY:-false}"
BLOBFS_FORCE_SPDK_REBUILD="${NOFDB_REVISION_BLOBFS_FORCE_SPDK_REBUILD:-0}"
SPDK_HUGEPAGES="${NOFDB_REVISION_SPDK_HUGEPAGES:-5120}"
BLOBFS_AIO_SIZE_MIB="${NOFDB_REVISION_BLOBFS_SMOKE_AIO_SIZE_MIB:-512}"
BLOBFS_AIO_BLOCK_SIZE="${NOFDB_REVISION_BLOBFS_SMOKE_AIO_BLOCK_SIZE:-4096}"
LOCAL_ITER_DIR="${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"
REMOTE_ITER_DIR="${NOFDB_REVISION_OUTPUT_ROOT}/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"

mkdir -p "${LOCAL_ITER_DIR}/raw/client" "${LOCAL_ITER_DIR}/raw/build"

nofdb_revision_require_allowed_test_ip "client" "${CLIENT_IP}"

is_truthy() {
  case "$1" in
    1|true|TRUE|yes|YES|on|ON)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

if ! is_truthy "${ROCKSDB_SYNC}" && ! is_truthy "${RECOVERY_PREFILL_MODE}"; then
  echo "ERROR: revision BlobFS/RocksDB baseline forbids ROCKSDB_SYNC=false outside recovery prefill." >&2
  exit 2
fi
if is_truthy "${RECOVERY_PREFILL_MODE}" && [[ -z "${NOFDB_REVISION_BLOBFS_CACHE_SIZE_MB+x}" ]]; then
  BLOBFS_CACHE_SIZE_MB="2048"
  if [[ -z "${NOFDB_REVISION_BLOBFS_LOAD_CACHE_SIZE_MB+x}" ]]; then
    BLOBFS_LOAD_CACHE_SIZE_MB="${BLOBFS_CACHE_SIZE_MB}"
  fi
  if [[ -z "${NOFDB_REVISION_BLOBFS_RUN_CACHE_SIZE_MB+x}" ]]; then
    BLOBFS_RUN_CACHE_SIZE_MB="${BLOBFS_CACHE_SIZE_MB}"
  fi
fi

remote_for_host() {
  local host="$1"
  printf '%s@%s\n' "${NOFDB_REVISION_USER}" "${host}"
}

remote_ssh() {
  local attempt
  local rc
  for attempt in 1 2 3; do
    ssh ${NOFDB_REVISION_SSH_OPTS:-} "$@"
    rc="$?"
    if [[ "${rc}" != "255" ]]; then
      return "${rc}"
    fi
    echo "WARN: SSH control-plane failure rc=255 attempt=${attempt}/3 remote=$1" >&2
    sleep "$((attempt * 5))"
  done
  return 255
}

remote_collect_results() {
  local remote
  remote="$(remote_for_host "${CLIENT_HOST}")"
  rsync -az --exclude '*.img' "${remote}:${REMOTE_ITER_DIR}/" "${LOCAL_ITER_DIR}/"
}

remote_collect_results_from_host() {
  local host="$1"
  local remote
  remote="$(remote_for_host "${host}")"
  rsync -az --exclude '*.img' "${remote}:${REMOTE_ITER_DIR}/" "${LOCAL_ITER_DIR}/" || true
}

remote_prepare_iteration_dir_for_host() {
  local host="$1"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" \
    "rm -rf '${REMOTE_ITER_DIR}' && mkdir -p '${REMOTE_ITER_DIR}/raw/client' '${REMOTE_ITER_DIR}/raw/build' '${REMOTE_ITER_DIR}/raw/targets'"
}

write_monitor_summary() {
  local monitor_json="$1"
  local summary_tsv="$2"
  python3 - "${monitor_json}" "${summary_tsv}" <<'PY'
import json
import sys

monitor_path = sys.argv[1]
summary_path = sys.argv[2]
with open(monitor_path, "r", encoding="utf-8") as handle:
    monitor = json.load(handle)
with open(summary_path, "w", encoding="utf-8") as handle:
    handle.write("scope\top\treplica_index\tfield\tvalue\n")
    handle.write(f"global\tall\tall\tattribution_enabled\t{monitor.get('attribution_enabled')}\n")
    handle.write(f"global\tall\tall\treplica_count\t{monitor.get('replica_count')}\n")
    for operation in monitor.get("operations", []):
        op = operation.get("op")
        for field in ("parent_ops", "parent_failed_ops", "user_bytes", "replicated_bytes"):
            handle.write(f"operation\t{op}\tall\t{field}\t{operation.get(field)}\n")
        for histogram_name in ("parent_latency", "critical_child_latency", "replicated_overhead_latency"):
            histogram = operation.get(histogram_name, {})
            handle.write(
                f"histogram\t{op}\tall\t{histogram_name}.total_count\t"
                f"{histogram.get('total_count')}\n"
            )
            handle.write(
                f"histogram\t{op}\tall\t{histogram_name}.max_ns\t"
                f"{histogram.get('max_ns')}\n"
            )
    for replica in monitor.get("replica_operations", []):
        op = replica.get("op")
        replica_index = replica.get("replica_index")
        for field in ("child_ops", "child_bytes", "child_submit_failures", "child_completion_failures", "read_selected_count", "read_retry_count"):
            handle.write(f"replica\t{op}\t{replica_index}\t{field}\t{replica.get(field)}\n")
PY
}

remote_preflight_rdma_device() {
  local alias="$1"
  local host="$2"
  local ip="$3"
  local netdev
  local rdma_bdf
  local remote
  netdev="$(nofdb_revision_internal_netdev_for_alias "${alias}")"
  rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${alias}")"
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${ip}' \
    '${netdev}' \
    '${rdma_bdf}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_PREFLIGHT_RDMA'
set -euo pipefail
alias="$1"
ip="$2"
netdev="$3"
rdma_bdf="$4"
iter_dir="$5"
preflight_dir="${iter_dir}/raw/targets/${alias}_rdma_preflight"
mkdir -p "${preflight_dir}"
rdma_dev=""
rdma_link_status=0
rdma_dev_netdevs=""
ibv_devinfo_available=0

ip -br addr >"${preflight_dir}/ip_addr.log"
rdma link show >"${preflight_dir}/rdma_link.log" 2>&1 || rdma_link_status="$?"
if command -v ibv_devinfo >/dev/null 2>&1; then
  ibv_devinfo_available=1
  ibv_devinfo -l >"${preflight_dir}/ibv_devinfo.log" 2>&1 || true
else
  printf 'ibv_devinfo command missing; falling back to sysfs and rdma link validation\n' \
    >"${preflight_dir}/ibv_devinfo.log"
fi
for ib_path in /sys/class/infiniband/*; do
  [[ -e "${ib_path}" ]] || continue
  if [[ "$(basename "$(readlink -f "${ib_path}/device")")" == "${rdma_bdf}" ]]; then
    rdma_dev="$(basename "${ib_path}")"
    rdma_dev_netdevs="$(ls "${ib_path}/device/net" 2>/dev/null | tr '\n' ' ' || true)"
    break
  fi
done
if [[ -n "${rdma_dev}" ]]; then
  if [[ "${ibv_devinfo_available}" == "1" ]]; then
    ibv_devinfo -d "${rdma_dev}" >"${preflight_dir}/ibv_devinfo_${rdma_dev}.log" 2>&1 || true
  else
    {
      printf 'ibv_devinfo command missing\n'
      for state_path in /sys/class/infiniband/"${rdma_dev}"/ports/*/state; do
        [[ -e "${state_path}" ]] || continue
        printf '%s: ' "${state_path}"
        cat "${state_path}" || true
      done
      for phys_path in /sys/class/infiniband/"${rdma_dev}"/ports/*/phys_state; do
        [[ -e "${phys_path}" ]] || continue
        printf '%s: ' "${phys_path}"
        cat "${phys_path}" || true
      done
    } >"${preflight_dir}/ibv_devinfo_${rdma_dev}.log"
  fi
fi
sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault|fw_fatal' | tail -n 80 \
  >"${preflight_dir}/dmesg_rdma_tail_before.log" 2>&1 || true

if ! ip -o -4 addr show dev "${netdev}" | grep -Fq "${ip}/"; then
  cat "${preflight_dir}/ip_addr.log" >&2
  exit 40
fi
if [[ -z "${rdma_dev}" ]]; then
  cat "${preflight_dir}/ibv_devinfo.log" >&2 || true
  exit 41
fi
if ! printf '%s\n' "${rdma_dev_netdevs}" | tr ' ' '\n' | grep -Fxq "${netdev}"; then
  printf 'RDMA device %s at %s is not bound to netdev %s; netdevs=%s\n' \
    "${rdma_dev}" "${rdma_bdf}" "${netdev}" "${rdma_dev_netdevs}" >&2
  exit 42
fi
if [[ "${ibv_devinfo_available}" == "1" ]]; then
  if ! grep -Eq 'state:[[:space:]]+PORT_ACTIVE' "${preflight_dir}/ibv_devinfo_${rdma_dev}.log"; then
    cat "${preflight_dir}/ibv_devinfo_${rdma_dev}.log" >&2 || true
    exit 43
  fi
else
  if ! grep -Eq 'ACTIVE|LinkUp' "${preflight_dir}/ibv_devinfo_${rdma_dev}.log"; then
    cat "${preflight_dir}/ibv_devinfo_${rdma_dev}.log" >&2 || true
    exit 43
  fi
fi
if [[ "${rdma_link_status}" == "0" ]] && grep -Fq "link ${rdma_dev}/" "${preflight_dir}/rdma_link.log"; then
  if ! grep -F "link ${rdma_dev}/" "${preflight_dir}/rdma_link.log" | grep -Fq "state ACTIVE"; then
    cat "${preflight_dir}/rdma_link.log" >&2
    exit 44
  fi
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'internal_ip=%s\n' "${ip}"
  printf 'internal_netdev=%s\n' "${netdev}"
  printf 'internal_rdma_dev=%s\n' "${rdma_dev}"
  printf 'internal_rdma_bdf=%s\n' "${rdma_bdf}"
  printf 'internal_rdma_dev_netdevs=%s\n' "${rdma_dev_netdevs}"
  printf 'ibv_devinfo_available=%s\n' "${ibv_devinfo_available}"
  printf 'rdma_link_status=%s\n' "${rdma_link_status}"
  printf 'rdma_validation=%s\n' 'bdf_sysfs_netdev_and_ibv_devinfo_or_sysfs_port_state'
} >"${preflight_dir}/rdma_preflight.meta"

echo "RDMA_PREFLIGHT_PASS alias=${alias} ip=${ip} rdma_dev=${rdma_dev} rdma_bdf=${rdma_bdf}"
REMOTE_PREFLIGHT_RDMA
}

remote_prepare_data_bdf_for_spdk() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local lane="$4"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${lane}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${NOFDB_REVISION_SPDK_HUGEMEM_MB}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_PREP_BDF'
set -euo pipefail
alias="$1"
data_bdf="$2"
lane="$3"
spdk_root="$4"
hugemem_mb="$5"
iter_dir="$6"
prep_dir="${iter_dir}/raw/targets/${alias}_${lane}"
mkdir -p "${prep_dir}"

cd "${spdk_root}"
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${prep_dir}/setup_reset_before.log" 2>&1 || true
sleep 2

if ! lspci -D -s "${data_bdf}" >"${prep_dir}/lspci.log" 2>&1; then
  cat "${prep_dir}/lspci.log" >&2
  exit 50
fi

root_sources="$(for p in / /users /users/cooliang /users/cooliang/setups; do findmnt -n -o SOURCE -T "$p" 2>/dev/null || true; done | sort -u)"
swap_sources="$(swapon --noheadings --raw --show=NAME 2>/dev/null || true)"
target_devices=""
for ns_path in /sys/bus/pci/devices/"${data_bdf}"/nvme/nvme*/nvme*n1; do
  [[ -e "${ns_path}" ]] || continue
  dev="$(basename "${ns_path}")"
  target_devices="${target_devices}${target_devices:+;} /dev/${dev}"
  if printf '%s\n' "${root_sources}" | grep -Eq "^/dev/${dev}([p0-9]|$)"; then
    echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=root_or_user_device dev=/dev/${dev}" >&2
    exit 51
  fi
  if printf '%s\n' "${swap_sources}" | grep -Eq "^/dev/${dev}([p0-9]|$)"; then
    echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=swap_device dev=/dev/${dev}" >&2
    exit 51
  fi
  if lsblk -nrpo MOUNTPOINT "/dev/${dev}" 2>/dev/null | awk 'NF {bad=1} END {exit bad?0:1}'; then
    echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=mounted_device dev=/dev/${dev}" >&2
    lsblk "/dev/${dev}" >&2 || true
    exit 51
  fi
done
if [[ -z "${target_devices}" ]]; then
  echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=no_kernel_nvme_device_after_reset" >&2
  exit 51
fi

{
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'target_devices=%s\n' "${target_devices}"
  printf 'root_sources=%s\n' "${root_sources}"
  lsblk -o NAME,TYPE,SIZE,FSTYPE,MOUNTPOINT ${target_devices} || true
} >"${prep_dir}/block_safety_before_wipe.log"
for dev in ${target_devices//;/ }; do
  sudo wipefs -a "${dev}" >>"${prep_dir}/wipefs_before_bind.log" 2>&1 || true
done

pages=$((hugemem_mb / 2))
sudo env CLEAR_HUGE=yes HUGE_EVEN_ALLOC=yes HUGEMEM="${hugemem_mb}" PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME \
  "${spdk_root}/scripts/setup.sh" >"${prep_dir}/setup_bind.log" 2>&1
{
  awk '/HugePages_Total|HugePages_Free|HugePages_Rsvd/ {print}' /proc/meminfo
  grep . /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages 2>/dev/null || true
} >"${prep_dir}/hugepages_setup.log"
actual_pages="$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
if [[ "${actual_pages}" != "${pages}" ]]; then
  cat "${prep_dir}/hugepages_setup.log" >&2
  echo "hugepage normalization failed on ${alias}: expected ${pages}, got ${actual_pages}" >&2
  exit 53
fi
sudo "${spdk_root}/scripts/setup.sh" status >"${prep_dir}/setup_status.log" 2>&1 || true
if ! grep -F "${data_bdf}" "${prep_dir}/setup_status.log" | grep -Eq 'vfio-pci|uio_pci_generic'; then
  cat "${prep_dir}/setup_status.log" >&2
  echo "SPDK did not bind expected BDF ${data_bdf}" >&2
  exit 52
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'lane=%s\n' "${lane}"
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'target_devices=%s\n' "${target_devices}"
  printf 'hugepages_total=%s\n' "$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
} >"${prep_dir}/prepare_data_bdf.meta"

echo "DATA_BDF_READY alias=${alias} bdf=${data_bdf} lane=${lane}"
REMOTE_PREP_BDF
}

remote_check_spdk_blobfs_build() {
  local alias="$1"
  local host="$2"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${SPDK_COMMIT}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_CHECK_SPDK'
set -euo pipefail
alias="$1"
spdk_root="$2"
spdk_commit="$3"
iter_dir="$4"
build_dir="${iter_dir}/raw/build/${alias}_spdk_blobfs_gate"
build_marker="${spdk_root}/build/.nofdb_revision_spdk_commit"
mkdir -p "${build_dir}"

if [[ ! -d "${spdk_root}" ]]; then
  echo "missing SPDK root ${spdk_root}" >&2
  exit 60
fi
if [[ "$(git -C "${spdk_root}" rev-parse HEAD 2>/dev/null || true)" != "${spdk_commit}" ]]; then
  echo "SPDK root commit mismatch: expected ${spdk_commit}, got $(git -C "${spdk_root}" rev-parse HEAD 2>/dev/null || echo unavailable)" >&2
  exit 61
fi

cd "${spdk_root}"
cleanup_kernel_nvmf_state() {
  sudo timeout 15 nvme disconnect-all >/dev/null 2>&1 || true
  if [[ -d /sys/kernel/config/nvmet ]]; then
    sudo find /sys/kernel/config/nvmet/ports -mindepth 2 -maxdepth 2 -path '*/subsystems/*' -type l -delete \
      >/dev/null 2>&1 || true
    local ns
    for ns in /sys/kernel/config/nvmet/subsystems/*/namespaces/*; do
      [[ -d "${ns}" ]] || continue
      echo 0 | sudo tee "${ns}/enable" >/dev/null 2>&1 || true
      sudo rmdir "${ns}" >/dev/null 2>&1 || true
    done
    sudo find /sys/kernel/config/nvmet/ports -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
    sudo find /sys/kernel/config/nvmet/subsystems -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
  fi
  sudo modprobe -r nvmet_rdma nvmet_tcp nvmet nvme_rdma nvme_tcp >/dev/null 2>&1 || true
}
cleanup_kernel_nvmf_state
if [[ -d "${spdk_root}/dpdk/.git" || -f "${spdk_root}/dpdk/meson.build" ]]; then
  :
else
  git submodule update --init --recursive --depth 1 \
    >"${build_dir}/spdk_submodules.log" 2>&1 || {
      cat "${build_dir}/spdk_submodules.log" >&2
      exit 62
    }
fi

if [[ ! -x "${spdk_root}/build/bin/spdk_tgt" ]] || \
   [[ ! -x "${spdk_root}/test/blobfs/mkfs/mkfs" ]] || \
   [[ ! -d "${spdk_root}/build/lib/pkgconfig" ]] || \
   [[ "$(cat "${build_marker}" 2>/dev/null || true)" != "${spdk_commit}" ]]; then
  jobs="$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)"
  if [[ ! -f "${spdk_root}/mk/config.mk" ]] || \
     ! grep -q '^CONFIG_RDMA?=y' "${spdk_root}/mk/config.mk" 2>/dev/null; then
    ./configure --with-rdma >"${build_dir}/configure_spdk.log" 2>&1 || {
      tail -n 200 "${build_dir}/configure_spdk.log" >&2 || true
      exit 63
    }
  fi
  make build_dir include/spdk/config.h >"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 63
  }
  make -C dpdkbuild -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 63
  }
  make -C isalbuild -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 63
  }
  make -C isalcryptobuild -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 63
  }
  make -C lib all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 63
  }
  make -C module all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 63
  }
  make -C app/spdk_tgt all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 63
  }
  make -C test/blobfs/mkfs all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 64
  }
  printf '%s\n' "${spdk_commit}" >"${build_marker}"
fi

test -x "${spdk_root}/build/bin/spdk_tgt"
test -x "${spdk_root}/test/blobfs/mkfs/mkfs"
grep -q '^CONFIG_RDMA?=y' "${spdk_root}/mk/config.mk"

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'spdk_root=%s\n' "${spdk_root}"
  printf 'spdk_expected_commit=%s\n' "${spdk_commit}"
  printf 'spdk_source_commit=%s\n' "$(git -C "${spdk_root}" rev-parse HEAD)"
  printf 'spdk_build_marker=%s\n' "$(cat "${build_marker}" 2>/dev/null || echo missing)"
  printf 'spdk_tgt=%s\n' "${spdk_root}/build/bin/spdk_tgt"
  printf 'blobfs_mkfs=%s\n' "${spdk_root}/test/blobfs/mkfs/mkfs"
  grep '^CONFIG_FIO\|^CONFIG_RDMA' "${spdk_root}/mk/config.mk" 2>/dev/null || true
} >"${build_dir}/spdk_blobfs_gate.meta"

echo "SPDK_BLOBFS_GATE_PASS alias=${alias}"
REMOTE_CHECK_SPDK
}

remote_start_nvmf_target() {
  local alias="$1"
  local host="$2"
  local ip="$3"
  local data_bdf="$4"
  local idx="$5"
  local nqn="${NQN_BASE}:${alias}"
  local rdma_bdf
  local remote
  rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${alias}")"
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${ip}' \
    '${data_bdf}' \
    '${idx}' \
    '${nqn}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${TARGET_MEM_MB}' \
    '${TRANSPORT}' \
    '${PORT}' \
    '${TARGET_CPU_MASK}' \
    '${rdma_bdf}' \
    '${SPDK_IOVA_MODE}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_START_TARGET'
set -euo pipefail
alias="$1"
target_ip="$2"
data_bdf="$3"
idx="$4"
nqn="$5"
spdk_root="$6"
target_mem_mb="$7"
transport="$8"
port="$9"
cpu_mask="${10}"
rdma_bdf="${11}"
spdk_iova_mode="${12}"
iter_dir="${13}"
sock="/var/tmp/nofdb_revision_${alias}_blobfs.sock"
target_dir="${iter_dir}/raw/targets/${alias}_nvmf"
mkdir -p "${target_dir}"
rdma_dev="$(basename "$(find "/sys/bus/pci/devices/${rdma_bdf}/infiniband" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1)" 2>/dev/null || true)"
if [[ -z "${rdma_dev}" ]]; then
  echo "ERROR: unable to resolve RDMA device for bdf=${rdma_bdf}" >&2
  exit 69
fi

cd "${spdk_root}"
cleanup_kernel_nvmf_state() {
  sudo timeout 15 nvme disconnect-all >/dev/null 2>&1 || true
  if [[ -d /sys/kernel/config/nvmet ]]; then
    sudo find /sys/kernel/config/nvmet/ports -mindepth 2 -maxdepth 2 -path '*/subsystems/*' -type l -delete \
      >/dev/null 2>&1 || true
    local ns
    for ns in /sys/kernel/config/nvmet/subsystems/*/namespaces/*; do
      [[ -d "${ns}" ]] || continue
      echo 0 | sudo tee "${ns}/enable" >/dev/null 2>&1 || true
      sudo rmdir "${ns}" >/dev/null 2>&1 || true
    done
    sudo find /sys/kernel/config/nvmet/ports -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
    sudo find /sys/kernel/config/nvmet/subsystems -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
  fi
  sudo modprobe -r nvmet_rdma nvmet_tcp nvmet nvme_rdma nvme_tcp >/dev/null 2>&1 || true
}
cleanup_kernel_nvmf_state
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT >/dev/null 2>&1 || true
sudo pkill -f "${spdk_root}/build/bin/spdk_tgt.*${sock}" >/dev/null 2>&1 || true
sudo pkill -f "${spdk_root}/build/examples/nvmf.*${sock}" >/dev/null 2>&1 || true
sleep 1

sudo prlimit --memlock=unlimited:unlimited --nofile=1048576:1048576 -- \
  env NOFDB_SPDK_IOVA_MODE="${spdk_iova_mode}" SPDK_RDMA_ALLOWED_DEVICES="${rdma_dev}" \
  LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:${spdk_root}/isa-l/.libs:${spdk_root}/isa-l-crypto/.libs:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
  "${spdk_root}/build/bin/spdk_tgt" -m "${cpu_mask}" -s "${target_mem_mb}" -r "${sock}" \
  --iova-mode "${spdk_iova_mode}" \
  < /dev/null >"${target_dir}/nvmf_tgt.log" 2>&1 &
pid=$!
echo "${pid}" >"${target_dir}/nvmf_tgt.pid"

rpc_ready="0"
for _ in $(seq 1 30); do
  if sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" framework_get_subsystems \
      >"${target_dir}/rpc_ready.log" 2>&1; then
    rpc_ready="1"
    break
  fi
  sleep 1
done
if [[ "${rpc_ready}" != "1" ]]; then
  cat "${target_dir}/nvmf_tgt.log" >&2 || true
  cat "${target_dir}/rpc_ready.log" >&2 || true
  exit 70
fi

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_transport -t "${transport}" \
  -u 8192 -n 1024 >"${target_dir}/create_transport.log" 2>&1
nvme_ctlr="$(sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_nvme_attach_controller \
  -b "BlobfsTarget${idx}" -t PCIe -a "${data_bdf}" 2>&1 | tee "${target_dir}/attach_controller.log" | tail -n 1)"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_subsystem "${nqn}" \
  -a -s "BLOBFS${idx}0000000001" -d "NoFDB Revision BlobFS ${alias}" >"${target_dir}/create_subsystem.log" 2>&1
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_subsystem_add_ns "${nqn}" "${nvme_ctlr}" \
  >"${target_dir}/add_ns.log" 2>&1
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_subsystem_add_listener "${nqn}" \
  -t "${transport}" -a "${target_ip}" -s "${port}" >"${target_dir}/add_listener.log" 2>&1
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_get_subsystems \
  >"${target_dir}/subsystems.json" 2>&1

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'target_ip=%s\n' "${target_ip}"
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'transport=%s\n' "${transport}"
  printf 'port=%s\n' "${port}"
  printf 'nqn=%s\n' "${nqn}"
  printf 'nvme_ctlr=%s\n' "${nvme_ctlr}"
  printf 'pid=%s\n' "${pid}"
  printf 'target_app=%s\n' "${spdk_root}/build/bin/spdk_tgt"
  printf 'target_mem_mb=%s\n' "${target_mem_mb}"
  printf 'target_cpu_mask=%s\n' "${cpu_mask}"
  printf 'spdk_iova_mode=%s\n' "${spdk_iova_mode}"
  printf 'spdk_rdma_allowed_devices=%s\n' "${rdma_dev}"
  printf 'spdk_rdma_bdf_reference=%s\n' "${rdma_bdf}"
} >"${target_dir}/target.meta"

echo "TARGET_READY alias=${alias} ip=${target_ip} nqn=${nqn} bdev=${nvme_ctlr} data_bdf=${data_bdf}"
REMOTE_START_TARGET
}

remote_stop_nvmf_target() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local remote
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_STOP_TARGET'
set -euo pipefail
alias="$1"
data_bdf="$2"
spdk_root="$3"
iter_dir="$4"
sock="/var/tmp/nofdb_revision_${alias}_blobfs.sock"
target_dir="${iter_dir}/raw/targets/${alias}_nvmf"
mkdir -p "${target_dir}"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT \
  >"${target_dir}/stop_rpc.log" 2>&1 || true
sudo pkill -f "${spdk_root}/build/bin/spdk_tgt.*${sock}" >/dev/null 2>&1 || true
sudo pkill -f "${spdk_root}/build/examples/nvmf.*${sock}" >/dev/null 2>&1 || true
sleep 2
sudo timeout 15 nvme disconnect-all >/dev/null 2>&1 || true
sudo modprobe -r nvmet_rdma nvmet_tcp nvmet nvme_rdma nvme_tcp >/dev/null 2>&1 || true
sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault|fw_fatal' | tail -n 120 \
  >"${target_dir}/dmesg_after_stop.log" 2>&1 || true
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${target_dir}/setup_reset_after.log" 2>&1 || true
echo "TARGET_STOPPED alias=${alias} data_bdf=${data_bdf}"
REMOTE_STOP_TARGET
}

remote_collect_blobfs_target_window() {
  local alias="$1"
  local host="$2"
  local window="$3"
  local netdev
  local remote
  netdev="$(nofdb_revision_internal_netdev_for_alias "${alias}")"
  remote="$(remote_for_host "${host}")"
  remote_ssh "${remote}" "bash -s -- \
    '${alias}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}' \
    '${window}' \
    '${netdev}'" <<'REMOTE_COLLECT_TARGET_WINDOW'
set -euo pipefail
alias="$1"
spdk_root="$2"
iter_dir="$3"
window="$4"
netdev="$5"
sock="/var/tmp/nofdb_revision_${alias}_blobfs.sock"
target_dir="${iter_dir}/raw/targets/${alias}_nvmf"
collector_dir="${target_dir}/blobfs_formal_collectors/${window}"
mkdir -p "${collector_dir}"

if [[ ! -f "${target_dir}/target.meta" ]]; then
  echo "missing target.meta for ${alias}" >&2
  exit 80
fi
nvme_ctlr="$(awk -F= '$1=="nvme_ctlr" {print $2}' "${target_dir}/target.meta" | tail -n 1)"
if [[ -z "${nvme_ctlr}" ]]; then
  cat "${target_dir}/target.meta" >&2
  exit 81
fi

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_get_iostat -b "${nvme_ctlr}" \
  >"${collector_dir}/target_bdev_iostat.json" 2>"${collector_dir}/target_bdev_iostat.stderr"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_get_stats \
  >"${collector_dir}/nvmf_stats.json" 2>"${collector_dir}/nvmf_stats.stderr" || true
{
  printf 'node_alias=%s\n' "${alias}"
  printf 'window=%s\n' "${window}"
  printf 'netdev=%s\n' "${netdev}"
  printf 'collector_semantics=%s\n' 'sysfs_netdev_counter_not_reliable_for_rdma_traffic'
  printf 'rx_bytes=%s\n' "$(cat "/sys/class/net/${netdev}/statistics/rx_bytes")"
  printf 'tx_bytes=%s\n' "$(cat "/sys/class/net/${netdev}/statistics/tx_bytes")"
  printf 'rx_packets=%s\n' "$(cat "/sys/class/net/${netdev}/statistics/rx_packets")"
  printf 'tx_packets=%s\n' "$(cat "/sys/class/net/${netdev}/statistics/tx_packets")"
} >"${collector_dir}/target_netdev_stats.log" 2>"${collector_dir}/target_netdev_stats.stderr"
{
  printf 'node_alias=%s\n' "${alias}"
  printf 'window=%s\n' "${window}"
  printf 'nvme_ctlr=%s\n' "${nvme_ctlr}"
  printf 'target_bdev_iostat=%s\n' "${collector_dir}/target_bdev_iostat.json"
  printf 'nvmf_stats=%s\n' "${collector_dir}/nvmf_stats.json"
  printf 'target_netdev_stats=%s\n' "${collector_dir}/target_netdev_stats.log"
} >"${collector_dir}/collector.meta"

echo "BLOBFS_TARGET_COLLECTOR_PASS alias=${alias} window=${window}"
REMOTE_COLLECT_TARGET_WINDOW
}

build_replicated_bdev_json() {
  local client_ip="$1"
  local target_idx
  local controller_name
  local target_ip
  local nqn
  local host_svcid
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
    local local_idx
    local local_bdf
    local_idx="$(revision_primary_baseline_index)"
    local_bdf="$(nofdb_revision_data_bdf_for_alias "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}")"
    revision_build_shared_replicated_bdev_json \
      "Blobfs" \
      "${client_ip}" \
      "${local_idx}" \
      "${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}" \
      "${#NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}" \
      "false" \
      "1" \
      "200000" \
      "${local_bdf}"
    return 0
  fi
  cat <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
JSON
  for target_idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    controller_name="BlobfsRepNvmf$((target_idx + 1))"
    target_alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$target_idx]}"
    target_ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$target_idx]}"
    target_bdf="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_DATA_BDFS[$target_idx]}"
    nqn="${NQN_BASE}:${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$target_idx]}"
    host_svcid="$((NOFDB_REVISION_NVMF_HOST_PORT_BASE + 40 + target_idx + 1))"
    if [[ "${target_alias}" == "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" ]]; then
      cat <<JSON
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "PCIe",
            "traddr": "${target_bdf}"
          }
        },
JSON
      continue
    fi
    cat <<JSON
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "${TRANSPORT}",
            "adrfam": "IPv4",
            "traddr": "${target_ip}",
            "trsvcid": "${PORT}",
            "subnqn": "${nqn}",
            "hostaddr": "${client_ip}",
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
            "base_bdevs": ["BlobfsRepNvmf1n1", "BlobfsRepNvmf2n1", "BlobfsRepNvmf3n1"],
            "preferred_read_replica": "BlobfsRepNvmf1n1",
            "enable_metrics": true,
            "enable_attribution_monitor": true,
            "collect_latency": true
          }
        },
        {
          "method": "bdev_wait_for_examine"
        }
      ]
    }
  ]
}
JSON
}

remote_run_replicated_client_smoke() {
  local remote
  local zero_padding
  local rdma_bdf
  local config_json_b64
  local shared_mode
  local shared_local_idx
  remote="$(remote_for_host "${CLIENT_HOST}")"
  zero_padding="$((ROCKSDB_KEY_SIZE > 4 ? ROCKSDB_KEY_SIZE - 4 : 0))"
  rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${CLIENT_ALIAS}")"
  config_json_b64="$(build_replicated_bdev_json "${CLIENT_IP}" | base64 | tr -d '\n')"
  shared_mode="0"
  shared_local_idx="0"
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
    shared_mode="1"
    shared_local_idx="$(revision_primary_baseline_index)"
  fi
  remote_ssh "${remote}" "bash -s -- \
    '${CLIENT_ALIAS}' \
    '${CLIENT_IP}' \
    '${rdma_bdf}' \
    '${NOFDB_REVISION_REMOTE_REPO}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}' \
    '${ROCKSDB_NUM}' \
    '${ROCKSDB_VALUE_SIZE}' \
    '${zero_padding}' \
    '${ROCKSDB_THREADS}' \
    '${BLOBFS_MKFS_CPU_MASK}' \
    '${BLOBFS_MKFS_MEM_MB}' \
	    '${TARGET_CPU_MASK}' \
	    '${config_json_b64}' \
	    '${BLOBFS_PHASE_PAUSE_SECONDS}' \
	    '${BLOBFS_REPLICATED_CLIENT_DIR_NAME}' \
	    '${RUN_KIND}' \
	    '${BLOBFS_CACHE_SIZE_MB}' \
	    '${BLOBFS_LOAD_CACHE_SIZE_MB}' \
	    '${BLOBFS_RUN_CACHE_SIZE_MB}' \
	    '${BLOBFS_LOAD_PROCESS_TIMEOUT_SECONDS}' \
	    '${BLOBFS_LOAD_EXIT_GRACE_SECONDS}' \
	    '${BLOBFS_PAPER_CURRENT_ELIGIBLE}' \
	    '${BLOBFS_ALLOW_POST_EXPORT_TEARDOWN_FAILURE}' \
	    '${NOFDB_REVISION_CLIENT_DATA_BDF}' \
	    '${TARGET_MEM_MB}' \
	    '${TRANSPORT}' \
	    '${PORT}' \
	    '${ROCKSDB_SYNC}' \
	    '${RECOVERY_PREFILL_MODE}' \
	    '${RECOVERY_PREFILL_COMPACT}' \
	    '${ROCKSDB_LOAD_SECONDS}' \
	    '${BLOBFS_M1_LOAD_ONLY}' \
	    '${BLOBFS_FORCE_SPDK_REBUILD}' \
	    '${SPDK_IOVA_MODE}' \
	    '${shared_mode}' \
	    '${shared_local_idx}' \
	    '${SHARED_NOF_SPDK_SHM_ID}'" <<'REMOTE_BLOBFS_REPLICATED'
set -euo pipefail
alias="$1"
client_ip="$2"
rdma_bdf="$3"
remote_repo="$4"
spdk_root="$5"
iter_dir="$6"
record_count="$7"
value_size="$8"
zero_padding="$9"
threads="${10}"
mkfs_cpu_mask="${11}"
mkfs_mem_mb="${12}"
target_cpu_mask="${13}"
config_json_b64="${14}"
phase_pause_seconds="${15}"
client_dir_name="${16}"
run_kind="${17}"
blobfs_cache_size_mb="${18}"
blobfs_load_cache_size_mb="${19}"
blobfs_run_cache_size_mb="${20}"
blobfs_load_process_timeout_seconds="${21}"
blobfs_load_exit_grace_seconds="${22}"
paper_current_eligible="${23}"
allow_post_export_teardown_failure="${24}"
client_data_bdf="${25}"
target_mem_mb="${26}"
transport="${27}"
port="${28}"
rocksdb_sync="${29}"
recovery_prefill_mode="${30}"
recovery_prefill_compact="${31}"
rocksdb_load_seconds="${32}"
blobfs_m1_load_only="${33}"
force_spdk_rebuild="${34}"
spdk_iova_mode="${35}"
use_shared_nof_targets="${36}"
shared_local_idx="${37}"
shared_nof_shm_id="${38}"
rdma_dev="$(basename "$(find "/sys/bus/pci/devices/${rdma_bdf}/infiniband" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1)" 2>/dev/null || true)"
if [[ -z "${rdma_dev}" ]]; then
  echo "ERROR: unable to resolve RDMA device for bdf=${rdma_bdf}" >&2
  exit 102
fi
spdk_shm_env=()
if [[ "${use_shared_nof_targets}" == "1" ]]; then
  spdk_shm_env=(NOFDB_SPDK_SHM_ID="${shared_nof_shm_id}")
fi

prefix_root="${NOFDB_PREFIX_ROOT:-${remote_repo}/build/prefix}"
build_root="${NOFDB_BUILD_ROOT:-${remote_repo}/build/deps}"
rocksdb_src="${NOFDB_NATIVE_ROCKSDB_SOURCE:-${remote_repo}/build/src/rocksdb-7.0.1}"
rocksdb_build="${build_root}/rocksdb-7.0.1"
rocksdb_prefix="${NOFDB_NATIVE_ROCKSDB_PREFIX:-${prefix_root}/rocksdb-7.0.1}"
ycsb_build="${remote_repo}/build/revision/ycsb-blobfs-rocksdb"
smoke_dir="${iter_dir}/raw/client/${client_dir_name}"
build_dir="${iter_dir}/raw/build/blobfs_direct_${run_kind}_replicated_gate"
build_marker="${spdk_root}/build/.nofdb_revision_spdk_commit"
spdk_source_commit="$(git -C "${spdk_root}" rev-parse HEAD)"
monitor_dir="${smoke_dir}/replicated_bdev_monitor"
mkdir -p "${smoke_dir}" "${build_dir}" "${monitor_dir}"

jobs="${NOFDB_BUILD_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)}"

cd "${spdk_root}"
cleanup_kernel_nvmf_state() {
  sudo timeout 15 nvme disconnect-all >/dev/null 2>&1 || true
  if [[ -d /sys/kernel/config/nvmet ]]; then
    sudo find /sys/kernel/config/nvmet/ports -mindepth 2 -maxdepth 2 -path '*/subsystems/*' -type l -delete \
      >/dev/null 2>&1 || true
    local ns
    for ns in /sys/kernel/config/nvmet/subsystems/*/namespaces/*; do
      [[ -d "${ns}" ]] || continue
      echo 0 | sudo tee "${ns}/enable" >/dev/null 2>&1 || true
      sudo rmdir "${ns}" >/dev/null 2>&1 || true
    done
    sudo find /sys/kernel/config/nvmet/ports -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
    sudo find /sys/kernel/config/nvmet/subsystems -mindepth 1 -maxdepth 1 -type d -exec rmdir {} \; \
      >/dev/null 2>&1 || true
  fi
  sudo modprobe -r nvmet_rdma nvmet_tcp nvmet nvme_rdma nvme_tcp >/dev/null 2>&1 || true
}
cleanup_kernel_nvmf_state
if [[ -d "${spdk_root}/dpdk/.git" || -f "${spdk_root}/dpdk/meson.build" ]]; then
  :
else
  git submodule update --init --recursive --depth 1 \
    >"${build_dir}/spdk_submodules.log" 2>&1
fi

if [[ ! -x "${spdk_root}/build/bin/spdk_tgt" ]] || \
   [[ ! -d "${spdk_root}/build/lib/pkgconfig" ]] || \
   [[ ! -x "${spdk_root}/test/blobfs/mkfs/mkfs" ]] || \
   [[ "$(cat "${build_marker}" 2>/dev/null || true)" != "${spdk_source_commit}" ]]; then
  if [[ ! -f "${spdk_root}/mk/config.mk" ]] || \
     ! grep -q '^CONFIG_RDMA?=y' "${spdk_root}/mk/config.mk" 2>/dev/null; then
    ./configure --with-rdma >"${build_dir}/configure_spdk.log" 2>&1 || {
      tail -n 200 "${build_dir}/configure_spdk.log" >&2 || true
      exit 100
    }
  fi
  make build_dir include/spdk/config.h >"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 100
  }
  make -C dpdkbuild -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 100
  }
  make -C isalbuild -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 100
  }
  make -C isalcryptobuild -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 100
  }
  make -C lib all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 100
  }
  make -C module all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 100
  }
  make -C app/spdk_tgt all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 100
  }
  make -C test/blobfs/mkfs all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 101
  }
  printf '%s\n' "${spdk_source_commit}" >"${build_marker}"
fi

if [[ "${force_spdk_rebuild}" == "1" ]]; then
  {
    printf 'force_spdk_rebuild=1\n'
    printf 'reason=%s\n' 'revision_blobfs_sync_monitor_source_update'
    printf 'spdk_root=%s\n' "${spdk_root}"
  } >"${build_dir}/force_spdk_blobfs_rebuild.meta"
  if [[ ! -f "${spdk_root}/mk/config.mk" ]] || \
     ! grep -q '^CONFIG_RDMA?=y' "${spdk_root}/mk/config.mk" 2>/dev/null; then
    ./configure --with-rdma >"${build_dir}/configure_spdk_force_rebuild.log" 2>&1 || {
      tail -n 200 "${build_dir}/configure_spdk_force_rebuild.log" >&2 || true
      exit 100
    }
  fi
  make build_dir include/spdk/config.h \
    >"${build_dir}/make_spdk_blobfs_force_rebuild.log" 2>&1 || {
      tail -n 200 "${build_dir}/make_spdk_blobfs_force_rebuild.log" >&2 || true
      exit 100
    }
  make -C lib all -j "${jobs}" \
    >"${build_dir}/make_spdk_blobfs_force_rebuild.log" 2>&1 || {
      tail -n 200 "${build_dir}/make_spdk_blobfs_force_rebuild.log" >&2 || true
    exit 100
  }
  make -C app/spdk_tgt all -j "${jobs}" \
    >>"${build_dir}/make_spdk_blobfs_force_rebuild.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk_blobfs_force_rebuild.log" >&2 || true
    exit 100
  }
  make -C test/blobfs/mkfs all -j "${jobs}" \
    >>"${build_dir}/make_spdk_blobfs_force_rebuild.log" 2>&1 || {
      tail -n 200 "${build_dir}/make_spdk_blobfs_force_rebuild.log" >&2 || true
      exit 101
    }
  printf '%s\n' "${spdk_source_commit}" >"${build_marker}"
  rm -f "${ycsb_build}/ycsb"
fi

if [[ ! -f "${rocksdb_prefix}/lib/librocksdb.a" ]]; then
  mkdir -p "$(dirname "${rocksdb_src}")" "${build_root}" "${prefix_root}"
  if [[ ! -d "${rocksdb_src}/.git" ]]; then
    git clone --depth 1 --branch v7.0.1 https://github.com/facebook/rocksdb.git "${rocksdb_src}" \
      >"${build_dir}/rocksdb_clone.log" 2>&1
  fi
  cmake -S "${rocksdb_src}" -B "${rocksdb_build}" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="${rocksdb_prefix}" \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DWITH_TESTS=OFF \
    -DWITH_BENCHMARK_TOOLS=OFF \
    -DWITH_TOOLS=OFF \
    -DWITH_GFLAGS=OFF \
    -DWITH_LZ4=ON \
    -DFAIL_ON_WARNINGS=OFF >"${build_dir}/rocksdb_cmake_configure.log" 2>&1
  cmake --build "${rocksdb_build}" --target install -j "${jobs}" \
    >"${build_dir}/rocksdb_cmake_install.log" 2>&1 || {
      tail -n 200 "${build_dir}/rocksdb_cmake_install.log" >&2 || true
      exit 102
    }
fi

cmake -S "${remote_repo}/deps/ycsb-nofdb" -B "${ycsb_build}" \
  -DNOFDB_ROOT="${remote_repo}" \
  -DNOFDB_DEPS_PREFIX="${rocksdb_prefix}" \
  -DCMAKE_PREFIX_PATH="${rocksdb_prefix}" \
  -DNOFDB_SPDK_ROOT="${spdk_root}" \
  -DYCSB_DIRECT_ROCKSDB_BACKEND=ON \
  -DYCSB_BLOBFS_ROCKSDB_BACKEND=ON \
  -DYCSB_BRPC_ROCKSDB_BASELINE=OFF \
  -DYCSB_NOFDB_BACKEND=OFF \
  -DYCSB_USE_GLOG=OFF >"${build_dir}/ycsb_cmake_configure.log" 2>&1 || {
    cat "${build_dir}/ycsb_cmake_configure.log" >&2
    exit 103
  }
cmake --build "${ycsb_build}" --target ycsb -j "${jobs}" \
  >"${build_dir}/ycsb_cmake_build.log" 2>&1 || {
    tail -n 200 "${build_dir}/ycsb_cmake_build.log" >&2 || true
    exit 104
  }

ycsb_bin="${ycsb_build}/ycsb"
test -x "${ycsb_bin}"

grep -E 'HugePages_Total|HugePages_Free|HugePages_Rsvd' /proc/meminfo \
  >"${smoke_dir}/hugepages_before.log"
config_json="${smoke_dir}/replicated_blobfs.json"
printf '%s' "${config_json_b64}" | base64 -d >"${config_json}"
mkfs_shm_args=()
if [[ "${use_shared_nof_targets}" == "1" ]]; then
  mkfs_shm_args=(-i "${shared_nof_shm_id}")
fi

sudo prlimit --memlock=unlimited:unlimited --nofile=1048576:1048576 -- \
  env NOFDB_SPDK_IOVA_MODE="${spdk_iova_mode}" "${spdk_shm_env[@]}" SPDK_RDMA_ALLOWED_DEVICES="${rdma_dev}" \
  LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:${spdk_root}/isa-l/.libs:${spdk_root}/isa-l-crypto/.libs:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
  "${spdk_root}/test/blobfs/mkfs/mkfs" "${config_json}" ReplicatedBdev0 \
  "${mkfs_shm_args[@]}" -m "${mkfs_cpu_mask}" -s "${mkfs_mem_mb}" --iova-mode "${spdk_iova_mode}" \
  >"${smoke_dir}/mkfs.stdout" 2>"${smoke_dir}/mkfs.stderr" || {
    cat "${smoke_dir}/mkfs.stderr" >&2 || true
    exit 105
  }
if grep -Fq "Failed to initialize filesystem" "${smoke_dir}/mkfs.stdout" || \
   grep -Fq "Failed to initialize filesystem" "${smoke_dir}/mkfs.stderr"; then
  cat "${smoke_dir}/mkfs.stdout" >&2 || true
  cat "${smoke_dir}/mkfs.stderr" >&2 || true
  exit 105
fi
if ! grep -Fq "Initializing filesystem on bdev ReplicatedBdev0...done." "${smoke_dir}/mkfs.stdout"; then
  cat "${smoke_dir}/mkfs.stdout" >&2 || true
  cat "${smoke_dir}/mkfs.stderr" >&2 || true
  exit 105
fi

db_path="/tmp/nofdb_revision_blobfs_direct_${run_kind}_${USER}"
rm -rf "${db_path}"
mkdir -p "${db_path}"

ycsb_props="${smoke_dir}/blobfs_ycsb.properties"
write_ycsb_props() {
  local props_path="$1"
  local cache_size_mb="$2"
  local load_only_value="$3"
  local skip_load_value="$4"
  cat >"${props_path}" <<EOF
recordcount=${record_count}
operationcount=${record_count}
workload=com.yahoo.ycsb.workloads.CoreWorkload
readallfields=true
fieldcount=1
fieldlength=${value_size}
zero_padding=${zero_padding}
readproportion=1
updateproportion=0
scanproportion=0
insertproportion=0
requestdistribution=uniform
rocksdb_optimize_level_style_compaction=true
rocksdb_parallelism=8
rocksdb_max_background_jobs=8
rocksdb_write_buffer_size=134217728
rocksdb_max_write_buffer_number=6
rocksdb_min_write_buffer_number_to_merge=2
rocksdb_level0_file_num_compaction_trigger=2
rocksdb_level0_slowdown_writes_trigger=20
rocksdb_level0_stop_writes_trigger=36
rocksdb_target_file_size_base=67108864
rocksdb_target_file_size_multiplier=1
rocksdb_max_bytes_for_level_base=536870912
rocksdb_max_bytes_for_level_multiplier=10
rocksdb_level_compaction_dynamic_level_bytes=false
rocksdb_num_levels=7
rocksdb_compaction_style=level
rocksdb_use_direct_reads=true
rocksdb_use_direct_io_for_flush_and_compaction=true
rocksdb_disable_wal=false
rocksdb_sync=${rocksdb_sync}
rocksdb_use_fsync=false
rocksdb_compression=lz4
rocksdb_bytes_per_sync=0
rocksdb_wal_bytes_per_sync=0
rocksdb_max_open_files=-1
rocksdb_prefill_flush_wal_on_close=${recovery_prefill_mode}
rocksdb_prefill_flush_on_close=${recovery_prefill_mode}
rocksdb_prefill_compact_on_close=${recovery_prefill_compact}
rocksdb_blobfs_spdk_json=${config_json}
rocksdb_blobfs_bdev=ReplicatedBdev0
rocksdb_blobfs_cache_size_mb=${cache_size_mb}
rocksdb_blobfs_monitor_bdev=ReplicatedBdev0
rocksdb_blobfs_env_latency_monitor=true
rocksdb_blobfs_load_monitor_output=${monitor_dir}/replicated_bdev_monitor_load.json
rocksdb_blobfs_run_monitor_output=${monitor_dir}/replicated_bdev_monitor_run.json
rocksdb_blobfs_reset_monitor_after_load=true
load_seconds=${rocksdb_load_seconds}
load_only=${load_only_value}
skip_load=${skip_load_value}
phase_pause_seconds=${phase_pause_seconds}
EOF
}

run_ycsb_with_props() {
  local props_path="$1"
  local export_path="$2"
  local stdout_path="$3"
  local stderr_path="$4"
  sudo prlimit --memlock=unlimited:unlimited --nofile=1048576:1048576 -- \
    env NOFDB_SPDK_IOVA_MODE="${spdk_iova_mode}" NOFDB_SPDK_CORE_MASK="${mkfs_cpu_mask}" "${spdk_shm_env[@]}" SPDK_RDMA_ALLOWED_DEVICES="${rdma_dev}" \
    LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:${spdk_root}/isa-l/.libs:${spdk_root}/isa-l-crypto/.libs:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
    "${ycsb_bin}" -db rocksdb_blobfs -db_path "${db_path}" -threads "${threads}" \
    -P "${props_path}" -exportfile "${export_path}" \
    -histogram_export_file "${export_path%.txt}_histogram.csv" \
    >"${stdout_path}" 2>"${stderr_path}" || {
      tail -n 200 "${stdout_path}" >&2 || true
      tail -n 200 "${stderr_path}" >&2 || true
      exit 106
    }
}

cleanup_client_spdk_default_runtime_if_idle() {
  if pgrep -f "${ycsb_bin}.*-db rocksdb_blobfs" >/dev/null 2>&1; then
    echo "WARN: not cleaning client SPDK runtime files because a YCSB BlobFS process is still running" >&2
    return 0
  fi

  sudo rm -f /var/tmp/spdk_cpu_lock_000 \
    /var/tmp/spdk.sock \
    /var/tmp/spdk.sock.lock \
    /dev/shm/rocksdb_trace.pid* \
    >/dev/null 2>&1 || true
}

completed_formal_phase() {
  local monitor_path="$1"
  local export_path="$2"
  local export_marker="$3"
  [[ -s "${monitor_path}" ]] && [[ -s "${export_path}" ]] && grep -q "${export_marker}" "${export_path}"
}

completed_recovery_prefill_phase() {
  local export_path="$1"
  local stdout_path="$2"
  [[ -s "${export_path}" ]] && \
    grep -q '# Loading records:' "${export_path}" && \
    grep -q 'BlobFS RocksDB prefill FlushWAL: OK' "${stdout_path}" && \
    grep -q 'BlobFS RocksDB prefill Flush: OK' "${stdout_path}"
}

formal_phase_accepted_post_export_teardown() {
  local phase="$1"
  grep -q "accepted_after_completed_${phase}=yes" "${smoke_dir}/formal_${phase}_process_control.log" 2>/dev/null
}

recover_client_rdma_after_post_export_teardown() {
  local phase="$1"
  local mode="${2:-accepted_only}"
  local recover_dir
  local rdma_dev
  local attempts
  local attempt

  if [[ "${mode}" != "force" ]] && ! formal_phase_accepted_post_export_teardown "${phase}"; then
    return 0
  fi

  recover_dir="${smoke_dir}/client_rdma_recover_after_${phase}"
  mkdir -p "${recover_dir}"
  sudo devlink health recover "pci/${rdma_bdf}" reporter fw_fatal \
    >"${recover_dir}/devlink_recover.log" 2>&1 || true
  sudo devlink health show "pci/${rdma_bdf}" >"${recover_dir}/devlink_health.log" 2>&1 || true

  attempts="${NOFDB_REVISION_BLOBFS_RDMA_RECOVER_ATTEMPTS:-45}"
  rdma_dev=""
  for attempt in $(seq 1 "${attempts}"); do
    rdma link show >"${recover_dir}/rdma_link.log" 2>&1 || true
    rdma_dev="$(basename "$(find "/sys/bus/pci/devices/${rdma_bdf}/infiniband" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | head -n 1)" 2>/dev/null || true)"
    if [[ -n "${rdma_dev}" ]]; then
      if command -v ibv_devinfo >/dev/null 2>&1; then
        ibv_devinfo -d "${rdma_dev}" >"${recover_dir}/ibv_devinfo.log" 2>&1 || true
        if grep -q 'PORT_ACTIVE' "${recover_dir}/ibv_devinfo.log"; then
          break
        fi
      else
        {
          printf 'ibv_devinfo command missing\n'
          for state_path in /sys/class/infiniband/"${rdma_dev}"/ports/*/state; do
            [[ -e "${state_path}" ]] || continue
            printf '%s: ' "${state_path}"
            cat "${state_path}" || true
          done
          for phys_path in /sys/class/infiniband/"${rdma_dev}"/ports/*/phys_state; do
            [[ -e "${phys_path}" ]] || continue
            printf '%s: ' "${phys_path}"
            cat "${phys_path}" || true
          done
        } >"${recover_dir}/ibv_devinfo.log"
        if grep -Eq 'ACTIVE|LinkUp' "${recover_dir}/ibv_devinfo.log"; then
          break
        fi
      fi
    fi
    sleep 2
  done
  if [[ -z "${rdma_dev}" ]]; then
    cat "${recover_dir}/rdma_link.log" >&2 || true
    echo "ERROR: client RDMA device missing after post-export ${phase} teardown recover bdf=${rdma_bdf}" >&2
    exit 106
  fi
  if ! grep -Eq 'PORT_ACTIVE|ACTIVE|LinkUp' "${recover_dir}/ibv_devinfo.log" 2>/dev/null; then
    cat "${recover_dir}/ibv_devinfo.log" >&2 || true
    echo "ERROR: client RDMA port not active after post-export ${phase} teardown recover dev=${rdma_dev}" >&2
    exit 106
  fi
  {
    printf 'phase=%s\n' "${phase}"
    printf 'mode=%s\n' "${mode}"
    printf 'rdma_bdf=%s\n' "${rdma_bdf}"
    printf 'rdma_dev=%s\n' "${rdma_dev}"
    printf 'status=%s\n' 'PORT_ACTIVE'
  } >"${recover_dir}/recover.meta"
  echo "CLIENT_RDMA_RECOVER_PASS phase=${phase} mode=${mode} rdma_dev=${rdma_dev} rdma_bdf=${rdma_bdf}"
}

restart_local_nvmf_target_after_post_export_teardown() {
  local phase="$1"
  local mode="${2:-accepted_only}"
  local restart_dir
  local sock
  local nqn
  local nvme_ctlr
  local pid
  local rpc_ready

  if [[ "${use_shared_nof_targets}" == "1" ]]; then
    echo "LOCAL_TARGET_RESTART_SKIPPED shared_nof_targets=1 phase=${phase}"
    return 0
  fi

  if [[ "${mode}" != "force" ]] && ! formal_phase_accepted_post_export_teardown "${phase}"; then
    return 0
  fi

  restart_dir="${iter_dir}/raw/targets/${alias}_nvmf_restart_after_${phase}"
  sock="/var/tmp/nofdb_revision_${alias}_blobfs.sock"
  nqn="nqn.2026-06.io.nofdb.revision.blobfs:${alias}"
  mkdir -p "${restart_dir}"

  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT \
    >"${restart_dir}/stop_rpc.log" 2>&1 || true
  sudo pkill -f "${spdk_root}/build/bin/spdk_tgt.*${sock}" >/dev/null 2>&1 || true
  sudo pkill -f "${spdk_root}/build/examples/nvmf.*${sock}" >/dev/null 2>&1 || true
  sleep 2

  sudo prlimit --memlock=unlimited:unlimited --nofile=1048576:1048576 -- \
    env NOFDB_SPDK_IOVA_MODE="${spdk_iova_mode}" "${spdk_shm_env[@]}" SPDK_RDMA_ALLOWED_DEVICES="${rdma_dev}" \
    LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:${spdk_root}/isa-l/.libs:${spdk_root}/isa-l-crypto/.libs:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
    "${spdk_root}/build/bin/spdk_tgt" -m "${target_cpu_mask}" -s "${target_mem_mb}" -r "${sock}" \
    --iova-mode "${spdk_iova_mode}" \
    < /dev/null >"${restart_dir}/nvmf_tgt.log" 2>&1 &
  pid=$!
  echo "${pid}" >"${restart_dir}/nvmf_tgt.pid"

  rpc_ready="0"
  for _ in $(seq 1 30); do
    if sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" framework_get_subsystems \
        >"${restart_dir}/rpc_ready.log" 2>&1; then
      rpc_ready="1"
      break
    fi
    sleep 1
  done
  if [[ "${rpc_ready}" != "1" ]]; then
    cat "${restart_dir}/nvmf_tgt.log" >&2 || true
    cat "${restart_dir}/rpc_ready.log" >&2 || true
    exit 106
  fi

  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_transport -t "${transport}" \
    -u 8192 -n 1024 >"${restart_dir}/create_transport.log" 2>&1
  nvme_ctlr="$(sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_nvme_attach_controller \
    -b "BlobfsTarget1" -t PCIe -a "${client_data_bdf}" 2>&1 | tee "${restart_dir}/attach_controller.log" | tail -n 1)"
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_subsystem "${nqn}" \
    -a -s "BLOBFS10000000001" -d "NoFDB Revision BlobFS ${alias} restart" \
    >"${restart_dir}/create_subsystem.log" 2>&1
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_subsystem_add_ns "${nqn}" "${nvme_ctlr}" \
    >"${restart_dir}/add_ns.log" 2>&1
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_subsystem_add_listener "${nqn}" \
    -t "${transport}" -a "${client_ip}" -s "${port}" >"${restart_dir}/add_listener.log" 2>&1
  sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_get_subsystems \
    >"${restart_dir}/subsystems.json" 2>&1
  {
    printf 'phase=%s\n' "${phase}"
    printf 'mode=%s\n' "${mode}"
    printf 'client_data_bdf=%s\n' "${client_data_bdf}"
    printf 'target_app=%s\n' "${spdk_root}/build/bin/spdk_tgt"
    printf 'transport=%s\n' "${transport}"
    printf 'port=%s\n' "${port}"
    printf 'nqn=%s\n' "${nqn}"
    printf 'nvme_ctlr=%s\n' "${nvme_ctlr}"
    printf 'pid=%s\n' "${pid}"
    printf 'target_cpu_mask=%s\n' "${target_cpu_mask}"
    printf 'target_mem_mb=%s\n' "${target_mem_mb}"
    printf 'spdk_iova_mode=%s\n' "${spdk_iova_mode}"
    printf 'spdk_rdma_allowed_devices=%s\n' "${rdma_dev}"
    printf 'spdk_rdma_bdf_reference=%s\n' "${rdma_bdf}"
  } >"${restart_dir}/target_restart.meta"
  echo "LOCAL_TARGET_RESTART_PASS phase=${phase} mode=${mode} alias=${alias} data_bdf=${client_data_bdf}"
}

run_formal_ycsb_until_complete() {
  local phase="$1"
  local props_path="$2"
  local export_path="$3"
  local stdout_path="$4"
  local stderr_path="$5"
  local monitor_path="$6"
  local export_marker="$7"
  local proc_pid
  local deadline
  local rc
  local completed
  local grace_deadline
  local exited
  local control_path

  control_path="${smoke_dir}/formal_${phase}_process_control.log"
  setsid sudo prlimit --memlock=unlimited:unlimited --nofile=1048576:1048576 -- \
    env NOFDB_SPDK_IOVA_MODE="${spdk_iova_mode}" NOFDB_SPDK_CORE_MASK="${mkfs_cpu_mask}" "${spdk_shm_env[@]}" SPDK_RDMA_ALLOWED_DEVICES="${rdma_dev}" \
    LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:${spdk_root}/isa-l/.libs:${spdk_root}/isa-l-crypto/.libs:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
    "${ycsb_bin}" -db rocksdb_blobfs -db_path "${db_path}" -threads "${threads}" \
    -P "${props_path}" -exportfile "${export_path}" \
    -histogram_export_file "${export_path%.txt}_histogram.csv" \
    >"${stdout_path}" 2>"${stderr_path}" &
  proc_pid="$!"
  deadline=$((SECONDS + blobfs_load_process_timeout_seconds))
  completed="0"

  while (( SECONDS < deadline )); do
    if completed_formal_phase "${monitor_path}" "${export_path}" "${export_marker}"; then
      completed="1"
      break
    fi
    if ! jobs -pr | grep -qx "${proc_pid}"; then
      set +e
      wait "${proc_pid}"
      rc="$?"
      set -e
      if [[ "${rc}" == "0" ]] && completed_formal_phase "${monitor_path}" "${export_path}" "${export_marker}"; then
        return 0
      fi
      if [[ "${allow_post_export_teardown_failure}" == "true" ]] && \
         completed_formal_phase "${monitor_path}" "${export_path}" "${export_marker}"; then
        {
          printf '%s_pid=%s\n' "${phase}" "${proc_pid}"
          printf 'completion_detection=%s\n' "${phase}_monitor_and_export"
          printf 'natural_exit=%s\n' 'no'
          printf 'exit_rc=%s\n' "${rc}"
          printf 'accepted_after_completed_%s=%s\n' "${phase}" 'yes'
          printf 'reason=%s\n' "post_export_teardown_failure"
        } >"${control_path}"
        cleanup_client_spdk_default_runtime_if_idle
        return 0
      fi
      tail -n 200 "${stdout_path}" >&2 || true
      tail -n 200 "${stderr_path}" >&2 || true
      exit 106
    fi
    sleep 2
  done

  if [[ "${completed}" != "1" ]]; then
    echo "ERROR: BlobFS formal ${phase} did not complete before timeout=${blobfs_load_process_timeout_seconds}s" >&2
    tail -n 200 "${stdout_path}" >&2 || true
    tail -n 200 "${stderr_path}" >&2 || true
    sudo kill -TERM -- "-${proc_pid}" 2>/dev/null || true
    sleep 2
    sudo kill -KILL -- "-${proc_pid}" 2>/dev/null || true
    wait "${proc_pid}" 2>/dev/null || true
    exit 106
  fi

  {
    printf '%s_pid=%s\n' "${phase}" "${proc_pid}"
    printf 'completion_detection=%s\n' "${phase}_monitor_and_export"
    if [[ "${use_shared_nof_targets}" == "1" ]]; then
      printf 'action=%s\n' "kill_after_completed_${phase}"
      printf 'reason=%s\n' "avoid_spdk_rdma_teardown_after_marker"
    else
      printf 'action=%s\n' "wait_for_natural_exit_after_completed_${phase}"
    fi
    printf 'timeout_seconds=%s\n' "${blobfs_load_process_timeout_seconds}"
    printf 'exit_grace_seconds=%s\n' "${blobfs_load_exit_grace_seconds}"
  } >"${control_path}"

  if [[ "${use_shared_nof_targets}" == "1" ]]; then
    sudo kill -KILL -- "-${proc_pid}" 2>/dev/null || true
    wait "${proc_pid}" 2>/dev/null || true
    cleanup_client_spdk_default_runtime_if_idle
    {
      printf 'natural_exit=%s\n' 'no'
      printf 'accepted_after_completed_%s=%s\n' "${phase}" 'yes'
      printf 'reason=%s\n' "shared_nof_kill_after_completed"
    } >>"${control_path}"
    return 0
  fi

  grace_deadline=$((SECONDS + blobfs_load_exit_grace_seconds))
  exited="0"
  while (( SECONDS < grace_deadline )); do
    if ! jobs -pr | grep -qx "${proc_pid}"; then
      exited="1"
      break
    fi
    sleep 1
  done

  if [[ "${exited}" == "1" ]]; then
    set +e
    wait "${proc_pid}"
    rc="$?"
    set -e
    if [[ "${rc}" != "0" ]] && [[ "${allow_post_export_teardown_failure}" != "true" ]]; then
      tail -n 200 "${stdout_path}" >&2 || true
      tail -n 200 "${stderr_path}" >&2 || true
      exit 106
    fi
    if [[ "${rc}" != "0" ]]; then
      {
        printf 'natural_exit=%s\n' 'no'
        printf 'exit_rc=%s\n' "${rc}"
        printf 'accepted_after_completed_%s=%s\n' "${phase}" 'yes'
        printf 'reason=%s\n' "post_export_teardown_failure"
      } >>"${control_path}"
    fi
    cleanup_client_spdk_default_runtime_if_idle
    return 0
  fi

  {
    printf 'natural_exit=%s\n' 'no'
    printf 'fallback_action=%s\n' "terminate_${phase}_process_after_exit_grace"
  } >>"${control_path}"

  sudo kill -TERM -- "-${proc_pid}" 2>/dev/null || true
  sleep 5
  if jobs -pr | grep -qx "${proc_pid}"; then
    sudo kill -KILL -- "-${proc_pid}" 2>/dev/null || true
  fi
  wait "${proc_pid}" 2>/dev/null || true
  cleanup_client_spdk_default_runtime_if_idle
  if [[ "${allow_post_export_teardown_failure}" == "true" ]] && \
     completed_formal_phase "${monitor_path}" "${export_path}" "${export_marker}"; then
    {
      printf 'accepted_after_completed_%s=%s\n' "${phase}" 'yes'
      printf 'reason=%s\n' "post_export_teardown_timeout"
    } >>"${control_path}"
    return 0
  fi
  echo "ERROR: BlobFS formal ${phase} did not exit naturally before exit_grace=${blobfs_load_exit_grace_seconds}s" >&2
  exit 106
}

run_recovery_prefill_ycsb_until_complete() {
  local props_path="$1"
  local export_path="$2"
  local stdout_path="$3"
  local stderr_path="$4"
  local proc_pid
  local deadline
  local rc
  local completed
  local grace_deadline
  local exited
  local control_path

  control_path="${smoke_dir}/recovery_prefill_process_control.log"
  setsid sudo prlimit --memlock=unlimited:unlimited --nofile=1048576:1048576 -- \
    env NOFDB_SPDK_IOVA_MODE="${spdk_iova_mode}" NOFDB_SPDK_CORE_MASK="${mkfs_cpu_mask}" "${spdk_shm_env[@]}" SPDK_RDMA_ALLOWED_DEVICES="${rdma_dev}" \
    LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:${spdk_root}/isa-l/.libs:${spdk_root}/isa-l-crypto/.libs:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
    "${ycsb_bin}" -db rocksdb_blobfs -db_path "${db_path}" -threads "${threads}" \
    -P "${props_path}" -exportfile "${export_path}" \
    >"${stdout_path}" 2>"${stderr_path}" &
  proc_pid="$!"
  deadline=$((SECONDS + blobfs_load_process_timeout_seconds))
  completed="0"

  while (( SECONDS < deadline )); do
    if completed_recovery_prefill_phase "${export_path}" "${stdout_path}"; then
      completed="1"
      break
    fi
    if ! jobs -pr | grep -qx "${proc_pid}"; then
      set +e
      wait "${proc_pid}"
      rc="$?"
      set -e
      if [[ "${rc}" == "0" ]] && completed_recovery_prefill_phase "${export_path}" "${stdout_path}"; then
        cleanup_client_spdk_default_runtime_if_idle
        return 0
      fi
      if [[ "${allow_post_export_teardown_failure}" == "true" ]] && \
         completed_recovery_prefill_phase "${export_path}" "${stdout_path}"; then
        {
          printf 'recovery_prefill_pid=%s\n' "${proc_pid}"
          printf 'completion_detection=%s\n' 'recovery_prefill_export_flushwal_flush'
          printf 'natural_exit=%s\n' 'no'
          printf 'exit_rc=%s\n' "${rc}"
          printf 'accepted_after_completed_recovery_prefill=%s\n' 'yes'
          printf 'reason=%s\n' "post_export_teardown_failure"
        } >"${control_path}"
        cleanup_client_spdk_default_runtime_if_idle
        return 0
      fi
      tail -n 200 "${stdout_path}" >&2 || true
      tail -n 200 "${stderr_path}" >&2 || true
      exit 106
    fi
    sleep 2
  done

  if [[ "${completed}" != "1" ]]; then
    echo "ERROR: BlobFS recovery prefill did not complete before timeout=${blobfs_load_process_timeout_seconds}s" >&2
    tail -n 200 "${stdout_path}" >&2 || true
    tail -n 200 "${stderr_path}" >&2 || true
    sudo kill -TERM -- "-${proc_pid}" 2>/dev/null || true
    sleep 2
    sudo kill -KILL -- "-${proc_pid}" 2>/dev/null || true
    wait "${proc_pid}" 2>/dev/null || true
    exit 106
  fi

  {
    printf 'recovery_prefill_pid=%s\n' "${proc_pid}"
    printf 'completion_detection=%s\n' 'recovery_prefill_export_flushwal_flush'
    printf 'action=%s\n' 'wait_for_natural_exit_after_completed_recovery_prefill'
    printf 'timeout_seconds=%s\n' "${blobfs_load_process_timeout_seconds}"
    printf 'exit_grace_seconds=%s\n' "${blobfs_load_exit_grace_seconds}"
  } >"${control_path}"

  grace_deadline=$((SECONDS + blobfs_load_exit_grace_seconds))
  exited="0"
  while (( SECONDS < grace_deadline )); do
    if ! jobs -pr | grep -qx "${proc_pid}"; then
      exited="1"
      break
    fi
    sleep 1
  done

  if [[ "${exited}" == "1" ]]; then
    set +e
    wait "${proc_pid}"
    rc="$?"
    set -e
    if [[ "${rc}" != "0" ]] && [[ "${allow_post_export_teardown_failure}" != "true" ]]; then
      tail -n 200 "${stdout_path}" >&2 || true
      tail -n 200 "${stderr_path}" >&2 || true
      exit 106
    fi
    if [[ "${rc}" != "0" ]]; then
      {
        printf 'natural_exit=%s\n' 'no'
        printf 'exit_rc=%s\n' "${rc}"
        printf 'accepted_after_completed_recovery_prefill=%s\n' 'yes'
        printf 'reason=%s\n' "post_export_teardown_failure"
      } >>"${control_path}"
    fi
    cleanup_client_spdk_default_runtime_if_idle
    return 0
  fi

  {
    printf 'natural_exit=%s\n' 'no'
    printf 'fallback_action=%s\n' 'terminate_recovery_prefill_process_after_exit_grace'
  } >>"${control_path}"

  sudo kill -TERM -- "-${proc_pid}" 2>/dev/null || true
  sleep 5
  if jobs -pr | grep -qx "${proc_pid}"; then
    sudo kill -KILL -- "-${proc_pid}" 2>/dev/null || true
  fi
  wait "${proc_pid}" 2>/dev/null || true
  cleanup_client_spdk_default_runtime_if_idle
  if [[ "${allow_post_export_teardown_failure}" == "true" ]] && \
     completed_recovery_prefill_phase "${export_path}" "${stdout_path}"; then
    {
      printf 'accepted_after_completed_recovery_prefill=%s\n' 'yes'
      printf 'reason=%s\n' "post_export_teardown_timeout"
    } >>"${control_path}"
    return 0
  fi
  echo "ERROR: BlobFS recovery prefill did not exit naturally before exit_grace=${blobfs_load_exit_grace_seconds}s" >&2
  exit 106
}

if [[ "${recovery_prefill_mode}" == "true" ]]; then
  write_ycsb_props "${ycsb_props}" "${blobfs_cache_size_mb}" "true" "false"
  run_recovery_prefill_ycsb_until_complete \
    "${ycsb_props}" \
    "${smoke_dir}/blobfs_ycsb_export.txt" \
    "${smoke_dir}/ycsb.stdout" \
    "${smoke_dir}/ycsb.stderr"
elif [[ "${run_kind}" == "formal" ]]; then
  load_props="${smoke_dir}/blobfs_ycsb_load.properties"
  run_props="${smoke_dir}/blobfs_ycsb_run.properties"
  write_ycsb_props "${load_props}" "${blobfs_load_cache_size_mb}" "true" "false"
  write_ycsb_props "${run_props}" "${blobfs_run_cache_size_mb}" "false" "true"
  cp "${run_props}" "${ycsb_props}"

  run_formal_ycsb_until_complete \
    "load" \
    "${load_props}" \
    "${smoke_dir}/blobfs_ycsb_load_export.txt" \
    "${smoke_dir}/ycsb_load.stdout" \
    "${smoke_dir}/ycsb_load.stderr" \
    "${monitor_dir}/replicated_bdev_monitor_load.json" \
    '# Loading records:'
  test -s "${monitor_dir}/replicated_bdev_monitor_load.json"
  if [[ "${blobfs_m1_load_only}" == "true" || "${blobfs_m1_load_only}" == "1" ]]; then
    cp "${smoke_dir}/blobfs_ycsb_load_export.txt" \
      "${smoke_dir}/blobfs_ycsb_export.txt"
    cp "${smoke_dir}/ycsb_load.stdout" "${smoke_dir}/ycsb.stdout"
    cp "${smoke_dir}/ycsb_load.stderr" "${smoke_dir}/ycsb.stderr"
  else
    recover_client_rdma_after_post_export_teardown "load" "force"
    restart_local_nvmf_target_after_post_export_teardown "load" "force"

    echo "Waiting ${phase_pause_seconds}s between BlobFS load and run processes......" \
      | tee "${smoke_dir}/between_load_run_pause.log"
    sleep "${phase_pause_seconds}"

    run_formal_ycsb_until_complete \
      "run" \
      "${run_props}" \
      "${smoke_dir}/blobfs_ycsb_run_export.txt" \
      "${smoke_dir}/ycsb_run.stdout" \
      "${smoke_dir}/ycsb_run.stderr" \
      "${monitor_dir}/replicated_bdev_monitor_run.json" \
      '# Run operations:'

    cat "${smoke_dir}/blobfs_ycsb_load_export.txt" \
        "${smoke_dir}/blobfs_ycsb_run_export.txt" \
        >"${smoke_dir}/blobfs_ycsb_export.txt"
    cat "${smoke_dir}/ycsb_load.stdout" "${smoke_dir}/ycsb_run.stdout" \
        >"${smoke_dir}/ycsb.stdout"
    cat "${smoke_dir}/ycsb_load.stderr" "${smoke_dir}/ycsb_run.stderr" \
        >"${smoke_dir}/ycsb.stderr"
  fi
else
  write_ycsb_props "${ycsb_props}" "${blobfs_cache_size_mb}" "false" "false"
  run_ycsb_with_props \
    "${ycsb_props}" \
    "${smoke_dir}/blobfs_ycsb_export.txt" \
    "${smoke_dir}/ycsb.stdout" \
    "${smoke_dir}/ycsb.stderr"
fi

grep -q '# Loading records:' "${smoke_dir}/blobfs_ycsb_export.txt"
if [[ "${recovery_prefill_mode}" == "true" ]]; then
  grep -q 'BlobFS RocksDB prefill FlushWAL: OK' "${smoke_dir}/ycsb.stdout"
  grep -q 'BlobFS RocksDB prefill Flush: OK' "${smoke_dir}/ycsb.stdout"
elif [[ "${blobfs_m1_load_only}" != "true" && "${blobfs_m1_load_only}" != "1" ]]; then
  grep -q '# Run operations:' "${smoke_dir}/blobfs_ycsb_export.txt"
fi
grep -q "phase_pause_seconds: ${phase_pause_seconds}" "${smoke_dir}/ycsb.stdout"
grep -q "BlobFS RocksDB sync: ${rocksdb_sync}" "${smoke_dir}/ycsb.stdout"
grep -q 'BlobFS RocksDB use_fsync: false' "${smoke_dir}/ycsb.stdout"
grep -q 'BlobFS Env latency monitor: true' "${smoke_dir}/ycsb.stdout"
if [[ "${run_kind}" == "formal" && "${blobfs_m1_load_only}" != "true" && "${blobfs_m1_load_only}" != "1" ]]; then
  grep -q 'skip_load: true' "${smoke_dir}/ycsb_run.stdout"
fi
test -s "${monitor_dir}/replicated_bdev_monitor_load.json"
test -s "${smoke_dir}/blobfs_ycsb_load_export_histogram.csv"
if [[ "${blobfs_m1_load_only}" != "true" && "${blobfs_m1_load_only}" != "1" ]]; then
  test -s "${monitor_dir}/replicated_bdev_monitor_run.json"
fi

python3 - "${monitor_dir}/replicated_bdev_monitor_load.json" "${monitor_dir}/monitor_validation.tsv" <<'PY'
import json
import sys

monitor_path = sys.argv[1]
summary_path = sys.argv[2]
with open(monitor_path, "r", encoding="utf-8") as handle:
    monitor = json.load(handle)
ops = {entry.get("op"): entry for entry in monitor.get("operations", [])}
replicas = [entry for entry in monitor.get("replica_operations", []) if entry.get("op") == "write"]
write = ops.get("write", {})
status = []
def record(name, passed, detail):
    status.append((name, "PASS" if passed else "FAIL", detail))
record("attribution_enabled", bool(monitor.get("attribution_enabled")), str(monitor.get("attribution_enabled")))
record("replica_count", monitor.get("replica_count") == 3, str(monitor.get("replica_count")))
record("write_parent_ops", int(write.get("parent_ops", 0) or 0) > 0, str(write.get("parent_ops")))
user_bytes = int(write.get("user_bytes", 0) or 0)
replicated_bytes = int(write.get("replicated_bytes", 0) or 0)
record("write_user_bytes", user_bytes > 0, str(user_bytes))
record("write_replication_factor", user_bytes > 0 and replicated_bytes == user_bytes * 3, f"{replicated_bytes}/{user_bytes}")
record("replica_write_entries", len(replicas) == 3, str(len(replicas)))
for idx, replica in enumerate(replicas):
    record(f"replica_{idx}_write_bytes", int(replica.get("child_bytes", 0) or 0) > 0, str(replica.get("child_bytes")))
with open(summary_path, "w", encoding="utf-8") as handle:
    handle.write("check\tstatus\tdetail\n")
    for name, state, detail in status:
        handle.write(f"{name}\t{state}\t{detail}\n")
if any(state != "PASS" for _, state, _ in status):
    raise SystemExit("monitor validation failed")
PY

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'run_kind=%s\n' "${run_kind}"
  printf 'smoke_type=%s\n' 'blobfs_direct_env_replicated_bdev'
  printf 'client_ip=%s\n' "${client_ip}"
  printf 'target_cpu_mask=%s\n' "${target_cpu_mask}"
  printf 'mkfs_cpu_mask=%s\n' "${mkfs_cpu_mask}"
  printf 'mkfs_mem_mb=%s\n' "${mkfs_mem_mb}"
  printf 'spdk_rdma_allowed_devices=%s\n' "${rdma_dev}"
  printf 'spdk_rdma_bdf_reference=%s\n' "${rdma_bdf}"
  printf 'ycsb_bin=%s\n' "${ycsb_bin}"
  printf 'spdk_root=%s\n' "${spdk_root}"
  printf 'spdk_commit=%s\n' "$(git -C "${spdk_root}" rev-parse HEAD)"
  printf 'rocksdb_prefix=%s\n' "${rocksdb_prefix}"
  printf 'rocksdb_sync=%s\n' "${rocksdb_sync}"
  printf 'rocksdb_use_fsync=%s\n' 'false'
  printf 'recovery_prefill_mode=%s\n' "${recovery_prefill_mode}"
  printf 'recovery_prefill_method=%s\n' 'ycsb_load_only_sync_false_flushwal_flush_on_close'
  printf 'recovery_prefill_compact=%s\n' "${recovery_prefill_compact}"
  printf 'phase_pause_seconds=%s\n' "${phase_pause_seconds}"
  printf 'blobfs_cache_size_mb=%s\n' "${blobfs_cache_size_mb}"
  printf 'blobfs_load_cache_size_mb=%s\n' "${blobfs_load_cache_size_mb}"
  printf 'blobfs_run_cache_size_mb=%s\n' "${blobfs_run_cache_size_mb}"
  printf 'blobfs_load_process_timeout_seconds=%s\n' "${blobfs_load_process_timeout_seconds}"
  printf 'blobfs_load_exit_grace_seconds=%s\n' "${blobfs_load_exit_grace_seconds}"
  printf 'blobfs_allow_post_export_teardown_failure=%s\n' "${allow_post_export_teardown_failure}"
  printf 'blobfs_formal_split_load_run=%s\n' "$(if [[ "${run_kind}" == "formal" ]]; then echo true; else echo false; fi)"
  printf 'blobfs_m1_load_only=%s\n' "${blobfs_m1_load_only}"
  printf 'rocksdb_load_seconds=%s\n' "${rocksdb_load_seconds}"
  printf 'recordcount=%s\n' "${record_count}"
  printf 'operationcount=%s\n' "${record_count}"
  printf 'fieldlength=%s\n' "${value_size}"
  printf 'zero_padding=%s\n' "${zero_padding}"
  printf 'db_path=%s\n' "${db_path}"
  printf 'blobfs_bdev=%s\n' 'ReplicatedBdev0'
  printf 'blobfs_env_latency_monitor=%s\n' 'true'
  printf 'paper_current_eligible=%s\n' "${paper_current_eligible}"
  printf 'monitor_load=%s\n' "${monitor_dir}/replicated_bdev_monitor_load.json"
  printf 'monitor_run=%s\n' "${monitor_dir}/replicated_bdev_monitor_run.json"
} >"${smoke_dir}/smoke_or_formal.meta"
cp "${smoke_dir}/smoke_or_formal.meta" "${smoke_dir}/${run_kind}.meta"
if [[ "${run_kind}" == "smoke" ]]; then
  cp "${smoke_dir}/smoke_or_formal.meta" "${smoke_dir}/smoke.meta"
fi

if [[ "${run_kind}" == "formal" ]]; then
  echo "BLOBFS_DIRECT_REPLICATED_FORMAL_PASS iteration=$(basename "${iter_dir}")"
else
  echo "BLOBFS_DIRECT_REPLICATED_SMOKE_PASS iteration=$(basename "${iter_dir}")"
fi
REMOTE_BLOBFS_REPLICATED
}

remote_run_aio_smoke() {
  local remote
  local zero_padding
  remote="$(remote_for_host "${CLIENT_HOST}")"
  zero_padding="$((ROCKSDB_KEY_SIZE > 4 ? ROCKSDB_KEY_SIZE - 4 : 0))"
  remote_ssh "${remote}" "bash -s -- \
    '${CLIENT_ALIAS}' \
    '${NOFDB_REVISION_REMOTE_REPO}' \
    '${REMOTE_ITER_DIR}' \
    '${ROCKSDB_NUM}' \
    '${ROCKSDB_VALUE_SIZE}' \
    '${zero_padding}' \
	    '${ROCKSDB_THREADS}' \
	    '${SPDK_HUGEPAGES}' \
	    '${BLOBFS_AIO_SIZE_MIB}' \
	    '${BLOBFS_AIO_BLOCK_SIZE}' \
	    '${BLOBFS_PHASE_PAUSE_SECONDS}' \
	    '${BLOBFS_AIO_CLIENT_DIR_NAME}' \
	    '${BLOBFS_CACHE_SIZE_MB}'" <<'REMOTE_BLOBFS_SMOKE'
set -euo pipefail
alias="$1"
remote_repo="$2"
iter_dir="$3"
record_count="$4"
value_size="$5"
zero_padding="$6"
threads="$7"
spdk_hugepages="$8"
aio_size_mib="$9"
aio_block_size="${10}"
phase_pause_seconds="${11}"
client_dir_name="${12}"
blobfs_cache_size_mb="${13}"

spdk_root="${remote_repo}/deps/spdk-nofdb"
prefix_root="${NOFDB_PREFIX_ROOT:-${remote_repo}/build/prefix}"
build_root="${NOFDB_BUILD_ROOT:-${remote_repo}/build/deps}"
rocksdb_src="${NOFDB_NATIVE_ROCKSDB_SOURCE:-${remote_repo}/build/src/rocksdb-7.0.1}"
rocksdb_build="${build_root}/rocksdb-7.0.1"
rocksdb_prefix="${NOFDB_NATIVE_ROCKSDB_PREFIX:-${prefix_root}/rocksdb-7.0.1}"
ycsb_build="${remote_repo}/build/revision/ycsb-blobfs-rocksdb"
smoke_dir="${iter_dir}/raw/client/${client_dir_name}"
build_dir="${iter_dir}/raw/build/blobfs_direct_aio_gate"
mkdir -p "${smoke_dir}" "${build_dir}"

aio_file=""
cleanup_smoke_tmp() {
  if [[ -n "${aio_file}" ]]; then
    rm -f "${aio_file}"
  fi
}
trap cleanup_smoke_tmp EXIT

jobs="${NOFDB_BUILD_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 8)}"

if [[ ! -d "${spdk_root}" ]]; then
  echo "missing SPDK root: ${spdk_root}" >&2
  exit 10
fi

cd "${spdk_root}"
if [[ -d "${spdk_root}/dpdk/.git" || -f "${spdk_root}/dpdk/meson.build" ]]; then
  :
else
  git submodule update --init --recursive --depth 1 \
    >"${build_dir}/spdk_submodules.log" 2>&1
fi

if [[ ! -x "${spdk_root}/build/bin/spdk_tgt" ]] || \
   [[ ! -d "${spdk_root}/build/lib/pkgconfig" ]] || \
   [[ ! -x "${spdk_root}/test/blobfs/mkfs/mkfs" ]]; then
  if [[ ! -f "${spdk_root}/mk/config.mk" ]] || \
     ! grep -q '^CONFIG_RDMA?=y' "${spdk_root}/mk/config.mk" 2>/dev/null; then
    ./configure --with-rdma >"${build_dir}/configure_spdk.log" 2>&1 || {
      tail -n 200 "${build_dir}/configure_spdk.log" >&2 || true
      exit 11
    }
  fi
  make build_dir include/spdk/config.h >"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 11
  }
  make -C dpdkbuild -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 11
  }
  make -C isalbuild -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 11
  }
  make -C isalcryptobuild -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 11
  }
  make -C lib all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 11
  }
  make -C module all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 11
  }
  make -C app/spdk_tgt all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 11
  }
  make -C test/blobfs/mkfs all -j "${jobs}" >>"${build_dir}/make_spdk.log" 2>&1 || {
    tail -n 200 "${build_dir}/make_spdk.log" >&2 || true
    exit 12
  }
fi

if [[ ! -f "${rocksdb_prefix}/lib/librocksdb.a" ]]; then
  mkdir -p "$(dirname "${rocksdb_src}")" "${build_root}" "${prefix_root}"
  if [[ ! -d "${rocksdb_src}/.git" ]]; then
    git clone --depth 1 --branch v7.0.1 https://github.com/facebook/rocksdb.git "${rocksdb_src}" \
      >"${build_dir}/rocksdb_clone.log" 2>&1
  fi
  cmake -S "${rocksdb_src}" -B "${rocksdb_build}" \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_INSTALL_PREFIX="${rocksdb_prefix}" \
    -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DWITH_TESTS=OFF \
    -DWITH_BENCHMARK_TOOLS=OFF \
    -DWITH_TOOLS=OFF \
    -DWITH_GFLAGS=OFF \
    -DWITH_LZ4=ON \
    -DFAIL_ON_WARNINGS=OFF >"${build_dir}/rocksdb_cmake_configure.log" 2>&1
  cmake --build "${rocksdb_build}" --target install -j "${jobs}" \
    >"${build_dir}/rocksdb_cmake_install.log" 2>&1 || {
      tail -n 200 "${build_dir}/rocksdb_cmake_install.log" >&2 || true
      exit 13
    }
fi

cmake -S "${remote_repo}/deps/ycsb-nofdb" -B "${ycsb_build}" \
  -DNOFDB_ROOT="${remote_repo}" \
  -DNOFDB_DEPS_PREFIX="${rocksdb_prefix}" \
  -DCMAKE_PREFIX_PATH="${rocksdb_prefix}" \
  -DNOFDB_SPDK_ROOT="${spdk_root}" \
  -DYCSB_DIRECT_ROCKSDB_BACKEND=ON \
  -DYCSB_BLOBFS_ROCKSDB_BACKEND=ON \
  -DYCSB_BRPC_ROCKSDB_BASELINE=OFF \
  -DYCSB_NOFDB_BACKEND=OFF \
  -DYCSB_USE_GLOG=OFF >"${build_dir}/ycsb_cmake_configure.log" 2>&1 || {
    cat "${build_dir}/ycsb_cmake_configure.log" >&2
    exit 14
  }
cmake --build "${ycsb_build}" --target ycsb -j "${jobs}" \
  >"${build_dir}/ycsb_cmake_build.log" 2>&1 || {
    tail -n 200 "${build_dir}/ycsb_cmake_build.log" >&2 || true
    exit 15
  }

ycsb_bin="${ycsb_build}/ycsb"
test -x "${ycsb_bin}"

sudo sh -c "echo ${spdk_hugepages} > /proc/sys/vm/nr_hugepages"
grep -E 'HugePages_Total|HugePages_Free' /proc/meminfo \
  >"${smoke_dir}/hugepages_before.log"

aio_file="${smoke_dir}/blobfs_aio.img"
rm -f "${aio_file}"
truncate -s "${aio_size_mib}M" "${aio_file}"

spdk_json="${smoke_dir}/aio_blobfs.json"
cat >"${spdk_json}" <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
        {
          "method": "bdev_aio_create",
          "params": {
            "name": "Aio0",
            "filename": "${aio_file}",
            "block_size": ${aio_block_size}
          }
        },
        {
          "method": "bdev_wait_for_examine"
        }
      ]
    }
  ]
}
JSON

db_path="/tmp/nofdb_revision_blobfs_direct_aio_smoke_${USER}"
rm -rf "${db_path}"
mkdir -p "${db_path}"

sudo "${spdk_root}/test/blobfs/mkfs/mkfs" "${spdk_json}" Aio0 \
  --no-pci -m 0x4 -s 512 >"${smoke_dir}/mkfs.stdout" 2>"${smoke_dir}/mkfs.stderr" || {
    cat "${smoke_dir}/mkfs.stderr" >&2 || true
    exit 16
  }
if grep -Fq "Failed to initialize filesystem" "${smoke_dir}/mkfs.stdout" || \
   grep -Fq "Failed to initialize filesystem" "${smoke_dir}/mkfs.stderr"; then
  cat "${smoke_dir}/mkfs.stdout" >&2 || true
  cat "${smoke_dir}/mkfs.stderr" >&2 || true
  exit 16
fi
if ! grep -Fq "Initializing filesystem on bdev Aio0...done." "${smoke_dir}/mkfs.stdout"; then
  cat "${smoke_dir}/mkfs.stdout" >&2 || true
  cat "${smoke_dir}/mkfs.stderr" >&2 || true
  exit 16
fi

ycsb_props="${smoke_dir}/blobfs_ycsb.properties"
cat >"${ycsb_props}" <<EOF
recordcount=${record_count}
operationcount=${record_count}
workload=com.yahoo.ycsb.workloads.CoreWorkload
readallfields=true
fieldcount=1
fieldlength=${value_size}
zero_padding=${zero_padding}
readproportion=1
updateproportion=0
scanproportion=0
insertproportion=0
requestdistribution=uniform
rocksdb_optimize_level_style_compaction=true
rocksdb_parallelism=8
rocksdb_max_background_jobs=8
rocksdb_write_buffer_size=134217728
rocksdb_max_write_buffer_number=6
rocksdb_min_write_buffer_number_to_merge=2
rocksdb_level0_file_num_compaction_trigger=2
rocksdb_level0_slowdown_writes_trigger=20
rocksdb_level0_stop_writes_trigger=36
rocksdb_target_file_size_base=67108864
rocksdb_target_file_size_multiplier=1
rocksdb_max_bytes_for_level_base=536870912
rocksdb_max_bytes_for_level_multiplier=10
rocksdb_level_compaction_dynamic_level_bytes=false
rocksdb_num_levels=7
rocksdb_compaction_style=level
rocksdb_use_direct_reads=true
rocksdb_use_direct_io_for_flush_and_compaction=true
rocksdb_disable_wal=false
rocksdb_sync=true
rocksdb_use_fsync=false
rocksdb_compression=lz4
rocksdb_bytes_per_sync=0
rocksdb_wal_bytes_per_sync=0
rocksdb_max_open_files=-1
rocksdb_blobfs_spdk_json=${spdk_json}
rocksdb_blobfs_bdev=Aio0
rocksdb_blobfs_cache_size_mb=${blobfs_cache_size_mb}
rocksdb_blobfs_env_latency_monitor=true
rocksdb_blobfs_reset_monitor_after_load=true
phase_pause_seconds=${phase_pause_seconds}
EOF

sudo env LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:${spdk_root}/isa-l/.libs:${spdk_root}/isa-l-crypto/.libs:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
  "${ycsb_bin}" -db rocksdb_blobfs -db_path "${db_path}" -threads "${threads}" \
  -P "${ycsb_props}" -exportfile "${smoke_dir}/blobfs_ycsb_export.txt" \
  >"${smoke_dir}/ycsb.stdout" 2>"${smoke_dir}/ycsb.stderr" || {
    tail -n 200 "${smoke_dir}/ycsb.stdout" >&2 || true
    tail -n 200 "${smoke_dir}/ycsb.stderr" >&2 || true
    exit 17
  }

grep -q '# Loading records:' "${smoke_dir}/blobfs_ycsb_export.txt"
grep -q '# Run operations:' "${smoke_dir}/blobfs_ycsb_export.txt"
grep -q "phase_pause_seconds: ${phase_pause_seconds}" "${smoke_dir}/ycsb.stdout"
grep -q 'BlobFS RocksDB sync: true' "${smoke_dir}/ycsb.stdout"
grep -q 'BlobFS RocksDB use_fsync: false' "${smoke_dir}/ycsb.stdout"
grep -q 'BlobFS Env latency monitor: true' "${smoke_dir}/ycsb.stdout"

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'smoke_type=%s\n' 'blobfs_direct_env_aio'
  printf 'ycsb_bin=%s\n' "${ycsb_bin}"
  printf 'spdk_root=%s\n' "${spdk_root}"
  printf 'spdk_commit=%s\n' "$(git -C "${spdk_root}" rev-parse HEAD)"
  printf 'rocksdb_prefix=%s\n' "${rocksdb_prefix}"
  printf 'rocksdb_sync=%s\n' 'true'
  printf 'rocksdb_use_fsync=%s\n' 'false'
  printf 'phase_pause_seconds=%s\n' "${phase_pause_seconds}"
  printf 'blobfs_cache_size_mb=%s\n' "${blobfs_cache_size_mb}"
  printf 'blobfs_env_latency_monitor=%s\n' 'true'
  printf 'spdk_hugepages=%s\n' "${spdk_hugepages}"
  printf 'aio_file=%s\n' "${aio_file}"
  printf 'aio_size_mib=%s\n' "${aio_size_mib}"
  printf 'aio_block_size=%s\n' "${aio_block_size}"
  printf 'recordcount=%s\n' "${record_count}"
  printf 'fieldlength=%s\n' "${value_size}"
  printf 'zero_padding=%s\n' "${zero_padding}"
  printf 'db_path=%s\n' "${db_path}"
} >"${smoke_dir}/smoke.meta"

echo "BLOBFS_DIRECT_AIO_SMOKE_PASS iteration=$(basename "${iter_dir}")"
REMOTE_BLOBFS_SMOKE
}

NVMF_STARTED_ALIASES=()
NVMF_STARTED_HOSTS=()
NVMF_STARTED_BDFS=()

cleanup_nvmf_targets() {
  local idx attempt stopped
  for idx in "${!NVMF_STARTED_ALIASES[@]}"; do
    stopped="0"
    for attempt in 1 2 3; do
      if remote_stop_nvmf_target "${NVMF_STARTED_ALIASES[$idx]}" \
          "${NVMF_STARTED_HOSTS[$idx]}" \
          "${NVMF_STARTED_BDFS[$idx]}"; then
        stopped="1"
        break
      fi
      sleep 5
    done
    if [[ "${stopped}" != "1" ]]; then
      echo "WARN: failed to stop NVMf target alias=${NVMF_STARTED_ALIASES[$idx]} after retries" >&2
    fi
  done
}

cleanup_revision_storage_targets() {
  cleanup_nvmf_targets
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}" && [[ -n "${SHARED_NOF_TARGET_LOG_ROOT}" ]]; then
    NOFDB_REVISION_SHARED_NOF_STOP_MODE="${NOFDB_REVISION_BLOBFS_SHARED_NOF_STOP_MODE:-force_kill}" \
      revision_stop_shared_nof_targets "${SHARED_NOF_TARGET_LOG_ROOT}" "${SHARED_NOF_TARGET_COUNT}"
    revision_wait_shared_nof_rdma_active "${SHARED_NOF_TARGET_COUNT}"
  fi
}

collect_replicated_results() {
  local host
  for host in "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[@]}"; do
    remote_collect_results_from_host "${host}"
  done
}

collect_all_blobfs_target_window() {
  local window="$1"
  local idx alias host
  local pids=()
  local rc=0
  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
    echo "BLOBFS_TARGET_COLLECTOR_SKIPPED shared_nof_targets=1 window=${window}"
    return 0
  fi
  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    if [[ "${alias}" == "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" ]]; then
      continue
    fi
    host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
    remote_collect_blobfs_target_window "${alias}" "${host}" "${window}" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do
    if ! wait "${pid}"; then
      rc=1
    fi
  done
  return "${rc}"
}

wait_for_blobfs_load_monitor() {
  local client_pid="$1"
  local remote
  local monitor_path
  local deadline
  remote="$(remote_for_host "${CLIENT_HOST}")"
  monitor_path="${REMOTE_ITER_DIR}/raw/client/${BLOBFS_REPLICATED_CLIENT_DIR_NAME}/replicated_bdev_monitor/replicated_bdev_monitor_load.json"
  deadline=$((SECONDS + ${NOFDB_REVISION_BLOBFS_LOAD_MONITOR_TIMEOUT_SECONDS:-7200}))
  while (( SECONDS < deadline )); do
    if remote_ssh "${remote}" "timeout 10s test -s '${monitor_path}'"; then
      return 0
    fi
    if ! jobs -pr | grep -qx "${client_pid}"; then
      echo "ERROR: BlobFS client exited before load monitor was produced: ${monitor_path}" >&2
      return 1
    fi
    sleep 2
  done
  echo "ERROR: timed out waiting for BlobFS load monitor: ${monitor_path}" >&2
  return 1
}

write_run_manifest() {
  cat >"${LOCAL_ITER_DIR}/run_manifest.meta" <<EOF
experiment_id=${EXPERIMENT_ID}
iteration_id=${ITERATION_ID}
stage=blobfs_direct_${RUN_KIND}
run_kind=${RUN_KIND}
mode=${MODE}
transport=${TRANSPORT}
spdk_commit=${SPDK_COMMIT}
client_alias=${CLIENT_ALIAS}
client_ip=${CLIENT_IP}
target_cpu_mask=${TARGET_CPU_MASK}
target_mem_mb=${TARGET_MEM_MB}
use_shared_nof_targets=${USE_SHARED_NOF_TARGETS}
shared_nof_target_count=${SHARED_NOF_TARGET_COUNT}
shared_nof_spdk_shm_id=${SHARED_NOF_SPDK_SHM_ID}
shared_nof_topology=eval04_split_child_per_frontend
blobfs_mkfs_cpu_mask=${BLOBFS_MKFS_CPU_MASK}
blobfs_mkfs_mem_mb=${BLOBFS_MKFS_MEM_MB}
rocksdb_num=${ROCKSDB_NUM}
rocksdb_value_size=${ROCKSDB_VALUE_SIZE}
rocksdb_key_size=${ROCKSDB_KEY_SIZE}
rocksdb_total_kv_size=$((ROCKSDB_KEY_SIZE + ROCKSDB_VALUE_SIZE))
rocksdb_threads=${ROCKSDB_THREADS}
rocksdb_sync=${ROCKSDB_SYNC}
rocksdb_use_fsync=${ROCKSDB_USE_FSYNC}
recovery_prefill_mode=${RECOVERY_PREFILL_MODE}
recovery_prefill_method=ycsb_load_only_sync_false_flushwal_flush_on_close
recovery_prefill_compact=${RECOVERY_PREFILL_COMPACT}
phase_pause_seconds=${BLOBFS_PHASE_PAUSE_SECONDS}
blobfs_cache_size_mb=${BLOBFS_CACHE_SIZE_MB}
blobfs_load_cache_size_mb=${BLOBFS_LOAD_CACHE_SIZE_MB}
blobfs_run_cache_size_mb=${BLOBFS_RUN_CACHE_SIZE_MB}
blobfs_load_process_timeout_seconds=${BLOBFS_LOAD_PROCESS_TIMEOUT_SECONDS}
blobfs_load_exit_grace_seconds=${BLOBFS_LOAD_EXIT_GRACE_SECONDS}
blobfs_allow_post_export_teardown_failure=${BLOBFS_ALLOW_POST_EXPORT_TEARDOWN_FAILURE}
blobfs_client_start_pause_seconds=${BLOBFS_CLIENT_START_PAUSE_SECONDS}
blobfs_formal_split_load_run=$(if [[ "${RUN_KIND}" == "formal" ]]; then echo true; else echo false; fi)
blobfs_bdev=$(if [[ "${MODE}" == "replicated" ]]; then echo ReplicatedBdev0; else echo Aio0; fi)
paper_current_eligible=${BLOBFS_PAPER_CURRENT_ELIGIBLE}
EOF
}

run_aio_mode() {
  remote_ssh "$(remote_for_host "${CLIENT_HOST}")" \
    "rm -rf '${REMOTE_ITER_DIR}' && mkdir -p '${REMOTE_ITER_DIR}/raw/client' '${REMOTE_ITER_DIR}/raw/build'"
  remote_run_aio_smoke
  remote_collect_results
  write_run_manifest
  echo "BLOBFS_DIRECT_AIO_SMOKE_PASS iteration=${ITERATION_ID} data=${LOCAL_ITER_DIR}"
}

run_replicated_mode() {
  local idx alias host ip bdf target_idx

  nofdb_revision_require_all_configured_test_ips
  nofdb_revision_require_all_configured_data_bdfs
  nofdb_revision_require_all_configured_internal_rdma_devs
  nofdb_revision_require_nvmf_rdma_transport

  rm -rf "${LOCAL_ITER_DIR}"
  mkdir -p "${LOCAL_ITER_DIR}/raw/client" "${LOCAL_ITER_DIR}/raw/build" "${LOCAL_ITER_DIR}/raw/targets"

  trap 'cleanup_revision_storage_targets; collect_replicated_results; write_run_manifest' EXIT

  for host in "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[@]}"; do
    remote_prepare_iteration_dir_for_host "${host}"
  done

  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
    ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$idx]}"
    bdf="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_DATA_BDFS[$idx]}"
    nofdb_revision_require_node_data_bdf "blobfs_target" "${alias}" "${bdf}"
    remote_preflight_rdma_device "${alias}" "${host}" "${ip}"
    remote_check_spdk_blobfs_build "${alias}" "${host}"
    remote_prepare_data_bdf_for_spdk "${alias}" "${host}" "${bdf}" "blobfs"
  done

  if revision_bool_enabled "${USE_SHARED_NOF_TARGETS}"; then
    SHARED_NOF_TARGET_LOG_ROOT="${REMOTE_ITER_DIR}/raw/shared_nof_targets"
    revision_start_shared_nof_targets "${SHARED_NOF_TARGET_LOG_ROOT}" "${SHARED_NOF_TARGET_COUNT}"
  else
    for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
      alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
      if [[ "${alias}" == "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" ]]; then
        continue
      fi
      host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
      ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$idx]}"
      bdf="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_DATA_BDFS[$idx]}"
      target_idx="$((idx + 1))"
      NVMF_STARTED_ALIASES+=("${alias}")
      NVMF_STARTED_HOSTS+=("${host}")
      NVMF_STARTED_BDFS+=("${bdf}")
      remote_start_nvmf_target "${alias}" "${host}" "${ip}" "${bdf}" "${target_idx}"
    done
  fi

  if [[ "${BLOBFS_CLIENT_START_PAUSE_SECONDS}" != "0" ]]; then
    echo "Waiting ${BLOBFS_CLIENT_START_PAUSE_SECONDS}s before starting BlobFS client..." \
      | tee "${LOCAL_ITER_DIR}/raw/client/blobfs_client_start_pause.log"
    sleep "${BLOBFS_CLIENT_START_PAUSE_SECONDS}"
  fi

  if [[ "${RUN_KIND}" == "formal" ]]; then
    collect_all_blobfs_target_window "before_load"
    remote_run_replicated_client_smoke &
    local client_pid=$!
    if ! wait_for_blobfs_load_monitor "${client_pid}"; then
      set +e
      wait "${client_pid}"
      local client_rc=$?
      set -e
      echo "ERROR: BlobFS formal client failed before load monitor rc=${client_rc}" >&2
      exit "${client_rc}"
    fi
    collect_all_blobfs_target_window "after_load_before_run"
    set +e
    wait "${client_pid}"
    local client_rc=$?
    set -e
    if [[ "${client_rc}" != "0" ]]; then
      echo "ERROR: BlobFS formal client failed rc=${client_rc}" >&2
      exit "${client_rc}"
    fi
    collect_all_blobfs_target_window "after_run"
  else
    remote_run_replicated_client_smoke
  fi

  cleanup_revision_storage_targets
  NVMF_STARTED_ALIASES=()
  NVMF_STARTED_HOSTS=()
  NVMF_STARTED_BDFS=()
  SHARED_NOF_TARGET_LOG_ROOT=""
  trap - EXIT

  collect_replicated_results
  write_run_manifest
  if [[ "${RUN_KIND}" == "formal" ]]; then
    echo "BLOBFS_DIRECT_REPLICATED_FORMAL_PASS iteration=${ITERATION_ID} data=${LOCAL_ITER_DIR}"
  else
    echo "BLOBFS_DIRECT_REPLICATED_SMOKE_PASS iteration=${ITERATION_ID} data=${LOCAL_ITER_DIR}"
  fi
}

case "${MODE}" in
  aio)
    run_aio_mode
    ;;
  replicated)
    run_replicated_mode
    ;;
  *)
    echo "ERROR: unknown mode ${MODE}; expected aio or replicated" >&2
    exit 2
    ;;
esac

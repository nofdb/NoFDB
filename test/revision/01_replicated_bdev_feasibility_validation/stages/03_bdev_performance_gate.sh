#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/setup/revision/config.cloudlab"

EXPERIMENT_ID="${NOFDB_REVISION_EXPERIMENT_ID_OVERRIDE:-01_replicated_bdev_feasibility_validation}"
ITERATION_ID="${1:-$(date +%Y%m%d)_r05_bdev_performance_gate}"
MODE="${2:-baseline-pilot}"
TRANSPORT="${NOFDB_REVISION_NVMF_TRANSPORT}"
PORT="${NOFDB_REVISION_NVMF_PORT}"
NQN_BASE="nqn.2026-06.io.nofdb.revision.perf"
TARGET_CPU_MASK="${NOFDB_REVISION_BDEV_GATE_TARGET_CPU_MASK:-0x1}"
FIO_CPU_SET="${NOFDB_REVISION_BDEV_GATE_FIO_CPU_SET:-auto-exclude-target-core}"
TARGET_MEM_MB="${NOFDB_REVISION_BDEV_GATE_TARGET_MEM_MB:-2048}"
FIO_SPDK_MEM_MB="${NOFDB_REVISION_BDEV_GATE_FIO_SPDK_MEM_MB:-2048}"
FIO_DIR="${NOFDB_REVISION_FIO_SOURCE_DIR:-${NOFDB_REVISION_HOME}/fio}"
SPDK_COMMIT="$(git -C "${REPO_ROOT}/deps/spdk-nofdb" rev-parse HEAD 2>/dev/null || echo c4ae884)"
FIO_EXTRA_GLOBAL="${NOFDB_REVISION_BDEV_GATE_FIO_EXTRA_GLOBAL:-}"

LOCAL_ITER_DIR="${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"
REMOTE_ITER_DIR="${NOFDB_REVISION_OUTPUT_ROOT}/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"

case "${MODE}" in
  baseline-pilot)
    FIO_JOBS=(1)
    FIO_WORKLOADS=(randread randwrite)
    FIO_RUNTIME_SEC="${NOFDB_REVISION_BDEV_GATE_PILOT_RUNTIME_SEC:-3}"
    FIO_RAMP_SEC="${NOFDB_REVISION_BDEV_GATE_PILOT_RAMP_SEC:-0}"
    FORMAL_DATA_TEST="NO"
    RUN_NVME_LANE="1"
    RUN_NVMF_BASELINE_LANES="1"
    RUN_REPLICATED_BDEV="0"
    SKIP_NVMF_LOCAL="0"
    ;;
  baseline-full)
    FIO_JOBS=(1 2 4 8)
    FIO_WORKLOADS=(randread randwrite)
    FIO_RUNTIME_SEC="${NOFDB_REVISION_BDEV_GATE_RUNTIME_SEC:-30}"
    FIO_RAMP_SEC="${NOFDB_REVISION_BDEV_GATE_RAMP_SEC:-5}"
    FORMAL_DATA_TEST="YES"
    RUN_NVME_LANE="1"
    RUN_NVMF_BASELINE_LANES="1"
    RUN_REPLICATED_BDEV="0"
    SKIP_NVMF_LOCAL="0"
    ;;
  nvmf-remote-pilot)
    FIO_JOBS=(1)
    FIO_WORKLOADS=(randread randwrite)
    FIO_RUNTIME_SEC="${NOFDB_REVISION_BDEV_GATE_PILOT_RUNTIME_SEC:-3}"
    FIO_RAMP_SEC="${NOFDB_REVISION_BDEV_GATE_PILOT_RAMP_SEC:-0}"
    FORMAL_DATA_TEST="NO"
    RUN_NVME_LANE="0"
    RUN_NVMF_BASELINE_LANES="1"
    RUN_REPLICATED_BDEV="0"
    SKIP_NVMF_LOCAL="1"
    ;;
  replicated-pilot)
    FIO_JOBS=(1)
    FIO_WORKLOADS=(randread randwrite)
    FIO_RUNTIME_SEC="${NOFDB_REVISION_BDEV_GATE_PILOT_RUNTIME_SEC:-3}"
    FIO_RAMP_SEC="${NOFDB_REVISION_BDEV_GATE_PILOT_RAMP_SEC:-0}"
    FORMAL_DATA_TEST="NO"
    RUN_NVME_LANE="0"
    RUN_NVMF_BASELINE_LANES="0"
    RUN_REPLICATED_BDEV="1"
    SKIP_NVMF_LOCAL="0"
    ;;
  replicated-full)
    FIO_JOBS=(1 2 4 8)
    FIO_WORKLOADS=(randread randwrite)
    FIO_RUNTIME_SEC="${NOFDB_REVISION_BDEV_GATE_RUNTIME_SEC:-30}"
    FIO_RAMP_SEC="${NOFDB_REVISION_BDEV_GATE_RAMP_SEC:-5}"
    FORMAL_DATA_TEST="YES"
    RUN_NVME_LANE="0"
    RUN_NVMF_BASELINE_LANES="0"
    RUN_REPLICATED_BDEV="1"
    SKIP_NVMF_LOCAL="0"
    ;;
  *)
    echo "ERROR: unknown mode ${MODE}; expected baseline-pilot, baseline-full, nvmf-remote-pilot, replicated-pilot, or replicated-full" >&2
    exit 2
    ;;
esac

if [[ -n "${NOFDB_REVISION_BDEV_GATE_JOBS:-}" ]]; then
  read -r -a FIO_JOBS <<<"${NOFDB_REVISION_BDEV_GATE_JOBS}"
fi
if [[ -n "${NOFDB_REVISION_BDEV_GATE_WORKLOADS:-}" ]]; then
  read -r -a FIO_WORKLOADS <<<"${NOFDB_REVISION_BDEV_GATE_WORKLOADS}"
fi

rm -rf "${LOCAL_ITER_DIR}"
mkdir -p "${LOCAL_ITER_DIR}/raw/fio" "${LOCAL_ITER_DIR}/raw/targets" "${LOCAL_ITER_DIR}/raw/build"

nofdb_revision_require_all_configured_test_ips
nofdb_revision_require_all_configured_data_bdfs
nofdb_revision_require_all_configured_internal_rdma_devs
nofdb_revision_require_nvmf_rdma_transport
if [[ "${RUN_NVME_LANE}" == "1" ]]; then
  nofdb_revision_require_node_data_bdf "nvme_baseline" \
    "${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_ALIAS}" \
    "${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_BDF}"
fi

remote_for_host() {
  local host="$1"
  printf '%s@%s\n' "${NOFDB_REVISION_USER}" "${host}"
}

remote_prepare_iteration_dir() {
  local host="$1"
  local remote
  remote="$(remote_for_host "${host}")"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" \
    "mkdir -p '${REMOTE_ITER_DIR}/raw/fio' '${REMOTE_ITER_DIR}/raw/targets' '${REMOTE_ITER_DIR}/raw/build'"
}

remote_collect_results() {
  local host="$1"
  local remote
  remote="$(remote_for_host "${host}")"
  rsync -az "${remote}:${REMOTE_ITER_DIR}/" "${LOCAL_ITER_DIR}/" || true
}

remote_check_fio_build() {
  local alias="$1"
  local host="$2"
  local require_replicated="$3"
  local remote
  remote="$(remote_for_host "${host}")"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${FIO_DIR}' \
    '${SPDK_COMMIT}' \
    '${require_replicated}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_CHECK_BUILD'
set -euo pipefail
alias="$1"
spdk_root="$2"
fio_dir="$3"
spdk_commit="$4"
require_replicated="$5"
iter_dir="$6"
build_dir="${iter_dir}/raw/build/${alias}"
build_marker="${spdk_root}/build/.nofdb_revision_spdk_commit"
mkdir -p "${build_dir}"

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'spdk_root=%s\n' "${spdk_root}"
  printf 'spdk_expected_commit=%s\n' "${spdk_commit}"
  printf 'spdk_source_commit=%s\n' "$(git -C "${spdk_root}" rev-parse HEAD 2>/dev/null || echo unavailable)"
  printf 'spdk_build_marker=%s\n' "$(cat "${build_marker}" 2>/dev/null || echo missing)"
  printf 'fio_dir=%s\n' "${fio_dir}"
  printf 'fio_version=%s\n' "$("${fio_dir}/fio" --version 2>/dev/null || echo unavailable)"
  printf 'fio_plugin=%s\n' "$(test -x "${spdk_root}/build/fio/spdk_bdev" && echo yes || echo no)"
  printf 'bdevperf=%s\n' "$(test -x "${spdk_root}/build/examples/bdevperf" && echo yes || echo no)"
  printf 'nvmf_example=%s\n' "$(test -x "${spdk_root}/build/examples/nvmf" && echo yes || echo no)"
  printf 'require_replicated_bdev=%s\n' "${require_replicated}"
  printf 'fio_plugin_has_bdev_replicated_create=%s\n' "$(grep -a -q 'bdev_replicated_create' "${spdk_root}/build/fio/spdk_bdev" 2>/dev/null && echo yes || echo no)"
  grep '^CONFIG_FIO\|^CONFIG_RDMA' "${spdk_root}/mk/config.mk" 2>/dev/null || true
} >"${build_dir}/performance_build.meta"

test -x "${fio_dir}/fio"
test -x "${spdk_root}/build/fio/spdk_bdev"
test -x "${spdk_root}/build/examples/bdevperf"
test -x "${spdk_root}/build/examples/nvmf"
grep -q '^CONFIG_FIO_PLUGIN?=y' "${spdk_root}/mk/config.mk"
grep -q '^CONFIG_RDMA?=y' "${spdk_root}/mk/config.mk"
test "$(git -C "${spdk_root}" rev-parse HEAD 2>/dev/null)" = "${spdk_commit}"
test "$(cat "${build_marker}" 2>/dev/null)" = "${spdk_commit}"
if [[ "${require_replicated}" == "1" ]]; then
  grep -a -q 'bdev_replicated_create' "${spdk_root}/build/fio/spdk_bdev"
fi

echo "BUILD_READY alias=${alias}"
REMOTE_CHECK_BUILD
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
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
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

ip -br addr >"${preflight_dir}/ip_addr.log"
ip route get "${ip}" >"${preflight_dir}/route_to_self.log" 2>&1 || true
rdma link show >"${preflight_dir}/rdma_link.log" 2>&1 || rdma_link_status="$?"
ibv_devinfo -l >"${preflight_dir}/ibv_devinfo.log" 2>&1
for ib_path in /sys/class/infiniband/*; do
  [[ -e "${ib_path}" ]] || continue
  if [[ "$(basename "$(readlink -f "${ib_path}/device")")" == "${rdma_bdf}" ]]; then
    rdma_dev="$(basename "${ib_path}")"
    rdma_dev_netdevs="$(ls "${ib_path}/device/net" 2>/dev/null | tr '\n' ' ' || true)"
    break
  fi
done
if [[ -n "${rdma_dev}" ]]; then
  ibv_devinfo -d "${rdma_dev}" >"${preflight_dir}/ibv_devinfo_${rdma_dev}.log" 2>&1 || true
fi
sudo dmesg -T | grep -Ei 'mlx5|AMD-Vi|IO_PAGE_FAULT|page fault' | tail -n 80 \
  >"${preflight_dir}/dmesg_rdma_tail.log" 2>&1 || true

if ! ip -o -4 addr show dev "${netdev}" | grep -Fq "${ip}/"; then
  cat "${preflight_dir}/ip_addr.log" >&2
  echo "RDMA_PREFLIGHT_FAIL alias=${alias} reason=missing_internal_ip ip=${ip} netdev=${netdev}" >&2
  exit 50
fi
if [[ -z "${rdma_dev}" ]]; then
  ibv_devinfo -l >&2 || true
  echo "RDMA_PREFLIGHT_FAIL alias=${alias} reason=missing_internal_rdma_bdf rdma_bdf=${rdma_bdf}" >&2
  exit 51
fi
if ! printf '%s\n' "${rdma_dev_netdevs}" | tr ' ' '\n' | grep -Fxq "${netdev}"; then
  printf 'RDMA_PREFLIGHT_FAIL alias=%s reason=rdma_device_not_bound_to_internal_netdev rdma_dev=%s netdev=%s netdevs=%s\n' \
    "${alias}" "${rdma_dev}" "${netdev}" "${rdma_dev_netdevs}" >&2
  exit 52
fi
if ! grep -Eq 'state:[[:space:]]+PORT_ACTIVE' "${preflight_dir}/ibv_devinfo_${rdma_dev}.log"; then
  cat "${preflight_dir}/ibv_devinfo_${rdma_dev}.log" >&2 || true
  echo "RDMA_PREFLIGHT_FAIL alias=${alias} reason=rdma_device_not_verbs_active rdma_dev=${rdma_dev}" >&2
  exit 53
fi
if [[ "${rdma_link_status}" == "0" ]] && grep -Fq "link ${rdma_dev}/" "${preflight_dir}/rdma_link.log"; then
  if ! grep -F "link ${rdma_dev}/" "${preflight_dir}/rdma_link.log" | grep -Fq "state ACTIVE"; then
    cat "${preflight_dir}/rdma_link.log" >&2
    echo "RDMA_PREFLIGHT_FAIL alias=${alias} reason=rdma_link_not_active rdma_dev=${rdma_dev}" >&2
    exit 54
  fi
  if ! grep -F "link ${rdma_dev}/" "${preflight_dir}/rdma_link.log" | grep -Fq "netdev ${netdev}"; then
    cat "${preflight_dir}/rdma_link.log" >&2
    echo "RDMA_PREFLIGHT_FAIL alias=${alias} reason=rdma_link_not_bound_to_internal_netdev rdma_dev=${rdma_dev} netdev=${netdev}" >&2
    exit 55
  fi
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'internal_ip=%s\n' "${ip}"
  printf 'internal_netdev=%s\n' "${netdev}"
  printf 'internal_rdma_dev=%s\n' "${rdma_dev}"
  printf 'internal_rdma_bdf=%s\n' "${rdma_bdf}"
  printf 'internal_rdma_dev_netdevs=%s\n' "${rdma_dev_netdevs}"
  printf 'rdma_link_status=%s\n' "${rdma_link_status}"
  printf 'rdma_validation=%s\n' 'bdf_sysfs_netdev_and_ibv_devinfo'
  printf 'spdk_rdma_allowed_bdfs=%s\n' "${rdma_bdf}"
} >"${preflight_dir}/rdma_preflight.meta"

echo "RDMA_PREFLIGHT_PASS alias=${alias} ip=${ip} netdev=${netdev} rdma_dev=${rdma_dev} rdma_bdf=${rdma_bdf}"
REMOTE_PREFLIGHT_RDMA
}

remote_prepare_data_bdf_for_spdk() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local lane="$4"
  local remote
  remote="$(remote_for_host "${host}")"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${lane}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${NOFDB_REVISION_SPDK_HUGEMEM_MB}' \
    '${FORMAL_DATA_TEST}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_PREP_BDF'
set -euo pipefail
alias="$1"
data_bdf="$2"
lane="$3"
spdk_root="$4"
hugemem_mb="$5"
formal_data_test="$6"
iter_dir="$7"
prep_dir="${iter_dir}/raw/targets/${alias}_${lane}"
mkdir -p "${prep_dir}"

cd "${spdk_root}"
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${prep_dir}/setup_reset_before.log" 2>&1 || true
sleep 2

if ! lspci -D -s "${data_bdf}" >"${prep_dir}/lspci.log" 2>&1; then
  cat "${prep_dir}/lspci.log" >&2
  exit 30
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
    exit 31
  fi
  if printf '%s\n' "${swap_sources}" | grep -Eq "^/dev/${dev}([p0-9]|$)"; then
    echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=swap_device dev=/dev/${dev}" >&2
    exit 31
  fi
  if lsblk -nrpo MOUNTPOINT "/dev/${dev}" 2>/dev/null | awk 'NF {bad=1} END {exit bad?0:1}'; then
    echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=mounted_device dev=/dev/${dev}" >&2
    lsblk "/dev/${dev}" >&2 || true
    exit 31
  fi
done
if [[ -z "${target_devices}" ]]; then
  echo "TARGET_UNSAFE alias=${alias} bdf=${data_bdf} reason=no_kernel_nvme_device_after_reset" >&2
  exit 31
fi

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
  exit 33
fi
sudo "${spdk_root}/scripts/setup.sh" status >"${prep_dir}/setup_status.log" 2>&1 || true
if ! grep -F "${data_bdf}" "${prep_dir}/setup_status.log" | grep -Eq 'vfio-pci|uio_pci_generic'; then
  cat "${prep_dir}/setup_status.log" >&2
  echo "SPDK did not bind expected BDF ${data_bdf}" >&2
  exit 32
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'lane=%s\n' "${lane}"
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'target_devices=%s\n' "${target_devices}"
  printf 'hugepages_total=%s\n' "$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
  printf 'formal_data_test=%s\n' "${formal_data_test}"
} >"${prep_dir}/bdf_prepare.meta"

echo "BDF_READY alias=${alias} lane=${lane} bdf=${data_bdf}"
REMOTE_PREP_BDF
}

remote_reset_data_bdf_to_kernel() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local lane="$4"
  local remote
  remote="$(remote_for_host "${host}")"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${lane}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_RESET_BDF'
set -euo pipefail
alias="$1"
data_bdf="$2"
lane="$3"
spdk_root="$4"
iter_dir="$5"
reset_dir="${iter_dir}/raw/targets/${alias}_${lane}"
mkdir -p "${reset_dir}"
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${reset_dir}/setup_reset_after.log" 2>&1 || true
echo "BDF_RESET alias=${alias} lane=${lane} bdf=${data_bdf}"
REMOTE_RESET_BDF
}

remote_run_fio_on_bdev() {
  local host="$1"
  local alias="$2"
  local lane="$3"
  local config_name="$4"
  local bdev_name="$5"
  local config_json_body="$6"
  local config_json_b64
  local host_ip
  local rdma_bdf
  local remote
  host_ip="$(nofdb_revision_internal_ip_for_alias "${alias}")"
  rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${alias}")"
  config_json_b64="$(printf '%s' "${config_json_body}" | base64 | tr -d '\n')"
  remote="$(remote_for_host "${host}")"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${lane}' \
    '${config_name}' \
    '${bdev_name}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${FIO_DIR}' \
    '${FIO_SPDK_MEM_MB}' \
    '${FIO_RUNTIME_SEC}' \
    '${FIO_RAMP_SEC}' \
    '${FIO_CPU_SET}' \
    '${FORMAL_DATA_TEST}' \
    '${host_ip}' \
    '${rdma_bdf}' \
    '${REMOTE_ITER_DIR}' \
    '${FIO_JOBS[*]}' \
    '${FIO_WORKLOADS[*]}' \
    '${config_json_b64}' \
    '${FIO_EXTRA_GLOBAL}'" <<'REMOTE_FIO'
set -euo pipefail
alias="$1"
lane="$2"
config_name="$3"
bdev_name="$4"
spdk_root="$5"
fio_dir="$6"
fio_spdk_mem_mb="$7"
runtime_sec="$8"
ramp_sec="$9"
fio_cpu_set="${10}"
formal_data_test="${11}"
host_ip="${12}"
rdma_bdf="${13}"
iter_dir="${14}"
jobs_string="${15}"
workloads_string="${16}"
config_json_body="${17}"
fio_extra_global="${18}"
read -r -a fio_jobs <<<"${jobs_string}"
read -r -a fio_workloads <<<"${workloads_string}"

lane_dir="${iter_dir}/raw/fio/${lane}"
mkdir -p "${lane_dir}"
json_conf="${lane_dir}/${config_name}.json"
printf '%s' "${config_json_body}" | base64 -d >"${json_conf}"
pages=$((fio_spdk_mem_mb / 2))
current_pages="$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
if [[ "${current_pages:-0}" -lt "${pages}" ]]; then
  if ps -eo args | grep -Eq '[b]uild/examples/nvmf|[s]pdk_tgt|[f]io'; then
    echo "cannot allocate fio hugepages while an SPDK/fio process is running" >&2
    ps -eo pid,args | grep -E '[b]uild/examples/nvmf|[s]pdk_tgt|[f]io' >&2 || true
    exit 60
  fi
  sudo env CLEAR_HUGE=yes HUGE_EVEN_ALLOC=yes HUGEMEM="${fio_spdk_mem_mb}" PCI_ALLOWED=none DEV_TYPE=NVME \
    "${spdk_root}/scripts/setup.sh" >"${lane_dir}/hugepages_setup.log" 2>&1
else
  {
    echo "INFO: existing HugePages_Total=${current_pages} satisfies required pages=${pages}"
  } >"${lane_dir}/hugepages_setup.log"
fi
{
  awk '/HugePages_Total|HugePages_Free|HugePages_Rsvd/ {print}' /proc/meminfo
  grep . /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages 2>/dev/null || true
} >>"${lane_dir}/hugepages_setup.log"

fio_taskset_cmd=()
resolved_fio_cpu_set="${fio_cpu_set}"
case "${fio_cpu_set}" in
  ""|"none"|"off"|"disabled")
    resolved_fio_cpu_set="none"
    ;;
  "auto"|"auto-exclude-target-core")
    cpu_count="$(nproc)"
    if [[ "${cpu_count}" -gt 2 ]]; then
      resolved_fio_cpu_set="1-$((cpu_count - 1))"
      fio_taskset_cmd=(taskset -c "${resolved_fio_cpu_set}")
    elif [[ "${cpu_count}" -eq 2 ]]; then
      resolved_fio_cpu_set="1"
      fio_taskset_cmd=(taskset -c "${resolved_fio_cpu_set}")
    else
      resolved_fio_cpu_set="none"
    fi
    ;;
  *)
    fio_taskset_cmd=(taskset -c "${fio_cpu_set}")
    ;;
esac

for workload in "${fio_workloads[@]}"; do
  for jobs in "${fio_jobs[@]}"; do
    fio_conf="${lane_dir}/${config_name}_${workload}_jobs${jobs}.fio"
    out_json="${lane_dir}/${config_name}_${workload}_jobs${jobs}.json"
    stdout_log="${lane_dir}/${config_name}_${workload}_jobs${jobs}.stdout"
    stderr_log="${lane_dir}/${config_name}_${workload}_jobs${jobs}.stderr"
    cat >"${fio_conf}" <<FIOCONF
[global]
ioengine=spdk_bdev
spdk_json_conf=${json_conf}
spdk_mem=${fio_spdk_mem_mb}
thread=1
group_reporting=1
direct=1
verify=0
time_based=1
runtime=${runtime_sec}
ramp_time=${ramp_sec}
iodepth=1
rw=${workload}
bs=4k
norandommap=1
randrepeat=0
${fio_extra_global}

[${config_name}_${workload}_jobs${jobs}]
filename=${bdev_name}
numjobs=${jobs}
FIOCONF

    fio_rc=0
    fio_command=(
      env
      "SPDK_RDMA_ALLOWED_BDFS=${rdma_bdf}"
      "LD_LIBRARY_PATH=${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:/usr/local/lib:${LD_LIBRARY_PATH:-}"
      "LD_PRELOAD=${spdk_root}/build/fio/spdk_bdev"
      "${fio_dir}/fio"
      --eta=never
      --output-format=json
      --output="${out_json}"
      "${fio_conf}"
    )
    if [[ "${#fio_taskset_cmd[@]}" -gt 0 ]]; then
      sudo "${fio_taskset_cmd[@]}" "${fio_command[@]}" >"${stdout_log}" 2>"${stderr_log}" || fio_rc=$?
    else
      sudo "${fio_command[@]}" >"${stdout_log}" 2>"${stderr_log}" || fio_rc=$?
    fi

    if [[ "${fio_rc}" != "0" ]]; then
      cat "${stderr_log}" >&2
      echo "fio exited with rc=${fio_rc}" >&2
      exit 61
    fi

    python3 - "${out_json}" "${workload}" <<'PY'
import json
import sys

path, workload = sys.argv[1], sys.argv[2]
with open(path, "r", encoding="utf-8") as fh:
    payload = json.load(fh)
jobs = payload.get("jobs") or []
if not jobs:
    raise SystemExit(f"fio json has no jobs: {path}")
for job in jobs:
    if job.get("error", 0) != 0:
        raise SystemExit(f"fio job error is non-zero in {path}: {job.get('error')}")
    if job.get("elapsed", 0) <= 0:
        raise SystemExit(f"fio job elapsed is zero in {path}")
    direction = "read" if "read" in workload else "write"
    ios = int((job.get(direction) or {}).get("total_ios") or 0)
    if ios <= 0:
        raise SystemExit(f"fio {direction} total_ios is zero in {path}")
PY

    stderr_class="${lane_dir}/${config_name}_${workload}_jobs${jobs}.stderr_classification"
    if [[ -s "${stderr_log}" ]]; then
      if grep -Ev 'nvme_rdma_validate_cm_event|Expected RDMA_CM_EVENT_DISCONNECTED|RDMA_CM_EVENT_CONNECT_ERROR' \
          "${stderr_log}" | grep -Eiq '(\*ERROR\*|error response|Failed|failed|No such device|Input/output error|RDMA_CM_EVENT)'; then
        cat "${stderr_log}" >&2
        exit 61
      fi
      {
        printf 'classification=%s\n' 'annotation_after_successful_fio_json_validation'
        printf 'reason=%s\n' 'fio completed with valid JSON and positive IO; stderr only contains known RDMA CM disconnect/connect warning'
      } >"${stderr_class}"
    else
      {
        printf 'classification=%s\n' 'clean'
      } >"${stderr_class}"
    fi

    {
      printf 'node_alias=%s\n' "${alias}"
      printf 'lane=%s\n' "${lane}"
      printf 'config_name=%s\n' "${config_name}"
      printf 'bdev_name=%s\n' "${bdev_name}"
      printf 'workload=%s\n' "${workload}"
      printf 'iodepth=%s\n' '1'
      printf 'numjobs=%s\n' "${jobs}"
      printf 'runtime_sec=%s\n' "${runtime_sec}"
      printf 'ramp_sec=%s\n' "${ramp_sec}"
      printf 'fio_version=%s\n' "$("${fio_dir}/fio" --version)"
      printf 'fio_plugin=%s\n' "${spdk_root}/build/fio/spdk_bdev"
      printf 'fio_cpu_set_requested=%s\n' "${fio_cpu_set}"
      printf 'fio_cpu_set_resolved=%s\n' "${resolved_fio_cpu_set}"
      printf 'client_internal_ip=%s\n' "${host_ip}"
      printf 'spdk_rdma_allowed_bdfs=%s\n' "${rdma_bdf}"
      printf 'formal_data_test=%s\n' "${formal_data_test}"
      printf 'output_json=%s\n' "${out_json}"
    } >"${lane_dir}/${config_name}_${workload}_jobs${jobs}.meta"

    echo "FIO_PASS lane=${lane} config=${config_name} workload=${workload} jobs=${jobs} bdev=${bdev_name}"
  done
done
REMOTE_FIO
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
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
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
    '${FORMAL_DATA_TEST}' \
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
formal_data_test="${12}"
iter_dir="${13}"
sock="/var/tmp/nofdb_revision_${alias}_perf.sock"
target_dir="${iter_dir}/raw/targets/${alias}_nvmf"
mkdir -p "${target_dir}"

cd "${spdk_root}"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT >/dev/null 2>&1 || true
sudo pkill -f "${spdk_root}/build/examples/nvmf.*${sock}" >/dev/null 2>&1 || true
sleep 1

sudo env SPDK_RDMA_ALLOWED_BDFS="${rdma_bdf}" \
  LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
  "${spdk_root}/build/examples/nvmf" -m "${cpu_mask}" -s "${target_mem_mb}" -r "${sock}" \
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
  exit 40
fi

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_transport -t "${transport}" \
  -u 8192 -n 1024 >"${target_dir}/create_transport.log" 2>&1
nvme_ctlr="$(sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_nvme_attach_controller \
  -b "NvmeTarget${idx}" -t PCIe -a "${data_bdf}" 2>&1 | tee "${target_dir}/attach_controller.log" | tail -n 1)"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_subsystem "${nqn}" \
  -a -s "PERF${idx}00000000001" -d "NoFDB Revision Perf ${alias}" >"${target_dir}/create_subsystem.log" 2>&1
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
  printf 'target_mem_mb=%s\n' "${target_mem_mb}"
  printf 'target_cpu_mask=%s\n' "${cpu_mask}"
  printf 'spdk_rdma_allowed_bdfs=%s\n' "${rdma_bdf}"
  printf 'formal_data_test=%s\n' "${formal_data_test}"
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
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${data_bdf}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_STOP_TARGET'
set -euo pipefail
alias="$1"
data_bdf="$2"
spdk_root="$3"
iter_dir="$4"
sock="/var/tmp/nofdb_revision_${alias}_perf.sock"
target_dir="${iter_dir}/raw/targets/${alias}_nvmf"
mkdir -p "${target_dir}"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT \
  >"${target_dir}/stop_rpc.log" 2>&1 || true
sudo pkill -f "${spdk_root}/build/examples/nvmf.*${sock}" >/dev/null 2>&1 || true
sleep 2
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${target_dir}/setup_reset_after.log" 2>&1 || true
echo "TARGET_STOPPED alias=${alias} data_bdf=${data_bdf}"
REMOTE_STOP_TARGET
}

build_nvme_json() {
  local controller_name="$1"
  local bdf="$2"
  cat <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "PCIe",
            "traddr": "${bdf}"
          }
        }
      ]
    }
  ]
}
JSON
}

build_nvmf_json() {
  local controller_name="$1"
  local target_ip="$2"
  local nqn="$3"
  local host_ip="$4"
  local host_svcid="$5"
  cat <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "${controller_name}",
            "trtype": "${TRANSPORT}",
            "adrfam": "IPv4",
            "traddr": "${target_ip}",
            "trsvcid": "${PORT}",
            "subnqn": "${nqn}",
            "hostaddr": "${host_ip}",
            "hostsvcid": "${host_svcid}"
          }
        }
      ]
    }
  ]
}
JSON
}

build_replicated_bdev_json() {
  local replicated_name="$1"
  local client_ip="$2"
  local controller_name
  local target_ip
  local nqn
  local target_idx
  local host_svcid
  cat <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
JSON
  for target_idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    controller_name="RepNvmf$((target_idx + 1))"
    target_ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$target_idx]}"
    nqn="${NQN_BASE}:${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$target_idx]}"
    host_svcid="$((NOFDB_REVISION_NVMF_HOST_PORT_BASE + target_idx + 1))"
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
            "name": "${replicated_name}",
            "base_bdevs": ["RepNvmf1n1", "RepNvmf2n1", "RepNvmf3n1"],
            "preferred_read_replica": "RepNvmf1n1",
            "enable_metrics": true,
            "collect_latency": true
          }
        }
      ]
    }
  ]
}
JSON
}

run_nvme_baseline_lane() {
  local alias="${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_ALIAS}"
  local host="${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_HOST}"
  local bdf="${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_BDF}"
  local controller="NvmeDirect"
  local bdev="${controller}n1"
  local config_json
  config_json="$(build_nvme_json "${controller}" "${bdf}")"

  remote_prepare_data_bdf_for_spdk "${alias}" "${host}" "${bdf}" "nvme"
  remote_run_fio_on_bdev "${host}" "${alias}" "nvme" "nvme_direct" "${bdev}" "${config_json}"
  remote_reset_data_bdf_to_kernel "${alias}" "${host}" "${bdf}" "nvme"
  remote_collect_results "${host}"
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

collect_nvmf_results() {
  local host
  for host in "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[@]}"; do
    remote_collect_results "${host}"
  done
}

run_nvmf_baseline_lane() {
  local idx alias host ip bdf target_idx controller bdev config_json lane nqn client_ip

  trap 'cleanup_nvmf_targets; collect_nvmf_results' EXIT
  client_ip="$(nofdb_revision_internal_ip_for_alias "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}")"

  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    if [[ "${SKIP_NVMF_LOCAL}" == "1" && "${idx}" == "0" ]]; then
      continue
    fi
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
    ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$idx]}"
    bdf="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_DATA_BDFS[$idx]}"
    target_idx="$((idx + 1))"
    nofdb_revision_require_node_data_bdf "nvmf_baseline_target" "${alias}" "${bdf}"
    remote_prepare_data_bdf_for_spdk "${alias}" "${host}" "${bdf}" "nvmf"
    NVMF_STARTED_ALIASES+=("${alias}")
    NVMF_STARTED_HOSTS+=("${host}")
    NVMF_STARTED_BDFS+=("${bdf}")
    remote_start_nvmf_target "${alias}" "${host}" "${ip}" "${bdf}" "${target_idx}"
  done

  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    if [[ "${SKIP_NVMF_LOCAL}" == "1" && "${idx}" == "0" ]]; then
      continue
    fi
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$idx]}"
    target_idx="$((idx + 1))"
    controller="Nvmf${target_idx}"
    bdev="${controller}n1"
    nqn="${NQN_BASE}:${alias}"
    if [[ "${idx}" == "0" ]]; then
      lane="nvmf_local_rdma"
    else
      lane="nvmf_remote_rdma_${target_idx}"
    fi
    config_json="$(build_nvmf_json "${controller}" "${ip}" "${nqn}" "${client_ip}" \
      "$((NOFDB_REVISION_NVMF_HOST_PORT_BASE + target_idx))")"
    remote_run_fio_on_bdev "${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[0]}" \
      "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" \
      "${lane}" "${lane}" "${bdev}" "${config_json}"
  done

  cleanup_nvmf_targets
  trap - EXIT

  collect_nvmf_results
}

run_replicated_bdev_lane() {
  local idx alias host ip bdf target_idx client_ip config_json replicated_bdev

  trap 'cleanup_nvmf_targets; collect_nvmf_results' EXIT
  client_ip="$(nofdb_revision_internal_ip_for_alias "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}")"
  replicated_bdev="ReplicatedBdev0"

  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
    bdf="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_DATA_BDFS[$idx]}"
    nofdb_revision_require_node_data_bdf "replicated_bdev_target" "${alias}" "${bdf}"
    remote_prepare_data_bdf_for_spdk "${alias}" "${host}" "${bdf}" "replicated_bdev"
  done

  for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
    alias="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}"
    host="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}"
    ip="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_IPS[$idx]}"
    bdf="${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_DATA_BDFS[$idx]}"
    target_idx="$((idx + 1))"
    NVMF_STARTED_ALIASES+=("${alias}")
    NVMF_STARTED_HOSTS+=("${host}")
    NVMF_STARTED_BDFS+=("${bdf}")
    remote_start_nvmf_target "${alias}" "${host}" "${ip}" "${bdf}" "${target_idx}"
  done

  config_json="$(build_replicated_bdev_json "${replicated_bdev}" "${client_ip}")"
  remote_run_fio_on_bdev "${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[0]}" \
    "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}" \
    "replicated_bdev" "replicated_bdev" "${replicated_bdev}" "${config_json}"

  cleanup_nvmf_targets
  trap - EXIT

  collect_nvmf_results
}

write_run_manifest() {
  cat >"${LOCAL_ITER_DIR}/run_manifest.meta" <<EOF
experiment_id=${EXPERIMENT_ID}
iteration_id=${ITERATION_ID}
mode=${MODE}
transport=${TRANSPORT}
fio_jobs=${FIO_JOBS[*]}
fio_workloads=${FIO_WORKLOADS[*]}
fio_iodepth=1
fio_runtime_sec=${FIO_RUNTIME_SEC}
fio_ramp_sec=${FIO_RAMP_SEC}
target_cpu_mask=${TARGET_CPU_MASK}
fio_cpu_set=${FIO_CPU_SET}
fio_extra_global=${FIO_EXTRA_GLOBAL}
formal_data_test=${FORMAL_DATA_TEST}
spdk_rdma_allowed_bdfs_primary=$(nofdb_revision_internal_rdma_bdf_for_alias "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}")
spdk_rdma_allowed_bdfs_targets=$(for alias in "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do nofdb_revision_internal_rdma_bdf_for_alias "${alias}"; done | paste -sd ' ' -)
client_hostaddr=$(nofdb_revision_internal_ip_for_alias "${NOFDB_REVISION_BDEV_GATE_PRIMARY_CLIENT_ALIAS}")
client_hostsvcid_base=${NOFDB_REVISION_NVMF_HOST_PORT_BASE}
run_nvme_lane=${RUN_NVME_LANE}
run_nvmf_baseline_lanes=${RUN_NVMF_BASELINE_LANES}
run_replicated_bdev=${RUN_REPLICATED_BDEV}
skip_nvmf_local=${SKIP_NVMF_LOCAL}
nvme_lane_alias=${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_ALIAS}
nvme_lane_bdf=${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_BDF}
nvmf_lane_aliases=${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[*]}
replicated_bdev_phase=$(if [[ "${RUN_REPLICATED_BDEV}" == "1" ]]; then echo RUN; else echo NOT_RUN_IN_THIS_MODE; fi)
EOF
}

echo "BDEV_PERFORMANCE_GATE iteration=${ITERATION_ID} mode=${MODE}"
echo "BDEV_PERFORMANCE_GATE phase=${MODE} nvme_lane=${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_ALIAS} nvmf_lane=${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[*]} run_nvme=${RUN_NVME_LANE} run_nvmf_baseline=${RUN_NVMF_BASELINE_LANES} run_replicated=${RUN_REPLICATED_BDEV} skip_nvmf_local=${SKIP_NVMF_LOCAL}"

if [[ "${RUN_NVME_LANE}" == "1" ]]; then
  remote_prepare_iteration_dir "${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_HOST}"
fi
for host in "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[@]}"; do
  remote_prepare_iteration_dir "${host}"
done

if [[ "${RUN_NVME_LANE}" == "1" ]]; then
  remote_check_fio_build "${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_ALIAS}" \
    "${NOFDB_REVISION_BDEV_GATE_NVME_BASELINE_HOST}" \
    "${RUN_REPLICATED_BDEV}"
fi
for idx in "${!NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[@]}"; do
  remote_check_fio_build "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_ALIASES[$idx]}" \
    "${NOFDB_REVISION_BDEV_GATE_NVMF_BASELINE_NODE_HOSTS[$idx]}" \
    "${RUN_REPLICATED_BDEV}"
done

for idx in "${!NOFDB_REVISION_BDEV_GATE_NODE_ALIASES[@]}"; do
  remote_preflight_rdma_device "${NOFDB_REVISION_BDEV_GATE_NODE_ALIASES[$idx]}" \
    "${NOFDB_REVISION_BDEV_GATE_NODE_HOSTS[$idx]}" \
    "${NOFDB_REVISION_BDEV_GATE_NODE_IPS[$idx]}"
done

nvme_rc=0
nvmf_rc=0
replicated_rc=0
if [[ "${RUN_NVME_LANE}" == "1" ]]; then
  run_nvme_baseline_lane &
  nvme_pid=$!
else
  nvme_pid=""
fi
if [[ "${RUN_NVMF_BASELINE_LANES}" == "1" ]]; then
  run_nvmf_baseline_lane &
  nvmf_pid=$!
else
  nvmf_pid=""
fi
if [[ "${RUN_REPLICATED_BDEV}" == "1" ]]; then
  run_replicated_bdev_lane &
  replicated_pid=$!
else
  replicated_pid=""
fi

if [[ -n "${nvme_pid}" ]]; then
  if ! wait "${nvme_pid}"; then
    nvme_rc=1
  fi
fi
if [[ -n "${nvmf_pid}" ]]; then
  if ! wait "${nvmf_pid}"; then
    nvmf_rc=1
  fi
fi
if [[ -n "${replicated_pid}" ]]; then
  if ! wait "${replicated_pid}"; then
    replicated_rc=1
  fi
fi

write_run_manifest

if [[ "${nvme_rc}" != "0" || "${nvmf_rc}" != "0" || "${replicated_rc}" != "0" ]]; then
  echo "BDEV_PERFORMANCE_GATE_FAIL iteration=${ITERATION_ID} nvme_rc=${nvme_rc} nvmf_rc=${nvmf_rc} replicated_rc=${replicated_rc}" >&2
  exit 1
fi

echo "BDEV_PERFORMANCE_GATE_PASS iteration=${ITERATION_ID} mode=${MODE}"
echo "BDEV_PERFORMANCE_GATE_RESULTS ${LOCAL_ITER_DIR}"

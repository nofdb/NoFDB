#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/setup/revision/config.cloudlab"

EXPERIMENT_ID="01_replicated_bdev_feasibility_validation"
ITERATION_ID="${1:-$(date +%Y%m%d)_r04_nvmf_rdma_smoke}"
TRANSPORT="${NOFDB_REVISION_NVMF_TRANSPORT}"
PORT="${NOFDB_REVISION_NVMF_PORT}"
NQN_BASE="nqn.2026-06.io.nofdb.revision.rdma"
CPU_MASK="0x1"
SPDK_COMMIT="$(git -C "${REPO_ROOT}/deps/spdk-nofdb" rev-parse HEAD 2>/dev/null || echo c4ae884)"

LOCAL_ITER_DIR="${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"
REMOTE_ITER_DIR="${NOFDB_REVISION_OUTPUT_ROOT}/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"

SPDK_CONFIGURE_FLAGS=(
  --disable-tests
  --disable-unit-tests
  --disable-apps
  --without-vhost
  --without-virtio
  --without-crypto
  --without-fio
  --with-rdma
  --without-fc
  --without-rbd
  --without-ocf
  --without-vfio-user
  --without-xnvme
  --without-uring
  --without-fuse
  --without-nvme-cuse
  --without-idxd
  --without-daos
  --without-ublk
  --without-sma
  --without-avahi
  --without-golang
)

rm -rf "${LOCAL_ITER_DIR}"
mkdir -p "${LOCAL_ITER_DIR}/raw/bootstrap" "${LOCAL_ITER_DIR}/raw/client" "${LOCAL_ITER_DIR}/raw/targets"

nofdb_revision_require_all_configured_test_ips
nofdb_revision_require_all_configured_data_bdfs
nofdb_revision_require_all_configured_internal_rdma_devs
nofdb_revision_require_nvmf_rdma_transport

STARTED_TARGET_ALIASES=()
STARTED_TARGET_HOSTS=()
STARTED_TARGET_BDFS=()

remote_for_host() {
  local host="$1"
  printf '%s@%s\n' "${NOFDB_REVISION_USER}" "$host"
}

copy_revision_config() {
  local host="$1"
  local remote
  remote="$(remote_for_host "$host")"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" \
    "mkdir -p '${NOFDB_REVISION_REMOTE_REPO}/setup/revision'"
  rsync -az "${REPO_ROOT}/setup/revision/" \
    "${remote}:${NOFDB_REVISION_REMOTE_REPO}/setup/revision/"
}

prepare_remote_iteration_dir() {
  local host="$1"
  local remote
  remote="$(remote_for_host "$host")"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" \
    "mkdir -p '${REMOTE_ITER_DIR}/raw/bootstrap' '${REMOTE_ITER_DIR}/raw/client' '${REMOTE_ITER_DIR}/raw/targets'"
}

remote_bootstrap_node() {
  local alias="$1"
  local host="$2"
  local expected_ip="$3"
  local data_bdf="$4"
  local internal_netdev
  local internal_rdma_dev
  local internal_rdma_bdf
  local remote
  remote="$(remote_for_host "$host")"
  internal_netdev="$(nofdb_revision_internal_netdev_for_alias "${alias}")"
  internal_rdma_dev="$(nofdb_revision_internal_rdma_dev_for_alias "${alias}")"
  internal_rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${alias}")"
  copy_revision_config "$host"

  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${expected_ip}' \
    '${data_bdf}' \
    '${NOFDB_REVISION_REMOTE_REPO}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${SPDK_COMMIT}' \
    '${NOFDB_REVISION_SPDK_HUGEMEM_MB}' \
    '${internal_netdev}' \
    '${internal_rdma_dev}' \
    '${internal_rdma_bdf}' \
    '${SPDK_CONFIGURE_FLAGS[*]}' \
    '${REMOTE_ITER_DIR}'" <<'REMOTE_BOOTSTRAP'
set -euo pipefail

alias="$1"
expected_ip="$2"
data_bdf="$3"
remote_repo="$4"
spdk_root="$5"
spdk_commit="$6"
hugemem_mb="$7"
internal_netdev="$8"
internal_rdma_dev="$9"
internal_rdma_bdf="${10}"
configure_flags="${11}"
iter_dir="${12}"
bootstrap_dir="${iter_dir}/raw/bootstrap/${alias}"
mkdir -p "${bootstrap_dir}"
detected_rdma_dev=""
rdma_link_status=0
rdma_dev_netdevs=""

log() {
  printf '[bootstrap %s] %s\n' "$alias" "$*"
}

detected_ips="$(ip -o -4 addr show 2>/dev/null | awk '{split($4,a,"/"); print a[1]}')"
if ! printf '%s\n' "${detected_ips}" | grep -Fxq "${expected_ip}"; then
  echo "expected internal IP ${expected_ip} not found on ${alias}" >&2
  exit 10
fi
if ! ip -o -4 addr show dev "${internal_netdev}" 2>/dev/null | awk '{split($4,a,"/"); print a[1]}' \
    | grep -Fxq "${expected_ip}"; then
  ip -br addr >&2
  echo "expected internal IP ${expected_ip} is not bound to ${internal_netdev} on ${alias}" >&2
  exit 10
fi

rdma link show >"${bootstrap_dir}/rdma_link.log" 2>&1 || rdma_link_status="$?"
for ib_path in /sys/class/infiniband/*; do
  [[ -e "${ib_path}" ]] || continue
  if [[ "$(basename "$(readlink -f "${ib_path}/device")")" == "${internal_rdma_bdf}" ]]; then
    detected_rdma_dev="$(basename "${ib_path}")"
    rdma_dev_netdevs="$(ls "${ib_path}/device/net" 2>/dev/null | tr '\n' ' ' || true)"
    break
  fi
done
if [[ -z "${detected_rdma_dev}" ]]; then
  ibv_devinfo -l >&2 || true
  echo "internal RDMA BDF ${internal_rdma_bdf} not found on ${alias}" >&2
  exit 12
fi
internal_rdma_dev="${detected_rdma_dev}"
ibv_devinfo -d "${internal_rdma_dev}" >"${bootstrap_dir}/ibv_devinfo_${internal_rdma_dev}.log" 2>&1 || true
if ! printf '%s\n' "${rdma_dev_netdevs}" | tr ' ' '\n' | grep -Fxq "${internal_netdev}"; then
  printf 'internal RDMA device %s is not mapped to %s on %s; netdevs=%s\n' \
    "${internal_rdma_dev}" "${internal_netdev}" "${alias}" "${rdma_dev_netdevs}" >&2
  exit 12
fi
if ! grep -Eq 'state:[[:space:]]+PORT_ACTIVE' "${bootstrap_dir}/ibv_devinfo_${internal_rdma_dev}.log"; then
  cat "${bootstrap_dir}/ibv_devinfo_${internal_rdma_dev}.log" >&2 || true
  echo "internal RDMA device ${internal_rdma_dev} is not verbs-active on ${alias}" >&2
  exit 12
fi
if [[ "${rdma_link_status}" == "0" ]] && grep -q "link ${internal_rdma_dev}/" "${bootstrap_dir}/rdma_link.log"; then
  if ! grep -q "link ${internal_rdma_dev}/.*state ACTIVE" "${bootstrap_dir}/rdma_link.log"; then
    cat "${bootstrap_dir}/rdma_link.log" >&2
    echo "internal RDMA link ${internal_rdma_dev} is not ACTIVE on ${alias}" >&2
    exit 12
  fi
  if ! grep -q "link ${internal_rdma_dev}/.*netdev ${internal_netdev}\\b" "${bootstrap_dir}/rdma_link.log"; then
    cat "${bootstrap_dir}/rdma_link.log" >&2
    echo "internal RDMA link ${internal_rdma_dev} is not mapped to ${internal_netdev} on ${alias}" >&2
    exit 12
  fi
fi

sudo DEBIAN_FRONTEND=noninteractive apt-get update -y >"${bootstrap_dir}/apt_update.log" 2>&1 || {
  cat "${bootstrap_dir}/apt_update.log" >&2
  exit 13
}
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y \
  git build-essential cmake ninja-build meson python3-pip fio \
  libaio-dev libssl-dev libjson-c-dev libcmocka-dev uuid-dev libnuma-dev \
  libiscsi-dev jq python3-pyelftools pciutils \
  rdma-core ibverbs-providers ibverbs-utils libibverbs-dev librdmacm-dev \
  >"${bootstrap_dir}/apt_install.log" 2>&1 || {
    cat "${bootstrap_dir}/apt_install.log" >&2
    exit 14
  }

sudo -H python3 -m pip install --upgrade meson ninja >"${bootstrap_dir}/pip_meson_ninja.log" 2>&1 || {
  cat "${bootstrap_dir}/pip_meson_ninja.log" >&2
  exit 15
}

if [[ ! -d "${spdk_root}" ]]; then
  echo "missing SPDK root ${spdk_root} on ${alias}; sync/bootstrap it before RDMA smoke" >&2
  exit 16
fi
if [[ "$(git -C "${spdk_root}" rev-parse HEAD 2>/dev/null || true)" != "${spdk_commit}" ]]; then
  echo "SPDK root commit mismatch on ${alias}: expected ${spdk_commit}, got $(git -C "${spdk_root}" rev-parse HEAD 2>/dev/null || echo unavailable)" >&2
  exit 17
fi
if [[ ! -d "${spdk_root}/dpdk/.git" && ! -f "${spdk_root}/dpdk/meson.build" ]]; then
  git -C "${spdk_root}" submodule update --init --recursive --depth 1 \
    >"${bootstrap_dir}/spdk_submodules.log" 2>&1 || {
      cat "${bootstrap_dir}/spdk_submodules.log" >&2
      exit 18
    }
fi
if [[ -e "${spdk_root}/dpdk/build-tmp" ]]; then
  rm -rf "${spdk_root}/dpdk/build-tmp"
fi

cd "${spdk_root}"
need_build="0"
build_marker="${spdk_root}/build/.nofdb_revision_spdk_commit"
if ! grep -q '^CONFIG_RDMA?=y' mk/config.mk 2>/dev/null; then
  need_build="1"
fi
if [[ ! -x "${spdk_root}/build/examples/nvmf" || ! -x "${spdk_root}/build/examples/bdevperf" ]]; then
  need_build="1"
fi
if [[ ! -f "${build_marker}" ]] || [[ "$(cat "${build_marker}" 2>/dev/null || true)" != "${spdk_commit}" ]]; then
  need_build="1"
fi

if [[ "${need_build}" == "1" ]]; then
  log "configuring SPDK with RDMA"
  ./configure ${configure_flags} >"${bootstrap_dir}/spdk_configure.log" 2>&1 || {
    cat "${bootstrap_dir}/spdk_configure.log" >&2
    exit 19
  }
  make clean >"${bootstrap_dir}/spdk_make_clean.log" 2>&1 || true
  log "building SPDK with RDMA"
  make -j"$(nproc)" >"${bootstrap_dir}/spdk_build.log" 2>&1 || {
    tail -n 200 "${bootstrap_dir}/spdk_build.log" >&2
    exit 20
  }
  printf '%s\n' "${spdk_commit}" >"${build_marker}"
fi

if ! grep -q '^CONFIG_RDMA?=y' mk/config.mk 2>/dev/null; then
  echo "SPDK CONFIG_RDMA is not enabled after build on ${alias}" >&2
  exit 21
fi
if [[ ! -x "${spdk_root}/build/examples/nvmf" || ! -x "${spdk_root}/build/examples/bdevperf" ]]; then
  echo "SPDK RDMA smoke binaries missing on ${alias}" >&2
  exit 22
fi

pages=$((hugemem_mb / 2))
sudo env CLEAR_HUGE=yes HUGE_EVEN_ALLOC=yes HUGEMEM="${hugemem_mb}" PCI_ALLOWED=none DEV_TYPE=NVME \
  "${spdk_root}/scripts/setup.sh" >"${bootstrap_dir}/hugepages_setup.log" 2>&1
{
  awk '/HugePages_Total|HugePages_Free|HugePages_Rsvd/ {print}' /proc/meminfo
  grep . /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages 2>/dev/null || true
} >>"${bootstrap_dir}/hugepages_setup.log"
actual_pages="$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
if [[ "${actual_pages}" != "${pages}" ]]; then
  cat "${bootstrap_dir}/hugepages_setup.log" >&2
  echo "hugepage normalization failed on ${alias}: expected ${pages}, got ${actual_pages}" >&2
  exit 23
fi

{
  printf 'node_alias=%s\n' "${alias}"
  printf 'expected_internal_ip=%s\n' "${expected_ip}"
  printf 'data_bdf=%s\n' "${data_bdf}"
  printf 'spdk_root=%s\n' "${spdk_root}"
  printf 'spdk_commit=%s\n' "$(git -C "${spdk_root}" rev-parse HEAD)"
  printf 'spdk_build_marker=%s\n' "$(cat "${build_marker}" 2>/dev/null || echo missing)"
  printf 'spdk_describe=%s\n' "$(git -C "${spdk_root}" describe --always --dirty 2>/dev/null || echo unavailable)"
  printf 'configure_flags=%s\n' "${configure_flags}"
  printf 'config_rdma=%s\n' "$(grep '^CONFIG_RDMA' mk/config.mk | paste -sd ';' -)"
  printf 'transport=%s\n' 'RDMA'
  printf 'internal_netdev=%s\n' "${internal_netdev}"
  printf 'internal_rdma_dev=%s\n' "${internal_rdma_dev}"
  printf 'internal_rdma_bdf=%s\n' "${internal_rdma_bdf}"
  printf 'internal_rdma_dev_netdevs=%s\n' "${rdma_dev_netdevs}"
  printf 'rdma_link_status=%s\n' "${rdma_link_status}"
  printf 'rdma_validation=%s\n' 'bdf_sysfs_netdev_and_ibv_devinfo'
  printf 'spdk_rdma_allowed_bdfs=%s\n' "${internal_rdma_bdf}"
  printf 'hugepages_total=%s\n' "$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
  printf 'hugepages_free=%s\n' "$(awk '/HugePages_Free/ {print $2}' /proc/meminfo)"
  printf 'formal_data_test=%s\n' 'NO'
} >"${bootstrap_dir}/bootstrap.meta"

echo "BOOTSTRAP_READY alias=${alias} rdma=enabled spdk=$(git -C "${spdk_root}" describe --always --dirty 2>/dev/null || echo unavailable)"
REMOTE_BOOTSTRAP
}

remote_start_target() {
  local alias="$1"
  local host="$2"
  local ip="$3"
  local data_bdf="$4"
  local idx="$5"
  local nqn="${NQN_BASE}:${alias}"
  local rdma_bdf
  local remote
  rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${alias}")"
  remote="$(remote_for_host "$host")"

  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${ip}' \
    '${data_bdf}' \
    '${idx}' \
    '${REMOTE_ITER_DIR}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${NOFDB_REVISION_SPDK_HUGEMEM_MB}' \
    '${TRANSPORT}' \
    '${PORT}' \
    '${nqn}' \
    '${CPU_MASK}' \
    '${rdma_bdf}'" <<'REMOTE_TARGET'
set -euo pipefail

alias="$1"
target_ip="$2"
data_bdf="$3"
idx="$4"
iter_dir="$5"
spdk_root="$6"
hugemem_mb="$7"
transport="$8"
port="$9"
nqn="${10}"
cpu_mask="${11}"
rdma_bdf="${12}"
sock="/var/tmp/nofdb_revision_${alias}_rdma.sock"
target_dir="${iter_dir}/raw/targets/${alias}"
mkdir -p "${target_dir}"

cd "${spdk_root}"

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT >/dev/null 2>&1 || true
sudo pkill -f "${spdk_root}/build/examples/nvmf.*${sock}" >/dev/null 2>&1 || true
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${target_dir}/setup_reset_before.log" 2>&1 || true
sleep 2

if ! lspci -D -s "${data_bdf}" >"${target_dir}/target_lspci.log" 2>&1; then
  cat "${target_dir}/target_lspci.log" >&2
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
  "${spdk_root}/scripts/setup.sh" >"${target_dir}/setup_bind.log" 2>&1
{
  awk '/HugePages_Total|HugePages_Free|HugePages_Rsvd/ {print}' /proc/meminfo
  grep . /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages 2>/dev/null || true
} >"${target_dir}/hugepages_setup.log"
actual_pages="$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
if [[ "${actual_pages}" != "${pages}" ]]; then
  cat "${target_dir}/hugepages_setup.log" >&2
  echo "hugepage normalization failed on ${alias}: expected ${pages}, got ${actual_pages}" >&2
  exit 34
fi

sudo "${spdk_root}/scripts/setup.sh" status >"${target_dir}/setup_status.log" 2>&1 || true
if ! grep -F "${data_bdf}" "${target_dir}/setup_status.log" | grep -Eq 'vfio-pci|uio_pci_generic'; then
  cat "${target_dir}/setup_status.log" >&2
  echo "SPDK did not bind expected BDF ${data_bdf}" >&2
  exit 32
fi

sudo env SPDK_RDMA_ALLOWED_BDFS="${rdma_bdf}" \
  LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
  "${spdk_root}/build/examples/nvmf" -m "${cpu_mask}" -r "${sock}" \
  >"${target_dir}/nvmf_tgt.log" 2>&1 &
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
  exit 33
fi

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_transport -t "${transport}" \
  -u 8192 -n 1024 >"${target_dir}/create_transport.log" 2>&1
nvme_ctlr="$(sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" bdev_nvme_attach_controller \
  -b "Nvme${idx}" -t PCIe -a "${data_bdf}" 2>&1 | tee "${target_dir}/attach_controller.log" | tail -n 1)"
sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" nvmf_create_subsystem "${nqn}" \
  -a -s "RDM${idx}000000000001" -d "NoFDB Revision RDMA ${alias}" >"${target_dir}/create_subsystem.log" 2>&1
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
  printf 'target_devices=%s\n' "${target_devices}"
  printf 'pid=%s\n' "${pid}"
  printf 'spdk_rdma_allowed_bdfs=%s\n' "${rdma_bdf}"
  printf 'hugepages_total=%s\n' "$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
  printf 'formal_data_test=%s\n' 'NO'
} >"${target_dir}/target.meta"

echo "TARGET_READY alias=${alias} ip=${target_ip} nqn=${nqn} bdev=${nvme_ctlr} data_bdf=${data_bdf}"
REMOTE_TARGET
}

remote_client_smoke() {
  local target_alias="$1"
  local target_ip="$2"
  local idx="$3"
  local nqn="${NQN_BASE}:${target_alias}"
  local remote
  remote="$(remote_for_host "${NOFDB_REVISION_CLIENT_HOST}")"
  local bdev_name="Nvmf${idx}n1"
  local client_ip="${NOFDB_REVISION_CLIENT_IP}"
  local client_rdma_bdf
  local client_hostsvcid
  client_rdma_bdf="$(nofdb_revision_internal_rdma_bdf_for_alias "${NOFDB_REVISION_CLIENT_ALIAS}")"
  client_hostsvcid="$((NOFDB_REVISION_NVMF_HOST_PORT_BASE + idx))"

  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${target_alias}' \
    '${target_ip}' \
    '${idx}' \
    '${REMOTE_ITER_DIR}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${NOFDB_REVISION_SPDK_HUGEMEM_MB}' \
    '${TRANSPORT}' \
    '${PORT}' \
    '${nqn}' \
    '${CPU_MASK}' \
    '${client_ip}' \
    '${client_rdma_bdf}' \
    '${client_hostsvcid}'" <<'REMOTE_CLIENT'
set -euo pipefail

target_alias="$1"
target_ip="$2"
idx="$3"
iter_dir="$4"
spdk_root="$5"
hugemem_mb="$6"
transport="$7"
port="$8"
nqn="$9"
cpu_mask="${10}"
client_ip="${11}"
client_rdma_bdf="${12}"
client_hostsvcid="${13}"
client_dir="${iter_dir}/raw/client/${target_alias}"
mkdir -p "${client_dir}"
config="${client_dir}/bdevperf_nvmf_rdma.json"
bdev_name="Nvmf${idx}n1"

pages=$((hugemem_mb / 2))
current_pages="$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
if [[ "${current_pages:-0}" -lt "${pages}" ]]; then
  if ps -eo args | grep -Eq '[b]uild/examples/nvmf|[b]devperf|[s]pdk_tgt|[f]io'; then
    echo "cannot allocate client hugepages while an SPDK/fio process is running" >&2
    ps -eo pid,args | grep -E '[b]uild/examples/nvmf|[b]devperf|[s]pdk_tgt|[f]io' >&2 || true
    exit 44
  fi
  sudo env CLEAR_HUGE=yes HUGE_EVEN_ALLOC=yes HUGEMEM="${hugemem_mb}" PCI_ALLOWED=none DEV_TYPE=NVME \
    "${spdk_root}/scripts/setup.sh" >"${client_dir}/hugepages_setup.log" 2>&1
else
  {
    echo "INFO: existing HugePages_Total=${current_pages} satisfies required pages=${pages}"
  } >"${client_dir}/hugepages_setup.log"
fi
{
  awk '/HugePages_Total|HugePages_Free|HugePages_Rsvd/ {print}' /proc/meminfo
  grep . /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages 2>/dev/null || true
} >>"${client_dir}/hugepages_setup.log"

cat >"${config}" <<JSON
{
  "subsystems": [
    {
      "subsystem": "bdev",
      "config": [
        {
          "method": "bdev_nvme_attach_controller",
          "params": {
            "name": "Nvmf${idx}",
            "trtype": "${transport}",
            "adrfam": "IPv4",
            "traddr": "${target_ip}",
            "trsvcid": "${port}",
            "subnqn": "${nqn}",
            "hostaddr": "${client_ip}",
            "hostsvcid": "${client_hostsvcid}"
          }
        }
      ]
    }
  ]
}
JSON

sudo env SPDK_RDMA_ALLOWED_BDFS="${client_rdma_bdf}" \
  LD_LIBRARY_PATH="${spdk_root}/build/lib:${spdk_root}/dpdk/build/lib:${spdk_root}/dpdk/build-tmp/lib:/usr/local/lib:${LD_LIBRARY_PATH:-}" \
  "${spdk_root}/build/examples/bdevperf" --no-pci -m "${cpu_mask}" -c "${config}" \
  -q 1 -o 4096 -w read -t 1 -T "${bdev_name}" -S 1 \
  >"${client_dir}/bdevperf_read.log" 2>&1

{
  printf 'target_alias=%s\n' "${target_alias}"
  printf 'target_ip=%s\n' "${target_ip}"
  printf 'transport=%s\n' "${transport}"
  printf 'port=%s\n' "${port}"
  printf 'nqn=%s\n' "${nqn}"
  printf 'bdev_name=%s\n' "${bdev_name}"
  printf 'client_internal_ip=%s\n' "${client_ip}"
  printf 'client_hostsvcid=%s\n' "${client_hostsvcid}"
  printf 'spdk_rdma_allowed_bdfs=%s\n' "${client_rdma_bdf}"
  printf 'workload=%s\n' 'read'
  printf 'iodepth=%s\n' '1'
  printf 'runtime_sec=%s\n' '1'
  printf 'formal_data_test=%s\n' 'NO'
  printf 'hugepages_total=%s\n' "$(awk '/HugePages_Total/ {print $2}' /proc/meminfo)"
} >"${client_dir}/client_smoke.meta"

echo "CLIENT_SMOKE_PASS target=${target_alias} bdev=${bdev_name} transport=${transport}"
REMOTE_CLIENT
}

remote_stop_target() {
  local alias="$1"
  local host="$2"
  local data_bdf="$3"
  local remote
  remote="$(remote_for_host "$host")"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${REMOTE_ITER_DIR}' \
    '${NOFDB_REVISION_SPDK_ROOT}' \
    '${data_bdf}'" <<'REMOTE_STOP'
set -euo pipefail
alias="$1"
iter_dir="$2"
spdk_root="$3"
data_bdf="$4"
sock="/var/tmp/nofdb_revision_${alias}_rdma.sock"
target_dir="${iter_dir}/raw/targets/${alias}"
mkdir -p "${target_dir}"

sudo "${spdk_root}/scripts/rpc.py" -s "${sock}" spdk_kill_instance SIGINT \
  >"${target_dir}/stop_rpc.log" 2>&1 || true
sudo pkill -f "${spdk_root}/build/examples/nvmf.*${sock}" >/dev/null 2>&1 || true
sleep 2
sudo env PCI_ALLOWED="${data_bdf}" DEV_TYPE=NVME "${spdk_root}/scripts/setup.sh" reset \
  >"${target_dir}/setup_reset_after.log" 2>&1 || true
echo "TARGET_STOPPED alias=${alias} data_bdf=${data_bdf}"
REMOTE_STOP
}

cleanup_started_targets() {
  local idx
  for idx in "${!STARTED_TARGET_ALIASES[@]}"; do
    remote_stop_target "${STARTED_TARGET_ALIASES[$idx]}" \
      "${STARTED_TARGET_HOSTS[$idx]}" \
      "${STARTED_TARGET_BDFS[$idx]}" || true
  done
}

collect_remote_results() {
  local host="$1"
  local remote
  remote="$(remote_for_host "$host")"
  rsync -az "${remote}:${REMOTE_ITER_DIR}/" "${LOCAL_ITER_DIR}/" || true
}

echo "NVMF_RDMA_SMOKE iteration=${ITERATION_ID} transport=${TRANSPORT}"
echo "NVMF_RDMA_SMOKE note=not_formal_performance_data"

prepare_remote_iteration_dir "${NOFDB_REVISION_CLIENT_HOST}"
for host in "${NOFDB_REVISION_REPLICA_HOSTS[@]}"; do
  prepare_remote_iteration_dir "${host}"
done

remote_bootstrap_node "${NOFDB_REVISION_CLIENT_ALIAS}" \
  "${NOFDB_REVISION_CLIENT_HOST}" \
  "${NOFDB_REVISION_CLIENT_IP}" \
  "${NOFDB_REVISION_CLIENT_DATA_BDF}"

for idx in "${!NOFDB_REVISION_REPLICA_ALIASES[@]}"; do
  remote_bootstrap_node "${NOFDB_REVISION_REPLICA_ALIASES[$idx]}" \
    "${NOFDB_REVISION_REPLICA_HOSTS[$idx]}" \
    "${NOFDB_REVISION_REPLICA_IPS[$idx]}" \
    "${NOFDB_REVISION_REPLICA_DATA_BDFS[$idx]}"
done

trap cleanup_started_targets EXIT

for idx in "${!NOFDB_REVISION_REPLICA_ALIASES[@]}"; do
  target_idx=$((idx + 1))
  nofdb_revision_require_node_data_bdf "nvmf_rdma_target" \
    "${NOFDB_REVISION_REPLICA_ALIASES[$idx]}" \
    "${NOFDB_REVISION_REPLICA_DATA_BDFS[$idx]}"
  remote_start_target "${NOFDB_REVISION_REPLICA_ALIASES[$idx]}" \
    "${NOFDB_REVISION_REPLICA_HOSTS[$idx]}" \
    "${NOFDB_REVISION_REPLICA_IPS[$idx]}" \
    "${NOFDB_REVISION_REPLICA_DATA_BDFS[$idx]}" \
    "${target_idx}"
  STARTED_TARGET_ALIASES+=("${NOFDB_REVISION_REPLICA_ALIASES[$idx]}")
  STARTED_TARGET_HOSTS+=("${NOFDB_REVISION_REPLICA_HOSTS[$idx]}")
  STARTED_TARGET_BDFS+=("${NOFDB_REVISION_REPLICA_DATA_BDFS[$idx]}")
done

smoke_rc=0
for idx in "${!STARTED_TARGET_ALIASES[@]}"; do
  target_idx=$((idx + 1))
  if ! remote_client_smoke "${STARTED_TARGET_ALIASES[$idx]}" \
    "${NOFDB_REVISION_REPLICA_IPS[$idx]}" \
    "${target_idx}"; then
    smoke_rc=1
  fi
done

cleanup_started_targets
trap - EXIT

collect_remote_results "${NOFDB_REVISION_CLIENT_HOST}"
for host in "${NOFDB_REVISION_REPLICA_HOSTS[@]}"; do
  collect_remote_results "${host}"
done

if [[ "${smoke_rc}" != "0" ]]; then
  echo "NVMF_RDMA_SMOKE_FAIL iteration=${ITERATION_ID}" >&2
  exit "${smoke_rc}"
fi

echo "NVMF_RDMA_SMOKE_PASS iteration=${ITERATION_ID}"
echo "NVMF_RDMA_SMOKE_RESULTS ${LOCAL_ITER_DIR}"

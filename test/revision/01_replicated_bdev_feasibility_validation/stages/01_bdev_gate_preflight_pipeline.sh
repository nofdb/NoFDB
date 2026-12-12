#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../../../.." && pwd)"

source "${REPO_ROOT}/setup/revision/config.cloudlab"

EXPERIMENT_ID="01_replicated_bdev_feasibility_validation"
ITERATION_ID="${1:-$(date +%Y%m%d)_r01_bdev_gate_preflight}"

LOCAL_ITER_DIR="${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"
REMOTE_ITER_DIR="${NOFDB_REVISION_OUTPUT_ROOT}/${EXPERIMENT_ID}/iterations/${ITERATION_ID}"

mkdir -p "${LOCAL_ITER_DIR}/raw/preflight"

nofdb_revision_require_all_configured_test_ips
nofdb_revision_require_all_configured_data_bdfs
nofdb_revision_require_nvmf_rdma_transport

echo "PRECHECK iteration=${ITERATION_ID}"
echo "PRECHECK local_data=${LOCAL_ITER_DIR}"
echo "PRECHECK remote_data=${REMOTE_ITER_DIR}"

for idx in "${!NOFDB_REVISION_ACTIVE_NODE_ALIASES[@]}"; do
  alias="${NOFDB_REVISION_ACTIVE_NODE_ALIASES[$idx]}"
  manifest_node="${NOFDB_REVISION_ACTIVE_NODE_NAMES[$idx]}"
  host="${NOFDB_REVISION_ACTIVE_NODE_LOGIN_HOSTS[$idx]}"
  expected_ip="${NOFDB_REVISION_ACTIVE_NODE_INTERNAL_IPS[$idx]}"
  data_bdf="${NOFDB_REVISION_ACTIVE_NODE_DATA_BDFS[$idx]}"
  remote="${NOFDB_REVISION_USER}@${host}"

  nofdb_revision_require_node_data_bdf "bdev_gate_preflight" "${alias}" "${data_bdf}"

  echo "PRECHECK collect alias=${alias} host=${host} data_bdf=${data_bdf}"
  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" \
    "mkdir -p '${NOFDB_REVISION_REMOTE_REPO}/setup/revision' '${REMOTE_ITER_DIR}/raw/preflight'"
  rsync -az "${REPO_ROOT}/setup/revision/" \
    "${remote}:${NOFDB_REVISION_REMOTE_REPO}/setup/revision/"

  ssh ${NOFDB_REVISION_SSH_OPTS:-} "${remote}" "bash -s -- \
    '${alias}' \
    '${manifest_node}' \
    '${expected_ip}' \
    '${REMOTE_ITER_DIR}' \
    '${data_bdf}' \
    '${NOFDB_REVISION_SPDK_HUGEMEM_MB}' \
    '${NOFDB_REVISION_REMOTE_REPO}' \
    '${NOFDB_REVISION_SPDK_ROOT}'" <<'REMOTE_PREFLIGHT'
set -u

alias="$1"
manifest_node="$2"
expected_ip="$3"
iter_dir="$4"
target_bdf="$5"
hugemem_mb="$6"
remote_repo="$7"
spdk_root="$8"

raw_dir="${iter_dir}/raw/preflight"
mkdir -p "${raw_dir}"
out="${raw_dir}/${alias}.env"

detected_ips="$(ip -o -4 addr show 2>/dev/null | awk '{split($4,a,"/"); print a[1]}' | grep '^192\.168\.1\.' | paste -sd ';' - || true)"
internal_ip_status="FAIL"
if printf '%s\n' "${detected_ips}" | tr ';' '\n' | grep -Fxq "${expected_ip}"; then
  internal_ip_status="PASS"
fi

target_bdf_line=""
target_bdf_status="FAIL"
target_bdf_safe_status="FAIL"
target_block_devices=""
target_mounts=""
root_source="$(findmnt -n -o SOURCE / 2>/dev/null || true)"
if command -v lspci >/dev/null 2>&1; then
  target_bdf_line="$(lspci -D -s "${target_bdf}" 2>/dev/null || true)"
  if [[ -n "${target_bdf_line}" ]]; then
    target_bdf_status="PASS"
  fi
fi

if [[ -e "/sys/bus/pci/devices/${target_bdf}" ]]; then
  target_bdf_safe_status="PASS"
  for ns_path in /sys/bus/pci/devices/"${target_bdf}"/nvme/nvme*/nvme*n1; do
    [[ -e "${ns_path}" ]] || continue
    dev="$(basename "${ns_path}")"
    target_block_devices="${target_block_devices}${target_block_devices:+;} /dev/${dev}"
    if [[ "${root_source}" == /dev/"${dev}"* ]]; then
      target_bdf_safe_status="FAIL_ROOT_DEVICE"
    fi
    dev_mounts="$(lsblk -nrpo MOUNTPOINT "/dev/${dev}" 2>/dev/null | awk 'NF' | paste -sd ';' - || true)"
    if [[ -n "${dev_mounts}" ]]; then
      target_mounts="${target_mounts}${target_mounts:+;} ${dev_mounts}"
      if [[ "${target_bdf_safe_status}" == "PASS" ]]; then
        target_bdf_safe_status="FAIL_MOUNTED_DEVICE"
      fi
    fi
  done
fi
[[ -n "${target_block_devices}" ]] || target_block_devices="none_or_bound"
[[ -n "${target_mounts}" ]] || target_mounts="none"

nvme_inventory="unavailable"
if command -v lspci >/dev/null 2>&1; then
  nvme_inventory="$(lspci -D 2>/dev/null | grep -Ei 'Non-Volatile|NVMe' | tr ',' ';' | paste -sd '|' - || true)"
  [[ -n "${nvme_inventory}" ]] || nvme_inventory="none"
fi

block_inventory="$(lsblk -dn -o NAME,TYPE,SIZE,MODEL 2>/dev/null | tr ',' ';' | tr -s ' ' '_' | paste -sd '|' - || true)"
[[ -n "${block_inventory}" ]] || block_inventory="unavailable"

hugepages_total="$(awk '/HugePages_Total/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)"
hugepages_free="$(awk '/HugePages_Free/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)"
hugepages_rsvd="$(awk '/HugePages_Rsvd/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)"
hugepages_status="FAIL"
if [[ "${hugepages_total:-0}" =~ ^[0-9]+$ ]] && [[ "${hugepages_total:-0}" -gt 0 ]]; then
  hugepages_status="PASS"
fi

spdk_root_exists="FAIL"
if [[ -d "${spdk_root}" ]]; then
  spdk_root_exists="PASS"
fi
spdk_git="$(git -C "${spdk_root}" describe --always --dirty 2>/dev/null || echo unavailable)"

meson_version="$(meson --version 2>/dev/null || echo unavailable)"
ninja_version="$(ninja --version 2>/dev/null || echo unavailable)"
pyelftools_status="$(python3 -c 'import elftools' >/dev/null 2>&1 && echo PASS || echo FAIL)"

stale_dpdk_build_status="PASS"
if [[ -e "${spdk_root}/dpdk/build-tmp" ]]; then
  stale_dpdk_build_status="WARN_BUILD_TMP_EXISTS"
fi

setup_config_status="FAIL"
if [[ -f "${remote_repo}/setup/revision/config.cloudlab" ]]; then
  setup_config_status="PASS"
fi

{
  printf 'experiment_id=%s\n' '01_replicated_bdev_feasibility_validation'
  printf 'iteration_id=%s\n' "$(basename "${iter_dir}")"
  printf 'node_alias=%s\n' "${alias}"
  printf 'manifest_node=%s\n' "${manifest_node}"
  printf 'hostname=%s\n' "$(hostname)"
  printf 'timestamp=%s\n' "$(date -Is)"
  printf 'expected_internal_ip=%s\n' "${expected_ip}"
  printf 'detected_internal_ips=%s\n' "${detected_ips}"
  printf 'internal_ip_status=%s\n' "${internal_ip_status}"
  printf 'target_bdf=%s\n' "${target_bdf}"
  printf 'target_bdf_status=%s\n' "${target_bdf_status}"
  printf 'target_bdf_safe_status=%s\n' "${target_bdf_safe_status}"
  printf 'target_bdf_line=%s\n' "${target_bdf_line}"
  printf 'target_block_devices=%s\n' "${target_block_devices}"
  printf 'target_mounts=%s\n' "${target_mounts}"
  printf 'root_source=%s\n' "${root_source}"
  printf 'nvme_inventory=%s\n' "${nvme_inventory}"
  printf 'block_inventory=%s\n' "${block_inventory}"
  printf 'hugemem_mb=%s\n' "${hugemem_mb}"
  printf 'hugepages_total=%s\n' "${hugepages_total}"
  printf 'hugepages_free=%s\n' "${hugepages_free}"
  printf 'hugepages_rsvd=%s\n' "${hugepages_rsvd}"
  printf 'hugepages_status=%s\n' "${hugepages_status}"
  printf 'spdk_root=%s\n' "${spdk_root}"
  printf 'spdk_root_exists=%s\n' "${spdk_root_exists}"
  printf 'spdk_git=%s\n' "${spdk_git}"
  printf 'meson_version=%s\n' "${meson_version}"
  printf 'ninja_version=%s\n' "${ninja_version}"
  printf 'pyelftools_status=%s\n' "${pyelftools_status}"
  printf 'stale_dpdk_build_status=%s\n' "${stale_dpdk_build_status}"
  printf 'setup_config_status=%s\n' "${setup_config_status}"
  printf 'formal_data_test=%s\n' 'NO'
} > "${out}"
REMOTE_PREFLIGHT

  rsync -az "${remote}:${REMOTE_ITER_DIR}/raw/preflight/${alias}.env" \
    "${LOCAL_ITER_DIR}/raw/preflight/"
done

python3 "${REPO_ROOT}/test/revision/${EXPERIMENT_ID}/tools/normalize_preflight_pipeline.py" \
  --repo-root "${REPO_ROOT}" \
  --experiment-id "${EXPERIMENT_ID}" \
  --iteration-id "${ITERATION_ID}"

python3 "${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/scripts/plot_preflight_pipeline.py" \
  --repo-root "${REPO_ROOT}" \
  --experiment-id "${EXPERIMENT_ID}"

echo "PRECHECK normalized=${LOCAL_ITER_DIR}/normalized/preflight_node_status.csv"
echo "PRECHECK metrics=${LOCAL_ITER_DIR}/metrics/preflight_pipeline_metrics.csv"
echo "PRECHECK paper_current=${REPO_ROOT}/data/revision/${EXPERIMENT_ID}/paper_current/preflight_pipeline_check.csv"
echo "PRECHECK figure=${REPO_ROOT}/plot/revision/${EXPERIMENT_ID}/paper_current/figures/preflight_pipeline_check.pdf"

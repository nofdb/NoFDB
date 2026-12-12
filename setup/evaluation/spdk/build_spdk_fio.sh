#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=spdk_common.sh
source "$SCRIPT_DIR/spdk_common.sh"

BASE_DIR="${NOFDB_EVAL_SETUP_BASE:-/users/cooliang/setups}"
NOFDB_REPO="$(nofdb_spdk_repo_root)"
SPDK_ROOT="$(nofdb_spdk_root)"
FIO_ROOT="${NOFDB_EVAL_FIO_ROOT:-${BASE_DIR}/fio-fio-3.37}"
FIO_ARCHIVE="${BASE_DIR}/fio-fio-3.37.zip"
LOG_DIR="${BASE_DIR}/nofdb_eval_build_logs"

FIO_URL="${NOFDB_EVAL_FIO_ARCHIVE_URL:-https://github.com/axboe/fio/archive/refs/tags/fio-3.37.zip}"
SPDK_REPO_URL="${NOFDB_EVAL_SPDK_REPO_URL:-https://github.com/nofdb/spdk-nofdb.git}"
SPDK_REF="${NOFDB_EVAL_SPDK_REF:-nofdb-v24.05}"

mkdir -p "$BASE_DIR" "$LOG_DIR"
exec > >(tee -a "$LOG_DIR/build_spdk_fio.$(hostname -s).log") 2>&1

echo "[build] host=$(hostname -s) base=$BASE_DIR"
export DEBIAN_FRONTEND=noninteractive
sudo -n true

sudo apt-get update -qq
sudo apt-get install -y -qq \
  autoconf automake bc build-essential curl fio git jq libaio-dev \
  libibverbs-dev libnuma-dev librdmacm-dev libssl-dev libtool lsof \
  meson nasm ninja-build nvme-cli pkg-config python3 python3-pip rdma-core \
  targetcli-fb unzip uuid-dev >/dev/null
sudo python3 -m pip install --upgrade --ignore-installed 'meson>=0.58' ninja >/dev/null
export PATH="/usr/local/bin:$PATH"
hash -r
echo "[build] meson=$(command -v meson) $(meson --version)"

if [[ ! -d "$SPDK_ROOT" ]]; then
  echo "[build] cloning SPDK source $SPDK_REPO_URL into $SPDK_ROOT"
  mkdir -p "$(dirname "$SPDK_ROOT")"
  git clone "$SPDK_REPO_URL" "$SPDK_ROOT"
  git -C "$SPDK_ROOT" checkout "$SPDK_REF"
fi

if [[ -d "$NOFDB_REPO/.git" && ! -d "$SPDK_ROOT" ]]; then
  echo "[build] ensuring SPDK submodules are initialized"
  git -C "$NOFDB_REPO" submodule update --init deps/spdk-nofdb
elif [[ -d "$NOFDB_REPO/.git" && ( -d "$SPDK_ROOT/.git" || -f "$SPDK_ROOT/.git" ) ]]; then
  echo "[build] ensuring SPDK submodule checkout is initialized"
  git -C "$NOFDB_REPO" submodule update --init deps/spdk-nofdb
elif [[ -d "$NOFDB_REPO/.git" ]]; then
  echo "[build] existing non-git SPDK root detected; skipping parent submodule update"
fi

nofdb_spdk_require_root "$SPDK_ROOT"

if [[ -d "$SPDK_ROOT/.git" || -f "$SPDK_ROOT/.git" ]]; then
  echo "[build] ensuring SPDK internal submodules are initialized"
  git -C "$SPDK_ROOT" submodule update --init --recursive
else
  echo "[build] existing non-git SPDK root detected; assuming internal submodules were provisioned"
fi

if [[ ! -x "$FIO_ROOT/fio" ]]; then
  echo "[build] downloading fio archive"
  tmp_archive="${FIO_ARCHIVE}.tmp"
  curl -L --fail --retry 3 --connect-timeout 20 -o "$tmp_archive" "$FIO_URL"
  mv "$tmp_archive" "$FIO_ARCHIVE"
  unzip -q "$FIO_ARCHIVE" -d "$BASE_DIR"
  if [[ ! -d "$FIO_ROOT" ]]; then
    extracted="$(find "$BASE_DIR" -maxdepth 1 -type d -name 'fio-*' | sort | tail -n 1)"
    [[ -n "$extracted" ]] || { echo "[build] fio archive did not create a fio directory"; exit 3; }
    mv "$extracted" "$FIO_ROOT"
  fi
  echo "[build] building fio at $FIO_ROOT"
  cd "$FIO_ROOT"
  ./configure
  make -j"$(nproc)"
fi

spdk_required_outputs=(
  "$SPDK_ROOT/build/examples/nvmf"
  "$SPDK_ROOT/build/bin/spdk_nvme_perf"
  "$SPDK_ROOT/build/fio/spdk_nvme"
  "$SPDK_ROOT/build/fio/spdk_bdev"
  "$SPDK_ROOT/build/lib/pkgconfig/spdk_nvme.pc"
  "$SPDK_ROOT/build/lib/pkgconfig/spdk_env_dpdk.pc"
  "$SPDK_ROOT/build/lib/pkgconfig/spdk_syslibs.pc"
)

spdk_missing_required=0
for required_output in "${spdk_required_outputs[@]}"; do
  [[ -e "$required_output" ]] || spdk_missing_required=1
done

if [[ "$spdk_missing_required" -eq 1 ]]; then
  echo "[build] building SPDK at $SPDK_ROOT"
  cd "$SPDK_ROOT"
  sudo ./scripts/pkgdep.sh -r

  echo "[build] configuring SPDK"
  rm -rf "$SPDK_ROOT/dpdk/build-tmp"
  # SPDK v24.05 owns bundled ISA-L, ISA-L crypto, and DPDK builds. Do not
  # install those submodule libraries into /usr or /usr/local from this helper.
  ./configure --with-rdma --with-shared --with-fio="$FIO_ROOT" --disable-tests --disable-unit-tests
  make -j"$(nproc)"
fi

for required_output in "${spdk_required_outputs[@]}"; do
  [[ -e "$required_output" ]] || {
    echo "[build] missing required SPDK output: $required_output"
    exit 4
  }
done

echo "[build] done spdk_nvmf=$SPDK_ROOT/build/examples/nvmf spdk_nvme_perf=$SPDK_ROOT/build/bin/spdk_nvme_perf spdk_fio_engine=$SPDK_ROOT/build/fio/spdk_nvme fio=$FIO_ROOT/fio"

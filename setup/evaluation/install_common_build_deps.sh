#!/usr/bin/env bash

set -euo pipefail

BASE_DIR="${NOFDB_EVAL_SETUP_BASE:-/users/cooliang/setups}"
LOG_DIR="${BASE_DIR}/nofdb_eval_build_logs"
mkdir -p "$LOG_DIR"
exec > >(tee -a "$LOG_DIR/install_common_build_deps.$(hostname -s).log") 2>&1

echo "[build-deps] host=$(hostname -s) start=$(date -Is 2>/dev/null || date)"
export DEBIAN_FRONTEND=noninteractive
sudo -n true

sudo apt-get update -qq
sudo apt-get install -y -qq \
  build-essential \
  cmake \
  git \
  libaio-dev \
  libbz2-dev \
  libevent-dev \
  libgflags-dev \
  libgoogle-glog-dev \
  libibverbs-dev \
  libleveldb-dev \
  liblz4-dev \
  libnuma-dev \
  libprotobuf-dev \
  libprotoc-dev \
  librdmacm-dev \
  libsnappy-dev \
  libssl-dev \
  libtbb-dev \
  libzstd-dev \
  pkg-config \
  protobuf-compiler \
  zlib1g-dev >/dev/null

echo "[build-deps] done cmake=$(command -v cmake) $(cmake --version | head -n 1)"

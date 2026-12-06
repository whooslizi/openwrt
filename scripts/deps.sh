#!/bin/bash
# Install OpenWrt host build dependencies on Ubuntu/Debian (root or sudo).
set -euo pipefail

SUDO=""
[ "$(id -u)" = 0 ] || SUDO="sudo"

export DEBIAN_FRONTEND=noninteractive
$SUDO apt-get update -qq
$SUDO apt-get install -y -qq --no-install-recommends \
  build-essential clang flex bison g++ gawk gcc gettext git \
  libncurses-dev libssl-dev libelf-dev zlib1g-dev \
  python3 python3-dev python3-setuptools \
  rsync swig unzip zstd xz-utils bzip2 file wget curl ca-certificates \
  u-boot-tools device-tree-compiler perl patch time tzdata util-linux \
  pkg-config diffutils findutils openssl >/dev/null
echo "host dependencies installed"

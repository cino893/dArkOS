#!/usr/bin/env bash
# Cloud Agent install phase for the dArkOS image builder.
#
# dArkOS builds a Debian arm64 (and optional armhf) OS image for RK3326/RK3566
# handhelds. The heavy lifting happens inside an aarch64 chroot that runs under
# qemu-user, so the host only needs the bootstrap/emulation stack plus the build
# tools the top-level scripts invoke directly.
#
# This mirrors the NEEDED_TOOL list in prepare.sh (which the build re-checks on
# every run) and adds git/make/rsync so `make <device>` works from a clean
# checkout. It is intentionally idempotent: apt-get install is a no-op for
# already-present packages, so it is safe to re-run.
#
# Note: apt-cacher-ng (prepare.sh's ENABLE_CACHE=y path) is deliberately NOT set
# up here because it requires a running systemd, which Cloud Agent VMs do not
# have as PID 1. Build with ENABLE_CACHE=n (packages download straight from
# deb.debian.org).
set -euo pipefail

export DEBIAN_FRONTEND=noninteractive

# 32-bit userspace is needed for lib32stdc++6 / libc6-i386 / zlib1g:i386, which
# some of the vendored toolchains link against.
if ! dpkg --print-foreign-architectures | grep -q '^i386$'; then
  sudo dpkg --add-architecture i386
fi

sudo apt-get update

# Host-side build toolchain. qemu-user-static + binfmt-support + debootstrap are
# the cross-arch bootstrap/emulation stack; the rest mirror prepare.sh.
# apt-cacher-ng is the Debian package cache used by the ENABLE_CACHE=y build path
# (see below); installing it here lets `make <device>` run with its default
# ENABLE_CACHE=y instead of ENABLE_CACHE=n.
sudo apt-get install -y \
  apt-cacher-ng \
  bc \
  binfmt-support \
  bison \
  btrfs-progs \
  build-essential \
  ca-certificates \
  ccache \
  curl \
  debconf-utils \
  debootstrap \
  device-tree-compiler \
  dosfstools \
  e2fsprogs \
  eatmydata \
  flex \
  gcc \
  gdisk \
  git \
  jq \
  lib32stdc++6 \
  libc6-i386 \
  libncurses5-dev \
  libssl-dev \
  lz4 \
  lzop \
  make \
  p7zip-full \
  parted \
  python-is-python3 \
  qemu-user-static \
  rsync \
  wget \
  xfsprogs \
  xz-utils \
  zlib1g:i386

# Provide the aarch64 kernel/u-boot cross toolchain system-wide.
#
# utils.sh looks for it at /opt/toolchains/... first and otherwise falls back to
# cloning it under ./prebuilts and putting a *relative* path on $PATH. That
# relative entry breaks as soon as a build script cd's into its source tree
# (e.g. build_kernel.sh runs `cd rg351` before `make`), which makes ccache fail
# with "Could not find compiler aarch64-linux-gnu-gcc in PATH". Installing it at
# the absolute /opt path makes $PATH independent of the current directory.
TOOLCHAIN_NAME="gcc-linaro-6.3.1-2017.05-x86_64_aarch64-linux-gnu"
TOOLCHAIN_DIR="/opt/toolchains/${TOOLCHAIN_NAME}"
if [ ! -x "${TOOLCHAIN_DIR}/bin/aarch64-linux-gnu-gcc" ]; then
  sudo mkdir -p /opt/toolchains
  sudo git clone --depth=1 \
    "https://github.com/christianhaitian/${TOOLCHAIN_NAME}.git" \
    "${TOOLCHAIN_DIR}"
fi

# Configure the apt package cache (apt-cacher-ng).
#
# prepare.sh's ENABLE_CACHE=y path expects apt-cacher-ng reachable on
# 127.0.0.1:3142 and applies these same tweaks, but it (re)starts the service
# with systemctl, which does nothing on a Cloud Agent VM (no systemd as PID 1).
# We apply the config here and actually launch the daemon in start.sh, so a
# build can use ENABLE_CACHE=y and the emulated apt installs (~145 packages plus
# dependencies) are served from the local cache on repeat builds instead of
# re-downloading from deb.debian.org.
if [ -f /etc/apt-cacher-ng/acng.conf ]; then
  # Allow proxying to any upstream port, tolerate busy mirrors, and re-download
  # whole files rather than erroring on a changed range (mirror prepare.sh).
  sudo sed -i "/^# *AllowUserPorts:/c\AllowUserPorts: 0" /etc/apt-cacher-ng/acng.conf
  sudo sed -i "/^# *DlMaxRetries: /c\DlMaxRetries: 50000" /etc/apt-cacher-ng/acng.conf
  sudo sed -i "/^# *VfileUseRangeOps: /c\VfileUseRangeOps: 0" /etc/apt-cacher-ng/acng.conf
fi

echo "dArkOS host build toolchain is ready."
echo "aarch64 cross gcc: $(${TOOLCHAIN_DIR}/bin/aarch64-linux-gnu-gcc --version | head -1)"

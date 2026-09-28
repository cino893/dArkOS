#!/usr/bin/env bash
# Cloud Agent start phase for the dArkOS image builder.
#
# The build creates aarch64 (and optionally armhf) Debian chroots and runs their
# debootstrap second stage plus every component compile through qemu-user. That
# only works if the kernel's binfmt_misc has handlers registered for those
# architectures.
#
# On a normal desktop the qemu-user-static package registers these via the
# systemd-binfmt unit, but Cloud Agent VMs do not run systemd as PID 1, so the
# handlers have to be applied by hand on every boot. binfmt registrations are
# live kernel state and are not captured by a disk snapshot, which is exactly
# why this belongs in `start` (per boot) and not `install`.
#
# Idempotent: it skips the mount if binfmt_misc is already mounted and skips any
# handler that is already registered.
set -euo pipefail

if [ ! -d /proc/sys/fs/binfmt_misc ]; then
  echo "binfmt_misc is not available in this kernel; qemu-user emulation cannot be enabled." >&2
  exit 0
fi

# Expose the binfmt_misc control interface if nothing mounted it yet.
if ! mountpoint -q /proc/sys/fs/binfmt_misc; then
  sudo mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc
fi

# Apply the qemu-user-static binfmt.d definitions directly. Each *.conf file is
# already in the kernel's register format (":name:type:...:interpreter:flags").
for conf in /usr/lib/binfmt.d/qemu-aarch64.conf /usr/lib/binfmt.d/qemu-arm.conf; do
  [ -f "$conf" ] || continue
  name="$(sed -E 's/^:([^:]+):.*/\1/' "$conf")"
  if [ ! -e "/proc/sys/fs/binfmt_misc/${name}" ]; then
    sudo bash -c "cat '$conf' > /proc/sys/fs/binfmt_misc/register"
  fi
done

echo "Registered qemu-user binfmt handlers:"
ls /proc/sys/fs/binfmt_misc/ | grep -E '^qemu-' || echo "  (none found)"

# Launch the apt package cache (apt-cacher-ng) without systemd.
#
# prepare.sh starts this with `systemctl enable --now apt-cacher-ng`, which is a
# no-op here (no systemd as PID 1). Starting the daemon directly means a build
# can run with the default ENABLE_CACHE=y: prepare.sh's systemctl calls fail
# harmlessly while this already-running daemon serves the 127.0.0.1:3142 proxy.
# Idempotent: skips launch if it is already running.
if command -v apt-cacher-ng >/dev/null 2>&1; then
  if pgrep -x apt-cacher-ng >/dev/null 2>&1; then
    echo "apt-cacher-ng already running on 127.0.0.1:3142."
  else
    sudo install -d -o apt-cacher-ng -g apt-cacher-ng /run/apt-cacher-ng \
      /var/cache/apt-cacher-ng /var/log/apt-cacher-ng
    sudo -u apt-cacher-ng /usr/sbin/apt-cacher-ng -c /etc/apt-cacher-ng \
      foreground=0 pidfile=/run/apt-cacher-ng/pid || true
    sleep 1
    if pgrep -x apt-cacher-ng >/dev/null 2>&1; then
      echo "apt-cacher-ng started on 127.0.0.1:3142."
    else
      echo "apt-cacher-ng failed to start; build with ENABLE_CACHE=n." >&2
    fi
  fi
fi

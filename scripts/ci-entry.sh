#!/bin/bash
# Container entry point (runs as root in ubuntu:24.04): install host deps,
# create an unprivileged user, run scripts/build.sh as that user.
# Used by .gitlab-ci.yml and scripts/docker-build.sh.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

bash "$REPO/scripts/deps.sh"

BUILD_UID=${BUILD_UID:-1000}
if ! id build >/dev/null 2>&1; then
  # ubuntu:24.04 ships user "ubuntu" with uid 1000; reuse the uid if taken
  if getent passwd "$BUILD_UID" >/dev/null; then
    useradd -m -o -u "$BUILD_UID" -s /bin/bash build
  else
    useradd -m -u "$BUILD_UID" -s /bin/bash build
  fi
fi
mkdir -p "$REPO/openwrt" "$REPO/out"
chown -R build:build "$REPO"

echo "disk: $(df -h "$REPO" | tail -1)"
echo "cpus: $(nproc)  ram: $(awk '/MemTotal/{printf "%d", $2/1048576}' /proc/meminfo) GB"

rc=0
runuser -u build -- env HOME=/home/build bash "$REPO/scripts/build.sh" || rc=$?
exit $rc

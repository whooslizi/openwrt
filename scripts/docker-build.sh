#!/bin/bash
# Build locally in an ubuntu:24.04 container (Docker or Podman).
# Needs ~30 GB free disk and a few hours on 4 cores.
#
#   WIFI_KEY='your-key' ./scripts/docker-build.sh
#   WIFI_KEY='your-key' PREPARE_ONLY=true ./scripts/docker-build.sh
#   WIFI_KEY='your-key' FLAVOR=upstream ./scripts/docker-build.sh
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
: "${WIFI_KEY:?set WIFI_KEY first: WIFI_KEY='...' $0}"

ENGINE=${ENGINE:-$(command -v podman || command -v docker || true)}
[ -n "$ENGINE" ] || { echo "ERROR: need podman or docker"; exit 1; }

# :Z relabels for SELinux hosts (Fedora / CoreOS); harmless elsewhere
exec "$ENGINE" run --rm -it \
  -v "$REPO:/src:Z" \
  -e WIFI_KEY -e WIFI_SSID -e LAN_IP -e COUNTRY -e ROUTER_HOSTNAME \
  -e BASE_REPO -e BASE_REF -e PREPARE_ONLY -e JOBS \
  -e FLAVOR -e FORK_REPO -e FORK_BRANCHES -e BDF_URL \
  -e BUILD_UID="$(id -u)" \
  -e TZ=Asia/Ho_Chi_Minh \
  ubuntu:24.04 bash /src/scripts/ci-entry.sh

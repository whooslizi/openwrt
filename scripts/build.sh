#!/bin/bash
# Full build. Run as a NON-root user with host deps installed (scripts/deps.sh).
#
#   WIFI_KEY='your-key' scripts/build.sh
#
# Env:
#   BASE_REPO     default https://github.com/kuncy7/openwrt-nss-edma.git
#   BASE_REF      default c3po-tag-8021q (branch, tag or commit)
#   PREPARE_ONLY  true = stop after the tree + .config are verified
#   JOBS          default nproc+1
#   WIFI_KEY / WIFI_SSID / LAN_IP / COUNTRY / ROUTER_HOSTNAME -> scripts/apply-ap.sh
set -euo pipefail

[ "$(id -u)" != 0 ] || { echo "ERROR: do not run as root (OpenWrt host tools refuse). Use scripts/ci-entry.sh in a container."; exit 1; }

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OW="$REPO/openwrt"
OUT="$REPO/out"
BASE_REPO=${BASE_REPO:-https://github.com/kuncy7/openwrt-nss-edma.git}
BASE_REF=${BASE_REF:-c3po-tag-8021q}
JOBS=${JOBS:-$(( $(nproc) + 1 ))}
mkdir -p "$OUT"

step() { printf '\n\033[1m==> [%s] %s\033[0m\n' "$(date +%H:%M:%S)" "$*"; }

# ---------------------------------------------------------------- base tree
step "Fetching base tree $BASE_REPO @ $BASE_REF"
# openwrt/dl may already exist from a cache, so init in place.
if [ ! -d "$OW/.git" ]; then
  mkdir -p "$OW"
  git init -q "$OW"
  git -C "$OW" remote add origin "$BASE_REPO"
fi
git -C "$OW" remote set-url origin "$BASE_REPO"
git -C "$OW" fetch -q --depth 1 origin "$BASE_REF"
git -C "$OW" checkout -q -f FETCH_HEAD
git -C "$OW" log -1 --format='base %H  %ci  %s' | tee "$OUT/base.txt"
cat "$REPO/board/UPSTREAM" | sed 's/^/board /' | tee -a "$OUT/base.txt"

# ---------------------------------------------------------------- board + AP
step "Board support (board/scripts/setup.sh)"
RESEED=1 bash "$REPO/board/scripts/setup.sh" "$OW" 2>&1 | tee "$OUT/setup.log"

step "AP trim (scripts/apply-ap.sh)"
bash "$REPO/scripts/apply-ap.sh" "$OW" 2>&1 | tee "$OUT/apply.log"
cp "$OW/.config" "$OUT/final.config"

if [ "${PREPARE_ONLY:-false}" = "true" ]; then
  step "PREPARE_ONLY=true: tree and .config verified, no build"
  exit 0
fi

cd "$OW"

# ---------------------------------------------------------------- download
step "Downloading sources"
ok=0
for attempt in 1 2 3; do
  if timeout --kill-after=60 30m make download -j8; then ok=1; break; fi
  echo "download attempt $attempt failed, retrying"
done
[ "$ok" = 1 ] || { echo "ERROR: sources could not be downloaded"; exit 1; }
find dl -type f \( -name '*.tar.*' -o -name '*.tgz' -o -name '*.zip' -o -name '*.gz' -o -name '*.xz' -o -name '*.bz2' \) \
  -size -1024c -print -delete || true

# ---------------------------------------------------------------- DTS check
# Catch a broken board DTS in minutes instead of at the very end of the build.
step "Preparing kernel tree + checking board DTS labels"
make -j"$JOBS" target/linux/prepare
KDIR=$(ls -d build_dir/target-*/linux-qualcommax_ipq50xx/linux-* 2>/dev/null | tail -n 1)
[ -n "$KDIR" ] || { echo "ERROR: kernel build dir not found"; exit 1; }
python3 "$REPO/board/scripts/check-dts-labels.py" \
  target/linux/qualcommax/dts/ipq5018-rax3000q.dts \
  target/linux/qualcommax/dts \
  target/linux/qualcommax/files/arch/arm64/boot/dts/qcom \
  target/linux/qualcommax/patches-6.18 \
  "$KDIR/arch/arm64/boot/dts/qcom"

# ---------------------------------------------------------------- build
step "Building with -j$JOBS"
if ! make -j"$JOBS"; then
  echo "Parallel build failed, re-running single-threaded for the real error:"
  make -j1 V=s 2>&1 | tail -400 | tee "$OUT/build-error.log"
  exit 1
fi

# ---------------------------------------------------------------- collect
step "Collecting images"
IPQ="$OW/bin/targets/qualcommax/ipq50xx"
cp "$IPQ"/*cmcc_rax3000q* "$OUT/"
cp "$IPQ"/sha256sums "$IPQ"/*.manifest "$IPQ"/config.buildinfo "$OUT/" 2>/dev/null || true
ls -la "$OUT"
step "Done. Images are in $OUT"

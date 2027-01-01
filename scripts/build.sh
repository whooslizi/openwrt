#!/bin/bash
# Full build. Run as a NON-root user with host deps installed (scripts/deps.sh).
#
#   WIFI_KEY='your-key' scripts/build.sh
#
# Env:
#   FLAVOR        nss (default): kuncy7/openwrt-nss-edma + board/ (NSS offload)
#                 upstream: openwrt/openwrt main + the rax3000q PR branches,
#                 no NSS (scripts/setup-upstream.sh; FORK_REPO, FORK_BRANCHES, BDF_URL)
#                 release: openwrt/openwrt v25.12.7 + board/release-25.12,
#                 no NSS (scripts/setup-release.sh)
#   BASE_REPO     default per FLAVOR: kuncy7/openwrt-nss-edma or openwrt/openwrt
#   BASE_REF      default per FLAVOR: pinned c3po-tag-8021q commit 413c855,
#                 main (upstream) or v25.12.7 (release) (branch, tag or commit)
#   PREPARE_ONLY  true = stop after the tree + .config are verified
#   JOBS          default nproc+1
#   WIFI_KEY / WIFI_SSID / LAN_IP / COUNTRY / ROUTER_HOSTNAME -> scripts/apply-ap.sh
set -euo pipefail

[ "$(id -u)" != 0 ] || { echo "ERROR: do not run as root (OpenWrt host tools refuse). Use scripts/ci-entry.sh in a container."; exit 1; }

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OW="$REPO/openwrt"
OUT="$REPO/out"
FLAVOR=${FLAVOR:-nss}
case "$FLAVOR" in
  nss)      BASE_REPO=${BASE_REPO:-https://github.com/kuncy7/openwrt-nss-edma.git}
            BASE_REF=${BASE_REF:-413c85538fe040e539956293a2e16dba5c335689} ;;  # c3po-tag-8021q, last good; the tip breaks board/ patches
  upstream) BASE_REPO=${BASE_REPO:-https://github.com/openwrt/openwrt.git}
            BASE_REF=${BASE_REF:-main} ;;
  release)  BASE_REPO=${BASE_REPO:-https://github.com/openwrt/openwrt.git}
            BASE_REF=${BASE_REF:-v25.12.7} ;;
  *) echo "ERROR: FLAVOR must be nss, upstream or release (got '$FLAVOR')"; exit 1 ;;
esac
export FLAVOR BASE_REF
JOBS=${JOBS:-$(( $(nproc) + 1 ))}
mkdir -p "$OUT"

step() { printf '\n\033[1m==> [%s] %s\033[0m\n' "$(date +%H:%M:%S)" "$*"; }

# ---------------------------------------------------------------- base tree
step "Fetching base tree $BASE_REPO @ $BASE_REF (FLAVOR=$FLAVOR)"
# openwrt/dl may already exist from a cache, so init in place.
if [ ! -d "$OW/.git" ]; then
  mkdir -p "$OW"
  git init -q "$OW"
  git -C "$OW" remote add origin "$BASE_REPO"
fi
git -C "$OW" remote set-url origin "$BASE_REPO"
git -C "$OW" fetch -q --depth 1 origin "$BASE_REF"
git -C "$OW" checkout -q -f FETCH_HEAD
git -C "$OW" log -1 --format="base %H  %ci  %s  (FLAVOR=$FLAVOR)" | tee "$OUT/base.txt"

# ---------------------------------------------------------------- board + AP
if [ "$FLAVOR" = upstream ]; then
  step "Upstream PR branches + BDF (scripts/setup-upstream.sh)"
  bash "$REPO/scripts/setup-upstream.sh" "$OW" 2>&1 | tee "$OUT/setup.log"
  git -C "$OW" log -1 --format='tree %H  %s' | tee -a "$OUT/base.txt"
elif [ "$FLAVOR" = release ]; then
  step "25.12 release port (scripts/setup-release.sh)"
  bash "$REPO/scripts/setup-release.sh" "$OW" 2>&1 | tee "$OUT/setup.log"
  git -C "$OW" log -1 --format='tree %H  %s' | tee -a "$OUT/base.txt"
else
  sed 's/^/board /' "$REPO/board/UPSTREAM" | tee -a "$OUT/base.txt"
  step "Board support (board/scripts/setup.sh)"
  RESEED=1 bash "$REPO/board/scripts/setup.sh" "$OW" 2>&1 | tee "$OUT/setup.log"
fi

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
PATCHVER=$(sed -n 's/^KERNEL_PATCHVER:=//p' target/linux/qualcommax/Makefile | tr -d '[:space:]')
DTS=
for f in target/linux/qualcommax/dts/ipq5018-rax3000q.dts \
         target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq5018-rax3000q.dts; do
  if [ -f "$f" ]; then DTS=$f; break; fi
done
[ -n "$DTS" ] || { echo "ERROR: board DTS not found"; exit 1; }
DTS_ARGS=("$DTS")
for d in target/linux/qualcommax/dts \
         target/linux/qualcommax/files/arch/arm64/boot/dts/qcom \
         "target/linux/qualcommax/patches-$PATCHVER" \
         "$KDIR/arch/arm64/boot/dts/qcom"; do
  if [ -d "$d" ]; then DTS_ARGS+=("$d"); fi
done
python3 "$REPO/board/scripts/check-dts-labels.py" "${DTS_ARGS[@]}"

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

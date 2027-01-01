#!/bin/bash
# FLAVOR=release: turn an openwrt/openwrt v25.12.7 checkout into a RAX3000Q
# image tree.  v25.12 ships the ipq50xx target but has no cmcc_rax3000q, so
# this script adds the board DTS, image definition, network/upgrade hooks,
# calibration rule, BDF package and the Dosilicon SPI-NAND driver.
#
#   scripts/setup-release.sh /path/to/openwrt
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OW=$(cd "${1:?usage: $0 /path/to/openwrt}" && pwd)

say() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }

[ -f "$OW/rules.mk" ] || { echo "$OW does not look like an OpenWrt tree"; exit 1; }

QCA="$OW/target/linux/qualcommax"
DTSDIR="$QCA/files/arch/arm64/boot/dts/qcom"
PATCHDIR="$QCA/patches-6.12"
MK="$QCA/image/ipq50xx.mk"
CAL="$QCA/ipq50xx/base-files/etc/hotplug.d/firmware/11-ath11k-caldata"
NET="$QCA/ipq50xx/base-files/etc/board.d/02_network"
PLATFORM="$QCA/ipq50xx/base-files/lib/upgrade/platform.sh"

grep -q '^KERNEL_PATCHVER:=6.12' "$QCA/Makefile" || {
  echo "ERROR: $OW is not the 25.12 (kernel 6.12) tree"
  exit 1
}
[ -f "$MK" ] && [ -f "$CAL" ] && [ -f "$NET" ] && [ -f "$PLATFORM" ] || {
  echo "ERROR: ipq50xx files are missing from $OW"
  exit 1
}

# ---------------------------------------------------------------- DTS
say "Installing RAX3000Q board DTS"
mkdir -p "$DTSDIR"
install -m644 "$REPO/board/release-25.12/ipq5018-rax3000q.dts" "$DTSDIR/ipq5018-rax3000q.dts"
echo "  target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq5018-rax3000q.dts"

# ---------------------------------------------------------------- image device
say "Adding Device/cmcc_rax3000q"
python3 - "$MK" "$REPO/board/release-25.12/ipq50xx-device.mk" <<'PY'
import pathlib, sys

mk = pathlib.Path(sys.argv[1])
block = pathlib.Path(sys.argv[2]).read_text().rstrip("\n") + "\n"
s = mk.read_text()

if "Device/cmcc_rax3000q" in s:
    print("  ipq50xx.mk: cmcc_rax3000q already present, skipping")
else:
    anchor = "TARGET_DEVICES += cmcc_pz-l8\n"
    if anchor not in s:
        raise SystemExit("ERROR: could not find the cmcc_pz-l8 anchor in ipq50xx.mk")
    s = s.replace(anchor, anchor + "\n" + block, 1)
    mk.write_text(s)
    print("  ipq50xx.mk: cmcc_rax3000q added")
PY

# ---------------------------------------------------------------- board hooks
say "Patching 02_network and platform.sh"
python3 - "$NET" "$PLATFORM" <<'PY'
import pathlib, sys

needle = "\tcmcc,mr3000d-ci|\\\n"
insert = "\tcmcc,rax3000q|\\\n"

for name in sys.argv[1:]:
    p = pathlib.Path(name)
    s = p.read_text()
    if "cmcc,rax3000q" in s:
        print(f"  {p.name}: cmcc,rax3000q already present, skipping")
        continue
    if needle not in s:
        raise SystemExit(f"ERROR: cmcc,mr3000d-ci group not found in {name}")
    s = s.replace(needle, needle + insert, 1)
    p.write_text(s)
    print(f"  {p.name}: cmcc,rax3000q added")
PY

# ---------------------------------------------------------------- caldata + BDF
say "Adding cmcc,rax3000q calibration rule"
bash "$REPO/board/openwrt/add-caldata.sh" "$OW"

say "Installing ipq-wifi-cmcc_rax3000q package"
rm -rf "$OW/package/ipq-wifi-cmcc_rax3000q"
mkdir -p "$OW/package"
cp -a "$REPO/board/openwrt/tree/package/ipq-wifi-cmcc_rax3000q" "$OW/package/ipq-wifi-cmcc_rax3000q"
echo "  package/ipq-wifi-cmcc_rax3000q"

# ---------------------------------------------------------------- NAND driver
say "Installing Dosilicon SPI-NAND driver patch"
mkdir -p "$PATCHDIR"
install -m644 \
  "$REPO/board/release-25.12/0810-mtd-spinand-add-support-for-Dosilicon-DS35Q1GA-DS35M1GA.patch" \
  "$PATCHDIR/0810-mtd-spinand-add-support-for-Dosilicon-DS35Q1GA-DS35M1GA.patch"
echo "  target/linux/qualcommax/patches-6.12/0810-...Dosilicon....patch"

# ---------------------------------------------------------------- wireless
# ath11k probes after uci-defaults has run; without this file the first-boot
# script finds no radios to configure.
say "Installing shipped wireless config"
mkdir -p "$OW/files/etc/config"
install -m644 "$REPO/board/files/etc/config/wireless" "$OW/files/etc/config/wireless"

# ---------------------------------------------------------------- feeds
say "Feeds"
if [ -f "$OW/feeds.conf.default" ]; then
  grep -E '^src-git (packages|luci) ' "$OW/feeds.conf.default" > "$OW/feeds.conf" || true
fi
if [ ! -s "$OW/feeds.conf" ]; then
  cat > "$OW/feeds.conf" <<'EOF'
src-git packages https://git.openwrt.org/feed/packages.git^openwrt-25.12
src-git luci https://git.openwrt.org/project/luci.git^openwrt-25.12
EOF
fi
export GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=60
( cd "$OW" && { timeout 1800 ./scripts/feeds update -a || timeout 1800 ./scripts/feeds update -a; } &&
  timeout 1800 ./scripts/feeds install -a >/dev/null )

# ---------------------------------------------------------------- config
say "Seeding .config"
cp "$REPO/scripts/release.config" "$OW/.config"
( cd "$OW" && timeout 900 make defconfig >/dev/null )

# ---------------------------------------------------------------- checks
say "Checking the tree"
bad=0
has() { if grep -q -- "$2" "$OW/$1"; then echo "  ok       $3"; else echo "  MISSING  $3"; bad=1; fi; }

has target/linux/qualcommax/files/arch/arm64/boot/dts/qcom/ipq5018-rax3000q.dts \
  'cmcc,rax3000q' "board DTS installed"
has target/linux/qualcommax/image/ipq50xx.mk \
  'Device/cmcc_rax3000q' "cmcc_rax3000q image definition"
has target/linux/qualcommax/image/ipq50xx.mk \
  'ipq-wifi-cmcc_rax3000q' "DEVICE_PACKAGES: ipq-wifi-cmcc_rax3000q"
has target/linux/qualcommax/ipq50xx/base-files/etc/board.d/02_network \
  'cmcc,rax3000q' "02_network: cmcc,rax3000q"
has target/linux/qualcommax/ipq50xx/base-files/lib/upgrade/platform.sh \
  'cmcc,rax3000q' "platform.sh: cmcc,rax3000q"
has target/linux/qualcommax/ipq50xx/base-files/etc/hotplug.d/firmware/11-ath11k-caldata \
  'cmcc,rax3000q' "caldata rule"
has target/linux/qualcommax/patches-6.12/0810-mtd-spinand-add-support-for-Dosilicon-DS35Q1GA-DS35M1GA.patch \
  'SPINAND_MFR_DOSILICON' "Dosilicon SPI-NAND patch"

n=$(grep -c 'cmcc,rax3000q' "$CAL" || true)
[ "$n" = 2 ] || { echo "  MISSING  2 caldata cases (have $n)"; bad=1; }
[ -f "$OW/package/ipq-wifi-cmcc_rax3000q/Makefile" ] &&
  [ -f "$OW/package/ipq-wifi-cmcc_rax3000q/files/board-2.bin.IPQ5018" ] &&
  [ -f "$OW/package/ipq-wifi-cmcc_rax3000q/files/board-2.bin.QCN6122" ] ||
  { echo "  MISSING  ipq-wifi-cmcc_rax3000q package files"; bad=1; }

[ "$bad" = 0 ] || { echo "ERROR: the release tree is not what this build needs"; exit 1; }
say "Release tree ready: $(git -C "$OW" log -1 --format='%h %s' 2>/dev/null || echo 'local tree')"

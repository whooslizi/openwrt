#!/bin/bash
# Install the local first-boot defaults into a tree that board/scripts/setup.sh
# has already prepared, and check the final .config.
#
#   [WIFI_KEY=...] [WIFI_SSID=...] [LAN_IP=...] [COUNTRY=NZ] [ROUTER_HOSTNAME=RAX3000Q] \
#     [ROOT_PASSWORD=...] [FLAVOR=nss|upstream] scripts/apply-ap.sh /path/to/openwrt
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OW=$(cd "${1:?usage: $0 /path/to/openwrt}" && pwd)

WIFI_SSID=${WIFI_SSID:-RAX3000Q}
LAN_IP=${LAN_IP:-36.36.36.1}
COUNTRY=${COUNTRY:-NZ}
HOSTNAME_=${ROUTER_HOSTNAME:-RAX3000Q}
# Empty WIFI_KEY (public CI): both radios ship disabled, never as an open network.
WIFI_KEY=${WIFI_KEY:-}

# ---------------------------------------------------------------- input checks
n=${#WIFI_KEY}
[ "$n" = 0 ] || { [ "$n" -ge 8 ] && [ "$n" -le 63 ]; } || { echo "ERROR: WIFI_KEY must be 8-63 chars (got $n)"; exit 1; }
for v in "$WIFI_KEY" "$WIFI_SSID" "$HOSTNAME_"; do
  case "$v" in
    *"'"*|*'|'*|*'\'*|*$'\n'*) echo "ERROR: WIFI_KEY/WIFI_SSID/ROUTER_HOSTNAME must not contain ' | \\ or newlines"; exit 1 ;;
  esac
done
[ "${#WIFI_SSID}" -le 29 ] || { echo "ERROR: WIFI_SSID max 29 chars (5 GHz adds -5G)"; exit 1; }
[[ "$LAN_IP" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]] || { echo "ERROR: LAN_IP '$LAN_IP' is not an IPv4 address"; exit 1; }
[[ "$COUNTRY" =~ ^[A-Z]{2}$ ]] || { echo "ERROR: COUNTRY must be a 2-letter code like NZ"; exit 1; }

# Optional root password: only its SHA-512 crypt hash goes into the image.
ROOT_HASH=
if [ -n "${ROOT_PASSWORD:-}" ]; then
  ROOT_HASH=$(printf '%s\n' "$ROOT_PASSWORD" | openssl passwd -6 -stdin)
  case "$ROOT_HASH" in '$6$'*) ;; *) echo "ERROR: could not hash ROOT_PASSWORD"; exit 1 ;; esac
fi

# sed replacement text: escape & (would expand to the match)
esc() { printf '%s' "$1" | sed -e 's/[&]/\\&/g'; }

# ---------------------------------------------------------------- overlay
echo "==> Installing AP overlay into files/"
( cd "$REPO/files" && find . -type f -print0 |
  while IFS= read -r -d '' f; do
    install -Dm755 "$f" "$OW/files/${f#./}"
    echo "  files/${f#./}"
  done )
DEF="$OW/files/etc/uci-defaults/90-ap-local"
sed -i \
  -e "s|@WIFI_SSID@|$(esc "$WIFI_SSID")|g" \
  -e "s|@WIFI_KEY@|$(esc "$WIFI_KEY")|g" \
  -e "s|@LAN_IP@|$LAN_IP|g" \
  -e "s|@COUNTRY@|$COUNTRY|g" \
  -e "s|@HOSTNAME@|$(esc "$HOSTNAME_")|g" \
  -e "s|@ROOT_HASH@|$(esc "$ROOT_HASH")|g" \
  "$DEF"
if grep -qE '@(WIFI_SSID|WIFI_KEY|LAN_IP|COUNTRY|HOSTNAME|ROOT_HASH)@' "$DEF"; then
  echo "ERROR: placeholder left in $DEF"; exit 1
fi
if [ -z "$WIFI_KEY" ]; then
  sed -i -e "/\.key=/d" -e "/\.encryption=/d" \
    -e "s|^set system.@system\[0\].ap_local_done='1'|set wireless.radio0.disabled='1'\nset wireless.radio1.disabled='1'\n&|" "$DEF"
  grep -q "radio1.disabled='1'" "$DEF" && ! grep -q 'key=' "$DEF" ||
    { echo "ERROR: could not switch Wi-Fi off for a keyless build"; exit 1; }
  echo "  no WIFI_KEY: both radios ship disabled; set a key in LuCI and enable them"
else
  grep -qF "key='$WIFI_KEY'" "$DEF" || { echo "ERROR: Wi-Fi key was not written correctly"; exit 1; }
fi

# ---------------------------------------------------------------- verify
echo "==> Verifying .config"
bad=0
need() {
  if grep -qxE "$1" "$OW/.config"; then echo "  ok        $1"
  else echo "  MISSING   $1"; bad=1; fi
}
forbid() {
  if grep -qx "$1" "$OW/.config"; then echo "  FORBIDDEN $1"; bad=1
  else echo "  ok        not: $1"; fi
}
soft() {
  if grep -qx "$1" "$OW/.config"; then echo "  note      still pulled in by a dependency: $1"
  else echo "  ok        not: $1"; fi
}

# Wi-Fi on 256 MB - the whole point
need 'CONFIG_TARGET_qualcommax_ipq50xx_DEVICE_cmcc_rax3000q=y'
need 'CONFIG_PACKAGE_ath11k-firmware-ipq5018-qcn6122=y'
need 'CONFIG_PACKAGE_ipq-wifi-cmcc_rax3000q=y'
if [ "${FLAVOR:-nss}" = upstream ]; then
  # openwrt PR #21495: the smallbuffers variant replaces kmod-ath11k
  need 'CONFIG_PACKAGE_kmod-ath11k-smallbuffers=y'
  forbid 'CONFIG_PACKAGE_kmod-ath11k=y'
  need 'CONFIG_PACKAGE_kmod-ath11k-ahb=y'
elif [ "${FLAVOR:-nss}" = release ]; then
  # v25.12 has no ath11k smallbuffers variant; the normal ath11k-ahb is used.
  need 'CONFIG_PACKAGE_kmod-ath11k-ahb=y'
else
  if grep -q 'config ATH11K_MEM_PROFILE_256M' "$OW/package/kernel/mac80211/ath.mk" 2>/dev/null; then
    need 'CONFIG_ATH11K_MEM_PROFILE_256M=y'
  else
    echo "  ok        ath11k memory profile: chosen at run time (256M on 256 MB RAM)"
  fi
  need 'CONFIG_ATH11K_NSS_MEM_PROFILE_256M=y'
  need 'CONFIG_NSS_MEM_PROFILE_LOW=y'
fi
need 'CONFIG_PACKAGE_hostapd-mbedtls=y'
# router mode
need 'CONFIG_PACKAGE_luci=y'
need 'CONFIG_PACKAGE_firewall4=y'
need 'CONFIG_PACKAGE_dnsmasq(-full)?=y'
need 'CONFIG_PACKAGE_odhcpd-ipv6only=y'
need 'CONFIG_PACKAGE_zram-swap=y'
# RAM: nothing that only costs memory on an AP
forbid 'CONFIG_PACKAGE_wpad-mbedtls=y'
forbid 'CONFIG_PACKAGE_luci-app-upnp=y'
forbid 'CONFIG_PACKAGE_luci-i18n-base-zh-cn=y'
forbid 'CONFIG_PACKAGE_sqm-scripts=y'
forbid 'CONFIG_PACKAGE_kmod-qca-nss-drv-netlink=y'
forbid 'CONFIG_PACKAGE_kmod-usb3=y'
forbid 'CONFIG_PACKAGE_kmod-fs-ext4=y'
soft   'CONFIG_PACKAGE_miniupnpd=y'
soft   'CONFIG_PACKAGE_tc-full=y'
soft   'CONFIG_PACKAGE_iperf3=y'

[ "$bad" = 0 ] || { echo "ERROR: .config is not what this build needs"; exit 1; }
echo "==> AP defaults: SSID $WIFI_SSID/${WIFI_SSID}-5G ($([ -n "$WIFI_KEY" ] && echo sae-mixed || echo "Wi-Fi off, no key")), LAN $LAN_IP, country $COUNTRY, root password $([ -n "$ROOT_HASH" ] && echo set || echo "not set")"

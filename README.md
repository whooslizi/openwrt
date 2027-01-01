# rax3000q-ap

OpenWrt for the **CMCC RAX3000Q/RAX3000-QY** (IPQ5018 + QCA8337 + QCN6102, 256 MB RAM,
128 MB SPI-NAND), built as an **AP-first image that keeps router mode**: both radios on, LuCI,
firewall, DHCP/DNS, and nothing else that only costs RAM on a 256 MB board.

Official OpenWrt has the board, but ships it with Wi-Fi disabled (`256M RAM is too small for
ath11k`) and cannot boot units with Dosilicon flash. This repo builds three flavors that fix both:

| `FLAVOR` | Base | Use it for |
|---|---|---|
| **`nss`** (default) | [kuncy7/openwrt-nss-edma](https://github.com/kuncy7/openwrt-nss-edma) `c3po-tag-8021q` (OpenWrt main + NSS on kernel 6.18) + the board support in [`board/`](board/) | daily use: NSS wired and Wi-Fi offload, fullcone NAT |
| **`upstream`** | [openwrt/openwrt](https://github.com/openwrt/openwrt) `main` + the RAX3000Q PR branches, no NSS | testing the fixes that are on their way into official OpenWrt |
| **`release`** | [openwrt/openwrt](https://github.com/openwrt/openwrt) `v25.12.7` + the local port in [`board/release-25.12/`](board/release-25.12/) | a 25.12-based image with the board, Wi-Fi, Dosilicon flash and caldata ported in by hand |

Details on every fix, measurements and limits: [`docs.md`](docs.md).

## What you get

| | `nss` | `upstream` | `release` |
|---|---|---|---|
| Flash | GigaDevice **and** Dosilicon DS35Q1GA/DS35M1GA | same, via the generic kernel backport | same, via the local 6.12 patch |
| Wi-Fi | both radios, ath11k 256M profile + NSS Wi-Fi offload | both radios, ath11k `smallbuffers` ([#21495](https://github.com/openwrt/openwrt/pull/21495)) | both radios, normal ath11k, firmware memory mode 1 |
| Wired | NSS offload, ~911 Mbit/s routed | CPU routing (stmmac + DSA) | CPU routing (ESS + DSA) |
| NAT | firewall4 + fullcone | firewall4 | firewall4 |
| All | LuCI (English, bootstrap), dnsmasq, odhcpd, zram swap, `hostapd-mbedtls` (WPA3, 802.11k/v/r, no supplicant); no USB/ext4/JFFS2/BPF JIT, no UPnP/SQM/iperf3 | same | same |

First-boot defaults, set once and never re-applied over your LuCI changes:

| Setting | Default | Build variable |
|---|---|---|
| LAN IP | `36.36.36.1` | `LAN_IP` |
| SSIDs | `RAX3000Q`/`RAX3000Q-5G` | `WIFI_SSID` |
| Wi-Fi security | WPA2/WPA3 mixed (`sae-mixed`) | `WIFI_KEY`; empty = both radios **off** |
| Country | `NZ` | `COUNTRY` |
| 2.4/5 GHz | auto, HE20/ch 149, HE80 (no DFS wait) | LuCI |
| Root password | none (set in LuCI) | `ROOT_PASSWORD` |
| Hostname/timezone | `RAX3000Q`/Asia/Ho Chi Minh | `ROUTER_HOSTNAME` |

`36.36.36.1` is a public range, used for fun. Real `36.36.36.x` hosts become unreachable from
the LAN. Build with `LAN_IP=192.168.x.1` for a normal setup.

## Build

Every route runs the same scripts: [`scripts/build.sh`](scripts/build.sh) fetches the base, runs the
flavor's setup (`board/scripts/setup.sh`, `scripts/setup-upstream.sh` or
`scripts/setup-release.sh`), then [`scripts/apply-ap.sh`](scripts/apply-ap.sh) (first boot defaults
and `.config` checks), then `make`. Each push builds all three flavors in parallel.

### GitHub Actions (public, no key)

Branch `rax3000q-build` of [whooslizi/openwrt](https://github.com/whooslizi/openwrt/tree/rax3000q-build),
workflow [`.github/workflows/build.yml`](.github/workflows/build.yml).

- The repo is public, so these images carry **no Wi-Fi key and no root password**. Both radios ship
  disabled. Plug into a LAN port, open LuCI, set a key and enable them.
- Actions are off by default on a fork: enable them once under the repo's **Actions** tab.
- Download `out/` from the run's `rax3000q-<flavor>-<n>` artifact (kept 14 days).

### GitLab CI (private, keyed)

1. Push this repo to a **private** GitLab project.
2. **Settings → CI/CD → Variables**: add `WIFI_KEY`, optionally `ROOT_PASSWORD` (Masked; *Protected*
   variables only reach protected branches such as `main`).
3. Each push runs `build: [nss]`, `build: [upstream]` and `build: [release]`.
   **Build → Pipelines → Run pipeline** with `PREPARE_ONLY=true` checks only (~10 min).
4. Download `out/` from the job's artifacts.

The key is baked into these images, so keep the project private. Default runner is
`saas-linux-medium-amd64`: jobs are killed after 3 hours and use compute minutes (2× per minute,
three jobs per push). Register your own runner and set `RUNNER_TAG` if either bites.

### Locally (Docker/Podman)

Needs ~30 GB free and a few hours on 4 cores. Use one clone of this repo per flavor: each flavor
uses `openwrt/` and `out/`.

```sh
WIFI_KEY='your-wifi-key' ./scripts/docker-build.sh
WIFI_KEY='your-wifi-key' FLAVOR=upstream ./scripts/docker-build.sh
WIFI_KEY='your-wifi-key' FLAVOR=release ./scripts/docker-build.sh
WIFI_KEY='your-wifi-key' PREPARE_ONLY=true ./scripts/docker-build.sh   # check only
```

Without containers on Ubuntu/Debian: `scripts/deps.sh`, then as a **non-root** user
`WIFI_KEY='...' scripts/build.sh`. Never build on macOS (case-insensitive FS).

### Build variables

| Variable | Default | |
|---|---|---|
| `FLAVOR` | `nss` | `nss`, `upstream` or `release` |
| `WIFI_KEY` | none | 8 to 63 chars, no `'` `\|` `\`; empty = radios off (GitHub); GitLab and Docker require it |
| `WIFI_SSID` | `RAX3000Q` | max 29 chars, 5 GHz gets `-5G` |
| `LAN_IP` | `36.36.36.1` | |
| `COUNTRY` | `NZ` | 2-letter Wi-Fi regulatory code |
| `ROOT_PASSWORD` | none | only its SHA-512 hash goes into the image |
| `ROUTER_HOSTNAME` | `RAX3000Q` | |
| `BASE_REF` | `413c855` (pinned on `c3po-tag-8021q`), `main`, `v25.12.7` | base branch/tag/commit; pin one for reproducible builds |
| `FORK_REPO`, `FORK_BRANCHES` | `whooslizi/openwrt`, `rax3000q-dosilicon rax3000q-wifi` | `upstream`: branches merged into `main` |
| `BDF_URL` | `whooslizi/firmware_qca-wireless` `rax3000q-bdf` (raw) | `upstream`: where the two board files come from |
| `PREPARE_ONLY` | `false` | `true` = prepare + verify only |
| `JOBS` | `nproc+1` | |

## Output

| File | Use |
|---|---|
| `*-initramfs-uImage.itb` | boots from RAM and writes nothing: **test this first** |
| `*-squashfs-factory.ubi` | first flash, from U-Boot (`flash rootfs`) |
| `*-squashfs-sysupgrade.bin` | updates once this image is running |
| `final.config`, `base.txt`, `*.log` | exact config, base (+ merged PR branches), build logs |

## Flashing

Coming from the old QSDK ImmortalWrt 21.02 (or stock), do **not** `sysupgrade -F`: different
kernel, layout and upgrade path. Use U-Boot.

**1. Back up every partition** (from the old firmware, run on your computer):

```sh
R=root@<router-ip>
mkdir -p rax3000q-backup && cd rax3000q-backup
ssh $R 'cat /proc/mtd' | tee mtd.txt
for n in $(ssh $R "grep -o '^mtd[0-9]*' /proc/mtd"); do
  name=$(ssh $R "cat /sys/class/mtd/$n/name")
  ssh $R "cat /dev/$n" > "${n}_${name//:/_}.bin"
done
shasum -a 256 *.bin > SHA256SUMS
```

`0:ART` holds the Wi-Fi calibration. It cannot be recreated, so keep copies off the router.

**2. Boot from RAM.** UART 115200 8N1, interrupt U-Boot, PC on `192.168.10.19/24` with a TFTP
server serving the images:

```
tftpboot 192.168.10.19:openwrt-qualcommax-ipq50xx-cmcc_rax3000q-initramfs-uImage.itb
bootm
```

Check it (more in [`docs.md`](docs.md#15-checking-a-running-router)):

```sh
dmesg | grep -iE 'spi-nand|nand:'   # flash found, 128 MiB
iw dev                              # two phys, two APs (once a key is set)
free -m                             # "available" well above 20 MB
logread | grep -i ath11k            # no "failed to load board data", no -110/-12
```

**3. Flash** (same U-Boot session after a reset):

```
tftpboot 192.168.10.19:openwrt-qualcommax-ipq50xx-cmcc_rax3000q-squashfs-factory.ubi
flash rootfs
reset
```

Write only `rootfs`. Never touch `0:APPSBL` (U-Boot) or `0:ART`.

**4. First login:** `http://36.36.36.1` (or your `LAN_IP`), set a root password. Later updates:
`sysupgrade -n openwrt-...-sysupgrade.bin`, or without `-n` to keep settings. Kernel modules from
the official feeds won't load on any flavor (different kernel build), so add packages to the
config and rebuild.

## Recommended: run it as an AP, reboot weekly

With 256 MB it does not hold up as the main router: after a while connections stall and clients
drop, most likely because memory runs low and fragments. It is reliable as an **access point
behind your main router** with a **weekly reboot**. The image still starts in router mode on
purpose, so you can always reach it at its own address. Set it up first, then switch it over.
Commands and the reasoning are in [`docs.md`](docs.md#12-recommended-use-ap-with-a-weekly-reboot).

## Upstream status

What `FLAVOR=upstream` merges, and where it stands in official OpenWrt:

| Piece | Where | State |
|---|---|---|
| Dosilicon SPI-NAND for all targets | `whooslizi/openwrt` `rax3000q-dosilicon` | ready, not yet submitted |
| ath11k `smallbuffers` | [#21495](https://github.com/openwrt/openwrt/pull/21495) (hzyitc) | open |
| RAX3000Q Wi-Fi on | `rax3000q-wifi` (= #21495 + 1 commit) | draft, waits for #21495 |
| Board data (BDF) | `whooslizi/firmware_qca-wireless` `rax3000q-bdf` | ready, not yet submitted |
| ECC4 on GigaDevice units | `rax3000q-nand-ecc` (not in the build) | needs a GigaDevice test |

Once all of it is merged, official snapshots (and later a release) will run on this board and
can be upgraded with ASU/owut.

`FLAVOR=release` is a local 25.12.7 backport, not an upstream branch. It stays on 25.12.7 and
sysupgrades by hand until the pieces above land; then official snapshots and the next release
will cover the board.

## Layout

```
.github/workflows/build.yml GitHub Actions (public, keyless)
.gitlab-ci.yml              GitLab CI (private, keyed)
docs.md                     how the port works: flash, NSS, Wi-Fi, memory, build
files/                      90-ap-local first-boot defaults (filled in by apply-ap.sh)
scripts/build.sh            full build (non-root), FLAVOR=nss|upstream|release
scripts/setup-upstream.sh   upstream tree: merge PR branches, BDF, AP trim, feeds, checks
scripts/upstream.config     upstream .config seed
scripts/setup-release.sh    25.12.7 port: DTS, device block, caldata, BDF, Dosilicon, checks
scripts/release.config      release .config seed
scripts/apply-ap.sh         first-boot defaults + .config verification
scripts/ci-entry.sh         container entry (deps, user, build)
scripts/docker-build.sh     local build in ubuntu:24.04
scripts/deps.sh             host packages
board/                      vendored NSS board support (GPL-2.0) + local fixes, see board/UPSTREAM
board/release-25.12/        25.12 port assets: board DTS, device block, Dosilicon 6.12 patch
```

## When a base moves

All bases move. The setup scripts check every board-critical piece before the long build, so
breakage shows up in the 10-minute `PREPARE_ONLY` run. If a new base breaks the build, pin
`BASE_REF` to the last good commit from an earlier `out/base.txt`. For `upstream`, a PR branch
that no longer merges into `main` fails the setup step, so rebase the branch. For `release`,
`setup-release.sh` fails early if the `cmcc_pz-l8` anchor in `ipq50xx.mk`, the `02_network` or
`platform.sh` context, the caldata selectors or the spinand patch context changes.

Last `nss` base checked: `413c85538fe0` (2026-12-03, kernel 6.18.64). Last `upstream` setup check:
main `4da3c160d8` (2026-12-10, kernel 6.18.66). Last `release` prepare check: `v25.12.7`
(`9b2171e`, 2026-12-20, kernel 6.12).

## Credits and licence

NSS board support: ruoshui66697/azitak, built on kuncy7's NSS tree, mufeng05's PZ-L8 port and
hzyitc's BDF/QSDK work (see [`docs.md`](docs.md) and the
[upstream board repo](https://github.com/ruoshui66697/openwrt-main-cmcc-rax3000q-618nss)).
ath11k `smallbuffers`: Ziyang Huang (hzyitc). Dosilicon driver: Ahmed Naseef. GPL-2.0, like
OpenWrt. Not affiliated with CMCC or OpenWrt. Flashing is at your own risk.

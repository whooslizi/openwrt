# How the RAX3000Q port works

What stock OpenWrt gets wrong on the CMCC RAX3000Q, what each fix is, where it
lives in each build flavor, and how the build checks itself.

The repo builds three flavors from the same scripts:

- **`nss`** (default): a third-party tree, OpenWrt main + Qualcomm NSS
  offload, with the board support in `board/`. This is the image for daily
  use.
- **`upstream`**: plain openwrt/openwrt `main` with the RAX3000Q pull-request
  branches merged in, no NSS. Its only job is to test those fixes on real
  hardware before and while they go into official OpenWrt.
- **`release`**: openwrt/openwrt `v25.12.7` with the board, Wi-Fi, Dosilicon
  flash, caldata and AP trim added by `scripts/setup-release.sh`, no NSS.

Sections marked *(nss)* only apply to the `nss` flavor. Sections marked
*(release)* only apply to the `release` flavor.

Measurements for the `nss` flavor come from the board-support author's
porting notes (`docs/PORTING.md`, in Chinese, in the
[upstream board repo](https://github.com/ruoshui66697/openwrt-main-cmcc-rax3000q-618nss)).
They were taken on a real board with that repo's full build, which also had
UPnP, SQM, the Chinese language packs and `wpad-mbedtls`. They were not
repeated with this repo's trimmed build, except the 38 MiB figure in
section 8. The `upstream` and `release` flavors have not been measured yet.

Contents:

1. [The hardware](#1-the-hardware)
2. [The base trees](#2-the-base-trees)
3. [How the repo is put together](#3-how-the-repo-is-put-together)
4. [The build, step by step](#4-the-build-step-by-step)
5. [Flash and boot](#5-flash-and-boot)
6. [Wired network and NSS offload (nss)](#6-wired-network-and-nss-offload-nss)
7. [Wi-Fi](#7-wi-fi)
8. [Fitting in 256 MB](#8-fitting-in-256-mb)
9. [Fullcone NAT (nss)](#9-fullcone-nat-nss)
10. [Small userland fixes (nss)](#10-small-userland-fixes-nss)
11. [The AP layer (all flavors)](#11-the-ap-layer-all-flavors)
12. [Recommended use: AP with a weekly reboot](#12-recommended-use-ap-with-a-weekly-reboot)
13. [When a base moves](#13-when-a-base-moves)
14. [Known limits and risks](#14-known-limits-and-risks)
15. [Checking a running router](#15-checking-a-running-router)

## 1. The hardware

| Part | Chip | Notes |
|---|---|---|
| SoC | Qualcomm IPQ5018 | 2x Cortex-A53, plus the NSS network processor and a Q6 DSP for Wi-Fi firmware |
| RAM | 256 MB | Linux sees about 172 MB once firmware regions are reserved |
| Flash | 128 MB SPI-NAND | GigaDevice GD5F1GQ5REYIG **or** Dosilicon DS35Q1GA/DS35M1GA, depending on the unit |
| Switch | QCA8337 | wan + lan1-3, one SGMII link to the SoC |
| 2.4 GHz | IPQ5018 built-in radio | 2x2 Wi-Fi 6 |
| 5 GHz | QCN6102 (ath11k calls it QCN6122) | 2x2 Wi-Fi 6 |

Most choices in this port come back to two facts: 256 MB of RAM, and a SoC
whose fast paths (NSS, Wi-Fi offload) need out-of-tree Qualcomm code.

## 2. The base trees

Three starting points were considered for the daily image:

| Option | Kernel | NSS offload | Result |
|---|---|---|---|
| OpenWrt main | 6.18 | **None.** `qca-nss-dp`/`qca-ssdk` were removed (PR #22381); ipq50xx uses the upstream `stmmac` Ethernet driver + DSA | Boots and has Wi-Fi once fixed, but no hardware acceleration |
| OpenWrt 25.12 + mufeng05's NSS patches | 6.12 | Old-style `qca-nss-dp` + `qca-ssdk` | Not OpenWrt main, does not support this board, and the patch set does not carry over to main |
| **kuncy7/openwrt-nss-edma `c3po-tag-8021q`** | 6.18 | NSS rebuilt on top of main's upstream drivers | **Used.** Tested by its author on 15+ IPQ5018 boards |

The kuncy7 tree is "OpenWrt main + NSS". Instead of bringing back the old
Qualcomm Ethernet and switch drivers, it lets the NSS firmware take over
main's own drivers:

| Old NSS stack (25.12 era) | This base (main/6.18) |
|---|---|
| `kmod-qca-nss-dp` (virtual `dp1`/`dp2` ports) | `kmod-qca-dwmac-nss`: the same NSS data-plane API, on top of `stmmac` |
| `kmod-qca-ssdk` + swconfig | `qca8k` DSA + `qca-8021q` tagger; `qca-dsa-nss` gives each switch port a firmware VLAN interface |
| ECM kernel hooks (patches 0960-0966) | Already in the base, rebased to 6.18 |
| `/etc/init.d/nss-offload` | `nss-tools-dwmac`'s `nss` service + `/usr/sbin/nss-dwmac-up` |
| ath11k NSS patches for 6.12 | The base's ath11k NSS patches for the 6.18 backports |

What the base does **not** have is anything specific to this board: its DTS
fixes, flash driver, Wi-Fi board data, calibration rule and memory settings.
That is what `board/` adds.

Because the base follows OpenWrt main, images report themselves as
`SNAPSHOT` and install packages from the snapshots mirror. It is not a
release such as 25.12.x.

### The `upstream` flavor

The long-term goal is for official OpenWrt to run this board, so that official
snapshots and releases can be installed and upgraded with ASU/owut. The
`upstream` flavor builds exactly that future state: openwrt/openwrt `main`,
plus these branches merged on top by `scripts/setup-upstream.sh`:

| Branch (whooslizi/openwrt) | Content | Upstream |
|---|---|---|
| `rax3000q-dosilicon` | moves the Dosilicon SPI-NAND backport from mediatek to `generic/backport-6.18` | to be submitted |
| `rax3000q-wifi` | hzyitc's ath11k `smallbuffers` variant + RAX3000Q Wi-Fi on | [#21495](https://github.com/openwrt/openwrt/pull/21495) + draft |

The board data comes from the `rax3000q-bdf` branch of
whooslizi/firmware_qca-wireless until it is merged there. No NSS, no fullcone,
no LuCI extras: just the AP trim and first-boot defaults (section 11).

### The `release` flavor

`release` builds openwrt/openwrt `v25.12.7`, the current stable branch, with
the board added locally because 25.12.7 has the ipq50xx target but no
`cmcc_rax3000q`. `scripts/setup-release.sh` adds the board DTS, image
definition, network and upgrade hooks, caldata rule, BDF package, Dosilicon
driver and AP trim, adapted to 25.12's kernel 6.12 and its ESS/DSA network
layout.

It is not an upstream branch. It has no NSS and no fullcone, images are built
by hand here, and ASU/owut stays unavailable until the pieces in the `upstream`
flavor land in main. The Wi-Fi setup uses the normal `kmod-ath11k-ahb` and
firmware memory mode 1, like the 256 MB `cmcc_mr3000d-ci` on 25.12.

## 3. How the repo is put together

```
.github/workflows/build.yml GitHub Actions: public, keyless images
.gitlab-ci.yml              GitLab CI: private, keyed images
docs.md                     this file
files/                      AP overlay: 90-ap-local first-boot defaults + root password
scripts/
  ci-entry.sh               container entry: deps, unprivileged user, build.sh
  build.sh                  fetch base, flavor setup, apply-ap.sh, make, collect
  setup-upstream.sh         upstream flavor: PR branches, BDF, trim, feeds, checks
  upstream.config           upstream flavor .config seed
  setup-release.sh          25.12.7 port: DTS, device block, caldata, BDF, Dosilicon, checks
  release.config            release flavor .config seed
  apply-ap.sh               first-boot defaults + final .config checks
  deps.sh                   host packages for Ubuntu 24.04
  docker-build.sh           the same build locally in ubuntu:24.04
board/                      nss board support, copied from upstream (GPL-2.0)
  UPSTREAM                  source repo + commit + every local change
  config/cmcc_rax3000q.config   seed .config
  scripts/setup.sh          applies board/ to a base tree and checks it
  scripts/check-dts-labels.py   early DTS check
  scripts/mkboard2.py       builds the Wi-Fi board-2.bin files
  release-25.12/            25.12 port assets: board DTS, device block, Dosilicon patch
  openwrt/
    0001-cmcc-rax3000q-nss.patch   DTS + image.mk edits
    0002-sonic-fullcone-libnftnl.patch
    0003-kernel-config-trim.patch
    add-caldata.sh          Wi-Fi calibration rule (section 7)
    tree/                   files the base lacks, copied in as-is
    feeds/                  patch for the LuCI firewall app (fullcone UI)
  files/                    rootfs overlay: wireless, apk mirror, LuCI cards…
```

`board/` comes from
[ruoshui66697/openwrt-main-cmcc-rax3000q-618nss](https://github.com/ruoshui66697/openwrt-main-cmcc-rax3000q-618nss)
at the commit in `board/UPSTREAM`. Every local change to it is listed in that
file. The top level is this repo's own layer: the AP trim, the `upstream` and
`release` flavors and CI. The `upstream` flavor uses only two things from
`board/`: `openwrt/0003-kernel-config-trim.patch` and
`files/etc/config/wireless`. The `release` flavor uses
`board/release-25.12/`, `board/openwrt/tree/package/ipq-wifi-cmcc_rax3000q/`,
`board/openwrt/add-caldata.sh` and `board/files/etc/config/wireless`.

## 4. The build, step by step

`scripts/build.sh` runs the same way in GitHub Actions, GitLab CI, Docker and
on a plain Ubuntu machine. `FLAVOR` picks the base and the setup step:

1. **Fetch the base** at `BASE_REF` (shallow; default `c3po-tag-8021q` of
   kuncy7/openwrt-nss-edma, `main` of openwrt/openwrt for `upstream`, or
   `v25.12.7` for `release`) and write its commit to `out/base.txt`.
2. ***(nss)* `board/scripts/setup.sh`** (with `RESEED=1`):
   1. Applies `board/openwrt/0NNN-*.patch` in order. A patch that is already
      applied is skipped, so re-running is safe.
   2. Runs `add-caldata.sh` (section 7).
   3. Copies `board/openwrt/tree/` into the base.
   4. Copies `board/files/` into the image's rootfs overlay.
   5. Updates and installs feeds (packages, luci, nss), then patches the
      LuCI firewall app.
   6. Seeds `.config` from `board/config/cmcc_rax3000q.config` and runs
      `make defconfig`.
   7. **Checks** everything that matters for booting and offload: kconfig
      symbols, files, DTS contents, caldata offsets, packages that must *not*
      be selected. Any miss fails the job here, after about 10 minutes, not 2
      hours later.
   8. Prints a per-line report of what `defconfig` kept or dropped from the
      seed. Lines this run does not use show as `n/a`.

   ***(upstream)* `scripts/setup-upstream.sh`**:
   1. Fetches each branch in `FORK_BRANCHES` and deepens both histories until
      git finds where they meet, then merges it into the base. A branch that
      no longer merges cleanly fails the job here.
   2. Downloads the two board files from `BDF_URL` into
      `package/firmware/ipq-wifi/src/`, which the package copies in (until the
      ipq-wifi package is bumped to a firmware_qca-wireless commit that has
      them).
   3. AP trim, local only: the kernel config trim patch, and `-` entries for
      USB/ext4/`wpad-basic` plus `hostapd-mbedtls` appended to the device's
      `DEVICE_PACKAGES`.
   4. Ships `board/files/etc/config/wireless`: ath11k probes after
      uci-defaults has run, so without it the first-boot defaults find no
      radios to configure.
   5. Feeds (packages, luci), `.config` from `scripts/upstream.config`,
      `make defconfig`, and checks that the Dosilicon backport, both enabled
      Wi-Fi nodes, both caldata cases and the ipq-wifi package are there.

   ***(release)* `scripts/setup-release.sh`**:
   1. Installs `board/release-25.12/ipq5018-rax3000q.dts` and inserts
      `Device/cmcc_rax3000q` into `ipq50xx.mk`.
   2. Adds `cmcc,rax3000q` to `02_network` and `platform.sh`, runs
      `add-caldata.sh`, and copies the `ipq-wifi-cmcc_rax3000q` package from
      `board/openwrt/tree/package/`.
   3. Adds the Dosilicon patch to `patches-6.12`, ships
      `board/files/etc/config/wireless`, pins the packages and luci feeds from
      `feeds.conf.default`, seeds `.config` from `scripts/release.config` and
      runs `make defconfig`.
   4. Checks the DTS, device definition, hooks, both caldata cases, BDF files
      and Dosilicon patch before the build.
3. **`scripts/apply-ap.sh`**: installs the AP first-boot script with your
   build variables filled in, and checks the final `.config` for the flavor
   (section 11).
4. Stops here if `PREPARE_ONLY=true` (a manual run option, about
   10 minutes). Pushes always run the full build of all three flavors.
5. **Download sources** (3 tries), deleting truncated downloads.
6. **Prepare the kernel and check the DTS**: `check-dts-labels.py` makes sure
   every label the board DTS references exists in this kernel. That catches
   the most common breakage after a base update in minutes.
7. **`make`**. If it fails, it re-runs single-threaded and saves the last 400
   lines as `out/build-error.log`.
8. **Collect** the images, checksums, manifest and `final.config` into `out/`.

### CI

| | GitHub Actions | GitLab CI |
|---|---|---|
| Where | `rax3000q-build` branch of whooslizi/openwrt (public) | private GitLab project |
| Triggers | push to that branch; manual run once the workflow is on the default branch | push, manual, schedule |
| Wi-Fi key/root password | **none**: radios ship disabled | from masked CI variables |
| Jobs | matrix `nss` + `upstream` + `release`, 6 h limit | matrix `nss` + `upstream` + `release`, 3 h limit |
| Cache | `openwrt/dl` + ccache, per flavor | same |

GitHub artifacts of a public repo can be downloaded by anyone signed in, so
nothing secret may go into those images. `apply-ap.sh` treats an empty
`WIFI_KEY` as "Wi-Fi off": it drops the key and encryption lines from the
first-boot script and sets both radios `disabled`, rather than shipping an
open network.

## 5. Flash and boot

### Dosilicon SPI-NAND driver

Many units carry a Dosilicon DS35Q1GA or DS35M1GA flash chip instead of the
GigaDevice part the upstream DTS describes. Linux 6.18 has no driver for
Dosilicon (manufacturer id `0xE5`; the driver arrives in Linux 7.0). Without
it the flash is not found, no partitions appear, UBI cannot attach, and the
router looks bricked after flashing.

The fix is a backport of Linux 7.0's `drivers/mtd/nand/spi/dosilicon.c`
(commit `a75a1dec037f`). OpenWrt main already carries it, but only in
mediatek's patch folder.

- *(nss)* `board/openwrt/tree/target/linux/qualcommax/patches-6.18/0810-…Dosilicon….patch`:
  the same file, in qualcommax's own folder so it doesn't collide with
  mediatek's copy. Number 0810 puts it after the generic Etron driver patch,
  whose Makefile line is its context.
- *(upstream)* branch `rax3000q-dosilicon` moves mediatek's copy to
  `generic/backport-6.18/438-v7.0-…` so every target gets it. It also refreshes
  its context and the pending Etron patch that now applies after it. Mediatek's
  resulting source is unchanged.
- *(release)* `board/release-25.12/0810-…Dosilicon….patch`: the same driver
  for 6.12. The 6.18 read and program macros do not exist in 6.12's
  `spinand.h`, so it uses the older `X4`/`X2`/`OP` variants.
- Chip facts: vendor `0xE5`, DS35Q1GA id `0x71`, DS35M1GA id `0x21`,
  1 Gbit, 2048-byte pages, 64-byte OOB, 4-bit ECC per 512 bytes.

### DTS flash and boot fixes

| Change | Why | nss | upstream | release |
|---|---|---|---|---|
| `nand-ecc-strength` **4** | The vendor U-Boot writes with 4-bit ECC per 512 bytes on both chips, and the bootable vendor DTS says 4. A different strength in Linux can't read what U-Boot wrote | `0001` patch | see below | DTS explicit 4/512 |
| `ubi.mtd=rootfs` in boot args | The bootable vendor image passes it; the stock U-Boot does not always | `0001` patch | not needed so far | not needed so far |

ECC in `upstream`: since OpenWrt PR #24763, the QPIC controller's default
strength depends on the flash's spare (OOB) area: 4 below 80 bytes, 8 above.
The Dosilicon chip has 64 bytes, so it gets ECC4 without any change. The
GigaDevice GD5F1GQ5REYIG has 128 bytes and gets ECC8, which doesn't match
U-Boot. Branch `rax3000q-nand-ecc` sets 4 explicitly. It is not in the
build and is waiting for a test on a GigaDevice unit, because the board's
original port was submitted for a GigaDevice unit with 8.

ECC in `release`: the board DTS sets `nand-ecc-strength = <4>` and
`nand-ecc-step-size = <512>` explicitly, matching the vendor bootloader for
both flash chips.

Unchanged from upstream because they are already right: the switch port
mapping (wan=port1, lan1=port2, lan2=port4, lan3=port5), buttons, LEDs,
serial pins and flash partitions.

Two harmless messages: `UBI error: cannot attach mtd15` (the boot args name
`ubi.mtd=rootfs` twice; the second attach fails with `-EBUSY`), and status
LEDs that stay dark (by DTS design, only green:wan shows link).

## 6. Wired network and NSS offload (nss)

The `upstream` flavor routes on the CPU through main's `stmmac` + `qca8k`
drivers, with the same interfaces and the same port mapping. The `release`
flavor routes on the CPU through 25.12's ESS `switch` and `dp2` nodes plus
`qca8k` DSA, with the same interfaces and port mapping.

### How the path works

The switch connects to the SoC's `gmac1` over SGMII. Linux's `qca8k` DSA
driver exposes `wan` and `lan1-3` as normal interfaces. With NSS on:

- `qca-dwmac-nss` takes the data path of `stmmac` (`eth0`) and hands it to
  the NSS firmware.
- `qca-8021q` tags traffic to the switch with VLANs, and `qca-dsa-nss`
  creates a firmware VLAN interface for each port, so the NSS knows which
  port a packet belongs to.
- **ECM** (Enhanced Connection Manager) watches connections in Linux. Once a
  connection is established it pushes a rule to the NSS firmware, which then
  forwards that flow without the CPU.

### What the board adds

- **`#include "ipq5018-nss.dtsi"`** in the board DTS. Without it there is no
  `nss@40000000` node, `qca-nss-drv` never starts, and nothing errors: the
  router just routes on the CPU.
- **NSS memory region 16 → 8 MiB**: the vendor 256 MB firmware uses 8 MiB too,
  and it is enough for full speed.
- **Config**: `kmod-qca-dwmac-nss`, `kmod-qca-nss-drv`, `kmod-qca-nss-ecm`,
  `kmod-qca8337-nss`, `nss-firmware` 12.5, `NSS_MEM_PROFILE_LOW`.
- **`nss-tools-dwmac=y`**, not `=m`: this package is the service that actually
  starts the firmware. `=m` builds the package but leaves it out of the image,
  which looks exactly like not selecting it.

### Measured on the device

- `phys_if 1: started dev=eth0 fw_link=up`; firmware forwarding counters grow
  under a real download.
- About 101 million IPv4 packets through the NSS with zero drops; about 0.26%
  of packets fall back to the CPU (connection setup and exceptions).
- ECM: 71 accelerated connections (62 TCP/9 UDP), 96000 stats requests,
  0 failures.

The ceiling is **about 911 Mbit/s** of routed traffic: there is one SGMII link
between switch and SoC, and WAN and LAN traffic share it. That is the board's
wiring, not the offload.

If the NSS takeover fails, the router keeps routing on the CPU with the same
interfaces. `uci set nss.general.enabled='0'` makes that permanent. Keep
`firewall.@defaults[0].flow_offloading` off: an nftables flowtable takes
flows before ECM sees them.

## 7. Wi-Fi

| Radio | Kernel device | `wireless` section |
|---|---|---|
| 2.4 GHz (IPQ5018) | `platform/soc@0/c000000.wifi` | `radio0` |
| 5 GHz (QCN6102) | `platform/soc@0/b00a040.wifi` | `radio1` |

Both radios sit on the SoC's internal bus (AHB, not PCIe) and are driven by
`ath11k`. Their firmware runs on the Q6 DSP.

### Why it did not work in stock OpenWrt

Stock OpenWrt main ships this board with **no Wi-Fi**. There were five
separate causes, and any one of them is enough to break it:

| # | Cause | Symptom |
|---|---|---|
| 1 | The DTS disables the radios: `//256M RAM is too small for ath11k`. Upstream builds ath11k with its 512 MB memory settings, which would run a 256 MB board out of memory. | No `phy`, no `wlan` |
| 2 | `Device/cmcc_rax3000q` in `ipq50xx.mk` has no `DEVICE_PACKAGES`. Other ipq50xx boards in the same file have them; this one was left out. | No ath11k firmware and no board data file in the image |
| 3 | *(nss)* The DTS points the radios at `q6_wcss_pd1`/`q6_wcss_pd2`. These labels don't exist in the NSS base's 6.18 DTS, where the Q6 is one remoteproc. Main's DTS has them. | `dtc`: `Reference to non-existent node or label "q6_wcss_pd1"` |
| 4 | `11-ath11k-caldata` has no `cmcc,rax3000q` case, so it hits `*) exit 1`. On 6.18, ath11k refuses to start an AHB radio without its cal file. | `Could not find firmware .../cal-ahb-*.bin`, probe fails with `-12` |
| 5 | The first image shipped a 0-byte `/etc/config/wireless`. | Radios probe but nothing broadcasts |

The first test image of this port fixed 1-3 and still had no Wi-Fi. The
device logs pointed to cause 4: the board data matched (`board_id 0xff`) and
memory was fine; only the cal extraction rule was missing.

How each flavor fixes them:

| # | nss | upstream (`rax3000q-wifi` + BDF branch) | release |
|---|---|---|---|
| 1 | DTS on, memory mode 2, ath11k 256M + NSS LOW profiles (fixes 1-2) | DTS on, memory mode 1 (already in main), `kmod-ath11k-smallbuffers` from #21495 | DTS on, memory mode 1, normal `kmod-ath11k-ahb` |
| 2 | `DEVICE_PACKAGES` in `0001` (fix 3) | `DEVICE_PACKAGES := kmod-ath11k-smallbuffers ath11k-firmware-ipq5018-qcn6122 ipq-wifi-cmcc_rax3000q` | `DEVICE_PACKAGES` in the device block, local BDF package |
| 3 | `qcom,rproc = <&q6v5_wcss>` + reserved memory (fix 1) | not needed | not needed |
| 4 | `add-caldata.sh` (fix 4) | the same two raw extracts, shared with the CMCC PZ-L8 cases | `add-caldata.sh` |
| 5 | shipped `wireless` + first-boot repair (fix 5) | shipped `wireless` (build-time only, not in the PR) | shipped `wireless` + `90-ap-local` |

The fixes below describe the `nss` flavor. The `upstream` and `release`
differences are noted in each one.

### Fix 1: DTS, radios on and fitted into 256 MB

In `0001` (`ipq5018-rax3000q.dts`):

- `&q6v5_wcss`, `&wifi`, `&wifi1` set to `status = "okay"`.
- Both radios use `qcom,rproc = <&q6v5_wcss>`. The 5 GHz radio is the
  firmware's user PD 2, selected by the board's existing `boot-args`
  (with reset GPIO 27).
- New reserved memory for the 5 GHz radio: `q6_region_qcn6122_1` (13 MiB at
  `0x4d200000`) and `m3_dump_qcn6122_1` (1 MiB at `0x4df00000`), wired with
  `memory-region`/`memory-region-names`. This replaces `bdf-addr`/`m3-dump-addr`. Other 256 MB boards in the base (EX511 v2, AX3000T v2) use
  the same layout.
- `qcom,ath11k-fw-memory-mode` 1 → **2**: fewer firmware VDEVs (virtual
  interfaces) and peers, less memory. Mode 1 allows 8 VDEVs/128 peers. The
  NSS Wi-Fi path on 256 MB boards expects mode 2.
- `qcom,calibration-variant = "CMCC-RAX3000Q"` stays: it selects this board's
  entry in the board data file.

*(upstream)* Main's DTS already has `boot-args`, memory mode 1 and the
calibration variant. The branch only removes the "too small" comment and sets
the three nodes to `okay`, like #21495 does for the PZ-L8.

*(release)* Uses main's shape for this board: radios on, memory mode 1, the
25.12 property name `qcom,ath11k-calibration-variant`, and the legacy
`qcom,bdf-addr`/`qcom,m3-dump-addr` values. No reserved memory nodes are
needed on 6.12.

### Fix 2: memory settings

In `board/config/cmcc_rax3000q.config`:

- `CONFIG_ATH11K_MEM_PROFILE_256M=y`. The current base picks the ath11k
  profile at boot instead (256M on a 256 MB board); `setup.sh` checks that and
  marks the seed line `n/a`.
- `CONFIG_ATH11K_NSS_MEM_PROFILE_256M=y` and `CONFIG_NSS_MEM_PROFILE_LOW=y`
  for the NSS side. The NSS feed's list of LOW boards does not include this
  one, so the config sets it explicitly.
- `CONFIG_PACKAGE_ATH_DEBUG` is left off: the base's own config enables it,
  and it makes ath11k use noticeably more memory.

*(upstream)* None of these exist in main. The memory saving comes from
#21495's `smallbuffers` build of ath11k, a package variant that replaces
`kmod-ath11k`. `apply-ap.sh` checks that it is selected and the regular one
is not.

*(release)* Has neither `ATH11K_MEM_PROFILE_256M` nor `smallbuffers`; 25.12
builds normal `kmod-ath11k-ahb` and the DTS selects firmware memory mode 1.
The sibling `cmcc_mr3000d-ci` uses the same 256 MB setup on 25.12.

### Fix 3: firmware and board data in the image

`DEVICE_PACKAGES` added in `0001` (`ipq50xx.mk`):

- `ath11k-firmware-ipq5018-qcn6122`: the Q6 firmware (WLAN.HK.2.7.0.1).
- `ipq-wifi-cmcc_rax3000q`: this board's board data file (BDF), from
  `board/openwrt/tree/package/ipq-wifi-cmcc_rax3000q/`.

The BDF holds the board's RF tuning. The sources,
`src/board-cmcc_rax3000q.{ipq5018,qcn6122}`, are the community-published
vendor BDFs for this board (same as hzyitc/openwrt-redmi-ax3000).
`board/scripts/mkboard2.py` packs each into a `board-2.bin` under five names:

```
bus=ahb,qmi-chip-id=0,qmi-board-id=36
bus=ahb,qmi-chip-id=0,qmi-board-id=96
bus=ahb,qmi-chip-id=0,qmi-board-id=255,variant=CMCC-RAX3000Q
bus=ahb,qmi-chip-id=0,qmi-board-id=255
bus=ahb,qmi-chip-id=0
```

Vendor (QSDK) firmware looks for board ids 36/96; mainline ath11k reports 255
plus the DT variant. All five names cover both. The package installs to
`/lib/firmware/ath11k/{IPQ5018,QCN6122}/hw1.0/board-2.bin` and replaces the
generic file from the firmware package, as OpenWrt's own `ipq-wifi-*`
packages do.

*(upstream)* firmware_qca-wireless takes one entry per file, named the way
mainline asks for it:
`bus=ahb,qmi-chip-id=0,qmi-board-id=255,variant=CMCC-RAX3000Q`. The payloads
are the same bytes (IPQ5018 MD5 `87e009b1…`, QCN6122 `1971ec24…`), re-encoded
with `mkboard2.py --name` into `board-cmcc_rax3000q.{ipq5018,qcn6122}` on the
`rax3000q-bdf` branch. OpenWrt's generic `ipq-wifi` package installs them as
`ipq-wifi-cmcc_rax3000q`.

*(release)* Adds the same `DEVICE_PACKAGES` in
`board/release-25.12/ipq50xx-device.mk` and copies
`board/openwrt/tree/package/ipq-wifi-cmcc_rax3000q/` into `package/`, because
25.12's `ipq-wifi` package does not have this board.

### Fix 4: calibration extraction

`board/openwrt/add-caldata.sh` adds a `cmcc,rax3000q)` case to the base's
`/etc/hotplug.d/firmware/11-ath11k-caldata`:

| Firmware file | Read from | Offset | Size |
|---|---|---|---|
| `ath11k/IPQ5018/hw1.0/cal-ahb-c000000.wifi.bin` | `0:art` | `0x1000` | 128 KiB |
| `ath11k/QCN6122/hw1.0/cal-ahb-b00a040.wifi.bin` | `0:art` | `0x26800` | 128 KiB |

On the device both offsets hold real data and everything from `0x46800` is
blank (`0xFF`), so these are exactly two 128 KiB blobs.

They are copied **raw**. Most boards then write the MAC address and regdomain
into the cal file. Here that breaks things: this blob starts with the board's
own RF tables, `ath11k_patch_mac` overwrites bytes `0x0e-0x13`, the firmware
crashes in `phyrf_reset.c`, and both radios fail with
`failed to receive wmi unified ready event: -110`. The vendor image also copies
the blob unchanged.

This was a hunk in the `0001` patch. It is a script now because upstream keeps
adding boards next to the old patch context, which broke the hunk. The script
finds the two firmware entries by name, does nothing if the case is already
there, and fails unless it added exactly two cases.

*(upstream)* The PZ-L8 cases from #21495 read the same offsets the same way,
so `rax3000q-wifi` adds `cmcc,rax3000q` next to them.

*(release)* Runs the same `add-caldata.sh`; the 25.12 script has the same two
firmware selectors.

### Fix 5: a working config, and repair after upgrades

- `board/files/etc/config/wireless` ships both radios enabled with fixed
  paths, country, channel and width. Upstream ships an empty file.
- `board/files/etc/uci-defaults/99-rax3000q-firstboot`: after a sysupgrade
  that keeps settings, an old empty `wireless` file can hide the shipped one.
  This script restores it from `/rom`, re-detects both radio paths and removes
  any `disabled` flag.

*(release)* Ships `board/files/etc/config/wireless` and uses the same
`90-ap-local` first boot defaults. It does not ship the
`99-rax3000q-firstboot` repair.

### hostapd: `hostapd-mbedtls`

`DEVICE_PACKAGES` swaps `wpad-basic-mbedtls` for the full `hostapd-mbedtls`.
The choices:

1. `wpad-basic-mbedtls` (OpenWrt default): no 802.11v. `hostapd -t` rejects
   `bss_transition`/`wnm_sleep_mode`.
2. **`hostapd-mbedtls`** (this repo): the full feature set (WPA3/SAE,
   802.11k/v/r) without wpa_supplicant. The board author ran this on the
   device before switching to wpad for mesh.
3. `wpad-mbedtls` (upstream board repo): adds wpa_supplicant, which only
   client mode and 802.11s mesh use. It costs about 3 MiB of RAM, so this
   AP build leaves it out. No mesh and no Wi-Fi client (repeater) mode as a
   result.

Both access points run in one hostapd process (`hostapd -s -g`); each radio
keeps its own 802.11k neighbour table.

### Roaming: 802.11k/v/r

Set on both access points: `ieee80211k`, `rrm_neighbor_report`,
`rrm_beacon_report` (11k); `bss_transition`, `wnm_sleep_mode` (11v);
`ieee80211r`, `mobility_domain a1b2`, `ft_over_ds` (11r).

802.11r only switches on with encryption: wifi-scripts skip it unless the
network uses WPA2 or newer. The board's shipped config is an open network, so
11r does nothing there. This AP build always sets a key (`sae-mixed`), so 11r
is active. Use the same `mobility_domain` and key on every AP clients should
roam between.

### NSS Wi-Fi offload (nss)

`CONFIG_ATH11K_NSS_SUPPORT=y` and `CONFIG_NSS_DRV_WIFIOFFLOAD_ENABLE=y` send
Wi-Fi traffic through the NSS processor instead of the CPU. Checked on the
device: `/sys/module/ath11k/parameters/nss_offload=1` and `frame_mode=2`
(Ethernet frame mode for the NSS Wi-Fi path), with 43 million packets sent
through NSS. If the offload fails to start, the radios fall back to the
normal kernel path and keep working, with more CPU load.

### Bandwidth

Both radios are 2x2. Peak link rates (HE-MCS 11, 2 streams, 0.8 µs guard
interval):

| Radio | Width | Peak link rate | Notes |
|---|---|---|---|
| 2.4 GHz | HE20 | 287 Mbit/s | **this AP build's default** |
| 2.4 GHz | HE40 | 574 Mbit/s | board default; crowded 2.4 GHz rarely holds 40 MHz |
| 5 GHz | HE80 | 1201 Mbit/s | **this AP build's default**, channel 149 |
| 5 GHz | HE160 | 2402 Mbit/s | board default |

Why 5 GHz uses channel 149 at HE80: the default country is NZ, and in its
rules (wireless-regdb) the 5 GHz band splits into:

| Channels | Max width | Power limit | DFS |
|---|---|---|---|
| 36-48 | 80 MHz | 30 dBm | no |
| 52-64 | 80 MHz | 27 dBm | yes |
| 100-144 | 160 MHz | 27 dBm | yes |
| **149-165** | 80 MHz | **36 dBm** | **no** |

On DFS channels (shared with radar) the AP must listen for radar for about
60 s before the 5 GHz network appears, after every boot and channel change,
and has to move if radar shows up. Channel 149 (149-161 at 80 MHz) has no DFS
and the highest power limit. Neighbouring networks also tend to default to 36. The radio
itself transmits well below either limit, so the higher limit mainly means
NZ never caps it. 160 MHz is only possible across DFS channels in NZ.

Measured on the device with HE160: a client connected at HE-MCS 9,
1921.5 Mbit/s link rate. Real throughput is lower than the link rate, often
60-70% of it in good conditions.

To trade boot time for speed, move to channel 36 at 160 MHz (spans 36-64,
so the 60 s radar wait applies):

```sh
uci set wireless.radio1.channel='36'
uci set wireless.radio1.htmode='HE160'
uci commit wireless && wifi reload
```

Allowed channels, widths and power depend on the `country` you set
(`COUNTRY`, default `NZ`). One caveat: the calibration data is copied
without removing its own regdomain (section 7, fix 4), so check
`iw reg get` on the router to see what the firmware actually applies.

## 8. Fitting in 256 MB

Upstream disabled Wi-Fi because 256 MB looked too small. It fits, with these
savings:

| Change | Where | Saves |
|---|---|---|
| ath11k 256M profile, NSS LOW profile, firmware memory mode 2 | config, DTS | What makes Wi-Fi fit at all |
| `coherent_pool` 2M → 512K | DTS boot args | About 8 MB (the old firmware loader that needed it is gone; 2M really cost three 2 MiB pools, one doubled) |
| NSS region 16 → 8 MiB | DTS | 8 MiB |
| No `ATH_DEBUG` | config | ath11k debug memory |
| No USB/ext4/losetup | `DEVICE_PACKAGES` with `-` entries | About 1 MiB resident: the ipq50xx defaults add them, but this board has no USB and uses UBIFS |
| No JFFS2, no BPF syscall/JIT | `0003-kernel-config-trim.patch` | About 0.6-0.8 MiB of kernel. Nothing here uses them; classic BPF stays for socket filters |
| zram swap | config | Compressed swap in RAM for peaks |
| `hostapd-mbedtls` instead of `wpad-mbedtls` | `0001`, config | About 3 MiB: no wpa_supplicant |
| No nssinfo/`qca-nss-netlink` | config | The netlink module is no longer loaded at boot |
| No UPnP, SQM (+ NSS qdisc modules), iperf3, Chinese packs, Argon | config | Daemons and modules an AP does not need |

Measured with the upstream board build (before the last three rows): about
31-40 MiB available while running, zram barely used, 59-60 °C, load about
0.17. This repo's `nss` build with both radios up showed about 38 MiB
available after 20 hours.

*(upstream)* The `upstream` flavor has the USB/ext4, JFFS2/BPF and hostapd
rows, zram, and `smallbuffers` in place of the NSS/profile rows. It has not
been measured yet; collecting those numbers is what it is for. Official
snapshots won't have the trim rows, so they will have a little less free.

*(release)* Has the USB/ext4, JFFS2/BPF and hostapd rows, zram, and normal
ath11k with firmware memory mode 1. No NSS rows apply. It has not been
measured yet.

The `DEVICE_PACKAGES` minus entries (`-kmod-usb3` …) are standard OpenWrt
syntax for removing a target default; `setup.sh` also forbids those packages
from coming back.

## 9. Fullcone NAT (nss)

Fullcone NAT lets any outside host reach a mapped port once an inside client
has opened it. That helps games, P2P and VoIP behind the router. It comes from
[mufeng05/openwrt-sonic-fullcone](https://github.com/mufeng05/openwrt-sonic-fullcone)
(6.18 support):

- Kernel patches `984`-`987` in `tree/target/linux/generic/hack-6.18/`.
- `firewall4`, `nftables` and `libnftnl` patches in `tree/package/…`.
- `0002-sonic-fullcone-libnftnl.patch` adds `PKG_FIXUP:=autoreconf` to libnftnl,
  which the fullcone patch needs to build.
- The LuCI firewall UI patch, from `board/openwrt/feeds/luci-app-firewall/`.
- `board/files/etc/uci-defaults/16-rax3000q-fullcone` turns it **on** for every
  masquerading zone, on every flash.

Checked on the device: `nft list ruleset` shows fullcone rules in `dstnat_wan`
and `srcnat_wan`, alongside working NSS/ECM. Untested: long heavy-NAT behaviour.
ECM hands established connections to the firmware, which bypasses later
conntrack work, fullcone's included. To turn it off:

```sh
uci set firewall.@defaults[0].fullcone='0'
uci set firewall.@zone[1].fullcone='0'
uci commit firewall && /etc/init.d/firewall restart
```

A reflash turns it back on (the uci-defaults script runs again).

## 10. Small userland fixes (nss)

| Fix | Problem | Where |
|---|---|---|
| USTC apk mirror | Snapshot images need a snapshots mirror. TUNA does not mirror snapshots (all 404). `CONFIG_VERSION_REPO` is silently dropped unless `IMAGEOPT` and `VERSIONOPT` are on, so all three are set, and `distfeeds.list` is also shipped as a file | config, `board/files/etc/apk/…` |
| `CONFIG_FEED_nss=m` | The local nss feed was written into the router's package list as an official URL that does not exist, so `apk update` reported `1 unavailable`. `m` comments out the repository line but still builds the packages | config |
| First-boot repair | A kept-settings upgrade can carry over an empty `wireless` or an old mirror. `99-rax3000q-firstboot` fixes both from `/rom` | `board/files/etc/uci-defaults/` |
| LuCI overview cards | CPU, network speed, NSS throughput, thermal and zram cards. The first three originally kept state between polls and showed stale or zero values after a page reload; they now measure inside each `load()` call, like the stock cards | `board/files/www/…/include/` |

Harmless log messages: procd cannot find `firmware-2.bin` (ath11k uses
`q6_fw.mbn`), `modprobe ath11k_pci` fails (this board has no PCI radio), and
the LuCI NSS card and `/sys/kernel/debug/qca-nss-drv/stats/` show NSS
counters without `nssinfo`, which this build leaves out.

## 11. The AP layer (all flavors)

On top of any base, this repo builds an **AP-first image that keeps
router mode**.

Compared with the upstream board repo, the `nss` seed config
(`board/config/cmcc_rax3000q.config`) drops everything an AP does not need.
`scripts/upstream.config` and `scripts/release.config` start from the same
list without the NSS and fullcone parts:

- Removed: Chinese LuCI packs, the Argon theme, UPnP, SQM (and its NSS qdisc
  modules), `tc-full`, `iperf3`, `dumpimage`, `nssinfo` and its netlink
  module, and wpa_supplicant (`hostapd-mbedtls` instead of `wpad-mbedtls`).
- Kept: `luci`, `luci-app-firewall`, `firewall4`, `dnsmasq`,
  `odhcpd-ipv6only`, fullcone NAT (nss only), `zram-swap`, so the box still
  works as a router.

`files/etc/uci-defaults/90-ap-local`, filled in by `scripts/apply-ap.sh`:

| Setting | Default | Build variable |
|---|---|---|
| Hostname | `RAX3000Q` | `ROUTER_HOSTNAME` |
| LAN IP | `36.36.36.1` (/24) | `LAN_IP` |
| SSIDs | `RAX3000Q`/`RAX3000Q-5G` | `WIFI_SSID` |
| Security | WPA2/WPA3 mixed (`sae-mixed`) | `WIFI_KEY`; empty = both radios disabled |
| Country | `NZ` | `COUNTRY` |
| 2.4 GHz | auto channel, HE20 | LuCI |
| 5 GHz | channel 149, HE80 | LuCI |
| Root password | none | `ROOT_PASSWORD` (optional) |
| Timezone | Asia/Ho Chi Minh | none |

`36.36.36.1` is a joke default, not a private address: `36.0.0.0/8` belongs
to real networks on the internet (APNIC). It works as a LAN, but devices
behind the router can no longer reach real hosts in `36.36.36.0/24`, since
those addresses now point at the LAN. For a normal setup, build with a private
`LAN_IP` such as `192.168.50.1` (or change it in LuCI).

It runs once. A marker (`system.ap_local_done`) stops later upgrades from
overwriting changes made in LuCI.

`ROOT_PASSWORD` is hashed at build time (SHA-512 crypt), and only the hash is
written into the image and then into `/etc/shadow`. Without it, root has no
password until you set one in LuCI.

`apply-ap.sh` then checks that the board-critical options for the flavor
are still on, and that the removed packages really are gone.

The Wi-Fi key is baked into the image, so keyed builds belong in a private
project (GitLab). Public GitHub builds run without a key (section 4).

## 12. Recommended use: AP with a weekly reboot

### What happens in router mode

In longer real-world use, this router works best as an **access point
behind another router**, not as the main router. Used as the main router,
even with this trimmed build, connections start to go wrong after a while:
pages stall, clients lose their connection and Wi-Fi clients drop off.
Rebooting fixes it, for a while.

The cause is most likely memory. Linux only gets about 172 MB of the 256 MB,
and Wi-Fi firmware, NSS and the kernel take a large share of that before
anything else runs. Router mode then adds work that grows with use:

- **Connection tracking and NAT**: every connection through the router gets
  an entry. A busy home network (phones, streaming, games, P2P) keeps
  thousands open, and fullcone NAT keeps mappings alive longer.
- **ECM and the NSS firmware**: each offloaded connection also takes space in
  the NSS rule tables (512 IPv4/512 IPv6 by default). Connections over that
  fall back to the CPU.
- **dnsmasq, odhcpd and firewall4**: DNS cache, DHCP leases, and the
  nftables ruleset.
- **Memory fragmentation over days**: the Wi-Fi and network drivers need
  blocks of memory that are contiguous (all in one piece). After long uptime
  free memory is split into small pieces, and these requests can fail even
  when `free` still shows some memory available. When they fail, packets
  drop and clients disconnect.

zram swap helps with peaks, but cannot fix the last point.

### Why AP mode helps

As an AP, the router only bridges Wi-Fi to the wired LAN. The main router
does NAT, firewall, DHCP and DNS. On this box that means:

- no NAT and almost no connection tracking (bridged traffic is not routed),
- `firewall`, `dnsmasq` and `odhcpd` can be switched off entirely,
- RAM use stays flat instead of growing with the number of connections.

What is left is the job this hardware does well: two Wi-Fi 6 radios with the
NSS Wi-Fi offload.

### Why the image still ships in router mode

The image is still built to start as a router, on purpose. A router out of
the box is easy to set up: it has a fixed address (`36.36.36.1`) and its
own DHCP server, so you plug a computer into a LAN port (or join its Wi-Fi),
get an address, and open LuCI. That works with nothing else connected.

If it were built as an AP from the start, there would be no easy first
login:

- it would have no address of its own until the main router gave it one,
  so you would first have to find it in the main router's client list;
- with no main router connected, or a misconfigured one, it would have no
  address at all, and the only way in would be a reset or the serial
  console;
- a wrong guess in the build settings (LAN range, gateway) could leave it
  unreachable after flashing.

So the build keeps router mode as a safe starting point that always lets you
in, and you switch it to AP mode yourself in a couple of minutes once it is
running. If anything goes wrong, `firstboot -y && reboot` brings back the
reachable router-mode defaults.

### Switching to AP mode

Plug a cable from your main router into one of the **LAN** ports (not WAN).
Then, in LuCI or over SSH:

```sh
# LAN gets its address from the main router
uci set network.lan.proto='dhcp'
uci -q delete network.lan.ipaddr
uci -q delete network.lan.netmask
uci -q delete network.lan.gateway
# no DHCP server here: the main router hands out addresses
uci set dhcp.lan.ignore='1'
uci commit
# stop the router-only services and keep them off after reboots
for s in dnsmasq odhcpd firewall; do /etc/init.d/$s disable; /etc/init.d/$s stop; done
reboot
```

After the reboot the router is no longer at `36.36.36.1`: find its new
address in the main router's list of clients. A static address (keep
`proto='static'`, set `ipaddr` in the main network and `gateway`/`dns` to
the main router) is easier to find later.

To go back to router mode, re-enable the three services and restore the
static LAN settings, or reset to defaults with `firstboot -y && reboot`.

The Wi-Fi network stays the same. 802.11k/v/r keep working, and with the
same SSID, key and `mobility_domain` on several APs, clients roam between
them.

### Weekly reboot

Even as an AP, a scheduled reboot resets memory fragmentation before it
causes problems. Once a week, at night, is enough:

```sh
# Monday 04:00 local time.  The sleep + touch stops a reboot loop if the
# clock jumps back to 04:00 before NTP has synced after boot.
echo '0 4 * * 1 sleep 70 && touch /etc/banner && reboot' >> /etc/crontabs/root
/etc/init.d/cron enable
/etc/init.d/cron restart
```

The time is the router's local time (System → System → Timezone in LuCI;
this build sets Asia/Ho Chi Minh). A reboot takes a minute or two;
Wi-Fi clients reconnect on their own.

### Keeping an eye on memory

```sh
free -m                                        # "available" should stay above ~20 MB
grep -E 'MemAvailable|SwapFree' /proc/meminfo
cat /proc/buddyinfo                            # few counts in the right-hand columns = fragmented
logread | grep -i -e 'page allocation failure' -e 'out of memory' -e oom
```

`page allocation failure` or OOM messages in the log mean the router ran out
of usable memory: reboot it, and reboot more often if they come back.

## 13. When a base moves

The `nss` and `upstream` bases move, and every build takes the latest commit
unless `BASE_REF` pins one. `release` defaults to `v25.12.7`; pin it or move
it on purpose. For `nss`, what breaks first, in order of likelihood:

1. **`0001` patch context** (DTS, `ipq50xx.mk`): upstream changes the files
   around it. `setup.sh` fails at "Applying edits".
2. **DTS labels**: a renamed node in the base's `.dtsi` files.
   `check-dts-labels.py` fails right after the kernel is prepared.
3. **Kconfig symbols**: a renamed option makes `defconfig` drop it. The seed
   report shows `DROPPED`, and the check fails if the option is critical.
4. **The caldata script**: if the firmware file names change,
   `add-caldata.sh` fails instead of silently skipping.

`setup.sh` catches 1, 3 and 4 within the first 10 minutes of a build. To get back to a working
build, set `BASE_REF` to the last good commit from an earlier `out/base.txt`.

For `upstream`, the risk is a PR branch that no longer merges into `main`,
which fails `setup-upstream.sh` at "Merging". Rebase that branch onto
`main` and push it. The build picks it up on the next run.

For `release`, `setup-release.sh` fails early if the `cmcc_pz-l8` anchor in
`ipq50xx.mk`, the `02_network` or `platform.sh` context, the caldata
selectors or the spinand patch context change.

Last `nss` base checked: `413c855` (2026-12-03, kernel 6.18.64). Last
`upstream` setup check: `4da3c160d8` (2026-12-10, kernel 6.18.66). Last
`release` prepare check: `v25.12.7` (`9b2171e`, 2026-12-20, kernel 6.12).

## 14. Known limits and risks

- *(upstream)* **Test image.** It carries unmerged PR branches, has no NSS,
  and has no measured memory figures yet. Boot the initramfs first.
- *(release)* **Hand port.** 25.12.7 has no `cmcc_rax3000q` upstream; this
  image is not an official release, has no NSS, no measurements yet and manual
  sysupgrade only. Boot the initramfs first.
- *(nss)* **Memory mode 2** limits firmware VDEVs and peers: a few SSIDs per radio and
  a home's worth of clients are fine, dozens of SSIDs are not.
- **RAM is tight.** Extra SSIDs and extra packages eat into what is left.
  As the main router it degrades over time; use it as an AP and reboot it
  weekly (section 12).
- **No mesh, no Wi-Fi client mode**: there is no wpa_supplicant. Install
  `wpad-mbedtls` in the config and rebuild if you need either.
- **About 911 Mbit/s wired routing ceiling** (one SGMII link), with NSS. The
  `upstream` flavor routes on the CPU and will be lower.
- **Kernel modules must match the image.** Modules from the official feeds
  will not load (different kernel build). Add what you need to the config
  and rebuild.
- *(nss)* **Fullcone + ECM** under long heavy load is untested (section 9).
- **Keyless GitHub images** boot with both radios disabled: set a key in
  LuCI and enable them.
- **The first flash needs U-Boot and TFTP.** The vendor A/B boot slots are
  untouched, so the other slot can still boot. Back up every partition first,
  `0:ART` above all: it holds the Wi-Fi calibration and cannot be recreated.

## 15. Checking a running router

```sh
# flash and boot
dmesg | grep -i spi-nand                     # "... SPI NAND was found. 128 MiB"

# wired + NSS (nss flavor)
cat /sys/kernel/debug/qca-dwmac-nss/status   # phys_if 1: started dev=eth0
logread -e nss                               # "NSS wired plane + ECM up"
cat /sys/kernel/debug/ecm/ecm_nss_ipv4/tcp_accelerated_count   # > 0 under traffic

# Wi-Fi
ls /sys/class/ieee80211/                     # phy0 phy1
ls -l /lib/firmware/ath11k/*/hw1.0/cal-ahb-*.bin   # two 131072-byte files
dmesg | grep -i ath11k | tail                # no "-110", no "-12"
iwinfo                                       # both APs, channel, width, rate
cat /sys/module/ath11k/parameters/nss_offload   # 1 (nss flavor)

# NAT and memory
nft list ruleset | grep fullcone             # dstnat + srcnat rules (nss flavor)
free -m                                      # "available" well above 20 MB
```

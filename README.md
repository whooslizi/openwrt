# rax3000q-ap

OpenWrt **main** (kernel 6.18 + Qualcomm NSS offload) for the **CMCC RAX3000Q/RAX3000-QY**
(IPQ5018 + QCA8337 + QCN6102, 256 MB RAM, 128 MB SPI-NAND), built as an **AP-first image that
keeps router mode**: both radios working, LuCI, firewall, DHCP/DNS, without the extras that only
eat RAM on a 256 MB board.

Official OpenWrt ships this board with Wi-Fi disabled (`256M RAM is too small for ath11k`) and
without a driver for the Dosilicon flash many units carry. The board support in [`board/`](board/)
fixes both; this repo wraps it in a reproducible build with CI.

## What you get

| | |
|---|---|
| Base | [kuncy7/openwrt-nss-edma](https://github.com/kuncy7/openwrt-nss-edma) `c3po-tag-8021q` (OpenWrt main + NSS on 6.18) |
| Board support | vendored from [ruoshui66697/openwrt-main-cmcc-rax3000q-618nss](https://github.com/ruoshui66697/openwrt-main-cmcc-rax3000q-618nss), see [`board/UPSTREAM`](board/UPSTREAM) |
| Flash | GigaDevice **and** Dosilicon DS35Q1GA/DS35M1GA SPI-NAND |
| Wi-Fi | both radios, ath11k on the 256 MB memory profile, NSS Wi-Fi offload, `hostapd-mbedtls` (WPA3, 802.11k/v/r, no supplicant) |
| Router mode | LuCI (English, bootstrap theme), firewall4, dnsmasq, odhcpd, fullcone NAT |
| RAM helpers | zram swap, no USB/ext4 modules |
| Removed | Argon theme, Chinese language packs, UPnP, SQM, iperf3, nssinfo, wpa_supplicant/mesh |

First boot defaults (set once, never re-applied over your LuCI changes):

| Setting | Default | Change with |
|---|---|---|
| LAN IP | `36.36.36.1` | `LAN_IP` |
| SSIDs | `RAX3000Q`/`RAX3000Q-5G` | `WIFI_SSID` |
| Wi-Fi security | WPA2/WPA3 mixed (`sae-mixed`) | `WIFI_KEY` (required) |
| Country | `NZ` | `COUNTRY` |
| Root password | none (set in LuCI) | `ROOT_PASSWORD` |
| 5 GHz | ch 149, HE80 (no DFS wait, highest NZ power limit) | LuCI |
| Timezone/hostname | Asia/Ho Chi Minh/`RAX3000Q` | `ROUTER_HOSTNAME` |

> **Keep your repo private.** The Wi-Fi key is baked into the image, so anyone who can download
> the build artifacts can read it.

## Flavors

| `FLAVOR` | Base | For |
|---|---|---|
| `nss` (default) | the NSS tree above + [`board/`](board/) | daily use: NSS offload, fullcone NAT |
| `upstream` | [openwrt/openwrt](https://github.com/openwrt/openwrt) `main` + the rax3000q PR branches from [whooslizi/openwrt](https://github.com/whooslizi/openwrt) (`rax3000q-dosilicon`, `rax3000q-wifi` = [#21495](https://github.com/openwrt/openwrt/pull/21495) smallbuffers + Wi-Fi on), BDFs from the `rax3000q-bdf` branch of [whooslizi/firmware_qca-wireless](https://github.com/whooslizi/firmware_qca-wireless) | a test image to collect boot/Wi-Fi/memory data for the upstream PRs; no NSS, no fullcone |

Both get the same AP trim (no USB/ext4/JFFS2/BPF JIT, `hostapd-mbedtls`) and first-boot defaults.
`upstream` does its setup in [`scripts/setup-upstream.sh`](scripts/setup-upstream.sh), which merges
the branches into current `main`; a branch that no longer merges fails the job in the setup step.
Boot its initramfs first. kmods from the official snapshot feeds will not load on either flavor
(different kernel config).

## Build

Every route runs the same scripts: `board/scripts/setup.sh` (board patches, feeds, verification),
then `scripts/apply-ap.sh` (first-boot defaults + checks), then `make`.

### GitLab CI

1. Push this repo to a **private** GitLab project.
2. **Settings → CI/CD → Variables**: add `WIFI_KEY`, optionally `ROOT_PASSWORD` (Masked;
   *Protected* variables only reach protected branches such as `main`).
3. Every push builds the full image for both flavors (two parallel jobs, twice the compute
   minutes). For a quick check only, **Build → Pipelines → Run pipeline**
   with `PREPARE_ONLY=true` (~10 min).
4. Download `out/` from the artifacts of the `build: [nss]` or `build: [upstream]` job.

Default runner is `saas-linux-medium-amd64` (4 vCPU, 50 GB). Hosted jobs are killed after
**3 hours** and use compute minutes (medium costs 2× per minute; check *Usage Quotas*). If either
bites, register your own runner (Docker executor) and set `RUNNER_TAG` to its tag.

### Locally (Docker/Podman)

Needs ~30 GB free and a few hours on 4 cores.

```sh
WIFI_KEY='your-wifi-key' ./scripts/docker-build.sh
# check only:
WIFI_KEY='your-wifi-key' PREPARE_ONLY=true ./scripts/docker-build.sh
# upstream test image:
WIFI_KEY='your-wifi-key' FLAVOR=upstream ./scripts/docker-build.sh
```

Images land in `out/`. Re-running reuses `openwrt/` (incremental). Use a separate clone of this repo
per flavor locally: both write `openwrt/` and `out/`.

On a plain Ubuntu/Debian box without containers: `scripts/deps.sh`, then as a **non-root** user
`WIFI_KEY='...' scripts/build.sh`.

### Build variables

| Variable | Default | |
|---|---|---|
| `WIFI_KEY` | — | **required**, 8–63 chars, no `'` `\|` `\` |
| `WIFI_SSID` | `RAX3000Q` | max 29 chars, 5 GHz gets `-5G` |
| `LAN_IP` | `36.36.36.1` | a public range, for fun: real `36.36.36.x` hosts become unreachable from the LAN; use `192.168.x.1` for a normal setup |
| `COUNTRY` | `NZ` | 2-letter Wi-Fi regulatory code |
| `ROOT_PASSWORD` | — | optional; only its SHA-512 hash goes into the image |
| `ROUTER_HOSTNAME` | `RAX3000Q` | |
| `FLAVOR` | `nss` | `nss` or `upstream`, see [Flavors](#flavors) |
| `BASE_REF` | `c3po-tag-8021q` / `main` | branch/tag/commit of the base; pin a commit for reproducible builds |
| `FORK_REPO`, `FORK_BRANCHES` | `whooslizi/openwrt`, `rax3000q-dosilicon rax3000q-wifi` | `upstream` only: branches merged into `main` |
| `BDF_URL` | raw `whooslizi/firmware_qca-wireless` `rax3000q-bdf` | `upstream` only: where the two board files come from |
| `PREPARE_ONLY` | `false` | `true` = prepare + verify only |
| `JOBS` | `nproc+1` | |

## Output

| File | Use |
|---|---|
| `*-squashfs-factory.ubi` | first flash, from U-Boot (`flash rootfs`) |
| `*-squashfs-sysupgrade.bin` | updates once this image is running |
| `*-initramfs-uImage.itb` | boots from RAM, writes nothing — test first |
| `final.config`, `base.txt`, `*.log` | exact config, base commit, build logs |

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

`0:ART` holds the Wi-Fi calibration. It cannot be recreated; keep copies off the router.

**2. Test from RAM.** UART 115200 8N1, interrupt U-Boot, PC on `192.168.10.19/24` with a TFTP
server serving the images:

```
tftpboot 192.168.10.19:openwrt-qualcommax-ipq50xx-cmcc_rax3000q-initramfs-uImage.itb
bootm
```

Then check:

```sh
dmesg | grep -i 'spi-nand'   # flash chip found, 128 MiB
iw dev                        # two phys/two APs
free -m                       # available should stay well above 20 MB
logread | grep -i ath11k      # no "failed to load board data"/-110 errors
```

**3. Flash** (same U-Boot session after a reset):

```
tftpboot 192.168.10.19:openwrt-qualcommax-ipq50xx-cmcc_rax3000q-squashfs-factory.ubi
flash rootfs
reset
```

Write only `rootfs`. Never touch `0:APPSBL` (U-Boot) or `0:ART`.

**4. First login:** `http://36.36.36.1`, set a root password. Later updates:
`sysupgrade -n openwrt-...-sysupgrade.bin` (or keep settings without `-n`).

## Recommended: use it as an AP, reboot weekly

The image boots as a router, but with 256 MB of RAM it does not hold up as the main router:
after a while connections go wrong and clients get disconnected, most likely because memory runs
low and fragments. It is reliable as an **access point behind your main router**, with a
**weekly reboot** to clear memory.

1. Plug the main router into a **LAN** port.
2. In LuCI: set LAN to DHCP client (or a static IP in your main network), disable the DHCP server on
   LAN, and disable `firewall`, `dnsmasq` and `odhcpd` (System → Startup).
3. Add a weekly reboot (System → Scheduled Tasks):
   `0 4 * * 1 sleep 70 && touch /etc/banner && reboot`

The image still starts in router mode on purpose: with its own address (`36.36.36.1`) and DHCP
server, you can plug in a computer and reach LuCI with nothing else connected. Built as an AP from the
start, it would have no address until a main router gave it one, and a bad setting could leave it
unreachable. Set it up first, then switch it to AP mode yourself.

Step-by-step commands, why this helps, and how to watch memory: [`docs.md`](docs.md) section 12.
Router mode stays available (`firstboot -y && reboot` brings the defaults back).

## Layout

```
.gitlab-ci.yml              GitLab pipeline
docs.md                     how the port works: base, flash, NSS, Wi-Fi, memory, build
files/                      rootfs overlay (90-ap-local first-boot defaults, root password)
scripts/build.sh            full build (non-root), FLAVOR=nss|upstream
scripts/setup-upstream.sh   FLAVOR=upstream tree setup (PR branches, BDF, trim, feeds, checks)
scripts/upstream.config     FLAVOR=upstream .config seed
scripts/apply-ap.sh         first-boot defaults + .config verification
scripts/ci-entry.sh         container entry (deps, user, build)
scripts/docker-build.sh     local build in ubuntu:24.04
scripts/deps.sh             host packages
board/                      vendored board support (GPL-2.0) + local fixes, see board/UPSTREAM
```

## When the base moves

The base branch is a moving target. `setup.sh` checks every board-critical piece before the long
build, so breakage shows up in the 10-minute `PREPARE_ONLY` run. If a new base breaks it, pin
`BASE_REF` to the last good commit from an earlier build's `out/base.txt`.

Last base this repo was checked against (board patches, feeds, `.config` verification):
`413c85538fe040e539956293a2e16dba5c335689` (2026-12-03, kernel 6.18.64).

## Credits and licence

Board support: ruoshui66697/azitak, built on kuncy7's NSS tree, mufeng05's PZ-L8 port and
hzyitc's BDF/QSDK work (see [`docs.md`](docs.md) and the
[upstream board repo](https://github.com/ruoshui66697/openwrt-main-cmcc-rax3000q-618nss)). GPL-2.0, like OpenWrt.
Not affiliated with CMCC or OpenWrt. Flashing is at your own risk.

# AraOS - Debian 13 Trixie for the ASIAIR Plus Rockchip

<img src="docs/araos-logo.png" alt="AraOS logo" width="240">

Replace the stock ZWO firmware on your ASIAIR Plus with **Debian 13 (Trixie)** while keeping full hardware support - USB, WiFi, DC power ports, LEDs, and GPIO. Restore to stock at any time from your backup.

## Supported Hardware

| Device | SoC | Storage | Status |
|--------|-----|---------|--------|
| ASIAIR Plus 256GB | RK3568 | 232 GB eMMC | Fully supported |
| ASIAIR Plus 32GB | RK3568 | 32 GB eMMC | Supported (user-tested) |

The ASIAIR Mini (RV1126) is documented in [`hardware/asiair-mini-rv1126/`](hardware/asiair-mini-rv1126/) but not yet supported for flashing.

## How It Works

AraOS replaces the stock **kernel** (partition 3) and **root filesystem** (partition 7) and keeps the stock **bootloader**. This means:

- **Kernel (p3):** mainline Linux 6.18 with an ASIAIR device tree - USB, WiFi, DC power ports, LEDs and GPIO
- **Root filesystem (p7):** Debian 13 (Trixie)
- **Bootloader and U-Boot untouched** - and both installing and restoring go through the stock U-Boot's USB-disk mode, so the boot chain is never rewritten
- **No repartitioning** - the stock partition table is preserved; your 222 GB capture partition (p5) and swap are left alone
- **Restore to stock firmware at any time** from your backup

Everything happens over USB with the ASIAIR in **Maskrom mode** - no jailbreak, no network, no password. The old jailbreak-over-SSH path has been removed.

## Install

### 1. Clone and run the installer

```bash
git clone https://github.com/open-astro/araos-zwo-asiair-plus-rk3568.git
cd araos-zwo-asiair-plus-rk3568
sudo scripts/install
```

That's it - the installer installs its own dependencies (build tools, libusb, python3, curl, xz), builds `rk-flashtool`, and installs the udev rule. Then it:

1. **Downloads** the AraOS release - mainline 6.18 kernel boot image + Debian rootfs - from GitHub Releases (or pass your own with `--boot`/`--rootfs`)
2. **Sets up the WiFi hotspot** - enabled by default like the other AraOS boards: the unit broadcasts its own network (like the stock ASIAIR); join it and reach the unit at `astro@172.24.1.1`. SSID `OpenAstro-XXXX` (XXXX = last 4 of the WiFi MAC), password `12345678`; change it later from the AlpacaBridge portal, override with `OPENASTRO_SSID`/`OPENASTRO_PSK`/`OPENASTRO_COUNTRY`, or set `OPENASTRO_WIFI=no` to skip and use wired Ethernet only
3. **Waits for the ASIAIR in Maskrom mode** (see [Entering Maskrom mode](#entering-maskrom-mode)) and switches it to USB-disk mode through the stock U-Boot
4. **Backs up** your stock firmware first, per partition (~7.7 GB), if the unit still runs stock and you have no backup yet - your only way back to stock
5. **Writes** p3 (kernel) and p7 (rootfs), reading each back to verify

Nothing else is touched: not the bootloader, U-Boot, `/home` (p6), the 222 GB data partition (p5), or swap (p8).

Total time: ~20-30 minutes (mostly the per-partition backup and rootfs write over USB 2).

> The install/flash scripts check GitHub for the latest AraOS release on startup (a quick probe, capped at 15 seconds). When offline they fall back to the newest image already downloaded to `images/`; passing an image path explicitly (`sudo scripts/flash-rootfs path/to/image.img.gz`) skips the check entirely.

### 4. First Boot

The device reboots automatically after flashing. Disconnect USB and wait about 60 seconds.

```
ssh astro@openastro.local
```

| Setting | Value |
|---------|-------|
| Hostname | `openastro` (`openastro.local` via mDNS) |
| Login | `astro` / `astro` - **change immediately:** `passwd` |
| SSH | Enabled (root login disabled; unique host keys are generated on first boot) |
| WiFi AP | `OpenAstro-XXXX` (5 GHz, ch 36), password `12345678` - on by default like the other AraOS boards |
| AP address | `172.24.1.1` (DHCP for clients) |
| Ethernet | DHCP |
| AlpacaBridge | Preinstalled ASCOM Alpaca server + web portal at `http://openastro.local:6800` (from the hotspot: `http://172.24.1.1:6800`) |

`XXXX` is the last 4 hex digits of the unit's WiFi MAC address (e.g.
`OpenAstro-915D`), applied automatically on first boot so multiple units in
the same place each get a unique hotspot name.

**Connecting**

- **On the hotspot** (`OpenAstro-XXXX`): `ssh astro@172.24.1.1`. This always
  works: the access point starts automatically at every boot.
- **On your network** (Ethernet or WiFi): `ssh astro@openastro.local`, or the
  IP address your router assigned. `.local` names work on macOS, iOS,
  Windows 10/11 and most Linux desktops.
- **`openastro.lan`** works only if your router registers device names
  (OpenWrt and GL.iNet do; many routers do not).
- **If you change the hostname**, use `<new-name>.local`.

Manage WiFi (join your own network, hotspot settings, country) from the
AlpacaBridge portal's WiFi card.

[AlpacaBridge](https://github.com/open-astro/AlpacaBridge) comes preinstalled and updates via `apt` from apt.openastro.net. Its web portal manages devices, WiFi (scan/join networks, hotspot settings, regulatory country), and time sync.

> The hotspot uses 5 GHz channel 36 (matching the other AraOS boards), verified working on ASIAIR hardware with the stock bcmdhd driver (2026-08-09 live test, `AP-ENABLED` at 5180 MHz). If your regulatory domain disallows it, switch the profile to 2.4 GHz (`band=bg`, `channel=6`) in `/etc/NetworkManager/system-connections/openastro-ap.nmconnection`, or use the AlpacaBridge web portal's WiFi card.

### Use the whole system disk

The system partition is 7 GB. Images up to v2026.12.19 use only 4 GB of it.
Newer images grow to the full size by themselves on the first boot.

If your unit runs an older image, you don't need to flash it again. Log in and
run this once. It takes a few seconds and keeps your files and settings:

```bash
sudo resize2fs /dev/mmcblk0p7
```

`df -h /` then shows about 7 GB instead of 4 GB.

### Entering Maskrom mode

Installing, backing up and restoring all read and write the whole eMMC through
the stock U-Boot's USB-disk mode, which is reached from **Maskrom**. Maskrom
needs the enclosure open and the eMMC data lines briefly shorted:

1. Remove the enclosure (4 corner screws)
2. With the device **unpowered** (no USB, no 12V), connect the USB-C cable to your PC
3. Lay a paper clip across the top of the **eMMC chip** (small BGA with a QR label,
   right of the RK3568 SoC) to short its data lines - GND is capacitor **C3816** or
   any brass corner standoff
4. Holding the short, **plug in 12V and power on**. The instant `lsusb | grep 2207`
   shows "Fuzhou Rockchip", **remove the short**

Full photos and troubleshooting are in
[`flashtool-recovery.md`](hardware/asiair-plus-rk3568-256g/flashtool-recovery.md).
The installer carries on by itself as soon as the device appears, uploads the UMS
boot-mode loader, and the whole eMMC shows up as a USB disk.

> **Note:** the UMS boot-mode loader is byte-identical to the one proven on the
> Sky-Watcher SynLink (RK3566), but the end-to-end UMS path has not yet been
> run on an ASIAIR Plus. If `rk-flashtool db` runs but no USB disk appears, see
> [`tools/ums-bootmode/README.md`](tools/ums-bootmode/README.md).

### Entering Loader mode

Loader mode (used only by the legacy `flash-all`/`flash-rootfs` tools) needs no
case opening:

1. **Hold down the reset button** and keep holding it
2. **Plug the USB-C cable** into the ASIAIR and this PC
3. **Plug in the 12V power and turn the ASIAIR on**, still holding reset
4. Release after about 5 seconds

Check with `./rk-flashtool ld`: it should list `Vid=0x2207,Pid=0x350a ... Loader`.
When a flash or restore finishes, the device resets and boots; it beeps once
the OS is up and working.

### Restore Stock Firmware

To go back to the original ZWO firmware at any time:

1. Enter [Maskrom mode](#entering-maskrom-mode)
2. Run:

```bash
sudo scripts/restore-stock
```

This writes the stock kernel (p3) and rootfs (p7) from your backup back through the stock U-Boot's USB-disk mode, reading each back to verify. The data partition (p5) and swap (p8) are never touched.

To also restore the boot chain, GPT, and the other system partitions (p1, p2, p4, p6) - for a unit whose partitions were damaged - add `--full` (use a backup from that same unit):

```bash
sudo scripts/restore-stock --full
```

## Build Your Own

If you'd prefer to build a custom rootfs instead of using the pre-built image:

### 1. Create a Debian Trixie rootfs

```bash
sudo apt install debootstrap qemu-user-static

sudo debootstrap --arch=arm64 \
  --include=systemd,systemd-sysv,systemd-timesyncd,openssh-server,network-manager,\
dnsmasq-base,wpasupplicant,libpam-systemd,polkitd,wireless-regdb,iw,sudo,\
vim-tiny,less,locales,dbus,iproute2,iputils-ping,wget,curl,\
ca-certificates,usbutils,pciutils,kmod,bluez,avahi-daemon,libnss-mdns \
  trixie ../asiair-rootfs http://deb.debian.org/debian
```

### 2. Configure the rootfs

```bash
sudo scripts/build/rootfs-setup.sh
```

### 3. Build the image

```bash
sudo scripts/build/rootfs-image.sh
```

### 4. Flash

```bash
sudo scripts/flash-all
```

Or to just update the rootfs without touching the boot chain:

```bash
sudo scripts/flash-rootfs
```

## Scripts Reference

| Script | Description |
|--------|-------------|
| `scripts/install` | **Installer** - download, back up, then write the mainline kernel (p3) + Debian rootfs (p7) over Maskrom/UMS |
| `scripts/backup` | Back up the ASIAIR eMMC over Maskrom/UMS (`--full` adds the 222 GB data partition + swap) |
| `scripts/restore-stock` | Restore stock p3 + p7 from a backup over Maskrom/UMS, or `--full` for the whole boot chain |
| `scripts/flash-all` | Legacy Loader-mode flash (rk-flashtool): restore stock boot chain + write AraOS rootfs |
| `scripts/flash-rootfs` | Legacy Loader-mode flash of a rootfs image to p7 only |
| `scripts/reset-device` | Reboot the device via USB |
| `scripts/status` | Check if a device is connected and its mode |
| `scripts/build/rootfs-setup.sh` | Configure a debootstrap rootfs for the ASIAIR |
| `scripts/build/rootfs-image.sh` | Package rootfs directory into flashable ext4 image |

## Hardware Documentation

Detailed hardware reference is in [`hardware/asiair-plus-rk3568-256g/`](hardware/asiair-plus-rk3568-256g/):

- [`inventory.md`](hardware/asiair-plus-rk3568-256g/inventory.md) - Full hardware inventory, GPIO map, peripheral details
- [`plan.md`](hardware/asiair-plus-rk3568-256g/plan.md) - Project status and roadmap
- [`flashtool-recovery.md`](hardware/asiair-plus-rk3568-256g/flashtool-recovery.md) - rk-flashtool commands, Maskrom recovery, partition layout

## rk-flashtool

This repo also contains **rk-flashtool**, a fork of Rockchip's `rkdeveloptool` for reading/writing Rockchip devices over USB (rockusb protocol).

```
sudo ./rk-flashtool -h
```

| Command | Description |
|---------|-------------|
| `db <Loader>` | Download bootloader (Maskrom mode) |
| `rl <Sec> <Len> <File>` | Read flash sectors to file |
| `wl <Sec> <File>` | Write file to flash sectors |
| `ppt` | Print partition table |
| `rd` | Reset device |
| `rci` | Read chip info |
| `rfi` | Read flash info |

## Troubleshooting

### Device not detected on USB

- Check `lsusb | grep 2207` - you should see VID `2207`
- Make sure udev rules are installed (`99-rk-rockusb.rules`)
- Try a different USB cable (some USB-C cables are charge-only)
- The ASIAIR must be in Maskrom or Loader mode, not booted normally

### No USB disk appears after `rk-flashtool db`

The installer puts the device in Maskrom, sends the UMS boot-mode loader, then
waits for a `2207:0010` USB disk. If `db` runs but no disk appears, the stock
U-Boot did not honour the UMS boot-mode register (unproven on the ASIAIR Plus;
see [`tools/ums-bootmode/README.md`](tools/ums-bootmode/README.md)). Re-enter
Maskrom cleanly (eMMC short) and retry; as a fallback use the Loader-mode
`flash-all`/`flash-rootfs` path and the manual recovery in
[`flashtool-recovery.md`](hardware/asiair-plus-rk3568-256g/flashtool-recovery.md).

### SSH connection refused after flash

- Wait 30-60 seconds for first boot to complete
- Try `ssh astro@openastro.local` or check your router for the device's IP
- If WiFi isn't configured yet, connect via ethernet

### Need to recover from a bad flash

Enter [Maskrom mode](#entering-maskrom-mode) and run `sudo scripts/restore-stock`
(add `--full` to also restore the boot chain and GPT). The stock firmware in
your backup always works. Both the 256 GB and 32 GB models are handled: the
scripts read each partition's offset from the live GPT, so restoring p3/p7
never depends on the model.

## License

See [license.txt](license.txt).

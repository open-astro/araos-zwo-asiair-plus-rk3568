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

AraOS uses the **stock ASIAIR bootloader and kernel** - only the root filesystem (partition 7) is replaced with Debian Trixie. This means:

- Stock boot chain is untouched (bootloader, kernel, device tree)
- All hardware works out of the box (same drivers as stock)
- Restore to stock firmware at any time with one command
- No repartitioning - stock partition table is preserved

## Install

### 1. Build rk-flashtool

```bash
sudo apt install build-essential autoconf automake libusb-1.0-0-dev pkg-config sshpass python3 wget curl
git clone https://github.com/open-astro/araos-zwo-asiair-plus-rk3568.git
cd araos-zwo-asiair-plus-rk3568
./autogen.sh && ./configure && make
```

### 2. Install udev rules

```bash
sudo cp 99-rk-rockusb.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules
```

### 3. Run the installer

Power on your ASIAIR and connect it to the same network as your PC, then:

```bash
sudo scripts/install
```

The installer handles everything automatically:

1. **Jailbreaks** your ASIAIR to enable SSH (over the network, no physical access)
2. **Backs up** all partitions except swap over SSH, your photos included - your only way back to stock. On the 256 GB model that is about 230 GB, so have that much free. Use `sudo scripts/install --system-only` to leave your photos out (~7.7 GB)
3. **Downloads** the AraOS image from GitHub Releases
4. **Sets up the WiFi hotspot** - enabled by default like the other AraOS boards: the unit broadcasts its own network (like the stock ASIAIR); join it and reach the unit at `astro@172.24.1.1`. SSID `OpenAstro-XXXX` (XXXX = last 4 of the WiFi MAC), password `12345678`; change it later from the AlpacaBridge portal, override with `OPENASTRO_SSID`/`OPENASTRO_PSK`/`OPENASTRO_COUNTRY`, or set `OPENASTRO_WIFI=no` to skip and use wired Ethernet only
5. **Pauses** and asks you to enter Loader mode (see [Entering Loader mode](#entering-loader-mode))
6. **Flashes** the stock boot chain from your backup + AraOS rootfs

Total time: ~15 minutes with `--system-only`. With your photos it can take hours, because the whole photo partition is copied over the network. Connect the ASIAIR by Ethernet if you can, and don't take pictures with it until the backup is done.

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

- **On the hotspot** (`OpenAstro-XXXX`): `ssh astro@172.24.1.1`. This works
  while the hotspot is on. It's off while the ASIAIR is joined to a WiFi network.
- **On your network** (Ethernet or WiFi): `ssh astro@openastro.local`, or the
  IP address your router assigned. `.local` names work on macOS, iOS,
  Windows 10/11 and most Linux desktops.
- **`openastro.lan`** works only if your router registers device names
  (OpenWrt and GL.iNet do; many routers do not).
- **If you change the hostname**, use `<new-name>.local`.

### WiFi: hotspot and your home network

**Can it do both at the same time? No.** The ASIAIR Plus (RK3568) either runs
its hotspot or joins your WiFi network. Both share one WiFi radio.
The ASIAIR Plus with the CM4 board is different:
[its image](https://github.com/open-astro/araos-zwo-asiair-plus-cm4) can do both.

- **Joined to your network**: the `OpenAstro-XXXX` hotspot is off. Open
  `http://openastro.local:6800` from your network.
- **Hotspot on**: the ASIAIR isn't on your WiFi network. Join the hotspot and
  open `http://172.24.1.1:6800`.
- **No saved network in range**, for example at a dark site: the hotspot is the
  fallback.
- **After a restart**, the ASIAIR looks for your saved network for about 30
  seconds, then starts the hotspot if it can't join. If your router comes on
  later than that, for example after a power cut, restart the ASIAIR or join
  the hotspot and pick your network in AlpacaBridge. (Images up to `v2026.12.25`
  don't wait and can start on the hotspot even with your router in range.)
  This applies to the mainline-kernel image. On the stock-kernel image the ZWO
  driver adds a second WiFi interface (`uap0`), and a network saved in
  AlpacaBridge may use that one, so the wait may not apply. We haven't tested
  which one a restart ends on there.

**To have both, connect the ASIAIR to your network with Ethernet.** The hotspot
then stays on.

Join a network and change the hotspot or country in the WiFi card on
AlpacaBridge's web page.

[AlpacaBridge](https://github.com/open-astro/AlpacaBridge) comes preinstalled and updates via `apt` from apt.openastro.net. Its web portal manages devices, WiFi (scan/join networks, hotspot settings, regulatory country), and time sync.

> The hotspot uses 5 GHz channel 36, verified working on ASIAIR hardware with the stock bcmdhd driver (2026-08-09 live test, `AP-ENABLED` at 5180 MHz). If your regulatory domain disallows it, switch the profile to 2.4 GHz (`band=bg`, `channel=6`) in `/etc/NetworkManager/system-connections/openastro-ap.nmconnection`, or use the AlpacaBridge web portal's WiFi card.

### Use the whole system disk

The system partition is 7 GB. Images up to v2026.12.19 use only 4 GB of it.
Newer images grow to the full size by themselves on the first boot.

If your unit runs an older image, you don't need to flash it again. Log in and
run this once. It takes a few seconds and keeps your files and settings:

```bash
sudo resize2fs /dev/mmcblk0p7
```

`df -h /` then shows about 7 GB instead of 4 GB.

### Entering Loader mode

1. **Hold down the reset button** and keep holding it
2. **Plug the USB-C cable** into the ASIAIR and this PC
3. **Plug in the 12V power and turn the ASIAIR on**, still holding reset
4. Release after about 5 seconds

Check with `./rk-flashtool ld`: it should list `Vid=0x2207,Pid=0x350a ... Loader`.
When a flash or restore finishes, the device resets and boots; it beeps once
the OS is up and working.

### Get your photos out of a backup

`scripts/restore-stock` doesn't put photos back. Open the photo file from the backup on a Linux computer and copy them out:

```bash
sudo mkdir -p /mnt/asiair-photos
sudo mount -o ro,loop asiair-backup/20261227_p5_asiair.bin /mnt/asiair-photos
```

Use your own file's date. When you're done, run `sudo umount /mnt/asiair-photos`.

### Restore Stock Firmware

To go back to the original ZWO firmware at any time:

1. Enter [Loader mode](#entering-loader-mode)
2. Run:

```bash
sudo scripts/restore-stock
```

This restores the stock kernel (partition 3) and rootfs (partition 7) from your backup. The bootloader is never modified.

If the device is bricked and won't enter Loader mode, use the full restore (requires Maskrom - eMMC shorting):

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
| `scripts/install` | **Full installer** - jailbreak, backup, download, flash. Use `--flash-only` to skip jailbreak/backup, `--system-only` to leave your photos out of the backup |
| `scripts/jailbreak` | Enable SSH on a stock ASIAIR (network, no physical access) |
| `scripts/backup` | Backup ASIAIR eMMC over SSH, photos included. `--system-only` leaves them out |
| `scripts/flash-all` | Full flash: restore stock boot chain + write AraOS rootfs |
| `scripts/flash-rootfs` | Flash rootfs image to p7 only |
| `scripts/restore-stock` | Restore stock rootfs, or `--full` for complete recovery |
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

### SSH connection refused after flash

- Wait 30-60 seconds for first boot to complete
- Try `ssh astro@openastro.local` or check your router for the device's IP
- If WiFi isn't configured yet, connect via ethernet

### Need to recover from a bad flash

If the device won't boot at all, first try [Loader mode](#entering-loader-mode) and `sudo scripts/restore-stock`. If it won't enter Loader mode, enter Maskrom mode and run `sudo scripts/restore-stock --full`. The stock boot chain in your backup will always work.

## License

See [license.txt](license.txt).

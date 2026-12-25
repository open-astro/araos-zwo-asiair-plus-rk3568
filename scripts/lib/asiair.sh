#!/bin/bash
# Shared helpers for scripts/backup, scripts/install and scripts/restore-stock.
#
# Every one of them reaches the eMMC the same way, the only way that sees all
# of it (see tools/ums-bootmode/README.md):
#
#   maskrom (eMMC short)  ->  rk-flashtool db <UMS boot-mode loader>
#                         ->  stock U-Boot runs "ums mmc 0"
#                         ->  the whole eMMC is a USB disk here (2207:0010)
#
# The disk is only ever touched after it passes check_layout: the right USB
# device, the stock ASIAIR GPT names, and the exact stock start/size of every
# fixed system partition. The 222 GB "asiair" data partition (p5) and the swap
# (p8) are never written.
#
# This replaces the old jailbreak -> SSH -> dd path: no network, no password,
# nothing changed on the unit except the partitions we write on purpose.
#
# Source after setting REPODIR. Needs root.

# shellcheck disable=SC2034  # constants used by the scripts that source this
SPL_LOADER_NAME="rk356x_spl_loader_v1.23.114.bin"
UMS_LOADER_SHA256="5ca5b797ea034c6bad600591c711bd79de0247825f2fd55f93b96851c0dcb29a"
TIMEOUT="${TIMEOUT:-600}"

# Stock ASIAIR Plus GPT (512-byte sectors). The early partitions are at fixed
# offsets on every unit; the 222 GB "asiair" data partition's size follows the
# eMMC (222 GB on the 256 GB model, less on the 32 GB one), so pi/rootfs/swap
# START later or earlier between models - their SIZES are still fixed. So we
# pin what is pinned and read the rest from the live GPT.
#
#            name      start    size        ('-' = varies between models)
ASIAIR_PARTS="uboot     16384    8192
misc      24576    8192
boot      32768    131072
recovery  163840   65536
asiair    229376   -
pi        -        1048576
rootfs    -        14680064
swap      -        -"
BOOT_NAME=boot;       BOOT_SECTORS=131072       # p3, 64 MiB - the kernel image
ROOTFS_NAME=rootfs;   ROOTFS_SECTORS=14680064   # p7, 7 GiB  - the root fs
PI_NAME=pi                                      # p6, 512 MiB - /home
DATA_NAME=asiair                                # p5, the big vfat data store
PREPART_SECTORS=16384   # LBA 0..16383: GPT + TPL/SPL bootloader (8 MiB)
P5_HEADER_SECTORS=131072 # first 64 MiB of p5: vfat boot sector + FAT tables

# ------------------------------------------------------------- output -----

BOLD=$'\e[1m'; RED=$'\e[31m'; GRN=$'\e[32m'; YLW=$'\e[33m'; RST=$'\e[0m'
[ -t 1 ] || { BOLD=""; RED=""; GRN=""; YLW=""; RST=""; }
step() { echo; echo "${BOLD}==> $*${RST}"; }
info() { echo "    $*"; }
ok()   { echo "    ${GRN}OK${RST} $*"; }
warn() { echo "    ${YLW}!!${RST} $*"; }
die()  { echo; echo "${RED}ERROR:${RST} $*" >&2; exit 1; }

need_root() {
    [ "$(id -u)" -eq 0 ] || { echo "ERROR: run as root:  sudo $0 $*" >&2; exit 1; }
}

# Hand files back to the user who ran sudo, so they aren't stuck root-owned.
give_back() {
    if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != root ]; then
        chown -R "$SUDO_USER": "$@" 2>/dev/null || true
    fi
}

ask_yes() {   # ask_yes "question" -> 0 on y/Y (default no); ASSUME_YES=1 skips
    [ "${ASSUME_YES:-0}" = 1 ] && return 0
    local a; read -rp "    $1 [y/N] " a
    case "$a" in [yY]*) return 0 ;; *) return 1 ;; esac
}

# ------------------------------------------------------- dependencies -----

check_deps() {
    local need=()
    command -v git        >/dev/null || need+=(git)
    command -v python3    >/dev/null || need+=(python3)
    command -v make       >/dev/null || need+=(build-essential)
    command -v g++        >/dev/null || need+=(build-essential)
    command -v autoreconf >/dev/null || need+=(autoconf automake)
    command -v pkg-config >/dev/null || need+=(pkg-config)
    pkg-config --exists libusb-1.0 2>/dev/null || need+=(libusb-1.0-0-dev)
    command -v lsblk      >/dev/null || need+=(util-linux)
    command -v lsusb      >/dev/null || need+=(usbutils)
    command -v curl       >/dev/null || need+=(curl)
    command -v xz         >/dev/null || need+=(xz-utils)
    if [ ${#need[@]} -gt 0 ]; then
        mapfile -t need < <(printf '%s\n' "${need[@]}" | sort -u)
        command -v apt-get >/dev/null \
            || die "missing: ${need[*]} - install them and re-run."
        info "installing: ${need[*]}"
        DEBIAN_FRONTEND=noninteractive apt-get update -qq
        DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${need[@]}" >/dev/null
    fi
    ok "build tools, libusb, python3, curl, xz"
}

# -------------------------------------------------------- rk-flashtool -----

# Sets TOOL (rk-flashtool binary) and SPL_LOADER (Rockchip's stock loader).
# rk-flashtool lives in this repo, so it is built here in place.
find_flashtool() {
    TOOL="$REPODIR/rk-flashtool"
    if [ ! -f "$TOOL" ] || [ ! -x "$TOOL" ]; then
        info "building rk-flashtool (about a minute)..."
        ( cd "$REPODIR" && ./autogen.sh >/dev/null 2>&1 && ./configure >/dev/null \
            && make -j"$(nproc)" >/dev/null ) || die "rk-flashtool build failed in $REPODIR"
        give_back "$REPODIR/rk-flashtool"
    fi
    [ -f "$TOOL" ] && [ -x "$TOOL" ] || die "no rk-flashtool binary at $TOOL"
    SPL_LOADER="$REPODIR/blobs/$SPL_LOADER_NAME"
    [ -f "$SPL_LOADER" ] || die "Rockchip SPL loader not found: $SPL_LOADER"
    local rule=/etc/udev/rules.d/99-rk-rockusb.rules
    if [ ! -f "$rule" ] && [ -f "$REPODIR/99-rk-rockusb.rules" ]; then
        cp "$REPODIR/99-rk-rockusb.rules" "$rule"
        udevadm control --reload-rules 2>/dev/null || true
    fi
    ok "rk-flashtool: $TOOL"
}

# Sets UMS_LOADER: Rockchip's SPL loader with tools/ums-bootmode/ums.bin as its
# first stage, checked against the hash proven on hardware.
build_ums_loader() {
    WORK="${WORK:-$(mktemp -d)}"
    UMS_LOADER="$WORK/asiair-ums-bootmode-loader.bin"
    python3 -I "$REPODIR/tools/ums-bootmode/mkloader471.py" "$SPL_LOADER" \
        "$REPODIR/tools/ums-bootmode/ums.bin" "$UMS_LOADER" >/dev/null \
        || die "could not build the UMS boot-mode loader"
    [ "$(sha256sum < "$UMS_LOADER" | cut -c1-64)" = "$UMS_LOADER_SHA256" ] \
        || die "the UMS boot-mode loader does not match the tested one
    (is $SPL_LOADER a different version?)"
    ok "UMS boot-mode loader built and verified"
}

# ------------------------------------------------------- device states -----

VM_HINT="If this is a VM, the ASIAIR may have connected to the HOST instead:
    VMware: connect the device to this VM (Fusion: Virtual Machine > USB & Bluetooth;
            Workstation: VM > Removable Devices). VirtualBox: Devices > USB.
    Check with: lsusb | grep 2207"

maskrom_present() { "$TOOL" ld 2>/dev/null | grep -q Maskrom; }

# Prints the /dev node of every USB disk with Rockchip's UMS ID (2207:0010),
# one per line. That ID is Rockchip's generic one, not the ASIAIR's own, so
# enter_ums refuses to pick when there is more than one.
ums_disks() {
    local b p
    for b in /sys/block/sd*; do
        [ -e "$b/device" ] || continue
        p="$(readlink -f "$b/device")"
        while [ "$p" != / ] && [ ! -f "$p/idVendor" ]; do p="$(dirname "$p")"; done
        [ -f "$p/idVendor" ] || continue
        if [ "$(cat "$p/idVendor")" = 2207 ] && [ "$(cat "$p/idProduct")" = 0010 ] \
            && [ "$(cat "$b/size")" -gt 0 ]; then
            echo "/dev/$(basename "$b")"
        fi
    done
}
ums_disk() { local d; d="$(ums_disks | head -n 1)"; [ -n "$d" ] && echo "$d"; }

# Dies unless exactly one Rockchip UMS disk is attached.
only_one_ums_disk() {
    local all n
    all="$(ums_disks)"; n="$(printf '%s\n' "$all" | grep -c .)"
    [ "$n" -le 1 ] || die "$n Rockchip USB disks are attached ($(echo $all)).
    Connect only the ASIAIR and run this again; nothing was written."
}

ums_disk_present() { ums_disk >/dev/null; }

# wait_until <what> <test...>: poll until the test passes or TIMEOUT runs out.
wait_until() {
    local what="$1"; shift
    local start=$SECONDS hinted=0
    until "$@"; do
        [ $((SECONDS - start)) -ge "$TIMEOUT" ] && die "gave up waiting for $what after ${TIMEOUT}s.
    $VM_HINT"
        if [ $hinted -eq 0 ] && [ $((SECONDS - start)) -ge 30 ]; then
            warn "still waiting for $what..."
            echo "    $VM_HINT"
            hinted=1
        fi
        sleep 1
    done
}

maskrom_instructions() {
    cat <<'EOF'
    Put the ASIAIR Plus in Maskrom mode (full steps + photos in
    hardware/asiair-plus-rk3568-256g/flashtool-recovery.md, "Entering Maskrom Mode"):

      1. Remove the enclosure (4 corner screws). Find the eMMC chip (small BGA
         with a QR label, right of the RK3568 SoC).
      2. With the device UNPOWERED (no USB, no 12 V), plug the USB-C cable into
         this machine.
      3. Lay a paper clip or wire across the top of the eMMC to short its data
         lines (GND: capacitor C3816 or a brass corner standoff).
      4. Holding the short, plug in 12 V and power on. The moment this machine
         sees "Fuzhou Rockchip" (on a VM: when VMware offers it - connect it to
         the VM), REMOVE the short. The eMMC must be readable for what follows.

    This script carries on by itself as soon as the device appears.
EOF
}

# Brings the ASIAIR to UMS and sets UMS_DEV. Already in UMS: uses it.
# ASIAIR_UMS_DEV=<block device> skips the USB part (testing against a disk
# image on a loop device); check_layout still has to pass.
enter_ums() {
    if [ -n "${ASIAIR_UMS_DEV:-}" ]; then
        UMS_DEV="$ASIAIR_UMS_DEV"
        warn "ASIAIR_UMS_DEV set: using $UMS_DEV instead of a USB device"
        return 0
    fi
    if UMS_DEV="$(ums_disk)"; then
        only_one_ums_disk
        ok "ASIAIR already in USB disk (UMS) mode: $UMS_DEV"
        return 0
    fi
    step "Waiting for the ASIAIR in Maskrom mode"
    if ! maskrom_present; then
        maskrom_instructions
        wait_until "the ASIAIR in Maskrom (USB 2207:350a)" maskrom_present
    fi
    ok "Maskrom device found"
    step "Switching it to USB disk (UMS) mode"
    sleep 1
    # db reports failure here by design: the loader resets the chip
    # mid-transfer, then the stock U-Boot starts the USB disk.
    "$TOOL" db "$UMS_LOADER" >/dev/null 2>&1 || true
    info "loader sent; waiting for the USB disk (about 10 s)..."
    info "if no USB disk ever appears, the stock U-Boot did not take the UMS"
    info "boot-mode (see tools/ums-bootmode/README.md); use Loader-mode recovery."
    wait_until "the ASIAIR USB disk (2207:0010)" ums_disk_present
    udevadm settle 2>/dev/null || true
    only_one_ums_disk
    UMS_DEV="$(ums_disk)"
    sleep 2
    ok "USB disk: $UMS_DEV ($(( $(blockdev --getsz "$UMS_DEV") / 2048 )) MiB)"
}

# part <disk> <n>: partition device node (sdb -> sdb6, loop0/mmcblk0 -> ...p6)
part() { case "$1" in *[0-9]) echo "${1}p$2" ;; *) echo "$1$2" ;; esac; }

# part_by_name <disk> <gpt-name>: the partition node with that PARTLABEL, or
# empty. The ASIAIR layout is fixed order, but resolving by name survives the
# 32 GB model's shifted offsets.
part_by_name() {
    local dev="$1" want="$2" n p
    for n in 1 2 3 4 5 6 7 8; do
        p="$(part "$dev" "$n")"
        [ -b "$p" ] || continue
        [ "$(lsblk -dno PARTLABEL "$p" 2>/dev/null)" = "$want" ] && { echo "$p"; return 0; }
    done
    return 1
}

# Refuses anything that isn't the stock ASIAIR partition layout. Unmounts any
# auto-mounted partition first: nothing may be mounted while we read or write
# the raw disk.
check_layout() {
    local dev="$1" n=0 name start size real_name real_start real_size p m
    [ -b "$dev" ] || die "$dev is not a block device"
    udevadm settle 2>/dev/null || true
    while read -r p m; do
        [ -n "$m" ] || continue
        info "unmounting $p ($m)"
        umount "$p" || die "could not unmount $p ($m). Unmount it and run this again; nothing was written."
    done < <(lsblk -nrpo NAME,MOUNTPOINT "$dev" | tail -n +2)
    blockdev --rereadpt "$dev" \
        || die "could not re-read the partition table of $dev (is something still using it?); nothing was written."
    udevadm settle 2>/dev/null || true
    while read -r name start size; do
        n=$((n + 1)); p="$(part "$dev" "$n")"
        [ -b "$p" ] || die "$p missing: not the ASIAIR partition layout"
        real_name="$(lsblk -dno PARTLABEL "$p")"
        real_start="$(cat "/sys/class/block/$(basename "$p")/start")"
        real_size="$(cat "/sys/class/block/$(basename "$p")/size")"
        [ "$real_name" = "$name" ] \
            || die "partition $n is '$real_name', expected '$name'.
    This is not a stock-layout ASIAIR eMMC; nothing was written."
        [ "$start" = "-" ] || [ "$real_start" = "$start" ] \
            || die "partition $n ('$name') starts at $real_start, expected $start; not a stock ASIAIR."
        [ "$size" = "-" ] || [ "$real_size" = "$size" ] \
            || die "partition $n ('$name') is $real_size sectors, expected $size; not a stock ASIAIR."
    done <<< "$ASIAIR_PARTS"
    # Exactly 8 partitions: a 9th would mean a different layout.
    [ ! -b "$(part "$dev" 9)" ] || die "an unexpected 9th partition exists; not a stock ASIAIR."
    ok "stock ASIAIR partition layout ($(lsblk -dno SIZE "$dev" | tr -d ' ') eMMC)"
}

# What is on the rootfs (p7) now: stock (ZWO, has /etc/zwo), araos (Debian,
# hostname openastro), or unknown. Mounts it read-only; writes nothing.
rootfs_kind() {
    local node mnt kind=unknown
    node="$(part_by_name "$1" "$ROOTFS_NAME")" || { echo unknown; return; }
    mnt="$(mktemp -d)"
    if mount -o ro "$node" "$mnt" 2>/dev/null; then
        if [ -d "$mnt/etc/zwo" ]; then
            kind=stock
        elif [ -e "$mnt/usr/local/sbin/openastro-hostname-sync" ] \
            || grep -qx openastro "$mnt/etc/hostname" 2>/dev/null; then
            kind=araos
        fi
        umount "$mnt" 2>/dev/null || true
    fi
    rmdir "$mnt" 2>/dev/null || true
    echo "$kind"
}

# write_verified <src> <dev> <seek-sectors> [<skip-sectors> <count-sectors>]
# Copies src (or a sector range of it) to dev at seek, then reads it back and
# compares sha256. Dies on any mismatch. Writing a whole partition? Pass its
# node as <dev> and seek 0.
write_verified() {
    local src="$1" dev="$2" seek="$3" skip="${4:-0}" count="${5:-}"
    local bytes
    if [ -n "$count" ]; then bytes=$((count * 512)); else bytes="$(stat -L -c %s "$src")"; fi
    [ $((bytes % 512)) -eq 0 ] || die "$src is not a whole number of sectors"
    local want got
    # dd reads exactly the range and exits cleanly; a "tail | head" here dies
    # of SIGPIPE under pipefail when the range ends before the file.
    want="$(dd if="$src" bs=4M iflag=skip_bytes,count_bytes skip=$((skip * 512)) count="$bytes" status=none | sha256sum | cut -c1-64)"
    [ -n "$want" ] || die "could not read $src"
    dd if="$src" of="$dev" bs=4M iflag=skip_bytes,count_bytes oflag=seek_bytes \
        skip=$((skip * 512)) seek=$((seek * 512)) count="$bytes" conv=fsync,notrunc status=progress \
        || die "write to $dev failed"
    sync
    # Best effort: drop the page cache so the read-back comes from the disk.
    { echo 3 > /proc/sys/vm/drop_caches; } 2>/dev/null || true
    got="$(dd if="$dev" bs=4M iflag=direct,skip_bytes,count_bytes skip=$((seek * 512)) count="$bytes" status=none | sha256sum | cut -c1-64)"
    [ "$want" = "$got" ] || die "verify FAILED at sector $seek of $dev: wrote $want, read back $got"
    ok "written and verified (sha256 ${want:0:16}...)"
}

# Leaves the UMS session: flush, eject, tell the user to power-cycle.
leave_ums() {
    sync
    [ -n "${ASIAIR_UMS_DEV:-}" ] || eject "$1" 2>/dev/null || true
    echo
    info "Power-cycle the ASIAIR now (unplug the 12 V power, plug it back in)."
}

# ------------------------------------------------------------- backup -----

# The newest timestamp prefix of a backup set in <dir> that has a p7 rootfs
# image, printed as the full path of its *_p7_rootfs.bin. Empty if none.
latest_backup() {
    ls -1t -- "$1"/*_p7_rootfs.bin 2>/dev/null | head -n 1
}

# Total eMMC sectors recorded in a GPT image's primary header (AlternateLBA + 1,
# i.e. the whole-disk size the GPT was written for). Prints 0 and fails if the
# file has no primary GPT header at LBA 1. Works on _gpt_primary.bin (GPT at
# byte 512) and _bootloader_pre_partition.bin (same). Used to stop a --full
# restore from writing a 256 GB GPT onto a 32 GB eMMC (or the reverse).
gpt_image_sectors() {
    local f="$1" magic alt
    [ -f "$f" ] || { echo 0; return 1; }
    magic="$(dd if="$f" bs=1 skip=512 count=8 status=none 2>/dev/null)"
    [ "$magic" = "EFI PART" ] || { echo 0; return 1; }
    alt="$(od -An -tu8 -j544 -N8 "$f" 2>/dev/null | tr -d ' ')"
    [ -n "$alt" ] && [ "$alt" -gt 0 ] 2>/dev/null || { echo 0; return 1; }
    echo $((alt + 1))
}

# Does a backup set's rootfs image hold the stock ZWO firmware? (ext4 with
# /etc/zwo). Mounts the image read-only on a loop device.
image_is_stock() {
    local img="$1" mnt rc=1
    [ -f "$img" ] || return 1
    mnt="$(mktemp -d)"
    if mount -o ro,loop "$img" "$mnt" 2>/dev/null; then
        [ -d "$mnt/etc/zwo" ] && rc=0
        umount "$mnt" 2>/dev/null || true
    fi
    rmdir "$mnt" 2>/dev/null || true
    return $rc
}

# The newest backup set in <dir> that can really bring the stock firmware back:
# a p3 boot image and a p7 rootfs image with the same prefix, the p7 holds the
# stock firmware, and (if a .sha256 is there) the p7 matches it. Prints the
# backup's prefix (directory + timestamp, so "<prefix>_p7_rootfs.bin" etc.).
find_stock_backup() {
    local dir="$1" rootfs prefix stamp sums
    while IFS= read -r rootfs; do
        [ -n "$rootfs" ] || continue
        prefix="${rootfs%_p7_rootfs.bin}"
        stamp="$(basename "$prefix")"
        [ -f "${prefix}_p3_boot.bin" ] \
            || { warn "$(basename "$rootfs"): no matching _p3_boot.bin, skipped" >&2; continue; }
        image_is_stock "$rootfs" \
            || { warn "$(basename "$rootfs"): not the stock ZWO rootfs, skipped" >&2; continue; }
        sums="$(ls -1 "$dir/${stamp}"*checksums.sha256 2>/dev/null | head -n 1)" || true
        if [ -n "$sums" ]; then
            info "checking $(basename "$rootfs") against its sha256 (about a minute)..." >&2
            ( cd "$dir" && grep " $(basename "$rootfs")\$" "$(basename "$sums")" | sha256sum -c --status - ) \
                || { warn "$(basename "$rootfs"): does not match its .sha256 (damaged), skipped" >&2; continue; }
        fi
        echo "$prefix"; return 0
    done < <(ls -1t -- "$dir"/*_p7_rootfs.bin 2>/dev/null)
    return 1
}

# dump_part <dev> <gpt-name> <outfile> [<count-sectors>]: read a whole
# partition (or its first <count> sectors) to a file. Verifies the size.
dump_part() {
    local dev="$1" name="$2" out="$3" count="${4:-}" node sz
    node="$(part_by_name "$dev" "$name")" || die "no '$name' partition on $dev"
    if [ -z "$count" ]; then count="$(cat "/sys/class/block/$(basename "$node")/size")"; fi
    dd if="$node" of="$out" bs=4M iflag=count_bytes count=$((count * 512)) \
        status=progress conv=fsync || die "read of '$name' failed"
    [ "$(stat -L -c %s "$out")" = $((count * 512)) ] || die "'$name' backup is short"
}

# do_backup <dev> <outdir> <full:0|1>  ->  sets BACKUP_PREFIX
# Per-partition backup into <outdir>, named <YYYYmmdd-HHMMSS>_pN_*.bin so the
# files are interchangeable with the old SSH backups and with restore-stock.
# Default covers the boot chain, kernel, recovery, /home (p6) and rootfs (p7),
# plus the pre-partition bootloader, the GPT, and the first 64 MiB of the data
# partition. --full (full=1) adds the whole 222 GB data partition and the swap.
# Each file is written to .partial first and renamed only once complete.
do_backup() {
    local dev="$1" outdir="$2" full="$3" stamp kind pre
    kind="$(rootfs_kind "$dev")"
    stamp="$(date +%Y%m%d-%H%M%S)"
    mkdir -p "$outdir"
    pre="$outdir/$stamp"
    BACKUP_PREFIX="$pre"
    step "Backing up the ASIAIR eMMC (rootfs on the unit: $kind)"
    info "to $outdir/${stamp}_*.bin"
    info "this takes a while over USB 2 (roughly 15-25 minutes)"

    local f
    # Pre-partition area: GPT + TPL/SPL bootloader (LBA 0..16383).
    f="${pre}_bootloader_pre_partition.bin"; BACKUP_PARTIAL="$f.partial"
    info "bootloader (pre-partition, 8 MiB)"
    dd if="$dev" of="$BACKUP_PARTIAL" bs=512 count="$PREPART_SECTORS" status=none conv=fsync \
        || die "read of the pre-partition area failed"
    mv "$BACKUP_PARTIAL" "$f"
    # GPT primary (first 34 sectors) and backup (last 33 sectors).
    f="${pre}_gpt_primary.bin"; BACKUP_PARTIAL="$f.partial"
    dd if="$dev" of="$BACKUP_PARTIAL" bs=512 count=34 status=none conv=fsync || die "GPT primary read failed"
    mv "$BACKUP_PARTIAL" "$f"
    f="${pre}_gpt_backup.bin"; BACKUP_PARTIAL="$f.partial"
    dd if="$dev" of="$BACKUP_PARTIAL" bs=512 skip=$(( $(blockdev --getsz "$dev") - 33 )) count=33 status=none conv=fsync \
        || die "GPT backup read failed"
    mv "$BACKUP_PARTIAL" "$f"

    # System partitions, by GPT name. p5 (asiair data) header only by default;
    # p8 (swap) is never backed up (mkswap recreates it).
    local items="uboot:p1_uboot misc:p2_misc boot:p3_boot recovery:p4_recovery pi:p6_pi rootfs:p7_rootfs"
    local it name label
    for it in $items; do
        name="${it%%:*}"; label="${it#*:}"
        f="${pre}_${label}.bin"; BACKUP_PARTIAL="$f.partial"
        info "$name ($label)"
        dump_part "$dev" "$name" "$BACKUP_PARTIAL"
        mv "$BACKUP_PARTIAL" "$f"
    done
    # p5 data: header only (default) or in full (--full).
    f="${pre}_p5_asiair_header.bin"; BACKUP_PARTIAL="$f.partial"
    info "asiair data header (first 64 MiB)"
    dump_part "$dev" "$DATA_NAME" "$BACKUP_PARTIAL" "$P5_HEADER_SECTORS"
    mv "$BACKUP_PARTIAL" "$f"
    if [ "$full" = 1 ]; then
        f="${pre}_p5_asiair_full.bin"; BACKUP_PARTIAL="$f.partial"
        warn "--full: copying the whole data partition (this is very large)"
        dump_part "$dev" "$DATA_NAME" "$BACKUP_PARTIAL"
        mv "$BACKUP_PARTIAL" "$f"
        f="${pre}_p8_swap.bin"; BACKUP_PARTIAL="$f.partial"
        info "swap (p8)"
        dump_part "$dev" swap "$BACKUP_PARTIAL"
        mv "$BACKUP_PARTIAL" "$f"
    fi
    BACKUP_PARTIAL=""

    # The failure this guards against: a rockusb loader would return 0xCC
    # filler past 32 MiB. The rootfs is far past that, so its ext4 superblock
    # magic proves the UMS path really read the whole disk.
    local magic
    magic="$(dd if="${pre}_p7_rootfs.bin" bs=512 skip=2 count=1 status=none | od -An -tx1 -j56 -N2 | tr -d ' ')"
    [ "$magic" = 53ef ] || die "the rootfs backup has no ext4 superblock - not a usable backup (UMS read failed?)"
    ok "rootfs ext4 superblock present"

    # Checksums over all the files of this set.
    ( cd "$outdir" && sha256sum "${stamp}"_*.bin > "${stamp}_checksums.sha256" )
    {
        echo "=== ASIAIR Plus eMMC backup (per-partition, via UMS boot-mode) ==="
        echo "date:    $(date -Iseconds)"
        echo "prefix:  ${stamp}_"
        echo "eMMC:    $(blockdev --getsz "$dev") sectors ($(lsblk -dno SIZE "$dev" | tr -d ' '))"
        echo "rootfs:  $kind ($( [ "$kind" = stock ] && echo "restorable stock firmware" || echo "NOT stock firmware"))"
        echo "method:  maskrom -> UMS boot-mode loader -> stock U-Boot 'ums mmc 0' -> dd"
        echo "covers:  bootloader, GPT, p1-p4, p6 (/home), p7 (rootfs), p5 header$([ "$full" = 1 ] && echo ", p5 full, p8 swap")"
        echo "skipped: p8 swap$([ "$full" = 1 ] || echo ", p5 data (222 GB; only the 64 MiB header)")"
        echo "restore: sudo scripts/restore-stock --backup-dir $outdir"
        echo
        echo "=== partition table (live GPT) ==="
        sfdisk -d "$dev" 2>/dev/null | sed -n '/^label/,$p'
    } > "${pre}_system_info.txt"
    give_back "$outdir"
    ok "backup complete: ${stamp}_* in $outdir ($(du -ch "${pre}"_*.bin | tail -n1 | cut -f1))"
}

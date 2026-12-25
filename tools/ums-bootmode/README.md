# UMS boot-mode loader

The ASIAIR Plus's rockusb loaders (every rk356x usbplug) stop reading at
32 MiB and return `0xCC` filler past it while reporting success, so a Maskrom
backup over rockusb is silently incomplete (see
`hardware/asiair-plus-rk3568-256g/flashtool-recovery.md`, "read-back shows
`0xCC` past 32 MiB"). The rootfs (p7) sits far past that point, so rockusb
cannot back it up at all.

The stock Rockchip U-Boot has a way round it: when the boot-mode register
(PMU_GRF + 0x200, `0xFDC20200`) holds `0x5242C30C` at boot, it runs
`ums mmc 0` and shows the whole eMMC to the host as a USB disk (`2207:0010`).
`dd` then reads and writes every sector, no 32 MiB limit.

`ums.S` is a 17-instruction AArch64 stage that sets that register and does the
same second global soft reset as the usbplug (register writes copied from
`rk356x_usbplug_v1.17`). `mkloader471.py` puts it in place of the DDR init
stage (471) of Rockchip's `rk356x_spl_loader_v1.23.114.bin` (shipped with
rk-flashtool in `blobs/`) and rebuilds the RKNS header and loader CRC. Send the
result to a device in Maskrom with `rk-flashtool db`: the transfer reports
"failed" because the chip resets mid-transfer, then the stock U-Boot comes up
as a USB disk.

    python3 mkloader471.py ../../blobs/rk356x_spl_loader_v1.23.114.bin ums.bin out.bin

Output sha256 `5ca5b797ea034c6bad600591c711bd79de0247825f2fd55f93b96851c0dcb29a`
(checked by `scripts/lib/asiair.sh`). `ums.bin` is `ums.S` assembled
(`aarch64-linux-gnu-as` + `objcopy -O binary`), sha256
`d8b6119cf81164e6b71cb6fdb039476ce4a7211289ac9cebb64b7514b2cab4e1`.

Used by `scripts/backup`, `scripts/install` and `scripts/restore-stock`.

## Shared with the Sky-Watcher SynLink (RK3566)

RK3566 and RK3568 share this SPL loader, the PMU_GRF boot-mode register and the
usbplug reset sequence, so the loader is **byte-identical** to the one proven on
SynLink hardware (same output sha256). The only thing specific to this board is
whether the stock ZWO U-Boot honours the boot-mode register. The ASIAIR Plus
ships a stock Rockchip `next-dev` U-Boot, which supports UMS boot-mode, but the
path has not yet been exercised end-to-end on an ASIAIR Plus the way it has on
the SynLink. If `rk-flashtool db` runs but no `2207:0010` USB disk appears, that
is the thing that did not hold; fall back to the Loader-mode recovery in
`hardware/asiair-plus-rk3568-256g/flashtool-recovery.md`.

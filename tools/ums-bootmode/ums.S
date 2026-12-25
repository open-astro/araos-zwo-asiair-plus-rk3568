// SynLink: set the Rockchip boot-mode register to UMS (0x5242C30C) and soft-reset,
// so the stock U-Boot boots into "ums mmc 0". Runs as the maskrom 471 stage (SRAM).
// Register writes copied from rk356x_usbplug_v1.17 (set_bootmode @0x5dfc, reset @0x9308).
    .text
    .global _start
_start:
    mov  w8, #0x0200
    movk w8, #0xfdc2, lsl #16      // PMU_GRF + 0x200 (boot mode)
    mov  w0, #0xc30c
    movk w0, #0x5242, lsl #16      // BOOT_UMS
    str  w0, [x8]
    dsb  sy
    mov  w8, #0x8010
    movk w8, #0xfdd1, lsl #16
    mov  w9, #0x30000
    str  w9, [x8]
    mov  w8, #0x00c0
    movk w8, #0xfdd2, lsl #16      // CRU + 0xC0
    mov  w9, #0xc30000
    str  w9, [x8]
    mov  w10, #0xeca8
    str  w10, [x8, #24]            // CRU + 0xD8 GLB_SRST_SND
1:  b    1b

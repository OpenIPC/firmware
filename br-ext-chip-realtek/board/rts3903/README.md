# Realtek RTS3903 (WIP)

Minimal WIP board/defconfig skeleton for OpenIPC on Realtek RTS3903 (Taroko/RLX).
This is **not** a bootable image and has **not** been validated on hardware.

## Status

- WIP skeleton only.
- No OpenIPC Realtek/RTS3903 Linux kernel source branch exists yet.
- No bootable OpenIPC image has been produced.
- No hardware flash validation has been performed.

## Known hardware facts (reference board)

- Board: PS-Link PST-G90B / P03RT2H1N-V1.1
- SoC: Realtek RTS3903 (RX5281 / Taroko, RLX4181, PRId 0xdc02)
- SPI NOR: 8MB XM25QH64C
- RAM: 64MB
- Sensor: SC1245
- Stock software: Linux 3.10.27, RSDK-4.8.5p1, uClibc 0.9.33
- Console: 115200
- Stock boot: `bootm` at `0x80500000` from SPI offsets `0x50000` / length `0x1b0000`

## Toolchain / references

- SDK/toolchain: https://github.com/TheDayG0ne/rts3903-sdk (RSDK 4.8.5, mips-linux uClibc, Linux 3.10 headers)
- QEMU bring-up notes: https://github.com/OpenIPC/qemu-bench/pull/560
- ipctool RTS3903 support: https://github.com/OpenIPC/ipctool/pull/336

## Blocking items before a real image

- Public/imported RTS3903 Linux kernel source for OpenIPC (vendor 3.10.27 RLX kernel base).
- Validated kernel config and device tree/board wiring for target cameras.
- U-Boot/SPI flash layout validation on hardware.
- Sensor driver integration (SC1245) and OpenIPC userspace validation.

#!/bin/bash
#
# RK3588/RK3568 NVR boards: one build, two ways onto the board.
#
# eMMC (mmcblk0, no partition table; the kernel is given
# blkdevparts=mmcblk0:16128k(boot),256k(env),32768k(kernel),-(rootfs)):
#   0          u-boot-<soc>-emmc.bin (32 KiB of zeros, the Rockchip loader at
#              32 KiB, u-boot.itb at 8 MiB)
#   0xFC0000   U-Boot's environment
#   16 MiB     fitImage.<soc>: a FIT of Image (gzip) and the DTB, which
#              U-Boot bootm's
#   48 MiB     rootfs.ext4.<soc>, root=/dev/mmcblk0p4
# These two files are what U-Boot's recovery fetches and writes.
#
# SD card: sdcard.img from board/rk35xx/<soc>-genimage.cfg (MBR, U-Boot in
# the gap from 32 KiB, p1 FAT with Image and the DTB at 16 MiB, p2 ext4
# root). U-Boot goes onto a card already written, keeping its MBR, with
#   dd if=u-boot-<soc>-emmc.bin of=/dev/sdX bs=512 skip=64 seek=64 conv=notrunc
#
# The kernel's command line comes from U-Boot whole (the Orange Pi 5 Plus
# DTS deletes /chosen): console=ttyFIQ0 -- the vendor fiq-debugger on uart2
# at 1500000 baud --, the root= above, blkdevparts= on the eMMC, and
# mem= all of DRAM, the kernel reserving its own CMA from the DTS.
#
# The boot ROM looks for a loader on SPI flash first, then eMMC, then the SD
# card. The Orange Pi 5 Plus has SPI NOR, and a loader there wins over both
# the eMMC and the card: erase it before expecting either to boot. In the
# same way a loader on the eMMC wins over the card. The NanoPi R5C has no
# SPI flash.
#
# Neither the loader nor U-Boot is built here: DDR init and BL31 are
# Rockchip's rkbin blobs, and they live in U-Boot's image, never in the
# firmware's.
set -e

BINARIES_DIR=$1
BOARD_DIR=$(cd "$(dirname "$0")" && pwd)
SOC=${OPENIPC_SOC_MODEL}

# The eMMC's kernel: a FIT of Image (gzip) and the board's DTB, loaded and
# run at 0x02200000. Not the multi-file uImage of the other arm64 boards:
# U-Boot's eMMC firmware check (common/openipc.c) takes a FIT, or a uImage
# of type kernel, and a kernel uImage carries no device tree.
dtbs=$(ls "${BINARIES_DIR}"/*.dtb)
if [ "$(echo "${dtbs}" | wc -w)" != 1 ]; then
	echo "post-image: want exactly one DTB in ${BINARIES_DIR}, have: ${dtbs}" >&2
	exit 1
fi
gzip -9 -n -c "${BINARIES_DIR}/Image" > "${BINARIES_DIR}/Image.gz"
"${HOST_DIR}/bin/mkimage" -f auto -A arm64 -O linux -T kernel -C gzip \
	-a 0x02200000 -e 0x02200000 -n "OpenIPC ${SOC}" \
	-d "${BINARIES_DIR}/Image.gz" -b "${dtbs}" "${BINARIES_DIR}/fitImage" >/dev/null

# The eMMC kernel partition is 32 MiB.
size=$(stat -c%s "${BINARIES_DIR}/fitImage")
if [ "${size}" -gt $((32 * 1024 * 1024)) ]; then
	echo "post-image: fitImage is ${size} bytes, more than the 32 MiB kernel partition" >&2
	exit 1
fi
cp -f "${BINARIES_DIR}/fitImage" "${BINARIES_DIR}/fitImage.${SOC}"
cp -f "${BINARIES_DIR}/rootfs.ext4" "${BINARIES_DIR}/rootfs.ext4.${SOC}"
cat > "${BINARIES_DIR}/emmc.manifest" <<EOF
FORMAT=1
BOOT_TYPE=fit
ROOTFS_TYPE=ext4
BOOT_IMAGE=fitImage.${SOC}
ROOTFS_IMAGE=rootfs.ext4.${SOC}
SLOT_BACKEND=uboot-env
EOF

support/scripts/genimage.sh -c "${BOARD_DIR}/${SOC}-genimage.cfg"

# U-Boot into the card's gap, from its own byte 32768 on, so the MBR stays.
# Never downloaded here: it is built (and versioned) with U-Boot, and the
# card works with any build of it.
uboot=u-boot-${SOC}-emmc.bin
if [ -f "${BINARIES_DIR}/${uboot}" ]; then
	if [ "$(stat -c%s "${BINARIES_DIR}/${uboot}")" -gt $((16128 * 1024)) ]; then
		echo "post-image: ${uboot} runs into the environment at 0xFC0000" >&2
		exit 1
	fi
	dd if="${BINARIES_DIR}/${uboot}" of="${BINARIES_DIR}/sdcard.img" \
		bs=512 skip=64 seek=64 conv=notrunc status=none
	echo "post-image: ${uboot} written into sdcard.img at 32 KiB"
else
	echo "post-image: sdcard.img has no U-Boot. Put ${uboot} beside it and add it with:"
	echo "  dd if=${uboot} of=sdcard.img bs=512 skip=64 seek=64 conv=notrunc"
fi

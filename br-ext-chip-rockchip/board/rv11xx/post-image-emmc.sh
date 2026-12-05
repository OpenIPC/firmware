#!/bin/bash
# Build the eMMC FLS from the OpenIPC kernel/rootfs:
#   zboot.img  - the existing rv1109-38x38-v10-emmc.img kernel target output:
#                an Android boot image with zImage + Rockchip resource.img
#                (the stock boot.img's second stage is "RSCE", not a raw DTB)
#   rootfs.ext2 - writable ext4 rootfs (32 MiB)
#   flash.fls  - vendor FLS (boot + system) accepted by the stock web UI
set -euo pipefail

BIN="${BINARIES_DIR:?BINARIES_DIR is not set}"
HERE="$(cd "$(dirname "$0")" && pwd)"
BOOT="$BIN/zboot.img"
ROOTFS="$BIN/rootfs.ext2"

for f in "$BOOT" "$ROOTFS"; do
	[ -f "$f" ] || { echo "post-image-emmc: missing $f" >&2; exit 1; }
done

python3 "$HERE/mkfls.py" --boot "$BOOT" --system "$ROOTFS" \
	--platform RV1109 --sensor IMX335 --output "$BIN/flash.fls"

echo "post-image-emmc: flash.fls is ready"

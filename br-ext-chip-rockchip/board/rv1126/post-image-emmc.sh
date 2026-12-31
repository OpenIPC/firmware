#!/bin/bash
# Build the eMMC FLS from the OpenIPC kernel/rootfs:
#   zboot.img  - the existing rv1109-38x38-v10-emmc.img kernel target output:
#                an Android boot image with zImage + Rockchip resource.img
#                (the stock boot.img's second stage is "RSCE", not a raw DTB)
#   rootfs.ext2 - writable ext4 rootfs (BR2_TARGET_ROOTFS_EXT2_SIZE)
#   flash.fls  - vendor FLS (boot + system) accepted by the stock web UI
set -euo pipefail

BIN="${BINARIES_DIR:?BINARIES_DIR is not set}"
HERE="$(cd "$(dirname "$0")" && pwd)"
BOOT="$BIN/zboot.img"
ROOTFS="$BIN/rootfs.ext2"

for f in "$BOOT" "$ROOTFS"; do
	[ -f "$f" ] || { echo "post-image-emmc: missing $f" >&2; exit 1; }
done

# The FLS header's platform/sensor come from the build's own config, uppercased
# the way the stock flasher keys on them ("RV1109", not the defconfig's
# "rv1109"). Read them as post-image-arm64-uimage.sh reads its BR2_CONFIG keys.
CONF="${BR2_CONFIG:-$BIN/../openipc_defconfig}"
[ -f "$CONF" ] || CONF="$BIN/../openipc_defconfig"
platform_lower=$(sed -n 's/^BR2_OPENIPC_SOC_MODEL="\([^"]*\)"$/\1/p' "$CONF" 2>/dev/null |
	head -n 1)
platform=$(printf '%s' "$platform_lower" | tr '[:lower:]' '[:upper:]')
sensor=$(sed -n 's/^BR2_OPENIPC_SNS_MODEL="\([^"]*\)"$/\1/p' "$CONF" 2>/dev/null |
	head -n 1 | tr '[:lower:]' '[:upper:]')
[ -n "$platform" ] && [ -n "$sensor" ] || {
	echo "post-image-emmc: BR2_OPENIPC_SOC_MODEL/SNS_MODEL not found in $CONF" >&2
	exit 1
}

python3 "$HERE/mkfls.py" --boot "$BOOT" --system "$ROOTFS" \
	--platform "$platform" --sensor "$sensor" --output "$BIN/flash.fls"

# Generic eMMC package roles: sysupgrade resolves the images by role rather
# than hardcoding Rockchip artifact names. The suffixed names are what
# REPACK_EMMC copies into the package.
cat > "$BIN/emmc.manifest" <<EOF
FORMAT=1
BOOT_TYPE=android
ROOTFS_TYPE=ext4
BOOT_IMAGE=zboot.img.$platform_lower
ROOTFS_IMAGE=rootfs.ext2.$platform_lower
SLOT_BACKEND=misc-avbab
EOF

echo "post-image-emmc: flash.fls and emmc.manifest are ready"

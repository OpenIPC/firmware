#!/bin/sh
# Drop the e2fsprogs tools nothing on the image runs, and make mke2fs's ext4
# defaults ones the image's own kernel can mount.
#
# Buildroot's e2fsprogs package installs every tool it builds and offers a
# switch for only a few of them. An image with e2fsprogs wants it to make,
# check and label an ext4 disk: mke2fs (mkfs.ext2/3/4), e2fsck (fsck.ext2/3/4)
# and tune2fs (e2label). The rest are diagnostic and developer utilities, and
# no script in the tree names any of them:
#
#   dumpe2fs, e2mmpstatus   print superblock and group descriptors
#   badblocks               surface scan
#   e2freefrag, filefrag    free-space and per-file fragmentation reports
#   e2undo                  replays an undo file nothing here writes
#   e4crypt                 ext4 encryption policies (the kernels have none)
#   logsave                 boot-time fsck logging for sysvinit
#   mklost+found            mke2fs already makes it
#   chattr, lsattr          file attributes
#   compile_et, mk_cmds     build-time code generators, with their
#                           /usr/share/et and /usr/share/ss templates
#   libss                   debugfs's command line, and debugfs is off
#                           unless BR2_PACKAGE_E2FSPROGS_DEBUGFS
#
# Measured on ssr621q_lite: 153KB stripped out of the target dir.
#
# e2fsprogs installs its upstream /etc/mke2fs.conf, whose ext4 features
# follow current kernels. An older kernel refuses a filesystem made with a
# feature it does not know, or mounts it read-only, so a disk formatted on
# the device (mkfs.ext4 from a shell, or vigil's Disk Manager) cannot be
# recorded onto. Seen on xm8536d_lite (Linux 3.10, e2fsprogs 1.47.0):
# "EXT4-fs (sda1): Couldn't mount because of unsupported optional features
# (2000)", the 2000 being metadata_csum_seed. Each feature below leaves the
# ext4 type when the kernel predates it:
#
#   orphan_file         5.15: an older kernel ignores it, but the
#                       orphan_present flag an unclean shutdown leaves makes
#                       it mount the disk read-only
#   metadata_csum_seed  4.4: refused
#   metadata_csum       3.18: mounted since 3.5, but mke2fs itself asks for
#                       3.18 or later for the checksums' stability
#   huge_file           no read-write mount on a 32-bit kernel without
#                       CONFIG_LBDAF, which 5.2 made always on
#
# The kernel's version comes from the modules' directory, its configuration
# from its build directory; with no version the file is left as it is.
set -eu

TARGET_DIR="${1:?target dir required}"

freed=0
dropped=
drop() {
	[ -e "${TARGET_DIR}/$1" ] || [ -L "${TARGET_DIR}/$1" ] || return 0
	[ -L "${TARGET_DIR}/$1" ] || freed=$((freed + $(du -sb "${TARGET_DIR}/$1" | cut -f1)))
	rm -rf "${TARGET_DIR:?}/$1"
	dropped="${dropped} ${1##*/}"
}

for tool in sbin/dumpe2fs sbin/e2mmpstatus sbin/badblocks sbin/e2freefrag \
	sbin/filefrag sbin/e2undo sbin/e4crypt sbin/logsave sbin/mklost+found \
	bin/chattr bin/lsattr bin/compile_et bin/mk_cmds \
	usr/share/et usr/share/ss; do
	drop "${tool}"
done

if [ ! -e "${TARGET_DIR}/sbin/debugfs" ] && [ ! -e "${TARGET_DIR}/usr/sbin/debugfs" ]; then
	for lib in "${TARGET_DIR}"/usr/lib/libss.so*; do
		[ -e "${lib}" ] || [ -L "${lib}" ] || continue
		drop "usr/lib/${lib##*/}"
	done
fi

[ -n "${dropped}" ] && echo "prune-e2fsprogs: dropped${dropped} ($((freed / 1024))KB)"

CONF="${TARGET_DIR}/etc/mke2fs.conf"
version=
for dir in "${TARGET_DIR}"/lib/modules/*; do
	[ -d "${dir}" ] && version="${dir##*/}"
done
if [ -f "${CONF}" ] && [ -n "${version}" ]; then
	major="${version%%.*}"
	minor="${version#*.}"
	minor="${minor%%[!0-9]*}"
	kver=$((major * 1000 + minor))
	kconfig=
	for config in "${BUILD_DIR:-}"/linux-*/.config; do
		[ -f "${config}" ] && kconfig="${config}"
	done
	features=
	[ "${kver}" -lt 5015 ] && features="${features} orphan_file"
	[ "${kver}" -lt 4004 ] && features="${features} metadata_csum_seed"
	[ "${kver}" -lt 3018 ] && features="${features} metadata_csum"
	# a 64-bit kernel has no CONFIG_LBDAF and always takes huge_file
	if [ "${kver}" -lt 5002 ] && { [ -z "${kconfig}" ] ||
		{ ! grep -q '^CONFIG_64BIT=y' "${kconfig}" &&
		! grep -q '^CONFIG_LBDAF=y' "${kconfig}"; }; }; then
		features="${features} huge_file"
	fi
	for feature in ${features}; do
		sed -i "/^[[:space:]]*ext4 = {/,/}/ {
			/^[[:space:]]*features = /s/\([=,]\)${feature}\(,\|\$\)/\1\2/
			/^[[:space:]]*features = /s/,,/,/
			/^[[:space:]]*features = /s/,\$//
		}" "${CONF}"
	done
	[ -n "${features}" ] && echo "prune-e2fsprogs: Linux ${version}: ext4 without${features}"
fi
exit 0

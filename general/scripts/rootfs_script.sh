#!/bin/bash
DATE=$(date +%y.%m.%d)
FILE=${TARGET_DIR}/usr/lib/os-release
LATE_OVERLAY_LIST="${BR2_EXTERNAL_GENERAL_PATH}/scripts/late-overlays.list"
LATE_POST_BUILD_HOOKS="${BR2_EXTERNAL_GENERAL_PATH}/scripts/late-post-build-hooks.list"

echo OPENIPC_VERSION=${DATE:0:1}.${DATE:1} >> ${FILE}
date +GITHUB_VERSION="\"${GIT_BRANCH-local}+${GIT_HASH-build}, %Y-%m-%d"\" >> ${FILE}
echo BUILD_OPTION=${OPENIPC_VARIANT} >> ${FILE}
echo BUILD_ID=${BUILD_ID:-local-$(date -u +%Y%m%d)-${GIT_HASH-build}} >> ${FILE}
echo BUILD_SHA=${BUILD_SHA:-${GIT_HASH-build}} >> ${FILE}
PLATFORM=${BUILD_PLATFORM:-${OPENIPC_SOC_MODEL}_${OPENIPC_VARIANT}}
echo BUILD_PLATFORM=${PLATFORM} >> ${FILE}
# The chips this image also serves (BR2_OPENIPC_SOC_ALIASES), for the scripts
# that have to tell the die they run on from the image they were built as.
if [ -n "${OPENIPC_SOC_ALIASES}" ]; then
	echo SOC_ALIASES="\"${OPENIPC_SOC_ALIASES}\"" >> ${FILE}
fi
date +TIME_STAMP=%s >> ${FILE}

# The image ships no majestic.yaml: majestic runs on its own defaults until a
# setting is saved. The package stopped installing one, but an output directory
# built before that still holds it, and Buildroot does not reinstall a package
# whose recipe changed, so it is removed here on every build.
rm -f ${TARGET_DIR}/etc/majestic.yaml

CONF="AXERA_OSDRV_AX620E=y|OSDRV_T30=y|OSDRV_V85X=y|LIBV4L=y|MAVLINK_ROUTER=y|RUBYFPV=y|ONYXFPV=y|WIFIBROADCAST=y|WIFIBROADCAST_NG=y|AUDIO_PROCESSING_OPENIPC=y"
if ! grep -qP ${CONF} ${BR2_CONFIG}; then
	if grep -q "USES_GLIBC=y" "${BR2_CONFIG}"; then
		# A glibc board used to keep libstdc++ unconditionally, because its
		# vendor blobs may link it. Keep it only when something on the image
		# names it -- as DT_NEEDED or as a dlopen() string, both raw bytes
		# here. That over-matches, which is the safe way round. On
		# ssc338q_ultimate nothing does (zerotier-one links its C++ runtime
		# statically), and its 1.4 MB, 427 KB of xz, was what pushed the
		# rootfs over 8192 KB. As in prune-libnl.sh, the pass must be able to
		# see inside a binary (every dynamic ELF names libc.so) before an
		# empty result is trusted.
		libc_seen=$(find "${TARGET_DIR}" -type f ! -name 'libstdc++*' -print0 | xargs -0 -r grep -laF -e 'libc.so' 2>/dev/null | head -n 1)
		stdcpp_used=$(find "${TARGET_DIR}" -type f ! -name 'libstdc++*' -print0 | xargs -0 -r grep -laF -e 'libstdc++.so' 2>/dev/null | head -n 1)
		if [ -n "${libc_seen}" ] && [ -z "${stdcpp_used}" ]; then
			echo "rootfs_script: nothing on this glibc image names libstdc++.so, dropping it"
			rm -f "${TARGET_DIR}"/usr/lib/libstdc++*
		fi
	else
		rm -f ${TARGET_DIR}/usr/lib/libstdc++*
	fi
fi

# mosquitto builds its C++ binding wherever the toolchain has C++, and the
# binding cannot load once libstdc++ is gone above. Nothing here links it, and
# it is the last thing naming libgcc_s on a C++-free image (hi3516cv6xx
# ultimate without zerotier-one), which keeps that alive below too.
if [ ! -e "${TARGET_DIR}/usr/lib/libstdc++.so.6" ]; then
	rm -f "${TARGET_DIR}"/usr/lib/libmosquittopp*
fi

if grep -q "USES_MUSL=y" ${BR2_CONFIG}; then
	ln -sf libc.so ${TARGET_DIR}/lib/ld-uClibc.so.0
	ln -sf ../../lib/libc.so ${TARGET_DIR}/usr/bin/ldd

	# The external toolchain copies libgcc_s and libatomic into every image
	# whether anything links them or not: 36KB of squashfs on hi3516ev300,
	# which is what tipped its lite board over the cap on 2026-09-25. musl
	# never loads libgcc_s itself -- uClibc and glibc do, for pthread_cancel,
	# so this stays inside the musl branch. The test is the name appearing
	# anywhere in the target, which covers a NEEDED entry and a dlopen() by
	# literal name alike, and keeps them for any board that ships C++.
	for lib in libgcc_s libatomic; do
		if ! grep -rqaF -D skip --exclude="${lib}.so*" "${lib}.so" ${TARGET_DIR}; then
			rm -f ${TARGET_DIR}/lib/${lib}.so* ${TARGET_DIR}/usr/lib/${lib}.so*
		fi
	done
fi

# The same on glibc, for the libraries glibc itself never loads: the external
# toolchain copies libatomic, libnsl and libanl in unasked, and on
# ssc338q_ultimate nothing names any of them: 28KB of squashfs, on a board
# whose overlay was a block short of mounting (#3286). libgcc_s stays: glibc dlopen()s it for
# pthread_cancel. The NSS modules stay too, loaded by a name glibc builds.
if grep -q "USES_GLIBC=y" ${BR2_CONFIG}; then
	for lib in libatomic libnsl libanl; do
		if ! grep -rqaF -D skip --exclude="${lib}.so*" "${lib}.so" ${TARGET_DIR}; then
			rm -f ${TARGET_DIR}/lib/${lib}.so* ${TARGET_DIR}/usr/lib/${lib}.so*
		fi
	done
fi

# depmod writes a binary index beside every text one, plus
# modules.builtin.modinfo, for kmod. Every board here runs busybox modprobe,
# which reads modules.dep, modules.alias, modules.symbols and modules.builtin as
# text and never opens the rest: 52KB on hi3516cv6xx, 12KB of squashfs, enough
# to bring its lite board back under the cap. Kept wherever kmod is installed.
if [ -z "$(find ${TARGET_DIR}/bin ${TARGET_DIR}/sbin ${TARGET_DIR}/usr/bin ${TARGET_DIR}/usr/sbin -name kmod -type f 2>/dev/null)" ]; then
	rm -f ${TARGET_DIR}/lib/modules/*/modules.*.bin ${TARGET_DIR}/lib/modules/*/modules.builtin.modinfo

	# busybox opens modules.symbols only for a "symbol:X" request, which only
	# symbol_request(X) makes, and that macro leaves the literal in its caller.
	# With none in the kernel or in a shipped module the file is dead weight:
	# 12KB on hi3516cv6xx, 1.5KB of squashfs, part of what brought its lite
	# board back under the cap. Kept if the kernel cannot be found to check.
	vmlinux=$(ls ${BUILD_DIR:-/nonexistent}/linux-*/vmlinux 2>/dev/null | head -n1)
	if [ -n "${vmlinux}" ] && ! grep -qaF 'symbol:' "${vmlinux}" &&
		! grep -rqaF 'symbol:' --exclude='modules.*' ${TARGET_DIR}/lib/modules 2>/dev/null; then
		rm -f ${TARGET_DIR}/lib/modules/*/modules.symbols
	fi
fi

# The overlay's WireGuard client drives wg, which only wireguard-tools (or
# wireguard-tools-openipc, its fork for 3.0-header toolchains) installs.
# Without it /usr/sbin/wireguard can never bring wg0 up, so it goes with its
# init script and interface stanza: 0.7KB of squashfs on hi3516cv6xx lite.
if ! grep -qE '^BR2_PACKAGE_WIREGUARD_TOOLS(_OPENIPC)?=y' ${BR2_CONFIG}; then
	rm -f ${TARGET_DIR}/usr/sbin/wireguard ${TARGET_DIR}/etc/init.d/S98wireguard \
		${TARGET_DIR}/etc/network/interfaces.d/wg0
fi

# The eMMC A/B helpers only act on a GPT layout with PARTNAME=overlay/misc and
# the post-image-emmc build; NAND/NOR/SD images must not carry them.
if ! grep -q 'post-image-emmc' "${BR2_CONFIG}"; then
	rm -f "${TARGET_DIR}/usr/sbin/emmc-migrate" \
		"${TARGET_DIR}/usr/sbin/slot-misc" \
		"${TARGET_DIR}/etc/init.d/S99slotmark"
fi

LIST="${BR2_EXTERNAL_GENERAL_PATH}/scripts/excludes/${OPENIPC_SOC_MODEL}_${OPENIPC_VARIANT}.list"
if [ -f "${LIST}" ]; then
	# These lists name files by hand, so they go stale in one direction without
	# anything saying so: a package renames or drops a sensor blob and the entry
	# that used to prune it silently prunes nothing, while the board keeps paying
	# for whatever replaced it. OpenIPC/builder's hi3518ev200_lite list names 25
	# sensor .so files where the package now ships 17. The old form was a single
	# `xargs -a ... rm -f`, which cannot tell the two cases apart -- and fed its
	# `#` separator lines to rm as literal paths besides.
	#
	# Report, never fail: an image that ships a few kB it meant to drop is a
	# size problem to look at, not a reason to break the build.
	stale=0
	total=0
	while IFS= read -r entry || [ -n "${entry}" ]; do
		case "${entry}" in
			''|\#*) continue ;;
		esac
		total=$((total + 1))
		if [ -e "${TARGET_DIR}${entry}" ] || [ -L "${TARGET_DIR}${entry}" ]; then
			rm -f "${TARGET_DIR}${entry}"
		else
			stale=$((stale + 1))
			echo "excludes: ${entry} matched no file"
		fi
	done < "${LIST}"
	if [ ${stale} -gt 0 ]; then
		echo "excludes: ${stale} of ${total} entries in ${LIST##*/} matched no file"
	fi
fi

if [ -f "${LATE_OVERLAY_LIST}" ]; then
	while IFS=: read -r symbol overlay_relpath; do
		[ -n "${symbol}" ] || continue
		case "${symbol}" in
			\#*) continue ;;
		esac

		if grep -q "^${symbol}=y" "${BR2_CONFIG}"; then
			overlay_dir="${BR2_EXTERNAL_GENERAL_PATH}/${overlay_relpath}"
			if [ -d "${overlay_dir}" ]; then
				rsync -a "${overlay_dir}/" "${TARGET_DIR}/"
			fi
		fi
	done < "${LATE_OVERLAY_LIST}"
fi

if [ -f "${LATE_POST_BUILD_HOOKS}" ]; then
	while IFS=: read -r symbol hook_relpath; do
		[ -n "${symbol}" ] || continue
		case "${symbol}" in
			\#*) continue ;;
		esac

		if grep -q "^${symbol}=y" "${BR2_CONFIG}"; then
			hook_script="${BR2_EXTERNAL_GENERAL_PATH}/${hook_relpath}"
			if [ -x "${hook_script}" ]; then
				"${hook_script}" "${TARGET_DIR}"
			fi
		fi
	done < "${LATE_POST_BUILD_HOOKS}"
fi

# NAND FIT: a board whose NAND image carries the kernel as a FIT in its
# `kernel` UBI volume ships board/<family>/nand-fit.its. ubinize packs the
# volumes right after this script and before post-image, so the FIT has to
# exist by now. The kernel and its DTB come straight from the kernel tree --
# BINARIES_DIR only gets the uImage, which has the DTB appended and is what the
# NOR image still boots. The .its names them as the kernel tree has them:
# its kernel (zImage on arm, Image.gz on arm64) from arch/<arch>/boot, each DTB
# from arch/<arch>/boot/dts, by its path there (vendor/<name>.dtb on arm64).
NAND_FIT_ITS="${BR2_EXTERNAL_GENERAL_PATH}/../br-ext-chip-${OPENIPC_SOC_VENDOR}/board/${OPENIPC_SOC_FAMILY}/nand-fit.its"
# One built for another board in a reused output directory must not ride along:
# repack packs whatever fitImage it finds. (cv6xx makes its own in post-image,
# which runs after this.)
rm -f "${BINARIES_DIR}/fitImage"
if [ -f "${NAND_FIT_ITS}" ] && grep -q "^BR2_TARGET_ROOTFS_UBI=y" "${BR2_CONFIG}"; then
	# The kernel's architecture comes from the config: an arm64 kernel tree
	# has an arch/arm/boot directory too, so testing which one exists can
	# pick the wrong one.
	KARCH=arm
	grep -q "^BR2_aarch64=y" "${BR2_CONFIG}" && KARCH=arm64
	KBOOT=$(ls -d "${BUILD_DIR}"/linux-*/arch/${KARCH}/boot 2>/dev/null | grep -v headers | head -1)
	FIT_DIR="${BINARIES_DIR}/nand-fit"
	rm -rf "${FIT_DIR}" && mkdir -p "${FIT_DIR}" || exit 1
	# @SOC@ is the SoC the FIT is stamped with (sysupgrade's fit_soc reads it);
	# @PLATFORM@ the BUILD_PLATFORM above (fit_platform reads that one);
	# @DTB@ is for a family .its whose models each build their own
	# <model>-demb.dtb (hi3516ev200 family); @KERNEL_DTB@ for one whose
	# defconfigs each name an in-tree devicetree of their own (rv1126 family:
	# the first of BR2_LINUX_KERNEL_INTREE_DTS_NAME). An .its naming its DTB
	# outright has neither and is copied as it is.
	KERNEL_DTB=$(sed -n 's/^BR2_LINUX_KERNEL_INTREE_DTS_NAME="\([^" ]*\).*/\1.dtb/p' "${BR2_CONFIG}")
	sed -e "s/@SOC@/${OPENIPC_SOC_MODEL}/" -e "s/@PLATFORM@/${PLATFORM}/" \
		-e "s/@DTB@/${OPENIPC_SOC_MODEL}-demb.dtb/g" \
		-e "s#@KERNEL_DTB@#${KERNEL_DTB}#g" \
		"${NAND_FIT_ITS}" > "${FIT_DIR}/nand-fit.its" || exit 1
	# Every file the stamped .its names: DTBs from the kernel's dts output, at
	# the path the .its gives them, the kernel from the boot directory.
	for f in $(grep -o '/incbin/("[^"]*")' "${FIT_DIR}/nand-fit.its" | sed 's/.*("\(.*\)")/\1/'); do
		case "${f}" in
			*.dtb) src="${KBOOT}/dts/${f}" ;;
			*) src="${KBOOT}/${f}" ;;
		esac
		mkdir -p "${FIT_DIR}/$(dirname "${f}")" &&
			cp "${src}" "${FIT_DIR}/${f}" || { echo "NAND FIT: no ${src}" >&2; exit 1; }
	done
	"${HOST_DIR}/bin/mkimage" -f "${FIT_DIR}/nand-fit.its" "${BINARIES_DIR}/fitImage" || exit 1
	rm -rf "${FIT_DIR}"
fi

# Root's login shell on an unclaimed camera is /usr/sbin/openipc-claim (see
# overlay/etc/passwd), and dropbear checks a login shell against /etc/shells
# through getusershell() BEFORE it ever runs -- an unlisted shell is rejected at
# authentication with "Permission denied", so the gate would never get to run
# and, worse, could never disable itself either: the self-heal that puts /bin/sh
# back happens at login, and there is no login. Verified on hi3516ev300, where
# key auth stopped working the moment the shell changed.
#
# Appended here rather than shipped as overlay/etc/shells because the file is
# built up by TARGET_FINALIZE_HOOKS -- busybox adds /bin/ash, skeleton-init
# adds /bin/sh -- and the overlay is rsynced over the target AFTER those hooks
# have run. An overlay copy would replace their work with a hardcoded list that
# goes quietly wrong the next time buildroot changes what it registers. The
# post-build script runs after both, so appending composes with whatever they
# decided. Same grep guard buildroot's own hooks use, so a re-run adds nothing.
CLAIM_SHELL=/usr/sbin/openipc-claim
if [ -x "${TARGET_DIR}${CLAIM_SHELL}" ]; then
	grep -qsE "^${CLAIM_SHELL}\$" "${TARGET_DIR}/etc/shells" \
		|| echo "${CLAIM_SHELL}" >> "${TARGET_DIR}/etc/shells"
fi

# GDB's pretty-printers for libstdc++, copied in beside it from the toolchain.
rm -f "${TARGET_DIR}"/usr/lib/*-gdb.py

# Mozilla's whole store is 121 roots and ~100KB of squashfs; most of it is
# national and regional roots a camera's outbound HTTPS never meets. Lite keeps
# the operators named in ca-bundle-lite.keep, ~60KB less (#2508). A bundle that
# lost GitHub's or Let's Encrypt's root would only show up once sysupgrade had
# nowhere left to fetch from, so a keep-list that has gone stale fails the build
# here instead.
CA_BUNDLE="${TARGET_DIR}/etc/ssl/certs/ca-certificates.crt"
if [ "${OPENIPC_VARIANT}" = "lite" ] && [ -f "${CA_BUNDLE}" ]; then
	python3 "${BR2_EXTERNAL_GENERAL_PATH}/scripts/filter-ca-bundle.py" \
		"${BR2_EXTERNAL_GENERAL_PATH}/scripts/ca-bundle-lite.keep" "${CA_BUNDLE}" || exit 1
fi

# Comments are worth writing and worth keeping in git; they are not worth
# flashing. sysupgrade alone had grown to 52KB, 57% of it comment, and on
# 2026-08-18 it pushed hi3519v101_lite 4KB past its 5120KB rootfs cap -- a board
# that had been sitting at exactly 5120/5120 for some time. Stripping here buys
# 16KB back on that image and ~24KB across all shipped scripts.
#
# Runs LAST, so the late overlays and hooks above are covered too. Discovery is
# by shebang, matching test_shell_parse.sh -- including its one exception,
# /etc/profile, which the login shell sources and which carries no shebang.
STRIPPER="${BR2_EXTERNAL_GENERAL_PATH}/scripts/strip-shell-comments.awk"
if [ -f "${STRIPPER}" ]; then
	STRIP_TMP=$(mktemp)
	STRIP_ERR=$(mktemp)
	# -type f skips the busybox applet symlinks; writing through `cat` rather
	# than `mv` keeps each file's own mode and inode.
	find "${TARGET_DIR}" -type f | while IFS= read -r script; do
		# Weed out binaries before reading a line of one: a rootfs is mostly
		# ELF, and their NUL bytes make the shebang test below warn per file.
		grep -Iq . "${script}" 2>/dev/null || continue

		case "$(head -1 "${script}" 2>/dev/null)" in
			'#!'*sh*) ;;
			*) [ "${script}" = "${TARGET_DIR}/etc/profile" ] || continue ;;
		esac

		awk -f "${STRIPPER}" "${script}" > "${STRIP_TMP}" 2>/dev/null || continue
		# A truncated result means awk gave up half way; keep the original.
		[ -s "${STRIP_TMP}" ] || continue

		# The redirection truncates ${script} before cat writes a byte, so a
		# failure here -- ENOSPC is the realistic one, on a runner that has just
		# built a rootfs -- leaves a half-written or empty script in the image.
		# That is the exact thing this pass must not do: an empty S40network or
		# load_hisilicon still builds green and bricks the camera quietly. There
		# is no original left to restore by then, so fail the build instead.
		if ! cat "${STRIP_TMP}" > "${script}"; then
			echo "rootfs_script: failed to write stripped ${script}" >&2
			echo failed > "${STRIP_ERR}"
			break
		fi
	done

	# `find | while` runs the loop in a subshell, so the failure comes back
	# through the file rather than through its exit status.
	if [ -s "${STRIP_ERR}" ]; then
		rm -f "${STRIP_TMP}" "${STRIP_ERR}"
		exit 1
	fi
	rm -f "${STRIP_TMP}" "${STRIP_ERR}"
fi

# eMMC images carry a small ext4 rootfs inside a much larger partition: the
# rv1109_emmc_ultimate target builds 48 MiB, while system_a is 736 MiB. Grow the
# filesystem to the partition on the first boot (resize2fs is online-safe and
# a no-op once the filesystem already spans it), so the vendor media
# libraries and a full majestic fit. Only images that ship resize2fs and an
# ext4 rootfs get the script; NAND/UBI images do not.
if grep -q '^BR2_PACKAGE_E2FSPROGS_RESIZE2FS=y' "${BR2_CONFIG}" &&
   grep -q '^BR2_TARGET_ROOTFS_EXT2_4=y' "${BR2_CONFIG}"; then
	cat > "${TARGET_DIR}/etc/init.d/S39resize" <<'RESIZE_EOF'
#!/bin/sh
# Grow the root filesystem to the partition it lives in. On a filesystem
# that already fills the partition this only reads the superblock.
[ -x /sbin/resize2fs ] || exit 0
case "$(awk '$2 == "/" {print $3}' /proc/mounts 2>/dev/null)" in
ext2|ext3|ext4)
	if ! resize2fs /dev/root >/dev/null 2>&1; then
		echo "S39resize: resize2fs /dev/root failed" > /dev/kmsg 2>/dev/null || true
	fi
	;;
esac
RESIZE_EOF
	chmod 755 "${TARGET_DIR}/etc/init.d/S39resize"
fi

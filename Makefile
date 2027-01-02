BR_VER = 2024.02.10
BR_MAKE = $(MAKE) -C $(TARGET)/buildroot-$(BR_VER) BR2_EXTERNAL=$(PWD)/general O=$(TARGET)
BR_LINK = https://github.com/buildroot/buildroot/archive
BR_FILE = /tmp/buildroot-$(BR_VER).tar.gz
BR_CONF = $(TARGET)/openipc_defconfig
TARGET ?= $(PWD)/output
# TARGET is this Makefile's name for the output directory, and it stops here. A
# variable given on the make command line is exported to every recipe and handed
# to sub-makes through MAKEFLAGS, so `make TARGET=...` used to reach Buildroot and
# every package's configure. host-libffi's AX_ENABLE_BUILDDIR takes $TARGET as a
# build subdirectory, then re-runs ../../configure from it and fails (#2794).
# Buildroot is told where to build by O=$(TARGET); the one sub-make of this file
# that needs TARGET, repack-final's, passes it explicitly.
MAKEOVERRIDES := $(filter-out TARGET=%,$(MAKEOVERRIDES))
unexport TARGET
export CMAKE_POLICY_VERSION_MINIMUM := 3.5

# GCC 15 defaults to -std=gnu23, where an empty parameter list means "takes no
# arguments" rather than "unspecified". Several host packages Buildroot pins
# here predate that and their configure probes stop compiling: gmp 6.3.0 fails
# its compiler test with "too many arguments to function 'g'", which surfaces as
# the far less helpful "could not find a working compiler" and halts any
# `make toolchain` on a current distro. Pin the dialect rather than carry a
# version bump for every affected host package. Applies only to host C builds,
# is overridable from the environment, and is a no-op on hosts whose GCC still
# defaults to gnu17.
#
# "Applies only to host C builds" is what the prepare: rule below has to make
# true -- Buildroot appends HOST_CFLAGS to HOST_CXXFLAGS wholesale.
HOST_CFLAGS ?= -O2 -std=gnu17
export HOST_CFLAGS

include $(PWD)/general/toolchain-host.mk

CONFIG = $(error variable BOARD not defined)
TIMER := $(shell date +%s)

ifeq ($(or $(MAKECMDGOALS), $(BOARD)),)
LIST := $(shell find ./br-ext-*/configs/*_defconfig | sort | \
	sed -E "s/br-ext-chip-(.+).configs.(.+)_defconfig/'\2' '\1 \2'/")
BOARD := $(or $(shell whiptail --title "Available boards" --menu "Select a config:" 20 70 12 \
	--notags $(LIST) 3>&1 1>&2 2>&3),$(CONFIG))
endif

ifneq ($(BOARD),)
CONFIG := $(shell find br-ext-*/configs/*_defconfig | grep -m1 $(BOARD))
include $(CONFIG)
endif

ifneq ($(filter repack,$(MAKECMDGOALS)),)
-include $(BR_CONF)
endif

all: repack-final timer

build: defconfig
	@$(call CHECK_TOOLCHAIN_HOST)
	@$(BR_MAKE) all -j$(shell nproc)

br-%: defconfig
	@$(if $(filter %config %clean,$(subst br-,,$@)),true,$(call CHECK_TOOLCHAIN_HOST))
	@$(BR_MAKE) $(subst br-,,$@) -j$(shell nproc)

defconfig: prepare
	@echo --- $(or $(CONFIG),$(error variable BOARD not found))
	@cat $(CONFIG) $(PWD)/general/openipc.fragment > $(BR_CONF)
	@grep -s '^BR2_GLOBAL_PATCH_DIR=' $(CONFIG) >> $(BR_CONF) || true
	@$(BR_MAKE) BR2_DEFCONFIG=$(BR_CONF) defconfig

prepare:
	@if test ! -e $(TARGET)/buildroot-$(BR_VER); then \
		wget -c -q $(BR_LINK)/$(BR_VER).tar.gz -O $(BR_FILE); \
		mkdir -p $(TARGET); tar -xf $(BR_FILE) -C $(TARGET); fi
	@# The majestic and majestic-webui tarballs are rolling release assets:
	@# a fixed filename, no hash, refreshed upstream whenever those repos
	@# publish. Buildroot's dl cache keeps the first copy forever, so a
	@# from-source build with an old cache pairs a majestic that expects the
	@# setup page with a webui from before the page existed -- the browser
	@# door then 404s while SSH works. Expire cached copies after a day;
	@# fresh ones are kept, offline rebuilds inside that window still work,
	@# and CI downloads into an empty cache every run and never gets here.
	@find $(or $(BR2_DL_DIR),$(TARGET)/buildroot-$(BR_VER)/dl) -maxdepth 2 \
		\( -name 'majestic.*.master.tar.bz2' -o -name 'majestic-webui-dist.tar.gz' \) \
		-mmin +1440 -delete 2>/dev/null || true
	@if test -f $(TARGET)/buildroot-$(BR_VER)/linux/Config.in; then \
		sed -i '/source "$$(BR2_EXTERNAL_GENERAL_PATH)\/linux\/Config.ext.in"/d' \
			$(TARGET)/buildroot-$(BR_VER)/linux/Config.in; \
		grep -qF 'source "$$BR2_EXTERNAL_GENERAL_PATH/linux/Config.ext.in"' \
			$(TARGET)/buildroot-$(BR_VER)/linux/Config.in || \
		sed -i '/source "linux\/Config.ext.in"/a source "$$BR2_EXTERNAL_GENERAL_PATH/linux/Config.ext.in"' \
			$(TARGET)/buildroot-$(BR_VER)/linux/Config.in; \
	fi
	@# Keep the C dialect pinned at the top of this file out of host C++ builds.
	@# package/Makefile.in does `HOST_CXXFLAGS += $$(HOST_CFLAGS)`, so -std=gnu17
	@# reaches every host C++ compile, where it is not a C++ dialect at all: g++
	@# ignores it and prints "command-line option '-std=gnu17' is valid for
	@# C/ObjC but not for C++". Compilation still succeeds -- what does not is
	@# CMake, whose cm_check_cxx_feature discards any feature whose try_compile
	@# output contains the word "warning" (Source/Checks/cm_cxx_features.cmake).
	@# host-cmake therefore decides the compiler has no std::unique_ptr and
	@# aborts its own configure, taking every `make BOARD=...` with it.
	@# Filtering -std= rather than that one value so a C dialect set from the
	@# environment does not reintroduce this.
	@if test -f $(TARGET)/buildroot-$(BR_VER)/package/Makefile.in; then \
		grep -qF 'filter-out -std=%' \
			$(TARGET)/buildroot-$(BR_VER)/package/Makefile.in || \
		sed -i 's|^HOST_CXXFLAGS += \$$(HOST_CFLAGS)$$|HOST_CXXFLAGS += $$(filter-out -std=%,$$(HOST_CFLAGS))|' \
			$(TARGET)/buildroot-$(BR_VER)/package/Makefile.in; \
	fi
	@# Build host-tar without POSIX ACLs. Its configure finds the build host's
	@# libacl on its own, and acl 2.4.0 declares acl_get_file_at(),
	@# acl_set_file_at() and acl_delete_def_file_at() in <sys/acl.h>, with an
	@# at_flags argument. tar 1.34's src/xattrs.c defines static wrappers of
	@# the same names and different types, so host-tar stops with "conflicting
	@# types for 'acl_get_file_at'", and with it every build from a fresh output
	@# directory. Buildroot already builds the target tar --without-posix-acls
	@# unless BR2_PACKAGE_ACL is set. The host tar only packs archives here and
	@# needs no ACL support, and the wrappers sit under HAVE_POSIX_ACLS.
	@# The flag goes in as its own `+=` line ahead of the host package's eval,
	@# so it does not depend on how tar.mk spells HOST_TAR_CONF_OPTS; and if a
	@# Buildroot bump moves that eval, prepare says so instead of leaving
	@# host-tar to fail with the original error.
	@if test -f $(TARGET)/buildroot-$(BR_VER)/package/tar/tar.mk; then \
		tarmk=$(TARGET)/buildroot-$(BR_VER)/package/tar/tar.mk; \
		grep -q '^HOST_TAR_CONF_OPTS += --without-posix-acls$$' $$tarmk || \
		sed -i 's|^\$$(eval \$$(host-autotools-package))$$|HOST_TAR_CONF_OPTS += --without-posix-acls\n&|' $$tarmk; \
		grep -q '^HOST_TAR_CONF_OPTS += --without-posix-acls$$' $$tarmk || { \
			echo "prepare: could not add --without-posix-acls to host-tar in $$tarmk" >&2; exit 1; }; \
	fi

help:
	@printf "BR-OpenIPC usage:\n \
	- make list - show available device configurations\n \
	- make deps - install build dependencies\n \
	- make clean - remove defconfig and target folder\n \
	- make package - list available packages\n \
	- make distclean - remove buildroot and output folder\n \
	- make br-linux - build linux kernel only\n\n \
	Toolchains are downloaded for the build host, x86_64 or aarch64, as\n \
	uname -m reports it. TOOLCHAIN_HOST_ARCH=x86_64 or aarch64 overrides\n \
	that. Few platforms have an aarch64 toolchain published; for the others\n \
	the build stops and says how to build one with make toolchain.\n\n"

list:
	@ls -1 br-ext-chip-*/configs

package:
	@find $(PWD)/general/package/* -maxdepth 0 -type d -printf "br-%f\n" | grep -v patch

toolname:
	@echo toolchain.$(BR2_OPENIPC_SOC_VENDOR)-$(BR2_OPENIPC_SOC_FAMILY)$(OPENIPC_TOOLCHAIN_SUFFIX)

clean:
	@rm -rf $(TARGET)/build $(TARGET)/images $(TARGET)/per-package $(TARGET)/target

distclean:
	@rm -rf $(BR_FILE) $(TARGET)

audit-abi:
	@python3 $(PWD)/general/scripts/audit-vendor-abi.py

deps:
	sudo apt-get install -y automake autotools-dev bc build-essential cpio \
		curl file fzf git libncurses-dev libtool lzop make rsync unzip wget libssl-dev \
		python3 python3-pip
	# kconfiglib is the only non-stdlib dep added by general/scripts/kconfig_graph.py;
	# install with --break-system-packages on PEP 668 distros (Ubuntu 24.04+, Debian 12+).
	python3 -m pip install --user --break-system-packages kconfiglib

timer:
	@echo - Build time: $(shell date -d @$(shell expr $(shell date +%s) - $(TIMER)) -u +%M:%S)

toolchain: defconfig
ifeq ($(BR2_TOOLCHAIN_EXTERNAL),y)
	@cp -rf $(PWD)/general/package/gcc $(TARGET)/buildroot-$(BR_VER)/package
	@$(MAKE) -f $(PWD)/general/toolchain.mk BR_CONF=$(BR_CONF) CONFIG=$(PWD)/$(CONFIG)
	@$(BR_MAKE) BR2_DEFCONFIG=$(BR_CONF) defconfig
endif
	@$(BR_MAKE) sdk -j$(shell nproc)
	@$(call BUNDLE_SDK)

toolchain-asan: defconfig
ifeq ($(BR2_TOOLCHAIN_EXTERNAL),y)
	@cp -rf $(PWD)/general/package/gcc $(TARGET)/buildroot-$(BR_VER)/package
	@$(MAKE) -f $(PWD)/general/toolchain.mk BR_CONF=$(BR_CONF) CONFIG=$(PWD)/$(CONFIG)
	@$(BR_MAKE) BR2_DEFCONFIG=$(BR_CONF) defconfig
endif
	@echo 'BR2_EXTRA_GCC_CONFIG_OPTIONS="--enable-libsanitizer"' >> $(BR_CONF)
	@$(BR_MAKE) BR2_DEFCONFIG=$(BR_CONF) defconfig
	@$(BR_MAKE) sdk -j$(shell nproc)
	@$(call BUNDLE_SDK)

repack-final: build
	@$(MAKE) --no-print-directory BOARD=$(BOARD) TARGET=$(TARGET) repack

repack:
ifeq ($(BR2_PACKAGE_OPENIPC_NFS_ROOT),y)
# The kernel the board's U-Boot boots, by the build's configuration rather
# than by what a reused output directory holds: the vendor U-Boot's Android
# boot image (rv1109_emmc_ultimate), the FIT (zImage + devicetree) of a board
# that builds no uImage (rv1109_ultimate, rv1126_ultimate), or the uImage.
ifeq ($(BR2_LINUX_KERNEL_IMAGE_NAME),"zboot.img")
	@$(call PREPARE_REPACK,zboot.img,16384,,,nfs-root)
else ifneq ($(and $(BR2_LINUX_KERNEL_ZIMAGE),$(BR2_LINUX_KERNEL_DTS_SUPPORT),$(wildcard $(PWD)/br-ext-chip-$(subst ",,$(BR2_OPENIPC_SOC_VENDOR))/board/$(subst ",,$(BR2_OPENIPC_SOC_FAMILY))/nand-fit.its)),)
	@$(call PREPARE_REPACK,fitImage,16384,,,nfs-root)
else
	@$(call PREPARE_REPACK,uImage,16384,,,nfs-root)
endif
else
ifneq ($(wildcard $(TARGET)/images/firmware.bin),)
# The NOR split layout (general/scripts/post-image-split.sh): firmware.bin is
# the uImage and the squashfs back to back in one "firmware" partition the
# kernel splits at boot, whatever bootloader loaded it, shipped as the -split
# package. Only its whole is bounded: the chip, less what comes before the
# firmware partition (BR2_OPENIPC_NOR_FIRMWARE_OFFSET) and the smallest overlay
# jffs2 will mount: five erase blocks, 320K of 64K ones (fs/jffs2/fs.c, "Too
# few erase blocks"). firmware.bin is padded to 64K, so rootfs_data is exactly
# what it leaves. The 256K this reserved was four blocks: ssc338q and ssc30kq
# ultimate shipped at it, and every boot formatted the overlay, failed to mount
# it and ran on RAM, losing every setting (#3286). The split package is the
# only NOR package such a board ships: cameras still on fixed slots move to it
# through sysupgrade and defib, which install it over either layout.
	@$(call CHECK_SIZE,firmware.bin,$(shell expr $(subst ",,$(BR2_OPENIPC_FLASH_SIZE)) \* 1024 - $$(( $(or $(BR2_OPENIPC_NOR_FIRMWARE_OFFSET),0x50000) / 1024 )) - 320))
	@$(call CHECK_SPLIT)
	@$(call REPACK_NOR_SPLIT)
else
ifeq ($(BR2_TARGET_ROOTFS_SQUASHFS),y)
# The fixed slots are retired. Only these two still get them, as their kernels
# have no splitter to find a rootfs with: gm8126 (mainline) and dm36x (built by
# no CI job). Anything else without a firmware.bin is a defconfig that forgot
# post-image-split.sh.
ifneq ($(filter "gm8126" "dm36x",$(BR2_OPENIPC_SOC_MODEL)),)
	@$(call PREPARE_REPACK,uImage,2048,rootfs.squashfs,5120,nor)
else
	@echo "-- no firmware.bin: a NOR board needs BR2_ROOTFS_POST_IMAGE_SCRIPT with general/scripts/post-image-split.sh"; exit 1
endif
endif
endif
# A NOR+NAND build (ultimate with BR2_TARGET_ROOTFS_UBI) packages its NAND
# image whichever NOR layout it ships.
ifeq ($(BR2_TARGET_ROOTFS_UBI),y)
# SigmaStar: rootfs.ubi is the whole UBI image (kernel, rootfs, rootfs_data
# and `other` volumes) a fresh install writes from RAM, held to the 24M the
# installer stages, as the FIT NAND images below are. The infinity6e ultimate
# images carry the NPU's models and take it past 16M.
ifneq ($(filter "sigmastar",$(BR2_OPENIPC_SOC_VENDOR)),)
	@$(call PREPARE_REPACK,,,rootfs.ubi,24576,nand)
else ifneq ($(wildcard $(PWD)/br-ext-chip-$(subst ",,$(BR2_OPENIPC_SOC_VENDOR))/board/$(subst ",,$(BR2_OPENIPC_SOC_FAMILY))/nand-fit.its),)
# FIT NAND (board/<family>/nand-fit.its): the kernel lives inside the UBIFS
# rootfs (/boot, see external.mk), so the package carries rootfs.ubifs -- what
# sysupgrade writes, and what OpenIPC U-Boot's fwupd (`run ur`) writes into
# the rootfs volume, creating the volumes on an empty flash -- and fitImage as
# the SoC witness sysupgrade reads beside a UBIFS rootfs. The whole UBI image
# (rootfs.ubi) is not shipped: openipc.org builds one from rootfs.ubifs for a
# programmer. No volume bounds the image: sysupgrade and U-Boot size the
# volumes to it. U-Boot loads it into RAM at its baseaddr (0x42000000 on the
# HiSilicon/Goke parts) and writes it from there, so it is held to the 24M that
# clears the relocated U-Boot at the top of a 64M part (hi3516ev200).
#
# gk7205v500 is held to 32M instead: its ultimate build carries the NPU's
# object detectors (xmnpu-models, 22 MB, NAND only). Its parts have 128M of
# DDR, so the image still clears U-Boot.
#
# rv1126 (RV1126, RV1109) is held to 40M: rockchip-rknpu's NPU runtime and
# driver (6 MB), rknpu-models' detector (2.7 MB) and its plate model of nine
# countries (lpr-world-v2). Its U-Boot loads at 0x01000000 of at least 256M of
# DDR (512M on the boards OpenIPC builds for), so 40M there ends at 56M, far
# below U-Boot at the top.
ifneq ($(filter "rv1126",$(BR2_OPENIPC_SOC_FAMILY)),)
	@$(call CHECK_SIZE,rootfs.ubifs,40960)
else ifneq ($(filter "gk7205v500",$(BR2_OPENIPC_SOC_FAMILY)),)
	@$(call CHECK_SIZE,rootfs.ubifs,32768)
else
	@$(call CHECK_SIZE,rootfs.ubifs,24576)
endif
	@$(call REPACK_NAND_FIT)
else ifneq ($(wildcard $(PWD)/br-ext-chip-$(subst ",,$(BR2_OPENIPC_SOC_VENDOR))/board/$(subst ",,$(BR2_OPENIPC_SOC_FAMILY))/ubinize-nand.cfg),)
# UBIFS NAND without FIT (board/<family>/ubinize-nand.cfg): the same, the
# kernel inside the rootfs as /boot/uImage. nt9856x is held to 32M: the
# NT98566 ultimate image's NPU models, its plate model of nine countries
# (lpr-world-v2) among them, take rootfs.ubifs past 24M. Its U-Boot stages an image at 0x01000000 and loads the kernel at
# 0x03100000, so 32M there ends at 0x03000000, below the kernel. Every other
# family stays at the 24M the installer stages.
ifneq ($(filter "nt9856x",$(BR2_OPENIPC_SOC_FAMILY)),)
	@$(call CHECK_SIZE,rootfs.ubifs,32768)
else
	@$(call CHECK_SIZE,rootfs.ubifs,24576)
endif
	@$(call REPACK_NAND_UBIFS)
else
	@$(call PREPARE_REPACK,uImage,4096,rootfs.ubi,16384,nand)
endif
endif
ifeq ($(BR2_TARGET_ROOTFS_INITRAMFS),y)
	@$(call PREPARE_REPACK,uImage,16384,,,initramfs)
endif
# An SD card board (ax630c_lite) has no flash image: genimage's sdcard.img
# (board/<family>/*-genimage.cfg) is the whole card, kernel and ext4 rootfs.
ifeq ($(BR2_TARGET_ROOTFS_EXT2),y)
ifneq ($(wildcard $(TARGET)/images/sdcard.img),)
	@$(call REPACK_SD)
endif
# An eMMC board (rk35xx) also gets the two files U-Boot's recovery writes to
# the eMMC: the kernel FIT and the ext4 rootfs (board's post-image.sh). Not
# the vendor-boot eMMC board below, whose output directory can still hold a
# NAND build's fitImage.<soc> (rv1109_ultimate, the same SoC model).
ifeq ($(findstring post-image-emmc,$(BR2_ROOTFS_POST_IMAGE_SCRIPT)),)
ifneq ($(wildcard $(TARGET)/images/fitImage.$(subst ",,$(BR2_OPENIPC_SOC_MODEL))),)
	@$(call CHECK_SIZE,fitImage.$(BR2_OPENIPC_SOC_MODEL),32768)
	@$(call REPACK_EMMC,fitImage rootfs.ext4)
endif
endif
# eMMC (rv1109 + vendor boot_android): zboot.img + rootfs.ext2 + flash.fls,
# produced by post-image-emmc.sh. The stock U-Boot and the partition table stay
# untouched. flash.fls is a vendor container, not a raw partition image; it is
# installed through the stock web UI (`Main`), not dd'ed into boot/system.
#
# Keyed on the post-image script, not BR2_TARGET_ROOTFS_EXT2 alone: ax630c
# (sdcard.img) and rk35xx (fitImage + rootfs.ext4) also enable an ext4 rootfs
# and have their own repack paths above. 16384 KiB is boot_a's GPT size (p4),
# the slot the vendor U-Boot reads zboot.img from; a larger image cannot be
# written there.
ifneq ($(findstring post-image-emmc,$(BR2_ROOTFS_POST_IMAGE_SCRIPT)),)
	@$(call CHECK_SIZE,zboot.img,16384)
	@$(call REPACK_EMMC,zboot.img rootfs.ext2 flash.fls,copy,manifest)
endif
endif
endif

size-report:
	@TARGET_DIR=$(TARGET)/target \
	BR2_OUTPUT_DIR=$(TARGET) \
	IMAGES_DIR=$(TARGET)/images \
	OPENIPC_SOC_MODEL=$(BR2_OPENIPC_SOC_MODEL) \
	OPENIPC_VARIANT=$(BR2_OPENIPC_VARIANT) \
	BR2_OPENIPC_FLASH_SIZE=$(BR2_OPENIPC_FLASH_SIZE) \
	BR2_OPENIPC_SOC_VENDOR=$(BR2_OPENIPC_SOC_VENDOR) \
	BR2_OPENIPC_SOC_FAMILY=$(BR2_OPENIPC_SOC_FAMILY) \
	BR2_TARGET_ROOTFS_SQUASHFS=$(BR2_TARGET_ROOTFS_SQUASHFS) \
	BR2_TARGET_ROOTFS_UBI=$(BR2_TARGET_ROOTFS_UBI) \
	python3 $(PWD)/general/scripts/size_report.py

kconfig-graph:
	@TARGET_DIR=$(TARGET)/target \
	BR2_OUTPUT_DIR=$(TARGET) \
	IMAGES_DIR=$(TARGET)/images \
	OPENIPC_SOC_MODEL=$(BR2_OPENIPC_SOC_MODEL) \
	OPENIPC_VARIANT=$(BR2_OPENIPC_VARIANT) \
	BR_VER=$(BR_VER) \
	PWD=$(PWD) \
	python3 $(PWD)/general/scripts/kconfig_graph.py

define BUNDLE_SDK
	OSDRV_DIR=$(PWD)/general/package/$(BR2_OPENIPC_SOC_VENDOR)-osdrv-$(BR2_OPENIPC_SOC_FAMILY)/files; \
	MPP_HEADERS=$(PWD)/general/package/hisilicon-osdrv-hi3516cv100/files/include; \
	SDK_TGZ=$$(find $(TARGET)/images -name '*_sdk-buildroot.tar.gz' | head -1); \
	UCLIBC_COMPAT_SRC=$(PWD)/general/package/uclibc-compat/src/uclibc-compat.c; \
	UCLIBC_COMPAT_STATIC=$(PWD)/general/package/uclibc-compat/src/uclibc-compat-static.c; \
	GLIBC_COMPAT_SRC=$(PWD)/general/package/glibc-compat/src/glibc-compat.c; \
	GLIBC_COMPAT_STATIC=$(PWD)/general/package/glibc-compat/src/glibc-compat-static.c; \
	SDK_CC=$$(ls $(TARGET)/host/bin/*-gcc 2>/dev/null | head -1); \
	if [ -d "$$OSDRV_DIR" ] && [ -n "$$SDK_TGZ" ]; then \
		SDK_TOP=$$(tar tzf $$SDK_TGZ | head -1 | cut -d/ -f1); \
		rm -rf /tmp/sdk-overlay && mkdir -p /tmp/sdk-overlay/$$SDK_TOP/sdk; \
		cp -a $$OSDRV_DIR/* /tmp/sdk-overlay/$$SDK_TOP/sdk/; \
		if [ "$(BR2_OPENIPC_SOC_VENDOR)" = "hisilicon" ] && [ ! -d "$$OSDRV_DIR/include" ] && [ -d "$$MPP_HEADERS" ]; then \
			mkdir -p /tmp/sdk-overlay/$$SDK_TOP/sdk/include; \
			cp -a $$MPP_HEADERS/. /tmp/sdk-overlay/$$SDK_TOP/sdk/include/; \
		fi; \
		if [ -n "$$SDK_CC" ]; then \
			SDK_AR=$$(echo $$SDK_CC | sed 's/-gcc$$/-ar/'); \
			if [ -f "$$UCLIBC_COMPAT_SRC" ]; then \
				$$SDK_CC -shared -Wall -O2 -fPIC \
					-o /tmp/sdk-overlay/$$SDK_TOP/sdk/lib/libuclibc-compat.so \
					$$UCLIBC_COMPAT_SRC; \
			fi; \
			if [ -f "$$UCLIBC_COMPAT_STATIC" ]; then \
				$$SDK_CC -Wall -O2 -fPIC -c \
					-o /tmp/sdk-overlay/$$SDK_TOP/sdk/lib/uclibc-compat-static.o \
					$$UCLIBC_COMPAT_STATIC; \
				$$SDK_AR rcs /tmp/sdk-overlay/$$SDK_TOP/sdk/lib/libuclibc-compat-static.a \
					/tmp/sdk-overlay/$$SDK_TOP/sdk/lib/uclibc-compat-static.o; \
				rm -f /tmp/sdk-overlay/$$SDK_TOP/sdk/lib/uclibc-compat-static.o; \
			fi; \
			if [ -f "$$GLIBC_COMPAT_SRC" ]; then \
				$$SDK_CC -shared -Wall -O2 -fPIC \
					-o /tmp/sdk-overlay/$$SDK_TOP/sdk/lib/libglibc-compat.so \
					$$GLIBC_COMPAT_SRC; \
			fi; \
			if [ -f "$$GLIBC_COMPAT_STATIC" ]; then \
				$$SDK_CC -Wall -O2 -fPIC -c \
					-o /tmp/sdk-overlay/$$SDK_TOP/sdk/lib/glibc-compat-static.o \
					$$GLIBC_COMPAT_STATIC; \
				$$SDK_AR rcs /tmp/sdk-overlay/$$SDK_TOP/sdk/lib/libglibc-compat-static.a \
					/tmp/sdk-overlay/$$SDK_TOP/sdk/lib/glibc-compat-static.o; \
				rm -f /tmp/sdk-overlay/$$SDK_TOP/sdk/lib/glibc-compat-static.o; \
			fi; \
		fi; \
		gunzip $$SDK_TGZ && \
		tar rf $${SDK_TGZ%.tar.gz}.tar -C /tmp/sdk-overlay $$SDK_TOP && \
		gzip $${SDK_TGZ%.tar.gz}.tar; \
		rm -rf /tmp/sdk-overlay; \
	fi
endef

# An aarch64 host can run only an aarch64-hosted toolchain, and the release has
# one for a few platforms. For the rest Buildroot would download the x86_64
# compiler, unpack it, and fail on the first compile, after it has spent many
# minutes building host tools. This stops the build before that, while it is
# still cheap to say what to do. The release is asked directly, so publishing an
# archive is all it takes for a platform to pass. An archive already in the
# download directory passes too, which is how a locally built one gets used.
# A network failure is left to Buildroot's own download to report.
# Configuration and cleanup targets (br-menuconfig, br-linux-savedefconfig,
# br-linux-dirclean and the like) need no compiler, so they skip the check.
ifeq ($(TOOLCHAIN_HOST_ARCH)$(BR2_TOOLCHAIN_EXTERNAL_DOWNLOAD),aarch64y)
define CHECK_TOOLCHAIN_HOST
	eval "$$($(BR_MAKE) -s --no-print-directory printvars QUOTED_VARS=YES \
		VARS='TOOLCHAIN_EXTERNAL_CUSTOM_SITE TOOLCHAIN_EXTERNAL_CUSTOM_SOURCE TOOLCHAIN_EXTERNAL_CUSTOM_DL_DIR')"; \
	src=$$TOOLCHAIN_EXTERNAL_CUSTOM_SOURCE; dl=$$TOOLCHAIN_EXTERNAL_CUSTOM_DL_DIR; \
	test -n "$$src" -a -n "$$dl" || { echo "toolchain check: Buildroot did not report the toolchain archive" >&2; exit 1; }; \
	test -e "$$dl/$$src" && exit 0; \
	wget -q --spider "$$TOOLCHAIN_EXTERNAL_CUSTOM_SITE/$$src"; rc=$$?; \
	test $$rc -ne 8 && exit 0; \
	{ echo; \
	echo "No aarch64-hosted toolchain is published for $(BOARD) ($(BR2_OPENIPC_SOC_VENDOR)-$(BR2_OPENIPC_SOC_FAMILY)):"; \
	echo "$$TOOLCHAIN_EXTERNAL_CUSTOM_SITE/$$src does not exist."; \
	echo; \
	echo "Build it on this machine, which takes about an hour, in an output directory of its own:"; \
	echo; \
	echo "  make BOARD=$(BOARD) TARGET=$(PWD)/output-toolchain toolchain"; \
	echo "  mkdir -p $$dl"; \
	echo "  cp $(PWD)/output-toolchain/images/*_sdk-buildroot.tar.gz $$dl/$$src"; \
	echo; \
	echo "Then run this make again; it uses the archive from that directory."; \
	echo "TOOLCHAIN_HOST_ARCH=x86_64 selects the x86_64 toolchain, which runs only under emulation."; \
	echo; } >&2; \
	exit 1
endef
endif

define PREPARE_REPACK
	$(if $(1),$(call CHECK_SIZE,$(1),$(2)))
	$(if $(3),$(call CHECK_SIZE,$(3),$(4)))
	$(call REPACK_FIRMWARE,$(1),$(3),$(5))
endef

# firmware.bin is laid out as the bootloader and the kernel look for it: a uImage
# (its data size is big-endian at byte 12, after a 64-byte header), then the
# squashfs at the next 64K. Prints what each part takes; neither has a cap of
# its own, only firmware.bin as a whole does.
define CHECK_SPLIT
	fw=$(TARGET)/images/firmware.bin; \
	if test "$$(od -An -tx1 -N4 $$fw | tr -d ' \n')" != 27051956; then \
		echo "-- firmware.bin does not start with a uImage"; exit 1; fi; \
	kernel=$$((64 + 0x$$(od -An -tx1 -j12 -N4 $$fw | tr -d ' \n'))); \
	rootfs=$$(((kernel + 65535) / 65536 * 65536)); \
	if test "$$(od -An -tx1 -j$$rootfs -N4 $$fw 2>/dev/null | tr -d ' \n')" != 68737173; then \
		echo "-- firmware.bin has no squashfs at $$((rootfs / 1024))KB, right after the uImage"; exit 1; fi; \
	used=$$(od -An -tu8 -j$$((rootfs + 40)) -N8 $$fw | tr -d ' '); \
	echo "- firmware.bin holds: kernel $$((kernel / 1024))KB, rootfs $$((used / 1024))KB"
endef

# The headroom line exists because "fits" and "only just fits" read the same in
# a green build. hi3519v101_lite sat at exactly 5120KB of a 5120KB cap for weeks
# -- reported, passing, and one 34-line edit from the overflow it hit on
# 2026-08-18. 32KB is the threshold because what tips these boards is a change
# to the shared overlay, which is single-digit KB at a time; a board under that
# is a couple of ordinary commits from red, and a board over it is not.
define CHECK_SIZE
	$(eval FILE_SIZE = $(shell expr $(shell stat -c %s $(TARGET)/images/$(1) || echo 0) / 1024))
	if test $(FILE_SIZE) -eq 0; then exit 1; fi
	echo - $(1): [$(FILE_SIZE)KB/$(2)KB]
	if test $(FILE_SIZE) -gt $(2); then \
		echo -- size exceeded by: $(shell expr $(FILE_SIZE) - $(2))KB; exit 1; fi
	if test $(shell expr $(2) - $(FILE_SIZE)) -lt 32; then \
		echo -- headroom warning: $(1) has $(shell expr $(2) - $(FILE_SIZE))KB left of $(2)KB; fi
endef

define REPACK_FIRMWARE
	cd $(TARGET)/images && if test -e rootfs.tar; then mv -f rootfs.tar rootfs.$(BR2_OPENIPC_SOC_MODEL).tar; fi
	$(if $(1),cd $(TARGET)/images && if test -e $(1); then mv -f $(1) $(1).$(BR2_OPENIPC_SOC_MODEL); fi)
	$(if $(2),cd $(TARGET)/images && if test -e $(2); then mv -f $(2) $(2).$(BR2_OPENIPC_SOC_MODEL); fi)
	$(if $(1),cd $(TARGET)/images && md5sum $(1).$(BR2_OPENIPC_SOC_MODEL) > $(1).$(BR2_OPENIPC_SOC_MODEL).md5sum)
	$(if $(2),cd $(TARGET)/images && md5sum $(2).$(BR2_OPENIPC_SOC_MODEL) > $(2).$(BR2_OPENIPC_SOC_MODEL).md5sum)
	$(if $(1),$(eval KERNEL = $(1).$(BR2_OPENIPC_SOC_MODEL)),$(eval KERNEL =))
	$(if $(2),$(eval ROOTFS = $(2).$(BR2_OPENIPC_SOC_MODEL)),$(eval ROOTFS =))
	$(if $(1),$(eval KERNEL_MD5 = $(1).$(BR2_OPENIPC_SOC_MODEL).md5sum),$(eval KERNEL_MD5 =))
	$(if $(2),$(eval ROOTFS_MD5 = $(2).$(BR2_OPENIPC_SOC_MODEL).md5sum),$(eval ROOTFS_MD5 =))
	$(eval ARCHIVE = openipc.$(BR2_OPENIPC_SOC_MODEL)-$(3)-$(BR2_OPENIPC_VARIANT).tgz)
	# Checksums first, so an unpack that runs out of room in /tmp on a 32 MB
	# camera loses the IMAGE and keeps the .md5sum that convicts it. The other
	# order loses the checksum and leaves a short image that sysupgrade's
	# `md5sum -c *.md5sum` then cannot see at all.
	cd $(TARGET)/images && tar -czf $(ARCHIVE) $(KERNEL_MD5) $(ROOTFS_MD5) $(KERNEL) $(ROOTFS)
	rm -f $(TARGET)/images/*.md5sum
endef

# The split NOR package: firmware.bin alone, under its own name so a sysupgrade
# that predates the layout never sees it. Copies, as REPACK_NAND_FIT does.
define REPACK_NOR_SPLIT
	cd $(TARGET)/images && cp -f firmware.bin firmware.bin.$(BR2_OPENIPC_SOC_MODEL) && \
		md5sum firmware.bin.$(BR2_OPENIPC_SOC_MODEL) > firmware.bin.$(BR2_OPENIPC_SOC_MODEL).md5sum
	# Checksums first, as in REPACK_FIRMWARE.
	cd $(TARGET)/images && tar -czf openipc.$(BR2_OPENIPC_SOC_MODEL)-nor-$(BR2_OPENIPC_VARIANT)-split.tgz \
		firmware.bin.$(BR2_OPENIPC_SOC_MODEL).md5sum firmware.bin.$(BR2_OPENIPC_SOC_MODEL)
	rm -f $(TARGET)/images/*.md5sum
endef

# The SD card package: the card image, written whole with dd or a card
# flasher. Copies, as REPACK_NAND_FIT does.
define REPACK_SD
	cd $(TARGET)/images && cp -f sdcard.img sdcard.img.$(BR2_OPENIPC_SOC_MODEL) && \
		md5sum sdcard.img.$(BR2_OPENIPC_SOC_MODEL) > sdcard.img.$(BR2_OPENIPC_SOC_MODEL).md5sum
	# Checksums first, as in REPACK_FIRMWARE.
	cd $(TARGET)/images && tar -czf openipc.$(BR2_OPENIPC_SOC_MODEL)-sd-$(BR2_OPENIPC_VARIANT).tgz \
		sdcard.img.$(BR2_OPENIPC_SOC_MODEL).md5sum sdcard.img.$(BR2_OPENIPC_SOC_MODEL)
	rm -f $(TARGET)/images/*.md5sum
endef

# The eMMC package: the images U-Boot's recovery (rk35xx: fitImage.<soc> and
# rootfs.ext4.<soc>) or the web-UI FLS flow (rv1109: zboot.img, rootfs.ext2,
# flash.fls) writes to the eMMC. $1 is the image list; $2 non-empty copies
# each to <name>.<soc> first (the rv1109 build leaves them unsuffixed; the
# rk35xx post-image already names them with the suffix).
define REPACK_EMMC
	$(if $(2),cd $(TARGET)/images && for f in $(1); do cp -f $$f $$f.$(BR2_OPENIPC_SOC_MODEL) || exit 1; done,)
	cd $(TARGET)/images && for f in $(1); do \
		md5sum $$f.$(BR2_OPENIPC_SOC_MODEL) > $$f.$(BR2_OPENIPC_SOC_MODEL).md5sum || exit 1; done
	# Checksums first, as in REPACK_FIRMWARE. emmc.manifest is declared for
	# generic eMMC sysupgrade only when this build's post-image script produces
	# it ($(3) non-empty), so a manifest left by another build in a reused
	# output directory is not validated against different images. It gets its
	# own checksum so a corrupted manifest is ignored.
	cd $(TARGET)/images && manifest=$$([ -n "$(3)" ] && [ -f emmc.manifest ] && echo emmc.manifest); \
		if [ -n "$$manifest" ]; then \
			for key in BOOT_IMAGE ROOTFS_IMAGE; do \
				f=$$(sed -n "s/^$$key=//p" emmc.manifest | head -1); \
				[ -n "$$f" ] || { echo "emmc.manifest missing $$key" >&2; exit 1; }; \
				base=$${f%.$(BR2_OPENIPC_SOC_MODEL)}; \
				case " $(1) " in *" $$base "*) ;; \
					*) echo "emmc.manifest references unbuilt $$f" >&2; exit 1 ;; esac; \
			done; \
			md5sum emmc.manifest > emmc.manifest.md5sum || exit 1; \
		fi; \
		tar -czf openipc.$(BR2_OPENIPC_SOC_MODEL)-emmc-$(BR2_OPENIPC_VARIANT).tgz \
		$(foreach f,$(1),$(f).$(BR2_OPENIPC_SOC_MODEL).md5sum) \
		$(foreach f,$(1),$(f).$(BR2_OPENIPC_SOC_MODEL)) $$manifest \
		$$( [ -n "$$manifest" ] && echo emmc.manifest.md5sum)
	rm -f $(TARGET)/images/*.md5sum
endef

# The FIT NAND package: fitImage and rootfs.ubifs. Copies
# rather than renames -- rootfs.ubifs stays where buildroot left it, and the
# NOR package built from the same tree does not share any of these names.
NAND_FIT_IMAGES = fitImage rootfs.ubifs
define REPACK_NAND_FIT
	cd $(TARGET)/images && for f in $(NAND_FIT_IMAGES); do \
		cp -f $$f $$f.$(BR2_OPENIPC_SOC_MODEL) && \
		md5sum $$f.$(BR2_OPENIPC_SOC_MODEL) > $$f.$(BR2_OPENIPC_SOC_MODEL).md5sum || exit 1; done
	# Checksums first, as in REPACK_FIRMWARE.
	cd $(TARGET)/images && tar -czf openipc.$(BR2_OPENIPC_SOC_MODEL)-nand-$(BR2_OPENIPC_VARIANT).tgz \
		$(foreach f,$(NAND_FIT_IMAGES),$(f).$(BR2_OPENIPC_SOC_MODEL).md5sum) \
		$(foreach f,$(NAND_FIT_IMAGES),$(f).$(BR2_OPENIPC_SOC_MODEL))
	rm -f $(TARGET)/images/*.md5sum
endef

# UBIFS NAND package without FIT (kernel carried inside UBIFS as /boot/uImage,
# e.g. Novatek openipc-novatek U-Boot whose fwupd writes rootfs.ubifs.<soc>).
# When a NOR+NAND ultimate build also ran REPACK_FIRMWARE, uImage has already
# been renamed to uImage.<soc>, so copy only when the unsuffixed file exists.
NAND_UBIFS_IMAGES = uImage rootfs.ubifs
define REPACK_NAND_UBIFS
	cd $(TARGET)/images && for f in $(NAND_UBIFS_IMAGES); do \
		if [ -f $$f ]; then cp -f $$f $$f.$(BR2_OPENIPC_SOC_MODEL); fi && \
		test -f $$f.$(BR2_OPENIPC_SOC_MODEL) && \
		md5sum $$f.$(BR2_OPENIPC_SOC_MODEL) > $$f.$(BR2_OPENIPC_SOC_MODEL).md5sum || exit 1; done
	# Checksums first, as in REPACK_FIRMWARE.
	cd $(TARGET)/images && tar -czf openipc.$(BR2_OPENIPC_SOC_MODEL)-nand-$(BR2_OPENIPC_VARIANT).tgz \
		$(foreach f,$(NAND_UBIFS_IMAGES),$(f).$(BR2_OPENIPC_SOC_MODEL).md5sum) \
		$(foreach f,$(NAND_UBIFS_IMAGES),$(f).$(BR2_OPENIPC_SOC_MODEL))
	rm -f $(TARGET)/images/*.md5sum
endef

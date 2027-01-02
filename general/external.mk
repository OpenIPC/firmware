export OPENIPC_SOC_VENDOR := $(call qstrip,$(BR2_OPENIPC_SOC_VENDOR))
export OPENIPC_SOC_MODEL := $(call qstrip,$(BR2_OPENIPC_SOC_MODEL))
export OPENIPC_SOC_ALIASES := $(call qstrip,$(BR2_OPENIPC_SOC_ALIASES))
export OPENIPC_SOC_FAMILY := $(call qstrip,$(BR2_OPENIPC_SOC_FAMILY))
export OPENIPC_SNS_MODEL := $(call qstrip,$(BR2_OPENIPC_SNS_MODEL))
export OPENIPC_VARIANT := $(call qstrip,$(BR2_OPENIPC_VARIANT))
export OPENIPC_MAJESTIC := $(call qstrip,$(BR2_OPENIPC_MAJESTIC))
export WGET := wget --show-progress --passive-ftp -nd -t5 -T10

EXTERNAL_VENDOR := $(BR2_EXTERNAL)/../br-ext-chip-$(OPENIPC_SOC_VENDOR)
OPENIPC_KERNEL := $(OPENIPC_SOC_VENDOR)-$(OPENIPC_SOC_FAMILY)
include $(BR2_EXTERNAL_GENERAL_PATH)/toolchain-host.mk
OPENIPC_TOOLCHAIN := toolchain/toolchain.$(OPENIPC_KERNEL)$(OPENIPC_TOOLCHAIN_SUFFIX)

# linux.mk's target-finalize depmod, the one pass that indexes every module the
# packages installed, runs only if lib/modules/$(LINUX_VERSION_PROBED) exists.
# That probe runs `make kernelrelease` outside the package environment, without
# the GIT_DIR=. every build step gets, and a kernel whose setlocalversion has no
# `git rev-parse --show-cdup` guard (the XM 3.10.103 trees) finds this checkout
# above it and appends "+": 3.10.103++, against modules built as 3.10.103+. The
# test fails silently, and modules.dep is whichever per-package copy rsync laid
# down last -- on the xm530v200 nightly it has no xiongmai/ or extra/ module at
# all, so every V200 Wi-Fi arm's modprobe failed (#2853). An empty .scmversion
# is what setlocalversion reads instead of asking git, so the probe agrees with
# the build; kernels that have the guard, or (6.3 on) ignore the file, are
# unchanged.
define OPENIPC_LINUX_NO_SCMVERSION
	touch $(LINUX_DIR)/.scmversion
endef
LINUX_POST_EXTRACT_HOOKS += OPENIPC_LINUX_NO_SCMVERSION

# Buildroot leaves upstream's wpa_supplicant defconfig defaults for TDLS and
# 802.11r in place and offers no Kconfig switch for either, so every board that
# enables wpa_supplicant carries both. Neither can fire on a camera: TDLS sets
# up direct station-to-station data links, and a camera only ever talks to its
# AP; 802.11r is fast BSS transition, and a fixed-mount camera does not roam
# between APs. Measured on gk7205v300_lite -- 28,860 and 21,940 bytes of the
# unstripped binary, 44,976 off the stripped one.
#
# Appending to the package's own list rather than patching its defconfig works
# because Buildroot includes this file (Makefile:545) after package/*/*.mk
# (Makefile:531), and expands WPA_SUPPLICANT_CONFIGURE_CMDS when the rule runs
# rather than at parse time. That leaves nothing to rebase when the package is
# bumped. If a future Buildroot ever reorders those includes this stops taking
# effect silently, and the symptom is the wpa_supplicant binary going back up
# by ~45KB in the size report rather than anything failing.
WPA_SUPPLICANT_CONFIG_DISABLE += CONFIG_TDLS CONFIG_IEEE80211R

# NAND boards with a FIT (board/<family>/nand-fit.its) carry their kernel inside
# the UBIFS rootfs rather than in a volume of its own: no flash is set aside
# for a kernel, and the rootfs volume is as big as its image. Exactly one
# kernel goes in, never two: /boot/fitImage (zImage + DTB, hashed) when the
# board builds a FIT, which these do, otherwise /boot/uImage (the NOR kernel,
# DTB appended). u-boot-xmedia boots either, trying the FIT first, so a board
# without a FIT -- or a U-Boot with UBIFS but no FIT, given a uImage build --
# needs nothing else.
#
# Copied into the UBIFS image's own copy of the target tree only, so the
# squashfs the NOR package ships stays as it was. The kernel exists by then:
# the uImage from the kernel build, the FIT from rootfs_script.sh, which runs
# before any filesystem is generated. Same include-order dependency as above:
# the hook list is expanded when the rule runs.
ifneq ($(wildcard $(EXTERNAL_VENDOR)/board/$(OPENIPC_SOC_FAMILY)/nand-fit.its $(EXTERNAL_VENDOR)/board/$(OPENIPC_SOC_FAMILY)/ubinize-nand.cfg),)
define OPENIPC_UBIFS_BOOT
	mkdir -p $(TARGET_DIR)/boot
	if [ -f $(BINARIES_DIR)/fitImage ]; then \
		cp $(BINARIES_DIR)/fitImage $(TARGET_DIR)/boot/; \
	else \
		cp $(BINARIES_DIR)/uImage $(TARGET_DIR)/boot/; \
	fi
endef
ROOTFS_UBIFS_PRE_GEN_HOOKS += OPENIPC_UBIFS_BOOT

# rootfs.ubi gives the rootfs volume 4 MiB above its image, as sysupgrade does
# (ROOTFS_HEADROOM in rewrite_ubifs). rootfs_data takes every other block, and
# U-Boot (`run ur`, recovery) recreates the rootfs volume from the old one's
# blocks: it cannot resize rootfs_data, so an image that outgrew the old volume
# cost the camera its settings. The board's ubinize-nand.cfg sets no vol_size
# for the rootfs; it is added here, once the UBIFS image exists to be measured,
# to a copy that ubi.mk then uses in place of the board's file. ubinize writes
# only the image's LEBs, so rootfs.ubi does not grow.
OPENIPC_UBINIZE_CFG = $(BUILD_DIR)/openipc-ubinize-nand.cfg
define OPENIPC_UBI_ROOTFS_HEADROOM
	sed "/^image=BR2_ROOTFS_UBIFS_PATH/a vol_size=$$(( $$(stat -c %s $(BINARIES_DIR)/rootfs.ubifs) + 4194304 ))" \
		$(call qstrip,$(BR2_TARGET_ROOTFS_UBI_CUSTOM_CONFIG_FILE)) > $(OPENIPC_UBINIZE_CFG)
endef
ROOTFS_UBI_PRE_GEN_HOOKS += OPENIPC_UBI_ROOTFS_HEADROOM
UBI_UBINIZE_CONFIG_FILE_PATH = $(OPENIPC_UBINIZE_CFG)
endif

# Buildroot appends a device tree to a uImage only if its name has no directory,
# and calls the result uImage.<name>. Mainline kernels keep them in a directory
# per vendor, and here everything takes uImage. The name and the addresses are
# those of the uImage the kernel build made.
ifeq ($(BR2_LINUX_KERNEL_APPENDED_UIMAGE),y)
define LINUX_APPEND_DTB
	cd $(LINUX_ARCH_PATH)/boot && \
	dtb=$(firstword $(LINUX_DTS_NAME)) && out=uImage.$${dtb##*/} && \
	cat zImage dts/$$dtb.dtb > zImage.$${dtb##*/} && \
	args=$$($(MKIMAGE) -l uImage | sed -n -e 's/Image Name:[ ]*\(.*\)/-n \1/p' \
		-e 's/Load Address:/-a/p' -e 's/Entry Point:/-e/p') && \
	$(MKIMAGE) -A $(MKIMAGE_ARCH) -O linux -T kernel -C none $$args \
		-d zImage.$${dtb##*/} $$out
endef
define OPENIPC_LINUX_UIMAGE_NAME
	mv -f $(BINARIES_DIR)/uImage.$(notdir $(firstword $(LINUX_DTS_NAME))) $(BINARIES_DIR)/uImage
endef
LINUX_POST_INSTALL_IMAGES_HOOKS += OPENIPC_LINUX_UIMAGE_NAME
endif

# linux.mk passes INSTALL_MOD_STRIP=1, which the kernel turns into
# `strip --strip-debug`: every module still ships its full .symtab/.strtab.
# Any other value is handed to strip as its options, and --strip-unneeded keeps
# exactly the symbols relocation and __ksymtab need. The last assignment on the
# make command line wins, and pkg-kernel-module.mk installs with the same
# LINUX_MAKE_FLAGS, so out-of-tree modules (wireguard, the Wi-Fi drivers) are
# covered too. Same include-order dependency as the line above. The cost is
# that an oops inside a module prints offsets instead of its static function
# names. On hi3516ev300 this took the 26 in-tree and wireguard modules from
# 1827288 to 1624584 B, and all 26 loaded and worked on the camera.
LINUX_MAKE_FLAGS += INSTALL_MOD_STRIP=--strip-unneeded
LINUX_MAKE_FLAGS += DTOVERLAY_DTC=$(HOST_DIR)/bin/dtc

include $(sort $(wildcard $(BR2_EXTERNAL)/package/*/*.mk))
include $(sort $(wildcard $(BR2_EXTERNAL)/package/legacy/*/*.mk))

OPENIPC_KSYMS := $(realpath $(EXTERNAL_VENDOR)/board/$(OPENIPC_SOC_FAMILY)/ksyms.txt)
ifneq ($(OPENIPC_KSYMS),)
PACKAGES_LINUX_CONFIG_FIXUPS += \
	$(call KCONFIG_ENABLE_OPT,CONFIG_TRIM_UNUSED_KSYMS)$(sep) \
	$(call KCONFIG_SET_OPT,CONFIG_UNUSED_KSYMS_WHITELIST,"$(OPENIPC_KSYMS)")$(sep)
endif

################################################################################
#
# ingenic-mainline
#
################################################################################

INGENIC_MAINLINE_VERSION =
INGENIC_MAINLINE_SITE =
INGENIC_MAINLINE_LICENSE = MIT

define INGENIC_MAINLINE_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 755 $(INGENIC_MAINLINE_PKGDIR)/files/S34coldplug \
		$(TARGET_DIR)/etc/init.d/S34coldplug
	$(INSTALL) -D -m 644 $(INGENIC_MAINLINE_PKGDIR)/files/ingenic-mainline.conf \
		$(TARGET_DIR)/etc/modprobe.d/ingenic-mainline.conf
endef

# The camera modules of openingenic take parameters from load_ingenic, so
# coldplug leaves them to it.
define INGENIC_MAINLINE_BLACKLIST
	mkdir -p $(TARGET_DIR)/etc/modprobe.d
	find $(TARGET_DIR)/lib/modules/*/ingenic -name '*.ko' | sort | \
		sed 's|.*/\(.*\)\.ko$$|blacklist \1|' \
		> $(TARGET_DIR)/etc/modprobe.d/openingenic.conf
endef

# Exports nothing uses go, with the code behind them: 0.2 MB of flash and 0.6 MB
# of RAM. The list has what the modules from outside the kernel tree use, of
# every chip and every Wi-Fi driver. A module that needs another symbol does not
# load until the list has it. Buildroot turns the option off for every package
# with a kernel module, so this comes after the packages' own changes.
define INGENIC_MAINLINE_TRIM_KSYMS
	$(call KCONFIG_ENABLE_OPT,CONFIG_TRIM_UNUSED_KSYMS)
	$(call KCONFIG_SET_OPT,CONFIG_UNUSED_KSYMS_WHITELIST,"$(EXTERNAL_VENDOR)/board/k73/ksyms.list")
endef

# A module the kernel would refuse fails the build and not on a camera.
define INGENIC_MAINLINE_CHECK_MODULES
	$(INGENIC_MAINLINE_PKGDIR)/check-modules.sh "$(TARGET_CROSS)" \
		$(LINUX_DIR)/Module.symvers $(TARGET_DIR)/lib/modules
endef

# No U-Boot of these cameras hands the kernel a device tree, so it goes right
# after the kernel, where CONFIG_MIPS_RAW_APPENDED_DTB looks for it, and both
# are compressed together. The name and the addresses are those of the uImage
# the kernel build made.
define INGENIC_MAINLINE_UIMAGE
	cd $(LINUX_ARCH_PATH)/boot && \
	cat vmlinux.bin dts/$(firstword $(LINUX_DTS_NAME)).dtb > vmlinux.bin.dtb && \
	$(HOST_DIR)/bin/lzma -9 -c vmlinux.bin.dtb > vmlinux.bin.dtb.lzma && \
	args=$$($(MKIMAGE) -l uImage | sed -n -e 's/Image Name:[ ]*\(.*\)/-n \1/p' \
		-e 's/Load Address:/-a/p' -e 's/Entry Point:/-e/p') && \
	$(MKIMAGE) -A mips -O linux -T kernel -C lzma $$args \
		-d vmlinux.bin.dtb.lzma $(BINARIES_DIR)/uImage
endef

ifeq ($(BR2_PACKAGE_INGENIC_MAINLINE),y)
INGENIC_MAINLINE_DEPENDENCIES = linux
LINUX_DEPENDENCIES += host-lzma host-uboot-tools
LINUX_KCONFIG_FIXUP_CMDS += $(sep)$(INGENIC_MAINLINE_TRIM_KSYMS)
LINUX_POST_INSTALL_IMAGES_HOOKS += INGENIC_MAINLINE_UIMAGE
INGENIC_MAINLINE_TARGET_FINALIZE_HOOKS += INGENIC_MAINLINE_BLACKLIST INGENIC_MAINLINE_CHECK_MODULES
endif

$(eval $(generic-package))

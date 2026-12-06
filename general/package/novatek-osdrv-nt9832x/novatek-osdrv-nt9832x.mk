################################################################################
#
# novatek-osdrv-nt9832x
#
################################################################################

# The NT9832x SDK v1.02.024's HDAL and VOS kernel modules for NA51068
# (NT98321, NT98323). The SDK ships them only as objects, compiled against
# its na51068_evb_defconfig_nor_release kernel; these .ko are those objects
# linked against the OpenIPC/linux novatek-nt9832x kernel built with
# br-ext-chip-novatek/board/nt9832x/nt9832[13].generic.config, whose structure layouts match the
# SDK's (the relinking: OpenIPC/opennovatek libraries/hdal/na51068). A
# kernel config change that moves a field of task_struct, inode, page ...
# breaks them silently: check with that tree's abi-check before changing
# the config. The vendor's user-space libraries (libhdal, libvos) are built
# for uClibc and are not shipped.
NOVATEK_OSDRV_NT9832X_VERSION =
NOVATEK_OSDRV_NT9832X_SITE =
NOVATEK_OSDRV_NT9832X_LICENSE = PROPRIETARY

NOVATEK_OSDRV_NT9832X_KMOD_DST = $(TARGET_DIR)/lib/modules/4.9.118/novatek/hdal

define NOVATEK_OSDRV_NT9832X_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(NOVATEK_OSDRV_NT9832X_KMOD_DST)
	$(INSTALL) -m 644 -t $(NOVATEK_OSDRV_NT9832X_KMOD_DST) $(NOVATEK_OSDRV_NT9832X_PKGDIR)/files/kmod/hdal/*.ko

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(NOVATEK_OSDRV_NT9832X_PKGDIR)/files/script/load_novatek
endef

$(eval $(generic-package))

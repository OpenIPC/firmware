################################################################################
#
# hisilicon-osdrv-hi3531a
#
################################################################################

HISILICON_OSDRV_HI3531A_VERSION =
HISILICON_OSDRV_HI3531A_SITE =
HISILICON_OSDRV_HI3531A_LICENSE = MIT
HISILICON_OSDRV_HI3531A_LICENSE_FILES = LICENSE

# The kernel modules are built by hisilicon-opensdk from the Hi3521A SDK's
# sources that fit this die (HI3521A_DIE=hi3531a). The closed MPP modules
# and userspace libraries are not here: there is no Hi3531A SDK to take them
# from.
define HISILICON_OSDRV_HI3531A_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(HISILICON_OSDRV_HI3531A_PKGDIR)/files/script/*
endef

$(eval $(generic-package))

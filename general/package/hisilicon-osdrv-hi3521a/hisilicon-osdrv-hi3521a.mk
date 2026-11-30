################################################################################
#
# hisilicon-osdrv-hi3521a
#
################################################################################

HISILICON_OSDRV_HI3521A_VERSION =
HISILICON_OSDRV_HI3521A_SITE =
HISILICON_OSDRV_HI3521A_LICENSE = MIT
HISILICON_OSDRV_HI3521A_LICENSE_FILES = LICENSE

# The kernel modules are built by hisilicon-opensdk: mmz, hi_media and the
# drivers from the SDK's source, the closed MPP modules relinked from its .ko
# files (Hi3521A_SDK_V1.0.5.0). The SDK's userspace libraries (libmpi and the
# rest) are built against uClibc only and cannot load on this glibc image, so
# none ship here.
define HISILICON_OSDRV_HI3521A_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(HISILICON_OSDRV_HI3521A_PKGDIR)/files/script/*
endef

$(eval $(generic-package))

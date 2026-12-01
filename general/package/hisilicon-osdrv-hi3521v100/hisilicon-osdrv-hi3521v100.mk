################################################################################
#
# hisilicon-osdrv-hi3521v100
#
################################################################################

HISILICON_OSDRV_HI3521V100_VERSION =
HISILICON_OSDRV_HI3521V100_SITE =
HISILICON_OSDRV_HI3521V100_LICENSE = MIT
HISILICON_OSDRV_HI3521V100_LICENSE_FILES = LICENSE
HISILICON_OSDRV_HI3521V100_DEPENDENCIES = uclibc-compat

# The MPP modules have no source in the SDK and ship as it built them; their
# vermagic is the OpenIPC kernel's (3.0.8). mmz.ko and hiuser.ko, the
# modules the SDK does have source for, are built by hisilicon-opensdk.
define HISILICON_OSDRV_HI3521V100_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/3.0.8/hisilicon
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.0.8/hisilicon \
		$(HISILICON_OSDRV_HI3521V100_PKGDIR)/files/kmod/*.ko

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	cp -a $(HISILICON_OSDRV_HI3521V100_PKGDIR)/files/lib/* $(TARGET_DIR)/usr/lib/

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(HISILICON_OSDRV_HI3521V100_PKGDIR)/files/script/*
endef

$(eval $(generic-package))

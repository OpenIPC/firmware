################################################################################
#
# grainmedia-osdrv-gm8138
#
################################################################################

GRAINMEDIA_OSDRV_GM8138_VERSION =
GRAINMEDIA_OSDRV_GM8138_SITE =
GRAINMEDIA_OSDRV_GM8138_LICENSE = MIT
GRAINMEDIA_OSDRV_GM8138_LICENSE_FILES = LICENSE


define GRAINMEDIA_OSDRV_GM8138_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GRAINMEDIA_OSDRV_GM8138_PKGDIR)/files/sensor/config/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/3.3.0/grainmedia
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.3.0/grainmedia $(GRAINMEDIA_OSDRV_GM8138_PKGDIR)/files/kmod/*.ko

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(GRAINMEDIA_OSDRV_GM8138_PKGDIR)/files/script/load*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(GRAINMEDIA_OSDRV_GM8138_PKGDIR)/files/lib/libgm.so
endef

$(eval $(generic-package))

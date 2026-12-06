################################################################################
#
# rockchip-osdrv-rv1126
#
################################################################################

ROCKCHIP_OSDRV_RV1126_VERSION =
ROCKCHIP_OSDRV_RV1126_SITE =
ROCKCHIP_OSDRV_RV1126_LICENSE = MIT
ROCKCHIP_OSDRV_RV1126_LICENSE_FILES = LICENSE

# librockit.so is Rockchip's published RV1126 rockit (2021-12-09); librkaiq.so
# (v1.0x67.3), librockchip_mpp, librga, libdrm, libasound and libv4l come from
# an MBK-IP4510A's stock firmware, the versions its 4.19 kernel runs with.
# rockit dlopen()s librga.so and libv4l2.so by those unversioned names, so
# both links are installed: without librga.so the encoder crashes at start,
# without libv4l2.so the capture fails.
define ROCKCHIP_OSDRV_RV1126_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(ROCKCHIP_OSDRV_RV1126_PKGDIR)/files/sensors/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(ROCKCHIP_OSDRV_RV1126_PKGDIR)/files/lib/*
	ln -sf librga.so.2 $(TARGET_DIR)/usr/lib/librga.so
	ln -sf libv4l2.so.0 $(TARGET_DIR)/usr/lib/libv4l2.so
endef

$(eval $(generic-package))

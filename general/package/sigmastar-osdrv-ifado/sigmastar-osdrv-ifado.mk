################################################################################
#
# sigmastar-osdrv-ifado
#
################################################################################

SIGMASTAR_OSDRV_IFADO_VERSION =
SIGMASTAR_OSDRV_IFADO_SITE =
SIGMASTAR_OSDRV_IFADO_LICENSE = MIT, PROPRIETARY (sensor tuning)

define SIGMASTAR_OSDRV_IFADO_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -D $(SIGMASTAR_OSDRV_IFADO_PKGDIR)/files/script/load_sigmastar \
		$(TARGET_DIR)/usr/bin/load_sigmastar

	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors $(TARGET_DIR)/etc/firmware
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors \
		$(wildcard $(SIGMASTAR_OSDRV_IFADO_PKGDIR)/files/sensor/configs/*.bin)
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/firmware \
		$(SIGMASTAR_OSDRV_IFADO_PKGDIR)/files/sensor/firmware/modparam.json \
		$(SIGMASTAR_OSDRV_IFADO_PKGDIR)/files/sensor/firmware/ven_para.cfg
	ln -sfn /tmp/sigmastar $(TARGET_DIR)/config
endef

$(eval $(generic-package))

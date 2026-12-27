################################################################################
#
# ingenic-osdrv-a1
#
################################################################################

INGENIC_OSDRV_A1_VERSION =
INGENIC_OSDRV_A1_SITE =
INGENIC_OSDRV_A1_LICENSE = MIT

define INGENIC_OSDRV_A1_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 755 $(INGENIC_OSDRV_A1_PKGDIR)/files/S36media \
		$(TARGET_DIR)/etc/init.d/S36media
endef

$(eval $(generic-package))

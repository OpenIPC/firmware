################################################################################
#
# sigmastar-osdrv-mercury6
#
################################################################################

SIGMASTAR_OSDRV_MERCURY6_VERSION =
SIGMASTAR_OSDRV_MERCURY6_SITE =
SIGMASTAR_OSDRV_MERCURY6_LICENSE = MIT

define SIGMASTAR_OSDRV_MERCURY6_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -D $(SIGMASTAR_OSDRV_MERCURY6_PKGDIR)/files/script/load_sigmastar \
		$(TARGET_DIR)/usr/bin/load_sigmastar
endef

$(eval $(generic-package))

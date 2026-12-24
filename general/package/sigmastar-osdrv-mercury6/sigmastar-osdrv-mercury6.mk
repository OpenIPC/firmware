################################################################################
#
# sigmastar-osdrv-mercury6
#
################################################################################

SIGMASTAR_OSDRV_MERCURY6_VERSION =
SIGMASTAR_OSDRV_MERCURY6_SITE =
SIGMASTAR_OSDRV_MERCURY6_LICENSE = MIT

# The sensor's tuning as text, which majestic loads in place of a bin:
# <sensor>.ini, and <sensor>_night.ini over it while the picture is grey. The
# 3A's own file, <sensor>_iqfile.bin, comes from sigmastar-opensdk.
SIGMASTAR_OSDRV_MERCURY6_PROFILES = $(wildcard \
	$(SIGMASTAR_OSDRV_MERCURY6_PKGDIR)/files/sensor/configs/*.ini)

define SIGMASTAR_OSDRV_MERCURY6_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -D $(SIGMASTAR_OSDRV_MERCURY6_PKGDIR)/files/script/load_sigmastar \
		$(TARGET_DIR)/usr/bin/load_sigmastar

	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(SIGMASTAR_OSDRV_MERCURY6_PROFILES)
endef

$(eval $(generic-package))

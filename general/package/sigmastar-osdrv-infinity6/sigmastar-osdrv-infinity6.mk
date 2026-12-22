################################################################################
#
# sigmastar-osdrv-infinity6
#
################################################################################

SIGMASTAR_OSDRV_INFINITY6_VERSION =
SIGMASTAR_OSDRV_INFINITY6_SITE =
SIGMASTAR_OSDRV_INFINITY6_LICENSE = MIT
SIGMASTAR_OSDRV_INFINITY6_LICENSE_FILES = LICENSE

SIGMASTAR_OSDRV_INFINITY6_DEPENDENCIES = ipctool

define SIGMASTAR_OSDRV_INFINITY6_BUILD_CMDS
	$(TARGET_CC) $(SIGMASTAR_OSDRV_INFINITY6_PKGDIR)/src/config_tool.c -o $(@D)/config_tool -lipchw -s
endef

define SIGMASTAR_OSDRV_INFINITY6_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/4.9.84/sigmastar
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/4.9.84/sigmastar $(SIGMASTAR_OSDRV_INFINITY6_PKGDIR)/files/kmod/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/firmware
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/firmware $(SIGMASTAR_OSDRV_INFINITY6_PKGDIR)/files/sensor/firmware/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(SIGMASTAR_OSDRV_INFINITY6_PKGDIR)/files/sensor/configs/$(if $(OPENIPC_SNS_MODEL),$(OPENIPC_SNS_MODEL),*).bin
	# The SC2231 carries the same die id ipctool reads for the SC2235E (0x22 at
	# 0x3107, 0x32 at 0x3108), so this family detects the part as sc2235e while
	# the driver serving it is sensor_sc2231_mipi -- a name no tuning file here
	# has. The SC2231 file the vendor firmware ships is byte-identical to its
	# sc3235 and SC2310 defaults, and sc2239's profile streams on the part, so
	# the detected name lands on that. Only when sc2239.bin is in the image:
	# with BR2_OPENIPC_SNS_MODEL set the line above installs one sensor's .bin
	# and nothing else, and a link to a file that is not there is a dangling
	# name in /etc/sensors.
	if [ -e $(TARGET_DIR)/etc/sensors/sc2239.bin ]; then \
		ln -sf sc2239.bin $(TARGET_DIR)/etc/sensors/sc2235e.bin; \
	fi

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(SIGMASTAR_OSDRV_INFINITY6_PKGDIR)/files/lib/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(@D)/config_tool
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(SIGMASTAR_OSDRV_INFINITY6_PKGDIR)/files/script/*
endef

$(eval $(generic-package))

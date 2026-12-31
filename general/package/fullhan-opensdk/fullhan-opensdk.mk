################################################################################
#
# fullhan-opensdk
#
################################################################################

FULLHAN_OPENSDK_SITE = $(call github,openipc,openfullhan,$(FULLHAN_OPENSDK_VERSION))
FULLHAN_OPENSDK_VERSION = 652768404c56ab80496691b2cbcc33934b514a8e

FULLHAN_OPENSDK_LICENSE = GPL-3.0
FULLHAN_OPENSDK_LICENSE_FILES = LICENSE

# After the family's vendor package, so a library built here wins over a
# prebuilt one of the same name.
ifeq ($(OPENIPC_SOC_MODEL),fh8852v201)
FULLHAN_OPENSDK_DEPENDENCIES = fullhan-osdrv-fh8852v201
FULLHAN_OPENSDK_MEDIA = fh8852v201
FULLHAN_OPENSDK_TUNED = cv2003 gc1054 gc2053 gc2083 sc1345 sc2336
else
FULLHAN_OPENSDK_DEPENDENCIES = fullhan-osdrv-$(OPENIPC_SOC_FAMILY)
endif

ifeq ($(OPENIPC_SOC_FAMILY),fh8626)
FULLHAN_OPENSDK_MEDIA = fh8626v100
FULLHAN_OPENSDK_TUNED = gc1054 gc2053 gc2083 sc1345 sc2336
endif

# The media module and libraries, and with them every sensor
ifneq ($(FULLHAN_OPENSDK_MEDIA),)

FULLHAN_OPENSDK_MEDIA_DIR = $(@D)/libraries/media/$(FULLHAN_OPENSDK_MEDIA)
FULLHAN_OPENSDK_SENSOR_DIR = $(@D)/libraries/sensor/$(FULLHAN_OPENSDK_MEDIA)
FULLHAN_OPENSDK_MODULE_SUBDIRS = kernel/$(FULLHAN_OPENSDK_MEDIA)

define FULLHAN_OPENSDK_BUILD_CMDS
	$(foreach d,$(FULLHAN_OPENSDK_MEDIA_DIR) $(FULLHAN_OPENSDK_SENSOR_DIR),
		$(TARGET_MAKE_ENV) CFLAGS="$(TARGET_CFLAGS)" LDFLAGS="$(TARGET_LDFLAGS)" \
			$(MAKE) -C $(d) CC="$(TARGET_CC)"
	)
endef

# majestic wants a tuning file for the sensor; the values here are built in
define FULLHAN_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors $(TARGET_DIR)/etc/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(FULLHAN_OPENSDK_MEDIA_DIR)/*.so
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib/sensors $(FULLHAN_OPENSDK_SENSOR_DIR)/*.so
	for s in $(FULLHAN_OPENSDK_TUNED); do \
		echo built-in > $(TARGET_DIR)/etc/sensors/$${s}_mipi_attr.hex; \
	done
endef

$(eval $(kernel-module))

else ifeq ($(OPENIPC_SOC_FAMILY),fy01)

FULLHAN_OPENSDK_VERSION = b3f8650f2a0b50334128796c2df576b94ce1eaeb
FULLHAN_OPENSDK_MODULE_SUBDIRS = kernel/fy01
FULLHAN_OPENSDK_MODULE_MAKE_OPTS = INSTALL_MOD_DIR=fullhan

$(eval $(kernel-module))

else

# Sensors built for each family, by directory under libraries/sensor/.
FULLHAN_OPENSDK_SENSORS_fh8852v100 = galaxycore_gc4653 soi_jxk05
FULLHAN_OPENSDK_SENSORS_fh8852v200 = imagedesign_mis4001
FULLHAN_OPENSDK_SENSORS = $(FULLHAN_OPENSDK_SENSORS_$(OPENIPC_SOC_FAMILY))
FULLHAN_OPENSDK_SENSOR_DIR = $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)

# CFLAGS through the environment: on the command line it would replace the
# sensor Makefile's own += flags.
define FULLHAN_OPENSDK_BUILD_CMDS
	$(foreach s,$(FULLHAN_OPENSDK_SENSORS),
		$(TARGET_MAKE_ENV) CFLAGS="$(TARGET_CFLAGS)" LDFLAGS="$(TARGET_LDFLAGS)" \
			$(MAKE) -C $(FULLHAN_OPENSDK_SENSOR_DIR)/$(s) CC="$(TARGET_CC)"
	)
endef

# majestic loads /usr/lib/sensors/lib<name>.so and reads its tuning from
# /etc/sensors/<name>_attr.hex.
define FULLHAN_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors $(TARGET_DIR)/etc/sensors
	$(foreach s,$(FULLHAN_OPENSDK_SENSORS),
		$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib/sensors $(FULLHAN_OPENSDK_SENSOR_DIR)/$(s)/*.so
		$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(FULLHAN_OPENSDK_SENSOR_DIR)/$(s)/*_attr.hex
	)
endef

endif

$(eval $(generic-package))

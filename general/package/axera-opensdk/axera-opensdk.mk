################################################################################
#
# axera-opensdk
#
################################################################################

AXERA_OPENSDK_VERSION = 69f289bbabc379bd9b6e9712dd89501ded25ad42
AXERA_OPENSDK_SITE = $(call github,openipc,openaxera,$(AXERA_OPENSDK_VERSION))
AXERA_OPENSDK_LICENSE = GPL-3.0
AXERA_OPENSDK_LICENSE_FILES = LICENSE
AXERA_OPENSDK_DEPENDENCIES = axera-osdrv-ax620e glibc-compat tinyalsa libsamplerate

AXERA_OPENSDK_SENSORS = $(notdir $(wildcard $(@D)/libraries/sensor/ax620e/*_$(OPENIPC_SNS_MODEL)))

define AXERA_OPENSDK_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D)/libraries CROSS_COMPILE=$(TARGET_CROSS) \
		$(if $(OPENIPC_SNS_MODEL),SENSORS="$(AXERA_OPENSDK_SENSORS)")
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D)/samples CROSS_COMPILE=$(TARGET_CROSS) \
		AX_LIBDIR=$(AXERA_OSDRV_AX620E_PKGDIR)/files/lib COMPAT_LIBDIR=$(STAGING_DIR)/usr/lib
endef

define AXERA_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib/sensors $(@D)/libraries/build/ax620e/libsns_*.so
	$(INSTALL) -m 755 -D $(@D)/samples/build/snapshot $(TARGET_DIR)/usr/bin/ax_snapshot
endef

$(eval $(generic-package))

################################################################################
#
# anyka-opensdk-ak3918av100
#
################################################################################

ANYKA_OPENSDK_AK3918AV100_VERSION = 1.0.0
ANYKA_OPENSDK_AK3918AV100_SITE_METHOD = local
ANYKA_OPENSDK_AK3918AV100_SITE = $(ANYKA_OPENSDK_AK3918AV100_PKGDIR)/src
ANYKA_OPENSDK_AK3918AV100_LICENSE = GPL-2.0
ANYKA_OPENSDK_AK3918AV100_DEPENDENCIES = anyka-osdrv-ak3918av100

# The ABI these drivers speak (src/ak_sensor_abi.h) is ak_isp.ko's from the
# AnyCloud39AV100 SDK V1.12 (isp_drv_lib-V0.2.43, mach/h322 headers) and the
# Anyka template's non-KM01A private controls. It was checked against the
# prebuilt sensor_sc5336.ko of a Baseus P1 Pro (AnyCloud39AV100 SDK 1.08):
# the controls it answers (0x300-0x302, 0x2000-0x2006, 0x3000, 0x3001,
# 0x3004), its two ioctls, and its gain, exposure and frame-length
# arithmetic, which sc5336.c reproduces.

ANYKA_OPENSDK_AK3918AV100_MODULES = open_sensor_sc5336 open_sensor_mis4001

# load_anyka takes sensor drivers from lib/modules/<kver>/anyka, not from
# kernel-module's extra/
define ANYKA_OPENSDK_AK3918AV100_MOVE_TO_ANYKA
	kver=$(LINUX_VERSION_PROBED); \
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/$$kver/anyka && \
	for m in $(ANYKA_OPENSDK_AK3918AV100_MODULES); do \
		mv -f $(TARGET_DIR)/lib/modules/$$kver/extra/$$m.ko \
			$(TARGET_DIR)/lib/modules/$$kver/anyka/$$m.ko || exit 1; \
	done; \
	rmdir --ignore-fail-on-non-empty $(TARGET_DIR)/lib/modules/$$kver/extra
endef

$(eval $(kernel-module))
# after kernel-module's own install hook, which puts them in extra/
ANYKA_OPENSDK_AK3918AV100_POST_INSTALL_TARGET_HOOKS += ANYKA_OPENSDK_AK3918AV100_MOVE_TO_ANYKA
$(eval $(generic-package))

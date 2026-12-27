################################################################################
#
# ingenic-a1media
#
################################################################################

INGENIC_A1MEDIA_VERSION = 910b3d1797ea0a3f08a8fd729d2c0e2d59f18eca
INGENIC_A1MEDIA_SITE = $(call github,openipc,openingenic,$(INGENIC_A1MEDIA_VERSION))
INGENIC_A1MEDIA_LICENSE = MIT
INGENIC_A1MEDIA_INSTALL_STAGING = YES

define INGENIC_A1MEDIA_BUILD_CMDS
	$(MAKE) $(TARGET_CONFIGURE_OPTS) -C $(@D)/lib/a1
	$(MAKE) $(TARGET_CONFIGURE_OPTS) -C $(@D)/tools/a1
endef

define INGENIC_A1MEDIA_INSTALL_STAGING_CMDS
	$(MAKE) $(TARGET_CONFIGURE_OPTS) -C $(@D)/lib/a1 DESTDIR=$(STAGING_DIR) install
endef

define INGENIC_A1MEDIA_INSTALL_TARGET_CMDS
	$(MAKE) $(TARGET_CONFIGURE_OPTS) -C $(@D)/tools/a1 DESTDIR=$(TARGET_DIR) install
endef

$(eval $(generic-package))

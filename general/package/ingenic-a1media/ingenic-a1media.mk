################################################################################
#
# ingenic-a1media
#
################################################################################

INGENIC_A1MEDIA_VERSION = d65a4a84ee862ec9a9fe66efeb2e8339fe836f30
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

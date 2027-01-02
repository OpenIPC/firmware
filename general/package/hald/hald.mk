################################################################################
#
# hald
#
################################################################################

HALD_VERSION = f701781181cdae1e68fa6c7092ee5d66f7256bb6
HALD_SITE = $(call github,openipc,hald,$(HALD_VERSION))
HALD_LICENSE = MIT
HALD_LICENSE_FILES = LICENSE

define HALD_BUILD_CMDS
	$(MAKE) -C $(@D) CC="$(TARGET_CC)" CFLAGS="$(TARGET_CFLAGS) -Os" \
		LDFLAGS="$(TARGET_LDFLAGS) -s"
endef

define HALD_INSTALL_TARGET_CMDS
	$(MAKE) -C $(@D) CC="$(TARGET_CC)" DESTDIR=$(TARGET_DIR) install
	$(INSTALL) -m 0755 -D $(HALD_PKGDIR)/files/S31hald $(TARGET_DIR)/etc/init.d/S31hald
	$(INSTALL) -m 0755 -D $(HALD_PKGDIR)/files/S96hald $(TARGET_DIR)/etc/init.d/S96hald
endef

$(eval $(generic-package))

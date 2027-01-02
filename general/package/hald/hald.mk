################################################################################
#
# hald
#
################################################################################

HALD_VERSION = 1242bbd856fbd43c2e52357891cc022c39d7284e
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

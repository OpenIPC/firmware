################################################################################
#
# openipc-mx2208a
#
################################################################################

OPENIPC_MX2208A_SITE_METHOD = local
OPENIPC_MX2208A_SITE = $(OPENIPC_MX2208A_PKGDIR)/src
OPENIPC_MX2208A_LICENSE = MIT
OPENIPC_MX2208A_LICENSE_FILES = mx2208a.c

define OPENIPC_MX2208A_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -std=gnu99 $(TARGET_LDFLAGS) \
		$(@D)/mx2208a.c -o $(@D)/mx2208a
endef

define OPENIPC_MX2208A_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/mx2208a $(TARGET_DIR)/usr/bin/mx2208a
	ln -sf mx2208a $(TARGET_DIR)/usr/bin/gpio-motors
	$(INSTALL) -D -m 0755 $(OPENIPC_MX2208A_PKGDIR)/files/S96mx2208a \
		$(TARGET_DIR)/etc/init.d/S96mx2208a
endef

$(eval $(generic-package))

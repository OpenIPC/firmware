################################################################################
#
# openipc-spilcd
#
################################################################################

OPENIPC_SPILCD_SITE_METHOD = local
OPENIPC_SPILCD_SITE = $(OPENIPC_SPILCD_PKGDIR)/src
OPENIPC_SPILCD_LICENSE = MIT
OPENIPC_SPILCD_LICENSE_FILES = spilcd.c

define OPENIPC_SPILCD_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -std=gnu99 $(TARGET_LDFLAGS) \
		$(@D)/spilcd.c -o $(@D)/spilcd
endef

OPENIPC_SPILCD_PANEL = $(call qstrip,$(BR2_PACKAGE_OPENIPC_SPILCD_PANEL))
ifneq ($(OPENIPC_SPILCD_PANEL),)
define OPENIPC_SPILCD_INSTALL_PANEL
	@test -f $(OPENIPC_SPILCD_PKGDIR)/files/panels/$(OPENIPC_SPILCD_PANEL).json || \
		{ echo "BR2_PACKAGE_OPENIPC_SPILCD_PANEL: no panels/$(OPENIPC_SPILCD_PANEL).json" >&2; exit 1; }
	ln -sf /usr/share/spilcd/panels/$(OPENIPC_SPILCD_PANEL).json \
		$(TARGET_DIR)/etc/lcd_cfg.json
endef
endif

# Every known panel table ships; the board's one is linked as
# /etc/lcd_cfg.json, which spilcd and S71spilcd read.
define OPENIPC_SPILCD_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/spilcd $(TARGET_DIR)/usr/bin/spilcd
	$(INSTALL) -D -m 0755 $(OPENIPC_SPILCD_PKGDIR)/files/S71spilcd \
		$(TARGET_DIR)/etc/init.d/S71spilcd
	$(INSTALL) -d $(TARGET_DIR)/usr/share/spilcd/panels
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/usr/share/spilcd/panels \
		$(OPENIPC_SPILCD_PKGDIR)/files/panels/*.json
	$(OPENIPC_SPILCD_INSTALL_PANEL)
endef

$(eval $(generic-package))

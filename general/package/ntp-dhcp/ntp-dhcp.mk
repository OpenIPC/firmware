################################################################################
#
# ntp-dhcp
#
################################################################################

NTP_DHCP_VERSION = 1.0
NTP_DHCP_SITE_METHOD = local
NTP_DHCP_SITE = $(NTP_DHCP_PKGDIR)/files
NTP_DHCP_LICENSE = MIT

define NTP_DHCP_INSTALL_TARGET_CMDS
	$(INSTALL) -m 0755 -D $(@D)/ntp-peers $(TARGET_DIR)/usr/sbin/ntp-peers
	$(INSTALL) -m 0755 -D $(@D)/ntp-dhcp \
		$(TARGET_DIR)/usr/share/udhcpc/default.script.d/ntp-dhcp
endef

$(eval $(generic-package))

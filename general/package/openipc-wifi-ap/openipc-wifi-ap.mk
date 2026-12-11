################################################################################
#
# openipc-wifi-ap
#
# Automatic Wi-Fi SoftAP provisioning and fallback via wpa_supplicant AP mode
# (CONFIG_AP=y) and BusyBox udhcpd. Adds ~71 KiB compressed to wpa_supplicant
# instead of shipping a separate hostapd binary.
#
################################################################################

OPENIPC_WIFI_AP_VERSION = 1.0
OPENIPC_WIFI_AP_SITE_METHOD = local
OPENIPC_WIFI_AP_SITE = $(BR2_EXTERNAL_GENERAL_PATH)/package/openipc-wifi-ap
OPENIPC_WIFI_AP_LICENSE = MIT

define OPENIPC_WIFI_AP_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/files/S41wlanap $(TARGET_DIR)/etc/init.d/S41wlanap
	$(if $(BR2_PACKAGE_OPENIPC_WIFI_AP_ONBOARDING),$(SED) 's/^AUTO_SETUP_AP=0$$/AUTO_SETUP_AP=1/' $(TARGET_DIR)/etc/init.d/S41wlanap)
endef

$(eval $(generic-package))

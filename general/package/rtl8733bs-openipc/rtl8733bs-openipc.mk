################################################################################
#
# rtl8733bs-openipc
#
################################################################################

RTL8733BS_OPENIPC_SITE = $(call github,openipc,realtek-wlan,$(RTL8733BS_OPENIPC_VERSION))
# branch rtl8733bs
RTL8733BS_OPENIPC_VERSION = 6f80f4c7b89e1740dc894a6fb669a8c1c385c460

# Realtek's file headers say GPL-2.0.
RTL8733BS_OPENIPC_LICENSE = GPL-2.0

# The driver's Makefile picks the endianness and cfg80211 only in its platform
# sections, and its default platform is a PC's. Without the manufacturing test
# mode and debug logging the module is 3.7 MB instead of 5.8 (aarch64).
RTL8733BS_OPENIPC_MODULE_MAKE_OPTS = \
	CONFIG_RTL8733BS=m \
	CONFIG_PLATFORM_I386_PC=n \
	CONFIG_MP_INCLUDED=n \
	CONFIG_RTW_DEBUG=n \
	USER_EXTRA_CFLAGS="-DCONFIG_LITTLE_ENDIAN -DCONFIG_IOCTL_CFG80211 -DRTW_USE_CFG80211_STA_EVENT" \
	KVER=$(LINUX_VERSION_PROBED) \
	KSRC=$(LINUX_DIR)

$(eval $(kernel-module))
$(eval $(generic-package))

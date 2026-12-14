################################################################################
#
# rtl8733bu-openipc
#
################################################################################

RTL8733BU_OPENIPC_SITE = $(call github,openipc,realtek-wlan,$(RTL8733BU_OPENIPC_VERSION))
# Every FPV build: fpv/wfbng (wfb-ng), apfpv, rubyfpv, and waybeam, which
# streams over wfb-ng too.
ifneq ($(findstring fpv,$(OPENIPC_VARIANT))$(filter wfbng waybeam,$(OPENIPC_VARIANT)),)
	RTL8733BU_OPENIPC_VERSION = rtl8733bu_fpv
else
	RTL8733BU_OPENIPC_VERSION = rtl8733bu
endif

# Board-specific power rail and load order for this driver live in
# general/overlay/etc/wireless/usb; the oQo ICF001 (GPIO 98 rail, ak_hcd on
# USB) is the rtl8733bu-oqo-icf001 arm added in OpenIPC/firmware#3229.
RTL8733BU_OPENIPC_LICENSE = GPL-2.0
RTL8733BU_OPENIPC_LICENSE_FILES = COPYING

RTL8733BU_OPENIPC_MODULE_MAKE_OPTS = \
	CONFIG_RTL8733BU=m \
	KVER=$(LINUX_VERSION_PROBED) \
	KSRC=$(LINUX_DIR)

$(eval $(kernel-module))
$(eval $(generic-package))

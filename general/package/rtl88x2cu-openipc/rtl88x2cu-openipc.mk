################################################################################
#
# rtl88x2cu-openipc
#
################################################################################

# Realtek's release as imported, before the FPV changes on top of it
RTL88X2CU_OPENIPC_VERSION = 18e75513eb48e3dbed020cda7b2b664b0a894797
RTL88X2CU_OPENIPC_SITE = $(call github,libc0607,rtl88x2cu-20230728,$(RTL88X2CU_OPENIPC_VERSION))

RTL88X2CU_OPENIPC_LICENSE = GPL-2.0
RTL88X2CU_OPENIPC_LICENSE_FILES = LICENSE

# The Makefile's default platform (I386_PC) takes 32 KB USB receive buffers.
# A Linux URB that size spans two EHCI qTDs with interrupt-on-complete only on
# the last, and the NT9856x EHCI raises no interrupt for a short frame ending
# the first: a received frame then waits for the next USB interrupt or the
# EHCI watchdog, up to about 110 ms each. CONFIG_RTW_USB_RXBUF_16K (patch 0001)
# selects the driver's 16 KB buffers with their receive aggregation.
#
# Left out for size: the factory test mode (MP), Bluetooth coexistence, the
# bridge extension and the debug files under /proc/net. Without Bluetooth
# coexistence the module is named 8812cu.
RTL88X2CU_OPENIPC_MODULE_MAKE_OPTS = CONFIG_RTL8822CU=m \
	CONFIG_RTW_DEBUG=n \
	CONFIG_RTW_USB_RXBUF_16K=y \
	CONFIG_MP_INCLUDED=n \
	CONFIG_BT_COEXIST=n \
	CONFIG_BR_EXT=n \
	CONFIG_PROC_DEBUG=n \
	KVER=$(LINUX_VERSION_PROBED) \
	KSRC=$(LINUX_DIR)

$(eval $(kernel-module))
$(eval $(generic-package))

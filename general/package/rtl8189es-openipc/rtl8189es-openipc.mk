################################################################################
#
# rtl8189es-openipc
#
################################################################################

RTL8189ES_OPENIPC_SITE = $(call github,jwrdegoede,rtl8189es_linux,$(RTL8189ES_OPENIPC_VERSION))
RTL8189ES_OPENIPC_VERSION = fcf2a5746e6fe11d9d71337ee5dac6cf43423a97
# The same driver, up to Linux 7.4
ifeq ($(BR2_PACKAGE_INGENIC_MAINLINE),y)
RTL8189ES_OPENIPC_VERSION = d4303dc9e9c7a61bf96dd3183645f365aedc8f0c
endif

RTL8189ES_OPENIPC_LICENSE = GPL-2.0
RTL8189ES_OPENIPC_LICENSE_FILES = COPYING

RTL8189ES_OPENIPC_MODULE_MAKE_OPTS = CONFIG_RTL8189ES=m \
	KVER=$(LINUX_VERSION_PROBED) \
	KSRC=$(LINUX_DIR)

$(eval $(kernel-module))
$(eval $(generic-package))

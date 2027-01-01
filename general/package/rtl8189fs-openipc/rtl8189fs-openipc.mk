################################################################################
#
# rtl8189fs-openipc
#
################################################################################

RTL8189FS_OPENIPC_SITE = $(call github,openipc,realtek-wlan,$(RTL8189FS_OPENIPC_VERSION))
RTL8189FS_OPENIPC_VERSION = rtl8189fs

# OpenIPC's copy builds up to Linux 6.9. This one is kept up to date, and is set
# to the same size: no debug output, optimised for size.
ifeq ($(BR2_PACKAGE_INGENIC_MAINLINE),y)
RTL8189FS_OPENIPC_SITE = $(call github,jwrdegoede,rtl8189es_linux,$(RTL8189FS_OPENIPC_VERSION))
RTL8189FS_OPENIPC_VERSION = 13bbdbc750bfaa37ff47dff063edcc857fad0584
define RTL8189FS_OPENIPC_SMALL
	$(SED) 's/^ccflags-y += -O1/ccflags-y += -Os/' $(@D)/Makefile
endef
RTL8189FS_OPENIPC_POST_PATCH_HOOKS += RTL8189FS_OPENIPC_SMALL
endif

RTL8189FS_OPENIPC_LICENSE = GPL-2.0
RTL8189FS_OPENIPC_LICENSE_FILES = COPYING

RTL8189FS_OPENIPC_MODULE_MAKE_OPTS = CONFIG_RTL8189FS=m \
	KVER=$(LINUX_VERSION_PROBED) \
	KSRC=$(LINUX_DIR)
ifeq ($(BR2_PACKAGE_INGENIC_MAINLINE),y)
RTL8189FS_OPENIPC_MODULE_MAKE_OPTS += CONFIG_RTW_DEBUG=n CONFIG_PROC_DEBUG=n
endif

$(eval $(kernel-module))
$(eval $(generic-package))

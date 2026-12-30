################################################################################
#
# ssv6020-openipc
#
################################################################################

# OpenIPC/ssv6x5x's ssv6020/ directory: iComm's L.SMAC trunk r170 with the
# SSV6020 HAL, as Allwinner's BSP ships it for the SSV6158, built as an
# external module on 3.10 kernels.
SSV6020_OPENIPC_SITE = $(call github,openipc,ssv6x5x,$(SSV6020_OPENIPC_VERSION))
SSV6020_OPENIPC_VERSION = 41cb5df19ccc85cca95ec7a621ccd052cedbd335

SSV6020_OPENIPC_LICENSE = GPL-2.0

SSV6020_OPENIPC_MODULE_SUBDIRS = ssv6020
SSV6020_OPENIPC_MODULE_MAKE_OPTS = CONFIG_SSV6X5X=m

# The module carries the radio firmware (ssv6x5x-sw.h) and loads a file only
# when cfgfirmwarepath or firmware_path names one, so none is installed.
define SSV6020_OPENIPC_INSTALL_CONFIG
	$(INSTALL) -D -m 644 $(@D)/ssv6020/ssv6x5x-wifi.cfg $(TARGET_DIR)/etc/ssv6x5x-wifi.cfg
endef
SSV6020_OPENIPC_POST_INSTALL_TARGET_HOOKS += SSV6020_OPENIPC_INSTALL_CONFIG

$(eval $(kernel-module))
$(eval $(generic-package))

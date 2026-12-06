################################################################################
#
# aic8800-openipc
#
################################################################################

AIC8800_OPENIPC_SITE = $(call github,openipc,aic8800,$(AIC8800_OPENIPC_VERSION))
AIC8800_OPENIPC_VERSION = c10671826aaa25e7f7eed7b0e71561756d2b3a40

AIC8800_OPENIPC_LICENSE = GPL-2.0

# The driver file-opens its firmware (CONFIG_USE_FW_REQUEST=n) from
# aic_fw_path, /lib/firmware by default, appending the variant directory
# itself, so the blobs must ship in the rootfs or the USB probe fails.
ifeq ($(BR2_PACKAGE_AIC8800_OPENIPC_DC),y)
AIC8800_OPENIPC_FW_DIR = aic8800DC
else ifeq ($(BR2_PACKAGE_AIC8800_OPENIPC_D80),y)
AIC8800_OPENIPC_FW_DIR = aic8800D80
else ifeq ($(BR2_PACKAGE_AIC8800_OPENIPC_D80X2),y)
AIC8800_OPENIPC_FW_DIR = aic8800D80X2
else ifeq ($(BR2_PACKAGE_AIC8800_OPENIPC_AIC8800),y)
AIC8800_OPENIPC_FW_DIR = aic8800
endif

ifneq ($(AIC8800_OPENIPC_FW_DIR),)
define AIC8800_OPENIPC_INSTALL_FW
	$(INSTALL) -d -m 0755 $(TARGET_DIR)/lib/firmware/$(AIC8800_OPENIPC_FW_DIR)
	$(INSTALL) -m 0644 $(@D)/fw/$(AIC8800_OPENIPC_FW_DIR)/* $(TARGET_DIR)/lib/firmware/$(AIC8800_OPENIPC_FW_DIR)/
endef
AIC8800_OPENIPC_POST_INSTALL_TARGET_HOOKS += AIC8800_OPENIPC_INSTALL_FW
endif

$(eval $(kernel-module))
$(eval $(generic-package))

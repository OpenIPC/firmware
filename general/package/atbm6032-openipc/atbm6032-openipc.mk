################################################################################
#
# atbm6032-openipc
#
################################################################################

ATBM6032_OPENIPC_VERSION = c84c070e88767a79c9b2dee96d6106367647b660
ATBM6032_OPENIPC_SITE = $(call github,tuanduongvl,altobeam-atbm6032-linux,$(ATBM6032_OPENIPC_VERSION))
ATBM6032_OPENIPC_LICENSE = GPL-2.0

# The firmware the 603x boards already run, from OpenIPC's copy of the vendor
# driver: the image in the driver's own tree asserts on the chip.
ATBM6032_OPENIPC_FW_VERSION = 70d6dec035e6cbe701ec552b0e17d36b0d879c69
ATBM6032_OPENIPC_FW = ARESM_6012B_6032_NOTXCONFIRM_USB_svn17781_24M.bin
ATBM6032_OPENIPC_EXTRA_DOWNLOADS = \
	https://raw.githubusercontent.com/OpenIPC/atbm_60xx/$(ATBM6032_OPENIPC_FW_VERSION)/atbm603x_comb/firmware/ARESB%20%26%20ARESM/$(ATBM6032_OPENIPC_FW)

ATBM6032_OPENIPC_MODULE_MAKE_OPTS = \
	WIFI_PROJ_DIR=$(@D) \
	DRIVER_PATH=$(@D)

define ATBM6032_OPENIPC_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 644 $(ATBM6032_OPENIPC_DL_DIR)/$(ATBM6032_OPENIPC_FW) \
		$(TARGET_DIR)/lib/firmware/atbm6032_fw.bin
endef

$(eval $(kernel-module))
$(eval $(generic-package))

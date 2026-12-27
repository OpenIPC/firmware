################################################################################
#
# fullhan-osdrv-fy01
#
################################################################################

# The media modules are openfullhan's, from fullhan-opensdk. The video encoder's
# firmware is a part of veu.ko in the MC6630 SDK V1.3.0 (2021-03-04), cut out
# unchanged by openfullhan's kernel/fy01/veu/extract-firmware.sh.
FULLHAN_OSDRV_FY01_VERSION =
FULLHAN_OSDRV_FY01_SITE =
FULLHAN_OSDRV_FY01_LICENSE = MIT
FULLHAN_OSDRV_FY01_LICENSE_FILES = LICENSE

define FULLHAN_OSDRV_FY01_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/firmware/fullhan
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/firmware/fullhan $(FULLHAN_OSDRV_FY01_PKGDIR)/files/firmware/fy01-veu.bin

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(FULLHAN_OSDRV_FY01_PKGDIR)/files/script/load_fullhan
endef

$(eval $(generic-package))

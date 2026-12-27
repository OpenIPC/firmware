################################################################################
#
# fullhan-osdrv-fh8852v201
#
################################################################################

FULLHAN_OSDRV_FH8852V201_VERSION =
FULLHAN_OSDRV_FH8852V201_SITE =
FULLHAN_OSDRV_FH8852V201_LICENSE = MIT, PROPRIETARY (rtthread_arc_FH8852V201.bin)

define FULLHAN_OSDRV_FH8852V201_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/firmware
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/firmware $(FULLHAN_OSDRV_FH8852V201_PKGDIR)/files/firmware/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(FULLHAN_OSDRV_FH8852V201_PKGDIR)/files/script/load*
endef

$(eval $(generic-package))

################################################################################
#
# sigmastar-osdrv-ifliegen
#
################################################################################

SIGMASTAR_OSDRV_IFLIEGEN_VERSION =
SIGMASTAR_OSDRV_IFLIEGEN_SITE =
SIGMASTAR_OSDRV_IFLIEGEN_LICENSE = PROPRIETARY (picture tuning files), MIT
SIGMASTAR_OSDRV_IFLIEGEN_DEPENDENCIES = linux
SIGMASTAR_OSDRV_IFLIEGEN_FILES = $(SIGMASTAR_OSDRV_IFLIEGEN_PKGDIR)/files

define SIGMASTAR_OSDRV_IFLIEGEN_INSTALL_TARGET_CMDS
	$(INSTALL) -m 644 -D $(firstword $(wildcard $(SIGMASTAR_OSDRV_IFLIEGEN_FILES)/modparam-$(OPENIPC_SOC_MODEL).json) $(SIGMASTAR_OSDRV_IFLIEGEN_FILES)/modparam.json) $(TARGET_DIR)/etc/sensors/modparam.json
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(SIGMASTAR_OSDRV_IFLIEGEN_FILES)/iqfile/*.bin
	for n in 0 1 2 3; do ln -sf imx307_iqfile.bin $(TARGET_DIR)/etc/sensors/iqfile$$n.bin; done
	$(INSTALL) -m 755 -D $(SIGMASTAR_OSDRV_IFLIEGEN_FILES)/script/load_sigmastar $(TARGET_DIR)/usr/bin/load_sigmastar
	$(INSTALL) -m 644 -D /dev/null $(TARGET_DIR)/config/venc_fw/ven_para.cfg
endef

$(eval $(generic-package))

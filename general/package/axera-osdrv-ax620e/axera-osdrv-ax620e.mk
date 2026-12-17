################################################################################
#
# axera-osdrv-ax620e
#
################################################################################

AXERA_OSDRV_AX620E_VERSION =
AXERA_OSDRV_AX620E_SITE =
AXERA_OSDRV_AX620E_LICENSE = Axera proprietary (binaries from SDK V3.0.0_20250319114413)

define AXERA_OSDRV_AX620E_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/4.19.125/axera
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/4.19.125/axera $(AXERA_OSDRV_AX620E_PKGDIR)/files/kmod/*

	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(AXERA_OSDRV_AX620E_PKGDIR)/files/script/load_axera
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/lib $(AXERA_OSDRV_AX620E_PKGDIR)/files/lib/*.so

	$(AXERA_OSDRV_AX620E_INSTALL_SENSOR)
	$(AXERA_OSDRV_AX620E_INSTALL_AI_ISP)
endef

AXERA_OSDRV_AX620E_SNS = $(if $(OPENIPC_SNS_MODEL),$(OPENIPC_SNS_MODEL),*)

# A tuning is the vendor's bin, and an .ini beside it is laid over it by
# majestic (a stock tuning from another ISP version, which the loader refuses
# as a bin, carried as text).
AXERA_OSDRV_AX620E_SNS_BINS = $(wildcard $(addprefix $(AXERA_OSDRV_AX620E_PKGDIR)/files/sensor/configs/$(AXERA_OSDRV_AX620E_SNS)_*,.bin .ini))

define AXERA_OSDRV_AX620E_INSTALL_SENSOR
	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	$(if $(AXERA_OSDRV_AX620E_SNS_BINS),$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(AXERA_OSDRV_AX620E_SNS_BINS))
endef

ifeq ($(BR2_PACKAGE_AXERA_OSDRV_AX620E_AI_ISP),y)
define AXERA_OSDRV_AX620E_INSTALL_AI_ISP
	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors/ai_isp $(TARGET_DIR)/opt/etc/models
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors/ai_isp $(AXERA_OSDRV_AX620E_PKGDIR)/files/sensor/ai_isp/*
	ln -sfn /etc/sensors/ai_isp $(TARGET_DIR)/opt/etc/models/aiisp
endef
else
define AXERA_OSDRV_AX620E_REMOVE_AI_ISP
	rm -rf $(TARGET_DIR)/etc/sensors/ai_isp $(TARGET_DIR)/opt/etc/models
endef
AXERA_OSDRV_AX620E_TARGET_FINALIZE_HOOKS += AXERA_OSDRV_AX620E_REMOVE_AI_ISP
endif

$(eval $(generic-package))

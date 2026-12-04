################################################################################
#
# xmdpu-models
#
################################################################################

# Xiongmai's person detector for the V200 series' CNN accelerator, compiled
# by the vendor (there is no public toolchain for it), taken unmodified from
# the stock firmware of an XM530V200 camera: /bin/pd_s_d1_xmdpu1_0.dpu,
# sha256 59bbd352331828b70cd3f0f0593bf55eaa4b08acecee82c859960f868e16b0fb.
# The .json beside it is majestic's description of the model: its one class
# and the vendor library's three thresholds as majestic's presets.
XMDPU_MODELS_VERSION = 1
XMDPU_MODELS_SITE = $(XMDPU_MODELS_PKGDIR)/files
XMDPU_MODELS_SITE_METHOD = local
XMDPU_MODELS_LICENSE = PROPRIETARY

define XMDPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/pd_s_d1_xmdpu1_0.dpu $(@D)/pd_s_d1_xmdpu1_0.json
endef

$(eval $(generic-package))

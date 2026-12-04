################################################################################
#
# xmdpu-models
#
################################################################################

# Xiongmai's person detector for the V200 series' CNN accelerator, as the
# vendor ships it. Where it is from:
#   - the stock firmware of an XM530V200 camera (its U-Boot prints
#     "XM530V200WX1"): U-Boot 2014.04 built 2022-12-07, Linux 3.10.103+ #21
#     built 2023-04-10, application squashfs built 2023-06-19;
#   - its /bin/pd_s_d1_xmdpu1_0.dpu, loaded by the vendor application
#     (Sofia) for its human detection;
#   - header: magic XMV1, model "Person" version 1.0, made by the vendor's
#     DPU compiler 1.6.14; sha256
#     59bbd352331828b70cd3f0f0593bf55eaa4b08acecee82c859960f868e16b0fb.
# It cannot be rebuilt: Xiongmai publishes neither the network's source nor
# the compiler. It is replaced only by a newer vendor build, recorded the
# same way, or by an open model once one can be compiled for this
# accelerator.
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

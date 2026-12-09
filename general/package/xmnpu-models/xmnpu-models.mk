################################################################################
#
# xmnpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it.
XMNPU_MODELS_VERSION = v8
XMNPU_MODELS_SITE = https://github.com/OpenIPC/xmnpu-models/releases/download/$(XMNPU_MODELS_VERSION)
XMNPU_MODELS_SOURCE = yolov8n.xmm
# The licence-plate networks: the STN's head is run by majestic on the CPU,
# beside the NPU's part of it (xmnpu-models' README). The two .json are their
# manifests, what majestic's dataset samples of them are described by;
# without them it keeps none.
XMNPU_MODELS_LPR = lpr_spotter.xmm lpr_stn.xmm lpr_stn_head.bin lpr_rec.xmm lpr_dec.bin \
	lpr_spotter.json lpr_recognizer.json
# yolov8n.json is what majestic's object-detection presets mean for the
# model, measured by the same release; majestic reads it beside the model.
XMNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(XMNPU_MODELS_LPR)
XMNPU_MODELS_LICENSE = AGPL-3.0

define XMNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(XMNPU_MODELS_DL_DIR)/,$(XMNPU_MODELS_SOURCE) $(XMNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define XMNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.xmm $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(XMNPU_MODELS_LPR))
endef

$(eval $(generic-package))

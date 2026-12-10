################################################################################
#
# nvtnpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it.
NVTNPU_MODELS_VERSION = v3
NVTNPU_MODELS_SITE = https://github.com/OpenIPC/nvtnpu-models/releases/download/$(NVTNPU_MODELS_VERSION)
NVTNPU_MODELS_SOURCE = yolov8n.nvtm
# The licence-plate networks: the STN's head is run by majestic on the CPU,
# beside the engine's part of it, and the decoder after the recognizer; the
# two .json are what dataset samples of plates are described by
# (nvtnpu-models' README).
# The lpr-* files are the named plate set lpr-world-v2 (one recognizer for
# nine countries' plates, compiled whole, and a country head), its manifest
# lpr-world-v2.json naming its files and the spotter lpr-spotter-v13b; the
# STN's head is named after the STN.
NVTNPU_MODELS_LPR = lpr-spotter-v13b.nvtm lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.nvtm lpr-world-v2-stn_head.bin lpr-world-v2-rec.nvtm \
	lpr-world-v2-dec.bin lpr-world-v2-region.bin
# What each class channel is to majestic, and the model's labels and input;
# majestic reads it beside the model.
NVTNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(NVTNPU_MODELS_LPR)
NVTNPU_MODELS_LICENSE = AGPL-3.0

define NVTNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(NVTNPU_MODELS_DL_DIR)/,$(NVTNPU_MODELS_SOURCE) $(NVTNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define NVTNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.nvtm $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(NVTNPU_MODELS_LPR))
endef

$(eval $(generic-package))

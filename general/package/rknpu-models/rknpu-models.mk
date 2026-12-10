################################################################################
#
# rknpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it, and to the RV1126
# that precompiled it (rknn-toolkit 1.7.7 precompiles on a board only).
RKNPU_MODELS_VERSION = v4
RKNPU_MODELS_SITE = https://github.com/OpenIPC/rknpu-models/releases/download/$(RKNPU_MODELS_VERSION)
# Each release's assets keep their names and change their bytes, so each
# release has a download directory of its own: a shared download cache then
# holds every release, and a build of an older firmware revision finds its own.
RKNPU_MODELS_DL_SUBDIR = rknpu-models-$(RKNPU_MODELS_VERSION)
RKNPU_MODELS_SOURCE = yolov8n.rknn
# What each class channel is to majestic, the presets' thresholds measured on
# the board, and the model's labels and input; majestic reads it beside the
# model.
# The lpr-* files are majestic's licence-plate reading (lpr.enabled): the
# named set lpr-world-v2 -- one recognizer for nine countries' plates and a
# country head -- whose manifest, lpr-world-v2.json, names its files and the
# spotter lpr-spotter-v13b. Three NPU networks; the STN's head (named after
# the STN), the decoder and the country head run on the CPU.
RKNPU_MODELS_LPR = lpr-spotter-v13b.rknn lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.rknn lpr-world-v2-stn_head.bin lpr-world-v2-rec.rknn \
	lpr-world-v2-dec.bin lpr-world-v2-region.bin
RKNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(RKNPU_MODELS_LPR)
RKNPU_MODELS_LICENSE = AGPL-3.0

define RKNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(RKNPU_MODELS_DL_DIR)/,$(RKNPU_MODELS_SOURCE) $(RKNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define RKNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.rknn $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(RKNPU_MODELS_LPR))
endef

$(eval $(generic-package))

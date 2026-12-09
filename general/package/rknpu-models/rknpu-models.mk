################################################################################
#
# rknpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it, and to the RV1126
# that precompiled it (rknn-toolkit 1.7.7 precompiles on a board only).
RKNPU_MODELS_VERSION = v1
RKNPU_MODELS_SITE = https://github.com/OpenIPC/rknpu-models/releases/download/$(RKNPU_MODELS_VERSION)
RKNPU_MODELS_SOURCE = yolov8n.rknn
# What each class channel is to majestic, the presets' thresholds measured on
# the board, and the model's labels and input; majestic reads it beside the
# model.
RKNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json
RKNPU_MODELS_LICENSE = AGPL-3.0

define RKNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(RKNPU_MODELS_DL_DIR)/,$(RKNPU_MODELS_SOURCE) $(RKNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define RKNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.rknn $(@D)/yolov8n.json
endef

$(eval $(generic-package))

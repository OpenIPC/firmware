################################################################################
#
# nvtnpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it.
NVTNPU_MODELS_VERSION = v1
NVTNPU_MODELS_SITE = https://github.com/OpenIPC/nvtnpu-models/releases/download/$(NVTNPU_MODELS_VERSION)
NVTNPU_MODELS_SOURCE = yolov8n.nvtm
# What each class channel is to majestic, and the model's labels and input;
# majestic reads it beside the model.
NVTNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json
NVTNPU_MODELS_LICENSE = AGPL-3.0

define NVTNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(NVTNPU_MODELS_DL_DIR)/,$(NVTNPU_MODELS_SOURCE) $(NVTNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define NVTNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.nvtm $(@D)/yolov8n.json
endef

$(eval $(generic-package))

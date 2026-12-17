################################################################################
#
# axnpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it. The licence-plate
# set is lpr-world-v2, a named set whose manifest, lpr-world-v2.json, names
# its files and the spotter it was made with; it is optional (Config.in), as
# the NOR images have no room for it.
AXNPU_MODELS_VERSION = v1
AXNPU_MODELS_SITE = https://github.com/OpenIPC/axnpu-models/releases/download/$(AXNPU_MODELS_VERSION)
# Each release's assets keep their names and change their bytes, so each
# release has a download directory of its own.
AXNPU_MODELS_DL_SUBDIR = axnpu-models-$(AXNPU_MODELS_VERSION)
AXNPU_MODELS_SOURCE = yolov8n.axmodel
ifeq ($(BR2_PACKAGE_AXNPU_MODELS_LPR),y)
AXNPU_MODELS_LPR = lpr-spotter-v13b.axmodel lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.axmodel lpr-world-v2-rec.axmodel lpr-world-v2-dec.bin \
	lpr-world-v2-region.bin
endif
# What each class channel is to majestic, and the model's labels and input
# size, which majestic sizes the detector's video channel from; it reads it
# beside the model.
AXNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(AXNPU_MODELS_LPR)
AXNPU_MODELS_LICENSE = AGPL-3.0

define AXNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(AXNPU_MODELS_DL_DIR)/,$(AXNPU_MODELS_SOURCE) $(AXNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define AXNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	rm -f $(TARGET_DIR)/usr/share/majestic/npu/lpr-*
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.axmodel $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(AXNPU_MODELS_LPR))
endef

$(eval $(generic-package))

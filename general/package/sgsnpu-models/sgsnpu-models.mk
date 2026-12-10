################################################################################
#
# sgsnpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it. A model is
# compiled for one IPU: infinity6c's releases are vN, infinity6e's i6e-vN
# (SGS_IPU_SDK v1.2.2), with the same file names.
ifeq ($(OPENIPC_SOC_FAMILY),infinity6e)
SGSNPU_MODELS_VERSION = i6e-v2
else
SGSNPU_MODELS_VERSION = v4
endif
SGSNPU_MODELS_SITE = https://github.com/OpenIPC/sgsnpu-models/releases/download/$(SGSNPU_MODELS_VERSION)
SGSNPU_MODELS_SOURCE = yolov8n.img
# The model's <name>.json is what majestic's object-detection presets mean
# for it, measured by the same release; majestic reads it beside the model.
# The lpr-* files are majestic's licence-plate reading (lpr.enabled): the
# named set lpr-world-v2 -- one recognizer for Russian and Soviet-era, Dutch,
# German, Belgian, French, Polish, Spanish, Italian and Chinese plates, and
# a country head -- whose manifest, lpr-world-v2.json, names its files and
# the spotter it was made with, lpr-spotter-v13b. Three IPU networks, the
# decoder and the country head majestic runs on the CPU.
SGSNPU_MODELS_LPR = lpr-spotter-v13b.img lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.img lpr-world-v2-rec.img lpr-world-v2-dec.bin lpr-world-v2-region.bin
SGSNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(SGSNPU_MODELS_LPR)
SGSNPU_MODELS_LICENSE = AGPL-3.0

define SGSNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(SGSNPU_MODELS_DL_DIR)/,$(SGSNPU_MODELS_SOURCE) $(SGSNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define SGSNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.img $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(SGSNPU_MODELS_LPR))
endef

$(eval $(generic-package))

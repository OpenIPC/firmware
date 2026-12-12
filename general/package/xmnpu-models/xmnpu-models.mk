################################################################################
#
# xmnpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it.
# The licence-plate model is a choice (Config.in): the first models, for
# Russian and Soviet-era plates, or lpr-world-v2 -- one recognizer for nine
# countries' plates and a country head, a named set whose manifest,
# lpr-world-v2.json, names its files and the spotter it was made with,
# lpr-spotter-v13b. Its recognizer is v10's, two outputs: the vendor's
# runtime mixes up outputs of one shape, so v9's six do not read on a
# GK7205V510. Each is its own release, so the version follows the choice;
# each release keeps its downloads in a directory of its own, as their
# files share names. The STN's head is run by majestic on the CPU, beside
# the NPU's part of it (xmnpu-models' README).
ifeq ($(BR2_PACKAGE_XMNPU_MODELS_LPR_WORLD),y)
XMNPU_MODELS_VERSION = v10
XMNPU_MODELS_LPR = lpr-spotter-v13b.xmm lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.xmm lpr-world-v2-stn_head.bin lpr-world-v2-rec.xmm \
	lpr-world-v2-dec.bin lpr-world-v2-region.bin
else
XMNPU_MODELS_VERSION = v8
# The two .json are their manifests, what majestic's dataset samples of
# them are described by; without them it keeps none.
XMNPU_MODELS_LPR = lpr_spotter.xmm lpr_stn.xmm lpr_stn_head.bin lpr_rec.xmm lpr_dec.bin \
	lpr_spotter.json lpr_recognizer.json
endif
XMNPU_MODELS_DL_SUBDIR = xmnpu-models-$(XMNPU_MODELS_VERSION)
XMNPU_MODELS_SITE = https://github.com/OpenIPC/xmnpu-models/releases/download/$(XMNPU_MODELS_VERSION)
XMNPU_MODELS_SOURCE = yolov8n.xmm
# yolov8n.json is what majestic's object-detection presets mean for the
# model, measured by the same release; majestic reads it beside the model.
XMNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(XMNPU_MODELS_LPR)
XMNPU_MODELS_LICENSE = AGPL-3.0

define XMNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(XMNPU_MODELS_DL_DIR)/,$(XMNPU_MODELS_SOURCE) $(XMNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define XMNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	# the networks of a choice made before (a manifest left without its
	# networks is passed over by majestic); only this NPU's, as another
	# models package may share the directory
	rm -f $(TARGET_DIR)/usr/share/majestic/npu/lpr_*.xmm $(TARGET_DIR)/usr/share/majestic/npu/lpr-*.xmm
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.xmm $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(XMNPU_MODELS_LPR))
endef

$(eval $(generic-package))

################################################################################
#
# rknpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it, and to the RV1126
# that precompiled it (rknn-toolkit 1.7.7 precompiles on a board only).
# The licence-plate model is a choice (Config.in): the first models, for
# Russian and Soviet-era plates, or lpr-world-v2 -- one recognizer for nine
# countries' plates and a country head, a named set whose manifest,
# lpr-world-v2.json, names its files and the spotter it was made with,
# lpr-spotter-v13b. The world model is larger: the NAND images take it, the
# NOR ones keep the first models unless a build chooses otherwise. Each is
# its own release, so the version follows the choice; each release keeps
# its downloads in a directory of its own, as their files share names.
ifeq ($(BR2_PACKAGE_RKNPU_MODELS_LPR_WORLD),y)
RKNPU_MODELS_VERSION = v4
RKNPU_MODELS_LPR = lpr-spotter-v13b.rknn lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.rknn lpr-world-v2-stn_head.bin lpr-world-v2-rec.rknn \
	lpr-world-v2-dec.bin lpr-world-v2-region.bin
else
RKNPU_MODELS_VERSION = v3
RKNPU_MODELS_LPR = lpr_spotter.rknn lpr_stn.rknn lpr_rec.rknn lpr_stn_head.bin \
	lpr_dec.bin lpr_spotter.json lpr_recognizer.json
endif
RKNPU_MODELS_DL_SUBDIR = rknpu-models-$(RKNPU_MODELS_VERSION)
RKNPU_MODELS_SITE = https://github.com/OpenIPC/rknpu-models/releases/download/$(RKNPU_MODELS_VERSION)
# Each release's assets keep their names and change their bytes, so each
# release has a download directory of its own: a shared download cache then
# holds every release, and a build of an older firmware revision finds its own.
RKNPU_MODELS_SOURCE = yolov8n.rknn
# What each class channel is to majestic, the presets' thresholds measured on
# the board, and the model's labels and input; majestic reads it beside the
# model.
RKNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(RKNPU_MODELS_LPR)
RKNPU_MODELS_LICENSE = AGPL-3.0

define RKNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(RKNPU_MODELS_DL_DIR)/,$(RKNPU_MODELS_SOURCE) $(RKNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define RKNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	rm -f $(TARGET_DIR)/usr/share/majestic/npu/lpr_* $(TARGET_DIR)/usr/share/majestic/npu/lpr-*
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.rknn $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(RKNPU_MODELS_LPR))
endef

$(eval $(generic-package))

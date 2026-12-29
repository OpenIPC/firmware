################################################################################
#
# sgsnpu-models
#
################################################################################

# A model is compiled for one IPU: infinity6c's releases are vN, infinity6e's
# i6e-vN (SGS_IPU_SDK v1.2.2), Ifado's ifado-vN, with the same file names. The
# first two are built and published by that repository's release workflow,
# never by hand: each asset traces to the commit and run that compiled it.
# Ifado's is compiled outside it, with a compiler that is not published; its
# release notes say from what, and how it was checked.
# The licence-plate model is a choice (Config.in): the first models, for
# Russian and Soviet-era plates, or lpr-world-v2 -- one recognizer for nine
# countries' plates and a country head, a named set whose manifest,
# lpr-world-v2.json, names its files and the spotter it was made with,
# lpr-spotter-v13b. The world model is larger: the NAND images take it, the
# NOR ones keep the first models unless a build chooses otherwise. Each is
# its own release, so the version follows the choice; each release keeps
# its downloads in a directory of its own, as their files share names.
# Ifado has the detector only: majestic reads no plates there while the
# scaler's three outputs are taken by the streams.
ifeq ($(OPENIPC_SOC_FAMILY),ifado)
SGSNPU_MODELS_VERSION = ifado-v1
SGSNPU_MODELS_LPR =
else ifeq ($(BR2_PACKAGE_SGSNPU_MODELS_LPR_WORLD),y)
ifeq ($(OPENIPC_SOC_FAMILY),infinity6e)
SGSNPU_MODELS_VERSION = i6e-v2
else
SGSNPU_MODELS_VERSION = v4
endif
SGSNPU_MODELS_LPR = lpr-spotter-v13b.img lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.img lpr-world-v2-rec.img lpr-world-v2-dec.bin lpr-world-v2-region.bin
else
ifeq ($(OPENIPC_SOC_FAMILY),infinity6e)
SGSNPU_MODELS_VERSION = i6e-v1
else
SGSNPU_MODELS_VERSION = v3
endif
SGSNPU_MODELS_LPR = lpr_spotter.img lpr_stn.img lpr_rec.img lpr_dec.bin \
	lpr_spotter.json lpr_recognizer.json
endif
SGSNPU_MODELS_DL_SUBDIR = sgsnpu-models-$(SGSNPU_MODELS_VERSION)
SGSNPU_MODELS_SITE = https://github.com/OpenIPC/sgsnpu-models/releases/download/$(SGSNPU_MODELS_VERSION)
SGSNPU_MODELS_SOURCE = yolov8n.img
# The model's <name>.json is what majestic's object-detection presets mean
# for it, measured by the same release; majestic reads it beside the model.
SGSNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(SGSNPU_MODELS_LPR)
SGSNPU_MODELS_LICENSE = AGPL-3.0

define SGSNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(SGSNPU_MODELS_DL_DIR)/,$(SGSNPU_MODELS_SOURCE) $(SGSNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define SGSNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	rm -f $(TARGET_DIR)/usr/share/majestic/npu/lpr_* $(TARGET_DIR)/usr/share/majestic/npu/lpr-*
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.img $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(SGSNPU_MODELS_LPR))
endef

$(eval $(generic-package))

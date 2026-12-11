################################################################################
#
# svpnpu-models
#
################################################################################

# One set for the family: the CV610's models (cv610-vN), which the CV608 runs
# with the same outputs. The plate networks compile to the same bytes for
# both chips, and the detector differs in 67 bytes of its schedule.
# The licence-plate model is a choice (Config.in): the first models, for
# Russian and Soviet-era plates, or lpr-world-v2 -- one recognizer for nine
# countries' plates and a country head, a named set whose manifest,
# lpr-world-v2.json, names its files and the spotter it was made with,
# lpr-spotter-v13b. The world model is larger: the NAND images take it, the
# NOR ones keep the first models unless a build chooses otherwise. Each is
# its own release, so the version follows the choice; each release keeps
# its downloads in a directory of its own, as their files share names.
ifeq ($(BR2_PACKAGE_SVPNPU_MODELS_LPR_WORLD),y)
SVPNPU_MODELS_VERSION = cv610-v2
SVPNPU_MODELS_LPR = lpr-spotter-v13b.om lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.om lpr-world-v2-rec.om lpr-world-v2-dec.bin lpr-world-v2-region.bin
else
SVPNPU_MODELS_VERSION = cv610-v1
SVPNPU_MODELS_LPR = lpr_spotter.om lpr_stn.om lpr_rec.om lpr_dec.bin \
	lpr_spotter.json lpr_recognizer.json
endif
SVPNPU_MODELS_DL_SUBDIR = svpnpu-models-$(SVPNPU_MODELS_VERSION)
SVPNPU_MODELS_SITE = https://github.com/OpenIPC/svpnpu-models/releases/download/$(SVPNPU_MODELS_VERSION)
SVPNPU_MODELS_SOURCE = yolov8n.om
SVPNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(SVPNPU_MODELS_LPR)
SVPNPU_MODELS_LICENSE = AGPL-3.0

define SVPNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(SVPNPU_MODELS_DL_DIR)/,$(SVPNPU_MODELS_SOURCE) $(SVPNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define SVPNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	rm -f $(TARGET_DIR)/usr/share/majestic/npu/lpr_* $(TARGET_DIR)/usr/share/majestic/npu/lpr-*
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.om $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(SVPNPU_MODELS_LPR))
endef

$(eval $(generic-package))

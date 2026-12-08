################################################################################
#
# svpnpu-models
#
################################################################################

# One set for the family: the CV610's models (cv610-vN), which the CV608 runs
# with the same outputs. The plate networks compile to the same bytes for
# both chips, and the detector differs in 67 bytes of its schedule.
SVPNPU_MODELS_VERSION = cv610-v1
SVPNPU_MODELS_SITE = https://github.com/OpenIPC/svpnpu-models/releases/download/$(SVPNPU_MODELS_VERSION)
SVPNPU_MODELS_SOURCE = yolov8n.om
# The two .json are the plate models' manifests, what majestic's dataset
# samples of them are described by; without them it keeps none.
SVPNPU_MODELS_LPR = lpr_spotter.om lpr_stn.om lpr_rec.om lpr_dec.bin \
	lpr_spotter.json lpr_recognizer.json
SVPNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(SVPNPU_MODELS_LPR)
SVPNPU_MODELS_LICENSE = AGPL-3.0

define SVPNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(SVPNPU_MODELS_DL_DIR)/,$(SVPNPU_MODELS_SOURCE) $(SVPNPU_MODELS_EXTRA_DOWNLOADS)) $(@D)/
endef

define SVPNPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.om $(@D)/yolov8n.json \
		$(addprefix $(@D)/,$(SVPNPU_MODELS_LPR))
endef

$(eval $(generic-package))

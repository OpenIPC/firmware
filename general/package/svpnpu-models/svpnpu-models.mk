################################################################################
#
# svpnpu-models
#
################################################################################

# One set for the family: the CV610's models (cv610-vN), which the CV608 runs
# with the same outputs. The plate networks compile to the same bytes for
# both chips, and the detector differs in 67 bytes of its schedule.
SVPNPU_MODELS_VERSION = cv610-v2
SVPNPU_MODELS_SITE = https://github.com/OpenIPC/svpnpu-models/releases/download/$(SVPNPU_MODELS_VERSION)
SVPNPU_MODELS_SOURCE = yolov8n.om
# The lpr-* files are the named plate set lpr-world-v2 (one recognizer for
# nine countries' plates, and a country head), its manifest lpr-world-v2.json
# naming its files and the spotter lpr-spotter-v13b.
SVPNPU_MODELS_LPR = lpr-spotter-v13b.om lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.om lpr-world-v2-rec.om lpr-world-v2-dec.bin lpr-world-v2-region.bin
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

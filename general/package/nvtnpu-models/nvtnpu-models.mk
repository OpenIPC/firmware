################################################################################
#
# nvtnpu-models
#
################################################################################

# Built and published by that repository's release workflow, never by hand:
# each asset traces to the commit and run that compiled it.
# The licence-plate model is a choice (Config.in): the first models, for
# Russian and Soviet-era plates, or lpr-world-v2 -- one recognizer for nine
# countries' plates and a country head, a named set whose manifest,
# lpr-world-v2.json, names its files and the spotter it was made with,
# lpr-spotter-v13b. The world model is larger: the NAND images take it, the
# NOR ones keep the first models unless a build chooses otherwise. Each is
# its own release, so the version follows the choice; each release keeps
# its downloads in a directory of its own, as their files share names.
ifeq ($(BR2_PACKAGE_NVTNPU_MODELS_LPR_WORLD),y)
NVTNPU_MODELS_VERSION = v3
NVTNPU_MODELS_LPR = lpr-spotter-v13b.nvtm lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.nvtm lpr-world-v2-stn_head.bin lpr-world-v2-rec.nvtm \
	lpr-world-v2-dec.bin lpr-world-v2-region.bin
else
NVTNPU_MODELS_VERSION = v2
NVTNPU_MODELS_LPR = lpr_spotter.nvtm lpr_stn.nvtm lpr_stn_head.bin lpr_rec.nvtm lpr_dec.bin \
	lpr_spotter.json lpr_recognizer.json
endif
NVTNPU_MODELS_DL_SUBDIR = nvtnpu-models-$(NVTNPU_MODELS_VERSION)
NVTNPU_MODELS_SITE = https://github.com/OpenIPC/nvtnpu-models/releases/download/$(NVTNPU_MODELS_VERSION)
NVTNPU_MODELS_SOURCE = yolov8n.nvtm
# The face detector (OpenCV's YuNet), for majestic's faceDetect: of a later
# release than the plates' models, and a file of its own in it.
NVTNPU_MODELS_FACE = yunet-160x160.nvtm
NVTNPU_MODELS_FACE_LICENSE = yunet-LICENSE.txt
NVTNPU_MODELS_FACE_SITE = https://github.com/OpenIPC/nvtnpu-models/releases/download/v5
# What each class channel is to majestic, and the model's labels and input;
# majestic reads it beside the model.
# majestic's (the NT9856x cameras) also: the manifest, the plates' and the
# face detector; a recorder the object detector alone, and the plates' where
# VIGIL_PLATES asks
ifeq ($(BR2_PACKAGE_NOVATEK_OSDRV_NT9856X),y)
NVTNPU_MODELS_EXTRA_DOWNLOADS = yolov8n.json $(NVTNPU_MODELS_LPR) \
	$(addprefix $(NVTNPU_MODELS_FACE_SITE)/,$(NVTNPU_MODELS_FACE) $(NVTNPU_MODELS_FACE_LICENSE))
NVTNPU_MODELS_LICENSE = AGPL-3.0, MIT (yunet-160x160)
NVTNPU_MODELS_LICENSE_FILES = $(NVTNPU_MODELS_FACE_LICENSE)
else ifeq ($(BR2_PACKAGE_NVTNPU_MODELS_VIGIL_PLATES),y)
NVTNPU_MODELS_EXTRA_DOWNLOADS = $(NVTNPU_MODELS_LPR)
endif
NVTNPU_MODELS_LICENSE ?= AGPL-3.0

define NVTNPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(NVTNPU_MODELS_DL_DIR)/,$(NVTNPU_MODELS_SOURCE) $(notdir $(NVTNPU_MODELS_EXTRA_DOWNLOADS))) $(@D)/
endef

# majestic's (the NT9856x cameras): the object detector, the plates'
# and the face detector
ifeq ($(BR2_PACKAGE_NOVATEK_OSDRV_NT9856X),y)
define NVTNPU_MODELS_INSTALL_MAJESTIC
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	rm -f $(TARGET_DIR)/usr/share/majestic/npu/lpr_* $(TARGET_DIR)/usr/share/majestic/npu/lpr-*
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(@D)/yolov8n.nvtm $(@D)/yolov8n.json \
		$(@D)/$(NVTNPU_MODELS_FACE) $(@D)/$(NVTNPU_MODELS_FACE_LICENSE) \
		$(addprefix $(@D)/,$(NVTNPU_MODELS_LPR))
endef
endif

# vigil's (NA51103 and NA51068 recorders, Alarm > Recorder events): the
# object detector, and with VIGIL_PLATES the plate model; vigil reads the latest whole set there.
# Every plate file this package can install is removed first, either way, so
# an image built again with the option off carries none from before.
NVTNPU_MODELS_LPR_ALL = lpr_spotter.nvtm lpr_stn.nvtm lpr_stn_head.bin lpr_rec.nvtm lpr_dec.bin \
	lpr_spotter.json lpr_recognizer.json \
	lpr-spotter-v13b.nvtm lpr-spotter-v13b.json lpr-world-v2.json lpr-world-v2-stn.nvtm \
	lpr-world-v2-stn_head.bin lpr-world-v2-rec.nvtm lpr-world-v2-dec.bin lpr-world-v2-region.bin
ifeq ($(BR2_PACKAGE_VIGIL),y)
ifeq ($(BR2_PACKAGE_NVTNPU_MODELS_VIGIL_PLATES),y)
define NVTNPU_MODELS_INSTALL_VIGIL_PLATES
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/vigil/models $(addprefix $(@D)/,$(NVTNPU_MODELS_LPR))
endef
endif
define NVTNPU_MODELS_INSTALL_VIGIL
	$(INSTALL) -m 644 -D $(@D)/yolov8n.nvtm $(TARGET_DIR)/usr/share/vigil/models/yolov8n.nvtm
	rm -f $(addprefix $(TARGET_DIR)/usr/share/vigil/models/,$(NVTNPU_MODELS_LPR_ALL))
	$(NVTNPU_MODELS_INSTALL_VIGIL_PLATES)
endef
endif

define NVTNPU_MODELS_INSTALL_TARGET_CMDS
	$(NVTNPU_MODELS_INSTALL_MAJESTIC)
	$(NVTNPU_MODELS_INSTALL_VIGIL)
endef

$(eval $(generic-package))

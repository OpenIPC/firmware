################################################################################
#
# xmdpu-models
#
################################################################################

# Xiongmai's person detector for the V200 series' CNN accelerator, as the
# vendor ships it. Where it is from:
#   - the stock firmware of an XM530V200 camera (its U-Boot prints
#     "XM530V200WX1"): U-Boot 2014.04 built 2022-12-07, Linux 3.10.103+ #21
#     built 2023-04-10, application squashfs built 2023-06-19;
#   - its /bin/pd_s_d1_xmdpu1_0.dpu, loaded by the vendor application
#     (Sofia) for its human detection;
#   - header: magic XMV1, model "Person" version 1.0, made by the vendor's
#     DPU compiler 1.6.14; sha256
#     59bbd352331828b70cd3f0f0593bf55eaa4b08acecee82c859960f868e16b0fb.
# It cannot be rebuilt: Xiongmai publishes neither the network's source nor
# the compiler. It is replaced only by a newer vendor build, recorded the
# same way, or by an open model once one can be compiled for this
# accelerator.
# The .json beside it is majestic's description of the model: its one class
# and the vendor library's three thresholds as majestic's presets.
# The licence-plate model is a choice (Config.in), none by default: the
# first models, for Russian and Soviet-era plates, or lpr-world-v2 -- one
# recognizer for nine countries' plates and a country head, a named set
# whose manifest, lpr-world-v2.json, names its files and the spotter it was
# made with, lpr-spotter-v13b. Both are OpenIPC/xmdpu-models releases, built
# and published by that repository's release workflow, never by hand; they
# are what this package downloads. The vendor's detector is installed from
# files/ beside this file.
ifeq ($(BR2_PACKAGE_XMDPU_MODELS_LPR_WORLD),y)
XMDPU_MODELS_VERSION = v2
XMDPU_MODELS_LPR = lpr-spotter-v13b.dpu lpr-spotter-v13b.json lpr-world-v2.json \
	lpr-world-v2-stn.dpu lpr-world-v2-stn_head.bin lpr-world-v2-rec.dpu \
	lpr-world-v2-dec.bin lpr-world-v2-region.bin
else ifeq ($(BR2_PACKAGE_XMDPU_MODELS_LPR_RU),y)
XMDPU_MODELS_VERSION = v1
XMDPU_MODELS_LPR = lpr_spotter.dpu lpr_stn.dpu lpr_stn_head.bin lpr_rec.dpu lpr_dec.bin \
	lpr_spotter.json lpr_recognizer.json
else
XMDPU_MODELS_VERSION = 1
endif
XMDPU_MODELS_LICENSE = PROPRIETARY
ifneq ($(XMDPU_MODELS_LPR),)
XMDPU_MODELS_DL_SUBDIR = xmdpu-models-$(XMDPU_MODELS_VERSION)
XMDPU_MODELS_SITE = https://github.com/OpenIPC/xmdpu-models/releases/download/$(XMDPU_MODELS_VERSION)
XMDPU_MODELS_SOURCE = $(firstword $(XMDPU_MODELS_LPR))
XMDPU_MODELS_EXTRA_DOWNLOADS = $(wordlist 2,$(words $(XMDPU_MODELS_LPR)),$(XMDPU_MODELS_LPR))
XMDPU_MODELS_LICENSE += , AGPL-3.0 (licence-plate models)

define XMDPU_MODELS_EXTRACT_CMDS
	cp $(addprefix $(XMDPU_MODELS_DL_DIR)/,$(XMDPU_MODELS_LPR)) $(@D)/
endef
else
XMDPU_MODELS_SOURCE =
endif

define XMDPU_MODELS_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/majestic/npu
	# the networks of a choice made before (a manifest left without its
	# networks is passed over by majestic); only this NPU's, as another
	# models package may share the directory
	rm -f $(TARGET_DIR)/usr/share/majestic/npu/lpr_*.dpu $(TARGET_DIR)/usr/share/majestic/npu/lpr-*.dpu
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/majestic/npu \
		$(XMDPU_MODELS_PKGDIR)/files/pd_s_d1_xmdpu1_0.dpu \
		$(XMDPU_MODELS_PKGDIR)/files/pd_s_d1_xmdpu1_0.json \
		$(addprefix $(@D)/,$(XMDPU_MODELS_LPR))
endef

$(eval $(generic-package))

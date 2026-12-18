################################################################################
#
# sigmastar-osdrv-infinity6e
#
################################################################################

SIGMASTAR_OSDRV_INFINITY6E_VERSION =
SIGMASTAR_OSDRV_INFINITY6E_SITE =
SIGMASTAR_OSDRV_INFINITY6E_LICENSE = MIT
SIGMASTAR_OSDRV_INFINITY6E_LICENSE_FILES = LICENSE

define SIGMASTAR_OSDRV_INFINITY6E_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/4.9.84/sigmastar
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/4.9.84/sigmastar $(SIGMASTAR_OSDRV_INFINITY6E_PKGDIR)/files/kmod/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/firmware
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/firmware $(SIGMASTAR_OSDRV_INFINITY6E_PKGDIR)/files/sensor/firmware/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(SIGMASTAR_OSDRV_INFINITY6E_PKGDIR)/files/sensor/configs/$(if $(OPENIPC_SNS_MODEL),$(OPENIPC_SNS_MODEL),*).bin

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	# load_sigmastar alone. files/script/zoom.sh is one camera's lens board on
	# ttyS2, written behind majestic's back, and signals majestic with SIGUSR1,
	# which never applied its crops (best_practices.md). Nothing calls it; a
	# camera with that lens takes it from its builder profile (#3286).
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(SIGMASTAR_OSDRV_INFINITY6E_PKGDIR)/files/script/load_sigmastar
endef

# The IPU (NPU) runs a firmware of its own, which mi_ipu.ko boots when majestic
# opens the device: SGS_IPU_SDK v1.2.2's, the toolchain the sgsnpu-models
# for this family are compiled with. Only an image that carries those models
# has a use for either, and load_sigmastar loads mi_ipu.ko only beside the
# firmware. mi_ipu.ko is the vendor's build from the same drop as files/kmod
# (its version string, like mi_sys.ko's and mi_venc.ko's: project_commit
# ceb04c4, sdk_commit dc99390, built 2022-06-07), which this package carried
# in files/kmod until 14a9b7107.
ifeq ($(BR2_PACKAGE_SGSNPU_MODELS),y)
define SIGMASTAR_OSDRV_INFINITY6E_INSTALL_IPU
	$(INSTALL) -m 644 -D $(SIGMASTAR_OSDRV_INFINITY6E_PKGDIR)/files/ipu/mi_ipu.ko \
		$(TARGET_DIR)/lib/modules/4.9.84/sigmastar/mi_ipu.ko
	$(INSTALL) -m 644 -D $(SIGMASTAR_OSDRV_INFINITY6E_PKGDIR)/files/ipu/ipu_firmware.bin \
		$(TARGET_DIR)/etc/firmware/ipu_firmware.bin
endef
SIGMASTAR_OSDRV_INFINITY6E_POST_INSTALL_TARGET_HOOKS += SIGMASTAR_OSDRV_INFINITY6E_INSTALL_IPU
endif

define SIGMASTAR_OSDRV_INFINITY6E_LIBRARIES
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(SIGMASTAR_OSDRV_INFINITY6E_PKGDIR)/files/lib/*
endef

# majestic links none of these, so its images skip them; another streamer
# needs them. Installed at target-finalize rather than in this package's
# install step, because finalize re-runs on every build: turning majestic off
# in an existing build reinstalls nothing here, and an install-step gate left
# that image with no SDK libraries at all (#2607 fixed the same kind of
# gate in goke-osdrv-gk7205v500).
ifneq ($(BR2_PACKAGE_MAJESTIC),y)
SIGMASTAR_OSDRV_INFINITY6E_TARGET_FINALIZE_HOOKS += SIGMASTAR_OSDRV_INFINITY6E_LIBRARIES
endif

$(eval $(generic-package))

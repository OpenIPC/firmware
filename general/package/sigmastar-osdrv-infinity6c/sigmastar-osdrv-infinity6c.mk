################################################################################
#
# sigmastar-osdrv-infinity6c
#
################################################################################

SIGMASTAR_OSDRV_INFINITY6C_VERSION =
SIGMASTAR_OSDRV_INFINITY6C_SITE =
SIGMASTAR_OSDRV_INFINITY6C_LICENSE = MIT
SIGMASTAR_OSDRV_INFINITY6C_LICENSE_FILES = LICENSE

SIGMASTAR_OSDRV_INFINITY6C_BINS = $(wildcard $(SIGMASTAR_OSDRV_INFINITY6C_PKGDIR)/files/sensor/configs/$(if $(OPENIPC_SNS_MODEL),$(OPENIPC_SNS_MODEL),*).bin)

# Text tuning majestic lays over a bin after loading it: <sensor>.ini always,
# <sensor>_hdr.ini when the sensor runs HDR (isp.wdrMode), <sensor>_night.ini
# last while the night picture is grey. A sensor with no bin is tuned from
# <sensor>.ini alone (sc450ai); one with neither fails the install, or a
# misspelled sensor would build an image with no tuning.
# Only the selected sensor's, as with the bins; most sensors have none.
SIGMASTAR_OSDRV_INFINITY6C_PROFILES = $(wildcard $(addprefix \
	$(SIGMASTAR_OSDRV_INFINITY6C_PKGDIR)/files/sensor/configs/, \
	$(if $(OPENIPC_SNS_MODEL),$(OPENIPC_SNS_MODEL).ini $(OPENIPC_SNS_MODEL)_hdr.ini $(OPENIPC_SNS_MODEL)_night.ini,*.ini)))

define SIGMASTAR_OSDRV_INFINITY6C_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/5.10.61/sigmastar
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/5.10.61/sigmastar $(SIGMASTAR_OSDRV_INFINITY6C_PKGDIR)/files/kmod/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/firmware
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/firmware $(SIGMASTAR_OSDRV_INFINITY6C_PKGDIR)/files/sensor/firmware/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	$(if $(SIGMASTAR_OSDRV_INFINITY6C_BINS)$(filter %/$(OPENIPC_SNS_MODEL).ini,$(SIGMASTAR_OSDRV_INFINITY6C_PROFILES)),,\
		@echo "No tuning for sensor $(OPENIPC_SNS_MODEL) in files/sensor/configs" >&2; exit 1)
	$(if $(SIGMASTAR_OSDRV_INFINITY6C_BINS),$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(SIGMASTAR_OSDRV_INFINITY6C_BINS))
	$(if $(SIGMASTAR_OSDRV_INFINITY6C_PROFILES),$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(SIGMASTAR_OSDRV_INFINITY6C_PROFILES))

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(SIGMASTAR_OSDRV_INFINITY6C_PKGDIR)/files/script/*
endef

define SIGMASTAR_OSDRV_INFINITY6C_LIBRARIES
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(SIGMASTAR_OSDRV_INFINITY6C_PKGDIR)/files/lib/*
endef

# majestic links none of these, so its images skip them; another streamer
# needs them. Installed at target-finalize rather than in this package's
# install step, because finalize re-runs on every build: turning majestic off
# in an existing build reinstalls nothing here, and an install-step gate left
# that image with no SDK libraries at all (#2607 fixed the same kind of
# gate in goke-osdrv-gk7205v500).
ifneq ($(BR2_PACKAGE_MAJESTIC),y)
SIGMASTAR_OSDRV_INFINITY6C_TARGET_FINALIZE_HOOKS += SIGMASTAR_OSDRV_INFINITY6C_LIBRARIES
endif

$(eval $(generic-package))

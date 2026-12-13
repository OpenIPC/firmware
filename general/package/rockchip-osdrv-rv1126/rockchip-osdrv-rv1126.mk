################################################################################
#
# rockchip-osdrv-rv1126
#
################################################################################

ROCKCHIP_OSDRV_RV1126_VERSION =
ROCKCHIP_OSDRV_RV1126_SITE =
# Vendor binaries (rockit, rkaiq, MPP, RGA) with no licence grant of their
# own, and the stock firmware's copies of libasound and libv4l (LGPL) and
# libdrm (MIT).
ROCKCHIP_OSDRV_RV1126_LICENSE = PROPRIETARY, LGPL-2.1+, MIT

# librockit.so is Rockchip's published RV1126 rockit (2021-12-09); librkaiq.so
# (v1.0x67.3), librockchip_mpp, librga, libdrm, libasound and libv4l come from
# an MBK-IP4510A's stock firmware, the versions its 4.19 kernel runs with.
# There is no source to rebuild them from: they are the vendor's binaries,
# like every osdrv package's.
#
# IQ files, which rkaiq picks by the devicetree's module and lens names:
# imx335_MTV4-IR-E-P_40IRC-4MP-F16 from that camera (rv1109_emmc_ultimate);
# imx307_MTV4-IR-E-P_40IRC-4MP-F16 (the Longse RV1109 IMX307 board),
# imx378_A12N01B_48IRC-12M-F18 and gc4c33_PCORW0009A_40IRC-4M (the AI-camera
# devicetree rv1126_lite used to build) and imx415_YT10092_IR0147-28IRC-8M-F20
# (rv1126_ultimate's 38x38 SPI NAND board, e.g. the Ebaina EB-RV1126-BC-191) from
# Rockchip's camera_engine_rkaiq v1.0x67.3 iqfiles/; and from the same
# iqfiles/, for the other sensors the 38x38 SPI NAND devicetrees detect,
# gc2053_CMK-OT1726-PG1_29IR-2MP-F25, gc2093_YT-RV1109-2-V1_40IR-2MP-F20,
# imx347_JSD3425-C1_40IRC, os04a10_CMK-OT1607-FV1_M12-40IRC-4MP-F16 and
# ov4689_JSD3425-C1_JSD3425-C1-36IRC-4M-F20 (one module each).
# Each is also installed as <sensor>_OPENIPC_DEFAULT.xml, the name a
# devicetree that detects its sensor at boot gives rkaiq.
# rockit dlopen()s librga.so and libv4l2.so by those unversioned names, so
# both links are installed: without librga.so the encoder crashes at start,
# without libv4l2.so the capture fails.
# Each IQ file is about 2 MB, and rv1109_emmc_ultimate's root is a fixed 32M
# ext4 that they do not all fit in beside the rest. A defconfig that names
# its sensor (BR2_OPENIPC_SNS_MODEL) gets that sensor's file only; one that
# does not gets them all.
ROCKCHIP_OSDRV_RV1126_SENSOR = $(call LOWERCASE,$(OPENIPC_SNS_MODEL))
ROCKCHIP_OSDRV_RV1126_IQ = $(ROCKCHIP_OSDRV_RV1126_PKGDIR)/files/sensors/$(if $(ROCKCHIP_OSDRV_RV1126_SENSOR),$(ROCKCHIP_OSDRV_RV1126_SENSOR)_)*.xml

define ROCKCHIP_OSDRV_RV1126_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(ROCKCHIP_OSDRV_RV1126_IQ)
	# One IQ file per sensor under OpenIPC's module and lens names: a
	# devicetree whose camera node fits whichever sensor is found
	# (rv1109-38-v10-spi-nand) names them OPENIPC/DEFAULT, and rkaiq looks
	# for <sensor>_OPENIPC_DEFAULT.xml
	# for the files this build installs, not whatever an earlier build
	# left in the target; one per sensor, or the build stops: a second
	# module for the same sensor needs a decision about which is the default
	rm -f $(TARGET_DIR)/etc/sensors/*_OPENIPC_DEFAULT.xml
	for f in $(ROCKCHIP_OSDRV_RV1126_IQ); do \
		b=$$(basename $$f); \
		l=$(TARGET_DIR)/etc/sensors/$${b%%_*}_OPENIPC_DEFAULT.xml; \
		if [ -e $$l ]; then \
			echo "rockchip-osdrv-rv1126: $$b and $$(readlink $$l) are both $${b%%_*}'s IQ" >&2; \
			exit 1; \
		fi; \
		ln -s $$b $$l; \
	done

	# S70vendor's load_rockchip: the NPU's driver when rockchip-rknpu is in
	# the image, nothing otherwise.
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(ROCKCHIP_OSDRV_RV1126_PKGDIR)/files/script/load_rockchip

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(ROCKCHIP_OSDRV_RV1126_PKGDIR)/files/lib/*
	ln -sf librga.so.2 $(TARGET_DIR)/usr/lib/librga.so
	ln -sf libv4l2.so.0 $(TARGET_DIR)/usr/lib/libv4l2.so
endef

$(eval $(generic-package))

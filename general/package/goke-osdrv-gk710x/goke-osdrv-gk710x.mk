################################################################################
#
# goke-osdrv-gk710x
#
################################################################################

GOKE_OSDRV_GK710X_VERSION =
GOKE_OSDRV_GK710X_SITE =
GOKE_OSDRV_GK710X_LICENSE = MIT
GOKE_OSDRV_GK710X_LICENSE_FILES = LICENSE

ifeq ($(OPENIPC_SOC_MODEL),gk7102)
	GOKE_OSDRV_GK710X_FIRMWARE = gk_fw_710x.bin
else ifeq ($(OPENIPC_SOC_MODEL),gk7102s)
	GOKE_OSDRV_GK710X_FIRMWARE = gk_fw_710xs.bin
endif

# GK7102C-A takes the GK710X Linux SDK v2.1.0 set in files/sdk-v2.1.0:
# media.ko r17085 and its sensor module, libadi R17041 and the imageC
# libimage, which the SDK builds for GK7102C instead of image/. The hal
# module is the vendor GK7102C-A one, see below. The SDK's
# libadi loads one DSP firmware, /lib/firmware/gk_fw.bin, and refuses one
# made for another die. The modules need the kernel to export
# gk_set_sensor_gpio and get_logo_{virt,pitch,size}. jxf37.bin and
# jxf37_hw.bin in files/sensor/config are already v2.1.0 files. The source
# and the sha256 of every file are in files/sdk-v2.1.0/README.md.
GOKE_OSDRV_GK710X_SDK21 = $(GOKE_OSDRV_GK710X_PKGDIR)/files/sdk-v2.1.0

# kmod/hal.ko must stay the vendor GK7102C-A module (upstream #3207). The
# SDK's own hal.ko (sha256 d12a493f…) reads GPIO39/40 in HAL_DSP_GetChipId
# and answers chip id 5 (GK7102C) unless both pins strap high; on the
# 393-2M-4G they do not. libadi then refuses gk_fw_7102c_a.bin (fw 7114
# only matches GK7102C-A, id 7, or id 9) and majestic dies with
# "chip and firmware not match" (-19015). The vendor module ignores the
# strap pins and answers 7. The same behaviour can be patched into the SDK
# blob with two instructions: at offset 0xd3c `34 30 9f e5` -> `44 30 9f e5`
# (ldr r3, [pc, #52] -> [pc, #68]) and at offset 0xd44 `05 00 a0 e3` ->
# `07 00 a0 e3` (mov r0, #5 -> #7, the chip id). The module's sha256 is
# checked where the package installs it, in GOKE_OSDRV_GK710X_INSTALL_KMOD
# below, so a mismatched blob fails only the image build that would ship
# it; kernel-only builds still parse and run.
ifeq ($(OPENIPC_SOC_MODEL),gk7102ca)
GOKE_OSDRV_GK710X_HAL_SHA256 = fc3326118dda2f6f6e6ef123d3f33894bfa0a7b8a6301e715b925798f1bf976e
endif

define GOKE_OSDRV_GK710X_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	# $(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/config/*.bin
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/config/sc1135.bin
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/config/gc1034.bin
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/config/jxf37.bin
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/config/jxf37_hw.bin

	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/firmware
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke
	$(GOKE_OSDRV_GK710X_INSTALL_MEDIA)

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(GOKE_OSDRV_GK710X_PKGDIR)/files/script/load*
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(GOKE_OSDRV_GK710X_PKGDIR)/files/script/ircut_demo

	# $(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
endef

ifeq ($(OPENIPC_SOC_MODEL),gk7102ca)
ifeq ($(BR2_PACKAGE_GOKE_OPENSDK),y)
# goke-opensdk installs its own hal.ko, hw_crypto.ko and media.ko: the
# vendor's media.ko wants 1 MiB in one piece to load the DSP firmware, which
# 36 MiB of memory often does not have by the time the streamer starts (#3468).
# That hal.ko loads the firmware, and has to be told the key of it. The key is
# the vendor's: eight bytes of media.ko, at a place only this build has them.
GOKE_OSDRV_GK710X_MEDIA_SHA256 = a7a7e6daeb73905fb773ed268f15465183d70dd88d61b5c099e8d40d5961bee5

define GOKE_OSDRV_GK710X_INSTALL_KMOD
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke $(addprefix $(GOKE_OSDRV_GK710X_SDK21)/kmod/,audio.ko i2s.ko sensor.ko)
	echo "$(GOKE_OSDRV_GK710X_MEDIA_SHA256)  $(GOKE_OSDRV_GK710X_SDK21)/kmod/media.ko" | sha256sum -c -
	dd if=$(GOKE_OSDRV_GK710X_SDK21)/kmod/media.ko bs=4 skip=21361 count=2 2>/dev/null | \
		od -An -v -tx1 | tr -d ' ' > $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke/fw_key
	grep -qxE '[0-9a-f]{16}' $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke/fw_key
endef
else
define GOKE_OSDRV_GK710X_INSTALL_KMOD
	# The sha256 guard lives here, at install time, and not at parse time:
	# a wrong hal.ko must fail the package that would ship it, not every
	# kernel-only build of the tree (Qodo).
	hal_want=$(GOKE_OSDRV_GK710X_HAL_SHA256); \
	hal_got=$$(sha256sum "$(GOKE_OSDRV_GK710X_SDK21)/kmod/hal.ko" 2>/dev/null | cut -d ' ' -f1); \
	if [ "$$hal_got" != "$$hal_want" ]; then \
		echo "goke-osdrv-gk710x: files/sdk-v2.1.0/kmod/hal.ko must be the vendor module that answers GK7102C-A, sha256 $$hal_want (got '$${hal_got:-none}')" >&2; \
		echo "The SDK build (d12a493f…) answers chip id 5 via GPIO39/40 on the 393-2M-4G, and libadi then refuses gk_fw.bin with" >&2; \
		echo "'chip and firmware not match' (-19015): no video. Restore the vendor hal.ko (upstream #3207, provenance in" >&2; \
		echo "files/sdk-v2.1.0/README.md) or patch the SDK blob in place:" >&2; \
		echo "  offset 0xd3c: 34 30 9f e5 -> 44 30 9f e5   (ldr r3, [pc, #52] -> [pc, #68])" >&2; \
		echo "  offset 0xd44: 05 00 a0 e3 -> 07 00 a0 e3   (mov r0, #5 -> #7: answer GK7102C-A)" >&2; \
		exit 1; \
	fi
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke $(GOKE_OSDRV_GK710X_SDK21)/kmod/*.ko
endef
endif

define GOKE_OSDRV_GK710X_INSTALL_MEDIA
	# ISP parameters libimage loads from /etc/sensors; without them it
	# fails with "no ISP parameters for sensor jxf37" (-8015).
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_SDK21)/sensor_params/color_matrix.bin $(GOKE_OSDRV_GK710X_SDK21)/sensor_params/color_reg.bin $(GOKE_OSDRV_GK710X_SDK21)/sensor_params/lens_shading.bin
	$(INSTALL) -m 644 $(GOKE_OSDRV_GK710X_SDK21)/fw/gk_fw_7102c_a.bin $(TARGET_DIR)/lib/firmware/gk_fw.bin
	$(GOKE_OSDRV_GK710X_INSTALL_KMOD)
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke $(GOKE_OSDRV_GK710X_SDK21)/sensor/*.ko
	# OV9732 (#3255): the sensor.ko table and the imageC ISP parameters of
	# the same SDK; there is no ov9732_ex.ko, sensor.ko drives it alone.
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_SDK21)/sensor/ov9732.bin
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_SDK21)/sensor/ov9732_hw.bin
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_SDK21)/sensor/gc2033.bin $(GOKE_OSDRV_GK710X_SDK21)/sensor/gc2033_hw.bin
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/config/mis2003.bin $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/config/mis2003_hw.bin
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/config/gc2053.bin $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/config/gc2053_hw.bin
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib/ $(GOKE_OSDRV_GK710X_SDK21)/lib/*.so
endef
else
define GOKE_OSDRV_GK710X_INSTALL_MEDIA
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/firmware $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/fw/$(GOKE_OSDRV_GK710X_FIRMWARE)
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke $(GOKE_OSDRV_GK710X_PKGDIR)/files/kmod/*.ko
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke $(GOKE_OSDRV_GK710X_PKGDIR)/files/sensor/*.ko
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib/ $(GOKE_OSDRV_GK710X_PKGDIR)/files/lib/*.so
endef
endif

$(eval $(generic-package))

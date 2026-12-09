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
# media.ko r17085 and its hal/sensor modules, libadi R17041 and the imageC
# libimage, which the SDK builds for GK7102C instead of image/. The SDK's
# libadi loads one DSP firmware, /lib/firmware/gk_fw.bin, and refuses one
# made for another die. The modules need the kernel to export
# gk_set_sensor_gpio and get_logo_{virt,pitch,size}. jxf37.bin and
# jxf37_hw.bin in files/sensor/config are already v2.1.0 files. The source
# and the sha256 of every file are in files/sdk-v2.1.0/README.md.
GOKE_OSDRV_GK710X_SDK21 = $(GOKE_OSDRV_GK710X_PKGDIR)/files/sdk-v2.1.0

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
define GOKE_OSDRV_GK710X_INSTALL_MEDIA
	$(INSTALL) -m 644 $(GOKE_OSDRV_GK710X_SDK21)/fw/gk_fw_7102c_a.bin $(TARGET_DIR)/lib/firmware/gk_fw.bin
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke $(GOKE_OSDRV_GK710X_SDK21)/kmod/*.ko
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.4.43-Goke/goke $(GOKE_OSDRV_GK710X_SDK21)/sensor/*.ko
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

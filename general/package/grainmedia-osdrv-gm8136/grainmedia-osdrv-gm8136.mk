################################################################################
#
# grainmedia-osdrv-gm8136
#
################################################################################

GRAINMEDIA_OSDRV_GM8136_VERSION =
GRAINMEDIA_OSDRV_GM8136_SITE =
GRAINMEDIA_OSDRV_GM8136_LICENSE = MIT
GRAINMEDIA_OSDRV_GM8136_LICENSE_FILES = LICENSE

# The vendor's audio_drv.ko crashes the kernel and there is no source for it:
# kmod-src says what is wrong and relinks it with a small helper.
define GRAINMEDIA_OSDRV_GM8136_BUILD_CMDS
	$(TARGET_CC) -marm -march=armv5te -Os -ffreestanding -fno-pic \
		-fno-stack-protector -fno-asynchronous-unwind-tables \
		-c $(GRAINMEDIA_OSDRV_GM8136_PKGDIR)/files/kmod-src/audio_drv_stop.c -o $(@D)/stop.o
	$(TARGET_OBJCOPY) --globalize-symbol=process_driver_stop \
		$(GRAINMEDIA_OSDRV_GM8136_PKGDIR)/files/kmod/audio_drv.ko $(@D)/in.ko
	python3 $(GRAINMEDIA_OSDRV_GM8136_PKGDIR)/files/kmod-src/audio_drv_fix.py \
		$(@D)/in.ko $(@D)/audio_drv.ko $(TARGET_CROSS) $(@D)/stop.o
endef

define GRAINMEDIA_OSDRV_GM8136_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensors $(GRAINMEDIA_OSDRV_GM8136_PKGDIR)/files/sensor/config/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/3.3.0/grainmedia
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.3.0/grainmedia $(GRAINMEDIA_OSDRV_GM8136_PKGDIR)/files/kmod/*.ko
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/3.3.0/grainmedia $(@D)/audio_drv.ko

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(GRAINMEDIA_OSDRV_GM8136_PKGDIR)/files/script/load*
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(GRAINMEDIA_OSDRV_GM8136_PKGDIR)/files/sample/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	#$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib/sensors $(GRAINMEDIA_OSDRV_GM8136_PKGDIR)/files/sensor/*.so

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib/ $(GRAINMEDIA_OSDRV_GM8136_PKGDIR)/files/lib/*.so
endef

# Kept in the tree, left out of the image: load_grainmedia never inserts the
# LCD controller (flcd200-*), PWM timer or power monitor drivers, and nothing
# runs the SDK's sample encoders; majestic encodes. About 320 KB of squashfs on
# gm8135_lite, which sat at its 5120 KB cap. A target-finalize hook on the
# merged $(TARGET_DIR), as hisilicon-opensdk prunes cv6xx lite, so an output
# directory built before this still loses them; depmod runs again after.
define GRAINMEDIA_OSDRV_GM8136_PRUNE
	rm -f $(addprefix $(TARGET_DIR)/lib/modules/3.3.0/grainmedia/, \
		flcd200-common.ko flcd200-pip.ko ftpwmtmr010.ko pmonitor.ko)
	rm -f $(TARGET_DIR)/usr/bin/encode_with_osd_v1 $(TARGET_DIR)/usr/bin/encode_with_snapshot
	$(LINUX_RUN_DEPMOD)
endef
GRAINMEDIA_OSDRV_GM8136_TARGET_FINALIZE_HOOKS += GRAINMEDIA_OSDRV_GM8136_PRUNE

$(eval $(generic-package))

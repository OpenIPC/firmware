################################################################################
#
# hisilicon-osdrv-hi3536v100
#
################################################################################

HISILICON_OSDRV_HI3536V100_VERSION =
HISILICON_OSDRV_HI3536V100_SITE =
HISILICON_OSDRV_HI3536V100_LICENSE = MIT
HISILICON_OSDRV_HI3536V100_LICENSE_FILES = LICENSE

# Hi3536_SDK_V2.0.2.0, single-CPU set (mpp_single): the A17 runs Linux and
# the MPP alone, the A7 is not started. The closed MPP modules are the SDK's
# own .ko, built for its 3.10.0_hi3536 kernel, which is the kernel this
# family runs (OpenIPC/linux hisilicon-hi3536v100), so they load as they are,
# as on hi3520dv200. hisilicon-opensdk builds what they import from (mmz,
# hi_media, hiuser) and the other drivers with source. The libraries are from
# the same release, so libmpi and the modules agree on every ioctl.
HISILICON_OSDRV_HI3536V100_KMOD_DST = $(TARGET_DIR)/lib/modules/3.10.0_hi3536/hisilicon

define HISILICON_OSDRV_HI3536V100_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OSDRV_HI3536V100_KMOD_DST)
	$(INSTALL) -m 644 -t $(HISILICON_OSDRV_HI3536V100_KMOD_DST) \
		$(HISILICON_OSDRV_HI3536V100_PKGDIR)/files/kmod/*.ko

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(HISILICON_OSDRV_HI3536V100_PKGDIR)/files/lib/*

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(HISILICON_OSDRV_HI3536V100_PKGDIR)/files/script/*
endef

$(eval $(generic-package))

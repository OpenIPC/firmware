################################################################################
#
# xiongmai-opensdk-dvr
#
################################################################################

XIONGMAI_OPENSDK_DVR_SITE = $(call github,openipc,openxiongmai,$(XIONGMAI_OPENSDK_DVR_VERSION))
XIONGMAI_OPENSDK_DVR_VERSION = f809a4028168b51f865cb652237cf2b7d93437bb

XIONGMAI_OPENSDK_DVR_LICENSE = GPL-2.0 (open_mmz, open_sys, open_log, open_ddr, open_i2c, open_dma, open_vb, open_vi, open_vpss_isp, open_vpss, open_vo, open_rgn, open_venc, open_hevc, open_jpeg, open_vdec, open_i2s, open_acodec, open_rtc, open_xm_ir, open_at24c, open_vga_i2c, open_xm_usb0, open_var kernel modules), GPL-2.0+ (open_h265d, open_h265e kernel modules), GPL-2.0+ or BSD-3-Clause (open_dwc2 kernel module)
XIONGMAI_OPENSDK_DVR_LICENSE_FILES = LICENSE

# Each chip's modules, in the variants openxiongmai's CI builds and its
# drivers' READMEs describe testing against the vendor's under the vendor
# DVR application. Only this image's chip is built.
XIONGMAI_OPENSDK_DVR_MODULE_SUBDIRS = drivers/xm_mmz drivers/xm_v200_sys \
	drivers/xm_v200_log drivers/xm_v200_ddr drivers/xm_v200_i2c \
	drivers/xm_dvr_vb drivers/xm_dvr_vi drivers/xm_dvr_vpss_isp \
	drivers/xm_dvr_vpss drivers/xm_dvr_vo drivers/xm_v200_rgn \
	drivers/xm_v200_venc drivers/xm_v200_vdec drivers/xm_dvr_h265d \
	drivers/xm_dvr_i2s drivers/xm_v200_rtc drivers/xm_dvr_ir \
	drivers/xm_dvr_at24c drivers/dwc2 drivers/xm_v200_usb0

ifneq ($(filter xm8520d xm8536d,$(OPENIPC_SOC_MODEL)),)
# The XM8536D NVR's vendor drivers take the XM8520D's ioctls and base
# addresses (VI 0x30000000, VO 0x31000000, VPSS 0x33000000, var 0x36000000,
# h265d 0x21100000), so it gets the XM8520D's variants.
# Both: the XM530's audio codec and the rotator (loaded on the XM8536D only,
# as its vendor loader does).
XIONGMAI_OPENSDK_DVR_MODULE_SUBDIRS += drivers/xm_v200_acodec drivers/xm_v200_var
ifeq ($(OPENIPC_SOC_MODEL),xm8520d)
# its own H.265 encoder (a VC8000E) and the I2C bus by its VGA output; the
# XM8536D's vendor loader loads neither
XIONGMAI_OPENSDK_DVR_MODULE_SUBDIRS += drivers/xm_dvr_h265e drivers/xm_dvr_vga_i2c
endif
XIONGMAI_OPENSDK_DVR_MODULE_MAKE_OPTS = MMZ_ALLOCATOR=list \
	DDR_CHIP=xm8520d I2C_CHIP=xm8520d RTC_CHIP=xm8520d USB0_CHIP=xm8520d \
	VDEC_CHIP=xm8520d VENC_LAYOUT=xm8520d RGN_CHIP=xm8520d \
	VI_CHIP=xm8520d VPSS_ISP_CHIP=xm8520d VPSS_CHIP=xm8520d VO_CHIP=xm8520d \
	H265D_CHIP=xm8520d I2S_CHIP=xm8520d VAR_CHIP=xm8520d ACODEC_CHIP=xm530
ifeq ($(OPENIPC_SOC_MODEL),xm8536d)
# the XM8536D's own builds of its display, VI (a stub), I2C and audio
XIONGMAI_OPENSDK_DVR_MODULE_MAKE_OPTS := $(subst VO_CHIP=xm8520d,VO_CHIP=xm8536d,\
	$(subst VI_CHIP=xm8520d,VI_CHIP=xm8536d,\
	$(subst I2C_CHIP=xm8520d,I2C_CHIP=xm8536d,\
	$(subst I2S_CHIP=xm8520d,I2S_CHIP=xm8536d,$(XIONGMAI_OPENSDK_DVR_MODULE_MAKE_OPTS)))))
endif
else ifeq ($(OPENIPC_SOC_MODEL),xm8536e)
# The XM8536E NVR: the XM8521DV200's modules where its vendor's are the same
# binaries (mmz, sys, log, ddr, i2c, dma, vb, vpss, vdec, h265d, rtc, ir,
# at24c, usb), its own display, VPSS noise reduction, H.265 encoder, JPEG
# and audio (both: the internal codec's open_i2s and the ES8311 boards'
# open_i2s_ext, from a copy of the driver), and no capture side
XIONGMAI_OPENSDK_DVR_MODULE_SUBDIRS = drivers/xm_mmz drivers/xm_v200_sys \
	drivers/xm_v200_log drivers/xm_v200_ddr drivers/xm_v200_i2c \
	drivers/xm_v200_dma drivers/xm_dvr_vb drivers/xm8536e_vo \
	drivers/xm_dvr_vpss_isp drivers/xm_dvr_vpss drivers/xm_hevc \
	drivers/xm_v200_vdec drivers/xm_dvr_h265d drivers/xm530v200_jpeg \
	drivers/xm_dvr_i2s drivers/xm_dvr_i2s_ext drivers/xm_v200_rtc \
	drivers/xm_dvr_ir drivers/xm_dvr_at24c drivers/dwc2 drivers/xm_v200_usb0
XIONGMAI_OPENSDK_DVR_MODULE_MAKE_OPTS = MMZ_ALLOCATOR=list \
	DDR_CHIP=xm8521dv200 I2C_CHIP=xm8521dv200 RTC_CHIP=xm8521dv200 \
	USB0_CHIP=xm8521dv200 VDEC_CHIP=xm8521dv200 DVR_VB=xm8521dv200 \
	IR_CHIP=xm8521dv200 JPEG_CHIP=xm8536e I2S_CHIP=xm8536e \
	VPSS_ISP_CHIP=xm8536e HEVC_LAYOUT=xm8536e
define XIONGMAI_OPENSDK_DVR_I2S_EXT_COPY
	rm -rf $(@D)/drivers/xm_dvr_i2s_ext
	cp -r $(@D)/drivers/xm_dvr_i2s $(@D)/drivers/xm_dvr_i2s_ext
	sed -i '1a override I2S_CHIP := xm8536e_ext' \
		$(@D)/drivers/xm_dvr_i2s_ext/Makefile
endef
XIONGMAI_OPENSDK_DVR_PRE_BUILD_HOOKS += XIONGMAI_OPENSDK_DVR_I2S_EXT_COPY
else
# the XM530V200's HEVC encoder, JPEG and DMA in its layouts
XIONGMAI_OPENSDK_DVR_MODULE_SUBDIRS += drivers/xm_hevc \
	drivers/xm530v200_jpeg drivers/xm_v200_dma
XIONGMAI_OPENSDK_DVR_MODULE_MAKE_OPTS = MMZ_ALLOCATOR=list \
	DDR_CHIP=xm8521dv200 I2C_CHIP=xm8521dv200 RTC_CHIP=xm8521dv200 \
	USB0_CHIP=xm8521dv200 VDEC_CHIP=xm8521dv200 JPEG_CHIP=xm8521dv200 \
	VENC_LAYOUT=xm8521dv200 HEVC_LAYOUT=xm8521dv200 RGN_CHIP=xm8521dv200 \
	DVR_VB=xm8521dv200 IR_CHIP=xm8521dv200 VI_CHIP=xm8521dv200
endif

define XIONGMAI_OPENSDK_DVR_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -D $(XIONGMAI_OPENSDK_DVR_PKGDIR)/files/$(OPENIPC_SOC_MODEL)/load_xiongmai \
		$(TARGET_DIR)/usr/bin/load_xiongmai
endef

$(eval $(kernel-module))
$(eval $(generic-package))

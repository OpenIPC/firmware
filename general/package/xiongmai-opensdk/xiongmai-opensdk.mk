################################################################################
#
# xiongmai-opensdk
#
################################################################################

XIONGMAI_OPENSDK_SITE = $(call github,openipc,openxiongmai,$(XIONGMAI_OPENSDK_VERSION))
XIONGMAI_OPENSDK_VERSION = a4224855a7d831140d28daf2c022337138b642fc

XIONGMAI_OPENSDK_LICENSE = GPL-3.0 (libraries), GPL-2.0 (open_vi, open_mmz, open_isp, open_rgn, open_h264, open_log, open_i2s, open_mve kernel modules)
XIONGMAI_OPENSDK_LICENSE_FILES = LICENSE

# Install after osdrv, the same order hisilicon-opensdk keeps with its osdrv.
ifeq ($(BR2_PACKAGE_XIONGMAI_OSDRV_XM530),y)
XIONGMAI_OPENSDK_DEPENDENCIES += xiongmai-osdrv-xm530
endif

# The open drivers, which load_xiongmai prefers over the vendor modules:
# drivers/xm_vi (open_vi.ko), the vendor's xm530_vi.ko without its freeze at
# VI init or its vmalloc leak, drivers/xm_mmz (open_mmz.ko), its mmz.ko, and
# drivers/xm530_isp (open_isp.ko), its xm530_isp.ko, and drivers/xm530_rgn
# (open_rgn.ko), its xm530_rgn.ko. drivers/hx280enc (open_h264.ko),
# drivers/xm_v200_log (open_log.ko, LOG_CHIP=xm530), drivers/xm530_i2s
# (open_i2s.ko) and drivers/xm530_mve (open_mve.ko) replace xm530_h264.ko,
# log.ko, xm_i2s.ko and mve_base.ko, which leak slab on every open of their
# /proc/umap file (#2956). open_mve.ko also replaces mve_rsrc.ko. The
# kernel-module infrastructure installs them under /lib/modules/<kver>/extra/;
# xiongmai-osdrv-xm530 then leaves out the vendor mmz.ko.
XIONGMAI_OPENSDK_MODULE_SUBDIRS = drivers/xm_vi drivers/xm_mmz drivers/xm530_isp drivers/xm530_rgn \
	drivers/hx280enc drivers/xm_v200_log drivers/xm530_i2s drivers/xm530_mve
XIONGMAI_OPENSDK_MODULE_MAKE_OPTS = LOG_CHIP=xm530

define XIONGMAI_OPENSDK_BUILD_CMDS
	$(MAKE) $(TARGET_CONFIGURE_OPTS) CHIPARCH=$(OPENIPC_SOC_FAMILY) -C $(@D)/libraries all
endef

# load_xiongmai links /usr/lib/libsns.so to one of the sensor libraries,
# picked by the sensor ipcinfo reports. The open ISP library (libisp_XM530,
# for every sensor the two sensor libraries start) goes beside the
# vendor's, which xiongmai-osdrv-xm530 installs; majestic takes it in the
# vendor's place when its system.openIsp is on.
define XIONGMAI_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib/sensors \
		$(@D)/libraries/libsns_X50_XM530/libsns_X50_XM530.so \
		$(@D)/libraries/libsns_X123_XM530/libsns_X123_XM530.so
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib \
		$(@D)/libraries/libispapp_XM530/libispapp_XM530.so
	$(INSTALL) -D -m 644 $(@D)/libraries/libisp_XM530/libisp_XM530.so \
		$(TARGET_DIR)/usr/lib/openxiongmai/libisp_XM530.so
endef

$(eval $(kernel-module))
$(eval $(generic-package))

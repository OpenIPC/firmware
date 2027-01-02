################################################################################
#
# sigmastar-opensdk
#
################################################################################

SIGMASTAR_OPENSDK_SITE = $(call github,openipc,opensigmastar,$(SIGMASTAR_OPENSDK_VERSION))
# mercury6's stack is newer than the infinity2m modules' pin, which moves
# only with a test on an SSR621Q.
ifeq ($(OPENIPC_SOC_FAMILY),mercury6)
SIGMASTAR_OPENSDK_VERSION = 0d2225926bbc9aa79d84f1fe7d8a5868a2887867
else ifeq ($(OPENIPC_SOC_FAMILY),ifado)
SIGMASTAR_OPENSDK_VERSION = 60e73f49b4c154a79b0c7e2a269921cba8cd2bc0
else ifeq ($(OPENIPC_SOC_FAMILY),ifliegen)
SIGMASTAR_OPENSDK_VERSION = 7337b980f4378f8a667021a666e6c770ee471721
else ifeq ($(OPENIPC_SOC_FAMILY),infinity3)
SIGMASTAR_OPENSDK_VERSION = 46f817cc32f78dc5144239e76b7efb1d8d5c7595
else
SIGMASTAR_OPENSDK_VERSION = f66e5db7cdda5caa19949ada45b233142e13b1dd
endif

# The repository is GPL-3.0 and open_hdmi GPL-2.0; the relinked SDK modules
# and the vendor sources built here keep SigmaStar's terms (each module's
# MODULE_LICENSE is the vendor's own).
SIGMASTAR_OPENSDK_LICENSE = GPL-3.0, GPL-2.0 (open_hdmi, ifado's and ifliegen's modules), PROPRIETARY (SigmaStar objects and sources: open_mhal, open_mi_*, open_fbdev, open_hdmitx; mercury6's mhal, mi_* and MI libraries; the encoder's program on ifado and ifliegen), LGPL-2.1+, Apache-2.0, MIT, BSD-3-Clause (parts of infinity3's libraries), MIT, BSD-3-Clause (mercury6 mi_ldc: cJSON, math-sll, Simd; ncnn)
SIGMASTAR_OPENSDK_LICENSE_FILES = LICENSE

SIGMASTAR_OPENSDK_DEPENDENCIES = linux
SIGMASTAR_OPENSDK_INSTALL_STAGING = YES

# The modules need the kernel's own build tree (drivers/sstar headers), so
# they are built the way the kernel builds out-of-tree modules. infinity3 has
# none: its drivers are in the kernel.
ifneq ($(OPENIPC_SOC_FAMILY),infinity3)
define SIGMASTAR_OPENSDK_BUILD_MODULES
	$(LINUX_MAKE_ENV) $(MAKE) $(LINUX_MAKE_FLAGS) -C $(LINUX_DIR) \
		M=$(@D)/kernel CHIPARCH=$(OPENIPC_SOC_FAMILY) modules
endef
endif

define SIGMASTAR_OPENSDK_BUILD_CMDS
	$(SIGMASTAR_OPENSDK_BUILD_MODULES)
	$(SIGMASTAR_OPENSDK_BUILD_LIBS)
endef

ifeq ($(OPENIPC_SOC_FAMILY),ifado)
# mi_ipu.ko, the IPU's driver, has a use only beside a model for it.
SIGMASTAR_OPENSDK_KO = mi.ko $(if $(BR2_PACKAGE_SGSNPU_MODELS),mi_ipu.ko)
SIGMASTAR_OPENSDK_SO = libcam_os_wrapper.so libmi_common.so libmi_sys.so \
	libmi_sensor.so libmi_vif.so libmi_isp.so libmi_scl.so libmi_rgn.so \
	libmi_venc.so libmi_ai.so libmi_ao.so libcus3a.so libispalgo.so
else ifeq ($(OPENIPC_SOC_FAMILY),ifliegen)
SIGMASTAR_OPENSDK_KO = $(patsubst %,mi_%.ko,common sys sensor rgn vif ipu isp \
	scl venc aio ai ao ive vdf debug)
SIGMASTAR_OPENSDK_SO = $(patsubst %,libmi_%.so,common sys sensor rgn vif ipu \
	isp scl venc ai ao ive vdf iqserver) libcam_os_wrapper.so \
	libcam_fs_wrapper.so libispalgo.so libcus3a.so libMD_LINUX.so \
	libOD_LINUX.so libVG_LINUX.so
SIGMASTAR_OPENSDK_LIB_TARGETS = $(SIGMASTAR_OPENSDK_SO:.so=) samples
else ifeq ($(OPENIPC_SOC_FAMILY),infinity3)
# libat.so is sigmastar-osdrv-msc313e's: the one here needs Android's property
# service. iqserver.so is not installed: it opens a TCP port without a password.
# Nor is libMTE_LINUX.so, the vendor's motion detector, 359 KB that nothing in
# the image loads: majestic compares frames itself.
SIGMASTAR_OPENSDK_SO = $(patsubst %,lib%.so,CamAlgo CamSensor CamUtil ISP \
	ISP_hal ISP_procfs OMX_BELA OMX_IJPE_MEM_MGR camera mi mi_isp tinyalsa)
# libOMX_BELA opens its components as /lib/<name>, and libOMX_IJPE its encoder.
SIGMASTAR_OPENSDK_OMX_SO = $(patsubst %,libOMX_%.so,ACODEC ALSA ASPL AVQE_A \
	IJPE IJPE_ENC_HW VMFE VSPL VSRC VVHE)
SIGMASTAR_OPENSDK_LIB_TARGETS = $(patsubst %.so,%,$(SIGMASTAR_OPENSDK_SO) \
	$(SIGMASTAR_OPENSDK_OMX_SO))
else
SIGMASTAR_OPENSDK_KO = *.ko
SIGMASTAR_OPENSDK_SO = *.so
endif

# On these the MI libraries are built from source too.
ifneq ($(filter mercury6 ifado ifliegen infinity3,$(OPENIPC_SOC_FAMILY)),)
define SIGMASTAR_OPENSDK_BUILD_LIBS
	$(MAKE) -C $(@D)/userspace CHIPARCH=$(OPENIPC_SOC_FAMILY) CROSS_COMPILE=$(TARGET_CROSS) \
		$(SIGMASTAR_OPENSDK_LIB_TARGETS)
endef

define SIGMASTAR_OPENSDK_INSTALL_LIBS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib \
		$(addprefix $(@D)/userspace/out/,$(SIGMASTAR_OPENSDK_SO))
	$(SIGMASTAR_OPENSDK_INSTALL_OMX)
	$(SIGMASTAR_OPENSDK_INSTALL_FIRMWARE)
	$(SIGMASTAR_OPENSDK_INSTALL_SAMPLES)
endef
endif

ifeq ($(OPENIPC_SOC_FAMILY),mercury6)
define SIGMASTAR_OPENSDK_INSTALL_FIRMWARE
	$(INSTALL) -m 644 -D $(@D)/firmware/mercury6/chagall.bin $(TARGET_DIR)/etc/firmware/chagall.bin
	$(INSTALL) -m 644 -D $(@D)/firmware/mercury6/iqfile/imx307_iqfile.bin $(TARGET_DIR)/etc/sensors/gc5623_iqfile.bin
endef
endif

ifeq ($(OPENIPC_SOC_FAMILY),infinity3)
define SIGMASTAR_OPENSDK_INSTALL_OMX
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib \
		$(addprefix $(@D)/userspace/out/,$(SIGMASTAR_OPENSDK_OMX_SO))
endef
endif

ifeq ($(OPENIPC_SOC_FAMILY),ifliegen)
define SIGMASTAR_OPENSDK_INSTALL_SAMPLES
	$(INSTALL) -m 755 -D $(@D)/userspace/out/stream $(TARGET_DIR)/usr/bin/stream
endef
endif

# Next to the vendor's modules, where load_sigmastar looks for them.
ifneq ($(OPENIPC_SOC_FAMILY),infinity3)
define SIGMASTAR_OPENSDK_INSTALL_MODULES
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/$(LINUX_VERSION_PROBED)/sigmastar
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/$(LINUX_VERSION_PROBED)/sigmastar \
		$(addprefix $(@D)/kernel/,$(SIGMASTAR_OPENSDK_KO))
	for ko in $(addprefix $(@D)/kernel/,$(SIGMASTAR_OPENSDK_KO)); do \
		$(TARGET_STRIP) --strip-unneeded \
			$(TARGET_DIR)/lib/modules/$(LINUX_VERSION_PROBED)/sigmastar/$${ko##*/} || exit 1; \
	done
endef
endif

define SIGMASTAR_OPENSDK_INSTALL_TARGET_CMDS
	$(SIGMASTAR_OPENSDK_INSTALL_MODULES)
	$(SIGMASTAR_OPENSDK_INSTALL_LIBS)
endef

# MI headers for applications built against the vendor libraries (vigil).
define SIGMASTAR_OPENSDK_INSTALL_STAGING_CMDS
	$(INSTALL) -m 755 -d $(STAGING_DIR)/usr/include/sigmastar
	$(INSTALL) -m 644 -t $(STAGING_DIR)/usr/include/sigmastar \
		$(@D)/include/$(OPENIPC_SOC_FAMILY)/*.h
endef

$(eval $(generic-package))

################################################################################
#
# sigmastar-opensdk
#
################################################################################

SIGMASTAR_OPENSDK_SITE = $(call github,openipc,opensigmastar,$(SIGMASTAR_OPENSDK_VERSION))
# mercury6's stack is newer than the infinity2m modules' pin, which moves
# only with a test on an SSR621Q.
ifeq ($(OPENIPC_SOC_FAMILY),mercury6)
SIGMASTAR_OPENSDK_VERSION = 6346b706bf4eadfe7ef6dfa9b6b55c6ca343c714
else
SIGMASTAR_OPENSDK_VERSION = 669fbe54237303da1b5af57b5c7d864624349bd5
endif

# The repository is GPL-3.0 and open_hdmi GPL-2.0; the relinked SDK modules
# and the vendor sources built here keep SigmaStar's terms (each module's
# MODULE_LICENSE is the vendor's own).
SIGMASTAR_OPENSDK_LICENSE = GPL-3.0, GPL-2.0 (open_hdmi), PROPRIETARY (SigmaStar objects and sources: open_mhal, open_mi_*, open_fbdev, open_hdmitx; mercury6's mhal, mi_* and MI libraries), MIT, BSD-3-Clause (mercury6 mi_ldc: cJSON, math-sll, Simd; ncnn)
SIGMASTAR_OPENSDK_LICENSE_FILES = LICENSE

SIGMASTAR_OPENSDK_DEPENDENCIES = linux
SIGMASTAR_OPENSDK_INSTALL_STAGING = YES

# The modules need the kernel's own build tree (drivers/sstar headers), so
# they are built the way the kernel builds out-of-tree modules.
define SIGMASTAR_OPENSDK_BUILD_CMDS
	$(LINUX_MAKE_ENV) $(MAKE) $(LINUX_MAKE_FLAGS) -C $(LINUX_DIR) \
		M=$(@D)/kernel CHIPARCH=$(OPENIPC_SOC_FAMILY) modules
	$(SIGMASTAR_OPENSDK_BUILD_LIBS)
endef

# On mercury6 the MI libraries are built from source too.
ifeq ($(OPENIPC_SOC_FAMILY),mercury6)
define SIGMASTAR_OPENSDK_BUILD_LIBS
	$(MAKE) -C $(@D)/userspace CHIPARCH=mercury6 CROSS_COMPILE=$(TARGET_CROSS)
endef

define SIGMASTAR_OPENSDK_INSTALL_LIBS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(@D)/userspace/out/*.so
	$(INSTALL) -m 644 -D $(@D)/firmware/mercury6/chagall.bin $(TARGET_DIR)/etc/firmware/chagall.bin
	$(INSTALL) -m 644 -D $(@D)/firmware/mercury6/iqfile/imx307_api.bin $(TARGET_DIR)/etc/sensors/gc5623.bin
	$(INSTALL) -m 644 -D $(@D)/firmware/mercury6/iqfile/imx307_iqfile.bin $(TARGET_DIR)/etc/sensors/gc5623_iqfile.bin
endef
endif

# Next to the vendor's modules, where load_sigmastar looks for them.
define SIGMASTAR_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/$(LINUX_VERSION_PROBED)/sigmastar
	$(INSTALL) -m 644 -t $(TARGET_DIR)/lib/modules/$(LINUX_VERSION_PROBED)/sigmastar \
		$(@D)/kernel/*.ko
	for ko in $(@D)/kernel/*.ko; do \
		$(TARGET_STRIP) --strip-unneeded \
			$(TARGET_DIR)/lib/modules/$(LINUX_VERSION_PROBED)/sigmastar/$${ko##*/} || exit 1; \
	done
	$(SIGMASTAR_OPENSDK_INSTALL_LIBS)
endef

# MI headers for applications built against the vendor libraries (vigil).
define SIGMASTAR_OPENSDK_INSTALL_STAGING_CMDS
	$(INSTALL) -m 755 -d $(STAGING_DIR)/usr/include/sigmastar
	$(INSTALL) -m 644 -t $(STAGING_DIR)/usr/include/sigmastar \
		$(@D)/include/$(OPENIPC_SOC_FAMILY)/*.h
endef

$(eval $(generic-package))

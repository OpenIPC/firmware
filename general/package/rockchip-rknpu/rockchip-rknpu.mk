################################################################################
#
# rockchip-rknpu
#
################################################################################

# airockchip/rknpu at its 1.7.7 release (2026-11-06, "Update RK1808/RV1109/RV1126
# NPU Driver to 1.7.7"), pinned by commit and each file by hash. Rockchip
# publishes these as binaries only, so they are taken as they are:
# - galcore_puma.ko, the NPU's driver (galcore 6.4.6.5), built by Rockchip for
#   a 4.19.111 kernel; its vermagic ("4.19.111 SMP preempt mod_unload ARMv7
#   p2v8") is what OpenIPC's rockchip-rv1126 kernel reports, and it loads there.
# - the "mini" runtime (drivers/linux-armhf-puma-mini), 5.5 MB against the full
#   runtime's 95 MB, which runs precompiled models only, as rknpu-models' are.
#   majestic loads librknn_runtime.so from /usr/lib itself, so Rockchip's
#   librknn_api.so loader is not needed, and a camera without this package
#   still starts and says object detection has nothing to run on.
ROCKCHIP_RKNPU_VERSION = 64c0ec575f18d43e41a66e10b68aba4266f25386
ROCKCHIP_RKNPU_DRIVERS = https://raw.githubusercontent.com/airockchip/rknpu/$(ROCKCHIP_RKNPU_VERSION)/drivers
ROCKCHIP_RKNPU_SITE = $(ROCKCHIP_RKNPU_DRIVERS)/npu_ko
ROCKCHIP_RKNPU_SOURCE = galcore_puma.ko
ROCKCHIP_RKNPU_LIBS = librknn_runtime.so libOpenVX.so.1.2 libVSC_Lite.so libGAL.so \
	libArchModelSw.so libNNArchPerf.so
ROCKCHIP_RKNPU_EXTRA_DOWNLOADS = \
	$(addprefix $(ROCKCHIP_RKNPU_DRIVERS)/linux-armhf-puma-mini/usr/lib/,$(ROCKCHIP_RKNPU_LIBS))
ROCKCHIP_RKNPU_LICENSE = PROPRIETARY

# The release Rockchip built galcore_puma.ko for. It is installed under the
# release the built kernel reports, in extra/, where the build's depmod
# indexes it, and load_rockchip (rockchip-osdrv-rv1126) modprobes it at boot;
# the build stops when the kernel is another release, which it would not load
# into.
ROCKCHIP_RKNPU_KVER = 4.19.111
ROCKCHIP_RKNPU_DEPENDENCIES = linux

define ROCKCHIP_RKNPU_EXTRACT_CMDS
	cp $(addprefix $(ROCKCHIP_RKNPU_DL_DIR)/,$(ROCKCHIP_RKNPU_SOURCE) $(ROCKCHIP_RKNPU_LIBS)) $(@D)/
endef

define ROCKCHIP_RKNPU_INSTALL_TARGET_CMDS
	kver=$(LINUX_VERSION_PROBED); \
	if [ "$$kver" != "$(ROCKCHIP_RKNPU_KVER)" ]; then \
		echo "rockchip-rknpu: kernel release is '$$kver'," \
			"galcore was built for $(ROCKCHIP_RKNPU_KVER)" >&2; \
		exit 1; \
	fi; \
	$(INSTALL) -m 755 -d $(TARGET_DIR)/lib/modules/$$kver/extra && \
	$(INSTALL) -m 644 $(@D)/galcore_puma.ko $(TARGET_DIR)/lib/modules/$$kver/extra/galcore.ko
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(addprefix $(@D)/,$(ROCKCHIP_RKNPU_LIBS))
	# The names librknn_runtime asks for; links in Rockchip's tree.
	ln -sf libOpenVX.so.1.2 $(TARGET_DIR)/usr/lib/libOpenVX.so.1
	ln -sf libOpenVX.so.1.2 $(TARGET_DIR)/usr/lib/libOpenVX.so
endef

$(eval $(generic-package))

################################################################################
#
# hisilicon-opensdk
#
################################################################################

HISILICON_OPENSDK_SITE = $(call github,openipc,openhisilicon,$(HISILICON_OPENSDK_VERSION))
HISILICON_OPENSDK_VERSION = d278b5c58042e746cf2a7bccc99705f065d98663

HISILICON_OPENSDK_LICENSE = GPL-3.0
HISILICON_OPENSDK_LICENSE_FILES = LICENSE

# Ensure opensdk installs after osdrv so our modules overwrite vendor ones
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3516CV500),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3516cv500
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3516CV200),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3516cv200
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3516CV100),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3516cv100
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3516AV100),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3516av100
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3519V101),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3519v101
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3516CV300),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3516cv300
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3520DV200),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3520dv200
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3521A),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3521a
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3531A),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3531a
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3536DV100),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3536dv100
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3521DV100),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3521dv100
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3536CV100),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3536cv100
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3536V100),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3536v100
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3535),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3535
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3521V100),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3521v100
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3516CV6XX),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3516cv6xx
endif
ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3519DV500),y)
HISILICON_OPENSDK_DEPENDENCIES += hisilicon-osdrv-hi3519dv500
endif
ifeq ($(BR2_PACKAGE_GOKE_OSDRV_GK7205V500),y)
HISILICON_OPENSDK_DEPENDENCIES += goke-osdrv-gk7205v500
endif
ifeq ($(BR2_PACKAGE_GOKE_OSDRV_GK7206V100),y)
HISILICON_OPENSDK_DEPENDENCIES += goke-osdrv-gk7206v100
endif

HISILICON_OPENSDK_MODULE_SUBDIRS = kernel
HISILICON_OPENSDK_MODULE_MAKE_OPTS = \
	DISABLE_IST=1 \
	DISABLE_PM=1 \
	CHIPARCH=$(OPENIPC_SOC_FAMILY)

# CV500, CV200, and CV100 have TDE blobs; other platforms don't support TDE yet
ifneq ($(OPENIPC_SOC_FAMILY),hi3516cv500)
ifneq ($(OPENIPC_SOC_FAMILY),hi3516cv200)
ifneq ($(OPENIPC_SOC_FAMILY),hi3516cv100)
ifneq ($(OPENIPC_SOC_FAMILY),hi3516av100)
# gk7206v100's region (OSD) module imports from tde, so tde stays.
ifneq ($(OPENIPC_SOC_FAMILY),gk7206v100)
HISILICON_OPENSDK_MODULE_MAKE_OPTS += DISABLE_TDE=1
endif
endif
endif
endif
HISILICON_OPENSDK_MODULE_MAKE_OPTS += DISABLE_VO=1
endif

# V5 (hi3516cv6xx) is encode-only — no VO, no HDMI, no TDE, no NNIE, no
# VDEC, no VEDU, no JPEGD, no GDC, no DIS, no MIPI_TX, no HIFB. These
# blobs simply don't exist in the CV610 SDK. The per-SoC .kbuild already
# omits the obj-m lines, but the shared Kbuild fallback path
# (kernel/Kbuild's `else` branch) gates on DISABLE_* macros — match those
# guards so any shared per-block Kbuild fragments that get pulled in via
# include() stay disabled.
ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv6xx)
HISILICON_OPENSDK_MODULE_MAKE_OPTS += DISABLE_VO=1 DISABLE_TDE=1
endif

# XMedia (gk7205v500 family): the SDK ships two prebuilt module sets that are
# not interchangeable. GK7201V200 is a V200-class die (chip id 0x72010200);
# the V500 set gets it as far as the ISP and no further (#2464). GK7201V300
# (0x72010300) is the same die under another version code.
ifeq ($(OPENIPC_SOC_FAMILY),gk7205v500)
ifneq ($(filter gk7201v200 gk7201v300,$(OPENIPC_SOC_MODEL)),)
HISILICON_OPENSDK_MODULE_MAKE_OPTS += XM_SET=V200
else
HISILICON_OPENSDK_MODULE_MAKE_OPTS += XM_SET=V500
endif
endif

# hi3521a family: the Hi3531A builds on its kernel, but is a die of its own;
# hi3521a.kbuild gives it only the source drivers that fit it, and none of
# the Hi3521A's relinked MPP modules.
ifeq ($(OPENIPC_SOC_FAMILY),hi3521a)
HISILICON_OPENSDK_MODULE_MAKE_OPTS += HI3521A_DIE=$(if $(filter hi3531a,$(OPENIPC_SOC_MODEL)),hi3531a,hi3521a)
endif

ifeq ($(OPENIPC_SOC_FAMILY),hi3516ev200)
	HISILICON_OPENSDK_SDK_CODE = 0x3516E200
else ifeq ($(OPENIPC_SOC_FAMILY),gk7205v200)
	HISILICON_OPENSDK_SDK_CODE = 0x7205200
else ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv500)
	HISILICON_OPENSDK_SDK_CODE = 0x3516C500
else ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv6xx)
	HISILICON_OPENSDK_SDK_CODE = 0x3516C610
else ifeq ($(OPENIPC_SOC_FAMILY),hi3519dv500)
	HISILICON_OPENSDK_SDK_CODE = 0x3519D500
endif

# gk7206v100's dump tools link the vendor libxmedia_*.so, which
# goke-osdrv-gk7206v100 stages; libraries/gk7206v100/dump_tools skips itself
# when this is unset.
ifeq ($(OPENIPC_SOC_FAMILY),gk7206v100)
HISILICON_OPENSDK_LIB_MAKE_OPTS = XMEDIA_LIBDIR=$(STAGING_DIR)/usr/lib
endif

# for userspace libraries
define HISILICON_OPENSDK_BUILD_CMDS
	$(MAKE) $(TARGET_CONFIGURE_OPTS) CHIPARCH=$(OPENIPC_SOC_FAMILY) SDK_CODE=$(HISILICON_OPENSDK_SDK_CODE) $(HISILICON_OPENSDK_LIB_MAKE_OPTS) -C $(@D)/libraries all
endef

# hi3520dv200 mirror is kernel-only — no isp/sensor/mpi_neo userspace
# to compile yet. libraries/Makefile has no SUBDIRS filter for this
# CHIPARCH, so the default `make all` would try every subdir and fail.
# Override the build step to a no-op until the userspace mirror lands.
ifeq ($(OPENIPC_SOC_FAMILY),hi3520dv200)
define HISILICON_OPENSDK_BUILD_CMDS
	@:
endef
endif
# hi3536dv100 is kernel-only too: the SDK has no userspace source, and its
# libraries ship from hisilicon-osdrv-hi3536dv100. hi3521dv100 and hi3536cv100
# likewise, from their hisilicon-osdrv packages.
ifneq ($(filter hi3536dv100 hi3521dv100 hi3536cv100,$(OPENIPC_SOC_FAMILY)),)
define HISILICON_OPENSDK_BUILD_CMDS
	@:
endef
endif
# hi3521a is kernel-only as well: its SDK has no userspace source.
ifeq ($(OPENIPC_SOC_FAMILY),hi3521a)
define HISILICON_OPENSDK_BUILD_CMDS
	@:
endef
endif
# hi3536v100 (Hi3536 V100, not DV100) is kernel-only as well: its libraries
# ship from hisilicon-osdrv-hi3536v100.
ifeq ($(OPENIPC_SOC_FAMILY),hi3536v100)
define HISILICON_OPENSDK_BUILD_CMDS
	@:
endef
endif
# hi3535 and hi3521v100 are kernel-only as well: their SDKs have no userspace
# source, and the libraries ship from their hisilicon-osdrv packages.
ifneq ($(filter hi3535 hi3521v100,$(OPENIPC_SOC_FAMILY)),)
define HISILICON_OPENSDK_BUILD_CMDS
	@:
endef
endif

# hi3516cv6xx (V5) builds the 6 sensor drivers from source. The MPP
# userspace libraries (libss_mpi_*.so, libvqe_*.so, libsvp_*.so etc.)
# don't have a source mirror yet and continue to ship prebuilt from
# hisilicon-osdrv-hi3516cv6xx. The default BUILD_CMDS runs
# `make -C libraries all` which the libraries/Makefile filters down
# to ./sensor/hi3516cv6xx/% for this CHIPARCH.

# Sensor install list per SoC family
HISILICON_OPENSDK_SENSORS_hi3516ev200 = \
	aptina_ar0237/libsns_ar0237 \
	bt656/libsns_bt656 \
	galaxycore_gc2053/libsns_gc2053 \
	galaxycore_gc2053_ForCar/libsns_gc2053_forcar \
	galaxycore_gc4023/libsns_gc4023 \
	galaxycore_gc4653_2L/libsns_gc4653_2l \
	galaxycore_gc5603/libsns_gc5603 \
	imagedesign_mis2008/libsns_mis2008 \
	omnivision_os02g10/libsns_os02g10 \
	omnivision_os05a/libsns_os05a \
	omnivision_ov2718/libsns_ov2718 \
	smart_sc2231/libsns_sc2231 \
	smart_sc2235/libsns_sc2235 \
	smart_sc223a/libsns_sc223a \
	smart_sc3235/libsns_sc3235 \
	smart_sc3335/libsns_sc3335 \
	smart_sc3336/libsns_sc3336 \
	smart_sc4236/libsns_sc4236 \
	smart_sc500ai/libsns_sc500ai \
	soi_f37/libsns_f37 \
	sony_imx290/libsns_imx290 \
	sony_imx307/libsns_imx307 \
	sony_imx307_2L/libsns_imx307_2l \
	sony_imx327/libsns_imx327 \
	sony_imx327_2L/libsns_imx327_2l \
	sony_imx335/libsns_imx335 \
	sony_imx335_2L/libsns_imx335_2l \
	superpix_sp2305/libsns_sp2305 \
	superpix_sp2308/libsns_sp2308

HISILICON_OPENSDK_SENSORS_gk7205v200 = $(HISILICON_OPENSDK_SENSORS_hi3516ev200)
HISILICON_OPENSDK_SENSORS_hi3516cv500 = \
	galaxycore_gc2053/libsns_gc2053 \
	omnivision_os04b10/libsns_os04b10 \
	omnivision_os05a/libsns_os05a \
	omnivision_os05a_2L/libsns_os05a_2l \
	omnivision_os08a10/libsns_os08a10 \
	omnivision_ov12870/libsns_ov12870 \
	omnivision_ov2775/libsns_ov2775 \
	omnivision_ov9284/libsns_ov9284 \
	panasonic_mn34220/libsns_mn34220 \
	primesensor_ps5260_2L/libsns_ps5260_2l \
	smart_sc4210/libsns_sc4210 \
	sony_imx307/libsns_imx307 \
	sony_imx307_2L/libsns_imx307_2l \
	sony_imx327/libsns_imx327 \
	sony_imx327_2L/libsns_imx327_2l \
	sony_imx335/libsns_imx335 \
	sony_imx335_ForCar/libsns_imx335_forcar \
	sony_imx390/libsns_imx390 \
	sony_imx415/libsns_imx415 \
	sony_imx458/libsns_imx458
HISILICON_OPENSDK_SENSORS_hi3519v101 = \
	omnivision_os05a/libsns_os05a \
	omnivision_os08a/libsns_os08a \
	omnivision_ov4689_slave/libsns_ov4689_slave \
	sony_imx226/libsns_imx226 \
	sony_imx274/libsns_imx274 \
	sony_imx290/libsns_imx290 \
	sony_imx326/libsns_imx326 \
	sony_imx327/libsns_imx327 \
	sony_imx385/libsns_imx385
HISILICON_OPENSDK_SENSORS_hi3516cv300 = \
	aptina_ar0237/libsns_ar0237 \
	jx_f22/libsns_jxf22 \
	omnivision_ov2718/libsns_ov2718 \
	omnivision_ov2718_2a/libsns_ov2718_2a \
	smartsens_sc2235/libsns_sc2235 \
	sony_imx290/libsns_imx290 \
	sony_imx291/libsns_imx291 \
	sony_imx307/libsns_imx307 \
	sony_imx323/libsns_imx323 \
	sony_imx385/libsns_imx385
HISILICON_OPENSDK_SENSORS_hi3516av100 = \
	aptina_ar0230/libsns_ar0230 \
	aptina_ar0237/libsns_ar0237 \
	aptina_ar0237_dc/libsns_ar0237_dc \
	aptina_ar0330/libsns_ar0330 \
	omnivision_ov4689/libsns_ov4689 \
	omnivision_ov5658/libsns_ov5658 \
	panasonic_mn34220/libsns_mn34220 \
	panasonic_mn34220_mipi/libsns_mn34220_mipi \
	sony_imx117/libsns_imx117 \
	sony_imx123/libsns_imx123 \
	sony_imx178/libsns_imx178 \
	sony_imx178_37M/libsns_imx178_37M \
	sony_imx185/libsns_imx185
HISILICON_OPENSDK_SENSORS_hi3516cv100 = \
	aptina_9m034/libsns_9m034 \
	aptina_ar0130/libsns_ar0130 \
	aptina_ar0330/libsns_ar0330 \
	aptina_mt9p006/libsns_mt9p006 \
	himax_1375/libsns_hm1375 \
	ov_9712/libsns_ov9712 \
	ov_9712+/libsns_ov9712_plus \
	pana34031/libsns_mn34031 \
	pana34041/libsns_mn34041 \
	pixelplus_3100k/libsns_po3100k \
	soi_h22/libsns_h22 \
	soi_jxh42/libsns_jxh42 \
	sony_icx692/libsns_icx692 \
	sony_imx104/libsns_imx104 \
	sony_imx122/libsns_imx122 \
	sony_imx138/libsns_imx138 \
	sony_imx236/libsns_imx236
HISILICON_OPENSDK_SENSORS_hi3516cv200 = \
	aptina_9m034/libsns_9m034 \
	aptina_ar0230/libsns_ar0230 \
	ar0130/libsns_ar0130 \
	galaxycore_gc2053/libsns_gc2053 \
	omnivision_ov2710/libsns_ov2710 \
	omnivision_ov2718/libsns_ov2718 \
	omnivision_ov9712/libsns_ov9712 \
	omnivision_ov9732/libsns_ov9732 \
	omnivision_ov9750/libsns_ov9750 \
	omnivision_ov9752/libsns_ov9752 \
	panasonic_mn34222/libsns_mn34222 \
	smartsens_sc1135/libsns_sc1135 \
	smartsens_sc2035/libsns_sc2035 \
	smartsens_sc2135/libsns_sc2135 \
	smartsens_sc2235/libsns_sc2235 \
	soi_jxf22/libsns_jxf22 \
	soi_jxf23/libsns_jxf23 \
	soi_jxh42/libsns_jxh42 \
	sony_imx222/libsns_imx222
HISILICON_OPENSDK_SENSORS_hi3516cv6xx = \
	cvsens_cv2003/libsns_cv2003 \
	galaxycore_gc2063/libsns_gc2063 \
	galaxycore_gc4023/libsns_gc4023 \
	galaxycore_gc4653/libsns_gc4653 \
	imagedesign_mis20s1/libsns_mis20s1 \
	omnivision_os04d10/libsns_os04d10 \
	smart_sc431hai/libsns_sc431hai \
	smart_sc4336p/libsns_sc4336p \
	smart_sc450ai/libsns_sc450ai \
	smart_sc500ai/libsns_sc500ai \
	smart_sc850sl/libsns_sc850sl \
	sony_imx335/libsns_imx335 \
	sony_imx415/libsns_imx415 \
	sony_imx662/libsns_imx662 \
	sony_imx664/libsns_imx664 \
	sony_imx675/libsns_imx675 \
	sony_imx678/libsns_imx678 \
	superpix_sp2308/libsns_sp2308 \
	visemi_vs4388/libsns_vs4388
HISILICON_OPENSDK_SENSORS_hi3519dv500 = \
	gst_412c/libsns_gst412c \
	omnivision_os04a10/libsns_os04a10 \
	omnivision_os04a10_slave/libsns_os04a10_slave \
	omnivision_os08a20/libsns_os08a20 \
	smart_sc450ai/libsns_sc450ai \
	smart_sc850sl/libsns_sc850sl \
	sony_imx347_slave/libsns_imx347_slave \
	sony_imx515/libsns_imx515 \
	sony_imx585/libsns_imx585 \
	sony_imx664/libsns_imx664

# gk7205v500 builds the V4 drivers (sensor/hi3516ev200) against the XMedia
# API. Only the sensors this family's boards carry are installed: the lite
# rootfs has no room for all thirty. sc2336 still comes from the osdrv.
HISILICON_OPENSDK_SENSORS_gk7205v500 = \
	imagedesign_mis2008/libsns_mis2008 \
	imagedesign_mis2009/libsns_mis2009 \
	smart_sc223a/libsns_sc223a \
	smart_sc401ai/libsns_sc401ai

# gk7206v100 builds the GK7206 SDK's own drivers (sensor/gk7206v100) against
# musl. Installed: the 2-5MP subset of what the SDK's sample_comm_isp.c
# registers, which the 8MB lite rootfs has room for. All 52 build; add one
# here when a board carries it.
HISILICON_OPENSDK_SENSORS_gk7206v100 = \
	smartsens_sc200ai/libsns_sc200ai \
	smartsens_sc3338/libsns_sc3338 \
	smartsens_sc4336/libsns_sc4336 \
	smartsens_sc4336p/libsns_sc4336p \
	smartsens_sc450ai/libsns_sc450ai \
	smartsens_sc465sl/libsns_sc465sl \
	smartsens_sc500ai/libsns_sc500ai
HISILICON_OPENSDK_SENSORS = $(HISILICON_OPENSDK_SENSORS_$(OPENIPC_SOC_FAMILY))

# gk7206v100's AI noise reduction networks, which the ISP runs on the NPU:
# the SDK's own, kept beside each sensor driver as ainr_<W>x<H>.xmm and
# installed as /usr/share/aiisp/<sensor>/ainr_<W>x<H>.xmm (about 190 KB each
# in the squashfs). Only the sensors measured on a camera; add one here once
# it has been.
HISILICON_OPENSDK_AINR_gk7206v100 = \
	smartsens_sc465sl:sc465sl:ainr_2560x1440

# SC2315E on hi3516ev200 builds from openhisilicon's smart_sc2315e, the source
# of the libsns_sc2315e.so hisilicon-osdrv-hi3516ev200 used to carry as a
# binary. That binary wrote two words past its sensor state on every
# frame-rate set and could crash the streamer when the pipeline restarted
# (openhisilicon#306). Added here, per family, rather than to the list above:
# gk7205v200 takes that list whole and installs from its own sensor tree,
# which has no sc2315e.
ifeq ($(OPENIPC_SOC_FAMILY),hi3516ev200)
HISILICON_OPENSDK_SENSORS += smart_sc2315e/libsns_sc2315e
endif

# GK7201V200 (XM72010200) boards carry the SP2308 (chip ID 0x5302, sold as
# OS02M10), whose V4 driver builds from sensor/hi3516ev200 like the rest of
# the family's (OpenIPC/builder#248). Added for this die only: gk7205v500_lite
# keeps its fixed 5120 KB rootfs slot with 8 KB left, while gk7201v200_lite
# already ships the split package with room to spare (~13 KB compressed).
ifeq ($(OPENIPC_SOC_MODEL),gk7201v200)
HISILICON_OPENSDK_SENSORS += superpix_sp2308/libsns_sp2308
endif

# GK7201V300 (XM72010300) robot cameras (IPC_GK7201V300_G2-WR-V) carry a
# JX-H63P on I2C0 at 0x80, one MIPI lane, 1280x720 from 27 MHz -- the mode
# soi_h63 drives.
ifeq ($(OPENIPC_SOC_MODEL),gk7201v300)
HISILICON_OPENSDK_SENSORS += soi_h63/libsns_h63
endif

# hi3516cv6xx_lite is an 8 MB NOR part with a 5120 KB squashfs slot, and master
# already fills 5119.32 KB of it (CI run 39116182919: "0KB left"). The IMX335
# module is ~20 KB compressed and does not fit; 5 MP also needs osmem=64M, which
# rules out most lite-class cv610 boards. hi3516cv6xx_ultimate is 16 MB and had
# ~1.1 MB spare, so it keeps the sensor. IMX662 is held to ultimate for the same
# room. GC2063, SC850SL, IMX415, IMX664, IMX675 and IMX678, recovered from a
# SIP-K662C6S module's firmware, are held to ultimate too: lite has nothing
# left for them. Filtered here, at selection time, so an image and its
# sysupgrade payload stay in step; a finalize-hook rm -f would not.
ifeq ($(OPENIPC_SOC_MODEL)/$(OPENIPC_VARIANT),hi3516cv6xx/lite)
HISILICON_OPENSDK_SENSORS := $(filter-out sony_imx335/libsns_imx335 sony_imx662/libsns_imx662 \
	galaxycore_gc2063/libsns_gc2063 smart_sc850sl/libsns_sc850sl \
	sony_imx415/libsns_imx415 sony_imx664/libsns_imx664 \
	sony_imx675/libsns_imx675 sony_imx678/libsns_imx678,$(HISILICON_OPENSDK_SENSORS))
endif

# waybeam on hi3516cv6xx ships its own IMX662 plugin, built from the waybeam
# tree, and its backend dlopens it from /usr/lib/cv610 rather than from
# /usr/lib/sensors: that plugin drives the sensor clock from the mode the
# backend picked, while this one assumes a fixed 37.125 MHz and refuses
# anything above 90 fps. The copy here would be dead weight on a waybeam image
# (majestic cannot be selected alongside it), so filter it out at selection
# time, the same way the lite branch above does. IMX335 is untouched: waybeam
# has no copy of it, and its backend dlopens this one.
ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv6xx)
ifeq ($(BR2_PACKAGE_WAYBEAM),y)
HISILICON_OPENSDK_SENSORS := $(filter-out sony_imx662/libsns_imx662,$(HISILICON_OPENSDK_SENSORS))
endif
endif

# fpv variant on V4 (hi3516ev200 + gk7205v200): restrict to the high-fps
# Sony sensors only. FPV cameras are permanently paired with one sensor;
# the other 26 entries in HISILICON_OPENSDK_SENSORS_$(family) are dead
# weight on the tight 5120 KB NOR rootfs that fpv variants ship on.
#
# PR #2054 (2026-05-08) switched 30 sensor .so files from pre-built
# vendor blobs to source-built, adding ~+160 KB compressed to the rootfs
# squashfs and pushing hi3516ev200_fpv + hi3516ev300_fpv past the 5120
# KB cap. Bisect via OpenIPC/builder#94's firmware_ref input isolated
# #2054 as the cause — see kaeru
# hi3516ev200-ev300-fpv-rootfs-size-overflow-2026-05-24.
#
# Sony IMX307 and IMX335 are the only sensors with high-fps presets
# validated for fpv so far (PRs #2090, #2091, #2093, #2094). Other
# sensors can be re-enabled per user request once their high-fps modes
# are checked and the rootfs has room.
ifneq ($(filter fpv wfbng,$(OPENIPC_VARIANT)),)
ifneq ($(filter $(OPENIPC_SOC_FAMILY),hi3516ev200 gk7205v200),)
HISILICON_OPENSDK_SENSORS = \
	sony_imx307/libsns_imx307 \
	sony_imx307_2L/libsns_imx307_2l \
	sony_imx335/libsns_imx335 \
	sony_imx335_2L/libsns_imx335_2l
endif
endif

# Kernel version from the actual build — no hardcoded fallback.
# The kernel is always built before opensdk (dependency), so kernel.release exists.
HISILICON_OPENSDK_KVER = $(shell cat $(BUILD_DIR)/linux-custom/include/config/kernel.release 2>/dev/null)
HISILICON_OPENSDK_KMOD_BASE = $(TARGET_DIR)/lib/modules/$(HISILICON_OPENSDK_KVER)/hisilicon

# For hi3516cv300: install opensdk .ko to hisilicon/ with vendor names.
# V3 uses kernel 3.18.20, OSAL-based, hi3516cv300_* naming for both blobs and source drivers.
ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv300)
HISILICON_OPENSDK_KMOD_DST = $(HISILICON_OPENSDK_KMOD_BASE)
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	$(INSTALL) -m 644 $(@D)/kernel/open_osal.ko          $(HISILICON_OPENSDK_KMOD_DST)/hi_osal.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sys_config.ko     $(HISILICON_OPENSDK_KMOD_DST)/sys_config.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_mipi_rx.ko        $(HISILICON_OPENSDK_KMOD_DST)/hi_mipi.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sensor_spi.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi_sensor_spi.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sensor_i2c.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi3516cv300_sensor.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_wdt.ko            $(HISILICON_OPENSDK_KMOD_DST)/hi3516cv300_wdt.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_ir.ko             $(HISILICON_OPENSDK_KMOD_DST)/hi3516cv300_ir.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_pwm.ko            $(HISILICON_OPENSDK_KMOD_DST)/hi3516cv300_pwm.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_rtc.ko            $(HISILICON_OPENSDK_KMOD_DST)/hi3516cv300_rtc.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_acodec.ko         $(HISILICON_OPENSDK_KMOD_DST)/hi_acodec.ko
	for mod in base sys isp vpss venc vedu h264e h265e jpege rc vgs ive chnl \
		aio ai ao aenc adec; do \
		[ -f $(@D)/kernel/open_$${mod}.ko ] && \
			$(INSTALL) -m 644 $(@D)/kernel/open_$${mod}.ko \
				$(HISILICON_OPENSDK_KMOD_DST)/hi3516cv300_$${mod}.ko || true; \
	done
	$(INSTALL) -m 644 $(@D)/kernel/open_vi.ko      $(HISILICON_OPENSDK_KMOD_DST)/hi3516cv300_viu.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_rgn.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi3516cv300_region.ko
	# HWRNG: install verbatim — load_hisilicon insmods it pre-sensor-probe.
	$(INSTALL) -m 644 $(@D)/kernel/open_hwrng.ko   $(HISILICON_OPENSDK_KMOD_DST)/open_hwrng.ko
endef

# For hi3519v101: install opensdk .ko to hisilicon/ with vendor names.
# V3A uses kernel 3.18.20, OSAL-based, hi3519v101_* blob naming, hi_* source naming.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3519v101)
HISILICON_OPENSDK_KMOD_DST = $(HISILICON_OPENSDK_KMOD_BASE)
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	$(INSTALL) -m 644 $(@D)/kernel/open_osal.ko          $(HISILICON_OPENSDK_KMOD_DST)/hi_osal.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sys_config.ko     $(HISILICON_OPENSDK_KMOD_DST)/sys_config.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_mipi_rx.ko        $(HISILICON_OPENSDK_KMOD_DST)/hi_mipi.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sensor_i2c.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi_sensor_i2c.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sensor_spi.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi_sensor_spi.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_hi_user.ko        $(HISILICON_OPENSDK_KMOD_DST)/hi_user.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_pwm.ko            $(HISILICON_OPENSDK_KMOD_DST)/hi_pwm.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_piris.ko          $(HISILICON_OPENSDK_KMOD_DST)/hi_piris.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_acodec.ko         $(HISILICON_OPENSDK_KMOD_DST)/hi_acodec.ko
	for mod in base sys isp vpss venc vedu h264e h265e jpege rc chnl vgs ive \
		aio ai ao aenc adec wdt ir rtc fisheye photo pciv pciv_fmw pm; do \
		[ -f $(@D)/kernel/open_$${mod}.ko ] && \
			$(INSTALL) -m 644 $(@D)/kernel/open_$${mod}.ko \
				$(HISILICON_OPENSDK_KMOD_DST)/hi3519v101_$${mod}.ko || true; \
	done
	$(INSTALL) -m 644 $(@D)/kernel/open_vi.ko      $(HISILICON_OPENSDK_KMOD_DST)/hi3519v101_viu.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_rgn.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi3519v101_region.ko
	# HWRNG: install verbatim — load_hisilicon insmods it pre-sensor-probe.
	$(INSTALL) -m 644 $(@D)/kernel/open_hwrng.ko   $(HISILICON_OPENSDK_KMOD_DST)/open_hwrng.ko
	# V3A OSAL shim — only meaningful on neo (kernel 7.0). On lite (3.18)
	# the module compiles as a no-op so it could ship there too, but
	# load_hisilicon would still try to insmod it; gate to neo only.
	[ "$(OPENIPC_VARIANT)" = "neo" ] && \
		$(INSTALL) -m 644 $(@D)/kernel/open_v3a_shim.ko \
			$(HISILICON_OPENSDK_KMOD_DST)/v3a_shim.ko || true
endef

# For hi3516av100: install opensdk .ko to hisilicon/ with vendor names.
# AV100 (V2A) uses kernel 4.9.37 and hi3516a_* blob naming.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3516av100)
HISILICON_OPENSDK_KMOD_DST = $(HISILICON_OPENSDK_KMOD_BASE)
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	$(INSTALL) -m 644 $(@D)/kernel/open_mmz.ko           $(HISILICON_OPENSDK_KMOD_DST)/mmz.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_himedia.ko       $(HISILICON_OPENSDK_KMOD_DST)/hi_media.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_mipi_rx.ko       $(HISILICON_OPENSDK_KMOD_DST)/hi_mipi.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sensor_i2c.ko    $(HISILICON_OPENSDK_KMOD_DST)/sensor_i2c.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sensor_spi.ko    $(HISILICON_OPENSDK_KMOD_DST)/sensor_spi.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_hi_user.ko       $(HISILICON_OPENSDK_KMOD_DST)/hiuser.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_rtc.ko           $(HISILICON_OPENSDK_KMOD_DST)/hi_rtc.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_wdt.ko           $(HISILICON_OPENSDK_KMOD_DST)/wdt.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_pwm.ko           $(HISILICON_OPENSDK_KMOD_DST)/pwm.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_acodec.ko        $(HISILICON_OPENSDK_KMOD_DST)/acodec.ko
	for mod in base sys isp vpss venc h264e h265e jpege rc chnl vgs ive \
		tde aio ai ao aenc adec; do \
		[ -f $(@D)/kernel/open_$${mod}.ko ] && \
			$(INSTALL) -m 644 $(@D)/kernel/open_$${mod}.ko \
				$(HISILICON_OPENSDK_KMOD_DST)/hi3516a_$${mod}.ko || true; \
	done
	$(INSTALL) -m 644 $(@D)/kernel/open_vi.ko      $(HISILICON_OPENSDK_KMOD_DST)/hi3516a_viu.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_rgn.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi3516a_region.ko
	# V2A OSAL shim — only meaningful on neo (kernel 7.0). Gate to neo.
	[ "$(OPENIPC_VARIANT)" = "neo" ] && \
		$(INSTALL) -m 644 $(@D)/kernel/open_v2a_shim.ko \
			$(HISILICON_OPENSDK_KMOD_DST)/v2a_shim.ko || true
endef

# For hi3516cv100: install opensdk .ko to hisilicon/ with vendor names.
# CV100 uses kernel 3.0.8 and hi3518_* blob naming (not hi3518e_*).
else ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv100)
HISILICON_OPENSDK_KMOD_DST = $(HISILICON_OPENSDK_KMOD_BASE)
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	$(INSTALL) -m 644 $(@D)/kernel/open_mmz.ko           $(HISILICON_OPENSDK_KMOD_DST)/mmz.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sensor_i2c.ko    $(HISILICON_OPENSDK_KMOD_DST)/hi_i2c.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_hi_user.ko       $(HISILICON_OPENSDK_KMOD_DST)/hiuser.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_hidmac.ko        $(HISILICON_OPENSDK_KMOD_DST)/hidmac.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_rtc.ko           $(HISILICON_OPENSDK_KMOD_DST)/hi_rtc.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_wdt.ko           $(HISILICON_OPENSDK_KMOD_DST)/wdt.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_pwm.ko           $(HISILICON_OPENSDK_KMOD_DST)/pwm.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_adc.ko           $(HISILICON_OPENSDK_KMOD_DST)/hi_adc.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_acodec.ko        $(HISILICON_OPENSDK_KMOD_DST)/acodec.ko
	for mod in base sys isp vpss venc h264e jpege rc chnl ive vda group sio \
		ai ao aenc adec; do \
		[ -f $(@D)/kernel/open_$${mod}.ko ] && \
			$(INSTALL) -m 644 $(@D)/kernel/open_$${mod}.ko \
				$(HISILICON_OPENSDK_KMOD_DST)/hi3518_$${mod}.ko || true; \
	done
	$(INSTALL) -m 644 $(@D)/kernel/open_vi.ko      $(HISILICON_OPENSDK_KMOD_DST)/hi3518_viu.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_rgn.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi3518_region.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_vgs.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi3518_dsu.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_ssp_sony.ko    $(HISILICON_OPENSDK_KMOD_DST)/ssp_sony.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_ssp_pana.ko    $(HISILICON_OPENSDK_KMOD_DST)/ssp_pana.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_ssp_ad9020.ko  $(HISILICON_OPENSDK_KMOD_DST)/ssp_ad9020.ko
	# V1 OSAL shim — only meaningful on neo (kernel 7.0). On lite (3.0.8)
	# the module compiles as a no-op so it could ship there too, but
	# load_hisilicon would still try to insmod it; gate to neo only.
	[ "$(OPENIPC_VARIANT)" = "neo" ] && \
		$(INSTALL) -m 644 $(@D)/kernel/open_v1_shim.ko \
			$(HISILICON_OPENSDK_KMOD_DST)/v1_shim.ko || true
endef

# For hi3516cv200: install opensdk .ko to hisilicon/ with vendor names,
# replacing the osdrv vendor modules.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv200)
HISILICON_OPENSDK_KMOD_DST = $(HISILICON_OPENSDK_KMOD_BASE)
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
	# OV2710 self-detects MIPI vs DVP from its own .so basename via dladdr,
	# so one binary covers both PCB wirings (see openhisilicon
	# libraries/sensor/hi3516cv200/omnivision_ov2710/ov2710_sensor_ctl.c).
	ln -sf libsns_ov2710.so $(TARGET_DIR)/usr/lib/sensors/libsns_ov2710_mipi.so
	ln -sf libsns_ov2710.so $(TARGET_DIR)/usr/lib/sensors/libsns_ov2710_dc.so
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	$(INSTALL) -m 644 $(@D)/kernel/open_mmz.ko          $(HISILICON_OPENSDK_KMOD_DST)/mmz.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_himedia.ko       $(HISILICON_OPENSDK_KMOD_DST)/hi_media.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sys_config.ko    $(HISILICON_OPENSDK_KMOD_DST)/sys_config.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_mipi_rx.ko       $(HISILICON_OPENSDK_KMOD_DST)/hi_mipi.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_pwm.ko           $(HISILICON_OPENSDK_KMOD_DST)/pwm.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_piris.ko         $(HISILICON_OPENSDK_KMOD_DST)/piris.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sensor_i2c.ko    $(HISILICON_OPENSDK_KMOD_DST)/sensor_i2c.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_sensor_spi.ko    $(HISILICON_OPENSDK_KMOD_DST)/sensor_spi.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_hi_user.ko       $(HISILICON_OPENSDK_KMOD_DST)/hiuser.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_ir.ko            $(HISILICON_OPENSDK_KMOD_DST)/ir.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_rtc.ko           $(HISILICON_OPENSDK_KMOD_DST)/hi_rtc.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_wdt.ko           $(HISILICON_OPENSDK_KMOD_DST)/wdt.ko
	for mod in base sys isp vpss venc h264e jpege rc chnl vgs ive \
		tde aio ai ao aenc adec; do \
		[ -f $(@D)/kernel/open_$${mod}.ko ] && \
			$(INSTALL) -m 644 $(@D)/kernel/open_$${mod}.ko \
				$(HISILICON_OPENSDK_KMOD_DST)/hi3518e_$${mod}.ko || true; \
	done
	$(INSTALL) -m 644 $(@D)/kernel/open_vi.ko      $(HISILICON_OPENSDK_KMOD_DST)/hi3518e_viu.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_rgn.ko     $(HISILICON_OPENSDK_KMOD_DST)/hi3518e_region.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_acodec.ko  $(HISILICON_OPENSDK_KMOD_DST)/acodec.ko
	# HWRNG: install verbatim — load_hisilicon insmods it pre-sensor-probe.
	$(INSTALL) -m 644 $(@D)/kernel/open_hwrng.ko   $(HISILICON_OPENSDK_KMOD_DST)/open_hwrng.ko
	# Frame-timestamp chrdev — open_isp.ko (renamed to hi3518e_isp.ko above)
	# imports openipc_frame_ts_push from this module since the openhisilicon
	# bump that wired cv200 ISP_ISR into the openipc_frame_ts chrdev path
	# (kernel/isp/arch/hi3516cv200/firmware/drv/isp.c). Without it,
	# `insmod hi3518e_isp.ko` fails with "unknown symbol" and the dependent
	# sensor_i2c / sensor_spi insmods cascade.
	$(INSTALL) -m 644 $(@D)/kernel/open_openipc_frame_ts.ko $(HISILICON_OPENSDK_KMOD_DST)/open_openipc_frame_ts.ko
	# V2 OSAL shim — only meaningful on neo (kernel 7.0). On lite (4.9)
	# the module compiles as a no-op so it could ship there too, but
	# load_hisilicon would still try to insmod it; gate to neo only.
	[ "$(OPENIPC_VARIANT)" = "neo" ] && \
		$(INSTALL) -m 644 $(@D)/kernel/open_v2_shim.ko \
			$(HISILICON_OPENSDK_KMOD_DST)/v2_shim.ko || true
endef

# For hi3516cv500: install opensdk .ko directly to hisilicon/ keeping the
# upstream open_* names. Aligns module naming with hi3516ev200/ev300 so
# load_hisilicon can drive everything through `modprobe open_*` instead of
# `insmod` with vendor-renamed filenames. The legacy hi_*/hi3516cv500_*
# rename was a holdover from when osdrv shipped prebuilt vendor blobs.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv500)
HISILICON_OPENSDK_KMOD_DST = $(HISILICON_OPENSDK_KMOD_BASE)
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
	$(INSTALL) -m 644 $(@D)/libraries/isp/libisp.so $(TARGET_DIR)/usr/lib/libisp.so
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for ko in $(@D)/kernel/open_*.ko; do \
		$(INSTALL) -m 644 -t $(HISILICON_OPENSDK_KMOD_DST) $${ko}; \
	done
endef

# For gk7205v200: install opensdk .ko under /lib/modules/<kver>/goke/ with
# vendor names so the existing load_goke `insmod gk7205v200_<mod>.ko`
# calls pick up our open_*.ko build instead of the vendor blobs that
# goke-osdrv-gk7205v200 used to ship. Peripherals (open_osal, open_isp,
# open_mipi_rx, open_sys_config, open_sensor_i2c, open_sensor_spi,
# open_pwm, open_wdt, open_piris, open_hwrng, open_adc) are loaded via
# modprobe and live in /lib/modules/<kver>/extra/ via the default
# kernel-module install — they don't need a rename, modprobe finds them
# there.
else ifeq ($(OPENIPC_SOC_FAMILY),gk7205v200)
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/$(HISILICON_OPENSDK_KVER)/goke
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for mod in acodec adec aenc ai aio ao base chnl h264e h265e ive jpege \
		rc rgn sys vedu venc vgs vi vpss; do \
		$(INSTALL) -m 644 $(@D)/kernel/open_$${mod}.ko \
			$(HISILICON_OPENSDK_KMOD_DST)/gk7205v200_$${mod}.ko || exit 1; \
	done
endef

# For gk7205v500 (XMedia): same scheme as gk7205v200, under the xm_*.ko names
# load_goke insmods/modprobes -- the set goke-osdrv-gk7205v500 installs when
# opensdk is off. The sensors are the V4 ones from sensor/hi3516ev200.
else ifeq ($(OPENIPC_SOC_FAMILY),gk7205v500)
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/$(HISILICON_OPENSDK_KVER)/goke
HISILICON_OPENSDK_XM_MODS = acodec adec aenc ai aio ao base chnl h264e h265e \
	isp isp_sensor_i2c isp_sensor_spi ive jpege mipi_rx osal rc rgn sys \
	sysconfig vedu venc vgs vi vpss wdt
# Every V500-set die (GK7205V500/V510/V530, GK7202V330) has the NPU, which
# GK7201V200/V300 lack. Its driver (open_npu) and libxmedia_npu.so are built from
# source; ultimate images get the library, beside the SDK's libxmedia_cl.so
# and libxmedia_ai.so that goke-osdrv-gk7205v500 installs.
ifeq ($(filter gk7201v200 gk7201v300,$(OPENIPC_SOC_MODEL)),)
HISILICON_OPENSDK_XM_MODS += npu
ifeq ($(OPENIPC_VARIANT),ultimate)
define HISILICON_OPENSDK_INSTALL_NPU_LIB
	$(INSTALL) -D -m 0644 $(@D)/libraries/xmedia_npu/libxmedia_npu.so \
		$(TARGET_DIR)/usr/lib/libxmedia_npu.so
endef
endif
endif
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/hi3516ev200/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for mod in $(HISILICON_OPENSDK_XM_MODS); do \
		$(INSTALL) -m 644 $(@D)/kernel/open_$${mod}.ko \
			$(HISILICON_OPENSDK_KMOD_DST)/xm_$${mod}.ko || exit 1; \
	done
	$(HISILICON_OPENSDK_INSTALL_NPU_LIB)
endef

# For gk7206v100 (GK7206V1): install the open_*.ko as built, as for cv6xx --
# load_goke reaches them with `modprobe open_<m>`, which resolves the
# dependencies between them. Stripped as on cv6xx: Buildroot's
# target-finalize leaves *.ko alone.
#
# Beside them goes libxmedia_msensor (the IMU API), built here from the SDK's
# source rather than shipped by goke-osdrv-gk7206v100, and on ultimate
# libxmedia_svp (the NPU detection framework) for user programs. The SDK's
# VI/VPSS/VO dump tools are built too but not installed: capture tools belong
# in ipctool.
else ifeq ($(OPENIPC_SOC_FAMILY),gk7206v100)
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/$(HISILICON_OPENSDK_KVER)/goke
ifeq ($(OPENIPC_VARIANT),ultimate)
define HISILICON_OPENSDK_INSTALL_GK7206_EXTRAS
	$(INSTALL) -D -m 0644 $(@D)/libraries/gk7206v100/xmedia_svp/libxmedia_svp.so \
		$(TARGET_DIR)/usr/lib/libxmedia_svp.so
endef
endif
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0644 $(@D)/libraries/gk7206v100/xmedia_msensor/libxmedia_msensor.so \
		$(TARGET_DIR)/usr/lib/libxmedia_msensor.so
	$(HISILICON_OPENSDK_INSTALL_GK7206_EXTRAS)
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/gk7206v100/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
	$(foreach a,$(HISILICON_OPENSDK_AINR_gk7206v100), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/gk7206v100/$(word 1,$(subst :, ,$(a)))/$(word 3,$(subst :, ,$(a))).xmm \
			$(TARGET_DIR)/usr/share/aiisp/$(word 2,$(subst :, ,$(a)))/$(word 3,$(subst :, ,$(a))).xmm ; \
	)
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for ko in $(@D)/kernel/open_*.ko; do \
		[ -f $${ko} ] || continue; \
		$(TARGET_STRIP) --strip-unneeded --remove-section=.comment --remove-section=.note $${ko}; \
		$(INSTALL) -m 644 -t $(HISILICON_OPENSDK_KMOD_DST) $${ko} || exit 1; \
	done
endef

# For hi3516cv6xx: V5 — install opensdk .ko directly to hisilicon/ keeping
# the open_* names. load_hisilicon (rewritten) drives `modprobe open_*`.
# Sensor .so files built from source under libraries/sensor/hi3516cv6xx/
# get installed to /usr/lib/sensors/, overwriting any prebuilt vendor
# copies that hisilicon-osdrv-hi3516cv6xx may also have installed.
# The .ko are installed unstripped: Buildroot's target-finalize skips *.ko on
# purpose, and nothing here strips them either, so every module ships its
# .symtab, .strtab and a .comment for each object file. --strip-unneeded keeps
# every symbol a relocation or __ksymtab needs (INSTALL_MOD_STRIP=1 in the
# kernel is the same operation); the rest is dead weight on a NOR part.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv6xx)
HISILICON_OPENSDK_KMOD_DST = $(HISILICON_OPENSDK_KMOD_BASE)
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for ko in $(@D)/kernel/open_*.ko; do \
		[ -f $${ko} ] || continue; \
		$(TARGET_STRIP) --strip-unneeded --remove-section=.comment --remove-section=.note $${ko}; \
		$(INSTALL) -m 644 -t $(HISILICON_OPENSDK_KMOD_DST) $${ko}; \
	done
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
endef

# hi3519dv500: V5 aarch64 — same as cv6xx, install open_*.ko verbatim
# (load_hisilicon drives `modprobe open_*`) + the source-built sensor .so.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3519dv500)
HISILICON_OPENSDK_KMOD_DST = $(HISILICON_OPENSDK_KMOD_BASE)
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for ko in $(@D)/kernel/open_*.ko; do \
		[ -f $${ko} ] && $(INSTALL) -m 644 -t $(HISILICON_OPENSDK_KMOD_DST) $${ko} || true; \
	done
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
endef

else ifeq ($(OPENIPC_SOC_FAMILY),hi3520dv200)
# hi3520dv200: V2-era 4-channel analog DVR SoC. Kernel 3.0.8. No
# sensor blobs (NVP6114 analog video decoder kernel module is built
# from source instead — see open_nvp6134_ex.ko below).
#
# Vendor osdrv ships ~30 blobs in /lib/modules/3.0.8/hisilicon/. The
# initial source mirror only replaces the four that load_hisilicon
# actually insmods today — minimal blast radius for the first smoke
# test. The MPP video pipeline (hi3520D_base/sys/viu/vpss/vou/venc/…)
# stays as vendor blobs because vendor never released V2 MPP source.
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/3.0.8/hisilicon
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	$(INSTALL) -m 644 $(@D)/kernel/open_mmz.ko          $(HISILICON_OPENSDK_KMOD_DST)/mmz.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_hi_user.ko       $(HISILICON_OPENSDK_KMOD_DST)/hiuser.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_gpioi2c.ko       $(HISILICON_OPENSDK_KMOD_DST)/gpioi2c.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_nvp6134_ex.ko    $(HISILICON_OPENSDK_KMOD_DST)/nvp6134_ex.ko
	$(HISILICON_OPENSDK_HI3520DV200_WDT)
endef

# The watchdog, for vigil: vigild feeds /dev/watchdog while its threads
# turn, and load_hisilicon loads wdt.ko when it is there. The fixed driver
# (magic close, a real timeout, the kernel thread feeding only until the
# first open); other hi3520dv200 images keep going without one.
ifeq ($(BR2_PACKAGE_VIGIL),y)
define HISILICON_OPENSDK_HI3520DV200_WDT
	$(INSTALL) -m 644 $(@D)/kernel/open_wdt.ko $(HISILICON_OPENSDK_KMOD_DST)/wdt.ko
endef
endif

# hi3536dv100: the NVR's whole module set comes from openhisilicon -- OSAL and
# wdt from the SDK's source, the MPP modules relinked from the SDK's .ko files
# (OpenIPC/openhisilicon#266, #268). Installed as open_*.ko, which
# load_hisilicon reaches with `modprobe open_<m>`, as on cv6xx; only the ones it
# loads ship. Stripped as on cv6xx: target-finalize leaves *.ko alone.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3536dv100)
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/4.9.37/hisilicon
HISILICON_OPENSDK_HI3536DV100_KO = osal wdt base sys vdec vfmw jpegd tde region \
	vgs vpss vou hifb hdmi venc chnl jpege aio ai ao aenc adec acodec \
	tlv_320aic31
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for m in $(HISILICON_OPENSDK_HI3536DV100_KO); do \
		$(TARGET_STRIP) --strip-unneeded --remove-section=.comment --remove-section=.note \
			-o $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko $(@D)/kernel/open_$$m.ko || exit 1; \
		chmod 644 $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko; \
	done
endef

# hi3521dv100 (Hi3521DV100, Hi3520DV400): as hi3536dv100, on its 3.18 kernel.
# OSAL and wdt from the SDK's source, the MPP modules relinked from its .ko
# files; only the ones load_hisilicon loads ship.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3521dv100)
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/3.18.20/hisilicon
HISILICON_OPENSDK_HI3521DV100_KO = osal wdt base sys vdec vfmw jpegd tde region \
	vgs viu vpss vou hifb hdmi rc venc chnl vedu h264e h265e jpege vda ive \
	aio ai ao aenc adec
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for m in $(HISILICON_OPENSDK_HI3521DV100_KO); do \
		$(TARGET_STRIP) --strip-unneeded --remove-section=.comment --remove-section=.note \
			-o $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko $(@D)/kernel/open_$$m.ko || exit 1; \
		chmod 644 $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko; \
	done
endef

# hi3536cv100: as hi3521dv100 (the same die and kernel), from the module set
# of its own SDK (Hi3536CV100_SDK_V1.0.4.0), which has no viu: the chip has
# no video input.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3536cv100)
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/3.18.20/hisilicon
HISILICON_OPENSDK_HI3536CV100_KO = osal wdt base sys vdec vfmw jpegd tde region \
	vgs vpss vou hifb hdmi rc venc chnl vedu h264e h265e jpege vda ive \
	aio ai ao aenc adec tlv_320aic31
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for m in $(HISILICON_OPENSDK_HI3536CV100_KO); do \
		$(TARGET_STRIP) --strip-unneeded --remove-section=.comment --remove-section=.note \
			-o $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko $(@D)/kernel/open_$$m.ko || exit 1; \
		chmod 644 $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko; \
	done
endef

# hi3521a (Hi3521A, Hi3520DV300): as hi3536dv100 -- mmz, hi_media and the
# drivers from the SDK's source, the MPP modules relinked from its .ko files
# (OpenIPC/openhisilicon hi3521a.kbuild), installed stripped as open_*.ko for
# load_hisilicon's `modprobe open_<m>`. Only the ones it loads ship.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3521a)
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/3.10.0/hisilicon
ifeq ($(OPENIPC_SOC_MODEL),hi3531a)
# The Hi3531A (HI3521A_DIE=hi3531a): what its load_hisilicon loads.
HISILICON_OPENSDK_HI3521A_KO = mmz hiuser hi_media nvp6124 tp2823
else
# gpioi2c: the decoder's bus where the board puts it on two GPIOs the I2C0
# controller cannot drive (load_hisilicon's ad_attach).
HISILICON_OPENSDK_HI3521A_KO = mmz hiuser hi_media base sys vdec vfmw jpegd \
	tde region vgs viu vpss vou hifb hdmi rc venc chnl h264e jpege vda ive \
	nvp6124 tp2823 gpioi2c aio ai ao aenc adec
endif
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for m in $(HISILICON_OPENSDK_HI3521A_KO); do \
		$(TARGET_STRIP) --strip-unneeded --remove-section=.comment --remove-section=.note \
			-o $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko $(@D)/kernel/open_$$m.ko || exit 1; \
		chmod 644 $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko; \
	done
endef

# hi3536v100: the drivers the Hi3536 V100 SDK has source for (OpenIPC/
# openhisilicon kernel/hi3536v100.kbuild). The closed MPP modules beside them
# come from hisilicon-osdrv-hi3536v100, which load_hisilicon loads after
# open_mmz, open_hi_media and open_hiuser.
else ifeq ($(OPENIPC_SOC_FAMILY),hi3536v100)
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/3.10.0_hi3536/hisilicon
HISILICON_OPENSDK_HI3536V100_KO = mmz hi_media hiuser hidmac hi_rtc wdt hi_ir \
	hi_cipher gpioi2c tlv_320aic31
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	for m in $(HISILICON_OPENSDK_HI3536V100_KO); do \
		$(TARGET_STRIP) --strip-unneeded --remove-section=.comment --remove-section=.note \
			-o $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko $(@D)/kernel/open_$$m.ko || exit 1; \
		chmod 644 $(HISILICON_OPENSDK_KMOD_DST)/open_$$m.ko; \
	done
endef

# hi3535 (kernel 3.4.35_hi3535) and hi3521v100 (3.0.8): the SDK's drv sources
# replace its mmz.ko and hiuser.ko, installed under the vendor names
# load_hisilicon insmods; the MPP modules stay the vendor's, from
# hisilicon-osdrv-<family>.
else ifneq ($(filter hi3535 hi3521v100,$(OPENIPC_SOC_FAMILY)),)
HISILICON_OPENSDK_KMOD_DST = $(TARGET_DIR)/lib/modules/$(if $(filter hi3535,$(OPENIPC_SOC_FAMILY)),3.4.35_hi3535,3.0.8)/hisilicon
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(HISILICON_OPENSDK_KMOD_DST)
	$(INSTALL) -m 644 $(@D)/kernel/open_mmz.ko          $(HISILICON_OPENSDK_KMOD_DST)/mmz.ko
	$(INSTALL) -m 644 $(@D)/kernel/open_hi_user.ko      $(HISILICON_OPENSDK_KMOD_DST)/hiuser.ko
endef

else
define HISILICON_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib/sensors
	$(foreach s,$(HISILICON_OPENSDK_SENSORS), \
		$(INSTALL) -D -m 0644 $(@D)/libraries/sensor/$(OPENIPC_SOC_FAMILY)/$(s).so $(TARGET_DIR)/usr/lib/sensors ; \
	)
endef
endif

$(eval $(kernel-module))

# The cv500 neo variant ships every vendor module TWICE, and the wipe in the
# hook below does not catch it. That board's kernel is the 7.x
# `upstream-patches` tree, where buildroot's kernel-module install lands the
# .ko in updates/ rather than the extra/ the wipe clears; INSTALL_TARGET_CMDS
# then copies the same open_*.ko set into hisilicon/. kmod searches "updates"
# ahead of everything else, so updates/ is the copy modprobe resolves and
# depmod indexes, and the hisilicon/ set is bytes nothing can reach. On
# hi3516av300_neo that is 45 modules and 5.4 MB of .ko -- ~1520KB of squashfs,
# and what put the board 16KB over its 8192KB cap in the 2026-09-14 nightly
# (run 34874636710). Verified against that run's own published image:
# in openipc.hi3516av300-nor-neo.tgz the hisilicon/ names are a pure subset of
# updates/, and modules.dep names updates/ 156 times and hisilicon/ never.
#
# Scoped to cv500+neo deliberately, because the same duplication has the
# opposite answer elsewhere. The 4.9 boards of every family below put the
# kernel-module copies in extra/, have no updates/ directory at all, and so
# hisilicon/ is their only -- live -- copy. The cv300 neo board does have both
# directories, but its install block RENAMES the modules to hi3516cv300_*/hi_*
# in hisilicon/, names that appear nowhere in updates/ and that its
# load_hisilicon insmods by filename, so there hisilicon/ is the live set and
# updates/ is the dead one. The other neo boards are tracked in issue #2420
# rather than swept up here.
ifeq ($(OPENIPC_SOC_FAMILY),hi3516cv500)
ifeq ($(OPENIPC_VARIANT),neo)
HISILICON_OPENSDK_DEDUP_CV500_NEO = rm -rf $(TARGET_DIR)/lib/modules/*/hisilicon
endif
endif

# Run as a target-finalize hook so it operates on the *merged* $(TARGET_DIR),
# which is the authoritative tree in both per-package and non-per-package modes.
#
# Three things happen here:
#
# 1. (per-package mode only) Re-apply our lib/modules/ onto the merged target.
#    target-finalize merges per-package/*/target/ in $(sort $(PACKAGES)) order,
#    which is alphabetical, not dependency order. That lets hisilicon-osdrv-*
#    clobber the hisilicon/<vendor>.ko files we install here, even though
#    HISILICON_OPENSDK_DEPENDENCIES sequences us after osdrv during build.
#
# 2. Wipe the source-named open_*.ko copies the kernel-module install leaves
#    in extra/. We rename them to vendor names in INSTALL_TARGET_CMDS; the
#    originals would otherwise be registered in modules.dep by depmod.
#
# 3. Re-run depmod. LINUX_RUN_DEPMOD is registered earlier in
#    TARGET_FINALIZE_HOOKS (linux package is processed before this one), so
#    it has already executed by the time we get here — we need a second pass
#    so modules.dep reflects the post-cleanup state.
# hi3516cv6xx_lite has a 5120 KB rootfs slot in the cv610 u-boot's partition
# table and the V5 module set is a third of it. Eight of the 42 modules are
# never loaded on this family: load_hisilicon has no modprobe for adc, aiisp,
# devstat, spi_dma_transfer, user, user_proc or uvc, and open_svac3e (the SVAC3
# encoder) is only probed on the 20g/00s/00g dies, for a codec majestic has no
# code for. 60 KB of squashfs together; ultimate keeps all of them.
ifeq ($(OPENIPC_SOC_MODEL)/$(OPENIPC_VARIANT),hi3516cv6xx/lite)
define HISILICON_OPENSDK_PRUNE_CV6XX_LITE
	for m in adc aiisp devstat spi_dma_transfer user user_proc uvc svac3e; do \
		rm -f $(TARGET_DIR)/lib/modules/*/hisilicon/open_$$m.ko; \
	done
endef
endif

ifneq ($(filter hi3516cv500 hi3516cv200 hi3516cv100 hi3516av100 hi3519v101 hi3516cv300 hi3520dv200 hi3536dv100 hi3521dv100 hi3536cv100 hi3521a hi3536v100 hi3535 hi3521v100 hi3516cv6xx hi3519dv500,$(OPENIPC_SOC_FAMILY)),)
define HISILICON_OPENSDK_FINALIZE_MODULES
	$(if $(BR2_PER_PACKAGE_DIRECTORIES),rsync -a $(PER_PACKAGE_DIR)/hisilicon-opensdk/target/lib/modules/ $(TARGET_DIR)/lib/modules/)
	rm -rf $(TARGET_DIR)/lib/modules/*/extra/open_*.ko
	$(HISILICON_OPENSDK_DEDUP_CV500_NEO)
	$(HISILICON_OPENSDK_PRUNE_CV6XX_LITE)
	$(LINUX_RUN_DEPMOD)
endef
HISILICON_OPENSDK_TARGET_FINALIZE_HOOKS += HISILICON_OPENSDK_FINALIZE_MODULES
endif

# For gk7205v200: peripherals (osal, isp, mipi_rx, sys_config, sensor_*,
# pwm, wdt, piris, hwrng, adc) stay in /lib/modules/<kver>/extra/ as
# open_*.ko — load_goke `modprobe open_<mod>` finds them there. The V4
# heavy modules are renamed-installed into /lib/modules/<kver>/goke/
# under their gk7205v200_*.ko names; the source-named copies the
# kernel-module default install drops in extra/ would otherwise double
# up disk usage and push the rootfs over the NOR partition. Wipe those.
ifeq ($(OPENIPC_SOC_FAMILY),gk7205v200)
define HISILICON_OPENSDK_FINALIZE_MODULES_GK7205V200
	$(if $(BR2_PER_PACKAGE_DIRECTORIES),rsync -a $(PER_PACKAGE_DIR)/hisilicon-opensdk/target/lib/modules/ $(TARGET_DIR)/lib/modules/)
	for mod in acodec adec aenc ai aio ao base chnl h264e h265e ive jpege \
		rc rgn sys vedu venc vgs vi vpss; do \
		rm -f $(TARGET_DIR)/lib/modules/*/extra/open_$${mod}.ko; \
	done
	rm -f $(TARGET_DIR)/lib/modules/*/extra/open_ive_neo.ko
	$(LINUX_RUN_DEPMOD)
endef
HISILICON_OPENSDK_TARGET_FINALIZE_HOOKS += HISILICON_OPENSDK_FINALIZE_MODULES_GK7205V200
endif

# For gk7205v500 and gk7206v100: every module is installed again into goke/
# (renamed, or stripped), so the copies the kernel-module install left in
# extra/ are duplicates; drop them all.
ifneq ($(filter $(OPENIPC_SOC_FAMILY),gk7205v500 gk7206v100),)
define HISILICON_OPENSDK_FINALIZE_MODULES_GK7205V500
	$(if $(BR2_PER_PACKAGE_DIRECTORIES),rsync -a $(PER_PACKAGE_DIR)/hisilicon-opensdk/target/lib/modules/ $(TARGET_DIR)/lib/modules/)
	rm -f $(TARGET_DIR)/lib/modules/*/extra/open_*.ko
	$(LINUX_RUN_DEPMOD)
endef
HISILICON_OPENSDK_TARGET_FINALIZE_HOOKS += HISILICON_OPENSDK_FINALIZE_MODULES_GK7205V500
endif

# A module built for V4 ev200 by openhisilicon's Kbuild but never insmod'd
# on V4 — load_hisilicon doesn't reference them, majestic / userspace MPI
# doesn't call in, no init script loads it. Shipped as dead weight in
# /lib/modules/<kver>/extra/ on every ev200 lite rootfs. Skip the install
# so its bytes don't compete with majestic for the 5 MB NOR partition cap
# on boards like hi3518ev300_lite.
#
#   - open_ive_neo.ko (~12 KB)  — cv500-targeted experimental, also
#                                  compiles for V4; the .c grew from
#                                  66 KB → 130 KB source in recent
#                                  cv500 dispatch work.
#
# Kbuild drops it in extra/ on 4.9 and in updates/ on the neo boards' 7.0
# kernel, so both are cleared; neo shipped it for a while because only
# extra/ was.
#
# It still compiles in CI (Kbuild unchanged) and cv500 keeps whatever
# subset its own kbuild includes. open_adc.ko used to be skipped here too;
# it is /dev/lsadc, the photocell input majestic's nightMode.adcReadout
# reads on this family (OpenIPC/majestic#359), so load_hisilicon and
# load_goke now load it and it ships. gk7205v200 handles the same cleanup
# inline in HISILICON_OPENSDK_FINALIZE_MODULES_GK7205V200 above — putting
# it in a separate post-hook would re-run the rsync from per-package and
# undo the goke/ rename cleanup, re-introducing 1.9 MB of heavy modules
# in extra/ on gk7205v200 lite builds.
ifeq ($(OPENIPC_SOC_FAMILY),hi3516ev200)
define HISILICON_OPENSDK_SKIP_UNUSED_EV200
	$(if $(BR2_PER_PACKAGE_DIRECTORIES),rsync -a $(PER_PACKAGE_DIR)/hisilicon-opensdk/target/lib/modules/ $(TARGET_DIR)/lib/modules/)
	rm -f $(TARGET_DIR)/lib/modules/*/extra/open_ive_neo.ko \
		$(TARGET_DIR)/lib/modules/*/updates/open_ive_neo.ko
	$(LINUX_RUN_DEPMOD)
endef
HISILICON_OPENSDK_TARGET_FINALIZE_HOOKS += HISILICON_OPENSDK_SKIP_UNUSED_EV200
endif

# hi3518ev300_lite ships with a 5 MB rootfs partition that is already at
# 5120/5120 KB on master — no margin for new sensors. Trim SP2308 (.so + .ini)
# so this board variant keeps building; other ev200/gk7205v200 variants have
# room and keep the sensor.
#
# TODO: SC500AI and GC5603 are temporarily trimmed too to absorb a recent
# majestic binary growth (+41 KB) that pushed ev300_lite past the cap.
# This breaks sysupgrade for any deployed camera using those sensors —
# the openipc.org-hosted sysupgrade payload will no longer ship their
# .so files. Address via compaction in a follow-up PR (strip flags,
# unused-symbol removal, partition rebalance) and restore the sensors.
ifeq ($(OPENIPC_SOC_MODEL)/$(OPENIPC_VARIANT),hi3518ev300/lite)
define HISILICON_OPENSDK_TRIM_SP2308
	rm -f $(TARGET_DIR)/usr/lib/sensors/libsns_sp2308.so
	rm -f $(TARGET_DIR)/etc/sensors/sp2308_i2c_1080p.ini
	rm -f $(TARGET_DIR)/usr/lib/sensors/libsns_sc500ai.so
	rm -f $(TARGET_DIR)/usr/lib/sensors/libsns_gc5603.so
endef
HISILICON_OPENSDK_TARGET_FINALIZE_HOOKS += HISILICON_OPENSDK_TRIM_SP2308
endif

$(eval $(generic-package))

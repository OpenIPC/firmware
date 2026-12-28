################################################################################
#
# vigil
#
################################################################################

VIGIL_SITE_METHOD = git
VIGIL_SITE = https://github.com/openipc/vigil
# vigil is in active development: the image builds its main branch as it is,
# as the other OpenIPC packages that follow a branch do.
VIGIL_VERSION = HEAD
# LVGL, cJSON and CivetWeb are submodules (third_party/).
VIGIL_GIT_SUBMODULES = YES
VIGIL_LICENSE = GPL-3.0-or-later, MIT (LVGL, cJSON, CivetWeb)
VIGIL_LICENSE_FILES = LICENSE third_party/lvgl/LICENCE.txt \
	third_party/cJSON/LICENSE third_party/civetweb/LICENSE.md

VIGIL_CONF_OPTS = -DBUILD_TESTING=OFF

# vigil's version is the date of its last commit, with the commit's short hash.
# The sources unpacked here have no .git, so both come from the clone they were
# made from: Buildroot's download cache, or VIGIL_OVERRIDE_SRCDIR. Read when
# vigil is configured, after the download; without a clone vigil takes the
# date from its files.
VIGIL_CLONE = $(or $(VIGIL_OVERRIDE_SRCDIR),$(VIGIL_DL_DIR)/git)
VIGIL_COMMIT = $(shell test -e $(VIGIL_CLONE)/.git && \
	TZ=UTC git -C $(VIGIL_CLONE) log -1 --abbrev=7 \
	--date=format-local:%y.%m.%d --format='-DVIGIL_DATE=%cd -DVIGIL_HASH=%h')
VIGIL_CONF_OPTS += $(VIGIL_COMMIT)

ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3536DV100),y)
# Built against the SDK headers openhisilicon carries and the shared libmpi.so
# family hisilicon-osdrv-hi3536dv100 ships, both Hi3536DV100_SDK_V2.0.2.0, so
# vigild and the relinked modules agree on every ioctl.
VIGIL_DEPENDENCIES = hisilicon-opensdk hisilicon-osdrv-hi3536dv100
VIGIL_CONF_OPTS += \
	-DVIGIL_PLATFORM=hi3536dv100 \
	-DHI3536DV100_INCLUDE_DIR=$(HISILICON_OPENSDK_DIR)/kernel/include/hi3536dv100 \
	-DHI3536DV100_LIB_DIR=$(HISILICON_OSDRV_HI3536DV100_PKGDIR)/files/lib
endif

ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3520DV200),y)
# The toolchain's sdk/ carries the Hi3520D_MPP_V2.0.5.1 headers and the same
# glibc-built libmpi.so family hisilicon-osdrv-hi3520dv200 installs, plus the
# glibc-compat libraries that let a musl vigild load them.
VIGIL_DEPENDENCIES = hisilicon-osdrv-hi3520dv200
VIGIL_CONF_OPTS += \
	-DVIGIL_PLATFORM=hi3520dv200 \
	-DHI3520DV200_TOOLCHAIN_SDK=$(TOOLCHAIN_EXTERNAL_INSTALL_DIR)
endif

ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3521A),y)
# Hi3521A and Hi3520DV300: the SDK headers openhisilicon carries and the
# static MPP archives hisilicon-osdrv-hi3521a keeps (Hi3521A_SDK_V1.0.5.0),
# linked into vigild: the SDK's shared libraries are uClibc-only. The
# model (hi3521a or hi3520dv300: one die, half the VI ports) sizes the Mode.
VIGIL_DEPENDENCIES = hisilicon-opensdk hisilicon-osdrv-hi3521a
VIGIL_CONF_OPTS += \
	-DVIGIL_PLATFORM=hi3521a \
	-DHI3521A_MODEL=$(call qstrip,$(BR2_OPENIPC_SOC_MODEL)) \
	-DHI3521A_INCLUDE_DIR=$(HISILICON_OPENSDK_DIR)/kernel/include/hi3521a \
	-DHI3521A_LIB_DIR=$(HISILICON_OSDRV_HI3521A_PKGDIR)/files/lib
endif

ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3521DV100),y)
# Hi3521DV100 and Hi3520DV400: the SDK headers openhisilicon carries (the
# toolchain's sdk/include holds an older SDK's), and from the toolchain's
# sdk/lib the glibc-built libmpi.so family hisilicon-osdrv-hi3521dv100
# installs (Hi3521DV100_SDK_V2.0.4.0) with the glibc-compat libraries that
# let a musl vigild load them. The model (one die, half the VI ports on
# the Hi3520DV400) sizes the Mode.
VIGIL_DEPENDENCIES = hisilicon-opensdk hisilicon-osdrv-hi3521dv100
VIGIL_CONF_OPTS += \
	-DVIGIL_PLATFORM=hi3521dv100 \
	-DHI3521DV100_MODEL=$(call qstrip,$(BR2_OPENIPC_SOC_MODEL)) \
	-DHI3521DV100_INCLUDE_DIR=$(HISILICON_OPENSDK_DIR)/kernel/include/hi3521dv100 \
	-DHI3521DV100_LIB_DIR=$(TOOLCHAIN_EXTERNAL_INSTALL_DIR)/sdk/lib
endif

ifeq ($(BR2_PACKAGE_HISILICON_OSDRV_HI3536CV100),y)
# Hi3536CV100: vigil's hi3521dv100 platform (the same die) as its third
# model, built against the SDK headers openhisilicon carries
# (Hi3536CV100_SDK_V1.0.4.0) and the static MPP archives
# hisilicon-osdrv-hi3536cv100 keeps, linked into vigild: the SDK's shared
# libraries are uClibc-only.
VIGIL_DEPENDENCIES = hisilicon-opensdk hisilicon-osdrv-hi3536cv100
VIGIL_CONF_OPTS += \
	-DVIGIL_PLATFORM=hi3521dv100 \
	-DHI3521DV100_MODEL=hi3536cv100 \
	-DHI3521DV100_INCLUDE_DIR=$(HISILICON_OPENSDK_DIR)/kernel/include/hi3536cv100 \
	-DHI3521DV100_LIB_DIR=$(HISILICON_OSDRV_HI3536CV100_PKGDIR)/files/lib
endif

ifeq ($(BR2_PACKAGE_SIGMASTAR_OSDRV_INFINITY2M),y)
# The MI headers opensigmastar carries for the i2m NVR SDK libraries that
# sigmastar-osdrv-infinity2m ships.
VIGIL_DEPENDENCIES = sigmastar-opensdk sigmastar-osdrv-infinity2m
VIGIL_CONF_OPTS += \
	-DVIGIL_PLATFORM=sigmastar \
	-DSIGMASTAR_INCLUDE_DIR=$(SIGMASTAR_OPENSDK_DIR)/include/infinity2m \
	-DSIGMASTAR_LIB_DIR=$(SIGMASTAR_OSDRV_INFINITY2M_PKGDIR)/files/lib
endif

ifeq ($(BR2_PACKAGE_INGENIC_A1MEDIA),y)
# Ingenic A1: openingenic's decoder and scaler library, the kernel's DRM
# driver through libdrm, and its sound cards through ALSA. The library is
# linked in: ingenic-a1media puts only its tools on the board.
VIGIL_DEPENDENCIES = ingenic-a1media libdrm alsa-lib
VIGIL_CONF_OPTS += \
	-DVIGIL_PLATFORM=a1 \
	-DA1MEDIA_LIBRARY=$(STAGING_DIR)/usr/lib/liba1media.a
endif

ifeq ($(BR2_PACKAGE_OPENNOVATEK),y)
# Novatek (NT98331, NT98332, ...): the open libhdal and its headers that
# opennovatek installs into staging, built for the board's family.
VIGIL_DEPENDENCIES = opennovatek
VIGIL_CONF_OPTS += \
	-DVIGIL_PLATFORM=novatek \
	-DNOVATEK_HDAL_INCLUDE_DIR=$(STAGING_DIR)/usr/include/hdal \
	-DNOVATEK_HDAL_LIB=$(STAGING_DIR)/usr/lib/libhdal.so
endif

ifeq ($(BR2_PACKAGE_XIONGMAI_OPENSDK_DVR),y)
# Xiongmai's NVRs (XM8536D): openxiongmai's open modules, which vigil calls
# through their ioctls (open_vo, open_mmz, open_i2s); no library to link.
VIGIL_DEPENDENCIES = xiongmai-opensdk-dvr
VIGIL_CONF_OPTS += -DVIGIL_PLATFORM=xiongmai
endif

# The configuration file is YAML, read with libyaml.
VIGIL_DEPENDENCIES += libyaml

# The passwords vigild keeps (cameras', users', root's) are sealed with
# AES-256-GCM from libmbedcrypto under /etc/vigil.key (docs/security.md).
VIGIL_DEPENDENCIES += mbedtls-openipc

# Camera sound: AAC (faad2, GPL-2.0-or-later) and Opus (libopus, BSD).
VIGIL_DEPENDENCIES += faad2 opus

# RTMP pushes: the cameras' G.711 or Opus as AAC (vo-aacenc, Apache-2.0);
# rtmps:// through mbedTLS (mbedtls-openipc, above).
VIGIL_DEPENDENCIES += vo-aacenc

# RAID: md and its personalities as modules (none of them in the kernel's
# image, which the bootloaders of these boards read only 2 MB of), and
# mdadm, which vigild runs to make, assemble and repair the arrays. vigild
# loads the modules itself before it runs mdadm. RAID 6 is left out: it
# needs four disks for two disks' worth of room, and these boards have one
# SATA port. mdmon, which mdadm's install-bin adds, serves only external
# (IMSM, DDF) metadata, which vigild never makes.
ifeq ($(BR2_PACKAGE_VIGIL_RAID),y)
VIGIL_DEPENDENCIES += mdadm
define VIGIL_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_MD)
	$(call KCONFIG_SET_OPT,CONFIG_BLK_DEV_MD,m)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MD_LINEAR)
	$(call KCONFIG_SET_OPT,CONFIG_MD_RAID0,m)
	$(call KCONFIG_SET_OPT,CONFIG_MD_RAID1,m)
	$(call KCONFIG_SET_OPT,CONFIG_MD_RAID10,m)
	$(call KCONFIG_SET_OPT,CONFIG_MD_RAID456,m)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MD_MULTIPATH)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MD_FAULTY)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MD_CLUSTER)
	$(call KCONFIG_DISABLE_OPT,CONFIG_BCACHE)
	$(call KCONFIG_DISABLE_OPT,CONFIG_BLK_DEV_DM)
endef
# At the end: with per-package directories mdadm's own copy would bring it
# back.
define VIGIL_REMOVE_MDMON
	rm -f $(TARGET_DIR)/sbin/mdmon
endef
VIGIL_TARGET_FINALIZE_HOOKS += VIGIL_REMOVE_MDMON
endif

# No /etc/vigil.yaml in the image: S95vigil has the vigild built here write
# its defaults there at the first start (vigild -f /dev/null -K 0 -w), so the
# file always matches the vigild of the image, whatever main was when it was
# built.
define VIGIL_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -D $(@D)/vigild $(TARGET_DIR)/usr/bin/vigild
	$(INSTALL) -m 755 -D $(VIGIL_PKGDIR)/files/S95vigil $(TARGET_DIR)/etc/init.d/S95vigil
	rm -f $(TARGET_DIR)/etc/vigil.json $(TARGET_DIR)/etc/vigil.yaml
endef

$(eval $(cmake-package))

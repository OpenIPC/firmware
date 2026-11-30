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

ifeq ($(BR2_PACKAGE_SIGMASTAR_OSDRV_INFINITY2M),y)
# The MI headers opensigmastar carries for the i2m NVR SDK libraries that
# sigmastar-osdrv-infinity2m ships.
VIGIL_DEPENDENCIES = sigmastar-opensdk sigmastar-osdrv-infinity2m
VIGIL_CONF_OPTS += \
	-DVIGIL_PLATFORM=sigmastar \
	-DSIGMASTAR_INCLUDE_DIR=$(SIGMASTAR_OPENSDK_DIR)/include/infinity2m \
	-DSIGMASTAR_LIB_DIR=$(SIGMASTAR_OSDRV_INFINITY2M_PKGDIR)/files/lib
endif

# The configuration file is YAML, read with libyaml.
VIGIL_DEPENDENCIES += libyaml

# The passwords vigild keeps (cameras', users', root's) are sealed with
# AES-256-GCM from libmbedcrypto under /etc/vigil.key (docs/security.md).
VIGIL_DEPENDENCIES += mbedtls-openipc

# Camera sound: AAC (faad2, GPL-2.0-or-later) and Opus (libopus, BSD).
VIGIL_DEPENDENCIES += faad2 opus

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

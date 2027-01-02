################################################################################
#
# allwinner-opensdk
#
################################################################################

ALLWINNER_OPENSDK_VERSION = bcf115a64b52c78c77b4d8cb293ef27ad81e57bc
ALLWINNER_OPENSDK_SITE = $(call github,openipc,openallwinner,$(ALLWINNER_OPENSDK_VERSION))
ALLWINNER_OPENSDK_LICENSE = GPL-2.0 (modules), MIT (libraries), BSD-3-Clause (OpenVQE)

# The submodule libraries/openvqe, which GitHub's archives leave out
ALLWINNER_OPENSDK_OPENVQE_VERSION = ad383ece71cf351b6ccf6ee3304686bc566b5ce5
ALLWINNER_OPENSDK_OPENVQE = openvqe-$(ALLWINNER_OPENSDK_OPENVQE_VERSION).tar.gz
ALLWINNER_OPENSDK_EXTRA_DOWNLOADS = \
	$(call github,openipc,openvqe,$(ALLWINNER_OPENSDK_OPENVQE_VERSION))/$(ALLWINNER_OPENSDK_OPENVQE)

define ALLWINNER_OPENSDK_EXTRACT_OPENVQE
	mkdir -p $(@D)/libraries/openvqe
	$(TAR) -xzf $(ALLWINNER_OPENSDK_DL_DIR)/$(ALLWINNER_OPENSDK_OPENVQE) \
		--strip-components=1 -C $(@D)/libraries/openvqe
endef
ALLWINNER_OPENSDK_POST_EXTRACT_HOOKS += ALLWINNER_OPENSDK_EXTRACT_OPENVQE

ALLWINNER_OPENSDK_MODULES = vin ve audio g2d ise npu
ALLWINNER_OPENSDK_CODECS = h264 h265 jpeg

ALLWINNER_OPENSDK_MODULE_SUBDIRS = $(addprefix kernel/v831/,$(ALLWINNER_OPENSDK_MODULES))
ALLWINNER_OPENSDK_MODULE_MAKE_OPTS = INSTALL_MOD_DIR=allwinner

ALLWINNER_OPENSDK_LIB_MAKE = $(TARGET_MAKE_ENV) $(MAKE) -C $(@D)/libraries \
	CROSS_COMPILE="$(TARGET_CROSS)" CODECS="$(ALLWINNER_OPENSDK_CODECS)" \
	OPENVQE=$(@D)/libraries/openvqe

define ALLWINNER_OPENSDK_BUILD_CMDS
	$(ALLWINNER_OPENSDK_LIB_MAKE) DESTDIR=$(@D)/staging install-dev
	$(TARGET_CC) -Os -s -std=gnu11 -D_GNU_SOURCE -DREAL_ENC -pthread \
		-I$(@D)/staging/usr/include/aw_mpp -o $(@D)/streamer $(@D)/tests/mpp/streamer.c \
		-L$(@D)/staging/usr/lib -law_mpp -lm
endef

define ALLWINNER_OPENSDK_INSTALL_TARGET_CMDS
	$(ALLWINNER_OPENSDK_LIB_MAKE) DESTDIR=$(TARGET_DIR) install-target
	$(INSTALL) -D -m 644 $(@D)/libraries/openvqe/LICENSE \
		$(TARGET_DIR)/usr/share/licenses/openvqe/LICENSE
	$(INSTALL) -D -m 755 $(@D)/streamer $(TARGET_DIR)/usr/bin/streamer
	$(INSTALL) -D -m 755 $(ALLWINNER_OPENSDK_PKGDIR)/files/load_allwinner \
		$(TARGET_DIR)/usr/bin/load_allwinner
	$(INSTALL) -D -m 755 $(ALLWINNER_OPENSDK_PKGDIR)/files/S95streamer \
		$(TARGET_DIR)/etc/init.d/S95streamer
endef

$(eval $(kernel-module))

# The development overlays, whose nodes the kernel's device tree has
define ALLWINNER_OPENSDK_REMOVE_OVERLAYS
	rm -f $(TARGET_DIR)/lib/modules/*/allwinner/vin_dt.ko \
		$(TARGET_DIR)/lib/modules/*/allwinner/v831-audio-ovl.ko
endef
ALLWINNER_OPENSDK_POST_INSTALL_TARGET_HOOKS += ALLWINNER_OPENSDK_REMOVE_OVERLAYS

$(eval $(generic-package))

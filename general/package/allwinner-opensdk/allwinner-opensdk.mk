################################################################################
#
# allwinner-opensdk
#
################################################################################

ALLWINNER_OPENSDK_VERSION = bcf115a64b52c78c77b4d8cb293ef27ad81e57bc
ALLWINNER_OPENSDK_SITE = $(call github,openipc,openallwinner,$(ALLWINNER_OPENSDK_VERSION))
ALLWINNER_OPENSDK_LICENSE = GPL-2.0 (modules), MIT (libraries), BSD-3-Clause (OpenVQE)

ALLWINNER_OPENSDK_MODULES = vin ve audio g2d ise npu

ALLWINNER_OPENSDK_MODULE_SUBDIRS = $(addprefix kernel/v831/,$(ALLWINNER_OPENSDK_MODULES))
ALLWINNER_OPENSDK_MODULE_MAKE_OPTS = INSTALL_MOD_DIR=allwinner

# majestic has the libraries inside, OpenVQE too: their licences come with it,
# and the sensors' ISP tunings it reads
define ALLWINNER_OPENSDK_INSTALL_TARGET_CMDS
	$(INSTALL) -d -m 755 $(TARGET_DIR)/usr/share/isp
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/isp $(@D)/libraries/isp/tuning/*.conf
	$(INSTALL) -D -m 644 $(@D)/LICENSES/MIT \
		$(TARGET_DIR)/usr/share/licenses/openallwinner/LICENSE
	$(INSTALL) -D -m 644 $(@D)/LICENSES/BSD-3-Clause \
		$(TARGET_DIR)/usr/share/licenses/openvqe/LICENSE
	$(INSTALL) -D -m 755 $(ALLWINNER_OPENSDK_PKGDIR)/files/load_allwinner \
		$(TARGET_DIR)/usr/bin/load_allwinner
endef

$(eval $(kernel-module))

# The development overlays, whose nodes the kernel's device tree has
define ALLWINNER_OPENSDK_REMOVE_OVERLAYS
	rm -f $(TARGET_DIR)/lib/modules/*/allwinner/vin_dt.ko \
		$(TARGET_DIR)/lib/modules/*/allwinner/v831-audio-ovl.ko
endef
ALLWINNER_OPENSDK_POST_INSTALL_TARGET_HOOKS += ALLWINNER_OPENSDK_REMOVE_OVERLAYS

$(eval $(generic-package))

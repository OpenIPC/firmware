################################################################################
#
# ingenic-opensdk
#
################################################################################

INGENIC_OPENSDK_SITE = $(call github,openipc,openingenic,$(INGENIC_OPENSDK_VERSION))
# The boards with Linux 7.3 need the sources that build for it; the others stay
# where they are.
ifeq ($(BR2_PACKAGE_INGENIC_MAINLINE),y)
INGENIC_OPENSDK_VERSION = 19c94fee2172d92a34f56c3afb3ddcfa3cd2e67d
else
INGENIC_OPENSDK_VERSION = 7c36f8060d49246708834b58304e928a696a14b0
endif

INGENIC_OPENSDK_LICENSE = GPL-3.0
INGENIC_OPENSDK_LICENSE_FILES = LICENSE

INGENIC_OPENSDK_MODULE_SUBDIRS = kernel
INGENIC_OPENSDK_MODULE_MAKE_OPTS = \
	SOC=$(OPENIPC_SOC_MODEL) \
	SNS=$(OPENIPC_SNS_MODEL) \
	INSTALL_MOD_PATH=$(TARGET_DIR) \
	INSTALL_MOD_DIR=ingenic

$(eval $(kernel-module))
$(eval $(generic-package))

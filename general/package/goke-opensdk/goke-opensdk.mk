################################################################################
#
# goke-opensdk
#
################################################################################

GOKE_OPENSDK_SITE = $(call github,openipc,opengoke,$(GOKE_OPENSDK_VERSION))
GOKE_OPENSDK_VERSION = ceb46bdd4f26d5aa33cd8dfb46edfefbe2d9069a

GOKE_OPENSDK_LICENSE = GPL-2.0
GOKE_OPENSDK_LICENSE_FILES = LICENSE

# hal.ko, hw_crypto.ko and media.ko go where load_goke looks for them;
# goke-osdrv-gk710x leaves the vendor's three out when this is selected.
GOKE_OPENSDK_MODULE_SUBDIRS = kernel/gk710x
GOKE_OPENSDK_MODULE_MAKE_OPTS = INSTALL_MOD_DIR=goke

$(eval $(kernel-module))
$(eval $(generic-package))

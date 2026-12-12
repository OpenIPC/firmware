################################################################################
#
# ssv615x-openipc
#
################################################################################

SSV615X_OPENIPC_SITE = $(call github,openipc,ssv6x5x,$(SSV615X_OPENIPC_VERSION))
SSV615X_OPENIPC_VERSION = 7f27e6e2e0ebc3d8b8ab98211e72c4fb78ef464e

SSV615X_OPENIPC_LICENSE = GPL-2.0
SSV615X_OPENIPC_LICENSE_FILES = COPYING

SSV615X_OPENIPC_MODULE_MAKE_OPTS = \
	KSRC=$(LINUX_DIR)

define SSV615X_OPENIPC_DROP_WERROR
	$(SED) '/^ccflags-y += -Werror/d' $(@D)/config_common.mak
endef
SSV615X_OPENIPC_POST_PATCH_HOOKS += SSV615X_OPENIPC_DROP_WERROR

$(eval $(kernel-module))
$(eval $(generic-package))

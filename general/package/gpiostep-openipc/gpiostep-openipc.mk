################################################################################
#
# gpiostep-openipc
#
################################################################################

GPIOSTEP_OPENIPC_VERSION = 1.0
GPIOSTEP_OPENIPC_SITE_METHOD = local
GPIOSTEP_OPENIPC_SITE = $(GPIOSTEP_OPENIPC_PKGDIR)/src
GPIOSTEP_OPENIPC_LICENSE = GPL-2.0

# Build the userspace CLI; the .ko is built/installed by the kernel-module infra.
define GPIOSTEP_OPENIPC_BUILD_CMDS
	$(TARGET_CC) -Os -s $(@D)/gpiostep-ctl.c -o $(@D)/gpiostep-ctl
endef

define GPIOSTEP_OPENIPC_INSTALL_TARGET_CMDS
	$(INSTALL) -m 0755 -D $(@D)/gpiostep-ctl $(TARGET_DIR)/usr/bin/gpiostep-ctl
endef

# FH8852V201's kernel holds GPIO 38 as a chip select of SPI1. The script frees it
# at boot, before S35modules, when /etc/modules gives it to gpiostep.
ifeq ($(call qstrip,$(BR2_OPENIPC_SOC_MODEL)),fh8852v201)
define GPIOSTEP_OPENIPC_INSTALL_MOTORPIN
	$(INSTALL) -m 0755 -D $(GPIOSTEP_OPENIPC_PKGDIR)/files/S34motorpin \
		$(TARGET_DIR)/etc/init.d/S34motorpin
endef
GPIOSTEP_OPENIPC_POST_INSTALL_TARGET_HOOKS += GPIOSTEP_OPENIPC_INSTALL_MOTORPIN
endif

# The module's built-in pin map is the GK7205V510's, and those GPIO numbers
# mean other pads on other SoCs, so only a Goke build gets it. Elsewhere the
# board's pins are given at insmod, and a load without them is refused.
ifeq ($(call qstrip,$(BR2_OPENIPC_SOC_VENDOR)),goke)
GPIOSTEP_OPENIPC_MODULE_MAKE_OPTS += GPIOSTEP_CFLAGS=-DGPIOSTEP_GK7205V510_PINS
endif

# FH885xV200 leaves a pad in the function it booted with when its GPIO is
# claimed, so the module switches each pin's pad through the kernel's pin table.
ifeq ($(call qstrip,$(BR2_OPENIPC_SOC_FAMILY)),fh8852v200)
GPIOSTEP_OPENIPC_MODULE_MAKE_OPTS += GPIOSTEP_CFLAGS=-DGPIOSTEP_FH_PINCTRL
endif

$(eval $(kernel-module))
$(eval $(generic-package))

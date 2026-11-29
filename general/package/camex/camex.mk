################################################################################
#
# camex
#
################################################################################

CAMEX_SITE = $(call github,openipc,camex,$(CAMEX_VERSION))
CAMEX_VERSION = 8379af61bfdd9b2801a29d5b1fb03daf5a3891e5
CAMEX_LICENSE = MIT
CAMEX_LICENSE_FILES = LICENSE

# The client profile: TAP networks and mesh, no server and no start page,
# which a recorder or camera does not run (camex docs/build.md). The
# toolchain's flags go in through the environment: src/Makefile appends its
# own (-std=c99, -Os, sections) to them. A 32-bit ARM build also carries
# ChaCha20 with NEON, taken only when the CPU has it.
define CAMEX_BUILD_CMDS
	CFLAGS="$(TARGET_CFLAGS)" LDFLAGS="$(TARGET_LDFLAGS)" \
		$(MAKE) -C $(@D)/src CC="$(TARGET_CC)" STRIP="$(TARGET_STRIP)" PROFILE=client
endef

define CAMEX_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -D $(@D)/src/camex $(TARGET_DIR)/usr/bin/camex
endef

$(eval $(generic-package))

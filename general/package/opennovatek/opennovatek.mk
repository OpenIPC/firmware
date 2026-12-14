################################################################################
#
# opennovatek
#
################################################################################

OPENNOVATEK_SITE = $(call github,openipc,opennovatek,$(OPENNOVATEK_VERSION))
OPENNOVATEK_VERSION = 57ea9f59223fedb423831c7c5f5752b5ee593d67

OPENNOVATEK_LICENSE = GPL-2.0 (kernel modules), GPL-2.0+ or BSD-2-Clause (libfdt in open_kdrv_fdt), IJG (the libjpeg decoder in open_kdrv_jpgdec and open_kdrv_jpg), LGPL-2.1+ (libhdal)
OPENNOVATEK_LICENSE_FILES = LICENSE drivers/na51103/kdrv_jpgdec/README libraries/hdal/libhdal/COPYING

OPENNOVATEK_INSTALL_STAGING = YES
OPENNOVATEK_DEPENDENCIES = linux

# opennovatek names each family by its die: drivers/<die> and libhdal's
# CHIPARCH.
OPENNOVATEK_CHIPARCH_na51103 = na51103
OPENNOVATEK_CHIPARCH_nt9832x = na51068
OPENNOVATEK_CHIPARCH = $(OPENNOVATEK_CHIPARCH_$(OPENIPC_SOC_FAMILY))
OPENNOVATEK_DRIVERS_DIR = $(@D)/drivers/$(OPENNOVATEK_CHIPARCH)
OPENNOVATEK_LIBHDAL_DIR = $(@D)/libraries/hdal/libhdal

# libhdal's Makefile adds its own flags (-Werror among them) to CFLAGS, so
# Buildroot's go in through the environment, not the command line.
OPENNOVATEK_LIBHDAL_MAKE = $(TARGET_MAKE_ENV) \
	CFLAGS="$(TARGET_CFLAGS)" LDFLAGS="$(TARGET_LDFLAGS)" \
	$(MAKE) -C $(OPENNOVATEK_LIBHDAL_DIR) \
	CROSS_COMPILE="$(TARGET_CROSS)" CHIPARCH=$(OPENNOVATEK_CHIPARCH)

# Every module of the die in one kbuild pass, so modpost resolves the
# symbols they export to each other. Plain kbuild rather than the
# kernel-module infrastructure, which would also install each module
# under lib/modules/<kernel>/extra: a second copy on flash.
define OPENNOVATEK_BUILD_CMDS
	$(LINUX_MAKE_ENV) $(MAKE) $(LINUX_MAKE_FLAGS) -C $(LINUX_DIR) \
		M=$(OPENNOVATEK_DRIVERS_DIR) modules
	$(OPENNOVATEK_LIBHDAL_MAKE) all
endef

# libhdal.so and libhdal.a in usr/lib, the headers in usr/include/hdal.
define OPENNOVATEK_INSTALL_STAGING_CMDS
	$(OPENNOVATEK_LIBHDAL_MAKE) install DESTDIR=$(STAGING_DIR) PREFIX=/usr
endef

# Where load_novatek looks. --strip-unneeded: with --strip-debug the
# NA51103 set alone is about 4 MiB. The load script is the board's
# (files/<model>), or the family's (files/<family>) where its boards load
# the same, and the build fails if a module it loads was not built.
OPENNOVATEK_KMOD_DST = $(TARGET_DIR)/lib/modules/$(LINUX_VERSION_PROBED)/novatek
OPENNOVATEK_LOAD_SCRIPT = $(firstword $(wildcard \
	$(OPENNOVATEK_PKGDIR)/files/$(OPENIPC_SOC_MODEL)/load_novatek \
	$(OPENNOVATEK_PKGDIR)/files/$(OPENIPC_SOC_FAMILY)/load_novatek))
# A family's boards' external RTC, made at boot where the chip answers
# (files/<family>/S01rtc: the NT98321 DVRs' BM8563, absent from their
# device trees).
OPENNOVATEK_RTC_SCRIPT = $(wildcard $(OPENNOVATEK_PKGDIR)/files/$(OPENIPC_SOC_FAMILY)/S01rtc)
# The family's interrupts spread over its cores (files/<family>/S41irq:
# NA51068's Ethernet on CPU1), after the network is up.
OPENNOVATEK_IRQ_SCRIPT = $(wildcard $(OPENNOVATEK_PKGDIR)/files/$(OPENIPC_SOC_FAMILY)/S41irq)

define OPENNOVATEK_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(OPENNOVATEK_KMOD_DST)
	for ko in $(OPENNOVATEK_DRIVERS_DIR)/*/open_*.ko; do \
		$(TARGET_CROSS)strip --strip-unneeded --remove-section=.comment \
			--remove-section=.note -o $(OPENNOVATEK_KMOD_DST)/$$(basename $$ko) $$ko || exit 1; \
		chmod 644 $(OPENNOVATEK_KMOD_DST)/$$(basename $$ko); \
	done
	test -n "$(OPENNOVATEK_LOAD_SCRIPT)"
	$(INSTALL) -m 755 -D $(OPENNOVATEK_LOAD_SCRIPT) $(TARGET_DIR)/usr/bin/load_novatek
	$(if $(OPENNOVATEK_RTC_SCRIPT),$(INSTALL) -m 755 -D $(OPENNOVATEK_RTC_SCRIPT) $(TARGET_DIR)/etc/init.d/S01rtc)
	$(if $(OPENNOVATEK_IRQ_SCRIPT),$(INSTALL) -m 755 -D $(OPENNOVATEK_IRQ_SCRIPT) $(TARGET_DIR)/etc/init.d/S41irq)
	for m in $$(sed -n '/^MODULES="/,/^"/p' $(OPENNOVATEK_LOAD_SCRIPT) | \
			sed '1d;$$d' | awk 'NF { sub(/^[?]/, "", $$1); print $$1 }'); do \
		test -f $(OPENNOVATEK_KMOD_DST)/open_$$m.ko || { \
			echo "opennovatek: load_novatek loads open_$$m.ko, which was not built" >&2; \
			exit 1; }; \
	done
	$(INSTALL) -m 755 -D $(OPENNOVATEK_LIBHDAL_DIR)/build/libhdal.so \
		$(TARGET_DIR)/usr/lib/libhdal.so.0
	ln -sf libhdal.so.0 $(TARGET_DIR)/usr/lib/libhdal.so
endef

$(eval $(generic-package))

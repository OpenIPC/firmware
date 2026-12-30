################################################################################
#
# anyka-ev300l-audio
#
################################################################################

ANYKA_EV300L_AUDIO_SITE_METHOD = local
ANYKA_EV300L_AUDIO_SITE = $(ANYKA_EV300L_AUDIO_PKGDIR)/src
ANYKA_EV300L_AUDIO_LICENSE = MIT

define ANYKA_EV300L_AUDIO_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -fPIC -shared $(TARGET_LDFLAGS) \
		-o $(@D)/libplat_ai.so $(@D)/pcm.c
endef

# Majestic opens all four SDK names, but only calls the AI and AO entry
# points. Both use the same PCM backend without the AV100 voice filters.
define ANYKA_EV300L_AUDIO_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 755 $(@D)/libplat_ai.so $(TARGET_DIR)/usr/lib/libplat_ai.so
	ln -sf libplat_ai.so $(TARGET_DIR)/usr/lib/libplat_ao.so
	ln -sf libplat_ai.so $(TARGET_DIR)/usr/lib/libplat_vqe.so
	ln -sf libplat_ai.so $(TARGET_DIR)/usr/lib/libakaudiofilter.so
endef

$(eval $(generic-package))

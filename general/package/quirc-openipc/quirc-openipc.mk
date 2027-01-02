################################################################################
#
# quirc-openipc
#
################################################################################

QUIRC_OPENIPC_SITE = $(call github,openipc,quirc,$(QUIRC_OPENIPC_VERSION))
QUIRC_OPENIPC_VERSION = HEAD

QUIRC_OPENIPC_DEPENDENCIES = libjpeg-openipc
QUIRC_OPENIPC_MAKE_OPTS = \
	CC=$(TARGET_CC) \
	AR=$(TARGET_AR)

define QUIRC_OPENIPC_BUILD_CMDS
	$(MAKE) $(QUIRC_OPENIPC_MAKE_OPTS) -C $(@D) all
endef

# ready.opus is the voice clip qrscan.sh plays once the camera has joined. It
# is the 48 kHz s16le mono recording this package shipped as ready_48k.pcm
# (#1719, still in git history), which took 92 KB of squashfs against 3 KB:
#   ffmpeg -f s16le -ar 48000 -ac 1 -i ready_48k.pcm -map_metadata -1 \
#     -fflags +bitexact -flags:a +bitexact -c:a libopus -b:a 16k ready.opus
define QUIRC_OPENIPC_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(@D)/qrscan

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/sbin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/sbin $(QUIRC_OPENIPC_PKGDIR)/files/qrscan.sh

	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/init.d
	$(INSTALL) -m 755 -t $(TARGET_DIR)/etc/init.d $(QUIRC_OPENIPC_PKGDIR)/files/S97qrscan

	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/share/openipc/sounds
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/share/openipc/sounds $(QUIRC_OPENIPC_PKGDIR)/files/ready.opus
endef

$(eval $(generic-package))

################################################################################
#
# hisilicon-osdrv-hi3521a
#
################################################################################

HISILICON_OSDRV_HI3521A_VERSION =
HISILICON_OSDRV_HI3521A_SITE =
HISILICON_OSDRV_HI3521A_LICENSE = MIT
HISILICON_OSDRV_HI3521A_LICENSE_FILES = LICENSE

# The kernel modules are built by hisilicon-opensdk: mmz, hi_media and the
# drivers from the SDK's source, the closed MPP modules relinked from its .ko
# files (Hi3521A_SDK_V1.0.5.0). The SDK's userspace libraries (libmpi and the
# rest) are built against uClibc only and cannot load on this glibc image, so
# none is installed. Their static archives (files/lib, from the same SDK) are
# kept for applications to link into themselves (vigil does): what libmpi.a
# takes from the C library links against glibc, struct stat at the 88 bytes
# both lay out on ARM.
#
# They are HiSilicon's closed libraries, kept as the SDK ships them, like the
# MPP .ko objects above: byte-identical to mpp/lib in Hi3521A_SDK_V1.0.5.0.
# vigild links all six (libmpi.a needs the other five: HDMI, JPEG and the
# voice engine with its two VQE parts); nothing else uses them.
#   sha256  9422ef72efbb33e3497b4e15db815a843bd84a1eaba2df49b11a563ccaf6147a  libmpi.a
#   sha256  c7fd8f78f99f68c976b02e2dceff245104e02140786ea6736481368aff2bded1  libhdmi.a
#   sha256  6250e4309f39452b4eca7939b32fa96bdf0b09cf72bc631e3632d498d6b3ac6c  libjpeg.a
#   sha256  09e2402e7fecee1f07509b2a47abacc2158448888f16c6a0af170a9462665592  libVoiceEngine.a
#   sha256  bd20fe86b768acb3af850baa694769bcca374f748470982c307b6cf764d47530  libupvqe.a
#   sha256  c116db327bd05f49312da32d83a7b5ef3ae1325f3ef5ac247897dddc0754ba71  libdnvqe.a
define HISILICON_OSDRV_HI3521A_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(HISILICON_OSDRV_HI3521A_PKGDIR)/files/script/*
endef

$(eval $(generic-package))

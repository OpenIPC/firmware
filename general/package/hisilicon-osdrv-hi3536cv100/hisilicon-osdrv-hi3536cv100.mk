################################################################################
#
# hisilicon-osdrv-hi3536cv100
#
################################################################################

HISILICON_OSDRV_HI3536CV100_VERSION =
HISILICON_OSDRV_HI3536CV100_SITE =
HISILICON_OSDRV_HI3536CV100_LICENSE = MIT
HISILICON_OSDRV_HI3536CV100_LICENSE_FILES = LICENSE

# The kernel modules are built by hisilicon-opensdk: OSAL and the drivers from
# the SDK's source, the closed MPP modules relinked from its .ko files
# (Hi3536CV100_SDK_V1.0.4.0). The SDK's userspace libraries (libmpi and the
# rest) are built against uClibc only (arm-hisiv500) and cannot load on this
# musl image, so none is installed. Their static archives (files/lib, from the
# same SDK) are kept for applications to link into themselves, as on
# hi3521a.
#
# They are HiSilicon's closed libraries, kept as the SDK ships them, like the
# MPP .ko objects above: byte-identical to mpp/lib in Hi3536CV100_SDK_V1.0.4.0.
# libmpi.a needs the other five: HDMI, JPEG and the voice engine with its two
# VQE parts.
#   sha256  4731303a85ff9ac4926beb03dca05a2cb937f264fc05ea1dcc3b43cc6dd1264f  libmpi.a
#   sha256  cd7fcc756ba55c6659ef2804ad2a70df171606f104f56f20ffb54972f068095b  libhdmi.a
#   sha256  00c42f7e6bfa28ec090451da02d6183dbb30141ef5bf6e3b9dc55264b1c478dd  libjpeg.a
#   sha256  dc39087862ac9a6b244f174a19e7440f3c0431bfc20e8d79e8de75190e4e73b5  libVoiceEngine.a
#   sha256  882372c9c5a9f5d5761c7ae57380077ad724508889617d1330e87075e0ef76e3  libupvqe.a
#   sha256  e6e21f7ca18acb1cf752504f677587af70f5d64c83d845c258decad57f4ee496  libdnvqe.a
define HISILICON_OSDRV_HI3536CV100_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/bin
	$(INSTALL) -m 755 -t $(TARGET_DIR)/usr/bin $(HISILICON_OSDRV_HI3536CV100_PKGDIR)/files/script/*
endef

$(eval $(generic-package))

################################################################################
#
# anyka-osdrv-ak3918ev330
#
################################################################################

ANYKA_OSDRV_AK3918EV330_VERSION =
ANYKA_OSDRV_AK3918EV330_SITE =
ANYKA_OSDRV_AK3918EV330_LICENSE = PROPRIETARY

# files/sensor/<sensor>.conf is the ISP tuning of one sensor, named as the
# kernel's sensor driver names it: drivers/misc/ak_isp_tuning.c reads
# /etc/sensor/<name>.conf for the sensor it detected when capture first
# starts. On this ISP the sensor's init register list lives in the tuning, so
# a sensor cannot start without one. These are the EV330's "v1.0.1" files; the
# "4.003" ones of anyka-osdrv-ak3918ev300 are made for that ISP.
#
# Each file is a vendor tuning from the stock firmware of an AK3918EV330
# camera, unchanged:
#
#   cv2003.conf   isp_c52003_mipi_2lane_v500_202406281632.conf  v1.0.1
#                 Rollei IPC-88,
#                 sha256 949ef6def101f3394f8dbca0a1ae60f940f4a3d6514e26bf06edd3fd524b0f25

define ANYKA_OSDRV_AK3918EV330_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/etc/sensor
	$(INSTALL) -m 644 -t $(TARGET_DIR)/etc/sensor \
		$(ANYKA_OSDRV_AK3918EV330_PKGDIR)/files/sensor/*.conf
endef

$(eval $(generic-package))

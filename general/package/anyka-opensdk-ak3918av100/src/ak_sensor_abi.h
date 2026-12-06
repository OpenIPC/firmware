/* SPDX-License-Identifier: GPL-2.0 */
/*
 * The interface between an Anyka AK3918AV100 (H322) sensor driver and the
 * SDK's prebuilt ak_isp.ko, as far as a sensor driver uses it.
 *
 * Layouts and numbers are those of the AnyCloud39AV100 SDK V1.12 headers
 * (os/driver/external/include: ak_sensor_priv_cmd.h, ak_video_priv_cmd.h,
 * mach/h322/ak_isp_drv.h, isp_drv_lib-V0.2.43) and of the non-KM01A
 * priv_cmd_internal enum of the Anyka sensor template. They were checked
 * against the stock sensor_sc5336.ko of the Baseus P1 Pro, which answers
 * 0x300/0x301/0x302, 0x2000..0x2006, 0x3000/0x3001/0x3004 and the two
 * ioctls below, and reports 0x2007..0x200a as unsupported.
 *
 * Only the members' order and types matter: ak_isp.ko calls through
 * AK_ISP_SENSOR_CB and copies the structures below.
 */
#ifndef __AK_SENSOR_ABI_H__
#define __AK_SENSOR_ABI_H__

#include <linux/ioctl.h>

/* mach/h322/ak_isp_drv.h */
typedef struct sensor_reg_info {
	unsigned short reg_addr;
	unsigned short value;
} AK_ISP_SENSOR_REG_INFO;

typedef struct sensor_init_para {
	unsigned short num;
	AK_ISP_SENSOR_REG_INFO *reg_info;
} AK_ISP_SENSOR_INIT_PARA;

enum sensor_bus_type { BUS_TYPE_RAW, BUS_TYPE_YUV, BUS_TYPE_NUM };

typedef struct ak_isp_wb_gain {
	unsigned short r_gain;
	unsigned short g_gain;
	unsigned short b_gain;
	signed short r_offset;
	signed short g_offset;
	signed short b_offset;
} AK_ISP_WB_GAIN;

struct ae_fast_struct {
	int sensor_exp_time;
	int sensor_a_gain;
	int sensor_d_gain;
	int isp_d_gain;
	AK_ISP_WB_GAIN wb;
};

struct ak_isp_ae_info;	/* opaque here: only passed by pointer */

typedef struct sensor_callback {
	int (*sensor_init_func)(void *arg, const AK_ISP_SENSOR_INIT_PARA *para);
	int (*sensor_read_reg_func)(void *arg, const int reg_addr);
	int (*sensor_write_reg_func)(void *arg, const int reg_addr, int value);
	int (*sensor_read_id_func)(void *arg);
	int (*sensor_update_a_gain_func)(void *arg, const unsigned int a_gain);
	int (*sensor_update_d_gain_func)(void *arg, const unsigned int d_gain);
	int (*sensor_updata_exp_time_func)(void *arg, unsigned int exp_time);
	int (*sensor_timer_func)(void *arg);
	int (*sensor_set_standby_in_func)(void *arg);
	int (*sensor_set_standby_out_func)(void *arg);
	int (*sensor_probe_id_func)(void *arg);
	int (*sensor_get_resolution_func)(void *arg, int *width, int *height);
	int (*sensor_get_mclk_func)(void *arg);
	int (*sensor_get_fps_func)(void *arg);
	int (*sensor_get_valid_coordinate_func)(void *arg, int *x, int *y);
	enum sensor_bus_type (*sensor_get_bus_type_func)(void *arg);
	int (*sensor_get_parameter_func)(void *arg, int param, void *value);
	int (*sensor_set_power_on_func)(void *arg);
	int (*sensor_set_power_off_func)(void *arg);
	int (*sensor_set_fps_func)(void *arg, const int fps);
	int (*sensor_get_fast_para_func)(void *arg, struct ak_isp_ae_info *para);
} AK_ISP_SENSOR_CB;

struct sensor_cb_info {
	AK_ISP_SENSOR_CB *cb;
	void *arg;
};

/* ak_sensor_priv_cmd.h */
#define AKSENSOR_MAGIC 'S'

struct sensor_max_exp_for_fps {
	int fps;
	int max_exp;
};

#define AK_SENSOR_SET_INIT	_IOW(AKSENSOR_MAGIC, 1, AK_ISP_SENSOR_INIT_PARA)
#define AK_SENSOR_GET_MAX_EXP_FOR_FPS \
	_IOWR(AKSENSOR_MAGIC, 0x100, struct sensor_max_exp_for_fps)

enum sensor_cmd {
	SENSOR_GET_ID = 0x910000 | 0x1,
};

/* ak_video_priv_cmd.h + the template's priv_cmd_internal (non-KM01A) */
enum ak_sensor_priv_ctrl {
	GET_SENSOR_ID = 0x300,
	GET_SENSOR_CB = 0x301,
	GET_MAX_EXP_FOR_FPS = 0x302,

	GET_INTERFACE = 0x2000,
	GET_IO_LEVEL,
	GET_MIPI_LANES,
	GET_MIPI_MHZ,
	GET_RESET_GPIO,
	GET_PWDN_GPIO,
	GET_AE_FAST_DEFAULT,
	GET_SCAN_METHOD,
	GET_VSYNC_FS_EDGE,
	GET_VCODE_FS_EDGE,
	GET_DUAL_SYNC_MODE,

	SET_ISP_MISC_CALLBACK = 0x3000,
	SET_FPS_DIRECT,
	SET_MASTER,
	SET_SLAVER,
	SET_FLIP_MIRROR,
};

enum ak_sensor_interface {
	DVP_INTERFACE = 0,
	MIPI_INTERFACE,
	DVP_INTERFACE_BT656,
	DVP_INTERFACE_BT1120,
};

enum ak_sensor_io_level {
	IO_LEVEL_3V3 = 0,
	IO_LEVEL_2V5,
	IO_LEVEL_1V8,
};

#define FLIP_OFFSET	0
#define MIRROR_OFFSET	1

struct isp_timing_info {
	int oneline;
	int fsden;
	int hblank;
	int fsdnum;
	int pclk;
};

typedef int (*SET_ISP_MISC)(void *arg, struct isp_timing_info *isp_timing);

struct isp_timing_cb_info {
	void *isp_timing_arg;
	SET_ISP_MISC set_isp_timing;
};

#endif /* __AK_SENSOR_ABI_H__ */

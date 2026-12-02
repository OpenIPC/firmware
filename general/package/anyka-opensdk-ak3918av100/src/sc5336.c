// SPDX-License-Identifier: GPL-2.0
/*
 * SmartSens SC5336 driver for the Anyka AK3918AV100 ISP (ak_isp.ko).
 *
 * An open replacement for the vendor's prebuilt sensor_sc5336.ko
 * (AnyCloud39AV100 SDK 1.08, "SC5336 Probed success"), written from:
 *   - the Anyka sensor driver template (GPL v2), as published with the
 *     AnyCloud AV130 SDK (os/driver_src/sensor/sc3332/sc3332.c);
 *   - the behaviour of the stock sensor_sc5336.ko, read back from the
 *     Baseus P1 Pro firmware: chip ID, MIPI timing, gain/exposure mapping,
 *     fps handling and the private controls ak_isp.ko asks for;
 *   - SC5336 register usage cross-checked with thingino's ingenic-sdk
 *     sensor/t41/sc5336.c.
 *
 * As on every Anyka sensor, the sensor's register init sequence is not
 * here: ak_isp.ko takes it from the ISP tuning file (isp_sc5336_*.conf) and
 * hands it over with AK_SENSOR_SET_INIT. This driver identifies the chip,
 * applies that sequence, and turns the ISP's AE results into exposure,
 * gain and frame-length registers.
 */

#include <linux/delay.h>
#include <linux/gpio.h>
#include <linux/i2c.h>
#include <linux/init.h>
#include <linux/kobject.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of_gpio.h>
#include <linux/slab.h>
#include <linux/sysfs.h>
#include <linux/uaccess.h>
#include <linux/v4l2-mediabus.h>
#include <linux/videodev2.h>
#include <media/v4l2-async.h>
#include <media/v4l2-ctrls.h>
#include <media/v4l2-device.h>
#include <media/v4l2-subdev.h>

#include "ak_sensor_abi.h"

#define DRIVER_NAME		"sc5336"

#define SENSOR_I2C_ADDR		0x30
#define SENSOR_ID		0x5336	/* reported to ak_isp / sysfs */
#define SENSOR_CHIP_ID		0xce50	/* 0x3107:0x3108 */
#define SENSOR_MCLK		24	/* MHz */
#define SENSOR_OUTPUT_WIDTH	2880
#define SENSOR_OUTPUT_HEIGHT	1616
#define SENSOR_VALID_OFFSET_X	0
#define SENSOR_VALID_OFFSET_Y	0
#define SENSOR_BUS_TYPE		BUS_TYPE_RAW
#define SENSOR_IO_LEVEL		IO_LEVEL_1V8
#define MIPI_LANES		2
/*
 * The code the V4L2 pad ops report for the one mode; ak_isp takes the
 * real format from the ISP tuning, and this is what get_fmt has always
 * returned
 */
#define SENSOR_MBUS_CODE	MEDIA_BUS_FMT_UYVY8_2X8
#define MIPI_MBPS		864

/* frames until a new exposure / gain takes effect (stock: 1) */
#define EXP_EFFECT_FRAMES	1
#define A_GAIN_EFFECT_FRAMES	1
#define D_GAIN_EFFECT_FRAMES	1

#define SENSOR_MIN_EXP		2
#define SENSOR_EXP_MARGIN	8	/* max exposure = VTS - 8 */

#define REG_CHIP_ID_H		0x3107
#define REG_CHIP_ID_L		0x3108
#define REG_SETTING_VER		0x301f	/* settings revision, picks max fps */
#define REG_HTS_H		0x320c
#define REG_HTS_L		0x320d
#define REG_VTS_H		0x320e
#define REG_VTS_L		0x320f
#define REG_FLIP_MIRROR		0x3221
#define REG_EXP_H		0x3e00	/* [3:0] = exp[15:12] */
#define REG_EXP_M		0x3e01	/* exp[11:4] */
#define REG_EXP_L		0x3e02	/* [7:4] = exp[3:0] */
#define REG_AGC_MODE		0x3e03
#define REG_DGAIN		0x3e06
#define REG_DGAIN_FINE		0x3e07
#define REG_AGAIN		0x3e09

/*
 * Max fps of the init sequence: 15 for the 2880x1616 15 fps sequence the
 * P1 Pro tuning carries, 20 when the sequence revision (0x301f) is 0x61 or
 * 0x64, as the stock driver decides.
 */
static int max_fps = 15;

/* check_id: 1 = read the chip ID at probe and refuse other sensors */
static int check_id;
module_param(check_id, int, 0644);
MODULE_PARM_DESC(check_id, "probe the chip ID before binding (0/1)");

/* dvp: the sensor sits on DVP instead of MIPI (unused on the P1 Pro) */
static int dvp;
module_param(dvp, int, 0644);
MODULE_PARM_DESC(dvp, "sensor on DVP instead of MIPI (0/1)");

struct sc5336_fps_info {
	int current_fps;
	int to_fps;
	int to_fps_value;	/* VTS for to_fps */
};

/* frame timing taken from the sensor once the init sequence is in */
struct sc5336_timing {
	int hts;
	int vts;
	unsigned int pclk;	/* hts * vts * max_fps */
	int last_exp;
};

struct sc5336_priv {
	struct i2c_client *client;
	struct v4l2_subdev subdev;
	struct v4l2_ctrl_handler hdl;
	struct v4l2_ctrl *ctrl_sensor_get_id;

	int gpio_reset;
	int gpio_pwdn;

	struct sensor_cb_info cb_info;
	struct sc5336_fps_info fps_info;
	struct sc5336_timing timing;
	struct isp_timing_cb_info isp_timing_cb_info;

	AK_ISP_SENSOR_INIT_PARA para;	/* init sequence from the ISP */
	/*
	 * para is replaced by AK_SENSOR_SET_INIT and read by the init
	 * callback; both run where they may sleep (init does I2C transfers)
	 */
	struct mutex para_lock;

	/*
	 * 0x3e06/0x3e07 carry both the analog callback's fine step and the
	 * digital gain, so both are kept and written together
	 */
	bool running;			/* init sequence written */

	int a_fine;			/* 0x80..0xfc, 0x80 = 1x */
	unsigned int d_gain;		/* 256 = 1x */
};

/* AE start point for fast boot, as the stock driver reports it */
static const struct ae_fast_struct ae_fast_default = {
	.sensor_exp_time = 2152,
	.sensor_a_gain = 256,
	.sensor_d_gain = 256,
	.isp_d_gain = 256,
	.wb = {
		.r_gain = 445,
		.g_gain = 256,
		.b_gain = 396,
	},
};

static AK_ISP_SENSOR_CB sc5336_cb;

/* ---------------------------------------------------------------- i2c */

static int sc5336_write(struct i2c_client *client, int reg, int value)
{
	u8 buf[3] = { reg >> 8, reg & 0xff, value & 0xff };
	int ret = i2c_master_send(client, buf, sizeof(buf));

	return ret == sizeof(buf) ? 0 : (ret < 0 ? ret : -EIO);
}

static int sc5336_read(struct i2c_client *client, int reg)
{
	u8 addr[2] = { reg >> 8, reg & 0xff };
	u8 val;
	struct i2c_msg msgs[2] = {
		{ .addr = client->addr, .flags = 0,
		  .len = sizeof(addr), .buf = addr },
		{ .addr = client->addr, .flags = I2C_M_RD,
		  .len = 1, .buf = &val },
	};
	int ret = i2c_transfer(client->adapter, msgs, 2);

	if (ret != 2)
		return ret < 0 ? ret : -EIO;
	return val;
}

static int sc5336_read16(struct i2c_client *client, int reg_h, int reg_l)
{
	int h = sc5336_read(client, reg_h);
	int l = sc5336_read(client, reg_l);

	if (h < 0 || l < 0)
		return -EIO;
	return (h << 8) | l;
}

static struct sc5336_priv *to_sc5336(const struct i2c_client *client)
{
	return container_of(i2c_get_clientdata(client), struct sc5336_priv,
			    subdev);
}

static struct sc5336_priv *sd_to_sc5336(struct v4l2_subdev *sd)
{
	return to_sc5336(v4l2_get_subdevdata(sd));
}

/* ------------------------------------------------------- frame timing */

/* pclk = HTS * VTS * max_fps of the init sequence, read once it is in */
static unsigned int sc5336_pclk(struct sc5336_priv *priv)
{
	struct i2c_client *client = priv->client;
	struct sc5336_timing *t = &priv->timing;
	int hts, vts;

	if (t->pclk)
		return t->pclk;

	hts = sc5336_read16(client, REG_HTS_H, REG_HTS_L);
	vts = sc5336_read16(client, REG_VTS_H, REG_VTS_L);
	if (hts <= 0 || vts <= 0)
		return 0;

	t->hts = hts;
	t->vts = vts;
	t->pclk = hts * vts * max_fps;
	dev_info(&client->dev, "hts=%d vts=%d max_fps=%d pclk=%u\n",
		 hts, vts, max_fps, t->pclk);
	return t->pclk;
}

/*
 * Frame length for fps, or a negative errno. The sensor cannot run faster
 * than its init sequence's max_fps, so a higher rate is taken as max_fps;
 * that also keeps fps * 100 far from overflowing.
 */
static int sc5336_fps_to_vts(struct sc5336_priv *priv, int fps)
{
	unsigned int pclk;
	int div;

	if (fps <= 0)
		return -EINVAL;
	if (fps > max_fps)
		fps = max_fps;

	/* the stock table: 12 and 14 fps get slightly shorter frames */
	switch (fps) {
	case 12:
		div = 1250;
		break;
	case 14:
		div = 1428;
		break;
	default:
		div = fps * 100;
		break;
	}

	pclk = sc5336_pclk(priv);
	if (!pclk || !priv->timing.hts)
		return -EIO;

	return pclk / priv->timing.hts * 100 / div;
}

/* last_exp follows only an exposure fully written */
static int sc5336_write_exp(struct sc5336_priv *priv, int exp)
{
	struct i2c_client *client = priv->client;
	int v, ret;

	/* keep the reserved bits of 0x3e00[7:4] and 0x3e02[3:0] */
	v = sc5336_read(client, REG_EXP_H);
	if (v < 0)
		return v;
	ret = sc5336_write(client, REG_EXP_H, (v & 0xf0) | ((exp >> 12) & 0x0f));
	if (ret)
		return ret;
	ret = sc5336_write(client, REG_EXP_M, (exp >> 4) & 0xff);
	if (ret)
		return ret;
	v = sc5336_read(client, REG_EXP_L);
	if (v < 0)
		return v;
	ret = sc5336_write(client, REG_EXP_L, ((exp << 4) & 0xf0) | (v & 0x0f));
	if (ret)
		return ret;
	priv->timing.last_exp = exp;
	return 0;
}

static int sc5336_max_exp(struct sc5336_priv *priv)
{
	int vts = priv->fps_info.to_fps_value;

	if (vts <= 0)
		vts = sc5336_read16(priv->client, REG_VTS_H, REG_VTS_L);
	return vts - SENSOR_EXP_MARGIN;
}

/* apply to_fps now: frame length, and shorten the exposure if needed */
static int sc5336_apply_fps(struct sc5336_priv *priv)
{
	struct i2c_client *client = priv->client;
	int vts = priv->fps_info.to_fps_value;
	int max_exp, ret;

	if (priv->fps_info.to_fps == priv->fps_info.current_fps || vts <= 0)
		return 0;

	/* never shorten the frame below an exposure still in the sensor */
	max_exp = vts - SENSOR_EXP_MARGIN;
	if (priv->timing.last_exp > max_exp) {
		ret = sc5336_write_exp(priv, max_exp);
		if (ret)
			return ret;
	}

	/* current_fps moves only once both halves are written, so a failed
	 * change is retried on the next request */
	ret = sc5336_write(client, REG_VTS_H, (vts >> 8) & 0xff);
	if (!ret)
		ret = sc5336_write(client, REG_VTS_L, vts & 0xff);
	if (ret)
		return ret;
	priv->fps_info.current_fps = priv->fps_info.to_fps;
	return 0;
}

/* ------------------------------------------------- ak_isp callbacks */

static int sc5336_sen_init_func(void *arg, const AK_ISP_SENSOR_INIT_PARA *npara)
{
	struct sc5336_priv *priv = arg;
	struct i2c_client *client = priv->client;
	const AK_ISP_SENSOR_INIT_PARA *para = &priv->para;
	int i, v, ret, err = 0, failed = 0;

	mutex_lock(&priv->para_lock);
	if (!para->num && npara)
		para = npara;

	/* write the whole sequence, then report the first failure */
	for (i = 0; i < para->num; i++) {
		ret = sc5336_write(client, para->reg_info[i].reg_addr,
				   para->reg_info[i].value);
		if (ret) {
			if (!failed++) {
				err = ret;
				dev_err(&client->dev,
					"init: write 0x%04x failed: %d\n",
					para->reg_info[i].reg_addr, ret);
			}
		}
	}
	if (failed)
		dev_err(&client->dev, "init: %d of %d writes failed\n",
			failed, para->num);
	mutex_unlock(&priv->para_lock);
	if (failed)
		return err;

	/* AGC under host control (0x3e03 = 0x0b), as the stock driver */
	v = sc5336_read(client, REG_AGC_MODE);
	if (v < 0)
		return v;
	ret = sc5336_write(client, REG_AGC_MODE, (v & 0xf0) | 0x0b);
	if (ret)
		return ret;

	memset(&priv->timing, 0, sizeof(priv->timing));
	priv->running = true;
	priv->a_fine = 0x80;
	priv->d_gain = 256;
	priv->fps_info.current_fps = max_fps;
	priv->fps_info.to_fps = max_fps;
	priv->fps_info.to_fps_value = 0;

	return 0;
}

static int sc5336_sen_read_reg_func(void *arg, const int reg_addr)
{
	struct sc5336_priv *priv = arg;

	return sc5336_read(priv->client, reg_addr);
}

static int sc5336_sen_write_reg_func(void *arg, const int reg_addr, int value)
{
	struct sc5336_priv *priv = arg;

	return sc5336_write(priv->client, reg_addr, value);
}

static int sc5336_sen_read_id_func(void *arg)
{
	return SENSOR_ID;
}

/*
 * 0x3e06 (coarse 0x00/0x01/0x03/0x07 = 1x/2x/4x/8x) and 0x3e07 (fine
 * 0x80..0xfc within each octave) from the analog fine step times the
 * digital gain. With no digital gain the fine step goes out as it is, as
 * the stock driver writes it.
 */
static void sc5336_write_dgain(struct sc5336_priv *priv)
{
	struct i2c_client *client = priv->client;
	int a_fine = priv->a_fine ? priv->a_fine : 0x80;
	int gain, x, coarse, fine;

	if (priv->d_gain <= 256) {
		sc5336_write(client, REG_DGAIN, 0x00);
		sc5336_write(client, REG_DGAIN_FINE, a_fine);
		return;
	}

	/* total digital gain, 1000 = 1x */
	gain = (int)(priv->d_gain * 1000 / 256) * a_fine / 0x80;
	x = gain / 1000;
	if (x < 2) {
		coarse = 0x00;
		fine = (gain - 1000) * 124 / 969 + 0x80;
	} else if (x < 4) {
		coarse = 0x01;
		fine = (gain - 2000) * 124 / 1938 + 0x80;
	} else if (x < 8) {
		coarse = 0x03;
		fine = (gain - 4000) * 124 / 3875 + 0x80;
	} else if (x < 16) {
		coarse = 0x07;
		fine = (gain - 8000) * 124 / 7750 + 0x80;
	} else {
		coarse = 0x07;
		fine = 0xfc;
	}
	if (fine > 0xfc)
		fine = 0xfc;

	sc5336_write(client, REG_DGAIN, coarse);
	sc5336_write(client, REG_DGAIN_FINE, fine & 0xfc);
}

/*
 * a_gain: 256 = 1x. Coarse analog gain doubles per step (0x00, 0x08, 0x09,
 * 0x0b, 0x0f, 0x1f = 1x..32x), the fine gain 0x80..0xfc covers each octave.
 */
static int sc5336_sen_update_a_gain_func(void *arg, const unsigned int a_gain)
{
	struct sc5336_priv *priv = arg;
	struct i2c_client *client = priv->client;
	static const struct {
		int lo;
		int coarse;
	} steps[] = {
		{ 1000, 0x00 }, { 2000, 0x08 }, { 4000, 0x09 },
		{ 8000, 0x0b }, { 16000, 0x0f },
	};
	int gain = a_gain * 1000 / 256;
	int coarse = 0x00, fine = 0x80;
	int i;

	if (gain >= 32000) {
		coarse = 0x1f;
	} else {
		for (i = ARRAY_SIZE(steps) - 1; i >= 0; i--) {
			if (gain >= steps[i].lo) {
				coarse = steps[i].coarse;
				fine = (gain - steps[i].lo) * 0x80 /
				       steps[i].lo + 0x80;
				break;
			}
		}
	}

	sc5336_write(client, REG_AGAIN, coarse);
	priv->a_fine = fine & 0xfc;
	sc5336_write_dgain(priv);

	return A_GAIN_EFFECT_FRAMES;
}

/* d_gain: 256 = 1x, combined with the analog fine step in 0x3e06/0x3e07 */
static int sc5336_sen_update_d_gain_func(void *arg, const unsigned int d_gain)
{
	struct sc5336_priv *priv = arg;

	priv->d_gain = d_gain;
	sc5336_write_dgain(priv);

	return D_GAIN_EFFECT_FRAMES;
}

/* exposure in rows, 2 .. VTS-8 */
static int sc5336_sen_updata_exp_time_func(void *arg, unsigned int exp_time)
{
	struct sc5336_priv *priv = arg;
	int max_exp = sc5336_max_exp(priv);
	int exp = exp_time;

	if (exp > max_exp)
		exp = max_exp;
	if (exp < SENSOR_MIN_EXP)
		exp = SENSOR_MIN_EXP;

	/*
	 * ak_isp takes the return as the frames until the exposure applies; a
	 * failed write is logged and leaves last_exp at what the sensor has
	 */
	if (sc5336_write_exp(priv, exp))
		dev_warn_ratelimited(&priv->client->dev,
				     "exposure %d not written\n", exp);
	return EXP_EFFECT_FRAMES;
}

static int sc5336_sen_timer_func(void *arg)
{
	sc5336_pclk(arg);
	return 0;
}

static int sc5336_sen_set_standby_in_func(void *arg)
{
	return 0;
}

static int sc5336_sen_set_standby_out_func(void *arg)
{
	return 0;
}

static int sc5336_sen_probe_id_func(void *arg)
{
	struct sc5336_priv *priv = arg;
	int id = sc5336_read16(priv->client, REG_CHIP_ID_H, REG_CHIP_ID_L);

	dev_info(&priv->client->dev, "chip id 0x%x\n", id);
	return id == SENSOR_CHIP_ID ? SENSOR_ID : 0;
}

static int sc5336_sen_get_resolution_func(void *arg, int *width, int *height)
{
	*width = SENSOR_OUTPUT_WIDTH;
	*height = SENSOR_OUTPUT_HEIGHT;
	return 0;
}

static int sc5336_sen_get_mclk_func(void *arg)
{
	return SENSOR_MCLK;
}

static int sc5336_sen_get_fps_func(void *arg)
{
	struct sc5336_priv *priv = arg;

	return priv->fps_info.current_fps;
}

static int sc5336_sen_get_valid_coord_func(void *arg, int *x, int *y)
{
	*x = SENSOR_VALID_OFFSET_X;
	*y = SENSOR_VALID_OFFSET_Y;
	return 0;
}

static enum sensor_bus_type sc5336_sen_get_bus_type_func(void *arg)
{
	return SENSOR_BUS_TYPE;
}

static int sc5336_sen_get_parameter_func(void *arg, int param, void *value)
{
	struct sc5336_priv *priv = arg;

	switch (param) {
	case GET_INTERFACE:
		*(int *)value = dvp ? DVP_INTERFACE : MIPI_INTERFACE;
		return 0;
	case GET_IO_LEVEL:
		*(int *)value = SENSOR_IO_LEVEL;
		return 0;
	case GET_MIPI_LANES:
		*(int *)value = MIPI_LANES;
		return 0;
	case GET_MIPI_MHZ:
		*(int *)value = MIPI_MBPS;
		return 0;
	case GET_RESET_GPIO:
		*(int *)value = priv->gpio_reset;
		return 0;
	case GET_PWDN_GPIO:
		*(int *)value = priv->gpio_pwdn;
		return 0;
	case GET_AE_FAST_DEFAULT:
		memcpy(value, &ae_fast_default, sizeof(ae_fast_default));
		return 0;
	default:
		pr_debug("%s: param 0x%x not supported\n", __func__, param);
		return -1;
	}
}

static int sc5336_sen_set_power_on_func(void *arg)
{
	struct sc5336_priv *priv = arg;

	if (gpio_is_valid(priv->gpio_pwdn))
		gpio_direction_output(priv->gpio_pwdn, 1);

	if (gpio_is_valid(priv->gpio_reset)) {
		gpio_direction_output(priv->gpio_reset, 1);
		msleep(50);
		gpio_direction_output(priv->gpio_reset, 0);
		msleep(50);
		gpio_direction_output(priv->gpio_reset, 1);
		msleep(100);
	}

	memset(&priv->timing, 0, sizeof(priv->timing));
	return 0;
}

static int sc5336_sen_set_power_off_func(void *arg)
{
	struct sc5336_priv *priv = arg;

	if (gpio_is_valid(priv->gpio_pwdn))
		gpio_direction_output(priv->gpio_pwdn, 0);
	if (gpio_is_valid(priv->gpio_reset))
		gpio_direction_output(priv->gpio_reset, 0);
	return 0;
}

/* records the target; the frame length changes on SET_FPS_DIRECT */
static int sc5336_sen_set_fps_func(void *arg, const int fps)
{
	struct sc5336_priv *priv = arg;
	int vts = sc5336_fps_to_vts(priv, fps);

	dev_dbg(&priv->client->dev, "fps %d -> vts %d\n", fps, vts);
	if (vts <= 0)
		return vts < 0 ? vts : -EIO;
	priv->fps_info.to_fps_value = vts;
	priv->fps_info.to_fps = min(fps, max_fps);
	return 0;
}

static AK_ISP_SENSOR_CB sc5336_cb = {
	.sensor_init_func = sc5336_sen_init_func,
	.sensor_read_reg_func = sc5336_sen_read_reg_func,
	.sensor_write_reg_func = sc5336_sen_write_reg_func,
	.sensor_read_id_func = sc5336_sen_read_id_func,
	.sensor_update_a_gain_func = sc5336_sen_update_a_gain_func,
	.sensor_update_d_gain_func = sc5336_sen_update_d_gain_func,
	.sensor_updata_exp_time_func = sc5336_sen_updata_exp_time_func,
	.sensor_timer_func = sc5336_sen_timer_func,
	.sensor_set_standby_in_func = sc5336_sen_set_standby_in_func,
	.sensor_set_standby_out_func = sc5336_sen_set_standby_out_func,
	.sensor_probe_id_func = sc5336_sen_probe_id_func,
	.sensor_get_resolution_func = sc5336_sen_get_resolution_func,
	.sensor_get_mclk_func = sc5336_sen_get_mclk_func,
	.sensor_get_fps_func = sc5336_sen_get_fps_func,
	.sensor_get_valid_coordinate_func = sc5336_sen_get_valid_coord_func,
	.sensor_get_bus_type_func = sc5336_sen_get_bus_type_func,
	.sensor_get_parameter_func = sc5336_sen_get_parameter_func,
	.sensor_set_power_on_func = sc5336_sen_set_power_on_func,
	.sensor_set_power_off_func = sc5336_sen_set_power_off_func,
	.sensor_set_fps_func = sc5336_sen_set_fps_func,
};

/* ------------------------------------------------- v4l2 subdev ops */

static int sc5336_g_volatile_ctrl(struct v4l2_ctrl *ctrl)
{
	if (ctrl->id != SENSOR_GET_ID)
		return -EINVAL;
	ctrl->val = SENSOR_ID;
	return 0;
}

/* set or clear bits of 0x3221 (flip 0x60, mirror 0x06) */
static int sc5336_update_flip_mirror(struct sc5336_priv *priv, int mask,
				     int set)
{
	struct i2c_client *client = priv->client;
	int v = sc5336_read(client, REG_FLIP_MIRROR);

	if (v < 0)
		return v;
	v = set ? (v | mask) : (v & ~mask);
	return sc5336_write(client, REG_FLIP_MIRROR, v);
}

/*
 * V4L2 flip controls, on the same register as ak_isp's SET_FLIP_MIRROR.
 * Before the init sequence has run there is nothing to write to (the
 * sensor may be unpowered at probe, where v4l2_ctrl_handler_setup()
 * calls this), and the sequence sets the register itself.
 */
static int sc5336_s_ctrl(struct v4l2_ctrl *ctrl)
{
	struct sc5336_priv *priv =
		container_of(ctrl->handler, struct sc5336_priv, hdl);

	if (!priv->running)
		return 0;

	switch (ctrl->id) {
	case V4L2_CID_VFLIP:
		return sc5336_update_flip_mirror(priv, 0x60, ctrl->val);
	case V4L2_CID_HFLIP:
		return sc5336_update_flip_mirror(priv, 0x06, ctrl->val);
	default:
		return -EINVAL;
	}
}

static const struct v4l2_ctrl_ops sc5336_ctrl_ops = {
	.g_volatile_ctrl = sc5336_g_volatile_ctrl,
	.s_ctrl = sc5336_s_ctrl,
};

static const struct v4l2_ctrl_config config_sensor_get_id = {
	.ops = &sc5336_ctrl_ops,
	.id = SENSOR_GET_ID,
	.name = "get sensor id",
	.type = V4L2_CTRL_TYPE_INTEGER,
	.min = 0,
	.max = 0xfffffff,
	.step = 1,
	.def = 0,
	.flags = V4L2_CTRL_FLAG_VOLATILE,
};

static int sc5336_core_s_power(struct v4l2_subdev *sd, int on)
{
	return 0;
}

static int sc5336_core_g_ctrl(struct v4l2_subdev *sd, struct v4l2_control *ctrl)
{
	struct sc5336_priv *priv = sd_to_sc5336(sd);

	switch (ctrl->id) {
	case GET_SENSOR_ID:
		ctrl->value = SENSOR_ID;
		return 0;
	case GET_SENSOR_CB:
		ctrl->value = (int)&priv->cb_info;
		return 0;
	case GET_MAX_EXP_FOR_FPS: {
		int vts = sc5336_fps_to_vts(priv, ctrl->value);

		if (vts < 0)
			return vts;
		ctrl->value = vts - SENSOR_EXP_MARGIN;
		return 0;
	}
	default:
		pr_err("%s: cmd 0x%x not supported\n", __func__, ctrl->id);
		return -1;
	}
}

static int sc5336_set_flip_mirror(struct sc5336_priv *priv, int enable)
{
	struct i2c_client *client = priv->client;
	int v = sc5336_read(client, REG_FLIP_MIRROR);

	if (v < 0)
		return v;
	if (enable & (1 << FLIP_OFFSET))
		v |= 0x60;
	else
		v &= ~0x60;
	if (enable & (1 << MIRROR_OFFSET))
		v |= 0x06;
	else
		v &= ~0x06;
	return sc5336_write(client, REG_FLIP_MIRROR, v);
}

static int sc5336_core_s_ctrl(struct v4l2_subdev *sd, struct v4l2_control *ctrl)
{
	struct sc5336_priv *priv = sd_to_sc5336(sd);

	switch (ctrl->id) {
	case SET_ISP_MISC_CALLBACK:
		memcpy(&priv->isp_timing_cb_info, (void *)ctrl->value,
		       sizeof(priv->isp_timing_cb_info));
		return 0;
	case SET_FPS_DIRECT: {
		int ret = sc5336_sen_set_fps_func(priv, ctrl->value);

		return ret ? ret : sc5336_apply_fps(priv);
	}
	case SET_FLIP_MIRROR:
		return sc5336_set_flip_mirror(priv, ctrl->value);
	default:
		pr_err("%s: cmd 0x%x not supported\n", __func__, ctrl->id);
		return -1;
	}
}

/* AK_SENSOR_SET_INIT: keep the ISP tuning's init sequence */
static int sc5336_store_initial_regs(struct sc5336_priv *priv,
				     AK_ISP_SENSOR_INIT_PARA *sensor_para)
{
	struct device *dev = &priv->client->dev;
	AK_ISP_SENSOR_REG_INFO *regs, *old;
	size_t len = sizeof(*regs) * sensor_para->num;
	int i;

	if (!sensor_para->num)
		return -EINVAL;

	regs = devm_kzalloc(dev, len, GFP_KERNEL);
	if (!regs)
		return -ENOMEM;

	if (copy_from_user(regs, (void __user *)sensor_para->reg_info, len)) {
		devm_kfree(dev, regs);
		return -EFAULT;
	}

	mutex_lock(&priv->para_lock);
	old = priv->para.reg_info;
	priv->para.reg_info = regs;
	priv->para.num = sensor_para->num;

	max_fps = 15;
	for (i = 0; i < priv->para.num; i++) {
		if (regs[i].reg_addr == REG_SETTING_VER &&
		    (regs[i].value == 0x64 || regs[i].value == 0x61)) {
			max_fps = 20;
			break;
		}
	}
	dev_info(dev, "init sequence: %d registers, max fps %d\n",
		 priv->para.num, max_fps);
	mutex_unlock(&priv->para_lock);

	if (old)
		devm_kfree(dev, old);
	return 0;
}

static long sc5336_core_ioctl(struct v4l2_subdev *sd, unsigned int cmd,
			      void *arg)
{
	struct sc5336_priv *priv = sd_to_sc5336(sd);

	switch (cmd) {
	case AK_SENSOR_SET_INIT:
		return sc5336_store_initial_regs(priv, arg);
	case AK_SENSOR_GET_MAX_EXP_FOR_FPS: {
		struct sensor_max_exp_for_fps *e = arg;
		int vts = sc5336_fps_to_vts(priv, e->fps);

		if (vts < 0)
			return vts;
		e->max_exp = vts - SENSOR_EXP_MARGIN;
		return 0;
	}
	default:
		return -EINVAL;
	}
}

static const struct v4l2_subdev_core_ops sc5336_subdev_core_ops = {
	.s_power = sc5336_core_s_power,
	.g_ctrl = sc5336_core_g_ctrl,
	.s_ctrl = sc5336_core_s_ctrl,
	.ioctl = sc5336_core_ioctl,
};

static int sc5336_s_stream(struct v4l2_subdev *sd, int enable)
{
	return 0;
}

static int sc5336_cropcap(struct v4l2_subdev *sd, struct v4l2_cropcap *a)
{
	sc5336_sen_get_resolution_func(NULL, &a->bounds.width,
				       &a->bounds.height);
	a->bounds.left = SENSOR_VALID_OFFSET_X;
	a->bounds.top = SENSOR_VALID_OFFSET_Y;
	a->defrect = a->bounds;
	a->type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
	a->pixelaspect.numerator = 1;
	a->pixelaspect.denominator = 1;
	return 0;
}

static int sc5336_g_crop(struct v4l2_subdev *sd, struct v4l2_crop *a)
{
	a->c.left = SENSOR_VALID_OFFSET_X;
	a->c.top = SENSOR_VALID_OFFSET_Y;
	a->c.width = SENSOR_OUTPUT_WIDTH;
	a->c.height = SENSOR_OUTPUT_HEIGHT;
	a->type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
	return 0;
}

static int sc5336_s_crop(struct v4l2_subdev *sd, const struct v4l2_crop *crop)
{
	return 0;
}

static int sc5336_g_mbus_config(struct v4l2_subdev *sd,
				struct v4l2_mbus_config *cfg)
{
	if (dvp) {
		cfg->type = V4L2_MBUS_PARALLEL;
		cfg->flags = 0;
	} else {
		cfg->type = V4L2_MBUS_CSI2;
		cfg->flags = V4L2_MBUS_CSI2_2_LANE | V4L2_MBUS_CSI2_CHANNEL_0 |
			     V4L2_MBUS_CSI2_CONTINUOUS_CLOCK;
	}
	return 0;
}

static const struct v4l2_subdev_video_ops sc5336_subdev_video_ops = {
	.s_stream = sc5336_s_stream,
	.cropcap = sc5336_cropcap,
	.g_crop = sc5336_g_crop,
	.s_crop = sc5336_s_crop,
	.g_mbus_config = sc5336_g_mbus_config,
};

static int sc5336_enum_mbus_code(struct v4l2_subdev *sd,
				 struct v4l2_subdev_pad_config *cfg,
				 struct v4l2_subdev_mbus_code_enum *code)
{
	if (code->pad || code->index > 0)
		return -EINVAL;
	code->code = SENSOR_MBUS_CODE;
	return 0;
}

static int sc5336_get_fmt(struct v4l2_subdev *sd,
			  struct v4l2_subdev_pad_config *cfg,
			  struct v4l2_subdev_format *format)
{
	struct v4l2_mbus_framefmt *mf = &format->format;

	if (format->pad)
		return -EINVAL;

	mf->width = SENSOR_OUTPUT_WIDTH;
	mf->height = SENSOR_OUTPUT_HEIGHT;
	mf->code = SENSOR_MBUS_CODE;
	mf->colorspace = V4L2_COLORSPACE_JPEG;
	mf->field = V4L2_FIELD_NONE;
	return 0;
}

static int sc5336_set_fmt(struct v4l2_subdev *sd,
			  struct v4l2_subdev_pad_config *cfg,
			  struct v4l2_subdev_format *format)
{
	struct v4l2_mbus_framefmt *mf = &format->format;

	if (format->pad)
		return -EINVAL;

	/* one fixed mode: whatever is asked, this is what the sensor gives */
	mf->width = SENSOR_OUTPUT_WIDTH;
	mf->height = SENSOR_OUTPUT_HEIGHT;
	mf->code = SENSOR_MBUS_CODE;
	mf->field = V4L2_FIELD_NONE;
	mf->colorspace = V4L2_COLORSPACE_JPEG;
	if (cfg)
		cfg->try_fmt = *mf;
	return 0;
}

static int sc5336_get_selection(struct v4l2_subdev *sd,
				struct v4l2_subdev_pad_config *cfg,
				struct v4l2_subdev_selection *sel)
{
	sel->r.left = SENSOR_VALID_OFFSET_X;
	sel->r.top = SENSOR_VALID_OFFSET_Y;
	sel->r.width = SENSOR_OUTPUT_WIDTH;
	sel->r.height = SENSOR_OUTPUT_HEIGHT;
	return 0;
}

static const struct v4l2_subdev_pad_ops sc5336_subdev_pad_ops = {
	.enum_mbus_code = sc5336_enum_mbus_code,
	.get_fmt = sc5336_get_fmt,
	.set_fmt = sc5336_set_fmt,
	.get_selection = sc5336_get_selection,
};

static const struct v4l2_subdev_ops sc5336_subdev_ops = {
	.core = &sc5336_subdev_core_ops,
	.video = &sc5336_subdev_video_ops,
	.pad = &sc5336_subdev_pad_ops,
};

/* ------------------------------------------- /sys/sensor_sys (ak) */

/*
 * The Anyka userspace (and ipctool) read the sensor ID and interface from
 * /sys/sensor_sys/{sensor_id,sensor_if}, which every vendor sensor driver
 * creates.
 */
static struct kobject *sensor_sys_kobj;

static ssize_t sensor_id_show(struct kobject *kobj,
			      struct kobj_attribute *attr, char *buf)
{
	return sprintf(buf, "0x%x\n", SENSOR_ID);
}

static ssize_t sensor_if_show(struct kobject *kobj,
			      struct kobj_attribute *attr, char *buf)
{
	if (dvp)
		return sprintf(buf, "dvp\n");
	return sprintf(buf, "mipi%d\n", MIPI_LANES);
}

static struct kobj_attribute sensor_id_attr = __ATTR(sensor_id, 0444,
						     sensor_id_show, NULL);
static struct kobj_attribute sensor_if_attr = __ATTR(sensor_if, 0444,
						     sensor_if_show, NULL);

static struct attribute *sensor_sys_attrs[] = {
	&sensor_id_attr.attr,
	&sensor_if_attr.attr,
	NULL,
};

static const struct attribute_group sensor_sys_group = {
	.attrs = sensor_sys_attrs,
};

static void sensor_sys_init(void)
{
	if (sensor_sys_kobj)
		return;
	sensor_sys_kobj = kobject_create_and_add("sensor_sys", NULL);
	if (!sensor_sys_kobj)
		return;
	if (sysfs_create_group(sensor_sys_kobj, &sensor_sys_group)) {
		kobject_put(sensor_sys_kobj);
		sensor_sys_kobj = NULL;
	}
}

static void sensor_sys_exit(void)
{
	if (!sensor_sys_kobj)
		return;
	sysfs_remove_group(sensor_sys_kobj, &sensor_sys_group);
	kobject_put(sensor_sys_kobj);
	sensor_sys_kobj = NULL;
}

/* ------------------------------------------------------ i2c driver */

static void sc5336_of_parse(struct i2c_client *client, struct sc5336_priv *priv)
{
	struct device_node *np = client->dev.of_node;

	/* "pwdn-gpio = <&gpio 0xffff 1>" (not wired) gives an invalid gpio */
	priv->gpio_reset = of_get_named_gpio(np, "reset-gpio", 0);
	priv->gpio_pwdn = of_get_named_gpio(np, "pwdn-gpio", 0);

	if (gpio_is_valid(priv->gpio_reset) &&
	    devm_gpio_request(&client->dev, priv->gpio_reset, "sensor-reset"))
		priv->gpio_reset = -1;
	if (gpio_is_valid(priv->gpio_pwdn) &&
	    devm_gpio_request(&client->dev, priv->gpio_pwdn, "sensor-pwdn"))
		priv->gpio_pwdn = -1;
	if (!gpio_is_valid(priv->gpio_reset))
		priv->gpio_reset = -1;
	if (!gpio_is_valid(priv->gpio_pwdn))
		priv->gpio_pwdn = -1;
}

static int sc5336_probe(struct i2c_client *client,
			const struct i2c_device_id *did)
{
	struct i2c_adapter *adapter = to_i2c_adapter(client->dev.parent);
	struct sc5336_priv *priv;
	int ret;

	if (!client->dev.of_node) {
		dev_err(&client->dev, "no device tree node\n");
		return -EINVAL;
	}

	if (!i2c_check_functionality(adapter, I2C_FUNC_I2C)) {
		dev_err(&adapter->dev, "I2C adapter lacks plain I2C\n");
		return -EIO;
	}

	priv = devm_kzalloc(&client->dev, sizeof(*priv), GFP_KERNEL);
	if (!priv)
		return -ENOMEM;
	mutex_init(&priv->para_lock);

	/* the address in the device tree may be wrong, as in the template */
	client->addr = SENSOR_I2C_ADDR;
	priv->client = client;
	priv->cb_info.cb = &sc5336_cb;
	priv->cb_info.arg = priv;
	sc5336_of_parse(client, priv);

	/*
	 * On a mismatch the sensor is not ours, and its reset and power-down
	 * lines are the board's, shared with the module that does bind it
	 * (load_anyka probes each with check_id=1): they are left as they
	 * are, as the SDK's modules leave them.
	 */
	if (check_id) {
		sc5336_sen_set_power_on_func(priv);
		if (sc5336_sen_probe_id_func(priv) != SENSOR_ID) {
			dev_info(&client->dev, "not an SC5336\n");
			return -ENODEV;
		}
	}

	v4l2_i2c_subdev_init(&priv->subdev, client, &sc5336_subdev_ops);
	priv->subdev.flags |= V4L2_SUBDEV_FL_HAS_DEVNODE;

	v4l2_ctrl_handler_init(&priv->hdl, 3);
	v4l2_ctrl_new_std(&priv->hdl, &sc5336_ctrl_ops, V4L2_CID_VFLIP,
			  0, 1, 1, 0);
	v4l2_ctrl_new_std(&priv->hdl, &sc5336_ctrl_ops, V4L2_CID_HFLIP,
			  0, 1, 1, 0);
	priv->ctrl_sensor_get_id =
		v4l2_ctrl_new_custom(&priv->hdl, &config_sensor_get_id, NULL);
	priv->subdev.ctrl_handler = &priv->hdl;
	if (priv->hdl.error) {
		ret = priv->hdl.error;
		dev_err(&client->dev, "control handler error %d\n", ret);
		goto err_hdl;
	}

	ret = v4l2_ctrl_handler_setup(&priv->hdl);
	if (ret < 0)
		goto err_hdl;

	ret = v4l2_async_register_subdev(&priv->subdev);
	if (ret < 0) {
		dev_err(&client->dev, "v4l2 async register subdev: %d\n", ret);
		goto err_hdl;
	}

	sensor_sys_init();
	dev_info(&adapter->dev, "SC5336 Probed success, subdev:%p\n",
		 &priv->subdev);
	return 0;

err_hdl:
	v4l2_ctrl_handler_free(&priv->hdl);
	/* an SC5336 that failed to register: power it down again */
	if (check_id)
		sc5336_sen_set_power_off_func(priv);
	return ret;
}

static int sc5336_remove(struct i2c_client *client)
{
	struct sc5336_priv *priv = to_sc5336(client);

	v4l2_async_unregister_subdev(&priv->subdev);
	v4l2_device_unregister_subdev(&priv->subdev);
	v4l2_ctrl_handler_free(&priv->hdl);
	sensor_sys_exit();
	sc5336_sen_set_power_off_func(priv);
	return 0;
}

static const struct i2c_device_id sc5336_id[] = {
	{ DRIVER_NAME, 0 },
	{ }
};
MODULE_DEVICE_TABLE(i2c, sc5336_id);

/* the Anyka device trees name every sensor slot "anyka,sensor0" */
static const struct of_device_id sc5336_of_match[] = {
	{ .compatible = "anyka,sensor0" },
	{ }
};
MODULE_DEVICE_TABLE(of, sc5336_of_match);

static struct i2c_driver sc5336_i2c_driver = {
	.driver = {
		.name = DRIVER_NAME,
		.of_match_table = of_match_ptr(sc5336_of_match),
	},
	.probe = sc5336_probe,
	.remove = sc5336_remove,
	.id_table = sc5336_id,
};
module_i2c_driver(sc5336_i2c_driver);

MODULE_DESCRIPTION("SmartSens SC5336 driver for the Anyka AK3918AV100 ISP");
MODULE_AUTHOR("Anyka Microelectronic (template), OpenIPC");
MODULE_LICENSE("GPL v2");
MODULE_VERSION("1.0.0");

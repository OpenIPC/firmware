// SPDX-License-Identifier: GPL-2.0
/*
 * ImageDesign MIS4001 driver for the Anyka AK3918AV100 ISP (ak_isp.ko).
 *
 * An open sensor driver for the MIS4001. Written from:
 *   - the behaviour of the vendor's prebuilt sensor_mis2008.ko of the same
 *     ImageDesign family on this SoC, reverse engineered: the AK_ISP_SENSOR_CB
 *     handoff (core g_ctrl GET_SENSOR_CB), the private controls and ioctls
 *     ak_isp.ko and libplat_vi.so use, the get_parameter answers and the
 *     gain/exposure mapping;
 *   - MIS4001 register usage cross-checked with the public mis4001 drivers:
 *     thingino's ingenic-sdk (sensor/t41) for the 2560x1440@30 RAW12 init
 *     sequence and the exposure/fps handling, Rockchip's mis4001.c for the
 *     gain encoding.
 *
 * The camera this was brought up on is sold as carrying an "MIS5001"; the
 * part answers MIS4001's chip id 0x1311, hence the names.
 *
 * No ISP tuning file for this sensor ships with the SDK or this package, so
 * unlike the SC5336 the register init sequences are built in (module
 * parameter mode): 0 is the public driver's 2560x1440@30 RAW12 sequence, 1
 * a 2560x1440 RAW10 sequence dumped on the reference camera's I2C bus.
 */

#include <linux/delay.h>
#include <linux/errno.h>
#include <linux/gpio.h>
#include <linux/i2c.h>
#include <linux/init.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/of.h>
#include <linux/of_gpio.h>
#include <linux/slab.h>
#include <linux/string.h>
#include <linux/uaccess.h>
#include <linux/v4l2-mediabus.h>
#include <linux/videodev2.h>
#include <media/v4l2-async.h>
#include <media/v4l2-ctrls.h>
#include <media/v4l2-device.h>
#include <media/v4l2-subdev.h>

#include "ak_sensor_abi.h"
#include "mis4001_tables.h"
#include "mis4001_tables_vendor.h"

#define DRIVER_NAME		"mis4001"

#define SENSOR_I2C_ADDR		0x30
#define SENSOR_CHIP_ID		0x1311	/* 0x3000:0x3001 */
#define SENSOR_MCLK		24	/* MHz */
#define SENSOR_OUTPUT_WIDTH	2560
#define SENSOR_OUTPUT_HEIGHT	1440
#define SENSOR_BUS_TYPE		BUS_TYPE_RAW
#define MIPI_LANES		2

#define REG_ID_H	0x3000
#define REG_ID_L	0x3001
#define REG_STREAM	0x3006	/* 0x00 streaming, 0x02 standby */
/* 0x3007: bit0 mirror (horizontal), bit1 vflip (vertical) - per the public
 * ingenic mis4001 driver ("2'b01:mirror,2'b10:filp"), see mis4001_set_flip() */
#define REG_FLIP	0x3007
#define REG_FLIP_VSTART	0x3111	/* vertical window start, +1 on vflip */
#define REG_FLIP_VEND	0x3113	/* vertical window end, +1 on vflip */
#define REG_FLIP_HSTART	0x3115	/* horizontal window start, +1 on mirror */
#define REG_FLIP_HEND	0x3117	/* horizontal window end, +1 on mirror */
/*
 * The window base the init sequences leave behind: mis4001_init_regs and
 * mis4001_vendor_regs program the same four values (0x3111=0xfc,
 * 0x3113=0x9d, 0x3115=0x10, 0x3117=0x0f).  The vendor set_flip starts
 * from what the applied sequence left in the sensor; until the post-init
 * readback these are also what the flip cache carries (seeding the
 * power-on state instead - one above this base with 0x3007=03 - made a
 * flip before the first init program windows shifted one further).
 */
#define FLIP_BASE_VSTART	0xfc
#define FLIP_BASE_VEND		0x9d
#define FLIP_BASE_HSTART	0x10
#define FLIP_BASE_HEND		0x0f
#define REG_EXP_H	0x3100
#define REG_EXP_L	0x3101
#define REG_AGAIN	0x3102	/* (stage << 5) | fine, 1x = 0x00 */
#define REG_VTS_H	0x310c
#define REG_VTS_L	0x310d
#define REG_HTS_H	0x310e
#define REG_HTS_L	0x310f
#define REG_DGAIN_STAGE	0x3a00	/* digital gain stage (0..3) */
#define REG_DGAIN_FINE	0x3a01	/* digital gain fine */
#define REG_HTS_GATE	0x300b	/* 0 before / 1 after an HTS change */
#define REG_AE_A	0x4007	/* 0x78 when 200<exp<600, else 0xc4 */
#define REG_AE_B	0x401d	/* 0xa0 if exp_hi==0, else 0xa7 */

#define SENSOR_DEFAULT_VTS	1500	/* 0x5dc */
#define SENSOR_DEFAULT_HTS	3000	/* 0xbb8 */
/*
 * Frame length sanity floor: a frame of this mode is never shorter than
 * its active lines, so anything below SENSOR_OUTPUT_HEIGHT is not a
 * timing but a broken read.  The timing registers have been seen
 * reading back all-zero on this camera while the sensor is running
 * (issue #3185), and a read with one byte zeroed (0x05dc arriving as
 * 0x00dc) could happen the same way; such a truncated value would
 * clamp the exposure limit to a fraction of the frame, and a latch of
 * it would keep the limit broken for good.
 */
#define SENSOR_MIN_VTS		SENSOR_OUTPUT_HEIGHT
#define SENSOR_MAX_FPS		30
#define SENSOR_MIN_FPS		5

/*
 * MIPI CSI-2 lane rate, Mbps.  Runtime-tunable: ak_isp re-reads
 * GET_MIPI_MHZ on every vi_dev_open, so
 *   echo N > /sys/module/open_sensor_mis4001/parameters/lane_mbps
 * followed by a fresh VI open retunes the DPHY without reloading the
 * module.  675 is the value verified on the reference camera.
 */
static int lane_mbps = 675;
module_param(lane_mbps, int, 0644);
MODULE_PARM_DESC(lane_mbps, "mipi csi-2 lane rate, Mbps (default 675)");

/*
 * Register init sequence: 0 = the public driver's 2560x1440@30 RAW12
 * sequence (default), 1 = the reference camera's 2560x1440 RAW10 dump.
 * Read-only: the choice also fixes the MIPI data type reported to the ISP
 * (mis4001_mbus_code()), so it must not change under a running pipeline.
 */
static int mode;
module_param(mode, int, 0444);
MODULE_PARM_DESC(mode, "init sequence: 0=t41 RAW12@30, 1=camera RAW10 dump");

/* 1 = apply the init sequence libplat delivers via AK_SENSOR_SET_INIT
 * (what the vendor driver does with it), 0 = the built-in sequence. */
static int use_user_init;
module_param(use_user_init, int, 0644);
MODULE_PARM_DESC(use_user_init, "apply the SET_INIT sequence from userspace");

/* check_id: 1 = read the chip ID at probe and refuse other sensors */
static int check_id = 1;
module_param(check_id, int, 0644);
MODULE_PARM_DESC(check_id, "probe the chip ID before binding (0/1)");

/* the sensor's I2C address; the device tree's may be wrong, as in the
 * template, and the sensor sits at 0x30 anyway */
static int addr0 = SENSOR_I2C_ADDR;
module_param(addr0, int, 0444);
MODULE_PARM_DESC(addr0, "sensor i2c address (default 0x30)");

/* max fps of the init sequence, named as the vendor's sensor_mis2008.ko
 * names it */
static int MAX_FPS = SENSOR_MAX_FPS;
module_param(MAX_FPS, int, 0444);
MODULE_PARM_DESC(MAX_FPS, "max fps (default 30)");

/* 1 = also write the AE assist registers 0x4007/0x401d on every exposure
 * change, as the public mis4001 drivers do */
static int alter_ae_assist = 1;
module_param(alter_ae_assist, int, 0444);
MODULE_PARM_DESC(alter_ae_assist,
	"write AE assist regs 0x4007/0x401d on exposure change (default 1)");

struct mis4001_priv {
	struct i2c_client *client;
	struct v4l2_subdev sd;
	struct v4l2_ctrl_handler ctrl_handler;
	struct sensor_cb_info cb_info;
	int reset_gpio;
	int pwdn_gpio;
	u32 chip_id;
	int cur_fps;
	u32 cur_exp;		/* lines, from REG_EXP_H/L */
	u32 vts;
	u32 hts;
	int flip_state;		/* ABI-encoded: bit0 FLIP (vert), bit1 MIRROR */
	u8 flip_vstart;		/* post-init 0x3111, vendor set_flip base */
	u8 flip_vend;		/* post-init 0x3113 */
	u8 flip_hstart;		/* post-init 0x3115 */
	u8 flip_hend;		/* post-init 0x3117 */
	bool running;		/* the init sequence is written, hw is up */
	/*
	 * init_para is replaced by the AK_SENSOR_SET_INIT ioctl, consumed
	 * by the init callback and freed at remove; all of them run where
	 * they may sleep (I2C transfers), so a mutex serializes them
	 */
	struct mutex init_lock;
	AK_ISP_SENSOR_INIT_PARA init_para;	/* via AK_SENSOR_SET_INIT */
};

#define sd_to_mis4001(sd) container_of(sd, struct mis4001_priv, sd)

/* clientdata is &priv->sd, not priv: v4l2_i2c_subdev_init() stores the
 * subdev there.  Take the driver state out of it instead of assuming. */
static struct mis4001_priv *to_mis4001(const struct i2c_client *client)
{
	return container_of(i2c_get_clientdata(client), struct mis4001_priv,
			    sd);
}

/* AE start point for fast boot: the stock drivers of this family answer
 * GET_AE_FAST_DEFAULT with exactly this block */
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

/* ---------------------------------------------------------------- i2c */

/* 16-bit register address, 8-bit value, as the public mis4001 drivers */
static int mis4001_read(struct i2c_client *client, u16 reg, u8 *val)
{
	u8 buf[2] = { reg >> 8, reg & 0xff };
	struct i2c_msg msg[2] = {
		{ .addr = client->addr, .flags = 0, .len = 2, .buf = buf },
		{ .addr = client->addr, .flags = I2C_M_RD, .len = 1, .buf = val },
	};
	int ret = i2c_transfer(client->adapter, msg, 2);

	return ret == 2 ? 0 : (ret < 0 ? ret : -EIO);
}

static int mis4001_write(struct i2c_client *client, u16 reg, u8 val)
{
	u8 buf[3] = { reg >> 8, reg & 0xff, val };
	struct i2c_msg msg = {
		.addr = client->addr, .flags = 0, .len = 3, .buf = buf
	};
	int ret = i2c_transfer(client->adapter, &msg, 1);

	return ret == 1 ? 0 : (ret < 0 ? ret : -EIO);
}

static int mis4001_write_array(struct i2c_client *client,
			       const u16 (*regs)[2], int num)
{
	int i, ret;

	for (i = 0; i < num; i++) {
		u16 reg = regs[i][0];
		u16 val = regs[i][1];

		if (reg == MIS4001_REG_END)
			break;
		if (reg == MIS4001_REG_DELAY) {
			msleep(val);
			continue;
		}
		ret = mis4001_write(client, reg, (u8)val);
		if (ret)
			return ret;
	}
	return 0;
}

/* the assembled VTS must be a sane frame length (>= SENSOR_MIN_VTS, the
 * active line count): all-zero reads have been seen on this camera
 * while it runs (issue #3185), and a truncated read could do the same -
 * neither is a timing */
static bool mis4001_vts_valid(u32 vts)
{
	return vts >= SENSOR_MIN_VTS;
}

/* ------------------------------------------------------- power / stream */

/* the gpio direction is configured once at probe (output, powered); 1
 * powers the sensor down, the convention the vendor drivers use */
static void mis4001_pwdn(struct mis4001_priv *priv, int on)
{
	if (gpio_is_valid(priv->pwdn_gpio))
		gpio_set_value(priv->pwdn_gpio, on ? 1 : 0);
}

static int mis4001_stream(struct mis4001_priv *priv, int on)
{
	pr_info(DRIVER_NAME ": s_stream(%d) -> reg 0x%x=%s\n", on,
		REG_STREAM, on ? "0x00 streaming" : "0x02 standby");
	return mis4001_write(priv->client, REG_STREAM, on ? 0x00 : 0x02);
}

/*
 * Flip/mirror.
 *
 * The value coming from both AK_ISP's SET_FLIP_MIRROR and the V4L2 flip
 * controls is in the ak_sensor_abi.h encoding: bit0 FLIP = vertical,
 * bit1 MIRROR = horizontal (sc5336.c reads it the same way).  The sensor's
 * REG_FLIP 0x3007 is the other way round - bit0 mirror, bit1 vflip - per
 * the public ingenic mis4001 driver; the ABI bits are swapped below, just
 * before they reach the register.
 *
 * The window registers follow the vendor sensor_mis4001.ko (core_s_ctrl,
 * the 0x3004 path): it starts from the values the applied init sequence
 * left in the sensor and adds +1 to the pair of the flipped axis - bit0
 * to the vertical pair 0x3111/0x3113, bit1 to the horizontal pair
 * 0x3115/0x3117 - and writes 0x3007 = (flip<<1)|mirror last.  The base
 * is latched from a validated post-init readback; until the first init
 * the init sequences' own window base stands in (FLIP_BASE_*).
 */
static int mis4001_set_flip(struct mis4001_priv *priv, int state)
{
	int flip, mirror, reg, ret;

	if (state < 0 || state > 3)
		state = 0;
	priv->flip_state = state;
	flip = state & 1;		/* ABI bit0 (FLIP, vertical) = sensor bit1 */
	mirror = (state >> 1) & 1;	/* ABI bit1 (MIRROR) = sensor bit0 */
	reg = (flip << 1) | mirror;
	/* the window registers and the post-init latch in sen_init() are
	 * one state: hold init_lock so a flip cannot interleave with the
	 * init sequence or with the base it reads back */
	mutex_lock(&priv->init_lock);
	ret  = mis4001_write(priv->client, REG_FLIP_VSTART,
			     priv->flip_vstart + flip);
	ret += mis4001_write(priv->client, REG_FLIP_VEND,
			     priv->flip_vend + flip);
	ret += mis4001_write(priv->client, REG_FLIP_HSTART,
			     priv->flip_hstart + mirror);
	ret += mis4001_write(priv->client, REG_FLIP_HEND,
			     priv->flip_hend + mirror);
	ret += mis4001_write(priv->client, REG_FLIP, reg);
	mutex_unlock(&priv->init_lock);
	return ret;
}

/* --------------------------------------------------------- ak_isp callbacks */

static int mis4001_read_id(struct mis4001_priv *priv, u32 *id)
{
	u8 h = 0, l = 0;
	int ret;

	ret = mis4001_read(priv->client, REG_ID_H, &h);
	if (ret)
		return ret;
	ret = mis4001_read(priv->client, REG_ID_L, &l);
	if (ret)
		return ret;
	*id = ((u32)h << 8) | l;
	return 0;
}

/* a fresh I2C read, like the vendor drivers */
static int mis4001_probe_id_func(void *arg)
{
	struct mis4001_priv *priv = arg;
	u32 id = 0;
	int ret;

	ret = mis4001_read_id(priv, &id);
	if (ret)
		return ret;

	priv->chip_id = id;
	pr_info(DRIVER_NAME ": id:%x\n", id);

	if (check_id && id != SENSOR_CHIP_ID) {
		pr_err(DRIVER_NAME ": invalid id 0x%x, expect 0x%x\n",
		       id, SENSOR_CHIP_ID);
		return -ENODEV;
	}
	return (int)id;
}

/*
 * init: write the built-in register sequence, then stream on.
 *
 * The vendor mis2008.ko carries no register sequence of its own and relies
 * on userspace delivering one through AK_SENSOR_SET_INIT; with
 * use_user_init=1 that sequence is applied instead of the built-in one, in
 * either mode - it must match the data type the configured mode produces
 * (RAW10 for mode 1, RAW12 for mode 0), which is the tuning's business.
 * mode 1 writes only the RAW10 dump: the public RAW12 sequence leaves
 * RAW12-only registers (0x4100, 0x4101, 0x4103, 0x4007, ...) set, which
 * breaks the MIPI output while the sensor's data type is RAW10.
 */
static int mis4001_sen_init_func(void *arg, const AK_ISP_SENSOR_INIT_PARA *para)
{
	struct mis4001_priv *priv = arg;
	u8 tmp, vts_h = 0, vts_l = 0, vs = 0, ve = 0, hs = 0, he = 0;
	u32 vts;
	int ret;

	ret = mis4001_probe_id_func(arg);
	if (ret < 0)
		return ret;

	/* the SET_INIT swap in the ioctl and this consumption must not
	 * interleave; both sides sleep, so a mutex is fine */
	mutex_lock(&priv->init_lock);
	if (use_user_init && priv->init_para.num > 0 &&
	    priv->init_para.reg_info) {
		ret = mis4001_write_array(priv->client,
			(const u16 (*)[2])priv->init_para.reg_info,
			priv->init_para.num);
		if (ret) {
			mutex_unlock(&priv->init_lock);
			pr_err(DRIVER_NAME
				": SET_INIT sequence write failed: %d\n", ret);
			return ret;
		}
		pr_info(DRIVER_NAME ": applied %u SET_INIT registers\n",
			priv->init_para.num);
	} else if (mode == 1) {
		ret = mis4001_write_array(priv->client, mis4001_vendor_regs,
					  MIS4001_VENDOR_REGS_NUM);
		if (ret) {
			mutex_unlock(&priv->init_lock);
			pr_err(DRIVER_NAME
				": RAW10 sequence write failed: %d\n", ret);
			return ret;
		}
	} else if (mode == 0) {
		ret = mis4001_write_array(priv->client, mis4001_init_regs,
					  MIS4001_INIT_REGS_NUM);
		if (ret) {
			mutex_unlock(&priv->init_lock);
			pr_err(DRIVER_NAME
				": init sequence write failed: %d\n", ret);
			return ret;
		}
	} else {
		mutex_unlock(&priv->init_lock);
		pr_err(DRIVER_NAME ": unsupported mode %d\n", mode);
		return -EINVAL;
	}

	/* the vendor flip starts from the window values the applied
	 * sequence left in the sensor (sensor_mis4001.ko caches them to
	 * priv+0x154..0x157 right after init).  Read them back under the
	 * init lock and accept the set only when every register answers
	 * non-zero: reads returning zeros/garbage while the sensor runs
	 * are a known failure mode on this camera (issue #3185), and a
	 * zero- or stale-based cache would program broken windows on the
	 * next flip.  Both built-in sequences leave the same base - also
	 * the probe-time seed - so on any doubt that stands. */
	if (!mis4001_read(priv->client, REG_FLIP_VSTART, &vs) &&
	    !mis4001_read(priv->client, REG_FLIP_VEND, &ve) &&
	    !mis4001_read(priv->client, REG_FLIP_HSTART, &hs) &&
	    !mis4001_read(priv->client, REG_FLIP_HEND, &he) &&
	    vs && ve && hs && he) {
		priv->flip_vstart = vs;
		priv->flip_vend   = ve;
		priv->flip_hstart = hs;
		priv->flip_hend   = he;
	} else {
		pr_warn(DRIVER_NAME
			": flip window readback %02x/%02x/%02x/%02x unusable, keeping %02x/%02x/%02x/%02x\n",
			vs, ve, hs, he, priv->flip_vstart, priv->flip_vend,
			priv->flip_hstart, priv->flip_hend);
	}

	/* latch the frame timing the sequence left in the sensor.  VTS is
	 * published only when both bytes read back a sane frame length
	 * (mis4001_vts_valid()): a zero or truncated read would clamp the
	 * exposure limit once cached.  On failure the previous value - the
	 * probe-time default on the first init - stands.  cur_exp/hts are
	 * only informational, so their reads stay best-effort per byte. */
	if (!mis4001_read(priv->client, REG_EXP_H, &tmp))
		priv->cur_exp = (u32)tmp << 8;
	if (!mis4001_read(priv->client, REG_EXP_L, &tmp))
		priv->cur_exp |= tmp;
	vts = 0;
	if (!mis4001_read(priv->client, REG_VTS_H, &vts_h) &&
	    !mis4001_read(priv->client, REG_VTS_L, &vts_l))
		vts = ((u32)vts_h << 8) | vts_l;
	if (mis4001_vts_valid(vts))
		priv->vts = vts;
	else
		pr_warn(DRIVER_NAME ": vts read %u unusable, keeping %u\n",
			vts, priv->vts);
	if (!mis4001_read(priv->client, REG_HTS_H, &tmp))
		priv->hts = (u32)tmp << 8;
	if (!mis4001_read(priv->client, REG_HTS_L, &tmp))
		priv->hts |= tmp;
	if (!priv->hts)
		priv->hts = SENSOR_DEFAULT_HTS;
	mutex_unlock(&priv->init_lock);

	priv->cur_fps = SENSOR_MAX_FPS;
	priv->running = true;

	pr_info(DRIVER_NAME ": init done, exp:%d vts:%d hts:%d\n",
		priv->cur_exp, priv->vts, priv->hts);

	/* Nothing else starts the stream on this stack: ak_isp.ko issues
	 * neither s_stream(1) nor standby_out before the first frames are
	 * expected, and the vendor mis2008.ko's built-in sequence ends with
	 * the stream-on write as well.  Without this the sensor stays in
	 * standby and the MIPI link never clocks. */
	return mis4001_stream(priv, 1);
}

static int mis4001_read_reg_func(void *arg, const int reg_addr)
{
	struct mis4001_priv *priv = arg;
	u8 val = 0;
	int ret = mis4001_read(priv->client, (u16)reg_addr, &val);

	return ret ? ret : val;
}

static int mis4001_write_reg_func(void *arg, const int reg_addr, int value)
{
	struct mis4001_priv *priv = arg;

	return mis4001_write(priv->client, (u16)reg_addr, (u8)value);
}

static int mis4001_read_id_func(void *arg)
{
	struct mis4001_priv *priv = arg;

	return (int)priv->chip_id;
}

static int mis4001_max_exp(struct mis4001_priv *priv, int fps);

/*
 * Gain: the Anyka a_gain units (mis2008 RE) are 0x100 = 1x, linear * 256;
 * the sensor's units (Rockchip mis4001_set_gain_reg, identical math in
 * mis2008's update_a_gain) take g = a_gain / 2 (128 = 1x):
 *   analog  REG_AGAIN = (stage << 5) | fine, 1x..~16x
 *   digital REG_DGAIN_STAGE + REG_DGAIN_FINE above 16x, up to 128x
 */
static int mis4001_update_a_gain_func(void *arg, const unsigned int a_gain)
{
	struct mis4001_priv *priv = arg;
	unsigned int g = a_gain >> 1;
	u8 stage, fine, dg_stage, dg_fine;
	int ret;

	if (g < 128)
		g = 128;

	if (g < 256) {		/* 1x .. 2x */
		stage = 0; fine = (g - 128) / 4;
		dg_stage = 0; dg_fine = 160;
	} else if (g < 512) {	/* 2x .. 4x */
		stage = 1; fine = (g - 256) / 8;
		dg_stage = 0; dg_fine = 160;
	} else if (g < 1024) {	/* 4x .. 8x */
		stage = 2; fine = (g - 512) / 16;
		dg_stage = 0; dg_fine = 160;
	} else if (g < 2048) {	/* 8x .. 16x */
		stage = 3; fine = (g - 1024) / 32;
		dg_stage = 0; dg_fine = 160;
	} else if (g < 4096) {	/* 16x .. 32x */
		stage = 3; fine = 31;
		dg_stage = 0;
		dg_fine = (g - 2048) / 16 + 128;
		if (dg_fine < 160)
			dg_fine = 160;
	} else if (g < 8192) {	/* 32x .. 64x */
		stage = 3; fine = 31;
		dg_stage = 1; dg_fine = (g - 4096) / 16;
	} else if (g < 12288) {	/* 64x .. 96x */
		stage = 3; fine = 31;
		dg_stage = 2; dg_fine = (g - 8192) / 16;
	} else {		/* 96x .. 128x */
		if (g > 16383)
			g = 16383;
		stage = 3; fine = 31;
		dg_stage = 3; dg_fine = (g - 12288) / 16;
	}

	ret  = mis4001_write(priv->client, REG_AGAIN, (stage << 5) | fine);
	ret += mis4001_write(priv->client, REG_DGAIN_STAGE, dg_stage);
	ret += mis4001_write(priv->client, REG_DGAIN_FINE, dg_fine);
	return ret;
}

/*
 * The anyka d_gain units are unknown; the total gain rides on a_gain (the
 * mis2008 behaviour), and the ingenic driver stubs d_gain out as well.
 */
static int mis4001_update_d_gain_func(void *arg, const unsigned int d_gain)
{
	return 0;
}

/* exposure in lines, clamped to [2, mis4001_max_exp()] like the vendor
 * driver; the limit does not grow at a lower fps (the vendor answer is
 * the live VTS - 5 whatever the fps), the vendor stretches exposure at
 * lower rates by lengthening the line instead - see mis4001_apply_fps() */
static int mis4001_updata_exp_time_func(void *arg, unsigned int exp_time)
{
	struct mis4001_priv *priv = arg;
	unsigned int max = (unsigned int)mis4001_max_exp(priv, priv->cur_fps);
	int ret;
	u8 tmp;

	if (exp_time < 2)
		exp_time = 2;
	if (exp_time > max)
		exp_time = max;
	priv->cur_exp = exp_time;
	ret  = mis4001_write(priv->client, REG_EXP_H,
			     (u8)((exp_time >> 8) & 0xff));
	ret += mis4001_write(priv->client, REG_EXP_L, (u8)(exp_time & 0xff));

	if (alter_ae_assist) {
		/* AE assist registers, from the public mis4001 drivers */
		if (exp_time > 200 && exp_time < 600)
			ret += mis4001_write(priv->client, REG_AE_A, 0x78);
		else
			ret += mis4001_write(priv->client, REG_AE_A, 0xc4);

		if (!mis4001_read(priv->client, REG_EXP_H, &tmp) && tmp < 1)
			ret += mis4001_write(priv->client, REG_AE_B, 0xa0);
		else
			ret += mis4001_write(priv->client, REG_AE_B, 0xa7);
	}
	return ret;
}

static int mis4001_timer_func(void *arg)
{
	return 0;
}

static int mis4001_standby_in_func(void *arg)
{
	struct mis4001_priv *priv = arg;

	mis4001_stream(priv, 0);
	mis4001_pwdn(priv, 1);
	return 0;
}

static int mis4001_standby_out_func(void *arg)
{
	struct mis4001_priv *priv = arg;

	mis4001_pwdn(priv, 0);
	msleep(10);
	/* ak_isp.ko brings the stream up through this callback, not through
	 * s_stream(1); without the write the sensor stays in standby and the
	 * MIPI link never clocks */
	return mis4001_stream(priv, 1);
}

static int mis4001_get_resolution_func(void *arg, int *width, int *height)
{
	*width = SENSOR_OUTPUT_WIDTH;
	*height = SENSOR_OUTPUT_HEIGHT;
	return 0;
}

static int mis4001_get_mclk_func(void *arg)
{
	return SENSOR_MCLK;
}

static int mis4001_get_fps_func(void *arg)
{
	struct mis4001_priv *priv = arg;

	return priv->cur_fps;
}

static int mis4001_get_valid_coordinate_func(void *arg, int *x, int *y)
{
	*x = 0;
	*y = 0;
	return 0;
}

static enum sensor_bus_type mis4001_get_bus_type_func(void *arg)
{
	return SENSOR_BUS_TYPE;
}

static int mis4001_get_parameter_func(void *arg, int param, void *value)
{
	struct mis4001_priv *priv = arg;

	switch (param) {
	case GET_INTERFACE:
		*(int *)value = MIPI_INTERFACE;
		return 0;
	case GET_IO_LEVEL:
		*(int *)value = IO_LEVEL_1V8;
		return 0;
	case GET_MIPI_LANES:
		*(int *)value = MIPI_LANES;
		return 0;
	case GET_MIPI_MHZ:
		pr_info(DRIVER_NAME ": lane rate requested: %d Mbps\n",
			lane_mbps);
		*(int *)value = lane_mbps;
		return 0;
	case GET_RESET_GPIO:
		*(int *)value = priv->reset_gpio;
		return 0;
	case GET_PWDN_GPIO:
		*(int *)value = priv->pwdn_gpio;
		return 0;
	case GET_AE_FAST_DEFAULT:
		memcpy(value, &ae_fast_default, sizeof(ae_fast_default));
		return 0;
	case GET_SCAN_METHOD:
		*(int *)value = 1;	/* as the stock sensor_mis2008.ko */
		return 0;
	default:
		/* ak_isp.ko tolerates the failures of the rest (it defaults
		 * GET_DUAL_SYNC_MODE to 1) */
		pr_info(DRIVER_NAME ": param:%d not support\n", param);
		return -EINVAL;
	}
}

static int mis4001_power_on_func(void *arg)
{
	struct mis4001_priv *priv = arg;

	mis4001_pwdn(priv, 0);
	msleep(10);
	/* reset pulse: XSHUTDOWN is active low, hold it briefly, release
	 * and wait for the internal regulators before the first I2C
	 * access.  Values are conservative; the exact timing still needs
	 * a check on the reference camera. */
	if (gpio_is_valid(priv->reset_gpio)) {
		gpio_set_value(priv->reset_gpio, 0);
		msleep(10);
		gpio_set_value(priv->reset_gpio, 1);
		msleep(20);
	}
	return 0;
}

static int mis4001_power_off_func(void *arg)
{
	struct mis4001_priv *priv = arg;

	mis4001_stream(priv, 0);
	mis4001_pwdn(priv, 1);
	return 0;
}

/*
 * Frame rate changes do not touch VTS on this stack: the vendor
 * sensor_mis4001.ko of this camera answers GET_MAX_EXP_FOR_FPS with the
 * live VTS - 5 regardless of fps (mis4001_max_exp()), so exposure in
 * lines stays capped at the shipped 1500-line timing.  What the vendor
 * SET_FPS instead stretches is the line length 0x310e/0x310f -
 * hts_at_init * 20 / fps (HTS 3000: 30 fps -> 2000, 20 -> 3000,
 * 10 -> 6000; oddball divisors for 12/14) - and it re-applies the flip
 * windows afterwards; each line gets longer, so the exposure budget in
 * seconds still grows at a lower fps.  That HTS rewrite is deliberately
 * not reproduced here (reverse-engineering notes under issue #3185):
 * ak_isp asks fps 20 at stream start - for which the vendor write is a
 * no-op, 3000 -> 3000 - and fps 10 on its night path, and doing the
 * stretch right needs the per-sequence init fps and the 0x300b gate
 * verified on the camera first.
 */
static int mis4001_apply_fps(struct mis4001_priv *priv, const int fps)
{
	if (fps < SENSOR_MIN_FPS || fps > MAX_FPS) {
		pr_warn(DRIVER_NAME ": warn: fps(%d) not in range\n", fps);
		return -EINVAL;
	}
	priv->cur_fps = fps;
	pr_info(DRIVER_NAME ": fps %d, max exposure %d lines\n",
		fps, mis4001_max_exp(priv, fps));
	return 0;
}

static int mis4001_set_fps_func(void *arg, const int fps)
{
	return mis4001_apply_fps(arg, fps);
}

/* max exposure (lines): the vendor sensor_mis4001.ko shipped with this
 * camera answers GET_MAX_EXP_FOR_FPS with the live VTS (0x310c/0x310d)
 * minus 5, regardless of fps (disassembly of that prebuilt module: its
 * g_ctrl handler at offset 0xb48 computes read(0x310c)<<8 |
 * read(0x310d) - 5, and its own streaming trace writes
 * 3100/3101 = 05/d7 = 1495 = VTS(1500) - 5).  The fps-scaled formula
 * this driver answered before, taken from the public mis2008 driver -
 * vts_default * fps_default / fps - 10 - returns 2240 at 20 fps, so the
 * ISP asking for its config limit of 1500 lines gets exp == VTS: no
 * line blanking left, and the sensor stream breaks after one frame
 * (issue #3185). */
static int mis4001_max_exp(struct mis4001_priv *priv, int fps)
{
	u8 vts_h, vts_l;
	u32 vts = 0;
	int max;

	(void)fps;	/* the vendor limit does not depend on fps */

	if (!mis4001_read(priv->client, REG_VTS_H, &vts_h) &&
	    !mis4001_read(priv->client, REG_VTS_L, &vts_l))
		vts = ((u32)vts_h << 8) | vts_l;
	/* a successful but zeroed read (seen on this camera while running,
	 * issue #3185) or a truncated one (which could happen the same way)
	 * must not shrink the limit, or the exposure written from it: fall
	 * back to the init-latched VTS, then to the default */
	if (!mis4001_vts_valid(vts))
		vts = priv->vts;
	if (!mis4001_vts_valid(vts))
		vts = SENSOR_DEFAULT_VTS;

	/* with vts validated against SENSOR_MIN_VTS this never bites; it
	 * keeps the limit above the exposure callback's own floor of 2
	 * lines should the validation constants ever change */
	max = (int)vts - 5;
	return max < 2 ? 2 : max;
}

/* static callback table - the field order is the ABI of ak_isp.ko */
static const AK_ISP_SENSOR_CB mis4001_sensor_cb = {
	.sensor_init_func		= mis4001_sen_init_func,
	.sensor_read_reg_func		= mis4001_read_reg_func,
	.sensor_write_reg_func		= mis4001_write_reg_func,
	.sensor_read_id_func		= mis4001_read_id_func,
	.sensor_update_a_gain_func	= mis4001_update_a_gain_func,
	.sensor_update_d_gain_func	= mis4001_update_d_gain_func,
	.sensor_updata_exp_time_func	= mis4001_updata_exp_time_func,
	.sensor_timer_func		= mis4001_timer_func,
	.sensor_set_standby_in_func	= mis4001_standby_in_func,
	.sensor_set_standby_out_func	= mis4001_standby_out_func,
	.sensor_probe_id_func		= mis4001_probe_id_func,
	.sensor_get_resolution_func	= mis4001_get_resolution_func,
	.sensor_get_mclk_func		= mis4001_get_mclk_func,
	.sensor_get_fps_func		= mis4001_get_fps_func,
	.sensor_get_valid_coordinate_func = mis4001_get_valid_coordinate_func,
	.sensor_get_bus_type_func	= mis4001_get_bus_type_func,
	.sensor_get_parameter_func	= mis4001_get_parameter_func,
	.sensor_set_power_on_func	= mis4001_power_on_func,
	.sensor_set_power_off_func	= mis4001_power_off_func,
	.sensor_set_fps_func		= mis4001_set_fps_func,
	.sensor_get_fast_para_func	= NULL,
};

/* ------------------------------------------------- v4l2 subdev ops */

static int mis4001_core_g_ctrl(struct v4l2_subdev *sd, struct v4l2_control *ctrl)
{
	struct mis4001_priv *priv = sd_to_mis4001(sd);

	switch (ctrl->id) {
	case GET_SENSOR_ID:
		ctrl->value = (int)SENSOR_CHIP_ID;
		break;
	case GET_SENSOR_CB:
		/* ak_isp.ko's notifier_bound() reaches the callback table
		 * through this */
		ctrl->value = (int)&priv->cb_info;
		break;
	case GET_MAX_EXP_FOR_FPS:
		/* ctrl->value carries the requested fps */
		ctrl->value = mis4001_max_exp(priv, ctrl->value);
		break;
	default:
		pr_info(DRIVER_NAME ": cmd:%d not support\n", ctrl->id);
		return -EINVAL;
	}
	return 0;
}

static int mis4001_core_s_ctrl(struct v4l2_subdev *sd, struct v4l2_control *ctrl)
{
	struct mis4001_priv *priv = sd_to_mis4001(sd);

	switch (ctrl->id) {
	case V4L2_CID_HFLIP:
		return mis4001_set_flip(priv,
			(priv->flip_state & (1 << FLIP_OFFSET)) |
			(ctrl->value ? (1 << MIRROR_OFFSET) : 0));
	case V4L2_CID_VFLIP:
		return mis4001_set_flip(priv,
			(priv->flip_state & (1 << MIRROR_OFFSET)) |
			(ctrl->value ? (1 << FLIP_OFFSET) : 0));
	case SET_FPS_DIRECT:
		return mis4001_apply_fps(priv, ctrl->value);
	case SET_ISP_MISC_CALLBACK:
		/* The payload is an isp_timing_cb_info; the stock
		 * sensor_mis2008.ko copies it into a field nothing ever
		 * reads and returns 0, and ak_isp.ko only prints a warning
		 * on a failure, so the same is answered here. */
		return 0;
	case SET_FLIP_MIRROR:
		/* bit0 FLIP (vertical), bit1 MIRROR (horizontal), the
		 * ak_sensor_abi.h encoding; mis4001_set_flip() translates
		 * it to the sensor's own 0x3007 bits */
		return mis4001_set_flip(priv, ctrl->value);
	default:
		pr_info(DRIVER_NAME ": s_ctrl cmd:%d not support\n", ctrl->id);
		return -EINVAL;
	}
	return 0;
}

static int mis4001_core_s_power(struct v4l2_subdev *sd, int on)
{
	struct mis4001_priv *priv = sd_to_mis4001(sd);

	return on ? mis4001_standby_out_func(priv)
		  : mis4001_standby_in_func(priv);
}

static long mis4001_core_ioctl(struct v4l2_subdev *sd, unsigned int cmd,
			       void *arg)
{
	struct mis4001_priv *priv = sd_to_mis4001(sd);
	AK_ISP_SENSOR_INIT_PARA *para = arg;

	switch (cmd) {
	case AK_SENSOR_SET_INIT: /* from libplat_vi.so */
	{
		AK_ISP_SENSOR_REG_INFO *regs, *old;

		if (!arg)
			return -EINVAL;
		/* NOTE: the v4l2 core (video_usercopy) passes a kernel
		 * copy of the user argument; para->reg_info is still the
		 * userspace pointer inside that copy (same as the vendor
		 * mis2008.ko sees).  The whole swap is under init_lock:
		 * it serializes concurrent SET_INIT ioctls, and the init
		 * callback can never see a half-replaced or freed table. */
		mutex_lock(&priv->init_lock);
		regs = kzalloc(para->num * sizeof(*regs), GFP_KERNEL);
		if (!regs) {
			mutex_unlock(&priv->init_lock);
			return -ENOMEM;
		}
		if (para->num && copy_from_user(regs,
						(void __user *)para->reg_info,
						para->num * sizeof(*regs))) {
			kfree(regs);
			mutex_unlock(&priv->init_lock);
			return -EFAULT;
		}
		/* replace the userspace pointer with the kernel copy, same
		 * as mis2008 does, and only then drop the old table */
		para->reg_info = regs;
		old = priv->init_para.reg_info;
		priv->init_para.num = para->num;
		priv->init_para.reg_info = regs;
		mutex_unlock(&priv->init_lock);
		kfree(old);
		pr_info(DRIVER_NAME ": SET_INIT: %d registers\n", para->num);
		return 0;
	}

	case AK_SENSOR_GET_MAX_EXP_FOR_FPS: {
		struct sensor_max_exp_for_fps *m = arg;

		if (!m)
			return -EINVAL;
		m->max_exp = mis4001_max_exp(priv, m->fps);
		return 0;
	}
	default:
		pr_info(DRIVER_NAME ": cmd:%d not support\n", cmd);
		return -ENOIOCTLCMD;
	}
}

static int mis4001_s_stream(struct v4l2_subdev *sd, int enable)
{
	struct mis4001_priv *priv = sd_to_mis4001(sd);

	return mis4001_stream(priv, enable);
}

static int mis4001_cropcap(struct v4l2_subdev *sd, struct v4l2_cropcap *a)
{
	a->bounds.left = 0;
	a->bounds.top = 0;
	a->bounds.width = SENSOR_OUTPUT_WIDTH;
	a->bounds.height = SENSOR_OUTPUT_HEIGHT;
	a->defrect = a->bounds;
	a->type = V4L2_BUF_TYPE_VIDEO_CAPTURE;
	return 0;
}

static int mis4001_g_crop(struct v4l2_subdev *sd, struct v4l2_crop *a)
{
	a->c.left = 0;
	a->c.top = 0;
	a->c.width = SENSOR_OUTPUT_WIDTH;
	a->c.height = SENSOR_OUTPUT_HEIGHT;
	return 0;
}

static int mis4001_s_crop(struct v4l2_subdev *sd, const struct v4l2_crop *a)
{
	return 0;
}

static int mis4001_g_mbus_config(struct v4l2_subdev *sd,
				 struct v4l2_mbus_config *cfg)
{
	cfg->type = V4L2_MBUS_CSI2;
	cfg->flags = V4L2_MBUS_CSI2_2_LANE | V4L2_MBUS_CSI2_CHANNEL_0;
	return 0;
}

/*
 * The Anyka VI/ISP uses the mbus code to pick the RAW bit depth: the mode 1
 * sequence is RAW10, the mode 0 sequence RAW12; reporting the matching code
 * matters, or the ISP scales the data for the wrong depth (RAW10 processed
 * as 12-bit comes out ~50x darker).  Both sequences read out GRBG.
 */
static u32 mis4001_mbus_code(void)
{
	/* mode is validated at probe (only 0 and 1 get that far) */
	return mode == 1 ? MEDIA_BUS_FMT_SGRBG10_1X10
			 : MEDIA_BUS_FMT_SGRBG12_1X12;
}

static int mis4001_enum_mbus_code(struct v4l2_subdev *sd,
				  struct v4l2_subdev_pad_config *cfg,
				  struct v4l2_subdev_mbus_code_enum *code)
{
	if (code->index)
		return -EINVAL;
	code->code = mis4001_mbus_code();
	return 0;
}

static int mis4001_get_fmt(struct v4l2_subdev *sd,
			   struct v4l2_subdev_pad_config *cfg,
			   struct v4l2_subdev_format *format)
{
	struct v4l2_mbus_framefmt *mf = &format->format;

	mf->width = SENSOR_OUTPUT_WIDTH;
	mf->height = SENSOR_OUTPUT_HEIGHT;
	mf->code = mis4001_mbus_code();
	mf->colorspace = V4L2_COLORSPACE_SRGB;
	mf->field = V4L2_FIELD_NONE;
	return 0;
}

static int mis4001_set_fmt(struct v4l2_subdev *sd,
			   struct v4l2_subdev_pad_config *cfg,
			   struct v4l2_subdev_format *format)
{
	/* one fixed mode: whatever is asked, this is what the sensor gives */
	return mis4001_get_fmt(sd, cfg, format);
}

static int mis4001_get_selection(struct v4l2_subdev *sd,
				 struct v4l2_subdev_pad_config *cfg,
				 struct v4l2_subdev_selection *sel)
{
	sel->r.left = 0;
	sel->r.top = 0;
	sel->r.width = SENSOR_OUTPUT_WIDTH;
	sel->r.height = SENSOR_OUTPUT_HEIGHT;
	return 0;
}

static int mis4001_set_selection(struct v4l2_subdev *sd,
				 struct v4l2_subdev_pad_config *cfg,
				 struct v4l2_subdev_selection *sel)
{
	return mis4001_get_selection(sd, cfg, sel);
}

static const struct v4l2_subdev_core_ops mis4001_core_ops = {
	.g_ctrl		= mis4001_core_g_ctrl,
	.s_ctrl		= mis4001_core_s_ctrl,
	.ioctl		= mis4001_core_ioctl,
	.s_power	= mis4001_core_s_power,
};

static const struct v4l2_subdev_video_ops mis4001_video_ops = {
	.s_stream	= mis4001_s_stream,
	.cropcap	= mis4001_cropcap,
	.g_crop		= mis4001_g_crop,
	.s_crop		= mis4001_s_crop,
	.g_mbus_config	= mis4001_g_mbus_config,
};

static const struct v4l2_subdev_pad_ops mis4001_pad_ops = {
	.enum_mbus_code	= mis4001_enum_mbus_code,
	.get_fmt	= mis4001_get_fmt,
	.set_fmt	= mis4001_set_fmt,
	.get_selection	= mis4001_get_selection,
	.set_selection	= mis4001_set_selection,
};

static const struct v4l2_subdev_ops mis4001_subdev_ops = {
	.core	= &mis4001_core_ops,
	.video	= &mis4001_video_ops,
	.pad	= &mis4001_pad_ops,
};

/* v4l2 ctrls: flip controls and the get-id control libplat_vi.so reads */
static int mis4001_g_volatile_ctrl(struct v4l2_ctrl *ctrl)
{
	struct mis4001_priv *priv =
		container_of(ctrl->handler, struct mis4001_priv, ctrl_handler);

	if (ctrl->id == SENSOR_GET_ID)
		ctrl->val = (int)priv->chip_id;
	return 0;
}

/*
 * The control-framework path (VIDIOC_S_CTRL on the subdev node when the
 * ctrl_handler is set).  Before the init sequence has run there is nothing
 * to write to - the sensor may be unpowered, and v4l2_ctrl_handler_setup()
 * calls this at probe - so, like sc5336, write nothing until it is.
 */
static int mis4001_s_ctrl(struct v4l2_ctrl *ctrl)
{
	struct mis4001_priv *priv =
		container_of(ctrl->handler, struct mis4001_priv, ctrl_handler);

	if (!priv->running)
		return 0;

	switch (ctrl->id) {
	case V4L2_CID_HFLIP:
		return mis4001_set_flip(priv,
			(priv->flip_state & (1 << FLIP_OFFSET)) |
			(ctrl->val ? (1 << MIRROR_OFFSET) : 0));
	case V4L2_CID_VFLIP:
		return mis4001_set_flip(priv,
			(priv->flip_state & (1 << MIRROR_OFFSET)) |
			(ctrl->val ? (1 << FLIP_OFFSET) : 0));
	default:
		return -EINVAL;
	}
}

static const struct v4l2_ctrl_ops mis4001_ctrl_ops = {
	.g_volatile_ctrl = mis4001_g_volatile_ctrl,
	.s_ctrl = mis4001_s_ctrl,
};

static const struct v4l2_ctrl_config mis4001_ctrl_get_id = {
	.ops = &mis4001_ctrl_ops,
	.id = SENSOR_GET_ID,
	.name = "get_sensor_id",
	.type = V4L2_CTRL_TYPE_INTEGER,
	.min = 0,
	.max = 0x0fffffff,
	.step = 1,
	.def = 0,
	.flags = V4L2_CTRL_FLAG_VOLATILE | V4L2_CTRL_FLAG_READ_ONLY,
};

/* ------------------------------------------------------ i2c driver */

static int mis4001_probe(struct i2c_client *client,
			 const struct i2c_device_id *id)
{
	struct mis4001_priv *priv;
	u32 id_val = 0;
	int ret;

	if (!i2c_check_functionality(client->adapter, I2C_FUNC_I2C)) {
		pr_err(DRIVER_NAME ": I2C adapter lacks plain I2C\n");
		return -EIO;
	}

	/* mode decides the register sequence and the MIPI data type
	 * reported to the ISP; anything but the two sequences the driver
	 * carries cannot work */
	if (mode != 0 && mode != 1) {
		pr_err(DRIVER_NAME
			": mode=%d unsupported (0 = RAW12 t41, 1 = RAW10 vendor dump)\n",
			mode);
		return -EINVAL;
	}

	priv = devm_kzalloc(&client->dev, sizeof(*priv), GFP_KERNEL);
	if (!priv)
		return -ENOMEM;
	mutex_init(&priv->init_lock);
	/* the flip window base until the post-init readback in sen_init
	 * refreshes it: the values both init sequences program (the
	 * power-on state is one above this with 0x3007=03; seeding that
	 * instead made a flip before the first init program windows
	 * shifted one further) */
	priv->flip_vstart = FLIP_BASE_VSTART;
	priv->flip_vend   = FLIP_BASE_VEND;
	priv->flip_hstart = FLIP_BASE_HSTART;
	priv->flip_hend   = FLIP_BASE_HEND;

	/* "reset-gpio" / "pwdn-gpio", the properties the vendor DTs carry.
	 * Both configured as outputs right away - reset deasserted, pwdn
	 * deasserted (sensor powered) - so the ID read below sees the
	 * part, and mis4001_pwdn()/the power_on reset pulse write a line
	 * whose direction is known. */
	priv->reset_gpio = of_get_named_gpio_flags(client->dev.of_node,
						   "reset-gpio", 0, NULL);
	priv->pwdn_gpio = of_get_named_gpio_flags(client->dev.of_node,
						  "pwdn-gpio", 0, NULL);
	if (priv->reset_gpio >= 0) {
		if (devm_gpio_request(&client->dev, priv->reset_gpio,
				      "sensor-reset") ||
		    gpio_direction_output(priv->reset_gpio, 1)) {
			pr_warn(DRIVER_NAME ": reset-gpio %d busy\n",
				priv->reset_gpio);
			priv->reset_gpio = -1;
		}
	} else {
		pr_warn(DRIVER_NAME ": no reset-gpio in DT\n");
		priv->reset_gpio = -1;
	}
	if (priv->pwdn_gpio >= 0) {
		if (devm_gpio_request(&client->dev, priv->pwdn_gpio,
				      "sensor-pwdn") ||
		    gpio_direction_output(priv->pwdn_gpio, 0)) {
			pr_warn(DRIVER_NAME ": pwdn-gpio %d busy\n",
				priv->pwdn_gpio);
			priv->pwdn_gpio = -1;
		}
	} else {
		pr_warn(DRIVER_NAME ": no pwdn-gpio in DT\n");
		priv->pwdn_gpio = -1;
	}

	client->addr = (u16)addr0;
	priv->client = client;
	priv->flip_state = 0;
	priv->cur_fps = SENSOR_MAX_FPS;
	priv->vts = SENSOR_DEFAULT_VTS;
	priv->hts = SENSOR_DEFAULT_HTS;
	priv->chip_id = SENSOR_CHIP_ID;

	/* ak_isp.ko reaches cb_info through the core g_ctrl GET_SENSOR_CB */
	priv->cb_info.cb = (AK_ISP_SENSOR_CB *)&mis4001_sensor_cb;
	priv->cb_info.arg = priv;

	/*
	 * Verify the chip before binding.  Every sensor driver of this
	 * kernel matches the same "anyka,sensor0" DT node, and whichever
	 * binds first owns it for good - check_id is only looked at again
	 * at init time, after the node is taken.  So with check_id=1 a
	 * failed ID read is fatal here: binding "anyway" would squat on
	 * the shared node and keep the right driver out (on the reference
	 * camera the read answers 0x1311 at probe, so this costs nothing
	 * in practice).  With check_id=0 the read is best-effort.
	 */
	ret = mis4001_read_id(priv, &id_val);
	if (ret) {
		if (check_id) {
			pr_err(DRIVER_NAME
				": id read failed (%d), not binding\n", ret);
			mis4001_pwdn(priv, 1);
			return ret;
		}
		pr_warn(DRIVER_NAME
			": id read failed (%d), check_id=0, binding anyway\n",
			ret);
	} else {
		priv->chip_id = id_val;
		if (check_id && id_val != SENSOR_CHIP_ID) {
			pr_err(DRIVER_NAME ": id 0x%x != 0x%x, aborting probe\n",
			       id_val, SENSOR_CHIP_ID);
			mis4001_pwdn(priv, 1);
			return -ENODEV;
		}
	}
	pr_info(DRIVER_NAME ": id:%x\n", priv->chip_id);

	/* no i2c_set_clientdata() here: v4l2_i2c_subdev_init() below
	 * stores &priv->sd as the clientdata, and remove() reads it back
	 * through to_mis4001() */
	v4l2_i2c_subdev_init(&priv->sd, client, &mis4001_subdev_ops);
	/* the devnode must exist: the vendor libplat_vi.so opens
	 * /dev/v4l-subdev0 directly */
	priv->sd.flags |= V4L2_SUBDEV_FL_HAS_DEVNODE;

	v4l2_ctrl_handler_init(&priv->ctrl_handler, 3);
	v4l2_ctrl_new_std(&priv->ctrl_handler, &mis4001_ctrl_ops,
			  V4L2_CID_HFLIP, 0, 1, 1, 0);
	v4l2_ctrl_new_std(&priv->ctrl_handler, &mis4001_ctrl_ops,
			  V4L2_CID_VFLIP, 0, 1, 1, 0);
	v4l2_ctrl_new_custom(&priv->ctrl_handler, &mis4001_ctrl_get_id, NULL);
	priv->sd.ctrl_handler = &priv->ctrl_handler;
	if (priv->ctrl_handler.error) {
		ret = priv->ctrl_handler.error;
		dev_err(&client->dev, "control handler error %d\n", ret);
		goto err_hdl;
	}
	v4l2_ctrl_handler_setup(&priv->ctrl_handler);

	ret = v4l2_async_register_subdev(&priv->sd);
	if (ret < 0) {
		dev_err(&client->dev, "v4l2 async register subdev: %d\n", ret);
		goto err_hdl;
	}

	/*
	 * No /sys/kernel/sensor_sys of our own: on this platform ak_isp.ko
	 * creates that kobject itself, and kobject_create_and_add() would
	 * hand back its kobject with an extra reference, making the unload
	 * order of the two modules matter.  The sensor id is reachable
	 * through the SENSOR_GET_ID v4l2 control.
	 */

	dev_info(&client->dev, DRIVER_NAME " Probed success, subdev:%p\n",
		 &priv->sd);
	return 0;

err_hdl:
	v4l2_ctrl_handler_free(&priv->ctrl_handler);
	return ret;
}

static int mis4001_remove(struct i2c_client *client)
{
	struct mis4001_priv *priv = to_mis4001(client);
	AK_ISP_SENSOR_REG_INFO *regs;

	v4l2_async_unregister_subdev(&priv->sd);
	v4l2_device_unregister_subdev(&priv->sd);

	/* quiesce the hardware: stop the stream if it is up, then power
	 * down.  Failures are logged, not fatal - the device is going
	 * away anyway. */
	if (priv->running) {
		int ret = mis4001_stream(priv, 0);

		if (ret)
			dev_warn(&client->dev, "stream off at remove: %d\n",
				 ret);
		priv->running = false;
	}
	mis4001_pwdn(priv, 1);

	v4l2_ctrl_handler_free(&priv->ctrl_handler);

	mutex_lock(&priv->init_lock);
	regs = priv->init_para.reg_info;
	priv->init_para.reg_info = NULL;
	priv->init_para.num = 0;
	mutex_unlock(&priv->init_lock);
	kfree(regs);
	mutex_destroy(&priv->init_lock);
	return 0;
}

static const struct i2c_device_id mis4001_id[] = {
	{ DRIVER_NAME, 0 },
	{ }
};
MODULE_DEVICE_TABLE(i2c, mis4001_id);

/* every Anyka sensor driver of this kernel binds the same DT node,
 * compatible "anyka,sensor0"; the sensor is told apart by check_id at
 * probe/init time */
static const struct of_device_id mis4001_of_match[] = {
	{ .compatible = "anyka,sensor0" },
	{ }
};
MODULE_DEVICE_TABLE(of, mis4001_of_match);

static struct i2c_driver mis4001_i2c_driver = {
	.driver = {
		.name = DRIVER_NAME,
		.of_match_table = mis4001_of_match,
	},
	.probe = mis4001_probe,
	.remove = mis4001_remove,
	.id_table = mis4001_id,
};
module_i2c_driver(mis4001_i2c_driver);

MODULE_DESCRIPTION("ImageDesign MIS4001 driver for the Anyka AK3918AV100 ISP");
MODULE_AUTHOR("OpenIPC");
MODULE_LICENSE("GPL v2");
MODULE_VERSION("1.0.0");
MODULE_ALIAS("i2c:mis4001");

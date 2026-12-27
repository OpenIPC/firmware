// SPDX-License-Identifier: GPL-2.0
/*
 * gpiostep - in-kernel GPIO half-step pan/tilt stepper driver.
 *
 * A clean reimplementation of the vendor "gpioStep"/"motor" behaviour observed
 * on Goke GK7205V510 cameras (model NC-IPTC2200_DL): two 4-wire stepper coils
 * driven over GPIO. The stepping runs entirely in kernel context with direct
 * gpio_set_value(), which avoids the syscall traffic of the userspace
 * gpio-motors tool. Timing granularity depends on the kernel: with
 * CONFIG_HIGH_RES_TIMERS (gk7205v500) every delay is a precise sleep; without
 * it a sleep rounds up to the tick, so sub-tick delays busy-wait between
 * scheduler yields (see step_delay()).
 *
 * Control is via a misc char device /dev/motorDev and a single ioctl. The pin
 * map defaults to the GK7205V510 layout and is overridable with module params:
 *
 *   insmod gpiostep.ko pan_gpios=3,4,72,73 tilt_gpios=69,59,58,57
 *
 * Some heads drive the two coils through a 74HC595 shift register instead of
 * eight SoC pins (Heimlink HM202, SSC325: vendor driver "MStar-SC325 74HC595
 * ptz device driver"). Naming the register's three pins switches to that:
 *
 *   insmod gpiostep.ko sr_gpios=53,47,52 pan_bits=0,1,2,3 tilt_bits=4,5,6,7
 *
 * sr_gpios is serial clock, serial data and latch; pan_bits/tilt_bits say on
 * which outputs Q0-Q7 coils a,b,c,d sit (these defaults). Both axes then share
 * one shadow byte, and every coil change shifts all eight bits out, MSB first,
 * and latches them. The register's outputs come up undefined at power-on,
 * which can leave a coil energised, so loading clears it. pan_gpios and
 * tilt_gpios are not used in this mode.
 *
 * Step semantics (one "step" == one full 8-phase cycle) and the half-step
 * sequence are identical to general/package/gpio-motors/src/gpio-motors.c.
 *
 * A move from rest does not start at the delay it asks for. A stepper has a
 * rate it can start at from standstill and a higher one it can run at once
 * moving, and in between it misses steps: on a GK7205V510 pan/tilt head,
 * 40-step moves started cold at 700us per micro-step lost 2-22 steps where
 * 833us and slower lost none. So a move from rest starts at ramp_start_us
 * and accelerates to its own delay over ramp_microsteps (constant
 * acceleration: speed squared grows by the same amount every micro-step). A
 * delay of ramp_start_us or longer runs flat, exactly as before.
 *
 * A caller that drives continuous motion as a train of short moves (the
 * majestic-af plugin issues 2 steps per ioctl while a direction is held)
 * must not be sent back to rest by every move. Each axis therefore keeps the
 * coils energised for hold_ms after a move and remembers its direction and
 * speed: a move in the same direction that starts within two micro-step
 * periods of the last one carries on at that speed, and anything else - a
 * reversal, a pause, released coils - ramps up again. Holding the field over
 * the gap also stops the rotor where the last micro-step put it, rather than
 * letting it coast on when a fast move ends.
 */
#include <linux/delay.h>
#include <linux/fs.h>
#include <linux/gpio.h>
#include <linux/jiffies.h>
#include <linux/miscdevice.h>
#include <linux/module.h>
#include <linux/mutex.h>
#include <linux/sched.h>
#include <linux/spinlock.h>
#include <linux/uaccess.h>
#include <linux/kernel.h>
#include <linux/ktime.h>
#include <linux/workqueue.h>
#include <linux/math64.h>
#include <linux/version.h>

#include "gpiostep.h"

#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 5, 0)
#include <linux/gpio/consumer.h>
#define gpio_cansleep(gpio)	gpiod_cansleep(gpio_to_desc(gpio))
#endif

#if LINUX_VERSION_CODE < KERNEL_VERSION(3, 17, 0)
/* ktime_ms_delta() arrived in 3.17; the GK710x kernel is 3.4 */
static inline s64 ktime_ms_delta(const ktime_t later, const ktime_t earlier)
{
	return div_s64(ktime_us_delta(later, earlier), 1000);
}
#endif

#ifdef GPIOSTEP_FH_PINCTRL
#include <mach/pinctrl.h>

/* FH885xV200: a pad keeps the function it booted with when its GPIO is
 * claimed, and the motor pads of the Tuya F1602-D2 boot in functions 2 and 7
 * (OpenIPC/majestic#412). The kernel's pin table names each GPIO as a device
 * with one mux of the same name, its own pad, so that switches it. Every GPIO
 * 0-63 has that entry on all six FH885xV2x0 parts, so a failure means a pin
 * this module cannot drive, and the load is refused rather than stepping a
 * coil that never moves. */
static int mux_gpio(int gpio)
{
	char name[16];
	int ret;

	snprintf(name, sizeof(name), "GPIO%d", gpio);
	ret = fh_pinctrl_smux(name, name, 0, 0);
	if (ret) {
		pr_err("gpiostep: gpio %d: its pad cannot be switched to it (%d)\n",
		       gpio, ret);
		return -EINVAL;
	}
	return 0;
}
#else
static inline int mux_gpio(int gpio)
{
	return 0;
}
#endif

/* module_param_array() writes the count only when the parameter is given.
 * Built for Goke (GPIOSTEP_GK7205V510_PINS), the counts start at 4, so a plain
 * insmod drives the GK7205V510 map: pan (roll) = 3,4,72,73 ; tilt (pitch) =
 * 69,59,58,57. Built for any other SoC there is no default map: the counts
 * start at 0, and a plain insmod is refused before it claims a pin, since
 * that SoC's GPIOs 3, 4, 57... may drive something else entirely. */
#ifdef GPIOSTEP_GK7205V510_PINS
static int pan_gpios[4] = { 3, 4, 72, 73 };
static int tilt_gpios[4] = { 69, 59, 58, 57 };
static int n_pan = 4, n_tilt = 4;
#else
static int pan_gpios[4];
static int tilt_gpios[4];
static int n_pan, n_tilt;
#endif
module_param_array(pan_gpios, int, &n_pan, 0444);
MODULE_PARM_DESC(pan_gpios, "4 GPIO numbers for the pan coil");
module_param_array(tilt_gpios, int, &n_tilt, 0444);
MODULE_PARM_DESC(tilt_gpios, "4 GPIO numbers for the tilt coil");

/* 74HC595 mode: unset (n_sr == 0) unless the pins are named. n_pan_bits and
 * n_tilt_bits stay 0 unless the outputs are named too; the defaults then hold. */
static int sr_gpios[3];
static int pan_bits[4] = { 0, 1, 2, 3 };
static int tilt_bits[4] = { 4, 5, 6, 7 };
static int n_sr, n_pan_bits, n_tilt_bits;
module_param_array(sr_gpios, int, &n_sr, 0444);
MODULE_PARM_DESC(sr_gpios, "74HC595 serial clock, data and latch GPIOs (coils on a shift register)");
module_param_array(pan_bits, int, &n_pan_bits, 0444);
MODULE_PARM_DESC(pan_bits, "74HC595 outputs (0-7) of the pan coil's a,b,c,d");
module_param_array(tilt_bits, int, &n_tilt_bits, 0444);
MODULE_PARM_DESC(tilt_bits, "74HC595 outputs (0-7) of the tilt coil's a,b,c,d");

static int ramp_start_us = 2000;
module_param(ramp_start_us, int, 0644);
MODULE_PARM_DESC(ramp_start_us,
		 "Per-micro-step delay a move from rest starts at, us (0 = no ramp)");
static int ramp_microsteps = 64;
module_param(ramp_microsteps, int, 0644);
MODULE_PARM_DESC(ramp_microsteps,
		 "Micro-steps to accelerate from ramp_start_us to a move's delay");
static int hold_ms = 20;
module_param(hold_ms, int, 0644);
MODULE_PARM_DESC(hold_ms, "How long the coils stay energised after a move, ms");

static const int step_seq[8][4] = {
	{ 1, 0, 0, 0 }, { 1, 1, 0, 0 }, { 0, 1, 0, 0 }, { 0, 1, 1, 0 },
	{ 0, 0, 1, 0 }, { 0, 0, 1, 1 }, { 0, 0, 0, 1 }, { 1, 0, 0, 1 }
};

static const int rev_step_seq[8][4] = {
	{ 1, 0, 0, 1 }, { 0, 0, 0, 1 }, { 0, 0, 1, 1 }, { 0, 0, 1, 0 },
	{ 0, 1, 1, 0 }, { 0, 1, 0, 0 }, { 1, 1, 0, 0 }, { 1, 0, 0, 0 }
};

/* One coil and what it was last doing, under its own lock: a move on one axis
 * must not hold up the other's coil release, so the ioctl takes each axis's
 * lock only for that axis's part of the move. */
struct axis {
	struct mutex lock;
	const int *pins;
	const int *bits;	/* its register outputs, in 74HC595 mode */
	bool energised;		/* field on since the last move */
	int dir;		/* direction of the last move */
	u64 speed2;		/* (micro-steps/s)^2 reached at its end */
	int last_us;		/* its last micro-step delay */
	ktime_t end;		/* when it ended */
	struct delayed_work release;
};

static struct axis pan_axis = {
	.lock = __MUTEX_INITIALIZER(pan_axis.lock), .pins = pan_gpios,
	.bits = pan_bits
};
static struct axis tilt_axis = {
	.lock = __MUTEX_INITIALIZER(tilt_axis.lock), .pins = tilt_gpios,
	.bits = tilt_bits
};

static const int coils_off[4] = { 0, 0, 0, 0 };

/* What the 74HC595 holds. Both axes write it, each under its own lock, so a
 * move on one must not undo the other's coils and two writers must not
 * interleave their bits: the byte and the shifting are under sr_lock. */
static u8 sr_state;
static DEFINE_SPINLOCK(sr_lock);

/* Clock a byte in, Q7 first, and latch it onto the outputs. The 595 wants
 * ~100 ns pulses at 3.3 V; the ndelay()s keep that however fast the GPIO
 * writes are. Called with sr_lock held. */
static void sr_write(u8 v)
{
	int i;

	for (i = 7; i >= 0; i--) {
		gpio_set_value(sr_gpios[1], (v >> i) & 1);
		ndelay(100);
		gpio_set_value(sr_gpios[0], 1);
		ndelay(100);
		gpio_set_value(sr_gpios[0], 0);
	}
	ndelay(100);
	gpio_set_value(sr_gpios[2], 1);
	ndelay(100);
	gpio_set_value(sr_gpios[2], 0);
}

/* 74HC595 mode: this axis's four outputs to coils[], the other axis's kept. */
static void sr_coils(struct axis *ax, const int coils[4])
{
	unsigned long flags;
	u8 mask = 0, val = 0;
	int i;

	for (i = 0; i < 4; i++) {
		mask |= BIT(ax->bits[i]);
		if (coils[i])
			val |= BIT(ax->bits[i]);
	}
	spin_lock_irqsave(&sr_lock, flags);
	sr_state = (sr_state & ~mask) | val;
	sr_write(sr_state);
	spin_unlock_irqrestore(&sr_lock, flags);
}

static void coil_off(struct axis *ax)
{
	int i;

	if (n_sr) {
		sr_coils(ax, coils_off);
	} else {
		for (i = 0; i < 4; i++)
			gpio_set_value(ax->pins[i], 0);
	}
	ax->energised = false;
	ax->dir = 0;
}

static void release_work(struct work_struct *w)
{
	struct axis *ax = container_of(to_delayed_work(w), struct axis, release);
	s64 idle_ms;

	mutex_lock(&ax->lock);
	idle_ms = ktime_ms_delta(ktime_get(), ax->end);
	if (ax->energised && idle_ms < hold_ms)
		/* a move ran while this waited for the lock: hold on for it */
		schedule_delayed_work(&ax->release,
				      msecs_to_jiffies(hold_ms - idle_ms));
	else if (ax->energised)
		coil_off(ax);
	mutex_unlock(&ax->lock);
}

/*
 * usleep_range() runs on hrtimers, but without CONFIG_HIGH_RES_TIMERS those
 * expire with jiffy granularity, so a sub-tick sleep rounds up to the next
 * tick (10ms at HZ=100) exactly like a userspace usleep. On such a kernel,
 * busy-wait instead while the requested delay is under a quarter tick, where
 * that rounding would at least quadruple the step period; from a quarter tick
 * up, sleep and accept the
 * rounding, since the busy-wait cost grows with the delay while its benefit
 * shrinks. The cond_resched() keeps a move from monopolising the core: these
 * kernels are !SMP and !PREEMPT, so without it the encoder would not run at
 * all until the whole move finished. It also means the sub-tick pacing only
 * holds on an idle core - under load the yield can hand the core away for
 * several ticks between two micro-steps.
 *
 * A zero delay keeps its usleep_range(0, 1). That is an already-expired
 * hrtimer and returns at once - measured on a Hi3518EV200, 320 micro-steps at
 * delay 0 finish in under 10ms with either version of this module - so zero
 * has never had a floor; this just leaves that unchanged rather than sending
 * it down the busy-wait path, where the guard would be the only thing between
 * a negative and udelay().
 */
static void step_delay(int delay_us)
{
	if (delay_us > 0 && !IS_ENABLED(CONFIG_HIGH_RES_TIMERS) &&
	    delay_us < (int)(jiffies_to_usecs(1) / 4)) {
		/* udelay() on ARM is bounded at ~2ms per call; chunk it */
		while (delay_us > 1000) {
			udelay(1000);
			delay_us -= 1000;
		}
		udelay(delay_us);
		cond_resched();
		return;
	}

	usleep_range(delay_us, delay_us + (delay_us >> 4) + 1);
}

/* Micro-steps per second at a delay, and back; a zero delay is "as fast as
 * the loop goes", which no ramp can be computed towards. */
static u64 speed_of(int delay_us)
{
	return delay_us > 0 ? 1000000 / delay_us : 0;
}

/* floor(sqrt(x)) over the whole u64 range: int_sqrt() takes an unsigned long,
 * which is 32 bits here, and a fast delay's squared speed does not fit one. */
static u32 isqrt64(u64 x)
{
	u64 r = 0, bit = 1ULL << 62;

	while (bit > x)
		bit >>= 2;
	while (bit) {
		if (x >= r + bit) {
			x -= r + bit;
			r = (r >> 1) + bit;
		} else {
			r >>= 1;
		}
		bit >>= 2;
	}
	return (u32)r;
}

static void axis_run(struct axis *ax, int steps, int delay_us)
{
	const int (*seq)[4] = (steps < 0) ? rev_step_seq : step_seq;
	int remaining = abs(steps);
	int dir = steps < 0 ? -1 : 1;
	u64 target2, start2, accel2, speed2;
	bool ramp;
	int micro, i, us;

	if (remaining == 0)
		return;

	target2 = speed_of(delay_us) * speed_of(delay_us);
	start2 = speed_of(ramp_start_us) * speed_of(ramp_start_us);
	/* No ramp: none configured, a start rate that rounds to nothing (a
	 * ramp_start_us over a second), a delay at or over the start's, or a
	 * zero delay. */
	ramp = ramp_start_us > 0 && ramp_microsteps > 0 && delay_us > 0 &&
	       start2 > 0 && target2 > start2;
	if (!ramp) {
		accel2 = 0;
		speed2 = target2;
	} else {
		/* At least 1, so a very long ramp is long rather than none. */
		accel2 = max_t(u64, div_u64(target2 - start2, ramp_microsteps), 1);
		speed2 = start2;
		/* Still moving the same way: carry on at the speed it had. */
		if (ax->energised && ax->dir == dir &&
		    ktime_us_delta(ktime_get(), ax->end) <= 2 * ax->last_us)
			speed2 = clamp(ax->speed2, start2, target2);
	}

	cancel_delayed_work(&ax->release);
	us = delay_us;
	micro = 0;
	while (remaining > 0) {
		if (n_sr) {
			sr_coils(ax, seq[micro]);
		} else {
			for (i = 0; i < 4; i++)
				gpio_set_value(ax->pins[i], seq[micro][i]);
		}

		if (ramp) {
			us = (int)div_u64(1000000, isqrt64(speed2));
			if (us < delay_us)
				us = delay_us;
			speed2 = min(speed2 + accel2, target2);
		}
		step_delay(us);

		if (++micro >= 8) {
			micro = 0;
			--remaining;
		}
	}

	ax->energised = true;
	ax->dir = dir;
	ax->speed2 = speed2;
	ax->last_us = us;
	ax->end = ktime_get();
	/* de-energise the coil once the axis has been idle for hold_ms */
	schedule_delayed_work(&ax->release, msecs_to_jiffies(max(hold_ms, 0)));
}

static long gpiostep_ioctl(struct file *f, unsigned int cmd, unsigned long arg)
{
	struct gpiostep_move m;

	if (cmd != GPIOSTEP_MOVE)
		return -ENOTTY;

	if (copy_from_user(&m, (void __user *)arg, sizeof(m)))
		return -EFAULT;

	if (m.delay_us < 0)
		return -EINVAL;

	mutex_lock(&pan_axis.lock);
	axis_run(&pan_axis, m.pan, m.delay_us);
	mutex_unlock(&pan_axis.lock);
	mutex_lock(&tilt_axis.lock);
	axis_run(&tilt_axis, m.tilt, m.delay_us);
	mutex_unlock(&tilt_axis.lock);

	return 0;
}

static const struct file_operations gpiostep_fops = {
	.owner = THIS_MODULE,
	.unlocked_ioctl = gpiostep_ioctl,
};

static struct miscdevice gpiostep_misc = {
	.minor = MISC_DYNAMIC_MINOR,
	.name = GPIOSTEP_DEV_NAME,
	.fops = &gpiostep_fops,
};

static int request_coil(const int pins[4], const char *label)
{
	int i, ret;

	for (i = 0; i < 4; i++) {
		ret = gpio_request(pins[i], label);
		if (ret) {
			pr_err("gpiostep: %s gpio %d request failed (%d)\n",
			       label, pins[i], ret);
			while (--i >= 0)
				gpio_free(pins[i]);
			return ret;
		}
		ret = mux_gpio(pins[i]);
		if (ret) {
			while (i >= 0)
				gpio_free(pins[i--]);
			return ret;
		}
		gpio_direction_output(pins[i], 0);
	}
	return 0;
}

static void free_coil(const int pins[4])
{
	int i;

	for (i = 0; i < 4; i++)
		gpio_free(pins[i]);
}

/* Eight different outputs, each 0-7: two coils on one output would have each
 * axis rewrite the other's. */
static bool bits_valid(void)
{
	u8 used = 0;
	int i, b;

	for (i = 0; i < 8; i++) {
		b = i < 4 ? pan_bits[i] : tilt_bits[i - 4];
		if (b < 0 || b > 7 || (used & BIT(b)))
			return false;
		used |= BIT(b);
	}
	return true;
}

/* The register's sck, si and rck, low. Every shift runs under sr_lock with
 * interrupts off, so a pin on a controller whose writes can sleep (an I2C or
 * SPI expander) is refused rather than written from atomic context. */
static int request_sr(void)
{
	int i, ret;

	for (i = 0; i < 3; i++) {
		ret = gpio_request(sr_gpios[i], "gpiostep-74hc595");
		if (ret) {
			pr_err("gpiostep: 74HC595 gpio %d request failed (%d)\n",
			       sr_gpios[i], ret);
			goto fail;
		}
		if (gpio_cansleep(sr_gpios[i])) {
			pr_err("gpiostep: 74HC595 gpio %d is on a controller that can sleep\n",
			       sr_gpios[i]);
			ret = -EINVAL;
			i++;
			goto fail;
		}
		ret = mux_gpio(sr_gpios[i]);
		if (ret) {
			i++;
			goto fail;
		}
		ret = gpio_direction_output(sr_gpios[i], 0);
		if (ret) {
			pr_err("gpiostep: 74HC595 gpio %d cannot drive an output (%d)\n",
			       sr_gpios[i], ret);
			i++;
			goto fail;
		}
	}
	return 0;

fail:
	while (--i >= 0)
		gpio_free(sr_gpios[i]);
	return ret;
}

static void free_sr(void)
{
	int i;

	for (i = 0; i < 3; i++)
		gpio_free(sr_gpios[i]);
}

static int request_outputs(void)
{
	unsigned long flags;
	int ret;

	if (n_sr) {
		if (n_sr != 3 || (n_pan_bits && n_pan_bits != 4) ||
		    (n_tilt_bits && n_tilt_bits != 4) || !bits_valid()) {
			pr_err("gpiostep: need 3 sr_gpios, and 4 pan_bits and 4 tilt_bits naming 8 different outputs 0-7\n");
			return -EINVAL;
		}
		ret = request_sr();
		if (ret)
			return ret;
		/* undefined since power-on: start with every coil off */
		spin_lock_irqsave(&sr_lock, flags);
		sr_state = 0;
		sr_write(sr_state);
		spin_unlock_irqrestore(&sr_lock, flags);
		return 0;
	}

	if (n_pan_bits || n_tilt_bits)
		pr_warn("gpiostep: pan_bits and tilt_bits only apply with sr_gpios; ignored\n");
	if (!n_pan && !n_tilt) {
		pr_err("gpiostep: no pin map: name the board's pan_gpios and tilt_gpios (or sr_gpios)\n");
		return -EINVAL;
	}
	if (n_pan != 4 || n_tilt != 4) {
		pr_err("gpiostep: need exactly 4 pan_gpios and 4 tilt_gpios\n");
		return -EINVAL;
	}
	ret = request_coil(pan_gpios, "gpiostep-pan");
	if (ret)
		return ret;
	ret = request_coil(tilt_gpios, "gpiostep-tilt");
	if (ret)
		free_coil(pan_gpios);
	return ret;
}

static void free_outputs(void)
{
	if (n_sr) {
		free_sr();
		return;
	}
	free_coil(pan_gpios);
	free_coil(tilt_gpios);
}

static int __init gpiostep_init(void)
{
	int ret;

	ret = request_outputs();
	if (ret)
		return ret;

	INIT_DELAYED_WORK(&pan_axis.release, release_work);
	INIT_DELAYED_WORK(&tilt_axis.release, release_work);

	ret = misc_register(&gpiostep_misc);
	if (ret) {
		free_outputs();
		return ret;
	}

	if (n_sr)
		pr_info("gpiostep: ready, 74HC595 sck=%d si=%d rck=%d pan=Q%d,%d,%d,%d tilt=Q%d,%d,%d,%d via /dev/%s\n",
			sr_gpios[0], sr_gpios[1], sr_gpios[2],
			pan_bits[0], pan_bits[1], pan_bits[2], pan_bits[3],
			tilt_bits[0], tilt_bits[1], tilt_bits[2], tilt_bits[3],
			GPIOSTEP_DEV_NAME);
	else
		pr_info("gpiostep: ready, pan=%d,%d,%d,%d tilt=%d,%d,%d,%d via /dev/%s\n",
			pan_gpios[0], pan_gpios[1], pan_gpios[2], pan_gpios[3],
			tilt_gpios[0], tilt_gpios[1], tilt_gpios[2], tilt_gpios[3],
			GPIOSTEP_DEV_NAME);
	return 0;
}

static void __exit gpiostep_exit(void)
{
	misc_deregister(&gpiostep_misc);
	cancel_delayed_work_sync(&pan_axis.release);
	cancel_delayed_work_sync(&tilt_axis.release);
	coil_off(&pan_axis);
	coil_off(&tilt_axis);
	free_outputs();
}

module_init(gpiostep_init);
module_exit(gpiostep_exit);

MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("OpenIPC in-kernel GPIO half-step pan/tilt stepper driver");
MODULE_AUTHOR("OpenIPC");

// SPDX-License-Identifier: MIT
/*
 * mx2208a: pan/tilt steppers and IR-cut behind an MX2208A, the way XM's
 * XmMotor.ko drives them in its MX2208A mode (on the XM G2-WR-V robot,
 * gpio_pin=51,40,15 g_useI2c=2).
 *
 * The chip takes a 10-bit word over three GPIOs, read from XmMotor.ko's
 * MX2208A_control(): latch low, then ten bits LSB first, each set on data
 * and clocked with a high-low pulse, then latch high. The word is three
 * fields: bits 0-3 the pan coils, 4-7 the tilt coils, 8-9 the IR-cut
 * bridge. The coils step through the half-step table 08 0c 04 06 02 03 01
 * 09; the IR-cut is driven 1 or 2 for 150 ms and released to 0, as
 * libXmDvr's MX2208A_setIrcutState() does. Every run ends with the word at
 * 0, so no coil is left energised.
 *
 * Configuration, /etc/mx2208a.conf, one key=value per line:
 *   clk=51 data=40 latch=15   Linux GPIO numbers (required)
 *   pan_max=4100 tilt_max=750 travel in half-steps, 0 for no limit
 *   pan_invert=0 tilt_invert=0
 *   step_us=2000              half-step period when none is given
 *   ircut_day=1               the value (1 or 2) that closes the filter
 *   ircut_ms=150
 *
 *   mx2208a ircut day|night|off
 *   mx2208a move PAN TILT [STEP_US]   relative, in half-steps
 *   mx2208a home                      run into both stops, then centre
 *   mx2208a pos | off
 *   mx2208a follow                    IR-cut follows majestic's
 *                                     night_enabled (localhost /metrics)
 *   gpio-motors PAN TILT DELAY_MS     the WebUI's PTZ interface
 */

#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>

#ifndef CONF
#define CONF "/etc/mx2208a.conf"
#endif
#ifndef POSFILE
#define POSFILE "/tmp/mx2208a.pos"
#endif
#ifndef GPIO_ROOT
#define GPIO_ROOT "/sys/class/gpio"
#endif

static const unsigned char HALFSTEP[8] = {
	0x08, 0x0c, 0x04, 0x06, 0x02, 0x03, 0x01, 0x09
};

static struct {
	int clk, data, latch;
	int pan_max, tilt_max, pan_invert, tilt_invert;
	int step_us, ircut_day, ircut_ms;
} cfg = { -1, -1, -1, 0, 0, 0, 0, 2000, 1, 150 };

/* position in half-steps and the coil phase of each axis */
static struct {
	int x, y, px, py;
} pos;

static int fd_clk = -1, fd_data = -1, fd_latch = -1;
static volatile sig_atomic_t stop;

static void on_stop(int sig)
{
	(void)sig;
	stop = 1;
}

/* ------------------------------------------------------------ config */

static int load_config(void)
{
	char line[128], key[32];
	int v;
	FILE *f = fopen(CONF, "r");

	if (!f) {
		fprintf(stderr, "mx2208a: %s: %s\n", CONF, strerror(errno));
		return -1;
	}
	while (fgets(line, sizeof(line), f)) {
		char *p = line;

		while (*p) {
			if (sscanf(p, " %31[a-z_]=%d", key, &v) == 2) {
				if (!strcmp(key, "clk"))
					cfg.clk = v;
				else if (!strcmp(key, "data"))
					cfg.data = v;
				else if (!strcmp(key, "latch"))
					cfg.latch = v;
				else if (!strcmp(key, "pan_max"))
					cfg.pan_max = v;
				else if (!strcmp(key, "tilt_max"))
					cfg.tilt_max = v;
				else if (!strcmp(key, "pan_invert"))
					cfg.pan_invert = v;
				else if (!strcmp(key, "tilt_invert"))
					cfg.tilt_invert = v;
				else if (!strcmp(key, "step_us"))
					cfg.step_us = v;
				else if (!strcmp(key, "ircut_day"))
					cfg.ircut_day = v;
				else if (!strcmp(key, "ircut_ms"))
					cfg.ircut_ms = v;
			}
			if (*p == '#')
				break;
			p += strcspn(p, " \t\n");
			p += strspn(p, " \t\n");
		}
	}
	fclose(f);
	if (cfg.clk < 0 || cfg.data < 0 || cfg.latch < 0) {
		fprintf(stderr, "mx2208a: %s needs clk, data and latch\n", CONF);
		return -1;
	}
	if (cfg.ircut_day != 1 && cfg.ircut_day != 2)
		cfg.ircut_day = 1;
	return 0;
}

/* -------------------------------------------------------------- gpio */

static int gpio_out(int gpio)
{
	char path[256], num[16];
	int fd;

	snprintf(path, sizeof(path), GPIO_ROOT "/gpio%d", gpio);
	if (access(path, F_OK)) {
		fd = open(GPIO_ROOT "/export", O_WRONLY);
		if (fd >= 0) {
			snprintf(num, sizeof(num), "%d", gpio);
			if (write(fd, num, strlen(num)) < 0)
				perror("mx2208a: export");
			close(fd);
		}
	}
	snprintf(path, sizeof(path), GPIO_ROOT "/gpio%d/direction", gpio);
	fd = open(path, O_WRONLY);
	if (fd < 0 || write(fd, "out", 3) != 3) {
		fprintf(stderr, "mx2208a: gpio%d: %s\n", gpio, strerror(errno));
		if (fd >= 0)
			close(fd);
		return -1;
	}
	close(fd);
	snprintf(path, sizeof(path), GPIO_ROOT "/gpio%d/value", gpio);
	return open(path, O_WRONLY);
}

static void put(int fd, int v)
{
#ifdef MX2208A_TRACE
	fprintf(stderr, "%d=%d\n", fd, !!v);
#endif
	if (pwrite(fd, v ? "1" : "0", 1, 0) != 1)
		perror("mx2208a: gpio");
}

static int gpio_open(void)
{
	fd_clk = gpio_out(cfg.clk);
	fd_data = gpio_out(cfg.data);
	fd_latch = gpio_out(cfg.latch);
	return fd_clk < 0 || fd_data < 0 || fd_latch < 0 ? -1 : 0;
}

/* One 10-bit word into the chip, as MX2208A_control() sends it. */
static void send_word(unsigned w)
{
	int i;

	put(fd_clk, 0);
	put(fd_latch, 0);
	for (i = 0; i < 10; i++) {
		put(fd_data, w & 1);
		w >>= 1;
		put(fd_clk, 1);
		put(fd_clk, 0);
	}
	put(fd_latch, 1);
}

/* ---------------------------------------------------------- position */

static void pos_load(void)
{
	FILE *f = fopen(POSFILE, "r");

	memset(&pos, 0, sizeof(pos));
	if (f) {
		if (fscanf(f, "%d %d %d %d", &pos.x, &pos.y, &pos.px, &pos.py) != 4)
			memset(&pos, 0, sizeof(pos));
		fclose(f);
	}
	pos.px &= 7;
	pos.py &= 7;
}

static void pos_save(void)
{
	FILE *f = fopen(POSFILE, "w");

	if (f) {
		fprintf(f, "%d %d %d %d\n", pos.x, pos.y, pos.px, pos.py);
		fclose(f);
	}
}

static void sleep_us(long us)
{
	struct timespec ts = { us / 1000000, (us % 1000000) * 1000 };

	while (nanosleep(&ts, &ts) && errno == EINTR && !stop)
		;
}

/*
 * Step both axes together, one half-step each per period, clamped to the
 * configured travel unless free is set (homing runs into the stops on
 * purpose).
 */
static void move(int dx, int dy, long step_us, int free)
{
	if (!free) {
		if (cfg.pan_max > 0) {
			if (pos.x + dx > cfg.pan_max)
				dx = cfg.pan_max - pos.x;
			if (pos.x + dx < 0)
				dx = -pos.x;
		}
		if (cfg.tilt_max > 0) {
			if (pos.y + dy > cfg.tilt_max)
				dy = cfg.tilt_max - pos.y;
			if (pos.y + dy < 0)
				dy = -pos.y;
		}
	}
	while ((dx || dy) && !stop) {
		unsigned w = 0;

		/* only an axis that is moving has its coils on, as XmMotor
		 * releases the other (motor_off_x/y write its field 0) */
		if (dx) {
			int s = dx > 0 ? 1 : -1;

			pos.px = (pos.px + (cfg.pan_invert ? -s : s) + 8) & 7;
			pos.x += s;
			dx -= s;
			w |= HALFSTEP[pos.px];
		}
		if (dy) {
			int s = dy > 0 ? 1 : -1;

			pos.py = (pos.py + (cfg.tilt_invert ? -s : s) + 8) & 7;
			pos.y += s;
			dy -= s;
			w |= HALFSTEP[pos.py] << 4;
		}
		send_word(w);
		sleep_us(step_us);
	}
	send_word(0);
	pos_save();
}

static void ircut(int v)
{
	send_word((unsigned)v << 8);
	sleep_us(cfg.ircut_ms * 1000L);
	send_word(0);
}

/* ------------------------------------------------------------ follow */

/* night_enabled from majestic's /metrics on localhost: 1, 0, or -1. */
static int night_enabled(void)
{
	static const char req[] =
		"GET /metrics HTTP/1.0\r\nHost: localhost\r\n\r\n";
	struct sockaddr_in sa = { 0 };
	static char buf[16384];
	size_t n = 0;
	ssize_t r;
	char *p;
	int s;

	sa.sin_family = AF_INET;
	sa.sin_port = htons(80);
	sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	s = socket(AF_INET, SOCK_STREAM, 0);
	if (s < 0)
		return -1;
	if (connect(s, (struct sockaddr *)&sa, sizeof(sa)) ||
	    write(s, req, sizeof(req) - 1) != sizeof(req) - 1) {
		close(s);
		return -1;
	}
	while (n < sizeof(buf) - 1 &&
	       (r = read(s, buf + n, sizeof(buf) - 1 - n)) > 0)
		n += r;
	close(s);
	buf[n] = 0;
	p = strstr(buf, "\nnight_enabled ");
	return p ? atoi(p + 15) != 0 : -1;
}

static int follow(void)
{
	int last = -1, v;

	ircut(cfg.ircut_day);
	last = 0;
	while (!stop) {
		v = night_enabled();
		if (v >= 0 && v != last) {
			ircut(v ? 3 - cfg.ircut_day : cfg.ircut_day);
			last = v;
		}
		sleep_us(2000000);
	}
	return 0;
}

/* -------------------------------------------------------------- main */

static void usage(void)
{
	fprintf(stderr,
		"usage: mx2208a ircut day|night|off\n"
		"       mx2208a move PAN TILT [STEP_US]\n"
		"       mx2208a home | pos | off | follow\n"
		"       gpio-motors PAN TILT DELAY_MS\n"
		"configuration: %s\n", CONF);
}

int main(int argc, char **argv)
{
	const char *self = strrchr(argv[0], '/');
	const char *cmd = argc > 1 ? argv[1] : "";

	self = self ? self + 1 : argv[0];
	signal(SIGINT, on_stop);
	signal(SIGTERM, on_stop);
	signal(SIGHUP, on_stop);

	if (load_config())
		return 1;
	pos_load();

	if (!strcmp(cmd, "pos")) {
		printf("pan %d/%d tilt %d/%d\n", pos.x, cfg.pan_max, pos.y,
		       cfg.tilt_max);
		return 0;
	}
	if (gpio_open())
		return 1;

	/* the WebUI's gpio-motors interface: PAN TILT DELAY_MS */
	if (!strcmp(self, "gpio-motors")) {
		if (argc == 2 && !strcmp(cmd, "status")) {
			printf("pan+  none\npan-  none\ntilt+ none\ntilt- none\n");
			return 0;
		}
		if (argc != 4) {
			fprintf(stderr, "Usage: %s <pan steps> <tilt steps> <delay (ms)>\n", self);
			return 1;
		}
		move(atoi(argv[1]), atoi(argv[2]),
		     atoi(argv[3]) > 0 ? atoi(argv[3]) * 1000L : cfg.step_us, 0);
		return 0;
	}

	if (!strcmp(cmd, "ircut") && argc == 3) {
		if (!strcmp(argv[2], "day"))
			ircut(cfg.ircut_day);
		else if (!strcmp(argv[2], "night"))
			ircut(3 - cfg.ircut_day);
		else
			send_word(0);
		return 0;
	}
	if (!strcmp(cmd, "move") && argc >= 4) {
		move(atoi(argv[2]), atoi(argv[3]),
		     argc > 4 ? atol(argv[4]) : cfg.step_us, 0);
		return 0;
	}
	if (!strcmp(cmd, "home")) {
		/* past both stops from wherever the head is, then the middle */
		move(-(cfg.pan_max ? cfg.pan_max : 4096),
		     -(cfg.tilt_max ? cfg.tilt_max : 1024), cfg.step_us, 1);
		pos.x = pos.y = 0;
		move(cfg.pan_max / 2, cfg.tilt_max / 2, cfg.step_us, 0);
		return 0;
	}
	if (!strcmp(cmd, "off")) {
		send_word(0);
		return 0;
	}
	if (!strcmp(cmd, "follow"))
		return follow();

	usage();
	return 1;
}

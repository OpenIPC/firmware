// SPDX-License-Identifier: MIT
/*
 * spilcd: drive the SPI TFT on XMedia GK7201V300 cameras (the robot
 * IPC_GK7201V300_G2-WR-V) the way the vendor's libXmDvr does.
 *
 * The panel is configured by the vendor's own JSON: the LcdParams object
 * of LIBXMDVR.json, or the per-unit override the factory writes to
 * /mnt/mtd/Log/lcd_cfg.json. Copy that file to /etc/lcd_cfg.json and the
 * unit's own panel comes up, whichever controller it has. The package
 * ships the tables known to work in /usr/share/spilcd/panels/, and links
 * the board's one (BR2_PACKAGE_OPENIPC_SPILCD_PANEL) as /etc/lcd_cfg.json:
 *
 *   "LcdParams": {
 *     "param": { "bPowerUsePwm": 1, "width": 240, "height": 320,
 *                "offsetx": 0, "offsety": 0, "pwmNo": -3, "power": -20,
 *                "cs": 67, "rst": 16, "rs": 65, "te": 14 },
 *     "cmd": [ ["0x11", 0, ["0x00"]], ["0xFFFF", 120, ["0x00"]], ... ] }
 *
 * What the vendor library does with it, read from libXmDvr.so:
 *   - Pins are group*10+bit (65 = GPIO6_5); Linux numbers them group*8+bit.
 *     rs is D/C (low for a command byte), rst is reset, te is the panel's
 *     tearing-effect output, polled before each frame. cs is the SPI0 chip
 *     select pad, driven by the controller.
 *   - SPI: /dev/spidev0.0, mode 3, 25 MHz, 8-bit words for commands and
 *     parameters, 16-bit words for pixels (RGB565).
 *   - Reset: rst 1, 200 ms, 0, 800 ms, 1, 800 ms. Then every cmd entry:
 *     a command byte with D/C low and its parameter bytes with D/C high,
 *     or, for command 0xFFFF, a delay of <count> ms.
 *   - Backlight with bPowerUsePwm: PWM channel |pwmNo| (negative: the
 *     panel lights when the output is low), period 3000, high count
 *     3001 - 30 * level for levels 6..100 and 2821 for 1..5. Without it:
 *     GPIO |power|, active low when power is negative.
 *
 * Pin muxing is the board's business, not this tool's: the device's init
 * script puts SPI0, D/C, reset, TE and the PWM pad on their functions
 * before spilcd runs.
 */

#define _GNU_SOURCE
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <stddef.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>
#include <linux/spi/spidev.h>

#define DEFAULT_CONFIG "/etc/lcd_cfg.json"
#define SPI_DEV "/dev/spidev0.0"
#define SPI_HZ 25000000

/* ------------------------------------------------------------ config */

#define MAX_CMDS 256
#define MAX_PARAMS 64
#define MAX_DELAY_MS 5000	/* the vendor tables wait 120 ms at most */
#define MAX_DIM 2048		/* the panels are 240x320; a 16-bit address */

struct lcd_cmd {
	int cmd;		/* 0xFFFF: delay */
	int count;		/* parameter count, or delay in ms */
	unsigned char p[MAX_PARAMS];
};

struct lcd_cfg {
	int use_pwm, width, height, offx, offy, pwm_no, power;
	int cs, rst, rs, te;
	int ncmds;
	struct lcd_cmd cmds[MAX_CMDS];
};

/* A JSON reader for exactly what this file holds: objects, arrays,
 * strings, integers. Trailing commas are accepted, as the vendor's
 * parser accepts them. */
struct jp {
	const char *s;
	const char *err;
};

static void ws(struct jp *j)
{
	while (*j->s && isspace((unsigned char)*j->s))
		j->s++;
}

static int expect(struct jp *j, char c)
{
	ws(j);
	if (*j->s != c) {
		j->err = j->s;
		return -1;
	}
	j->s++;
	return 0;
}

static int str(struct jp *j, char *out, size_t n)
{
	size_t i = 0;

	if (expect(j, '"'))
		return -1;
	while (*j->s && *j->s != '"') {
		if (*j->s == '\\' && j->s[1])
			j->s++;
		if (i + 1 < n)
			out[i++] = *j->s;
		j->s++;
	}
	out[i] = 0;
	return expect(j, '"');
}

/* An integer, or a string holding one ("0xDF"). */
static int num(struct jp *j, long *v)
{
	char buf[32], *end;

	ws(j);
	if (*j->s == '"') {
		if (str(j, buf, sizeof(buf)))
			return -1;
		*v = strtol(buf, &end, 0);
		return *end ? -1 : 0;
	}
	*v = strtol(j->s, &end, 0);
	if (end == j->s) {
		j->err = j->s;
		return -1;
	}
	j->s = end;
	return 0;
}

static int skip(struct jp *j);

static int skip_seq(struct jp *j, char close, int keys)
{
	char key[64];

	j->s++;
	for (;;) {
		ws(j);
		if (*j->s == close) {
			j->s++;
			return 0;
		}
		if (keys && (str(j, key, sizeof(key)) || expect(j, ':')))
			return -1;
		if (skip(j))
			return -1;
		ws(j);
		if (*j->s == ',')
			j->s++;
	}
}

static int skip(struct jp *j)
{
	char tmp[256];
	long v;

	ws(j);
	switch (*j->s) {
	case '{':
		return skip_seq(j, '}', 1);
	case '[':
		return skip_seq(j, ']', 0);
	case '"':
		return str(j, tmp, sizeof(tmp));
	case 't':
	case 'f':
	case 'n':
		while (isalpha((unsigned char)*j->s))
			j->s++;
		return 0;
	default:
		return num(j, &v);
	}
}

/* Walk an object; for each key call fn, which consumes the value. */
static int object(struct jp *j, int (*fn)(struct jp *, const char *, void *),
		  void *ctx)
{
	char key[64];

	if (expect(j, '{'))
		return -1;
	for (;;) {
		ws(j);
		if (*j->s == '}') {
			j->s++;
			return 0;
		}
		if (str(j, key, sizeof(key)) || expect(j, ':'))
			return -1;
		if (fn(j, key, ctx))
			return -1;
		ws(j);
		if (*j->s == ',')
			j->s++;
	}
}

static int param_key(struct jp *j, const char *key, void *ctx)
{
	struct lcd_cfg *c = ctx;
	static const struct {
		const char *name;
		size_t off;
	} keys[] = {
		{ "bPowerUsePwm", offsetof(struct lcd_cfg, use_pwm) },
		{ "width", offsetof(struct lcd_cfg, width) },
		{ "height", offsetof(struct lcd_cfg, height) },
		{ "offsetx", offsetof(struct lcd_cfg, offx) },
		{ "offsety", offsetof(struct lcd_cfg, offy) },
		{ "pwmNo", offsetof(struct lcd_cfg, pwm_no) },
		{ "power", offsetof(struct lcd_cfg, power) },
		{ "cs", offsetof(struct lcd_cfg, cs) },
		{ "rst", offsetof(struct lcd_cfg, rst) },
		{ "rs", offsetof(struct lcd_cfg, rs) },
		{ "te", offsetof(struct lcd_cfg, te) },
	};
	size_t i;
	long v;

	for (i = 0; i < sizeof(keys) / sizeof(keys[0]); i++) {
		if (strcmp(key, keys[i].name) == 0) {
			if (num(j, &v))
				return -1;
			if (v < INT_MIN || v > INT_MAX) {
				j->err = j->s;
				return -1;
			}
			*(int *)((char *)c + keys[i].off) = (int)v;
			return 0;
		}
	}
	return skip(j);
}

/* "cmd": [ ["0xDF", 2, ["0x98", "0x53"]], ... ] */
static int cmd_list(struct jp *j, struct lcd_cfg *c)
{
	long v;

	if (expect(j, '['))
		return -1;
	for (;;) {
		struct lcd_cmd *k;
		int n = 0;

		ws(j);
		if (*j->s == ']') {
			j->s++;
			return 0;
		}
		if (c->ncmds == MAX_CMDS) {
			j->err = j->s;
			return -1;
		}
		k = &c->cmds[c->ncmds++];
		memset(k, 0, sizeof(*k));
		if (expect(j, '[') || num(j, &v))
			return -1;
		/* a command byte, or 0xFFFF for a delay */
		if ((v < 0 || v > 0xFF) && v != 0xFFFF) {
			j->err = j->s;
			return -1;
		}
		k->cmd = (int)v;
		if (expect(j, ',') || num(j, &v))
			return -1;
		/* parameter bytes, or the delay in ms */
		if (v < 0 || v > (k->cmd == 0xFFFF ? MAX_DELAY_MS : MAX_PARAMS)) {
			j->err = j->s;
			return -1;
		}
		k->count = (int)v;
		if (expect(j, ',') || expect(j, '['))
			return -1;
		for (;;) {
			ws(j);
			if (*j->s == ']') {
				j->s++;
				break;
			}
			if (num(j, &v))
				return -1;
			if (v < 0 || v > 0xFF) {
				j->err = j->s;
				return -1;
			}
			if (n < MAX_PARAMS)
				k->p[n++] = (unsigned char)v;
			ws(j);
			if (*j->s == ',')
				j->s++;
		}
		if (k->cmd != 0xFFFF && k->count > n) {
			j->err = j->s;
			return -1;
		}
		ws(j);
		if (*j->s == ',')
			j->s++;
		if (expect(j, ']'))
			return -1;
		ws(j);
		if (*j->s == ',')
			j->s++;
	}
}

static int lcd_key(struct jp *j, const char *key, void *ctx)
{
	if (strcmp(key, "param") == 0)
		return object(j, param_key, ctx);
	if (strcmp(key, "cmd") == 0)
		return cmd_list(j, ctx);
	return skip(j);
}

/* Find "LcdParams" at any depth (lcd_cfg.json has it at the top,
 * LIBXMDVR.json under FrontBoard). */
static int find_lcd(struct jp *j, const char *key, void *ctx)
{
	if (strcmp(key, "LcdParams") == 0)
		return object(j, lcd_key, ctx);
	ws(j);
	if (*j->s == '{')
		return object(j, find_lcd, ctx);
	return skip(j);
}

/*
 * The vendor stores its /usr/jsons files in an "XMFV" wrapper; undo it the
 * way LibXmComm_Json_parseBuffer (libXmComm.so) does. XMFV1001: byte i of
 * the payload, counting from 1, rotated left by i mod 8. XMFV1002: every
 * byte above space other than '"' and '\\' shifted by the running count of
 * such bytes mod 4, up below 0x5D and down above it.
 */
static char *xmfv_decode(char *buf, size_t len)
{
	unsigned char *p = (unsigned char *)buf + 8;
	size_t i, n = len - 8;
	unsigned k = 0;

	if (len < 8 || memcmp(buf, "XMFV100", 7))
		return buf;
	for (i = 0; i < n; i++) {
		unsigned b = p[i];

		if (buf[7] == '1') {
			unsigned s = (i + 1) & 7;

			p[i] = (unsigned char)((b << s) | (b >> ((8 - s) & 7)));
		} else if (buf[7] == '2' && b > 0x20 && b != '"' && b != '\\') {
			k = (k + 1) & 3;
			p[i] = (unsigned char)(b <= 0x5c ? b + k : b - k);
		}
	}
	return buf + 8;
}

static int load_config(const char *path, struct lcd_cfg *c)
{
	struct jp j = { 0 };
	struct stat st;
	char *buf;
	int fd, r;

	fd = open(path, O_RDONLY);
	if (fd < 0 || fstat(fd, &st)) {
		fprintf(stderr, "spilcd: %s: %s\n", path, strerror(errno));
		if (fd >= 0)
			close(fd);
		return -1;
	}
	buf = calloc(1, st.st_size + 1);
	if (!buf || read(fd, buf, st.st_size) != st.st_size) {
		fprintf(stderr, "spilcd: cannot read %s\n", path);
		close(fd);
		free(buf);
		return -1;
	}
	close(fd);

	memset(c, 0, sizeof(*c));
	c->cs = c->rst = c->rs = c->te = -1;
	j.s = xmfv_decode(buf, st.st_size);
	r = object(&j, find_lcd, c);
	/* the window is addressed with 16-bit start and end columns/rows */
	if (r || c->width < 1 || c->width > MAX_DIM || c->height < 1 ||
	    c->height > MAX_DIM || c->offx < 0 || c->offx > MAX_DIM ||
	    c->offy < 0 || c->offy > MAX_DIM || c->rs < 0 || c->rst < 0) {
		fprintf(stderr, "spilcd: %s: no usable LcdParams%s%.20s\n", path,
			j.err ? " near: " : "", j.err ? j.err : "");
		free(buf);
		return -1;
	}
	free(buf);
	return 0;
}

/* -------------------------------------------------------------- devmem */

static int reg_rmw(unsigned long addr, uint32_t mask, uint32_t val)
{
	long pg = sysconf(_SC_PAGESIZE);
	unsigned long base = addr & ~(pg - 1);
	volatile uint32_t *r;
	void *m;
	int fd;

	fd = open("/dev/mem", O_RDWR | O_SYNC);
	if (fd < 0) {
		perror("spilcd: /dev/mem");
		return -1;
	}
	m = mmap(NULL, pg, PROT_READ | PROT_WRITE, MAP_SHARED, fd, base);
	close(fd);
	if (m == MAP_FAILED) {
		perror("spilcd: mmap");
		return -1;
	}
	r = (volatile uint32_t *)((char *)m + (addr - base));
	*r = (*r & ~mask) | (val & mask);
	munmap(m, pg);
	return 0;
}

#define CRG_PWM		0x120100bcUL
#define PWM_BASE(n)	(0x12080000UL + 0x20 * (n))
#define PWM_PERIOD	3000

static int pwm_set(int ch, int high)
{
	unsigned long b = PWM_BASE(ch);

	/* PWM clock on, as LibXmDvr_PWM_init does; then stop, period, high
	 * count, pulse count, keep running not inverted, start. The first
	 * failed access ends it. */
	if (reg_rmw(CRG_PWM, 0x3c0, 0x80) ||
	    reg_rmw(b + 0xc, 0x1, 0) ||
	    reg_rmw(b + 0x0, ~0U, PWM_PERIOD) ||
	    reg_rmw(b + 0x4, ~0U, high) ||
	    reg_rmw(b + 0x8, ~0U, 10) ||
	    reg_rmw(b + 0xc, 0x7, 0x4) ||
	    reg_rmw(b + 0xc, 0x1, 0x1))
		return -1;
	return 0;
}

/* --------------------------------------------------------------- gpio */

static int xm_gpio(int pin)
{
	if (pin < 0)
		pin = -pin;
	return (pin / 10) * 8 + pin % 10;
}

static int sysfs_write(const char *path, const char *val)
{
	int fd = open(path, O_WRONLY);
	ssize_t n;

	if (fd < 0)
		return -1;
	n = write(fd, val, strlen(val));
	close(fd);
	return n < 0 ? -1 : 0;
}

static int gpio_setup(int gpio, const char *dir)
{
	char path[64], num[16];

	snprintf(path, sizeof(path), "/sys/class/gpio/gpio%d", gpio);
	if (access(path, F_OK)) {
		snprintf(num, sizeof(num), "%d", gpio);
		sysfs_write("/sys/class/gpio/export", num);
	}
	snprintf(path, sizeof(path), "/sys/class/gpio/gpio%d/direction", gpio);
	if (sysfs_write(path, dir)) {
		fprintf(stderr, "spilcd: gpio%d: %s\n", gpio, strerror(errno));
		return -1;
	}
	return 0;
}

static int gpio_fd(int gpio, int flags)
{
	char path[64];

	snprintf(path, sizeof(path), "/sys/class/gpio/gpio%d/value", gpio);
	return open(path, flags);
}

static int gpio_put(int fd, int v)
{
	if (pwrite(fd, v ? "1" : "0", 1, 0) != 1) {
		perror("spilcd: gpio");
		return -1;
	}
	return 0;
}

/* ---------------------------------------------------------------- lcd */

struct lcd {
	struct lcd_cfg cfg;
	int spi, dc, te;
	size_t chunk;
};

static void msleep(int ms)
{
	struct timespec ts = { ms / 1000, (ms % 1000) * 1000000L };

	while (nanosleep(&ts, &ts) && errno == EINTR)
		;
}

static int spi_bits(struct lcd *l, uint8_t bits)
{
	return ioctl(l->spi, SPI_IOC_WR_BITS_PER_WORD, &bits);
}

static int spi_write(struct lcd *l, const void *buf, size_t len)
{
	const char *p = buf;

	while (len) {
		size_t n = len < l->chunk ? len : l->chunk;
		ssize_t w = write(l->spi, p, n);

		if (w < 0) {
			perror("spilcd: spi");
			return -1;
		}
		p += w;
		len -= w;
	}
	return 0;
}

static int lcd_cmd(struct lcd *l, uint8_t cmd, const uint8_t *p, int n)
{
	if (gpio_put(l->dc, 0) || spi_write(l, &cmd, 1) || gpio_put(l->dc, 1))
		return -1;
	return n > 0 ? spi_write(l, p, n) : 0;
}

static int lcd_open(struct lcd *l, const char *cfg_path)
{
	uint8_t mode = SPI_MODE_3;
	uint32_t hz = SPI_HZ;
	char buf[32];
	int fd;

	memset(l, 0, sizeof(*l));
	l->dc = l->te = -1;
	if (load_config(cfg_path, &l->cfg))
		return -1;

	l->chunk = 4096;
	fd = open("/sys/module/spidev/parameters/bufsiz", O_RDONLY);
	if (fd >= 0) {
		ssize_t n = read(fd, buf, sizeof(buf) - 1);

		if (n > 0) {
			buf[n] = 0;
			if (atoi(buf) > 0)
				l->chunk = atoi(buf);
		}
		close(fd);
	}

	l->spi = open(SPI_DEV, O_RDWR);
	if (l->spi < 0) {
		fprintf(stderr, "spilcd: %s: %s\n", SPI_DEV, strerror(errno));
		return -1;
	}
	if (ioctl(l->spi, SPI_IOC_WR_MODE, &mode) ||
	    ioctl(l->spi, SPI_IOC_WR_MAX_SPEED_HZ, &hz) || spi_bits(l, 8)) {
		perror("spilcd: spi setup");
		return -1;
	}

	if (gpio_setup(xm_gpio(l->cfg.rs), "out"))
		return -1;
	l->dc = gpio_fd(xm_gpio(l->cfg.rs), O_WRONLY);
	if (l->cfg.te >= 0 && !gpio_setup(xm_gpio(l->cfg.te), "in"))
		l->te = gpio_fd(xm_gpio(l->cfg.te), O_RDONLY);
	return l->dc < 0 ? -1 : 0;
}

static int backlight(struct lcd_cfg *c, int level)
{
	if (level < 0)
		level = 0;
	if (level > 100)
		level = 100;

	if (c->use_pwm) {
		int ch = c->pwm_no < 0 ? -c->pwm_no : c->pwm_no;
		int high;

		if (c->pwm_no < 0)
			high = level == 0 ? PWM_PERIOD + 1 :
			       level <= 5 ? 2821 : 3001 - 30 * level;
		else
			high = level == 0 ? 0 : 30 * level;
		return pwm_set(ch, high);
	} else {
		int g = xm_gpio(c->power), fd, r;

		if (gpio_setup(g, "out"))
			return -1;
		fd = gpio_fd(g, O_WRONLY);
		if (fd < 0)
			return -1;
		/* negative: the light is on when the pin is low */
		r = gpio_put(fd, (level > 0) ^ (c->power < 0));
		close(fd);
		return r;
	}
}

static int lcd_init(struct lcd *l)
{
	int i, rst, fd, r;

	rst = xm_gpio(l->cfg.rst);
	if (gpio_setup(rst, "out"))
		return -1;
	fd = gpio_fd(rst, O_WRONLY);
	if (fd < 0)
		return -1;
	r = gpio_put(fd, 1);
	msleep(200);
	if (!r)
		r = gpio_put(fd, 0);
	msleep(800);
	if (!r)
		r = gpio_put(fd, 1);
	msleep(800);
	close(fd);
	if (r)
		return -1;

	for (i = 0; i < l->cfg.ncmds; i++) {
		struct lcd_cmd *k = &l->cfg.cmds[i];

		if (k->cmd == 0xFFFF)
			msleep(k->count);
		else if (lcd_cmd(l, (uint8_t)k->cmd, k->p, k->count))
			return -1;
	}
	return 0;
}

/* Wait for TE high, so a frame starts behind the panel's refresh. */
static void wait_te(struct lcd *l)
{
	struct timespec t0, t;
	char v;

	if (l->te < 0)
		return;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	do {
		if (pread(l->te, &v, 1, 0) != 1 || v == '1')
			return;
		usleep(100);
		clock_gettime(CLOCK_MONOTONIC, &t);
	} while ((t.tv_sec - t0.tv_sec) * 1000 +
		 (t.tv_nsec - t0.tv_nsec) / 1000000 < 50);
}

static int lcd_frame(struct lcd *l, const uint16_t *px)
{
	int x0 = l->cfg.offx, y0 = l->cfg.offy;
	int x1 = x0 + l->cfg.width - 1, y1 = y0 + l->cfg.height - 1;
	uint8_t ca[4] = { x0 >> 8, x0, x1 >> 8, x1 };
	uint8_t ra[4] = { y0 >> 8, y0, y1 >> 8, y1 };
	int r;

	wait_te(l);
	if (lcd_cmd(l, 0x2a, ca, 4) || lcd_cmd(l, 0x2b, ra, 4) ||
	    lcd_cmd(l, 0x2c, NULL, 0))
		return -1;
	/* 16-bit words go out MSB first: RGB565 in host order is right */
	if (spi_bits(l, 16))
		return -1;
	r = spi_write(l, px, (size_t)l->cfg.width * l->cfg.height * 2);
	spi_bits(l, 8);
	return r;
}

/* --------------------------------------------------------------- main */

static uint16_t rgb565(unsigned long rgb)
{
	return ((rgb >> 8) & 0xf800) | ((rgb >> 5) & 0x07e0) |
	       ((rgb >> 3) & 0x001f);
}

static int read_all(int fd, void *buf, size_t len)
{
	char *p = buf;

	while (len) {
		ssize_t n = read(fd, p, len);

		if (n <= 0)
			return -1;
		p += n;
		len -= n;
	}
	return 0;
}

static void usage(void)
{
	fprintf(stderr,
		"usage: spilcd [-c config.json] command\n"
		"  init             reset the panel and run its init sequence\n"
		"  fill RRGGBB      paint the whole screen one colour\n"
		"  show FILE|-      draw one raw RGB565 frame (width*height*2 bytes,\n"
		"                   host byte order); with -, frames from stdin\n"
		"                   until it ends\n"
		"  backlight 0-100  set the backlight\n"
		"  off              backlight off, panel to sleep\n"
		"  info             print the panel configuration\n"
		"config: %s, the LcdParams of the vendor's LIBXMDVR.json or of\n"
		"its per-unit override /mnt/mtd/Log/lcd_cfg.json; known panels\n"
		"are in /usr/share/spilcd/panels/\n",
		DEFAULT_CONFIG);
}

int main(int argc, char **argv)
{
	const char *cfg = DEFAULT_CONFIG, *cmd;
	struct lcd l;
	size_t npx;
	uint16_t *fb;
	int opt;

	while ((opt = getopt(argc, argv, "c:h")) != -1) {
		if (opt == 'c') {
			cfg = optarg;
		} else {
			usage();
			return opt == 'h' ? 0 : 1;
		}
	}
	if (optind >= argc) {
		usage();
		return 1;
	}
	cmd = argv[optind];

	if (strcmp(cmd, "info") == 0) {
		struct lcd_cfg c;

		if (load_config(cfg, &c))
			return 1;
		printf("%dx%d at %d,%d, %d init commands\n"
		       "rs/dc gpio%d, rst gpio%d, te gpio%d, cs pad GPIO%d_%d\n",
		       c.width, c.height, c.offx, c.offy, c.ncmds,
		       xm_gpio(c.rs), xm_gpio(c.rst),
		       c.te < 0 ? -1 : xm_gpio(c.te), c.cs / 10, c.cs % 10);
		if (c.use_pwm)
			printf("backlight: PWM%d%s\n", abs(c.pwm_no),
			       c.pwm_no < 0 ? ", lit when low" : "");
		else
			printf("backlight: gpio%d%s\n", xm_gpio(c.power),
			       c.power < 0 ? ", active low" : "");
		return 0;
	}

	if (strcmp(cmd, "backlight") == 0) {
		struct lcd_cfg c;

		if (optind + 1 >= argc || load_config(cfg, &c))
			return 1;
		return backlight(&c, atoi(argv[optind + 1])) ? 1 : 0;
	}

	if (lcd_open(&l, cfg))
		return 1;

	if (strcmp(cmd, "init") == 0)
		return lcd_init(&l) ? 1 : 0;

	if (strcmp(cmd, "off") == 0) {
		/* all three are tried; any failure fails the command */
		int r = 0;

		if (backlight(&l.cfg, 0)) {
			fprintf(stderr, "spilcd: backlight off failed\n");
			r = 1;
		}
		if (lcd_cmd(&l, 0x28, NULL, 0)) {	/* display off */
			fprintf(stderr, "spilcd: display off failed\n");
			r = 1;
		}
		if (lcd_cmd(&l, 0x10, NULL, 0)) {	/* sleep in */
			fprintf(stderr, "spilcd: sleep in failed\n");
			r = 1;
		}
		return r;
	}

	npx = (size_t)l.cfg.width * l.cfg.height;
	fb = malloc(npx * 2);
	if (!fb)
		return 1;

	if (strcmp(cmd, "fill") == 0 && optind + 1 < argc) {
		uint16_t c = rgb565(strtoul(argv[optind + 1], NULL, 16));
		size_t i;

		for (i = 0; i < npx; i++)
			fb[i] = c;
		return lcd_frame(&l, fb) ? 1 : 0;
	}

	if (strcmp(cmd, "show") == 0 && optind + 1 < argc) {
		const char *f = argv[optind + 1];
		int fd = strcmp(f, "-") ? open(f, O_RDONLY) : 0;
		int frames = 0;

		if (fd < 0) {
			fprintf(stderr, "spilcd: %s: %s\n", f, strerror(errno));
			return 1;
		}
		while (read_all(fd, fb, npx * 2) == 0) {
			if (lcd_frame(&l, fb))
				return 1;
			frames++;
			if (fd != 0)
				break;
		}
		if (!frames) {
			fprintf(stderr, "spilcd: %s: short frame, need %zu bytes\n",
				f, npx * 2);
			return 1;
		}
		return 0;
	}

	usage();
	return 1;
}

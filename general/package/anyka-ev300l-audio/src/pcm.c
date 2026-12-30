/*
 * The libplat_ai / libplat_ao calls used by majestic, backed by the
 * AK3918EV300L 4.4.282 ak_pcm driver. The onboard ADC and DAC are mono.
 */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>

struct audio_params {
	int rate, bits, channels, device;
};

struct frame {
	unsigned char *data;
	unsigned int len;
	uint64_t ts;
	unsigned long seq_no;
};

struct pcm_params {
	unsigned int id, rate, channels, bits, period_bytes, periods, reserved;
};

#define PCM_SOURCE  _IOW('P', 0x10, int)
#define PCM_GAIN    _IOW('P', 0x30, int)
#define PCM_PREPARE _IOW('P', 0xe0, struct pcm_params)
#define PCM_RESUME  _IO('P', 0xe1)
#define PCM_RESET   _IO('P', 0xe3)
#define SOURCE_MIC  2
#define SOURCE_DAC  4

static unsigned int frame_bytes;
static unsigned long sequence;

const char *ak_ai_get_version(void)
{
	return "EV300L PCM";
}

const char *ak_ao_get_version(void)
{
	return "EV300L PCM";
}

static int pcm_open(const struct audio_params *p, int *handle, int output)
{
	if (!p || !handle || p->device || p->channels != 1 || p->bits != 16 ||
	    p->rate < 8000 || p->rate > 48000)
		return -1;

	unsigned int period = p->rate < 16000 ? 512 : p->rate < 32000 ? 1024 : 2048;
	struct pcm_params cfg = {
		.rate = p->rate, .channels = 1, .bits = 16,
		.period_bytes = output ? 2 * period : period, .periods = 8,
	};
	int fd = open(output ? "/dev/pcmC0D0p" : "/dev/pcmC0D0c",
		      O_CLOEXEC | (output ? O_WRONLY : O_RDONLY));
	if (fd < 0)
		return -1;
	if (ioctl(fd, PCM_PREPARE, &cfg) < 0 ||
	    (output && ioctl(fd, PCM_RESUME, 0) < 0)) {
		close(fd);
		return -1;
	}
	*handle = fd;
	if (!output) {
		frame_bytes = period;
		sequence = 0;
	}
	return 0;
}

int ak_ai_open(const struct audio_params *p, int *handle)
{
	return pcm_open(p, handle, 0);
}

int ak_ao_open(const struct audio_params *p, int *handle)
{
	return pcm_open(p, handle, 1);
}

int ak_ai_set_source(int fd, int source)
{
	int mic = SOURCE_MIC;
	return source == 0 ? ioctl(fd, PCM_SOURCE, &mic) : -1;
}

/* SDK gain zero mutes the source; hardware gain zero is the first step. */
static int set_gain(int fd, int gain, int source)
{
	if (gain < 0 || gain > (source == SOURCE_MIC ? 8 : 6))
		return -1;
	if (!gain)
		return ioctl(fd, PCM_SOURCE, &gain);
	gain--;
	if (ioctl(fd, PCM_GAIN, &gain) < 0)
		return -1;
	return ioctl(fd, PCM_SOURCE, &source);
}

int ak_ai_set_gain(int fd, int gain)
{
	return set_gain(fd, gain, SOURCE_MIC);
}

int ak_ao_set_gain(int fd, int gain)
{
	return set_gain(fd, gain, SOURCE_DAC);
}

int ak_ai_set_frame_length(int fd, int bytes)
{
	if (fd < 0 || bytes <= 0 || bytes > 4096 || bytes % 2)
		return -1;
	frame_bytes = bytes;
	return 0;
}

int ak_ai_start_capture(int fd)
{
	return ioctl(fd, PCM_RESUME, 0);
}

int ak_ai_stop_capture(int fd)
{
	return ioctl(fd, PCM_RESET, 0);
}

int ak_ai_get_frame(int fd, struct frame *frame, unsigned char block)
{
	int flags = fcntl(fd, F_GETFL);
	if (!frame || flags < 0)
		return -1;
	int mode = block ? flags & ~O_NONBLOCK : flags | O_NONBLOCK;
	if (mode != flags && fcntl(fd, F_SETFL, mode) < 0)
		return -1;

	unsigned char *data = malloc(frame_bytes);
	if (!data)
		return -1;
	ssize_t len;
	do {
		len = read(fd, data, frame_bytes);
	} while (len < 0 && errno == EINTR);
	struct timespec now;
	if (len <= 0 || clock_gettime(CLOCK_MONOTONIC, &now) < 0) {
		free(data);
		return -1;
	}
	frame->data = data;
	frame->len = len;
	frame->ts = (uint64_t)now.tv_sec * 1000 + now.tv_nsec / 1000000;
	frame->seq_no = sequence++;
	return 0;
}

int ak_ai_release_frame(int fd, struct frame *frame)
{
	if (fd < 0 || !frame)
		return -1;
	free(frame->data);
	frame->data = NULL;
	return 0;
}

int ak_ao_send_frame(int fd, unsigned char *data, int len, int *played)
{
	if (!data || !played || len <= 0 || len % 2)
		return -1;
	*played = 0;
	while (*played < len) {
		ssize_t n = write(fd, data + *played, len - *played);
		if (n < 0 && errno == EINTR)
			continue;
		if (n <= 0)
			return -1;
		*played += n;
	}
	return 0;
}

int ak_ai_close(int fd)
{
	return close(fd);
}

int ak_ao_close(int fd)
{
	return close(fd);
}

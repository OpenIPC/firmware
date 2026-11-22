/*
 * reset-button press logic, without I/O, so it can be tested on a host.
 *
 * Feed it one sample per POLL_MS. A level change counts after two equal
 * samples in a row (100-200 ms debounce). The action is chosen when the
 * button is let go: under REBOOT_MS nothing, then reboot, from RESET_MS a
 * factory reset, from STUCK_MS nothing (a button stuck down).
 *
 * Release tolerance: a long hold on a worn contact drops out for a moment,
 * and taking that for the release ran the shorter action. Once a press has
 * passed REBOOT_MS, a release is final only after it has lasted RELEASE_MS;
 * pressed again inside that window, the press goes on as if never let go
 * (its start time and cues kept). Short presses are unchanged. The cost is
 * RELEASE_MS more before an intended reboot or reset starts.
 */
#ifndef RESET_BUTTON_H
#define RESET_BUTTON_H

#define POLL_MS 100
#define REBOOT_MS 5000
#define RESET_MS 15000
#define STUCK_MS 30000
#define RELEASE_MS 500

enum button_event {
	BUTTON_NONE = 0,
	BUTTON_DOWN_AT_START,	/* first settled state is "down": ignored */
	BUTTON_CUE_REBOOT,	/* held past REBOOT_MS: one beep */
	BUTTON_CUE_RESET,	/* held past RESET_MS: two beeps */
	BUTTON_CUE_STUCK,	/* held past STUCK_MS */
	BUTTON_SHORT,		/* let go under REBOOT_MS: no action */
	BUTTON_REBOOT,
	BUTTON_RESET,
	BUTTON_STUCK,		/* let go after STUCK_MS: no action */
};

struct button {
	int stable;		/* -1 unknown, 0 up, 1 down (debounced) */
	int last;		/* previous raw sample */
	long down_at;		/* start of the current press, 0 none */
	long up_at;		/* start of a tentative release, 0 none */
	int cued;		/* thresholds announced: 0..3 */
	long held;		/* length of the last finished press, ms */
};

static inline void button_init(struct button *b)
{
	b->stable = -1;
	b->last = -1;
	b->down_at = 0;
	b->up_at = 0;
	b->cued = 0;
	b->held = 0;
}

static inline enum button_event button_final(struct button *b, long held)
{
	b->down_at = 0;
	b->up_at = 0;
	b->held = held;
	if (held >= STUCK_MS)
		return BUTTON_STUCK;
	if (held >= RESET_MS)
		return BUTTON_RESET;
	if (held >= REBOOT_MS)
		return BUTTON_REBOOT;
	return BUTTON_SHORT;
}

/* One sample (1 pressed, 0 released) at time now (ms, monotonic, > 0) */
static inline enum button_event button_step(struct button *b, int pressed, long now)
{
	if (pressed != b->last) {
		b->last = pressed;
		return BUTTON_NONE;
	}
	if (b->stable < 0) {
		/* The first settled state. Down already means it went down
		 * before the watch began, at an unknown time: it starts
		 * nothing, and down_at stays 0 until a press of its own. */
		b->stable = pressed;
		return pressed ? BUTTON_DOWN_AT_START : BUTTON_NONE;
	}
	if (pressed != b->stable) {
		b->stable = pressed;
		if (pressed) {
			if (b->up_at) {
				/* back down inside the release window: the
				 * same press goes on */
				b->up_at = 0;
				return BUTTON_NONE;
			}
			b->down_at = now;
			b->cued = 0;
			return BUTTON_NONE;
		}
		if (!b->down_at)	/* let go after being down at start */
			return BUTTON_NONE;
		if (now - b->down_at < REBOOT_MS)
			return button_final(b, now - b->down_at);
		b->up_at = now;		/* tentative: wait for RELEASE_MS */
		return BUTTON_NONE;
	}
	if (!pressed) {
		if (b->up_at && now - b->up_at >= RELEASE_MS)
			/* the hold ended when it was first let go */
			return button_final(b, b->up_at - b->down_at);
		return BUTTON_NONE;
	}
	if (!b->down_at)
		return BUTTON_NONE;
	{
		long held = now - b->down_at;

		if (b->cued == 0 && held >= REBOOT_MS) {
			b->cued = 1;
			return BUTTON_CUE_REBOOT;
		}
		if (b->cued == 1 && held >= RESET_MS) {
			b->cued = 2;
			return BUTTON_CUE_RESET;
		}
		if (b->cued == 2 && held >= STUCK_MS) {
			b->cued = 3;
			return BUTTON_CUE_STUCK;
		}
	}
	return BUTTON_NONE;
}

#endif /* RESET_BUTTON_H */

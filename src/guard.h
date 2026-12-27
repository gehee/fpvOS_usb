/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Bridge mode's heat guard, and the temperature the host can read.
 *
 * In bridge mode whatever watches the unit's temperature in normal mode has
 * stopped, and the host sets the radio's power. A board whose radio can
 * overheat the unit has a `temperature` hook (it prints degrees C, of the
 * sensor the unit's own heat protection reads) and HEAT_LIMIT_C in its
 * settings: at that temperature, or when the sensor cannot be read for
 * GUARD_BLIND_READS readings in a row, the unit leaves bridge mode by itself,
 * as `mode normal` does, and its own protection is back. A board with the
 * hook and no limit only gives the host the reading. */
#ifndef FPVOS_USB_GUARD_H
#define FPVOS_USB_GUARD_H
#include <stddef.h>
#include <stdint.h>

#include "conf.h"

#define GUARD_PERIOD_S       2      /* between readings */
#define GUARD_BLIND_READS    15     /* 30 s without one */
#define GUARD_ENTER_MARGIN_C 10     /* bridge mode starts only this far under the limit */
#define TEMPERATURE_HOOK_MS  3000   /* a hook that takes longer gave no reading */

/* The vendor control request the bridge answers with the reading
 * (docs/protocol.md, "Temperature"). */
#define TEMP_REQ       0x54
#define TEMP_REPLY_MAX 8

enum guard_verdict { GUARD_OK, GUARD_HOT, GUARD_BLIND };
struct guard {
	int limit_mc;           /* 0: no limit, never HOT or BLIND */
	int misses;             /* readings missed in a row */
};
/* One more reading (have 0: there was none), in millidegrees C. */
enum guard_verdict guard_step(struct guard *g, int have, int mc);

/* What the hook printed, as millidegrees C: a decimal number of degrees, from
 * -50 to 200. 0, or -1 when it is not one. */
int temperature_parse(const char *text, int *mc);
/* Runs the board's temperature hook. 0 and the reading, or -1: no hook, or no
 * reading from it. */
int temperature_read(int *mc);
/* The reply to TEMP_REQ in out: the reading and the limit (0: none), both s32
 * little-endian millidegrees C. Returns its length. */
size_t temperature_reply(uint8_t out[TEMP_REPLY_MAX], int32_t mc, int32_t limit_mc);

/* Before bridge mode starts. 0: it may; -1 and the reason in why: a board
 * with a limit that has no reading, or is within the margin of it. */
int guard_may_enter(const struct conf *c, char *why, size_t size);
/* The bridge's own watch, from here until it ends: a thread that reads the
 * temperature every GUARD_PERIOD_S and calls leave (once) on HOT or BLIND.
 * Nothing on a board without the hook. */
void guard_start(const struct conf *c, int (*leave)(const struct conf *c));
/* The latest reading, for the host. 1, or 0 when there is none. */
int guard_reading(int32_t *mc, int32_t *limit_mc);
/* 1 once the watch has called leave. */
int guard_left(void);
/* For a bridge that failed and would end: with a heat limit it stays instead,
 * for the watch alone, until the mode changes (unbridge ends it) or the watch
 * leaves. The chip may be running the host's firmware all the same. Returns
 * at once on a board without a limit. */
void guard_hold(void);

#endif

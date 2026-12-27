// SPDX-License-Identifier: GPL-2.0-or-later
#define _GNU_SOURCE             /* pipe2 */
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#include "guard.h"
#include "log.h"

enum guard_verdict guard_step(struct guard *g, int have, int mc)
{
	if (g->limit_mc <= 0)
		return GUARD_OK;
	if (!have)
		return ++g->misses >= GUARD_BLIND_READS ? GUARD_BLIND : GUARD_OK;
	g->misses = 0;
	return mc >= g->limit_mc ? GUARD_HOT : GUARD_OK;
}

int temperature_parse(const char *text, int *mc)
{
	char *end;
	errno = 0;
	double c = strtod(text, &end);
	if (end == text || errno)
		return -1;
	while (*end == ' ' || *end == '\t' || *end == '\r' || *end == '\n')
		end++;
	if (*end || !(c >= -50 && c <= 200))    /* also refuses a NaN */
		return -1;
	*mc = (int)(c * 1000 + (c < 0 ? -0.5 : 0.5));
	return 0;
}

int temperature_read(int *mc)
{
	char path[256], text[64];
	int fd[2];
	hook_path(path, sizeof(path), "temperature");
	/* Not inherited by a hook the bridge starts meanwhile: the read below
	 * would wait for that one to end too. */
	if (access(path, X_OK) || pipe2(fd, O_CLOEXEC))
		return -1;
	pid_t p = fork();
	if (p < 0) {
		close(fd[0]);
		close(fd[1]);
		return -1;
	}
	if (!p) {
		dup2(fd[1], STDOUT_FILENO);
		close(fd[0]);
		close(fd[1]);
		execl(path, path, (char *)NULL);
		_exit(127);
	}
	close(fd[1]);
	/* A hook that hangs is no reading, never a guard that waits for it. */
	struct timespec t0, t;
	clock_gettime(CLOCK_MONOTONIC, &t0);
	size_t have = 0;
	int late = 0;
	while (have < sizeof(text) - 1) {
		clock_gettime(CLOCK_MONOTONIC, &t);
		long left = TEMPERATURE_HOOK_MS - ((t.tv_sec - t0.tv_sec) * 1000 + (t.tv_nsec - t0.tv_nsec) / 1000000);
		struct pollfd pfd = { .fd = fd[0], .events = POLLIN };
		int r = left > 0 ? poll(&pfd, 1, (int)left) : 0;
		if (r < 0 && errno == EINTR)
			continue;
		if (r <= 0) {
			late = 1;
			kill(p, SIGKILL);
			break;
		}
		ssize_t n = read(fd[0], text + have, sizeof(text) - 1 - have);
		if (n < 0 && errno == EINTR)
			continue;
		if (n <= 0)
			break;
		have += (size_t)n;
	}
	close(fd[0]);
	text[have] = 0;
	int st;
	while (waitpid(p, &st, 0) < 0)
		if (errno != EINTR)
			return -1;
	if (late || !WIFEXITED(st) || WEXITSTATUS(st))
		return -1;
	return temperature_parse(text, mc);
}

static void le32(uint8_t *out, int32_t v)
{
	uint32_t u = (uint32_t)v;
	out[0] = (uint8_t)u;
	out[1] = (uint8_t)(u >> 8);
	out[2] = (uint8_t)(u >> 16);
	out[3] = (uint8_t)(u >> 24);
}

size_t temperature_reply(uint8_t out[TEMP_REPLY_MAX], int32_t mc, int32_t limit_mc)
{
	le32(out, mc);
	le32(out + 4, limit_mc);
	return TEMP_REPLY_MAX;
}

int guard_may_enter(const struct conf *c, char *why, size_t size)
{
	int mc;
	if (c->heat_limit_c <= 0)
		return 0;
	if (temperature_read(&mc)) {
		snprintf(why, size, "no temperature reading: bridge mode needs one");
		return -1;
	}
	int top = (c->heat_limit_c - GUARD_ENTER_MARGIN_C) * 1000;
	if (mc >= top) {
		snprintf(why, size, "too hot for bridge mode: %d C, it starts under %d C",
			 mc / 1000, top / 1000);
		return -1;
	}
	return 0;
}

static atomic_int last_mc, last_have, limit_now, left;
static const struct conf *watched;
static int (*leave_bridge)(const struct conf *c);

int guard_reading(int32_t *mc, int32_t *limit_mc)
{
	if (!atomic_load(&last_have))
		return 0;
	*mc = atomic_load(&last_mc);
	*limit_mc = atomic_load(&limit_now);
	return 1;
}

int guard_left(void)
{
	return atomic_load(&left);
}

/* Why the unit left bridge mode by itself, for whoever looks afterwards. */
static void note(const char *text)
{
	char path[300];
	snprintf(path, sizeof(path), "%s/guard", run_dir());
	FILE *f = fopen(path, "w");
	if (!f)
		return;
	fprintf(f, "%s\n", text);
	fclose(f);
}

static void *watch(void *arg)
{
	(void)arg;
	struct guard g = { .limit_mc = watched->heat_limit_c * 1000 };
	atomic_store(&limit_now, g.limit_mc);
	for (;;) {
		int mc = 0, have = !temperature_read(&mc);
		if (have)
			atomic_store(&last_mc, mc);
		atomic_store(&last_have, have);
		enum guard_verdict v = guard_step(&g, have, mc);
		if (v != GUARD_OK) {
			char why[96];
			if (v == GUARD_HOT)
				snprintf(why, sizeof(why), "%d C, the limit is %d C", mc / 1000, g.limit_mc / 1000);
			else
				snprintf(why, sizeof(why), "no temperature reading for %d s",
					 GUARD_BLIND_READS * GUARD_PERIOD_S);
			say("guard: %s: leaving bridge mode\n", why);
			note(why);
			if (!leave_bridge(watched)) {
				atomic_store(&left, 1);
				return NULL;
			}
			/* tried again at the next reading: never left hot for good */
			say("guard: the way back did not start\n");
		}
		sleep(GUARD_PERIOD_S);
	}
}

void guard_hold(void)
{
	if (!watched || watched->heat_limit_c <= 0)
		return;
	say("guard: still watching the temperature, until the mode changes\n");
	for (;;)
		pause();
}

void guard_start(const struct conf *c, int (*leave)(const struct conf *c))
{
	char path[256];
	hook_path(path, sizeof(path), "temperature");
	if (access(path, X_OK)) {
		if (c->heat_limit_c > 0)
			say("guard: HEAT_LIMIT_C without a temperature hook: nothing is watched\n");
		return;
	}
	watched = c;
	leave_bridge = leave;
	pthread_t t;
	if (pthread_create(&t, NULL, watch, NULL)) {
		say("guard: no thread\n");
		return;
	}
	pthread_detach(t);
	if (c->heat_limit_c > 0)
		say("guard: bridge mode ends at %d C\n", c->heat_limit_c);
}

// SPDX-License-Identifier: GPL-2.0-or-later
// The heat guard's decisions, the temperature hook's output, and the reply
// the host reads.
#include <string.h>

#include "check.h"
#include "guard.h"

int main(void)
{
	int mc = 0;
	CHECK(temperature_parse("61\n", &mc) == 0 && mc == 61000);
	CHECK(temperature_parse("61.5\n", &mc) == 0 && mc == 61500);
	CHECK(temperature_parse("  -12.25 \n", &mc) == 0 && mc == -12250);
	CHECK(temperature_parse("0", &mc) == 0 && mc == 0);
	CHECK(temperature_parse("200", &mc) == 0 && mc == 200000);
	CHECK(temperature_parse("", &mc) == -1);
	CHECK(temperature_parse("\n", &mc) == -1);
	CHECK(temperature_parse("hot", &mc) == -1);
	CHECK(temperature_parse("61 C", &mc) == -1);
	CHECK(temperature_parse("nan", &mc) == -1);
	CHECK(temperature_parse("inf", &mc) == -1);
	CHECK(temperature_parse("201", &mc) == -1);         /* a register read as all ones, say */
	CHECK(temperature_parse("-61", &mc) == -1);         /* and one read as zero: no sensor */
	CHECK(temperature_parse("1e9", &mc) == -1);

	/* Under the limit for ever; at it, at once. */
	struct guard g = { .limit_mc = 100000 };
	for (int i = 0; i < 1000; i++)
		CHECK(guard_step(&g, 1, 99999) == GUARD_OK);
	CHECK(guard_step(&g, 1, 100000) == GUARD_HOT);
	CHECK(guard_step(&g, 1, 140000) == GUARD_HOT);
	CHECK(guard_step(&g, 1, 20000) == GUARD_OK);

	/* A sensor that stops answering: tolerated for a while, never for good. A
	 * reading in between starts the count again. */
	for (int i = 0; i < GUARD_BLIND_READS - 1; i++)
		CHECK(guard_step(&g, 0, 0) == GUARD_OK);
	CHECK(guard_step(&g, 1, 50000) == GUARD_OK);
	for (int i = 0; i < GUARD_BLIND_READS - 1; i++)
		CHECK(guard_step(&g, 0, 0) == GUARD_OK);
	CHECK(guard_step(&g, 0, 0) == GUARD_BLIND);
	CHECK(guard_step(&g, 0, 0) == GUARD_BLIND);
	/* What comes with a missing reading is not a temperature. */
	g.misses = 0;
	CHECK(guard_step(&g, 0, 999000) == GUARD_OK);

	/* No limit: the reading alone, whatever it is. */
	struct guard none = { 0 };
	CHECK(guard_step(&none, 1, 150000) == GUARD_OK);
	for (int i = 0; i < 100; i++)
		CHECK(guard_step(&none, 0, 0) == GUARD_OK);

	uint8_t r[TEMP_REPLY_MAX];
	CHECK(temperature_reply(r, 61500, 100000) == 8);
	CHECK(!memcmp(r, "\x3c\xf0\x00\x00\xa0\x86\x01\x00", 8));
	CHECK(temperature_reply(r, -12250, 0) == 8);
	CHECK(!memcmp(r, "\x26\xd0\xff\xff\x00\x00\x00\x00", 8));

	int32_t a, b;
	CHECK(!guard_reading(&a, &b));          /* nothing read yet */
	CHECK(!guard_left());
	DONE();
}

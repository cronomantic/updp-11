/* pilot.c - Stardrift: the autopilot of the demonstration.
 *
 * It looks at the cave a little ahead of the ship and keeps inside the
 * corridor there, weaving slowly up and down its middle; it drifts back and
 * forth along the screen and fires in bursts.
 */
#include "game.h"

#define AHEAD  48               /* how far past the ship's nose it looks */
#define MARGIN 6                /* the room it keeps from the rock */

/* A slow triangle wave, -amp..amp, a period of 4 x amp x step frames */
static int wave(unsigned t, int amp, int step)
{
    int p = (int)(t / step % (unsigned)(4 * amp));
    if (p < 2 * amp)
        return p - amp;
    return 3 * amp - p;
}

void pilot(input_t *in)
{
    int lo = 0, hi = SCR_H;
    int end = player.x + SPR_SHIP_W + AHEAD;
    for (int x = player.x; x <= end; x += 8) {
        int c = terrain_ceil(x), f = terrain_floor(x);
        if (c > lo)
            lo = c;
        if (f < hi)
            hi = f;
    }
    lo += MARGIN;
    hi -= MARGIN + SPR_SHIP_H;

    int ty = (lo + hi) / 2 + wave(frame, 24, 2);
    if (ty < lo)
        ty = lo;
    if (ty > hi)
        ty = hi;
    in->dy = ty > player.y + 1 ? 1 : ty < player.y - 1 ? -1 : 0;

    int tx = 64 + wave(frame, 40, 3);
    in->dx = tx > player.x + 1 ? 1 : tx < player.x - 1 ? -1 : 0;

    in->fire = (frame & 63) < 24;
}

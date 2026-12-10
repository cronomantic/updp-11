/* pilot.c - Orewander's autopilot: the rover drives itself.
 *
 * On each tile it looks at the world around it, 40 x 40 tiles read from the
 * extra memory a row at a time, and searches them breadth first from where
 * it is: the nearest ore and the nearest can of fuel, and their distances.
 * It goes for the fuel when the fuel left is not much more than the way to
 * the can; else for the nearest ore; with neither in sight, on the way it
 * goes, turning where a rock stops it.
 *
 * Now and then it lapses: for 4 to 11 tiles it keeps going (or turns at a
 * rock) without looking, (cans + 2) times in LAPSE tiles: the further the
 * game goes, the more it strays.
 */
#include "game.h"

#ifndef LAPSE
#define LAPSE 600
#endif
#define SEE 40                  /* the tiles around it it looks at */
#define MARGIN 14               /* fuel to spare on the way to a can */

static uint16_t area[SEE * SEE];
static unsigned short dist[SEE * SEE];
static short queue[SEE * SEE];
static unsigned char first[SEE * SEE];
static int lapse;

void pilot_reset(void)
{
    lapse = 0;
}

static int wander(void)
{
    if (passable(map_get(rover.x + dir_x[rover.dir], rover.y + dir_y[rover.dir])) &&
        tg_rnd() % 16)
        return rover.dir;
    int d0 = (int)(tg_rnd() & 3);
    for (int k = 0; k < 4; k++) {
        int d = (d0 + k) & 3;
        if (d != ((rover.dir + 2) & 3) &&
            passable(map_get(rover.x + dir_x[d], rover.y + dir_y[d])))
            return d;
    }
    return (rover.dir + 2) & 3;
}

int pilot(void)
{
    if (lapse > 0) {
        lapse--;
        return wander();
    }
    if ((int)(tg_rnd() % LAPSE) < cans + 2) {
        lapse = 4 + (int)(tg_rnd() % 8);
        return wander();
    }
    /* the area: its corner at x0, y0 (inside the world) */
    int x0 = rover.x - SEE / 2, y0 = rover.y - SEE / 2;
    if (x0 < 0)
        x0 = 0;
    if (y0 < 0)
        y0 = 0;
    if (x0 > WORLD - SEE)
        x0 = WORLD - SEE;
    if (y0 > WORLD - SEE)
        y0 = WORLD - SEE;
    for (int r = 0; r < SEE; r++)
        map_row(x0, y0 + r, SEE, area + r * SEE);
    for (int i = 0; i < SEE * SEE; i++)
        dist[i] = 0xFFFF;

    static const short step[4] = { -SEE, 1, SEE, -1 };
    int at = (rover.y - y0) * SEE + (rover.x - x0), n = 0, i = 0;
    int ore_at = -1, fuel_at = -1;
    dist[at] = 0;
    queue[n++] = (short)at;
    while (i < n && (ore_at < 0 || fuel_at < 0)) {
        int c = queue[i++], cx = c % SEE;
        for (int w = 0; w < 4; w++) {
            if ((w == RIGHT && cx == SEE - 1) || (w == LEFT && cx == 0))
                continue;
            int t = c + step[w];
            if (t < 0 || t >= SEE * SEE || dist[t] != 0xFFFF || !passable(area[t]))
                continue;
            dist[t] = (unsigned short)(dist[c] + 1);
            first[t] = (unsigned char)(c == at ? w : first[c]);
            if (area[t] == TILE_ORE && ore_at < 0)
                ore_at = t;
            if (area[t] == TILE_FUEL && fuel_at < 0)
                fuel_at = t;
            queue[n++] = (short)t;
        }
    }
    if (fuel_at >= 0 && (rover.fuel <= dist[fuel_at] + MARGIN || ore_at < 0))
        return first[fuel_at];
    if (ore_at >= 0)
        return first[ore_at];
    return wander();
}

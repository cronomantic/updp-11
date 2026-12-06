/* gunner.c - Salvo: the gunners, aiming as a person at the screen would.
 *
 * The first shot of a round: a lob angle, and a power worked out in the head:
 * the flight with the wind as the gunner judges it, to the enemy's height,
 * not the hills between; then an error of the gunner's skill. After each
 * shot the aim point moves by where it fell against the enemy (all of it for
 * the careful gunner, half for the hasty one), and a shot stopped by a hill
 * on the way raises the angle.
 */
#include "game.h"

struct skill {
    int correct;                /* how much of the miss is corrected, in 1/8 */
    int wind;                   /* how much of the wind is seen, in 1/8 */
    int error;                  /* the power's error, +- in 1/100 of it */
};
static const struct skill skills[2] = {
    { 7, 7, 10 },               /* red: careful */
    { 4, 4, 18 },               /* cyan: hasty */
};

static int aim_off[2];          /* dots added to the enemy's x */
static int lob[2];              /* the angle, as 0-90 towards the enemy */

void gunner_round(void)
{
    for (int k = 0; k < 2; k++) {
        aim_off[k] = 0;
        lob[k] = 45 + (int)(tg_rnd() % 16u);
    }
}

/* Where a shell from t at angle and power comes down to height y (dots),
   with that wind, and no ground in the way: its x, or -1 off the sides */
static int flight(const struct tank *t, int angle, int power, int w, int y)
{
    long x = (long)(t->x + 3) * 256 + 5 * cos256(angle);     /* (as barrel_end) */
    long h = (long)t->y * 256 - 5 * sin256(angle);
    int v = (int)((long)power * 768 / 100);    /* (16-bit int: in long) */
    int vx = (int)((long)v * cos256(angle) / 256);
    int vy = -(int)((long)v * sin256(angle) / 256);
    for (int n = 0; n < 600; n++) {
        vx += w;
        vy += GRAVITY;
        x += vx;
        h += vy;
        if (x < 0 || x >= (long)W * 256)
            return -1;
        if (vy > 0 && h >= (long)y * 256)
            return (int)(x >> 8);
    }
    return -1;
}

/* The power (10-100) to bring it down at tx, by halving (the further, the
   stronger: towards the enemy, at a lob angle) */
static int solve(const struct tank *t, int angle, int tx, int y, int w, int dir)
{
    int lo = 10, hi = 100;
    while (lo < hi) {
        int mid = (lo + hi) / 2;
        int x = flight(t, angle, mid, w, y);
        int far = x < 0 ? 1 : (x - tx) * dir >= 0;     /* (off the side: too far) */
        if (far)
            hi = mid;
        else
            lo = mid + 1;
    }
    return lo;
}

/* The angle and power of tank k's next shot */
void gunner_aim(int k, int *angle, int *power)
{
    const struct tank *t = &tanks[k], *e = &tanks[k ^ 1];
    const struct skill *s = &skills[k];
    int dir = e->x > t->x ? 1 : -1;
    int a = dir > 0 ? lob[k] : 180 - lob[k];
    int tx = e->x + TANK_W / 2 + aim_off[k];
    int seen = wind * s->wind / 8;
    int p = solve(t, a, tx, e->y + 1, seen, dir);
    int err = (int)(tg_rnd() % (unsigned)(2 * s->error + 1)) - s->error;
    p += p * err / 100;
    *angle = a;
    *power = p < 10 ? 10 : p > 100 ? 100 : p;
}

/* Where tank k's shot came down (lost: off the side, beyond or short) */
void gunner_saw(int k, int x, int y, int lost)
{
    const struct tank *t = &tanks[k], *e = &tanks[k ^ 1];
    const struct skill *s = &skills[k];
    int dir = e->x > t->x ? 1 : -1;
    int tx = e->x + TANK_W / 2;
    int miss = lost ? (x < 0 ? -1 : 1) * W / 2 : x - tx;     /* (off a side: far that way) */
    int along = miss * dir;                     /* >0 long, <0 short */
    int blocked = !lost && along < -8 && y < e->y && (x - t->x) * dir > 0;
    if (blocked && lob[k] < 75) {               /* a hill in the way: higher */
        lob[k] += 10;
        aim_off[k] = 0;
        return;
    }
    aim_off[k] -= miss * s->correct / 8;
    if (aim_off[k] > W / 2)
        aim_off[k] = W / 2;
    if (aim_off[k] < -W / 2)
        aim_off[k] = -W / 2;
}

/* pilot.c - Stardrift: the autopilot of the demonstration.
 *
 * Each frame it tries the nine moves (each way, or still) and follows the
 * ship and what is near it for the next LOOK frames: the bullets and the
 * enemies as they move, and the corridor of the cave ahead. It takes the
 * move that keeps the ship whole the longest; among those, the one that
 * brings it nearest to where it wants to be: in line with the nearest enemy
 * ahead (not too near the rock), or else weaving along the corridor. It
 * fires when an enemy is in line.
 *
 * Now and then it lapses: for a moment it keeps its last move without
 * looking, more often as the levels go up, so that a game comes to an end.
 */
#include "game.h"

#define AHEAD   48              /* how far past the ship's nose it looks at the rock */
#define MARGIN  4               /* the room it keeps from the rock */
#define ROOM    12              /* the room it keeps from the rock when it aims */
#define LOOK    24              /* frames it looks ahead */
#define STEP    2               /* ... in steps of */
#define THREATS 16
#define X_MIN   32              /* not into the left edge: no room there */
#define X_MAX   (SCR_W / 2)

/* Something that can hit the ship: in sixteenths of a pixel; a waver goes
 * along its sine, a swooper towards the ship */
typedef struct {
    int x, y, vx, vy, w, h;
    int type;
    int base;                   /* a waver's middle (pixels) */
    unsigned t;                 /* a waver's frames */
} threat_t;

static threat_t threats[THREATS];
static int n_threats;

/* A slow triangle wave, -amp..amp, a period of 4 x amp x step frames */
static int wave(unsigned t, int amp, int step)
{
    int p = (int)(t / step % (unsigned)(4 * amp));
    if (p < 2 * amp)
        return p - amp;
    return 3 * amp - p;
}

/* How an enemy moves, in sixteenths of a pixel a frame (as enemy.c) */
static void velocity(const enemy_t *e, int *vx, int *vy)
{
    int speed = level < 6 ? level / 2 : 3;
    *vy = 0;
    switch (e->type) {
    case E_DART:
        *vx = -(3 + speed) * 16;
        break;
    case E_SWOOP: {
        int ty = player.y + SPR_SHIP_H / 2 - e->h / 2;
        *vx = -(2 + (speed > 1)) * 16;
        *vy = ty > e->y ? 16 : ty < e->y ? -16 : 0;
        break;
    }
    case E_TURRET:
        *vx = -16;
        break;
    default:
        *vx = -32;
    }
}

static threat_t *add(int x, int y, int vx, int vy, int w, int h)
{
    if (n_threats == THREATS)
        return 0;
    int px = x >> 4;                /* only what is near enough to matter */
    if (px + w < player.x - 32 || px > player.x + SPR_SHIP_W + 120)
        return 0;
    threat_t *t = &threats[n_threats++];
    t->type = -1;
    t->x = x;
    t->y = y;
    t->vx = vx;
    t->vy = vy;
    t->w = w;
    t->h = h;
    return t;
}

/* Where each threat will be (its top left corner, pixels) at each step
 * ahead: worked out once a frame, so that trying the moves only compares;
 * a swooper heads for where the ship is now */
#define NK (LOOK / STEP)
static int at_x[THREATS][NK], at_y[THREATS][NK];

static void follow(void)
{
    int sc = player.y + SPR_SHIP_H / 2;
    for (int i = 0; i < n_threats; i++) {
        const threat_t *t = &threats[i];
        int x = t->x, y = t->y, dvx = t->vx * STEP, dvy = t->vy * STEP;
        int py = t->y >> 4, d = sc - (py + t->h / 2);
        unsigned s = (t->t + STEP) * 2;
        for (int j = 0, k = STEP; j < NK; j++, k += STEP) {
            x += dvx;
            y += dvy;
            at_x[i][j] = x >> 4;
            if (t->type == E_WAVER) {
                at_y[i][j] = t->base + 2 + sine[s & 63];
                s += 2 * STEP;
            } else if (t->type == E_SWOOP)  /* a pixel a frame towards the ship */
                at_y[i][j] = py + (d > k ? k : d < -k ? -k : d);
            else
                at_y[i][j] = y >> 4;
        }
    }
}

/* The steps the ship lasts moving (dx, dy) all along, within the corridor
 * lo..hi (its top); NK + 1 if it lasts them all */
static int lasts(int dx, int dy, int lo, int hi)
{
    int sx = player.x, sy = player.y;
    int ddx = dx * SHIP_SPEED * STEP, ddy = dy * SHIP_SPEED * STEP;
    for (int j = 0; j < NK; j++) {
        sx += ddx;
        sy += ddy;
        if (sx < 8)
            sx = 8;
        if (sx > X_MAX)
            sx = X_MAX;
        if (sy < lo || sy > hi)
            return j;
        int x0 = sx + HIT_X0 - 2, y0 = sy + HIT_Y0 - 2;
        int x1 = sx + HIT_X1 + 2, y1 = sy + HIT_Y1 + 2;
        for (int i = 0; i < n_threats; i++) {
            int tx = at_x[i][j], ty = at_y[i][j];
            const threat_t *t = &threats[i];
            if (tx <= x1 && x0 <= tx + t->w - 1 && ty <= y1 && y0 <= ty + t->h - 1)
                return j;
        }
    }
    return NK + 1;
}

#ifndef LAPSE
#define LAPSE 2048              /* a lapse: (level + 2) in LAPSE each frame */
#endif

static input_t last;
static int lapse;

void pilot(input_t *in)
{
    if (lapse) {
        lapse--;
        *in = last;
        return;
    }
    if (rnd() % LAPSE < (unsigned)level + 2)
        lapse = 16 + rnd() % 24;
    int lo = 0, hi = SCR_H;
    int end = player.x + SPR_SHIP_W + AHEAD;
    for (int x = player.x - 8; x <= end; x += 8) {
        int c = terrain_ceil(x), f = terrain_floor(x);
        if (c > lo)
            lo = c;
        if (f < hi)
            hi = f;
    }
    lo += MARGIN - HIT_Y0;          /* (the ship's top rows do not count) */
    hi -= MARGIN + HIT_Y1 + 1;

    n_threats = 0;
    for (int i = 0; i < BULLETS; i++) {
        bullet_t *b = &bullets[i];
        if (b->on)
            add(b->x + 16, b->y + 16, b->vx, b->vy, SPR_BULLET1_W - 2, SPR_BULLET1_H - 2);
    }
    int cy = player.y + SPR_SHIP_H / 2;
    enemy_t *target = 0;
    for (int i = 0; i < ENEMIES; i++) {
        enemy_t *e = &enemies[i];
        if (!e->on)
            continue;
        int vx, vy;
        velocity(e, &vx, &vy);
        threat_t *t = add(e->x * 16 + 32, e->y * 16 + 32, vx, vy, e->w - 4, e->h - 4);
        if (t && (e->type == E_WAVER || e->type == E_SWOOP)) {
            t->type = e->type;
            t->base = e->base;
            t->t = e->t;
        }
        if (e->type != E_TURRET && e->x > player.x + SPR_SHIP_W && e->x < SCR_W - 8 &&
            (!target || e->x < target->x))
            target = e;
    }

    /* where it wants to be */
    int ty = (lo + hi) / 2 + wave(frame, 24, 2);
    int tx = 56 + wave(frame, 24, 3);
    in->fire = 0;
    if (target) {
        int ey = target->y + target->h / 2;
        ty = ey - SPR_SHIP_H / 2;
        if (ty < lo + ROOM)
            ty = lo + ROOM;
        if (ty > hi - ROOM)
            ty = hi - ROOM;
        if (ey > cy - 9 && ey < cy + 9)
            in->fire = 1;
    }
    if (tx < X_MIN)
        tx = X_MIN;

    /* the move that lasts longest, then the one nearest to (tx, ty) */
    follow();
    int best = -1, best_dx = 0, best_dy = 0;
    for (int dy = -1; dy <= 1; dy++)
        for (int dx = -1; dx <= 1; dx++) {
            int nx = player.x + dx * SHIP_SPEED, ny = player.y + dy * SHIP_SPEED;
            int ex = nx - tx, ey = ny - ty;
            int miss = (ex < 0 ? -ex : ex) / 2 + (ey < 0 ? -ey : ey);
            if (miss > 255)
                miss = 255;
            int score = lasts(dx, dy, lo, hi) * 256 + 255 - miss;
            if (score > best) {
                best = score;
                best_dx = dx;
                best_dy = dy;
            }
        }
    in->dx = best_dx;
    in->dy = best_dy;
    last = *in;
}

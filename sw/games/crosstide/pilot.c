/* pilot.c - Crosstide: the autopilot.
 *
 * Where everything will be is known: a lane is a sum of the frame. Each
 * decision lays out the lanes' dots for the next frames (sums, not the
 * products of lane_x), then tries the moves in the order it likes best: a
 * move is safe if, after its hop (nine frames: the hop and the wait), some
 * two more hops keep the hiker whole, frame by frame: not under a car, on
 * something on the river, not off the edge; a hop into an empty bay ends it
 * well; on the river the last hop must leave it MARGIN dots from the edges
 * (else the current, faster than its hops sideways, carries it off before
 * it sees it), or, if no move does, any. The order: in the river's top lane,
 * sideways to the nearest empty
 * bay, and up once in line with it; elsewhere up, staying, towards that
 * bay's column, away from it, down.
 *
 * Now and then it lapses: it hops up without looking; each second, (level
 * + 2) chances in LAPSE.
 */
#include "game.h"

#ifndef LAPSE
#define LAPSE 128
#endif

#define STEP (HOP_FRAMES + 1)   /* a hop and its wait */
#define MARGIN 24              /* (the outer bays want the hiker at 28 and 284) */
static int margin;
#define DEPTH 3                 /* hops looked at */
#define K (STEP * DEPTH + 2)    /* the frames laid out: t - 1 .. t + K - 2 */

static short pos[LANES][K];     /* the lanes' dots */
static unsigned t0;             /* (pos[l][1] is at frame t0) */

static void lay_out(unsigned t)
{
    t0 = t;
    for (int k = 0; k < LANES; k++) {
        const struct lane *l = &lanes[k];
        long p = (l->start + l->speed * (long)(t - 1)) % (RING * 256L);
        if (p < 0)
            p += RING * 256L;
        for (int j = 0; j < K; j++) {
            pos[k][j] = (short)(p >> 8);
            p += l->speed;
            if (p < 0)
                p += RING * 256L;
            else if (p >= RING * 256L)
                p -= RING * 256L;
        }
    }
}

static int meet(int a, int n, int b, int m)
{
    int d = (a - b) % RING;
    if (d < 0)
        d += RING;
    return d < m || RING - d < n;
}

/* As lane_hits and lane_carries, at frame t0 + k, from the laid-out dots */
static int hits(const struct lane *l, int k, int x0, int x1)
{
    int lx = pos[l - lanes][k + 1], w = 8 * (l->length ? l->length : l->w);
    for (int i = 0; i < l->n; i++)
        if (meet(x0, x1 - x0, 8 * l->at[i] + lx + 1, w - 2))
            return 1;
    return 0;
}

static int carries(const struct lane *l, int k, int x)
{
    return lane_frame(l, t0 + (unsigned)k) != 2 && hits(l, k, x, x + 1);
}

static int drift(const struct lane *l, int k)
{
    int d = pos[l - lanes][k + 1] - pos[l - lanes][k];
    return d > RING / 2 ? d - RING : d < -RING / 2 ? d + RING : d;
}

static int bay_at(int x)                /* an empty bay under the hiker's middle? */
{
    int mid = x + 4;
    for (int i = 0; i < BAYS; i++)
        if (!bay_full[i] && mid >= 8 * bay_x[i] && mid < 8 * bay_x[i] + 16)
            return 1;
    return 0;
}

static int bay_near(int x)              /* the middle of the nearest empty bay */
{
    int best = TG_COLS * 4, far = 1000;
    for (int i = 0; i < BAYS; i++) {
        int c = 8 * bay_x[i] + 8, d = c - (x + 4);
        if (d < 0)
            d = -d;
        if (!bay_full[i] && d < far) {
            far = d;
            best = c;
        }
    }
    return best;
}

/* The hiker at slot, x, hopping m at frame k (as hiker_frame does it), then
   the wait: 0 it dies, 1 whole (at *ns, *nx), 2 home */
static int step(int slot, int x, int k, int m, int *ns, int *nx)
{
    for (int j = 0; j < STEP; j++, k++) {
        const struct lane *l = slot_lane(slot);
        if (l && slot > SLOT_BANK) {
            x += drift(l, k);
            if (x < 0 || x > 312)
                return 0;
        }
        if (j == 0 && m != STILL) {
            int s = slot + (m == UP) - (m == DOWN);
            int nxx = x + (m == RIGHT ? 8 : m == LEFT ? -8 : 0);
            if (s >= 0 && s <= SLOT_DOCKS && nxx >= 0 && nxx <= 312) {
                slot = s;
                x = nxx;
                if (slot == SLOT_DOCKS)
                    return bay_at(x) ? 2 : 0;
            }
        }
        l = slot_lane(slot);
        if (l && (slot < SLOT_BANK ? hits(l, k, x + 2, x + 6) : !carries(l, k, x + 4)))
            return 0;
    }
    *ns = slot;
    *nx = x;
    return 1;
}

static int lasts(int slot, int x, int k, int depth)
{
    if (depth == 0)
        return slot <= SLOT_BANK || (x >= margin && x <= 312 - margin);
    for (int m = 0; m <= STILL; m++) {
        int ns, nx, r = step(slot, x, k, m, &ns, &nx);
        if (r == 2 || (r == 1 && lasts(ns, nx, k + STEP, depth - 1)))
            return 1;
    }
    return 0;
}

static int lapse;

static void add(int *order, int *n, int m)  /* a move, once */
{
    for (int i = 0; i < *n; i++)
        if (order[i] == m)
            return;
    order[(*n)++] = m;
}

int pilot(unsigned t)
{
    if (lapse) {
        lapse--;
        return UP;
    }
    if (t % 60 == 0 && (int)(tg_rnd() % LAPSE) < level + 2) {
        lapse = (int)(tg_rnd() % 2);
        return UP;
    }

    int slot = hiker.slot, x = hiker.x;
    int bay = bay_near(x), off = bay - (x + 4);
    int side = off > 0 ? RIGHT : LEFT, other = side == RIGHT ? LEFT : RIGHT;
    int far = off > 12 || off < -12;
    int toward = off > 0 ? 1 : -1;         /* the bay's way */
    /* does the lane at that slot carry the hiker towards the bay? */
#define WITH(s) ((s) > SLOT_BANK && (s) < SLOT_DOCKS && \
                 (slot_lane(s)->speed > 0 ? 1 : -1) == toward)
    int order[5], n = 0;
#define ADD(m) add(order, &n, (m))
    if (slot == SLOT_DOCKS - 1) {           /* the top lane: up only in line */
        if (off >= -4 && off <= 4)
            ADD(UP);
        if (WITH(slot))
            ADD(STILL);
        ADD(side);
        if (WITH(slot - 1))
            ADD(DOWN);
        ADD(STILL);
        ADD(other);
        ADD(DOWN);
    } else {
        if (slot >= SLOT_BANK && far && !WITH(slot + 1)) {
            if (WITH(slot))                 /* ride this lane towards the bay */
                ADD(STILL);
            else {
                ADD(side);
                if (WITH(slot - 1))
                    ADD(DOWN);
            }
        }
        ADD(UP);                            /* then the usual order */
        ADD(STILL);
        ADD(side);
        ADD(other);
        ADD(DOWN);
    }
    lay_out(t);
    for (margin = MARGIN; margin >= 0; margin -= MARGIN)
        for (int i = 0; i < n; i++) {
            int ns, nx, r = step(slot, x, 0, order[i], &ns, &nx);
            if (r == 2 || (r == 1 && lasts(ns, nx, STEP, DEPTH - 1)))
                return order[i];
        }
    return STILL;
}

void pilot_reset(void)
{
    lapse = 0;
}

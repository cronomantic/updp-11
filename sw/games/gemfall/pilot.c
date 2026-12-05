/* pilot.c - Gemfall: the autopilot.
 *
 * Where to go: a breadth-first search back from every target (the gems, or
 * the exit once it is open) gives each cell its distance; an enemy's cell and
 * the cells beside it are shut. With no target in reach, the search again
 * with the rocks as ways through (going into one pushes it).
 *
 * What is safe: each of the five moves (each way, or still) is tried on the
 * cave itself, three turns of its physics in a box round the miner, then the
 * box put back: a move is safe if some second move (or staying) keeps him
 * whole. Of the safe moves, the one nearest the target; staying wins a tie.
 *
 * Now and then it lapses: for 3 to 8 turns it keeps its last move without
 * looking, (level + 2) times in LAPSE turns. Stuck (no nearer in 40 turns),
 * it wanders for a while among the safe moves.
 */
#include "game.h"

#ifndef LAPSE
#define LAPSE 1024
#endif

#define N (CAVE_W * CAVE_H)
#define FAR 0xFFFFu
#define STUCK 40                /* turns with no progress */

static const short step[4] = { -CAVE_W, 1, CAVE_W, -1 };
static short queue[N];
static unsigned dist[N];

static int is_enemy(unsigned c)
{
    int k = KIND(c);
    return k == K_BEETLE || k == K_WISP;
}

static int shut(const unsigned char *p)         /* an enemy there, or beside */
{
    return is_enemy(p[0]) || is_enemy(p[-CAVE_W]) || is_enemy(p[1]) ||
           is_enemy(p[CAVE_W]) || is_enemy(p[-1]);
}

static int through(unsigned c, int rocks)
{
    int k = KIND(c);
    return k == K_EMPTY || k == K_DIRT || k == K_GEM || k == K_MINER ||
           (k == K_EXIT && exit_open) || (rocks && k == K_ROCK);
}

static int target(unsigned c)
{
    return exit_open ? KIND(c) == K_EXIT : KIND(c) == K_GEM;
}

/* Every cell's distance to the nearest target (FAR: none); the miner's */
static unsigned distances(int rocks)
{
    const unsigned char *cells = &cave[0][0];
    int head = 0, tail = 0;

    for (int i = 0; i < N; i++) {
        dist[i] = FAR;
        if (target(cells[i]) && (KIND(cells[i]) == K_EXIT || !shut(cells + i))) {
            dist[i] = 0;
            queue[tail++] = (short)i;
        }
    }
    while (head < tail) {
        int p = queue[head++];
        for (int d = 0; d < 4; d++) {
            int q = p + step[d];
            if (q < CAVE_W || q >= N - CAVE_W || dist[q] != FAR)
                continue;
            unsigned c = cells[q];
            if (!through(c, rocks) || (KIND(c) != K_MINER && shut(cells + q)))
                continue;
            dist[q] = dist[p] + 1;
            queue[tail++] = (short)q;
        }
    }
    return dist[miner.y * CAVE_W + miner.x];
}

/* ---------------------------------------------------------------- trying moves */

#define BOX_SIDE 4              /* the box: 4 columns each side, */
#define BOX_UP 4                /* 4 rows above, 3 below */
#define BOX_DOWN 3

static unsigned char saved[BOX_UP + BOX_DOWN + 3][2 * BOX_SIDE + 3];
static int bx0, by0, bx1, by1;
static struct {
    struct miner m;
    int got, exit_open, cause;
    unsigned events;
    unsigned long score;
    unsigned deaths[3];
    unsigned char turn_bit;
    uint16_t look;
} keep;

static void save(void)
{
    bx0 = miner.x - BOX_SIDE < 1 ? 1 : miner.x - BOX_SIDE;
    bx1 = miner.x + BOX_SIDE > CAVE_W - 2 ? CAVE_W - 2 : miner.x + BOX_SIDE;
    by0 = miner.y - BOX_UP < 1 ? 1 : miner.y - BOX_UP;
    by1 = miner.y + BOX_DOWN > CAVE_H - 2 ? CAVE_H - 2 : miner.y + BOX_DOWN;
    for (int y = by0 - 1; y <= by1 + 1; y++)
        for (int x = bx0 - 1; x <= bx1 + 1; x++)
            saved[y - by0 + 1][x - bx0 + 1] = cave[y][x];
    keep.m = miner;
    keep.got = got;
    keep.exit_open = exit_open;
    keep.cause = cause;
    keep.events = events;
    keep.score = score;
    for (int i = 0; i < 3; i++)
        keep.deaths[i] = deaths[i];
    keep.turn_bit = turn_bit;
    keep.look = miner_look;
}

static void restore(void)
{
    for (int y = by0 - 1; y <= by1 + 1; y++)
        for (int x = bx0 - 1; x <= bx1 + 1; x++)
            cave[y][x] = saved[y - by0 + 1][x - bx0 + 1];
    miner = keep.m;
    got = keep.got;
    exit_open = keep.exit_open;
    cause = keep.cause;
    events = keep.events;
    score = keep.score;
    for (int i = 0; i < 3; i++)
        deaths[i] = keep.deaths[i];
    turn_bit = keep.turn_bit;
    miner_look = keep.look;
}

/* m1 now, m2 next turn, then still: whole after three turns? */
static int lives_through(int m1, int m2)
{
    restore();
    miner_move(m1);
    for (int t = 0; t < 3; t++) {
        physics_box(bx0, by0, bx1, by1);
        if (!miner.alive)
            return 0;
        if (miner.out)
            return 1;
        miner_move(t == 0 ? m2 : STILL);
    }
    return 1;
}

static int safe(int m)
{
    if (lives_through(m, STILL))
        return 1;
    for (int m2 = 0; m2 < 4; m2++)
        if (lives_through(m, m2))
            return 1;
    return 0;
}

/* ---------------------------------------------------------------- choosing */

static int last = STILL;
static int lapse, wander;
static unsigned best, since;    /* the nearest yet, and the turns since */

int pilot(void)
{
    if (lapse) {
        lapse--;
        return last;
    }
    if ((int)(tg_rnd() % LAPSE) < level + 2) {
        lapse = 3 + (int)(tg_rnd() % 6);
        return last;
    }

    int at = miner.y * CAVE_W + miner.x;
    unsigned here = distances(0);
    if (here == FAR)
        here = distances(1);
    if (here < best) {
        best = here;
        since = 0;
    } else if (++since > STUCK) {
        wander = 12;
        since = 0;
        best = FAR;
    }

    unsigned value[5];
    for (int m = 0; m < 4; m++)
        value[m] = dist[at + step[m]];
    value[STILL] = here == FAR ? FAR : here + 1;
    if (wander) {
        wander--;
        int r = (int)(tg_rnd() % 4);
        for (int m = 0; m < 4; m++)
            value[m] = m == r ? 0 : 1;
        value[STILL] = 2;
    }

    int order[5] = { STILL, UP, RIGHT, DOWN, LEFT };    /* by value; still wins ties */
    for (int i = 1; i < 5; i++)
        for (int j = i; j > 0 && value[order[j]] < value[order[j - 1]]; j--) {
            int t = order[j];
            order[j] = order[j - 1];
            order[j - 1] = t;
        }
    save();
    int choice = STILL;                 /* (if nothing is safe) */
    for (int i = 0; i < 5; i++)
        if (safe(order[i])) {
            choice = order[i];
            break;
        }
    restore();
    last = choice;
    return choice;
}

void pilot_reset(void)
{
    last = STILL;
    lapse = wander = 0;
    best = FAR;
    since = 0;
}

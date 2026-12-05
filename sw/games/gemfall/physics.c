/* physics.c - Gemfall: the cave's turn. Rocks and gems fall, roll off what
   is round under them and crush what they fall on; the enemies follow the
   walls; explosions burn out. */
#include "game.h"

const signed char dir_x[5] = { 0, 1, 0, -1, 0 };
const signed char dir_y[5] = { -1, 0, 1, 0, 0 };

unsigned char turn_bit;         /* this turn's TICKBIT */
int cause;
unsigned deaths[3];
unsigned events;

static int round_top(unsigned c)        /* things roll off it */
{
    int k = KIND(c);
    return k == K_ROCK || k == K_GEM || k == K_WALL;
}

void explode(int cx, int cy, int gems)
{
    events |= EV_BOOM;
    for (int y = cy - 1; y <= cy + 1; y++)
        for (int x = cx - 1; x <= cx + 1; x++) {
            if (x < 0 || y < 0 || x >= CAVE_W || y >= CAVE_H)
                continue;
            int k = KIND(cave[y][x]);
            if (k == K_STEEL || k == K_EXIT)
                continue;
            if (k == K_MINER && miner.alive) {
                miner.alive = 0;
                deaths[cause]++;
            }
            cave[y][x] = (unsigned char)(K_BOOM | (gems ? GEMS_AFTER : 0) | turn_bit);
        }
}

/* A rock or a gem (c) at x, y */
static void fall(int x, int y, unsigned c)
{
    unsigned char *here = &cave[y][x];
    unsigned below = here[CAVE_W];
    int k = KIND(c);

    if (KIND(below) == K_EMPTY) {
        *here = K_EMPTY;
        here[CAVE_W] = (unsigned char)(k | FALLING | turn_bit);
        return;
    }
    if (c & FALLING) {
        int b = KIND(below);
        if (b == K_MINER || b == K_BEETLE || b == K_WISP) {
            cause = DIE_ROCK;
            explode(x, y + 1, b == K_WISP);
            return;
        }
    }
    if (round_top(below)) {
        if (KIND(here[-1]) == K_EMPTY && KIND(here[CAVE_W - 1]) == K_EMPTY) {
            *here = K_EMPTY;
            here[-1] = (unsigned char)(k | FALLING | turn_bit);
            return;
        }
        if (KIND(here[1]) == K_EMPTY && KIND(here[CAVE_W + 1]) == K_EMPTY) {
            *here = K_EMPTY;
            here[1] = (unsigned char)(k | FALLING | turn_bit);
            return;
        }
    }
    if (c & FALLING)
        events |= k == K_ROCK ? EV_ROCK : EV_CLINK;
    *here = (unsigned char)(k | turn_bit);          /* at rest */
}

/* An enemy (c) at x, y: the beetle keeps the wall on its left (it turns
   left when it can, else goes on, else turns right), the wisp on its right.
   Beside the miner it explodes, and he with it; the wisp leaves gems. */
static void enemy(int x, int y, unsigned c)
{
    static const short step[4] = { -CAVE_W, 1, CAVE_W, -1 };
    unsigned char *here = &cave[y][x];
    int k = KIND(c), wisp = k == K_WISP;

    for (int d = 0; d < 4; d++)
        if (KIND(here[step[d]]) == K_MINER) {
            cause = DIE_ENEMY;
            explode(x, y, wisp);
            return;
        }
    int d = DIR(c);
    int side = wisp ? (d + 1) & 3 : (d + 3) & 3;
    int other = wisp ? (d + 3) & 3 : (d + 1) & 3;
    if (KIND(here[step[side]]) == K_EMPTY)
        d = side;
    else if (KIND(here[step[d]]) != K_EMPTY) {
        *here = (unsigned char)(k | other << DIR_SHIFT | turn_bit);     /* turns */
        return;
    }
    *here = K_EMPTY;
    here[step[d]] = (unsigned char)(k | d << DIR_SHIFT | turn_bit);
}

/* A turn of the cells in rows y0..y1, columns x0..x1 (inside the steel):
   what moves out of them changes the cells round them too */
void physics_box(int x0, int y0, int x1, int y1)
{
    turn_bit ^= TICKBIT;
    for (int y = y0; y <= y1; y++)
        for (int x = x0; x <= x1; x++) {
            unsigned c = cave[y][x];
            if ((c & TICKBIT) == turn_bit)
                continue;               /* (it moved here this turn) */
            switch (KIND(c)) {
            case K_ROCK:
            case K_GEM:
                fall(x, y, c);
                break;
            case K_BEETLE:
            case K_WISP:
                enemy(x, y, c);
                break;
            case K_BOOM:
                if (STAGE(c) < 2)
                    cave[y][x] = (unsigned char)((c + (1 << DIR_SHIFT)) & ~TICKBIT | turn_bit);
                else
                    cave[y][x] = (unsigned char)((c & GEMS_AFTER ? K_GEM : K_EMPTY) | turn_bit);
                break;
            }
        }
}

void physics_turn(void)
{
    physics_box(1, 1, CAVE_W - 2, CAVE_H - 2);
}

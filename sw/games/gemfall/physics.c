/* physics.c - Gemfall: the cave's turn. Rocks and gems fall, roll off what
   is round under them and crush what they fall on; explosions burn out. */
#include "game.h"

const signed char dir_x[5] = { 0, 1, 0, -1, 0 };
const signed char dir_y[5] = { -1, 0, 1, 0, 0 };

unsigned char turn_bit;         /* this turn's TICKBIT */

static int round_top(unsigned c)        /* things roll off it */
{
    int k = KIND(c);
    return k == K_ROCK || k == K_GEM || k == K_WALL;
}

void explode(int cx, int cy, int gems)
{
    for (int y = cy - 1; y <= cy + 1; y++)
        for (int x = cx - 1; x <= cx + 1; x++) {
            if (x < 0 || y < 0 || x >= CAVE_W || y >= CAVE_H)
                continue;
            int k = KIND(cave[y][x]);
            if (k == K_STEEL || k == K_EXIT)
                continue;
            if (k == K_MINER)
                miner.alive = 0;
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
    *here = (unsigned char)(k | turn_bit);          /* at rest */
}

void physics_turn(void)
{
    turn_bit ^= TICKBIT;
    for (int y = 1; y < CAVE_H - 1; y++)
        for (int x = 1; x < CAVE_W - 1; x++) {
            unsigned c = cave[y][x];
            if ((c & TICKBIT) == turn_bit)
                continue;               /* (it moved here this turn) */
            switch (KIND(c)) {
            case K_ROCK:
            case K_GEM:
                fall(x, y, c);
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

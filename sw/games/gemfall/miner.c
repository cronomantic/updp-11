/* miner.c - Gemfall: the miner digs, collects gems, pushes rocks, leaves */
#include "game.h"

struct miner miner;

#define PUSH_TURNS 2            /* turns of pushing before a rock gives */

void miner_start(void)
{
    miner.x = info.miner_x;
    miner.y = info.miner_y;
    miner.alive = 1;
    miner.out = 0;
    miner.face = RIGHT;
    miner.push = 0;
    miner_look = CELL_MINER;
}

void miner_die(void)
{
    cause = DIE_TIME;
    if (miner.alive)
        explode(miner.x, miner.y, 0);
    miner.alive = 0;
}

static void go(int x, int y)
{
    cave[miner.y][miner.x] = K_EMPTY;
    miner.x = x;
    miner.y = y;
    cave[y][x] = (unsigned char)(K_MINER | turn_bit);
}

void miner_move(int dir)
{
    if (!miner.alive || miner.out)
        return;
    if (dir == STILL) {
        miner_look = CELL_MINER;
        miner.push = 0;
        return;
    }
    if (dir == LEFT || dir == RIGHT)
        miner.face = dir;
    miner_look = miner.face == LEFT ? (turn & 1 ? CELL_MINER_L1 : CELL_MINER_L2)
                                    : (turn & 1 ? CELL_MINER_R1 : CELL_MINER_R2);
    int x = miner.x + dir_x[dir], y = miner.y + dir_y[dir];
    unsigned c = cave[y][x];
    switch (KIND(c)) {
    case K_EMPTY:
    case K_DIRT:
        go(x, y);
        break;
    case K_GEM:
        got++;
        score += got > info.need ? 20 : 10;
        events |= EV_GEM;
        if (got == info.need) {
            exit_open = 1;
            events |= EV_EXIT;
        }
        go(x, y);
        break;
    case K_EXIT:
        if (exit_open) {
            cave[miner.y][miner.x] = K_EMPTY;
            miner.out = 1;
        }
        break;
    case K_ROCK:
        if ((dir == LEFT || dir == RIGHT) && !(c & FALLING) &&
            KIND(cave[y][x + dir_x[dir]]) == K_EMPTY) {
            if (++miner.push >= PUSH_TURNS) {
                cave[y][x + dir_x[dir]] = (unsigned char)(K_ROCK | turn_bit);
                go(x, y);
            }
            return;
        }
        break;
    }
    miner.push = 0;
}

/* cave.c - Gemfall: a cave from its level (the same level, the same cave),
   and its cells on the screen */
#include "game.h"

unsigned char cave[CAVE_H][CAVE_W];
struct cave_info info;
int exit_open;
uint16_t miner_look = CELL_MINER;

static uint16_t shown[CAVE_H][CAVE_W];  /* what the screen has (0: to redraw) */

static int rnd_in(int lo, int hi)       /* lo..hi */
{
    return lo + (int)(tg_rnd() % (unsigned)(hi - lo + 1));
}

static void put(int x, int y, int kind)
{
    if (x > 0 && y > 0 && x < CAVE_W - 1 && y < CAVE_H - 1)
        cave[y][x] = (unsigned char)kind;
}

/* ---------------------------------------------------------------- making */

void cave_make(int level)
{
    int l = level < 8 ? level : 8;
    int rock_p = 9 + l, gem_p = 4, empty_p = 6, wall_p = 2;

    tg_seed(0x5A17u + (unsigned)level * 0x2F1u);
    for (int y = 0; y < CAVE_H; y++)
        for (int x = 0; x < CAVE_W; x++) {
            int k = K_DIRT;
            if (x == 0 || y == 0 || x == CAVE_W - 1 || y == CAVE_H - 1)
                k = K_STEEL;
            else {
                int r = rnd_in(0, 99);
                if (r < rock_p)
                    k = K_ROCK;
                else if ((r -= rock_p) < gem_p)
                    k = K_GEM;
                else if ((r -= gem_p) < empty_p)
                    k = K_EMPTY;
                else if ((r -= empty_p) < wall_p)
                    k = K_WALL;
            }
            cave[y][x] = (unsigned char)k;
        }

    /* walls across, with the dirt above and below them left as it is */
    for (int n = 2 + level % 3; n--; ) {
        int y = rnd_in(4, CAVE_H - 4), len = rnd_in(5, 14), x0 = rnd_in(2, CAVE_W - 2 - len);
        for (int x = x0; x < x0 + len; x++)
            put(x, y, K_WALL);
    }

    /* the miner, in the left third, with dirt round it (nothing to fall on it) */
    info.miner_x = rnd_in(2, CAVE_W / 3);
    info.miner_y = rnd_in(2, CAVE_H / 2);
    for (int dy = -2; dy <= 1; dy++)
        for (int dx = -1; dx <= 1; dx++)
            put(info.miner_x + dx, info.miner_y + dy, K_DIRT);
    put(info.miner_x, info.miner_y, K_MINER);

    /* the enemies, each in a pocket of its own, away from the miner */
    int enemies = 1 + l < 6 ? 1 + l : 6;
    for (int e = 0; e < enemies; e++) {
        int x, y;
        do {
            x = rnd_in(2, CAVE_W - 7);
            y = rnd_in(2, CAVE_H - 5);
        } while (x - info.miner_x < 10 && info.miner_x - x < 10 + 5);
        for (int dy = 0; dy < 3; dy++)
            for (int dx = 0; dx < 5; dx++)
                put(x + dx, y + dy, K_EMPTY);
        put(x, y, (e & 1 ? K_WISP : K_BEETLE) | rnd_in(0, 3) << DIR_SHIFT);
    }

    /* the exit, in the right wall */
    info.exit_x = CAVE_W - 1;
    info.exit_y = rnd_in(2, CAVE_H - 3);
    cave[info.exit_y][info.exit_x] = K_EXIT;
    put(info.exit_x - 1, info.exit_y, K_DIRT);
    exit_open = 0;

    /* the gems: as many as it takes */
    info.gems = 0;
    for (int y = 0; y < CAVE_H; y++)
        for (int x = 0; x < CAVE_W; x++)
            info.gems += KIND(cave[y][x]) == K_GEM;
    info.need = 10 + 2 * l;
    while (info.gems < info.need + info.need / 2) {
        int x = rnd_in(1, CAVE_W - 2), y = rnd_in(1, CAVE_H - 2);
        if (cave[y][x] == K_DIRT) {
            cave[y][x] = K_GEM;
            info.gems++;
        }
    }
    info.time = 150 - 10 * (l < 6 ? l : 6);
    cave_redraw();
}

/* ---------------------------------------------------------------- drawing */

static uint16_t look(unsigned c, unsigned tick)
{
    switch (KIND(c)) {
    case K_DIRT:   return CELL_DIRT;
    case K_WALL:   return CELL_WALL;
    case K_STEEL:  return CELL_STEEL;
    case K_ROCK:   return CELL_ROCK;
    case K_GEM:    return CELL_GEM;
    case K_EXIT:   return !exit_open ? CELL_STEEL : tick & 2 ? CELL_EXIT2 : CELL_EXIT;
    case K_MINER:  return miner_look;
    case K_BEETLE: return tick & 1 ? CELL_BEETLE2 : CELL_BEETLE;
    case K_WISP:   return tick & 1 ? CELL_WISP2 : CELL_WISP;
    case K_BOOM:   return STAGE(c) == 0 ? CELL_BOOM1 : STAGE(c) == 1 ? CELL_BOOM2 : CELL_BOOM3;
    default:       return ' ';
    }
}

void cave_redraw(void)
{
    for (int y = 0; y < CAVE_H; y++)
        for (int x = 0; x < CAVE_W; x++)
            shown[y][x] = 0;
}

void cave_draw(unsigned tick)
{
    volatile uint16_t *p = &TG_CELL(0, CAVE_ROW);
    for (int y = 0; y < CAVE_H; y++) {
        unsigned char *c = cave[y];
        uint16_t *s = shown[y];
        for (int x = 0; x < CAVE_W; x++, p++) {
            uint16_t w = look(*c++, tick);
            if (*s != w) {
                *s = w;
                *p = w;
            }
            s++;
        }
    }
}

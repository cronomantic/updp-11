/* terrain.c - Salvo: a field of hills from a seed, with a flat place for each
   tank, its top on a cell's edge (the tank's cells hold no ground) */
#include "game.h"

int pad_x[2], pad_y[2];

#define TOP 27                  /* the highest the hills go (under the stars) */
#define LOW 78                  /* the lowest */
#define PAD 6                   /* a flat place's width in dots (3 cells) */

void stars_make(void);

int surface(int x)
{
    for (int y = 0; y < H; y++)
        if (ground_at(x, y))
            return y;
    return H;
}

void terrain_make(unsigned seed)
{
    int h[W], k[W / 8 + 2];

    tg_seed(seed);
    for (int i = 0; i < W / 8 + 2; i++)             /* a height every 8 columns */
        k[i] = TOP + 8 + (int)(tg_rnd() % (unsigned)(LOW - TOP - 8));
    for (int x = 0; x < W; x++) {                   /* between them, eased */
        int i = x / 8, f = x % 8;
        int e = f * f * (24 - 2 * f);               /* (smoothstep, 0-512) */
        h[x] = k[i] + (k[i + 1] - k[i]) * e / 512;
    }
    for (int t = 0; t < 2; t++) {                   /* the flat places */
        int x0 = t == 0 ? 4 + 2 * (int)(tg_rnd() % 5u) : W - 4 - PAD - 2 * (int)(tg_rnd() % 5u);
        int sum = 0;
        for (int x = x0; x < x0 + PAD; x++)
            sum += h[x];
        int y = (sum / PAD + 1) / 3 * 3;
        if (y < TOP + 3)
            y = TOP + 3;
        for (int x = x0; x < x0 + PAD; x++)
            h[x] = y;
        pad_x[t] = x0;
        pad_y[t] = y;
    }
    for (int r = 0; r < ROWS; r++)
        for (int c = 0; c < COLS; c++)
            ground[r][c] = 0;
    for (int x = 0; x < W; x++)
        for (int y = h[x]; y < H; y++)
            ground[y / 3][x >> 1] |= (unsigned char)(1u << ((y % 3) * 2 + (x & 1)));
    stars_make();
    field_redraw();
}

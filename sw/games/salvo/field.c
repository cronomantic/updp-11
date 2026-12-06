/* field.c - Salvo: the field in sextants. The ground is kept as each cell's
 * six dots, which is the sextant's code; what moves over it (the tanks, the
 * shell, an explosion) is a second layer of dots with an ink of its own, that
 * wins the cell's colour. Only the rows that changed are drawn again.
 */
#include "game.h"

unsigned char ground[ROWS][COLS];
static unsigned char over[ROWS][COLS], over_ink[ROWS][COLS];
static unsigned char stars[ROWS][COLS];
static uint16_t shown[ROWS][COLS];
static unsigned char dirty[ROWS];
static unsigned char over_rows[ROWS];   /* rows with dots over the ground */

#define SEXTANT 0300

static unsigned bit(int x, int y)       /* the dot's bit in its cell */
{
    return 1u << ((y % 3) * 2 + (x & 1));
}

int ground_at(int x, int y)
{
    if (x < 0 || x >= W || y < 0 || y >= H)
        return 0;
    return (ground[y / 3][x >> 1] & bit(x, y)) != 0;
}

void ground_set(int x, int y, int on)
{
    if (x < 0 || x >= W || y < 0 || y >= H)
        return;
    unsigned char *c = &ground[y / 3][x >> 1];
    if (on)
        *c |= (unsigned char)bit(x, y);
    else
        *c &= (unsigned char)~bit(x, y);
    dirty[y / 3] = 1;
    if (y / 3 + 1 < ROWS)
        dirty[y / 3 + 1] = 1;           /* (its colour hangs on the cell above) */
}

void over_dot(int x, int y, int ink)
{
    if (x < 0 || x >= W || y < 0 || y >= H)
        return;
    int r = y / 3;
    over[r][x >> 1] |= (unsigned char)bit(x, y);
    over_ink[r][x >> 1] = (unsigned char)ink;
    over_rows[r] = dirty[r] = 1;
}

void over_clear(void)
{
    for (int r = 0; r < ROWS; r++)
        if (over_rows[r]) {
            for (int c = 0; c < COLS; c++)
                over[r][c] = 0;
            over_rows[r] = 0;
            dirty[r] = 1;
        }
}

void field_dirty(int row)
{
    if (row >= 0 && row < ROWS)
        dirty[row] = 1;
}

void field_lost(int row)
{
    if (row < 0 || row >= ROWS)
        return;
    for (int c = 0; c < COLS; c++)
        shown[row][c] = 0xFFFF;
    dirty[row] = 1;
}

void field_redraw(void)
{
    for (int r = 0; r < ROWS; r++) {
        dirty[r] = 1;
        for (int c = 0; c < COLS; c++)
            shown[r][c] = 0xFFFF;
    }
}

/* A cell's word: what is over it in its ink; else the ground, green on top
   (some sky in it, or above it) and brown under; else a star, or the sky */
static uint16_t look(int r, int c)
{
    unsigned g = ground[r][c], o = over[r][c];
    if (o)
        return (uint16_t)(SEXTANT | g | o) | (uint16_t)(over_ink[r][c] << 8 | SKY << 12);
    if (g) {
        int top = g != 077 || r == 0 || ground[r - 1][c] != 077;
        return (uint16_t)(SEXTANT | g) | (uint16_t)((top ? GRASS : EARTH) << 8 | SKY << 12);
    }
    if (stars[r][c])
        return (uint16_t)(SEXTANT | stars[r][c]) | (uint16_t)((r & 1 ? 8 : 7) << 8 | SKY << 12);
    return ' ' | SKY << 12;
}

void field_draw(void)
{
    for (int r = 0; r < ROWS; r++) {
        if (!dirty[r])
            continue;
        dirty[r] = 0;
        volatile uint16_t *p = &TG_CELL(0, FIELD_ROW + r);
        uint16_t *s = shown[r];
        for (int c = 0; c < COLS; c++, p++, s++) {
            uint16_t w = look(r, c);
            if (*s != w)
                *p = *s = w;
        }
    }
}

/* The stars, a few dots high in the sky (where the ground never reaches) */
void stars_make(void)
{
    for (int r = 0; r < ROWS; r++)
        for (int c = 0; c < COLS; c++)
            stars[r][c] = 0;
    for (int i = 0; i < 30; i++) {
        int r = (int)(tg_rnd() % 8u), c = (int)(tg_rnd() % COLS);
        stars[r][c] = (unsigned char)(1u << (tg_rnd() % 6u));
    }
}

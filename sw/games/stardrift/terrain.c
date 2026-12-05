/* terrain.c - Stardrift: the cave's ceiling and ground, without end.
 *
 * Each column of 8 pixels has the height of its ceiling and of its ground,
 * in tiles, made up as the column comes in: a random walk between 1 and
 * TERR_MAX. Its 30 map entries go to the map in the VRAM (game.h), which
 * holds TERR_COLS columns twice over: column c at c and at c + TERR_COLS, so
 * that the 41 columns on the screen are always side by side in it, and one
 * TILEMAP draws them from any column of the ring.
 */
#include "game.h"

static uint8_t top[TERR_COLS], bot[TERR_COLS];  /* heights, by column mod TERR_COLS */
static unsigned col;            /* the column at the screen's left edge */
static unsigned fine;           /* pixels of it already gone (0-7) */
static unsigned made;           /* columns with their heights */
static unsigned written;        /* columns in the map */

#define AHEAD 44                /* columns past the left edge kept in the map */
#define X_MAX (AHEAD * 8 - 8)          /* the last x the queries take */

/* The height after h: one less, the same or one more, in 1..TERR_MAX */
static int walk(int h)
{
    unsigned r = rnd() & 7;
    if (r == 0 && h > 1)
        return h - 1;
    if (r == 1 && h < TERR_MAX)
        return h + 1;
    return h;
}

static void make(void)
{
    unsigned c = made % TERR_COLS, p = (made - 1) % TERR_COLS;
    top[c] = walk(top[p]);
    bot[c] = walk(bot[p]);
    made++;
}

/* The tile at the surface of a column h high, between columns hl and hr high
 * (the ground's view: the ceiling flips it) */
static unsigned surface(int h, int hl, int hr, unsigned c)
{
    if (hl < h && hr < h)
        return TILE_PEAK;
    if (hl < h)
        return TILE_UP;
    if (hr < h)
        return TILE_UP | TE_HFLIP;
    return c & 3 ? TILE_FLAT : TILE_FLAT2;
}

static unsigned rock(unsigned c, int r)
{
    return (c * 13 + r * 7) & 7 ? TILE_ROCK : TILE_ROCK2;
}

static void write_column(unsigned c)
{
    uint16_t e[TERR_ROWS];
    unsigned i = c % TERR_COLS, l = (c - 1) % TERR_COLS, r = (c + 1) % TERR_COLS;
    int t = top[i], b = bot[i], row;
    for (row = 0; row < TERR_ROWS; row++)
        e[row] = TILE_EMPTY | TE_TRANS;
    for (row = 0; row < t - 1; row++)
        e[row] = rock(c, row) | TE_VFLIP | TE_TRANS;
    e[t - 1] = surface(t, top[l], top[r], c) | TE_VFLIP | TE_TRANS;
    e[TERR_ROWS - b] = surface(b, bot[l], bot[r], c) | TE_TRANS;
    for (row = TERR_ROWS - b + 1; row < TERR_ROWS; row++)
        e[row] = rock(c, row) | TE_TRANS;
    gpu_write(MAP_X + 2 * i, MAP_Y, 2, TERR_ROWS, e);
    gpu_write(MAP_X + 2 * (i + TERR_COLS), MAP_Y, 2, TERR_ROWS, e);
}

/* The columns up to AHEAD past the screen's left edge in the map (each needs
 * its right neighbour's height): 41 are on the screen, and the rest let the
 * turrets find their place before they come in. WRITE is clipped, so the
 * clip goes to the whole VRAM first (the frame sets its own again) */
static void fill(void)
{
    int clip = 1;
    while ((unsigned)(written - col) <= AHEAD) {
        if (clip) {
            gpu_clip(0, 0, 2047, 1023);
            clip = 0;
        }
        while ((unsigned)(made - written) < 2)
            make();
        write_column(written++);
    }
}

void terrain_init(void)
{
    for (int i = 0; i < TERR_COLS; i++)
        top[i] = bot[i] = 2;
    col = fine = 0;
    made = 1;
    written = 0;
    fill();
}

/* Moves the terrain px pixels to the left */
void terrain_scroll(int px)
{
    fine += px;
    col += fine >> 3;
    fine &= 7;
    fill();
}

/* The height in pixels of a column h tiles high between columns hl and hr:
 * its surface tile counts as half where it is a slope or a peak */
static int pixels(int h, int hl, int hr)
{
    return h * 8 - (hl < h || hr < h ? 4 : 0);
}

/* The column at x of the screen; x from 0 up to X_MAX, as far as there are
 * columns with both neighbours */
static unsigned column(int x)
{
    if (x < 0)
        x = 0;
    if (x > X_MAX)
        x = X_MAX;
    return col + (unsigned)(x + fine) / 8;
}

/* The bottom of the ceiling at x of the screen */
int terrain_ceil(int x)
{
    unsigned c = column(x);
    return pixels(top[c % TERR_COLS], top[(c - 1) % TERR_COLS], top[(c + 1) % TERR_COLS]);
}

/* The top of the ground at x of the screen */
int terrain_floor(int x)
{
    unsigned c = column(x);
    return SCR_H - pixels(bot[c % TERR_COLS], bot[(c - 1) % TERR_COLS],
                          bot[(c + 1) % TERR_COLS]);
}

/* The pixels from x to the start of the next column (0-7) */
int terrain_align(int x)
{
    return (8 - (x + fine) % 8) % 8;
}

/* If the columns under x to x + w - 1 are flat and of one height, the top of
 * the ground there (or with ceil, the bottom of the ceiling); else -1 */
int terrain_flat(int x, int w, int ceil)
{
    const uint8_t *hs = ceil ? top : bot;
    unsigned c0 = column(x), c1 = column(x + w - 1);
    int h = hs[c0 % TERR_COLS];
    if (hs[(c0 - 1) % TERR_COLS] < h || hs[(c1 + 1) % TERR_COLS] < h)
        return -1;
    for (unsigned c = c0 + 1; c != c1 + 1; c++)
        if (hs[c % TERR_COLS] != h)
            return -1;
    return ceil ? h * 8 : SCR_H - h * 8;
}

/* Whether the rectangle (x0, y0)-(x1, y1) of the screen touches the rock */
int terrain_hit(int x0, int y0, int x1, int y1)
{
    if (x0 < 0)
        x0 = 0;
    if (x1 > SCR_W - 1)
        x1 = SCR_W - 1;
    for (int x = x0; ; x += 8) {
        if (x > x1)
            x = x1;
        if (y0 < terrain_ceil(x) || y1 >= terrain_floor(x))
            return 1;
        if (x == x1)
            return 0;
    }
}

/* Draws the ceiling and the ground on the page at row py of the VRAM */
void terrain_draw(int py)
{
    int ox = col % TERR_COLS * 8 + fine, band = TERR_MAX * 8;
    gpu_tilemap(MAP_X, MAP_Y, ART_SHEET_X, ART_SHEET_Y, 0, py, SCR_W, band, ox, 0);
    gpu_tilemap(MAP_X, MAP_Y, ART_SHEET_X, ART_SHEET_Y, 0, py + SCR_H - band, SCR_W, band,
                ox, SCR_H - band);
}

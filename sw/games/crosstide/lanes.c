/* lanes.c - Crosstide: the lanes. Everything in a lane moves together, so a
 * lane needs few characters: its thing cut into cells at the dot it has
 * reached (0-7 into a cell), redefined when that changes. A thing w bytes
 * wide covers w + 1 cells, two rows: 2 (w + 1) characters. A long thing (a
 * log) has a middle whose every row is all ink or all paper, the same however
 * far shifted, and ends that differ from it only in their outer dot: three
 * characters a row, its left end, its middle and its right end, whatever its
 * length. Where a lane is is a sum of its frame: the pilot can ask about any.
 */
#include "game.h"

struct lane lanes[LANES];

#define CHAR0 (0300 + ART_CHARS_N)      /* the lanes' characters from here */

static const unsigned char *turtle_bits[4] = {
    BITS_TURTLE, BITS_TURTLE2, BITS_TURTLE3, BITS_TURTLE3
};

int lane_x(const struct lane *l, unsigned t)
{
    long p = (l->start + l->speed * (long)t) % (RING * 256L);
    if (p < 0)
        p += RING * 256L;
    return (int)(p >> 8);
}

/* Turtles: up 180 frames, going under 20, under 40, coming up 20 */
int lane_frame(const struct lane *l, unsigned t)
{
    if (!l->dives)
        return 0;
    unsigned k = (t + (unsigned)l->row * 37u) % 260u;
    return k < 180 ? 0 : k < 200 ? 1 : k < 240 ? 2 : 1;
}

/* ---------------------------------------------------------------- the levels */

struct plan {
    const unsigned char *bits;
    int w, length, ink, n, dives;
    int speed;                  /* 1/256 dot a frame at level 0 */
};

static const struct plan river[4] = {          /* top to bottom */
    { BITS_LOG, 3, 6, 6, 3, 0, 150 },
    { BITS_TURTLE, 2, 0, 10, 4, 1, -200 },
    { BITS_LOG, 3, 4, 6, 4, 0, 230 },
    { BITS_TURTLE, 2, 0, 2, 5, 0, -130 },
};
static const struct plan road[4] = {
    { BITS_LORRY, 3, 0, 15, 3, 0, -180 },
    { BITS_CAR_A, 2, 0, 12, 4, 0, 240 },
    { BITS_CAR_B, 2, 0, 14, 3, 0, -320 },
    { BITS_CAR_C, 2, 0, 13, 2, 0, 420 },
};

static int chars_of(const struct lane *l)
{
    return l->length ? 6 : 2 * (l->w + 1);
}

void lanes_level(int level, unsigned game)
{
    int base = CHAR0;
    tg_seed(0x3C5Au + (unsigned)level * 0x1F3u + game * 0x2B9u);
    for (int k = 0; k < LANES; k++) {
        const struct plan *p = k < 4 ? &river[k] : &road[k - 4];
        struct lane *l = &lanes[k];
        l->row = k < 4 ? ROW_RIVER + 2 * k : ROW_ROAD + 2 * (k - 4);
        l->paper = k < 4 ? 1 : 0;
        l->ink = p->ink;
        l->bits = p->bits;
        l->w = p->w;
        l->length = p->length;
        l->dives = p->dives;
        l->n = p->n;
        int span = (p->length ? p->length : p->w) + 1;     /* (shifted, a cell more) */
        int each = TG_COLS / p->n;                  /* spread round the ring */
        for (int i = 0; i < p->n; i++)
            l->at[i] = (unsigned char)(i * each + (int)(tg_rnd() % (unsigned)(each - span + 1)));
        l->speed = (long)p->speed * (8 + (level < 8 ? level : 8)) / 8;
        l->start = (long)(tg_rnd() % RING) * 256;
        l->base = base;
        base += chars_of(l);
        l->shown_c = l->shown_s = l->shown_frame = -1;
    }
}

/* ---------------------------------------------------------------- drawing */

/* The lane's characters for its dot s and its turtles' frame */
static void define(struct lane *l, int s, int frame)
{
    const unsigned char *b = l->bits == BITS_TURTLE ? turtle_bits[frame] : l->bits;
    int w = l->w;
    VGA_UADR = (l->base - 0300) * 8;
    if (l->length) {                    /* left end, middle, right end: each row */
        for (int h = 0; h < 2; h++) {
            const unsigned char *r = b + h * 8 * w;
            for (int y = 0; y < 8; y++)
                VGA_UDAT = r[y * w] >> s;
            for (int y = 0; y < 8; y++)
                VGA_UDAT = r[y * w + 1];
            for (int y = 0; y < 8; y++)
                VGA_UDAT = s ? (r[y * w + 2] << (8 - s)) & 0377 : r[y * w + 2];
        }
        return;
    }
    for (int h = 0; h < 2; h++)
        for (int j = 0; j <= w; j++)
            for (int y = 0; y < 8; y++) {
                const unsigned char *r = b + (h * 8 + y) * w;
                unsigned v = j < w ? r[j] >> s : 0;
                if (j > 0 && s)
                    v |= (r[j - 1] << (8 - s)) & 0377;
                VGA_UDAT = v;
            }
}

/* The lane's two rows for its cell c and dot s */
static void cells(struct lane *l, int c, int s)
{
    uint16_t colour = (uint16_t)(l->ink << 8 | l->paper << 12);
    volatile uint16_t *top = &TG_CELL(0, l->row), *bot = &TG_CELL(0, l->row + 1);
    for (int x = 0; x < TG_COLS; x++)
        top[x] = bot[x] = ' ' | colour;
    for (int i = 0; i < l->n; i++) {
        int x0 = l->at[i] + c;
        if (l->length) {
            int n = l->length;
            for (int j = 0; j <= n; j++) {
                int k = j == 0 ? 0 : j < n - 1 || (j == n - 1 && s) ? 1 : 2;
                if (j == n && !s)
                    break;
                int x = (x0 + j) % TG_COLS;
                top[x] = (uint16_t)(l->base + k) | colour;
                bot[x] = (uint16_t)(l->base + 3 + k) | colour;
            }
        } else
            for (int j = 0; j <= l->w; j++) {
                int x = (x0 + j) % TG_COLS;
                top[x] = (uint16_t)(l->base + j) | colour;
                bot[x] = (uint16_t)(l->base + l->w + 1 + j) | colour;
            }
    }
}

void lanes_draw(unsigned t)
{
    for (int k = 0; k < LANES; k++) {
        struct lane *l = &lanes[k];
        int x = lane_x(l, t), c = x >> 3, s = x & 7, f = lane_frame(l, t);
        if (s != l->shown_s || f != l->shown_frame)
            define(l, s, f);
        if (c != l->shown_c || (s == 0) != (l->shown_s == 0))
            cells(l, c, s);
        l->shown_c = c;
        l->shown_s = s;
        l->shown_frame = f;
    }
}

/* ---------------------------------------------------------------- what is where */

int slot_row(int slot)
{
    return slot == 0 ? ROW_PAVE : slot < SLOT_BANK ? ROW_ROAD + 2 * (SLOT_BANK - 1 - slot) :
           slot == SLOT_BANK ? ROW_BANK : slot < SLOT_DOCKS ? ROW_RIVER + 2 * (SLOT_DOCKS - 1 - slot) :
           ROW_DOCKS;
}

struct lane *slot_lane(int slot)
{
    if (slot >= 1 && slot < SLOT_BANK)
        return &lanes[8 - slot];
    if (slot > SLOT_BANK && slot < SLOT_DOCKS)
        return &lanes[9 - slot];
    return 0;
}

static int span_of(const struct lane *l)        /* a thing's dots */
{
    return 8 * (l->length ? l->length : l->w);
}

/* Do dots a..a+n-1 and b..b+m-1 of the ring meet? */
static int meet(int a, int n, int b, int m)
{
    int d = (a - b) % RING;
    if (d < 0)
        d += RING;
    return d < m || RING - d < n;
}

/* A thing (but its outer dot each side) in dots x0..x1-1 at frame t */
int lane_hits(const struct lane *l, unsigned t, int x0, int x1)
{
    int lx = lane_x(l, t), w = span_of(l);
    for (int i = 0; i < l->n; i++)
        if (meet(x0, x1 - x0, 8 * l->at[i] + lx + 1, w - 2))
            return 1;
    return 0;
}

/* Something to stand on at dot x (turtles not under) */
int lane_carries(const struct lane *l, unsigned t, int x)
{
    return lane_frame(l, t) != 2 && lane_hits(l, t, x, x + 1);
}

int lane_step(const struct lane *l, unsigned t)
{
    int d = lane_x(l, t) - lane_x(l, t - 1);
    return d > RING / 2 ? d - RING : d < -RING / 2 ? d + RING : d;
}

/* ---------------------------------------------------------------- the rest */

const unsigned char bay_x[BAYS] = { 3, 11, 19, 27, 35 };
unsigned char bay_full[BAYS];

void bays_draw(void)
{
    for (int i = 0; i < BAYS; i++) {
        tg_fill(bay_x[i], ROW_DOCKS, 2, 2, ' ' | TG_COLOUR(15, 1) << 8);
        if (bay_full[i]) {
            TG_CELL(bay_x[i], ROW_DOCKS) = CELL_HOME_T;
            TG_CELL(bay_x[i], ROW_DOCKS + 1) = CELL_HOME_B;
        }
    }
}

void scene_draw(void)
{
    tg_fill(0, ROW_DOCKS, TG_COLS, 2, CELL_HEDGE);
    bays_draw();
    tg_fill(0, ROW_BANK, TG_COLS, 2, CELL_GRASS);
    tg_fill(0, ROW_PAVE, TG_COLS, 2, CELL_PAVE);
    tg_fill(0, ROW_GROUND, TG_COLS, TG_ROWS - ROW_GROUND, CELL_GRASS);
}

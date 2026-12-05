/* hiker.c - Crosstide: the hiker hops from slot to slot (a lane, the bank,
   the pavement, the docks), rides what floats, and dies on the road, in the
   water, off the edge, in the hedge, or out of time */
#include "game.h"

struct hiker hiker;
unsigned deaths[5];
unsigned events;

#define START_X 152             /* the middle of the pavement */
#define INK 14                  /* the hiker's colour */

void hiker_start(void)
{
    hiker.slot = 0;
    hiker.x = START_X;
    hiker.alive = 1;
    hiker.wait = HOP_FRAMES;
    hiker.best = 0;
    hiker.home = 0;
    hiker.step = 0;
    hiker.hidden = 0;
}

void hiker_die(int cause)
{
    if (hiker.alive) {
        hiker.alive = 0;
        hiker.cause = cause;
        deaths[cause]++;
        events |= cause == DIE_WATER || cause == DIE_EDGE ? EV_SPLASH : EV_SQUASH;
    }
}

/* At the docks: into an empty bay, or the hedge */
static void docks(void)
{
    int mid = hiker.x + 4;
    for (int i = 0; i < BAYS; i++)
        if (mid >= 8 * bay_x[i] && mid < 8 * bay_x[i] + 16 && !bay_full[i]) {
            bay_full[i] = 1;
            hiker.home = 1;
            events |= EV_HOME;
            return;
        }
    hiker_die(DIE_HEDGE);
}

/* Where it is now: is it whole? */
static void check(unsigned t)
{
    struct lane *l = slot_lane(hiker.slot);
    if (!l)
        return;
    if (hiker.slot < SLOT_BANK) {
        if (lane_hits(l, t, hiker.x + 2, hiker.x + 6))
            hiker_die(DIE_ROAD);
    } else if (!lane_carries(l, t, hiker.x + 4))
        hiker_die(DIE_WATER);
}

void hiker_frame(unsigned t, int move)
{
    if (!hiker.alive || hiker.home)
        return;
    struct lane *l = slot_lane(hiker.slot);
    if (l && hiker.slot > SLOT_BANK) {              /* carried by the river */
        hiker.x += lane_step(l, t);
        if (hiker.x < 0 || hiker.x > 312) {
            hiker.x = hiker.x < 0 ? 0 : 312;        /* (drawn at the edge) */
            hiker_die(DIE_EDGE);
            return;
        }
    }
    if (hiker.wait)
        hiker.wait--;
    else if (move != STILL) {
        int slot = hiker.slot, x = hiker.x;
        if (move == UP)
            slot++;
        else if (move == DOWN)
            slot--;
        else
            x += move == RIGHT ? 8 : -8;
        if (slot >= 0 && slot <= SLOT_DOCKS && x >= 0 && x <= 312) {
            hiker.slot = slot;
            hiker.x = x;
            hiker.wait = HOP_FRAMES;
            hiker.step ^= 1;
            events |= EV_HOP;
            if (slot > hiker.best) {
                hiker.best = slot;
                score += 10;
            }
            if (slot == SLOT_DOCKS) {
                docks();
                return;
            }
        }
    }
    check(t);
}

/* ---------------------------------------------------------------- drawing */

static uint16_t under[4];       /* the cells it covers, as they were */
static int under_col = -1, under_row;

void hiker_undraw(void)
{
    if (under_col < 0)
        return;
    TG_CELL(under_col, under_row) = under[0];
    TG_CELL(under_col, under_row + 1) = under[2];
    if (under_col + 1 < TG_COLS) {
        TG_CELL(under_col + 1, under_row) = under[1];
        TG_CELL(under_col + 1, under_row + 1) = under[3];
    }
    under_col = -1;
}

/* Its two columns of two rows: the hiker shifted by its dot, in its ink, on
   the paper under it (on what floats, the colour of what it rides) */
void hiker_draw(void)
{
    if (hiker.hidden)
        return;
    int c = hiker.x >> 3, s = hiker.x & 7, row = slot_row(hiker.slot);
    int wet = !hiker.alive && (hiker.cause == DIE_WATER || hiker.cause == DIE_EDGE);
    const unsigned char *b = wet ? BITS_RIPPLE : !hiker.alive ? BITS_SPLAT
                           : hiker.step ? BITS_HIKER2 : BITS_HIKER;
    struct lane *l = slot_lane(hiker.slot);
    under_col = c;
    under_row = row;
    under[0] = TG_CELL(c, row);
    under[2] = TG_CELL(c, row + 1);
    if (c + 1 < TG_COLS) {
        under[1] = TG_CELL(c + 1, row);
        under[3] = TG_CELL(c + 1, row + 1);
    }
    int paper = l && hiker.slot > SLOT_BANK ? l->ink : (under[0] >> 12) & 15;
    if (wet)
        paper = 1;                                  /* (the water) */
    VGA_UADR = (CHAR_HIKER - 0300) * 8;
    for (int h = 0; h < 2; h++)
        for (int j = 0; j < 2; j++)
            for (int y = 0; y < 8; y++) {
                unsigned v = b[h * 8 + y];
                VGA_UDAT = j ? (v << (8 - s)) & 0377 : v >> s;
            }
    uint16_t colour = (uint16_t)(INK << 8 | paper << 12);
    TG_CELL(c, row) = (uint16_t)CHAR_HIKER | colour;
    TG_CELL(c, row + 1) = (uint16_t)(CHAR_HIKER + 2) | colour;
    if (c + 1 < TG_COLS && s) {
        TG_CELL(c + 1, row) = (uint16_t)(CHAR_HIKER + 1) | colour;
        TG_CELL(c + 1, row + 1) = (uint16_t)(CHAR_HIKER + 3) | colour;
    }
}

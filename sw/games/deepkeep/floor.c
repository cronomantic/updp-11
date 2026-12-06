/* floor.c - Deepkeep: a floor from its depth (rooms in a 3 x 3 grid of
 * sectors, joined by corridors in L, a door where a corridor crosses a wall,
 * the stairs down in the room furthest from the start); what the hero sees;
 * the map drawn, lit or remembered.
 */
#include "game.h"

unsigned char map[MAP_H][MAP_W];
unsigned char sight[MAP_H][MAP_W];
struct room rooms[ROOMS];
int nrooms;
int start_x, start_y;

static uint16_t shown[MAP_H][MAP_W];

static int rnd_in(int lo, int hi)
{
    return lo + (int)(tg_rnd() % (unsigned)(hi - lo + 1));
}

int walkable(int x, int y)
{
    if (x < 0 || y < 0 || x >= MAP_W || y >= MAP_H)
        return 0;
    int t = map[y][x];
    return t == T_FLOOR || t == T_CORR || t == T_DOOR || t == T_STAIRS;
}

int room_of(int x, int y)
{
    for (int i = 0; i < nrooms; i++)
        if (x >= rooms[i].x0 && x <= rooms[i].x1 && y >= rooms[i].y0 && y <= rooms[i].y1)
            return i;
    return -1;
}

/* ---------------------------------------------------------------- making */

static void dig(int x, int y)           /* a corridor's cell */
{
    unsigned char *c = &map[y][x];
    if (*c == T_ROCK)
        *c = T_CORR;
    else if (*c == T_WALL)
        *c = T_DOOR;
}

/* The L from (x0, y0) to (x1, y1) by its corner (cx, cy): dug, or (cost)
   the wall cells it would cross (along a wall: many doors in a row) */
static int path(int x0, int y0, int x1, int y1, int cx, int cy, int cost)
{
    int walls = 0;
#define STEP(x, y) do { if (cost) walls += map[y][x] == T_WALL; else dig(x, y); } while (0)
    for (int x = x0; x != cx; x += cx > x0 ? 1 : -1)
        STEP(x, y0);
    for (int y = y0; y != cy; y += cy > y0 ? 1 : -1)
        STEP(x0, y);
    for (int x = cx; x != x1; x += x1 > cx ? 1 : -1)
        STEP(x, cy);
    for (int y = cy; y != y1; y += y1 > cy ? 1 : -1)
        STEP(cx, y);
    STEP(cx, cy);
#undef STEP
    return walls;
}

/* From the middle of a to the middle of b, by the L that crosses fewer walls */
static void corridor(const struct room *a, const struct room *b)
{
    int x0 = (a->x0 + a->x1) / 2, y0 = (a->y0 + a->y1) / 2;
    int x1 = (b->x0 + b->x1) / 2, y1 = (b->y0 + b->y1) / 2;
    int across = path(x0, y0, x1, y1, x1, y0, 1), down = path(x0, y0, x1, y1, x0, y1, 1);
    if (across < down || (across == down && (tg_rnd() & 1)))
        path(x0, y0, x1, y1, x1, y0, 0);
    else
        path(x0, y0, x1, y1, x0, y1, 0);
}

/* The sectors in a snake, so that each joins the next */
static const unsigned char snake[ROOMS] = { 0, 1, 2, 5, 4, 3, 6, 7, 8 };

void floor_make(int depth, unsigned game)
{
    static const unsigned char sx[4] = { 0, 13, 26, 40 }, sy[4] = { 0, 9, 18, 27 };
    signed char in[ROOMS];              /* the room in each sector, or -1 */

    tg_seed(0xD33Fu + (unsigned)depth * 0x2A7u + game * 0x1C3u);
    for (int y = 0; y < MAP_H; y++)
        for (int x = 0; x < MAP_W; x++) {
            map[y][x] = T_ROCK;
            sight[y][x] = 0;
        }
    int want = 0;
    for (int s = 0; s < ROOMS; s++)
        want += in[s] = (tg_rnd() % 5u) != 0;      /* four in five */
    for (int s = 0; want < 5; s = (s + 4) % ROOMS)  /* five at least */
        if (!in[s]) {
            in[s] = 1;
            want++;
        }
    nrooms = 0;
    for (int k = 0; k < ROOMS; k++) {
        int s = snake[k];
        if (!in[s]) {
            in[s] = -1;
            continue;
        }
        int x0 = sx[s % 3], x1 = sx[s % 3 + 1], y0 = sy[s / 3], y1 = sy[s / 3 + 1];
        int w = rnd_in(3, x1 - x0 - 4), h = rnd_in(2, y1 - y0 - 4);    /* inside */
        struct room *r = &rooms[nrooms];
        r->x0 = rnd_in(x0 + 1, x1 - w - 3);
        r->y0 = rnd_in(y0 + 1, y1 - h - 3);
        r->x1 = r->x0 + w + 1;
        r->y1 = r->y0 + h + 1;
        for (int y = r->y0; y <= r->y1; y++)
            for (int x = r->x0; x <= r->x1; x++)
                map[y][x] = x == r->x0 || x == r->x1 || y == r->y0 || y == r->y1 ? T_WALL : T_FLOOR;
        in[s] = (signed char)nrooms++;
    }
    for (int i = 0; i + 1 < nrooms; i++)            /* each to the next */
        corridor(&rooms[i], &rooms[i + 1]);
    for (int n = 0; n < 2; n++) {                   /* and a couple more */
        int a = rnd_in(0, nrooms - 1), b = rnd_in(0, nrooms - 1);
        if (a != b)
            corridor(&rooms[a], &rooms[b]);
    }

    /* the start in the first room, the stairs in the room furthest away by foot */
    start_x = (rooms[0].x0 + rooms[0].x1) / 2;
    start_y = (rooms[0].y0 + rooms[0].y1) / 2;
    static unsigned char dist[MAP_H][MAP_W];
    static short queue[MAP_W * MAP_H];
    for (int y = 0; y < MAP_H; y++)
        for (int x = 0; x < MAP_W; x++)
            dist[y][x] = 255;
    int head = 0, tail = 0, far = 0;
    dist[start_y][start_x] = 0;
    queue[tail++] = (short)(start_y * MAP_W + start_x);
    while (head < tail) {
        int p = queue[head++], x = p % MAP_W, y = p / MAP_W;
        static const signed char dx[4] = { 1, -1, 0, 0 }, dy[4] = { 0, 0, 1, -1 };
        for (int d = 0; d < 4; d++) {
            int nx = x + dx[d], ny = y + dy[d];
            if (walkable(nx, ny) && dist[ny][nx] == 255) {
                dist[ny][nx] = (unsigned char)(dist[y][x] + 1 < 254 ? dist[y][x] + 1 : 254);
                queue[tail++] = (short)(ny * MAP_W + nx);
            }
        }
    }
    for (int i = 1; i < nrooms; i++) {
        const struct room *r = &rooms[i], *f = &rooms[far];
        if (dist[(r->y0 + r->y1) / 2][(r->x0 + r->x1) / 2] >
            dist[(f->y0 + f->y1) / 2][(f->x0 + f->x1) / 2] || far == 0)
            far = i;
    }
    const struct room *f = &rooms[far];
    map[rnd_in(f->y0 + 1, f->y1 - 1)][rnd_in(f->x0 + 1, f->x1 - 1)] = T_STAIRS;
    map_redraw();
}

/* ---------------------------------------------------------------- seeing */

void fog_update(int hx, int hy)
{
    for (int y = 0; y < MAP_H; y++)
        for (int x = 0; x < MAP_W; x++)
            sight[y][x] &= ~LIT;
    int r = room_of(hx, hy);
    if (r >= 0 && map[hy][hx] != T_DOOR) {          /* in a room: all of it */
        const struct room *m = &rooms[r];
        for (int y = m->y0; y <= m->y1; y++)
            for (int x = m->x0; x <= m->x1; x++)
                sight[y][x] |= LIT | SEEN;
    }
    for (int y = hy - 1; y <= hy + 1; y++)          /* and round it */
        for (int x = hx - 1; x <= hx + 1; x++)
            if (x >= 0 && y >= 0 && x < MAP_W && y < MAP_H)
                sight[y][x] |= LIT | SEEN;
}

void fog_clear_all(int lit)
{
    for (int y = 0; y < MAP_H; y++)
        for (int x = 0; x < MAP_W; x++)
            sight[y][x] = (unsigned char)(SEEN | (lit ? LIT : 0));
}

/* ---------------------------------------------------------------- drawing */

static const unsigned char tile_char[6] = {
    ' ', CH_WALL, CH_FLOOR, CH_CORR, CH_DOOR, CH_STAIRS
};
static const unsigned char tile_ink[6] = { 0, 7, 6, 6, 6, 14 };

static uint16_t look(int x, int y)
{
    unsigned s = sight[y][x];
    int t = map[y][x];
    if (!(s & SEEN) || t == T_ROCK)
        return ' ';
    if (s & LIT) {
        uint16_t thing = thing_at(x, y);
        if (thing)
            return thing;
        return (uint16_t)(tile_char[t] | tile_ink[t] << 8);
    }
    return (uint16_t)(tile_char[t] | 8 << 8);       /* remembered: dark grey */
}

void map_redraw(void)
{
    for (int y = 0; y < MAP_H; y++)
        for (int x = 0; x < MAP_W; x++)
            shown[y][x] = 0xFFFF;
}

void map_draw(void)
{
    for (int y = 0; y < MAP_H; y++) {
        volatile uint16_t *p = &TG_CELL(0, MAP_ROW + y);
        for (int x = 0; x < MAP_W; x++) {
            uint16_t w = look(x, y);
            if (shown[y][x] != w)
                p[x] = shown[y][x] = w;
        }
    }
}

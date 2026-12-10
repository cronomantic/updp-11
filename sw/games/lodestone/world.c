/* world.c - Lodestone: the world in the extra memory.
 *
 * 512 x 512 map entries of 16 bits, 512 KB, at the top of the free memory
 * above the RAM disk (as Reel, docs/reel.md): with --exec past 4 MB. The
 * program reads and writes it through page 5 (120000-137777), mapped for a
 * moment on the 8 KB frame an entry falls in; each frame the GPU takes the
 * part in view, a row at a time, by DMA from those physical addresses into
 * a small map in the VRAM, and draws it with TILEMAP. So the CPU never
 * copies the world to the screen: it only says where the rows are.
 */
#include <updp11.h>
#include "game.h"

long world_base;
extern char prog_end[] __asm__("__end");        /* the program's end (ld11) */
static uint16_t own_par5, own_mapx5;

#define PAGE5 ((volatile uint16_t *)0120000)
#define ROW_BYTES (WORLD * 2L)

static void win(long a)
{
    unsigned n = (unsigned)(a >> 13);
    KISAR5 = n << 7;
#ifdef MAPX5
    MAPX5 = n >> 9;
#endif
}

static void win_off(void)
{
    KISAR5 = own_par5;
#ifdef MAPX5
    MAPX5 = own_mapx5;
#endif
}

static long entry(int x, int y)
{
    return world_base + (long)y * ROW_BYTES + 2L * x;
}

int map_get(int x, int y)
{
    long a = entry(x, y);
    win(a);
    int t = PAGE5[((unsigned)a & 017777) >> 1];
    win_off();
    return t;
}

void map_set(int x, int y, int tile)
{
    long a = entry(x, y);
    win(a);
    PAGE5[((unsigned)a & 017777) >> 1] = (uint16_t)tile;
    win_off();
}

/* n entries of a row (they never cross the row's end: the rows are 1 KB, the
   frames 8 KB, so a run in a row is in one frame) */
void map_row(int x, int y, int n, uint16_t *to)
{
    long a = entry(x, y);
    win(a);
    volatile uint16_t *p = PAGE5 + (((unsigned)a & 017777) >> 1);
    while (n--)
        *to++ = *p++;
    win_off();
}

int passable(int tile)
{
    return tile != TILE_ROCK && tile != TILE_ROCK2 && tile != TILE_EDGE;
}

/* ---------------------------------------------------------------- the making */

#define COARSE 16               /* the noise's lattice: a value every 16 tiles */
#define CN (WORLD / COARSE + 1)
static unsigned char lattice[CN][CN];
static uint16_t row[WORLD];

/* The world from a seed: a smooth noise (the lattice's values, eased between
   them) makes rock fields and dunes; ore lies more often by the rock; cans of
   fuel on the open sand; an edge of rock all round; the middle clear for the
   landing. Every 32nd row and column has no rock (old roads): no field of rock
   shuts the landing in. 0 if the free memory has no room for it, -1 if the program itself
   reaches page 5. */
int world_make(unsigned seed)
{
    static int set;
    if (!set) {
        if ((unsigned)prog_end > 0120000)
            return -1;                          /* (page 5 is the program's own) */
        own_par5 = KISAR5;
#ifdef MAPX5
        own_mapx5 = MAPX5;
#endif
        long top = 7L * 8192 + (long)rd_top * 512;
        long room = (long)xm_free() * 512;
        long need = (WORLD + 1) * ROW_BYTES;    /* (a row more: the window reads past) */
        if (room < need + 8192)
            return 0;
        world_base = (top - need) & ~017777L;
        set = 1;
    }
    tg_seed(seed);
    for (int j = 0; j < CN; j++)
        for (int i = 0; i < CN; i++)
            lattice[j][i] = (unsigned char)tg_rnd();
    for (int y = 0; y <= WORLD; y++) {
        int cy = y / COARSE, fy = y % COARSE;
        for (int cx = 0; cx < WORLD / COARSE; cx++) {
            /* the values at the cell's left and right edges, at this row */
            int l = (lattice[cy][cx] * (COARSE - fy) + lattice[cy + 1 < CN ? cy + 1 : cy][cx] * fy) / COARSE;
            int r = (lattice[cy][cx + 1] * (COARSE - fy) + lattice[cy + 1 < CN ? cy + 1 : cy][cx + 1] * fy) / COARSE;
            int v = l * COARSE, dv = r - l;
            for (int fx = 0; fx < COARSE; fx++, v += dv) {
                int x = cx * COARSE + fx, h = v / COARSE;
                unsigned rnd = tg_rnd();
                int t;
                if (h > 172 && x % 32 && y % 32)       /* (the old roads: no rock) */
                    t = rnd & 1 ? TILE_ROCK : TILE_ROCK2;
                else if (h > 140)
                    t = rnd % 14 == 0 ? TILE_ORE : TILE_DUNE;
                else if (rnd % 70 == 0)
                    t = TILE_ORE;
                else if (rnd % 260 == 1)
                    t = TILE_FUEL;
                else
                    t = rnd & 8 ? TILE_SAND : TILE_SAND2;
                int dx = x - WORLD / 2, dy = y - WORLD / 2;
                if (dx * dx + dy * dy < 16)
                    t = TILE_SAND;
                if (x == 0 || y == 0 || x == WORLD - 1 || y >= WORLD - 1)
                    t = TILE_EDGE;
                row[x] = (uint16_t)t;
            }
        }
        /* the row to the extra memory: through page 5, one frame or two */
        long a = world_base + (long)y * ROW_BYTES;
        win(a);
        volatile uint16_t *p = PAGE5 + (((unsigned)a & 017777) >> 1);
        for (int x = 0; x < WORLD; x++)
            *p++ = row[x];
        win_off();
    }
    return 1;
}

/* ---------------------------------------------------------------- the drawing */

/* The view from the camera's pixel (cam_x, cam_y) on the page at page_x:
   the window's rows by DMA, then one TILEMAP */
void world_draw(int page_x, int cam_x, int cam_y)
{
    int tx = cam_x / TILE, ty = cam_y / TILE;
    for (int r = 0; r < WIN_H; r++) {
        long a = entry(tx, ty + r);
        CMD(GC_DMAIN);
        CMD((unsigned)a);
        CMD((unsigned)(a >> 16));
        CMD(WIN_X);
        CMD(WIN_Y + r);
        CMD(WIN_W * 2);
        CMD(1);
    }
    gpu_tilemap(WIN_X, WIN_Y, ART_SHEET_X, ART_SHEET_Y, page_x, VIEW_Y, SCR_W, VIEW_H,
                cam_x % TILE, cam_y % TILE);
}

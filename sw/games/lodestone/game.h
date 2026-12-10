/* game.h - Lodestone: what its files share */
#ifndef GAME_H
#define GAME_H

#include "textgame.h"
#include "gpu.h"
#include "art.h"

#ifndef GC_DMAIN
#define GC_DMAIN 8              /* (docs/gpu.md section 6) */
#endif

/* The screen: 320 x 240, two pages at (0, 0) and (320, 0) of the VRAM; the
   world drawn below the scoreboard's row of text (8 pixels) */
#define SCR_W 320
#define SCR_H 240
#define VIEW_Y 8
#define VIEW_H (SCR_H - VIEW_Y)

/* The world: WORLD x WORLD tiles of 8 x 8, a 16-bit map entry each (the
   tile's number), in the extra memory: 512 KB, far past what the CPU sees.
   The program reaches it through page 5 (world.c); the GPU, by DMA. */
#define WORLD 512
#define TILE 8
extern long world_base;         /* its physical address */

int map_get(int x, int y);
void map_set(int x, int y, int tile);
void map_row(int x, int y, int n, uint16_t *to);       /* n entries from (x, y) */
int world_make(unsigned seed);  /* 0: no room for it; -1: the program in page 5 */
int passable(int tile);

/* The window: the part of the map in view, DMA'd to the VRAM each frame */
#define WIN_X 1024
#define WIN_Y 600
#define WIN_W (SCR_W / TILE + 1)
#define WIN_H (VIEW_H / TILE + 1)
void world_draw(int page_x, int cam_x, int cam_y);

/* The rover */
enum { UP, RIGHT, DOWN, LEFT };
extern const signed char dir_x[4], dir_y[4];
struct rover {
    int x, y;                   /* its tile */
    int dir;
    int step;                   /* pixels gone towards the next tile (0: on x, y) */
    int moving;
    int fuel;
};
extern struct rover rover;

/* The game */
extern unsigned long score;
extern int ore;                 /* picked up */
extern int cans;                /* fuel cans picked up */
extern unsigned games;

/* The autopilot (pilot.c): the way to go from the rover's tile, or -1 to wait */
int pilot(void);
void pilot_reset(void);

#endif

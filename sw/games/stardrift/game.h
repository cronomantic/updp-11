/* game.h - Stardrift: what the parts share */
#ifndef GAME_H
#define GAME_H

#include "gpu.h"
#include "art.h"

/* The VRAM (2048 x 1024, docs/gpu.md section 1):
 *   (0, 0)     pages 0 and 1, 320 x 240 each, one under the other: one is
 *              drawn while the other is shown
 *   (320, 0)   the far stars, 640 x 240: twice the same 320 columns, so that
 *              any 320 of them are a whole screen
 *   (1024, 0)  the sheet of tiles and sprites (art.txt, ART_SHEET_X/Y)
 *   (1280, 0)  the terrain's map: 128 columns of 30 entries (TERR_COLS twice)
 *   rows 960-1023: the sounds' samples (docs/audio.md) */
#define SCR_W     320
#define SCR_H     240
#define STARS_X   320
#define MAP_X     1280
#define MAP_Y     0

/* The terrain: columns of 8 pixels, TERR_COLS in a ring; the ceiling and the
 * ground are 1 to TERR_MAX tiles high */
#define TERR_COLS 64
#define TERR_ROWS 30
#define TERR_MAX  7

void terrain_init(void);
void terrain_scroll(int px);
void terrain_draw(int py);

unsigned rnd(void);

#endif

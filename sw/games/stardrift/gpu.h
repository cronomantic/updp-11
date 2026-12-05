/* gpu.h - Stardrift: the GPU's commands, written straight to its queue
 * (docs/gpu.md section 5), and the text layer over the picture.
 */
#ifndef GPU_H
#define GPU_H

#include <updp11.h>

/* The blitter's command codes and options (the header word: code in 7-0) */
#define GC_CLIP    1
#define GC_FILL    2
#define GC_BLIT    3
#define GC_LINE    4
#define GC_PSET    5
#define GC_TILEMAP 6
#define GC_WRITE   7
#define GC_SHOW    10
#define GC_WAITVBL 11
#define GC_FENCE   12

#define BL_TRANS   0400         /* BLIT: colour 0 transparent */
#define BL_HFLIP   01000        /* BLIT: flipped left to right */
#define BL_VFLIP   02000        /* BLIT: flipped top to bottom */
#define TM_16      0400         /* TILEMAP: tiles of 16 x 16 */

/* A map entry (TILEMAP): the tile, its flips, colour 0 transparent */
#define TE_HFLIP   02000
#define TE_VFLIP   04000
#define TE_TRANS   010000

#define CMD(w) (GPU_CMD = (uint16_t)(w))

void gpu_clip(int x0, int y0, int x1, int y1);
void gpu_fill(int x, int y, int w, int h, int colour);
void gpu_blit(int sx, int sy, int dx, int dy, int w, int h, int opt);
void gpu_tilemap(int mx, int my, int sx, int sy, int dx, int dy, int w, int h,
                 int ox, int oy);
void gpu_pset(int x, int y, int colour);
void gpu_write(int x, int y, int w, int h, const uint16_t *data);
void gpu_show(int x, int y);
void gpu_waitvbl(void);
void gpu_fence(unsigned label);
void gpu_wait(unsigned label);
void gpu_palette(int first, const uint16_t *rgb, int n);

/* The text over the picture: 40 x 30 cells; colour = the ink (0-15), on a
 * background of colour 0, which the picture shows through */
void text_at(int col, int row, const char *s, int colour);
void text_clear(void);

#endif

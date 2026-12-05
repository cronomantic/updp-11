/* gpu.c - Stardrift: the GPU's commands (docs/gpu.md section 5). Each one is
 * its header and parameters written to CMD: the queue holds 1024 words, and
 * when it is full the write waits, so the CPU never gets far ahead.
 */
#include "gpu.h"

void gpu_clip(int x0, int y0, int x1, int y1)
{
    CMD(GC_CLIP);
    CMD(x0);
    CMD(y0);
    CMD(x1);
    CMD(y1);
}

void gpu_fill(int x, int y, int w, int h, int colour)
{
    CMD(GC_FILL);
    CMD(x);
    CMD(y);
    CMD(w);
    CMD(h);
    CMD(colour);
}

void gpu_blit(int sx, int sy, int dx, int dy, int w, int h, int opt)
{
    CMD(GC_BLIT | opt);
    CMD(sx);
    CMD(sy);
    CMD(dx);
    CMD(dy);
    CMD(w);
    CMD(h);
}

/* The map at (mx, my) of the VRAM, tiles of 8 x 8 from the sheet at
 * (sx, sy), into the w x h rectangle at (dx, dy), from the map's pixel
 * (ox, oy) */
void gpu_tilemap(int mx, int my, int sx, int sy, int dx, int dy, int w, int h,
                 int ox, int oy)
{
    CMD(GC_TILEMAP);
    CMD(mx);
    CMD(my);
    CMD(sx);
    CMD(sy);
    CMD(dx);
    CMD(dy);
    CMD(w);
    CMD(h);
    CMD(ox);
    CMD(oy);
}

void gpu_pset(int x, int y, int colour)
{
    CMD(GC_PSET);
    CMD(x);
    CMD(y);
    CMD(colour);
}

/* w x h bytes to (x, y): each row from a word, two bytes a word */
void gpu_write(int x, int y, int w, int h, const uint16_t *data)
{
    unsigned n = (unsigned)(w + 1) / 2 * h;
    CMD(GC_WRITE);
    CMD(x);
    CMD(y);
    CMD(w);
    CMD(h);
    while (n--)
        CMD(*data++);
}

void gpu_show(int x, int y)
{
    CMD(GC_SHOW);
    CMD(x);
    CMD(y);
}

void gpu_waitvbl(void)
{
    CMD(GC_WAITVBL);
}

void gpu_fence(unsigned label)
{
    CMD(GC_FENCE);
    CMD(label);
}

/* Waits until the blitter has reached the FENCE with that label (or a later
 * one: labels count up, and may wrap) */
void gpu_wait(unsigned label)
{
    while ((int)(GPU_FENCE - label) < 0)
        ;
}

void gpu_palette(int first, const uint16_t *rgb, int n)
{
    GPU_PALIDX = first;
    while (n--)
        GPU_PALDAT = *rgb++;
}

void text_at(int col, int row, const char *s, int colour)
{
    volatile uint16_t *cell = &VGA_SCREEN + row * VGA_COLS + col;
    while (*s)
        *cell++ = (uint8_t)*s++ | colour << 8;
}

void text_clear(void)
{
    volatile uint16_t *cell = &VGA_SCREEN;
    for (int n = VGA_COLS * VGA_ROWS; n--; )
        *cell++ = ' ';
}

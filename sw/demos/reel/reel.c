/* reel.c - Reel: a film in the extra memory, played by the GPU's DMA
 * (docs/reel.md). For the boards with a GPU: the Tang Nano 20K and the Tang
 * Primer 20K.
 *
 * The program builds a reel of frames (a rotozoom of a pattern, 160 x 120
 * bytes each, 64 of them: 1200 KB) in the free memory above the RAM disk,
 * far past the 64 KB the CPU sees: each row goes there through page 5,
 * mapped on the 8 KB frame it falls in. Then it checks the reel (every
 * frame's sum read back through the mapping, and words of it through
 * libsys's banks), checks the DMA (a frame to the VRAM and back to the RAM,
 * by DMAIN and DMAOUT), and plays it: each frame goes from the RAM to the
 * screen by one DMAIN, the CPU only telling the GPU where it is.
 */
#include <updp11.h>
#include "textgame.h"

#define FW 160                  /* a frame: FW x FH bytes, one a pixel */
#define FH 120
#define FSIZE ((long)FW * FH)
#ifndef REEL
#define REEL 64                 /* the frames wanted */
#endif
#define MOVIE_X 80              /* the film on the screen */
#define MOVIE_Y 48
#define PAGE_W 320              /* the two pages: (0, 0) and (320, 0) */
#define SCRATCH_Y 512           /* the VRAM's place for the DMA's check */
#define STRIP_Y 184             /* the reel's map on the screen */
#define STEP 2                  /* screen frames a film frame (30 a second) */

/* the GPU's commands (docs/gpu.md section 5) */
#define CMD(w) (GPU_CMD = (uint16_t)(w))
enum { GC_CLIP = 1, GC_FILL, GC_BLIT, GC_LINE, GC_PSET, GC_TILEMAP, GC_WRITE,
       GC_DMAIN, GC_DMAOUT, GC_SHOW, GC_WAITVBL, GC_FENCE };

/* the colours: 0-15 the text's; 16-31 the screen's; 32-95 the film's, which
   go round */
#define C_BACK 16
#define C_FRAME 17
#define C_SLOT 18
#define C_NOW 19
#define C_BAR 20
#define FILM 32

static unsigned char tex[64 * 64];      /* the pattern, 64 x 64 */
static unsigned char row[FW];
static uint16_t sums[REEL];
static int frames;                      /* in the reel */
static long base;                       /* its physical address */
static long spare;                      /* a frame's room after it (the DMA's check) */
static uint16_t own_par5, own_mapx5;    /* page 5's own frame */
static int bad_mem, bad_dma;
static unsigned fence;

/* ---------------------------------------------------------------- the mapping */

/* The 8 KB frame n on page 5 (120000-137777): its number in KISAR5's bits
   15-7, and from frame 512 (4 MB) on, its bits 22 and up in MAPX5 */
static void win(unsigned n)
{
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

#define PAGE5 ((unsigned char *)0120000)

/* n bytes from s to the physical address a */
static void xput(long a, const unsigned char *s, unsigned n)
{
    while (n) {
        unsigned off = (unsigned)a & 017777, k = 020000 - off;
        if (k > n)
            k = n;
        win((unsigned)(a >> 13));
        unsigned char *d = PAGE5 + off;
        for (unsigned i = k; i--; )
            *d++ = *s++;
        a += k;
        n -= k;
    }
    win_off();
}

/* the sum of n bytes from the physical address a */
static uint16_t xsum(long a, long n)
{
    uint16_t sum = 0;
    while (n) {
        unsigned off = (unsigned)a & 017777, k = 020000 - off;
        if (k > n)
            k = (unsigned)n;
        win((unsigned)(a >> 13));
        const unsigned char *p = PAGE5 + off;
        for (unsigned i = k; i--; )
            sum += *p++;
        a += k;
        n -= k;
    }
    win_off();
    return sum;
}

/* ---------------------------------------------------------------- the GPU */

static void gpu_fill(int x, int y, int w, int h, int colour)
{
    CMD(GC_FILL);
    CMD(x);
    CMD(y);
    CMD(w);
    CMD(h);
    CMD(colour);
}

/* bytes of the RAM from the physical address a to (x, y) of the VRAM, or
   back (DMAOUT) */
static void gpu_dma(int code, long a, int x, int y, int w, int h)
{
    CMD(code);
    CMD((unsigned)a);
    CMD((unsigned)(a >> 16));
    CMD(x);
    CMD(y);
    CMD(w);
    CMD(h);
}

static void gpu_show(int x, int y)
{
    CMD(GC_SHOW);
    CMD(x);
    CMD(y);
}

/* waits until the GPU has done all it was given */
static void gpu_sync(void)
{
    CMD(GC_FENCE);
    CMD(++fence);
    while (GPU_FENCE != fence)
        ;
}

static void palette(int first, const uint16_t *rgb, int n)
{
    GPU_PALIDX = (uint16_t)first;
    while (n--)
        GPU_PALDAT = *rgb++;
}

#define RGB(r, g, b) (uint16_t)((r) << 10 | (g) << 5 | (b))

static uint16_t film_pal[64];

/* the film's 64 colours: a ring through blue, cyan, white, gold, red, purple */
static void film_colours(void)
{
    static const unsigned char keys[7][3] = {
        { 2, 2, 12 }, { 0, 18, 28 }, { 30, 31, 31 }, { 31, 24, 4 },
        { 26, 4, 2 }, { 14, 2, 18 }, { 2, 2, 12 }
    };
    for (int i = 0; i < 64; i++) {
        int k = i * 6 / 64, t = i * 6 % 64;     /* (t of 64ths between two keys) */
        int c[3];
        for (int j = 0; j < 3; j++)
            c[j] = keys[k][j] + (keys[k + 1][j] - keys[k][j]) * t / 64;
        film_pal[i] = RGB(c[0], c[1], c[2]);
    }
}

/* the film's colours turned by r */
static void film_turn(int r)
{
    GPU_PALIDX = FILM;
    for (int i = 0; i < 64; i++)
        GPU_PALDAT = film_pal[(i + r) & 63];
}

/* ---------------------------------------------------------------- the film */

static const short quarter[65] = {
    0, 6, 13, 19, 25, 31, 38, 44, 50, 56, 62, 68, 74, 80, 86, 92, 98, 104, 109, 115,
    121, 126, 132, 137, 142, 147, 152, 157, 162, 167, 172, 177, 181, 185, 190, 194,
    198, 202, 206, 209, 213, 216, 220, 223, 226, 229, 231, 234, 237, 239, 241, 243,
    245, 247, 248, 250, 251, 252, 253, 254, 255, 255, 256, 256, 256
};

/* the sine of a (256 a turn), times 256 */
static int sine(int a)
{
    a &= 255;
    if (a < 64)
        return quarter[a];
    if (a < 128)
        return quarter[128 - a];
    if (a < 192)
        return -quarter[a - 128];
    return -quarter[256 - a];
}

/* The pattern: rings in a lattice of squares, colours 0-63 */
static void pattern(void)
{
    for (int y = 0; y < 64; y++)
        for (int x = 0; x < 64; x++) {
            int dx = (x & 31) - 16, dy = (y & 31) - 16;
            int ring = (dx * dx + dy * dy) >> 4;          /* 0-32 */
            int c = (ring + ((x ^ y) >> 3)) & 31;
            if ((x >> 5 ^ y >> 5) & 1)
                c += 32;
            tex[y * 64 + x] = (unsigned char)c;
        }
}

/* Frame f of n: the pattern turned a whole turn in the reel, the zoom going
   in and out twice; u, v in 256ths of a texel */
static void frame_make(int f, int n, long at, uint16_t *sum)
{
    int a = (int)(256L * f / n);
    int zoom = 384 + sine(2 * a) / 2;           /* 256ths of a texel a pixel: 0.5-2 */
    int du = (int)((long)sine(a + 64) * zoom >> 8), dv = (int)((long)sine(a) * zoom >> 8);
    unsigned u0 = (unsigned)(32 * 256 - FW / 2 * du + FH / 2 * dv);
    unsigned v0 = (unsigned)(32 * 256 - FW / 2 * dv - FH / 2 * du);
    uint16_t s = 0;
    for (int y = 0; y < FH; y++) {
        unsigned u = u0, v = v0;
        unsigned char *p = row;
        for (int x = FW; x--; ) {
            *p++ = (unsigned char)(FILM + tex[(v >> 2 & 07700) | (u >> 8 & 077)]);
            u += (unsigned)du;
            v += (unsigned)dv;
        }
        for (int x = 0; x < FW; x++)
            s += row[x];
        xput(at, row, FW);
        at += FW;
        u0 -= (unsigned)dv;
        v0 += (unsigned)du;
    }
    *sum = s;
}

/* ---------------------------------------------------------------- the screen */

static void hex(int col, int r, long n, int digits, int colour)
{
    char s[9];
    s[digits] = 0;
    while (digits--) {
        s[digits] = "0123456789ABCDEF"[n & 15];
        n >>= 4;
    }
    tg_text(col, r, s, colour);
}

/* a page: the background, the film's frame, the strip's slots */
static void page(int px)
{
    gpu_fill(px, 0, PAGE_W, 240, C_BACK);
    gpu_fill(px + MOVIE_X - 3, MOVIE_Y - 3, FW + 6, FH + 6, C_FRAME);
    gpu_fill(px + MOVIE_X, MOVIE_Y, FW, FH, 0);
}

/* the reel's map: a slot for each frame, the one shown lit */
static void strip(int px, int now)
{
    int w = 256 / frames, x0 = px + (PAGE_W - w * frames) / 2;
    gpu_fill(x0, STRIP_Y, w * frames, 8, C_SLOT);
    for (int i = 1; i < frames; i++)
        gpu_fill(x0 + i * w, STRIP_Y, 1, 8, C_BACK);
    if (now >= 0)
        gpu_fill(x0 + now * w, STRIP_Y, w - 1, 8, C_NOW);
}

static void ok(int col, int r, int bad)
{
    tg_text(col, r, bad ? "FAILED" : "OK    ", TG_COLOUR(bad ? 12 : 10, 0));
}

/* ---------------------------------------------------------------- main */

int main(void)
{
    static const uint16_t screen_pal[5] = {
        RGB(2, 3, 8), RGB(20, 18, 8), RGB(6, 8, 16), RGB(31, 31, 31), RGB(10, 26, 10)
    };
    own_par5 = KISAR5;
#ifdef MAPX5
    own_mapx5 = MAPX5;
#endif
    kb_break = 0;
    tg_clear(' ');
    palette(C_BACK, screen_pal, 5);
    film_colours();
    film_turn(0);
    GPU_DCTL = GPU_BMP | GPU_TXT | GPU_TRN;     /* (TCOL 0: the text's black shows the picture) */
    /* the whole VRAM: the BASIC leaves CLIP on its drawing page (320 x 240), which
       would cut the second page and the DMA's check (as INIT left it, the
       emulator's --exec saw no difference) */
    CMD(GC_CLIP);
    CMD(0);
    CMD(0);
    CMD(2047);
    CMD(1023);
    page(0);
    page(PAGE_W);
    gpu_show(0, 0);
    tg_centre(1, "REEL", TG_COLOUR(14, 0));
    tg_centre(3, "A FILM IN THE EXTRA MEMORY", TG_COLOUR(15, 0));

    /* the room: the free blocks under rd_top (512 bytes each, from frame 7) */
    unsigned free = xm_free();
    long top = 7L * 8192 + (long)rd_top * 512;
    long room = (long)free * 512;
    frames = (int)(room / FSIZE) - 1;           /* (and one for the DMA's check) */
    if (frames > REEL)
        frames = REEL;
    if (frames < 2) {
        tg_centre(14, "NOT ENOUGH EXTRA MEMORY", TG_COLOUR(12, 0));
        while (!kb_break)
            ;
        kb_break = 0;
        tg_end();
        return 2;
    }
    base = (top - (long)(frames + 1) * FSIZE) & ~017777L;   /* (on an 8 KB frame) */
    spare = base + (long)frames * FSIZE;
    tg_text(2, 24, "FRAMES", TG_COLOUR(7, 0));
    tg_number(9, 24, (unsigned long)frames, 2, TG_COLOUR(15, 0));
    tg_text(12, 24, "OF 160 X 120,", TG_COLOUR(7, 0));
    tg_number(26, 24, (unsigned long)(frames * FSIZE / 1024), 4, TG_COLOUR(15, 0));
    tg_text(31, 24, "KB", TG_COLOUR(7, 0));
    tg_text(2, 25, "FROM", TG_COLOUR(7, 0));
    hex(7, 25, base, 6, TG_COLOUR(15, 0));
    tg_text(14, 25, "TO", TG_COLOUR(7, 0));
    hex(17, 25, spare - 1, 6, TG_COLOUR(15, 0));
    tg_text(24, 25, "(PHYSICAL)", TG_COLOUR(7, 0));

    /* the reel made, each frame shown as it is done */
    pattern();
    tg_text(2, 27, "MAKING FRAME", TG_COLOUR(7, 0));
    for (int f = 0; f < frames && !kb_break; f++) {
        long at = base + (long)f * FSIZE;
        tg_number(15, 27, (unsigned long)f + 1, 2, TG_COLOUR(15, 0));
        frame_make(f, frames, at, &sums[f]);
        gpu_dma(GC_DMAIN, at, MOVIE_X, MOVIE_Y, FW, FH);
        strip(0, f);
    }
    gpu_sync();

    /* the checks: every frame's sum read back through the mapping (frames that
       overlapped would have changed the earlier ones); words of each through
       libsys's banks, against the same bytes by page 5 */
    tg_fill(0, 27, TG_COLS, 1, ' ');
    tg_text(2, 27, "MEMORY", TG_COLOUR(7, 0));
    for (int f = 0; f < frames; f++) {
        long at = base + (long)f * FSIZE;
        if (xsum(at, FSIZE) != sums[f])
            bad_mem++;
        for (long o = 0; o < FSIZE; o += 4002) {        /* (even: words) */
            long a = at + o;
            unsigned char two[2];
            xm_bank((int)(a >> 16));
            unsigned w = (unsigned)xm_deek((unsigned)a);
            win((unsigned)(a >> 13));
            two[0] = PAGE5[(unsigned)a & 017777];
            two[1] = PAGE5[((unsigned)a & 017777) + 1];
            win_off();
            if (w != (unsigned)(two[0] | two[1] << 8))
                bad_mem++;
        }
    }
    xm_bank(-1);
    ok(9, 27, bad_mem);
    /* the DMA: a frame to the VRAM, back to the spare room, its sum */
    tg_text(17, 27, "DMA", TG_COLOUR(7, 0));
    for (int f = 0; f < frames; f += frames / 4 + 1) {
        gpu_dma(GC_DMAIN, base + (long)f * FSIZE, 0, SCRATCH_Y, FW, FH);
        gpu_dma(GC_DMAOUT, spare, 0, SCRATCH_Y, FW, FH);
        gpu_sync();
        if (xsum(spare, FSIZE) != sums[f])
            bad_dma++;
    }
    ok(21, 27, bad_dma);

    /* the film, round and round: each frame a DMAIN to the page not shown,
       then shown */
    tg_text(2, 28, "FRAME", TG_COLOUR(7, 0));
    tg_text(11, 28, "AT", TG_COLOUR(7, 0));
    tg_centre(29, "ESC: BACK TO THE BASIC", TG_COLOUR(7, 0));
    unsigned tick = 0, shown = 0;
    int back = PAGE_W, f = 0;
#ifdef DEBUG
    unsigned frm0 = VGA_FRM, ticks = 0;
#endif
    page(back);
    for (;;) {
        unsigned n = tg_frame();
#ifdef DEBUG
        ticks += n;
#endif
        tick += n;
        if (tick < STEP)
            continue;
        tick = 0;
        long at = base + (long)f * FSIZE;
        gpu_dma(GC_DMAIN, at, back + MOVIE_X, MOVIE_Y, FW, FH);
        strip(back, f);
        gpu_show(back, 0);
        film_turn((int)(shown / 2));
        tg_number(8, 28, (unsigned long)f + 1, 2, TG_COLOUR(15, 0));
        hex(14, 28, at, 6, TG_COLOUR(15, 0));
        back = PAGE_W - back;
        shown++;
        if (++f == frames)
            f = 0;
#ifdef DEBUG
        tg_text(24, 28, "S", TG_COLOUR(14, 0));
        tg_number(25, 28, shown, 5, TG_COLOUR(14, 0));
        tg_text(31, 28, "F", TG_COLOUR(14, 0));
        tg_number(32, 28, VGA_FRM - frm0 - ticks, 4, TG_COLOUR(14, 0));
#endif
#ifdef SHOWN
        if (shown >= SHOWN) {           /* held as it is, until Esc */
            while (!kb_break)
                ;
        }
#endif
        if (kb_break)
            break;
    }
    kb_break = 0;
    GPU_DCTL = GPU_TXT | GPU_TRN;
    tg_end();
    return bad_mem + bad_dma;
}

/* textgame.c - what the text-screen games share (textgame.h) */
#include "textgame.h"

#define VGA_UCH 01              /* VGA_CSR: codes C0-FF from the user's characters */

void tg_chars(const unsigned char *rows, int n)
{
    VGA_UADR = 0;
    for (int k = 8 * n; k--; )
        VGA_UDAT = *rows++;
    VGA_CSR |= VGA_UCH;
}

void tg_char(int code, const unsigned char *rows)
{
    VGA_UADR = (code - 0300) * 8;
    for (int k = 8; k--; )
        VGA_UDAT = *rows++;
}

void tg_end(void)
{
    VGA_CSR &= ~VGA_UCH;
    tg_clear(' ' | TG_COLOUR(15, 0) << 8);
}

static unsigned last_frm;
static int started;

unsigned tg_frame(void)
{
    unsigned now;
    if (!started) {             /* the first: the frame after this one */
        started = 1;
        last_frm = VGA_FRM;
    }
    while ((now = VGA_FRM) == last_frm)
        ;
    unsigned n = now - last_frm;
    last_frm = now;
    return n;
}

void tg_clear(uint16_t cell)
{
    volatile uint16_t *p = &VGA_SCREEN;
    for (int n = TG_COLS * TG_ROWS; n--; )
        *p++ = cell;
}

void tg_fill(int col, int row, int w, int h, uint16_t cell)
{
    for (; h--; row++) {
        volatile uint16_t *p = &TG_CELL(col, row);
        for (int k = w; k--; )
            *p++ = cell;
    }
}

void tg_text(int col, int row, const char *s, int colour)
{
    volatile uint16_t *p = &TG_CELL(col, row);
    while (*s)
        *p++ = (uint8_t)*s++ | colour << 8;
}

void tg_centre(int row, const char *s, int colour)
{
    int n = 0;
    while (s[n])
        n++;
    tg_text((TG_COLS - n) / 2, row, s, colour);
}

void tg_number(int col, int row, unsigned long n, int digits, int colour)
{
    volatile uint16_t *p = &TG_CELL(col + digits - 1, row);
    while (digits--) {
        *p-- = ('0' + (int)(n % 10)) | colour << 8;
        n /= 10;
    }
}

static unsigned rng = 0xACE1;

unsigned tg_rnd(void)
{
    rng ^= rng << 7;
    rng ^= rng >> 9;
    rng ^= rng << 8;
    return rng;
}

void tg_seed(unsigned s)
{
    rng = s ? s : 0xACE1;
}

unsigned tg_rnd_state(void)
{
    return rng;
}

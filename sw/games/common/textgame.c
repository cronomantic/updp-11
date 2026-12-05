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

/* ---------------------------------------------------------------- the voice */

struct track {
    const uint16_t *start, *p;  /* the tone, and its step (0: none) */
    unsigned left;              /* frames left of the step */
};
static struct track music, effect;
static int music_loop, effect_prio;
static uint16_t out_frq, out_vol = 0xFFFF;

static void track_start(struct track *t, const uint16_t *tone)
{
    t->start = t->p = tone;
    t->left = tone ? tone[2] : 0;
}

/* a frame of the track: 0 when it has ended */
static int track_step(struct track *t, int loop)
{
    if (!t->p)
        return 0;
    while (t->left == 0) {
        t->p += 3;
        if (t->p[2] == 0) {
            if (!loop) {
                t->p = 0;
                return 0;
            }
            t->p = t->start;
        }
        t->left = t->p[2];
    }
    t->left--;
    return 1;
}

void tg_music(const uint16_t *tune, int loop)
{
    track_start(&music, tune);
    music_loop = loop;
}

void tg_sound(const uint16_t *tone, int priority)
{
    if (effect.p && priority < effect_prio)
        return;
    track_start(&effect, tone);
    effect_prio = priority;
}

int tg_music_on(void)
{
    return music.p != 0;
}

void tg_sound_tick(void)
{
    int mon = track_step(&music, music_loop);   /* (the music goes on under it) */
    int eon = track_step(&effect, 0);
    const uint16_t *s = eon ? effect.p : mon ? music.p : 0;
    uint16_t f = s ? s[0] : out_frq, v = s ? s[1] : 0;
    if (v && f != out_frq)
        SOUND_FRQ = out_frq = f;
    if (v != out_vol)
        SOUND_VOL = out_vol = v;
}

void tg_quiet(void)
{
    music.p = effect.p = 0;
    SOUND_VOL = out_vol = 0;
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

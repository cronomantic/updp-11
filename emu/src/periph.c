/* periph.c - Our own peripherals: GPIO, timer, VGA text screen, PS/2
 * keyboard and sound. Each one follows its RTL (rtl/periph/): registers,
 * byte lanes, what reads and writes clear, and when the request rises and
 * falls. Counters are kept lazily: they are brought up to date (sync) when
 * the CPU looks at them, and an event is scheduled only for what must
 * happen at a given cycle (an interrupt, a byte of the keyboard).
 */
#include <stdlib.h>
#include <string.h>

#include "periph.h"

static void lanes(uint16_t *r, int sel, uint16_t v)
{
    if (sel & 1)
        *r = (uint16_t)((*r & 0xFF00) | (v & 0x00FF));
    if (sel & 2)
        *r = (uint16_t)((*r & 0x00FF) | (v & 0xFF00));
}

/* "On every event with IE, or when IE is set with the flag at 1; withdrawn
 * by the ack, by clearing IE or by clearing the flag" (GPIO, timer, VGA, PS/2) */
static void req_update(machine_t *m, device_t *d, int ev, int ie_old, int ie, int flag)
{
    if ((ev && ie) || (ie && !ie_old && flag))
        machine_irq(m, d->irq, 1);
    else if (!ie || !flag)
        machine_irq(m, d->irq, 0);
}

/* ------------------------------------------------------------------ GPIO */
static uint16_t gpio_in(gpio_t *s)
{
    return (uint16_t)(((s->out & s->dir) | (s->ext & ~s->dir)) & s->mask);
}

static uint16_t gpio_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    gpio_t *s = d->st;
    switch (off) {
    case 0: return (uint16_t)(s->chg << 7 | s->ie << 6);
    case 2: return s->dir;
    case 4: return s->out;
    default: return gpio_in(s);
    }
}

static void gpio_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    gpio_t *s = d->st;
    if (off == 0 && (sel & 1)) {
        int ie_old = s->ie;
        s->ie = (v >> 6) & 1;
        s->chg = s->chg & ((v >> 7) & 1);
        req_update(m, d, 0, ie_old, s->ie, s->chg);
    } else if (off == 2) {
        lanes(&s->dir, sel, v);
        s->dir &= s->mask;
    } else if (off == 4) {
        lanes(&s->out, sel, v);
        s->out &= s->mask;
    }
}

static void gpio_init(machine_t *m, device_t *d)
{
    gpio_t *s = d->st;
    s->dir = s->out = 0;
    s->chg = s->ie = 0;
    machine_irq(m, d->irq, 0);
}

void gpio_set_pins(machine_t *m, device_t *d, uint16_t ext)
{
    gpio_t *s = d->st;
    uint16_t old = s->ext;
    s->ext = ext & s->mask;
    if ((old ^ s->ext) & ~s->dir & s->mask) {
        s->chg = 1;
        req_update(m, d, 1, s->ie, s->ie, 1);
    }
}

/* ----------------------------------------------------------------- timer */
static const unsigned TIM_DIV[4] = { 1, 8, 64, 1024 };

/* Prescaler steps in the cycles [a, b) */
static uint64_t tim_steps(tim_t *s, uint64_t a, uint64_t b)
{
    uint64_t D = TIM_DIV[s->ps];
    if (b <= s->pre0)
        return 0;
    uint64_t fb = (b - s->pre0) / D;
    uint64_t fa = a > s->pre0 ? (a - s->pre0) / D : 0;
    return fb - fa;
}

static void tim_tc(machine_t *m, device_t *d, tim_t *s)
{
    s->out ^= 1;
    s->out_changes++;
    if (s->done)
        s->ovf = 1;
    s->done = 1;
    req_update(m, d, 1, s->ie, s->ie, 1);
}

static void tim_schedule(machine_t *m, device_t *d, tim_t *s)
{
    if (!s->run || !s->ie) {
        d->next = NEVER;
        return;
    }
    uint64_t D = TIM_DIV[s->ps];
    uint64_t to_tc = s->ctr ? s->ctr : 65536;
    uint64_t f = m->cycles > s->pre0 ? (m->cycles - s->pre0) / D : 0;
    machine_schedule(m, d, s->pre0 + D * (f + to_tc));
}

static void tim_sync(machine_t *m, device_t *d)
{
    tim_t *s = d->st;
    uint64_t now = m->cycles;
    uint64_t k = s->run ? tim_steps(s, s->last, now) : 0;
    s->last = now;
    while (k) {
        uint64_t to_tc = s->ctr ? s->ctr : 65536;
        if (k < to_tc) {
            s->ctr = (uint16_t)(s->ctr - k);
            break;
        }
        k -= to_tc;
        tim_tc(m, d, s);
        if (!s->rep) {
            s->ctr = 0;
            s->run = 0;
            break;
        }
        s->ctr = s->csb;
        uint64_t p = s->csb ? s->csb : 65536, n = k / p;
        if (n) {                        /* whole periods: only OUT and OVF change */
            s->out ^= (int)(n & 1);
            s->out_changes += n;
            s->ovf = 1;
            k -= n * p;
            req_update(m, d, 1, s->ie, s->ie, 1);
        }
    }
}

static uint16_t tim_rd(machine_t *m, device_t *d, uint32_t off)
{
    tim_t *s = d->st;
    tim_sync(m, d);
    switch (off) {
    case 0:
        return (uint16_t)(s->ovf << 15 | s->done << 7 | s->ie << 6 | s->out << 5 | s->ps << 2 |
                          s->rep << 1 | s->run);
    case 2: return s->csb;
    case 4: return s->ctr;
    default: return 0;
    }
}

static void tim_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    tim_t *s = d->st;
    tim_sync(m, d);
    if (off == 2) {
        lanes(&s->csb, sel, v);
        s->ctr = s->csb;
    } else if (off == 0) {
        if (sel & 1) {
            int start = (v & 1) && !s->run;
            int ie_old = s->ie;
            s->run = v & 1;
            s->rep = (v >> 1) & 1;
            s->ps = (v >> 2) & 3;
            if (s->out != ((v >> 5) & 1))
                s->out_changes++;
            s->out = (v >> 5) & 1;
            s->ie = (v >> 6) & 1;
            s->done = s->done & ((v >> 7) & 1);
            if (start) {
                s->ctr = s->csb;
                s->pre0 = m->cycles + 1;
                s->last = m->cycles + 1;
            }
            req_update(m, d, 0, ie_old, s->ie, s->done);
        }
        if ((sel & 2) && !(v & 0100000))
            s->ovf = 0;
    }
    tim_schedule(m, d, s);
}

static void tim_init(machine_t *m, device_t *d)
{
    tim_t *s = d->st;
    memset(s, 0, sizeof *s);
    s->pre0 = s->last = m->cycles;
    machine_irq(m, d->irq, 0);
    d->next = NEVER;
}

static void tim_event(machine_t *m, device_t *d)
{
    tim_sync(m, d);
    tim_schedule(m, d, d->st);
}

/* ------------------------------------------------------------------- VGA */
#define VGA_LINE  800u
#define VGA_FRAME (800u * 525u)
#define VGA_VBL   (480u * 800u + 1u)     /* hc = 0, vc = 480, registered */

static uint16_t vga_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    vga_t *s = d->st;
    uint16_t v = 0;
    switch (off) {
    case 0: v = (uint16_t)(s->flag << 7 | s->ie << 6 | s->uch); break;
    case 2: v = s->frames; break;
    case 4: v = s->uadr; break;
    case 6:
        v = s->uram[s->uadr];
        s->uadr = (s->uadr + 1) & 0777;
        break;
    }
    return v;
}

static void vga_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    vga_t *s = d->st;
    switch (off) {
    case 0:
        if (sel & 1) {
            int ie_old = s->ie;
            s->ie = (v >> 6) & 1;
            s->flag = s->flag & ((v >> 7) & 1);
            s->uch = v & 1;
            req_update(m, d, 0, ie_old, s->ie, s->flag);
        }
        break;
    case 4:
        if (sel & 1)
            s->uadr = (uint16_t)((s->uadr & 0400) | (v & 0377));
        if (sel & 2)
            s->uadr = (uint16_t)((s->uadr & 0377) | (v & 0400));
        break;
    case 6:
        if (sel & 1)
            s->uram[s->uadr] = (uint8_t)v;
        s->uadr = (s->uadr + 1) & 0777;     /* any access advances it */
        break;
    }
}

/* The registers, with any reset; the timing (the next retrace) only with the
   board's: a RESET instruction does not move it (updp11_vga, rst_t) */
static void vga_init(machine_t *m, device_t *d)
{
    vga_t *s = d->st;
    s->flag = s->ie = s->uch = 0;
    s->frames = 0;
    s->uadr = 0;
    machine_irq(m, d->irq, 0);
    if (m->board_reset || !s->vbl_at) {
        s->vbl_at = m->cycles + VGA_VBL * s->frame_q / VGA_FRAME;
        s->frame_acc = 0;
    }
    machine_schedule(m, d, s->vbl_at);
}

static void vga_event(machine_t *m, device_t *d)
{
    vga_t *s = d->st;
    s->flag = 1;
    s->frames++;
    s->shown++;
    req_update(m, d, 1, s->ie, s->ie, 1);
    s->vbl_at += s->frame_q;
    s->frame_acc += s->frame_r;
    if (s->frame_acc >= s->pixel_hz) {
        s->frame_acc -= s->pixel_hz;
        s->vbl_at++;
    }
    machine_schedule(m, d, s->vbl_at);
}

static uint16_t screen_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    return ((vga_t *)d->st)->screen[off >> 1];
}

static void screen_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)m;
    lanes(&((vga_t *)d->st)->screen[off >> 1], sel, v);
}

/* CGA-style palette with 2 bits per component, as the RTL (0-3 -> 0-255) */
static const uint8_t PAL[16] = {
    000, 002, 020, 022, 040, 042, 041, 052, 025, 027, 035, 037, 065, 067, 075, 077
};

static uint32_t pal_rgb(int c)
{
    int p = PAL[c & 15];
    int r = (p >> 4) & 3, g = (p >> 2) & 3, b = p & 3;
    return 0xFF000000u | (uint32_t)(r * 85) << 16 | (uint32_t)(g * 85) << 8 | (uint32_t)(b * 85);
}

void vga_render(device_t *d, uint32_t *px)
{
    vga_t *s = d->st;
    for (int row = 0; row < 30; row++)
        for (int col = 0; col < 40; col++) {
            uint16_t w = s->screen[row * 40 + col];
            int ch = w & 0xFF;
            uint32_t ink = pal_rgb((w >> 8) & 15), bg = pal_rgb((w >> 12) & 15);
            int user = s->uch && (ch >> 6) == 3;
            for (int y = 0; y < 8; y++) {
                uint8_t bits = user ? s->uram[(ch & 077) * 8 + y] : s->font[ch * 8 + y];
                uint32_t *p = px + (row * 16 + y * 2) * 640 + col * 16;
                for (int x = 0; x < 8; x++) {
                    uint32_t c = (bits & (0200 >> x)) ? ink : bg;
                    p[2 * x] = p[2 * x + 1] = p[640 + 2 * x] = p[640 + 2 * x + 1] = c;
                }
            }
        }
}

/* ------------------------------------------------------------------ PS/2 */
static uint16_t ps2_rd(machine_t *m, device_t *d, uint32_t off)
{
    ps2_t *s = d->st;
    if (off == 0)
        return (uint16_t)(s->done << 7 | s->ie << 6);
    if (off == 2) {
        uint16_t v = (uint16_t)((s->ovr | s->frm) << 15 | s->ovr << 14 | s->frm << 13 | s->buf);
        s->done = 0;
        req_update(m, d, 0, s->ie, s->ie, 0);
        return v;
    }
    return 0;
}

static void ps2_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    ps2_t *s = d->st;
    if (off == 0 && (sel & 1)) {
        int ie_old = s->ie;
        s->ie = (v >> 6) & 1;
        req_update(m, d, 0, ie_old, s->ie, s->done);
    }
}

static void ps2_init(machine_t *m, device_t *d)
{
    ps2_t *s = d->st;
    s->done = s->ie = s->ovr = s->frm = 0;
    s->buf = 0;
    machine_irq(m, d->irq, 0);
}

static void ps2_event(machine_t *m, device_t *d)
{
    ps2_t *s = d->st;
    if (s->qh == s->qt)
        return;
    s->buf = s->q[s->qh];
    s->qh = (s->qh + 1) % PS2_QUEUE;
    s->frm = 0;
    s->ovr = s->done;
    s->done = 1;
    req_update(m, d, 1, s->ie, s->ie, 1);
    s->free_at = m->cycles + s->byte_cycles;
    if (s->qh != s->qt)
        machine_schedule(m, d, s->free_at);
}

int ps2_send(machine_t *m, device_t *d, uint8_t byte)
{
    ps2_t *s = d->st;
    int nt = (s->qt + 1) % PS2_QUEUE;
    if (nt == s->qh)
        return 0;                       /* full: the key is lost */
    int empty = s->qh == s->qt;
    s->q[s->qt] = byte;
    s->qt = nt;
    if (empty)                          /* a byte takes 11 bits of the keyboard clock */
        machine_schedule(m, d, (s->free_at > m->cycles ? s->free_at : m->cycles) + s->byte_cycles);
    return 1;
}

/* ----------------------------------------------------------------- sound */
/* The wave toggles every 8 (FRQ + 1) steps of PRE cycles, with FRQ read at
 * each toggle; while it is 1 the output is on VOL out of 16 steps. The samples are made
 * up to the current cycle before any register changes, so the sound is exact
 * to the sample; each sample is the mean level over its interval. */
static void snd_advance(sound_t *s, uint64_t t)
{
    while (s->toggle <= t) {
        uint64_t h = 8u * s->pre * ((uint64_t)s->frq + 1);
        if (t - s->toggle > 4 * h) {    /* many periods: keep the parity */
            uint64_t n = (t - s->toggle) / h;
            s->wave ^= (int)(n & 1);
            s->toggle += n * h;
            continue;
        }
        s->wave ^= 1;
        s->toggle += h;
    }
}

void sound_catch_up(machine_t *m, device_t *d)
{
    sound_t *s = d->st;
    double cps = (double)m->clock_hz / s->rate;         /* cycles per sample */
    for (;;) {
        uint64_t t0 = s->sample_t;
        uint64_t t1 = (uint64_t)((double)(s->nsamples + 1) * cps) + s->origin;
        if (t1 > m->cycles)
            break;
        /* time with the wave at 1 in [t0, t1) */
        uint64_t high = 0, t = t0;
        int guard = 0;
        while (t < t1 && guard++ < 8) {
            snd_advance(s, t);
            uint64_t end = s->toggle < t1 ? s->toggle : t1;
            if (s->wave)
                high += end - t;
            t = end;
        }
        if (t < t1) {                   /* faster than the sample rate: the mean */
            high += (t1 - t) / 2;
            snd_advance(s, t1);
        }
        float level = (float)high / (float)(t1 - t0) * (float)s->vol / 16.0f;
        /* DC removal (one-pole high-pass) */
        s->dc += (level - s->dc) * 0.002f;
        float y = (level - s->dc) * 0.5f;
        int nt = (s->ot + 1) % SND_RING;
        if (nt != s->oh) {
            s->ring[s->ot] = y;
            s->ot = nt;
        }
        s->nsamples++;
        s->sample_t = t1;
    }
}

int sound_read(device_t *d, float *out, int max)
{
    sound_t *s = d->st;
    int n = 0;
    while (n < max && s->oh != s->ot) {
        out[n++] = s->ring[s->oh];
        s->oh = (s->oh + 1) % SND_RING;
    }
    return n;
}

/* The pin: while the wave is 1 and VOL > 0, a PWM pulse every 16 steps */
static void pin_advance(sound_t *s, uint64_t t)
{
    while (s->pt < t) {
        uint64_t end = s->ptoggle < t ? s->ptoggle : t;
        if (s->pw && s->vol)
            s->high += end - s->pt;
        s->pt = end;
        if (s->pt == s->ptoggle) {
            s->pw ^= 1;
            s->ptoggle += 8u * s->pre * ((uint64_t)s->frq + 1);
        }
    }
}

uint64_t sound_pin_pulses(device_t *d, uint64_t t)
{
    sound_t *s = d->st;
    pin_advance(s, t);
    return s->high / (16u * s->pre);
}

static uint16_t snd_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    sound_t *s = d->st;
    return off == 0 ? s->frq : off == 2 ? s->vol : 0;
}

static void snd_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    sound_t *s = d->st;
    sound_catch_up(m, d);
    if (s->track_pin)
        pin_advance(s, m->cycles);
    if (off == 0)
        lanes(&s->frq, sel, v);
    else if (off == 2 && (sel & 1))
        s->vol = v & 15;
}

static void snd_init(machine_t *m, device_t *d)
{
    sound_t *s = d->st;
    sound_catch_up(m, d);
    if (s->track_pin)
        pin_advance(s, m->cycles);
    s->frq = s->vol = 0;
    s->wave = s->pw = 0;
    s->toggle = s->ptoggle = m->cycles + 8u * s->pre;
    s->pt = m->cycles;
}

/* ------------------------------------------------------------------- GPU */
/* The registers as updp11_gpu: CSR (FIFO empty), CMD and FENCE read 0 for now;
   DCTL 6 after a reset; PALIDX goes on after each PALDAT access */
static uint16_t c555(int r, int g, int b)
{
    return (uint16_t)(((r >> 3) << 10) | ((g >> 3) << 5) | (b >> 3));
}

static void gpu_palette(gpu_t *s)
{
    static const uint8_t cga[16][3] = {
        {0, 0, 0}, {0, 0, 170}, {0, 170, 0}, {0, 170, 170}, {170, 0, 0}, {170, 0, 170},
        {170, 85, 0}, {170, 170, 170}, {85, 85, 85}, {85, 85, 255}, {85, 255, 85},
        {85, 255, 255}, {255, 85, 85}, {255, 85, 255}, {255, 255, 85}, {255, 255, 255}};
    for (int i = 0; i < 16; i++)
        s->pal[i] = c555(cga[i][0], cga[i][1], cga[i][2]);
    for (int i = 16; i < 232; i++)
        s->pal[i] = c555((i - 16) / 36 * 51, (i - 16) / 6 % 6 * 51, (i - 16) % 6 * 51);
    for (int i = 232; i < 256; i++)
        s->pal[i] = c555(8 + (i - 232) * 10, 8 + (i - 232) * 10, 8 + (i - 232) * 10);
}

static uint16_t gpu_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    gpu_t *s = d->st;
    switch (off) {
    case 0: return 040000;
    case 4: return s->dctl;
    case 6: return s->dispx;
    case 8: return s->dispy;
    case 10: return s->palidx;
    case 12: {
        uint16_t v = s->pal[s->palidx];
        s->palidx = (s->palidx + 1) & 0377;
        return v;
    }
    default: return 0;
    }
}

static void gpu_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)m;
    gpu_t *s = d->st;
    switch (off) {
    case 4: if (sel & 1) s->dctl = v & 0377; break;
    case 6: lanes(&s->dispx, sel, v); s->dispx &= 03777; break;
    case 8: lanes(&s->dispy, sel, v); s->dispy &= 01777; break;
    case 10: if (sel & 1) s->palidx = v & 0377; break;
    case 12:
        lanes(&s->pal[s->palidx], sel, v);
        s->palidx = (s->palidx + 1) & 0377;
        break;
    default: break;
    }
}

static void gpu_init(machine_t *m, device_t *d)
{
    (void)m;
    gpu_t *s = d->st;
    s->dctl = 6;
    s->dispx = s->dispy = s->palidx = 0;
}

/* ------------------------------------------------------------------ setup */
static uint16_t zero_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m; (void)d; (void)off;
    return 0;
}

static void ignore_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)m; (void)d; (void)off; (void)sel; (void)v;
}

int periph_setup(machine_t *m, device_t *d, const cfg_item_t *it, char *err, int errlen)
{
    uint32_t base = (uint32_t)cfg_num(it, "base", 0);
    if (serial_setup(m, d, it)) {
        /* SPI, I2C */
    } else if (!strcmp(d->type, "gpio")) {
        gpio_t *s = calloc(1, sizeof *s);
        int bits = (int)cfg_num(it, "bits", 8);
        s->mask = (uint16_t)((1u << bits) - 1);
        d->st = s;
        d->rd = gpio_rd;
        d->wr = gpio_wr;
        d->init = gpio_init;
    } else if (!strcmp(d->type, "timer")) {
        d->st = calloc(1, sizeof(tim_t));
        d->rd = tim_rd;
        d->wr = tim_wr;
        d->init = tim_init;
        d->event = tim_event;
    } else if (!strcmp(d->type, "vga")) {
        vga_t *s = calloc(1, sizeof *s);
        s->pixel_hz = (uint64_t)cfg_num(it, "pixel_hz", m->clock_hz);
        s->frame_q = (uint64_t)VGA_FRAME * (uint64_t)m->clock_hz / s->pixel_hz;
        s->frame_r = (uint64_t)VGA_FRAME * (uint64_t)m->clock_hz % s->pixel_hz;
        d->st = s;
        d->rd = vga_rd;
        d->wr = vga_wr;
        d->init = vga_init;
        d->event = vga_event;
        char name[40];
        snprintf(name, sizeof name, "%s_screen", d->name);
        device_t *scr = machine_add_dev(m, name, "screen", err, errlen);
        if (!scr)
            return -1;
        scr->st = s;
        scr->shared = 1;
        scr->rd = screen_rd;
        scr->wr = screen_wr;
        if (machine_add_window(m, scr, (uint32_t)cfg_num(it, "screen", 0160000), 4096, err, errlen))
            return -1;
    } else if (!strcmp(d->type, "ps2")) {
        ps2_t *s = calloc(1, sizeof *s);
        /* 11 bits at about 12 kHz: a byte every millisecond */
        s->byte_cycles = (uint64_t)(m->clock_hz / 1000);
        d->st = s;
        d->rd = ps2_rd;
        d->wr = ps2_wr;
        d->init = ps2_init;
        d->event = ps2_event;
    } else if (!strcmp(d->type, "sound")) {
        sound_t *s = calloc(1, sizeof *s);
        s->rate = 48000;
        s->pre = (unsigned)cfg_num(it, "pre", 1);
        if (s->pre < 1)
            s->pre = 1;
        d->st = s;
        d->rd = snd_rd;
        d->wr = snd_wr;
        d->init = snd_init;
    } else if (!strcmp(d->type, "gpu")) {
        gpu_t *s = calloc(1, sizeof *s);
        gpu_palette(s);
        d->st = s;
        d->rd = gpu_rd;
        d->wr = gpu_wr;
        d->init = gpu_init;
        return machine_add_window(m, d, base, 16, err, errlen);
    } else {                            /* unknown: reads 0 */
        d->rd = zero_rd;
        d->wr = ignore_wr;
    }
    return machine_add_window(m, d, base, 8, err, errlen);
}

int vga_load_font(device_t *d, const char *path)
{
    FILE *f = fopen(path, "rb");
    if (!f)
        return -1;
    size_t n = fread(((vga_t *)d->st)->font, 1, 2048, f);
    fclose(f);
    return n == 2048 ? 0 : -1;
}

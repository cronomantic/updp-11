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

/* CGA-style palette with 2 bits per component, as the RTL: RRGGBB, each 0-3
   (-> 0-255) */
static const uint8_t PAL[16] = {
    000, 002, 010, 012, 040, 042, 044, 052, 025, 027, 035, 037, 065, 067, 075, 077
};

static uint32_t pal_rgb(int c)
{
    int p = PAL[c & 15];
    int r = (p >> 4) & 3, g = (p >> 2) & 3, b = p & 3;
    return 0xFF000000u | (uint32_t)(r * 85) << 16 | (uint32_t)(g * 85) << 8 | (uint32_t)(b * 85);
}

/* A GPU's colour (5-5-5) as ARGB: each component's top bits repeated */
static uint32_t c15_rgb(uint16_t p)
{
    unsigned r = (p >> 10) & 31, g = (p >> 5) & 31, b = p & 31;
    return 0xFF000000u | ((r << 3) | (r >> 2)) << 16 | ((g << 3) | (g >> 2)) << 8 | ((b << 3) | (b >> 2));
}

/* The screen; with a GPU, its bitmap under the text (as updp11_gpu mixes them) */
void vga_render(device_t *d, uint32_t *px)
{
    vga_t *s = d->st;
    gpu_t *gp = s->gpu;
    int bmp = gp && (gp->dctl & 1), txt = !gp || (gp->dctl & 2), trn = gp && (gp->dctl & 4);
    int tcol = gp ? (gp->dctl >> 4) & 15 : -1;
    for (int row = 0; row < 30; row++)
        for (int col = 0; col < 40; col++) {
            uint16_t w = s->screen[row * 40 + col];
            int ch = w & 0xFF;
            int inki = (w >> 8) & 15, bgi = (w >> 12) & 15;
            uint32_t ink = pal_rgb(inki), bg = pal_rgb(bgi);
            int user = s->uch && (ch >> 6) == 3;
            for (int y = 0; y < 16; y++) {
                uint8_t bits = user ? s->uram[(ch & 077) * 8 + y / 2] : s->font[ch * 8 + y / 2];
                uint32_t *p = px + (row * 16 + y) * 640 + col * 16;
                for (int x = 0; x < 16; x++) {
                    int dot = (bits & (0200 >> (x / 2))) != 0;
                    uint32_t c;
                    if (txt && !(trn && !dot && bgi == tcol))
                        c = dot ? ink : bg;
                    else if (bmp) {
                        int sx = col * 16 + x, sy = row * 16 + y;
                        uint32_t a = ((uint32_t)((gp->dispy_a + sy / 2) & 1023) * 2048 +
                                      gp->dispx_a + (uint32_t)(sx / 2)) & 0x1FFFFF;
                        c = c15_rgb(gp->pal[gp->v[a]]);
                    } else
                        c = 0xFF000000u;
                    p[x] = c;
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
/* updp11_gpu and its blitter (updp11_blit), after their RTL and the reference
 * (sim/gpu_ref.py): the registers, the palette, the VRAM (2048 x 1024 bytes),
 * DISPX and DISPY taken at the frame start (line 524), and the commands. The
 * commands run at once when the last word of one arrives (the blitter's time
 * is not modelled): the FIFO only holds what waits behind a WAITVBL, until the
 * frame start; a CMD write with 1024 words waiting holds the CPU until then,
 * as the hardware holds the bus. The DMA reads and writes the RAM as it is
 * (in exact mode, the RAM behind the cache model). */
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

static const int GPU_NPAR[13] = {0, 4, 5, 6, 5, 3, 10, 4, 6, 6, 2, 0, 1};
#define GPU_MASK (GPU_FIFO - 1)

static int s16(uint16_t v) { return (int16_t)v; }

static unsigned gpu_used(const gpu_t *s) { return (s->ft - s->fh) & GPU_MASK; }

static uint16_t gpu_w(const gpu_t *s, unsigned i) { return s->fifo[(s->fh + i) & GPU_MASK]; }

static void gpu_put(gpu_t *s, int x, int y, int c, const int *clip)
{
    if (x >= clip[0] && x <= clip[2] && y >= clip[1] && y <= clip[3])
        s->v[y * 2048 + x] = (uint8_t)c;
}

static void gpu_blit(gpu_t *s, int sx, int sy, int dx, int dy, int w, int h, int t, int fh,
                     int fv, const int *clip)
{
    uint8_t row[2048];
    for (int i = 0; i < h; i++) {
        int si = fv ? h - 1 - i : i;
        uint32_t lin = (uint32_t)(((sy + si) & 1023) * 2048 + sx);
        for (int j = 0; j < w; j++)
            row[j] = s->v[(lin + (uint32_t)j) & 0x1FFFFF];
        for (int j = 0; j < w; j++) {
            int c = row[fh ? w - 1 - j : j];
            if (t && c == 0)
                continue;
            gpu_put(s, dx + j, dy + i, c, clip);
        }
    }
}

static uint8_t gpu_ram_rd(machine_t *m, uint32_t a)
{
    return a < m->ram_top ? m->ram[a] : 0;
}

static void gpu_req(machine_t *m, device_t *d, int ev, int ie_old);

/* Runs the commands in the FIFO while they are whole (and no WAITVBL holds them) */
static void gpu_run(machine_t *m, device_t *d)
{
    gpu_t *s = d->st;
    while (!s->waiting) {
        unsigned used = gpu_used(s);
        if (!used)
            break;
        uint16_t hdr = gpu_w(s, 0);
        int op = hdr & 0377, opt = hdr >> 8;
        int n = op < 13 ? GPU_NPAR[op] : 0;
        if (used < (unsigned)(1 + n))
            break;
        uint16_t p[10];
        for (int i = 0; i < n; i++)
            p[i] = gpu_w(s, 1 + i);
        unsigned len = 1 + (unsigned)n;
        if (op == 7) {
            unsigned w = p[2] > 2048 ? 2048 : p[2], h = p[3] > 1024 ? 1024 : p[3];
            len += h * ((w + 1) / 2);
            if (used < len)
                break;
        }
        int *clip = s->clip;
        switch (op) {
        case 1:
            clip[0] = p[0] & 03777; clip[1] = p[1] & 01777;
            clip[2] = p[2] & 03777; clip[3] = p[3] & 01777;
            break;
        case 2: {
            int x = s16(p[0]), y = s16(p[1]);
            int w = p[2] > 2048 ? 2048 : p[2], h = p[3] > 1024 ? 1024 : p[3];
            for (int yy = y; yy < y + h; yy++)
                for (int xx = x; xx < x + w; xx++)
                    gpu_put(s, xx, yy, p[4], clip);
            break;
        }
        case 3:
            gpu_blit(s, p[0] & 03777, p[1] & 01777, s16(p[2]), s16(p[3]),
                     p[4] > 2048 ? 2048 : p[4], p[5] > 1024 ? 1024 : p[5],
                     opt & 1, opt & 2, opt & 4, clip);
            break;
        case 4: {
            int x0 = s16(p[0]), y0 = s16(p[1]), x1 = s16(p[2]), y1 = s16(p[3]);
            int dx = abs(x1 - x0), sx = x0 < x1 ? 1 : -1;
            int dy = -abs(y1 - y0), sy = y0 < y1 ? 1 : -1;
            int err = dx + dy;
            for (;;) {
                gpu_put(s, x0, y0, p[4], clip);
                if (x0 == x1 && y0 == y1)
                    break;
                int e2 = 2 * err;
                if (e2 >= dy) { err += dy; x0 += sx; }
                if (e2 <= dx) { err += dx; y0 += sy; }
            }
            break;
        }
        case 5:
            gpu_put(s, s16(p[0]), s16(p[1]), p[2], clip);
            break;
        case 6: {
            int ts = (opt & 1) ? 16 : 8;
            int mx = p[0] & 03777, my = p[1] & 01777, shx = p[2] & 03777, shy = p[3] & 01777;
            int dx = s16(p[4]), dy = s16(p[5]), w = p[6], h = p[7], ox = p[8], oy = p[9];
            if (w == 0 || h == 0)
                break;
            int ec[4] = {clip[0] > dx ? clip[0] : dx, clip[1] > dy ? clip[1] : dy,
                         clip[2] < dx + w - 1 ? clip[2] : dx + w - 1,
                         clip[3] < dy + h - 1 ? clip[3] : dy + h - 1};
            for (int r = oy / ts; r <= (oy + h - 1) / ts; r++)
                for (int c = ox / ts; c <= (ox + w - 1) / ts; c++) {
                    uint32_t a = (uint32_t)(((my + r) & 1023) * 2048 + mx + 2 * c) & 0x1FFFFF;
                    int e = s->v[a] | s->v[(a + 1) & 0x1FFFFF] << 8;
                    int tn = e & 1023;
                    gpu_blit(s, (shx + (tn % 32) * ts) & 03777, (shy + (tn / 32) * ts) & 01777,
                             dx + c * ts - ox, dy + r * ts - oy, ts, ts,
                             e & 010000, e & 02000, e & 04000, ec);
                }
            break;
        }
        case 7: {
            int x = s16(p[0]), y = s16(p[1]);
            int w = p[2] > 2048 ? 2048 : p[2], h = p[3] > 1024 ? 1024 : p[3];
            int per = (w + 1) / 2;
            for (int yy = 0; yy < h; yy++)
                for (int j = 0; j < w; j++) {
                    uint16_t wd = gpu_w(s, 5 + (unsigned)(yy * per + j / 2));
                    gpu_put(s, x + j, y + yy, (wd >> (8 * (j & 1))) & 0377, clip);
                }
            break;
        }
        case 8: {
            uint32_t a = (uint32_t)(p[1] & 0177) << 16 | p[0];
            int x = s16(p[2]), y = s16(p[3]);
            int w = p[4] > 2048 ? 2048 : p[4], h = p[5] > 1024 ? 1024 : p[5];
            for (int yy = 0; yy < h; yy++)
                for (int j = 0; j < w; j++)
                    gpu_put(s, x + j, y + yy,
                            gpu_ram_rd(m, (a + (uint32_t)(yy * w + j)) & 0x7FFFFF), clip);
            break;
        }
        case 9: {
            uint32_t a = (uint32_t)(p[1] & 0177) << 16 | p[0];
            int x = p[2] & 03777, y = p[3] & 01777;
            int w = p[4] > 2048 ? 2048 : p[4], h = p[5] > 1024 ? 1024 : p[5];
            for (int yy = 0; yy < h; yy++) {
                uint32_t lin = (uint32_t)(((y + yy) & 1023) * 2048 + x);
                for (int j = 0; j < w; j++) {
                    uint32_t ra = (a + (uint32_t)(yy * w + j)) & 0x7FFFFF;
                    if (ra < m->ram_top)
                        m->ram[ra] = s->v[(lin + (uint32_t)j) & 0x1FFFFF];
                }
            }
            break;
        }
        case 10:
            s->dispx = p[0] & 03777;
            s->dispy = p[1] & 01777;
            break;
        case 11:
            s->waiting = 1;
            break;
        case 12:
            s->fence_l = p[0];
            s->fdone = 1;
            gpu_req(m, d, 1, s->ie);
            break;
        default:
            break;
        }
        s->fh = (s->fh + len) & GPU_MASK;
    }
}

/* The request: as updp11_vga's VBL (FENCE reached with IE, or IE set with FDONE) */
static void gpu_req(machine_t *m, device_t *d, int ev, int ie_old)
{
    gpu_t *s = d->st;
    req_update(m, d, ev, ie_old, s->ie, s->fdone);
}

static uint16_t gpu_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    gpu_t *s = d->st;
    unsigned used = gpu_used(s);
    switch (off) {
    case 0: return (uint16_t)((used ? 0100000 : 040000) | s->fdone << 7 | s->ie << 6);
    case 2: return (uint16_t)(used >= 1024 ? 0 : 1024 - used);
    case 4: return s->dctl;
    case 6: return s->dispx;
    case 8: return s->dispy;
    case 10: return s->palidx;
    case 12: {
        uint16_t v = s->pal[s->palidx];
        s->palidx = (s->palidx + 1) & 0377;
        return v;
    }
    default: return s->fence_l;
    }
}

static void gpu_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    gpu_t *s = d->st;
    switch (off) {
    case 0:
        if (sel & 1) {
            int ie_old = s->ie;
            s->ie = (v >> 6) & 1;
            if (!(v & 0200))
                s->fdone = 0;
            gpu_req(m, d, 0, ie_old);
        }
        break;
    case 2:
        /* the bus waits for the frame start while 1024 words wait behind a WAITVBL;
           not for a long WRITE still arriving, which the blitter takes as it comes */
        if (s->waiting && gpu_used(s) >= 1024 && s->frame_at > m->cycles && m->ct)
            m->ct_mem += (unsigned)((s->frame_at - m->cycles) * 256u);
        if (gpu_used(s) < GPU_MASK) {
            s->fifo[s->ft] = v;
            s->ft = (s->ft + 1) & GPU_MASK;
        }
        gpu_run(m, d);
        break;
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

/* The frame start: line 524 of the VGA's timing (its retrace starts at 480) */
static uint64_t gpu_first(gpu_t *s)
{
    vga_t *g = s->vga->st;
    return g->vbl_at - VGA_VBL * g->frame_q / VGA_FRAME + 524u * 800u * g->frame_q / VGA_FRAME;
}

static void gpu_init(machine_t *m, device_t *d)
{
    gpu_t *s = d->st;
    s->dctl = 6;
    s->dispx = s->dispy = s->palidx = 0;
    s->clip[0] = s->clip[1] = 0;
    s->clip[2] = 2047;
    s->clip[3] = 1023;
    s->fh = s->ft = 0;
    s->waiting = 0;
    s->fdone = s->ie = 0;
    s->fence_l = 0;
    machine_irq(m, d->irq, 0);
    if (s->vga && (m->board_reset || !s->frame_at)) {
        s->frame_at = gpu_first(s);
        s->frame_acc = 0;
        s->dispx_a = s->dispy_a = 0;
    }
    if (s->vga)
        machine_schedule(m, d, s->frame_at);
}

static void gpu_event(machine_t *m, device_t *d)
{
    gpu_t *s = d->st;
    vga_t *g = s->vga->st;
    s->dispx_a = s->dispx;
    s->dispy_a = s->dispy;
    s->waiting = 0;
    gpu_run(m, d);
    s->frame_at += g->frame_q;
    s->frame_acc += g->frame_r;
    if (s->frame_acc >= g->pixel_hz) {
        s->frame_acc -= g->pixel_hz;
        s->frame_at++;
    }
    machine_schedule(m, d, s->frame_at);
}

/* ----------------------------------------------------------------- audio */
/* updp11_audio, after its RTL and the reference (sim/audio_ref.py): every div
 * cycles a mix of the 8 voices (two samples around each position, linear
 * interpolation, the volumes), the square wave of the sound as one more voice,
 * the sums / 8 saturated. The buffers are taken as Paula does: when a voice
 * starts and at the end of each one, with its flag. */
static int sb8(uint8_t b)
{
    return b & 0x80 ? (int)b - 256 : (int)b;
}

static int16_t aud_sat(long v)
{
    long q = v >> 3;                    /* (arithmetic: as the RTL's >>>) */
    if (v < 0 && (v & 7))
        q = -((-v + 7) >> 3);
    return (int16_t)(q > 32767 ? 32767 : q < -32768 ? -32768 : q);
}

static void aud_irq(machine_t *m, device_t *d, int raise)
{
    audio_t *s = d->st;
    if (raise)
        machine_irq(m, d->irq, 1);
    else if (!(s->flags & s->ie))
        machine_irq(m, d->irq, 0);
}

static void aud_mix(machine_t *m, device_t *d)
{
    audio_t *s = d->st;
    long acc_l = 0, acc_r = 0;
    uint8_t fset = 0;
    const uint8_t *v8 = s->gpu ? s->gpu->v : NULL;
    for (int v = 0; v < 8; v++) {
        uint8_t bit = (uint8_t)(1u << v);
        if (!(s->on & bit))
            continue;
        if (s->st_p & bit) {            /* just started: its first buffer */
            s->c_adr[v] = s->n_adr[v];
            s->c_len[v] = s->n_len[v];
            s->pos[v] = 0;
            s->st_p &= (uint8_t)~bit;
            fset |= bit;
        }
        uint32_t pa = (s->c_adr[v] + (uint32_t)(s->pos[v] >> 12)) & 0x1FFFFF;
        int s0 = v8 ? sb8(v8[pa]) : 0;
        int s1 = v8 ? sb8(v8[(pa + 1) & 0x1FFFFF]) : 0;
        long dlt = (long)(s1 - s0) * (long)(s->pos[v] & 0xFFF);
        int y = s0 + (int)(dlt >= 0 ? dlt >> 12 : -((-dlt + 4095) >> 12));
        acc_l += (long)y * (s->vol[v] & 0xFF);
        acc_r += (long)y * (s->vol[v] >> 8);
        uint64_t pn = s->pos[v] + s->rate[v];
        uint32_t pi = (uint32_t)(pn >> 12) & 0x1FFFFF;
        if (pi >= s->c_len[v]) {        /* the end of the buffer */
            s->pos[v] = ((uint64_t)(pi - s->c_len[v]) << 12) | (pn & 0xFFF);
            fset |= bit;
            if (s->one & bit)
                s->on &= (uint8_t)~bit;
            else {
                s->c_adr[v] = s->n_adr[v];
                s->c_len[v] = s->n_len[v];
            }
        } else
            s->pos[v] = pn;
    }
    long sq = 0;
    if (s->sq) {
        sound_t *q = s->sq->st;
        snd_advance(q, m->cycles);
        sq = (q->wave ? 1 : -1) * (long)q->vol * 2048;
    }
    int nt = (s->ot + 1) % AUD_RING;
    if (nt != s->oh) {
        s->ring[s->ot][0] = aud_sat(acc_l + sq);
        s->ring[s->ot][1] = aud_sat(acc_r + sq);
        s->ot = nt;
    }
    s->flags |= fset;
    if (fset & s->ie)
        aud_irq(m, d, 1);
}

int audio_read(device_t *d, float *out, int max_frames)
{
    audio_t *s = d->st;
    int n = 0;
    while (n < max_frames && s->oh != s->ot) {
        out[2 * n] = s->ring[s->oh][0] / 32768.0f;
        out[2 * n + 1] = s->ring[s->oh][1] / 32768.0f;
        s->oh = (s->oh + 1) % AUD_RING;
        n++;
    }
    return n;
}

static uint16_t aud_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    audio_t *s = d->st;
    int v = s->vsel;
    switch (off >> 1) {
    case 0:  return s->flags;
    case 1:  return s->on;
    case 2:  return s->ie;
    case 3:  return s->vsel;
    case 4:  return (uint16_t)(s->n_adr[v] & 0xFFFF);
    case 5:  return (uint16_t)(s->n_adr[v] >> 16);
    case 6:  return (uint16_t)(s->n_len[v] & 0xFFFF);
    case 7:  return (uint16_t)(s->n_len[v] >> 16);
    case 8:  return s->rate[v];
    case 9:  return s->vol[v];
    case 10: return (uint16_t)((s->one >> v) & 1);
    case 11: return (uint16_t)(s->pos[v] >> 12);
    default: return 0;
    }
}

static void aud_lanes21(uint32_t *r, int sel, uint16_t val)
{
    uint16_t lo = (uint16_t)(*r & 0xFFFF);
    lanes(&lo, sel, val);
    *r = (*r & 0x1F0000) | lo;
}

static void aud_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t val)
{
    audio_t *s = d->st;
    int v = s->vsel;
    uint8_t b = (uint8_t)val;
    switch (off >> 1) {
    case 0:
        if (sel & 1)
            s->flags &= (uint8_t)~b;
        break;
    case 1:
        if (sel & 1) {
            s->st_p = (uint8_t)((s->st_p | (b & ~s->on)) & b);
            s->on = b;
        }
        break;
    case 2:
        if (sel & 1) {
            int raise = (b & ~s->ie & s->flags) != 0;
            s->ie = b;
            if (raise)
                aud_irq(m, d, 1);
        }
        break;
    case 3:
        if (sel & 1)
            s->vsel = val & 7;
        break;
    case 4: aud_lanes21(&s->n_adr[v], sel, val); break;
    case 5:
        if (sel & 1)
            s->n_adr[v] = (s->n_adr[v] & 0xFFFF) | ((uint32_t)(val & 0x1F) << 16);
        break;
    case 6: aud_lanes21(&s->n_len[v], sel, val); break;
    case 7:
        if (sel & 1)
            s->n_len[v] = (s->n_len[v] & 0xFFFF) | ((uint32_t)(val & 0x1F) << 16);
        break;
    case 8: lanes(&s->rate[v], sel, val); break;
    case 9: lanes(&s->vol[v], sel, val); break;
    case 10:
        if (sel & 1)
            s->one = (uint8_t)((s->one & ~(1u << v)) | ((val & 1u) << v));
        break;
    default: break;
    }
    aud_irq(m, d, 0);
}

static void aud_init(machine_t *m, device_t *d)
{
    audio_t *s = d->st;
    s->flags = s->on = s->ie = s->st_p = s->vsel = s->one = 0;
    for (int v = 0; v < 8; v++) {
        s->n_adr[v] = 0;
        s->n_len[v] = 1;
        s->pos[v] = 0;
        s->rate[v] = 0x1000;
        s->vol[v] = 0;
    }
    machine_irq(m, d->irq, 0);
    if (!s->mix_at)
        s->mix_at = m->cycles + s->div;
    machine_schedule(m, d, s->mix_at);
}

static void aud_event(machine_t *m, device_t *d)
{
    audio_t *s = d->st;
    aud_mix(m, d);
    s->mix_at += s->div;
    machine_schedule(m, d, s->mix_at);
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
        s->v = calloc(1, 2u << 20);
        s->fifo = calloc(GPU_FIFO, sizeof *s->fifo);
        gpu_palette(s);
        for (int i = 0; i < m->ndev; i++)          /* its text and timing: the vga */
            if (!strcmp(m->dev[i].type, "vga") && &m->dev[i] != d) {
                s->vga = &m->dev[i];
                ((vga_t *)s->vga->st)->gpu = s;
                break;
            }
        d->st = s;
        d->rd = gpu_rd;
        d->wr = gpu_wr;
        d->init = gpu_init;
        d->event = gpu_event;
        return machine_add_window(m, d, base, 16, err, errlen);
    } else if (!strcmp(d->type, "audio")) {
        audio_t *s = calloc(1, sizeof *s);
        s->div = (uint64_t)((m->clock_hz + 24000) / 48000);
        if (s->div < 1)
            s->div = 1;
        const char *sq = cfg_str(it, "square");
        for (int i = 0; i < m->ndev; i++) {
            device_t *o = &m->dev[i];
            if (!strcmp(o->type, "gpu") && o->st)
                s->gpu = o->st;
            if (sq && !strcmp(o->type, "sound") && !strcmp(o->name, sq))
                s->sq = o;
        }
        d->st = s;
        d->rd = aud_rd;
        d->wr = aud_wr;
        d->init = aud_init;
        d->event = aud_event;
        return machine_add_window(m, d, base, 32, err, errlen);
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

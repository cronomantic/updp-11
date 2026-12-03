/* devices.c - The devices of the SoC: DL11 console, KW11-L line clock,
 * switch register. The others are in periph.c.
 *
 * Each one follows its RTL (rtl/periph/): registers, what a read clears, the
 * byte lanes a write uses (sel), and when the interrupt request rises and
 * falls.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "machine.h"
#include "periph.h"

/* ------------------------------------------------------------------ DL11 */
/* updp11_dl11.v + updp11_uart.v: a write to XBUF keeps the transmitter busy
 * (READY = 0) for 10 bits of DIV cycles; a received character sets DONE.
 * XCSR bits 4-3 pick the line's speed (the console's, 460800, 921600: the
 * same three with fast=0), and the character's time with it.
 * The requests rise on the rising edge of DONE & IE (receiver) and
 * READY & IE (transmitter), and fall with the ack or when the condition goes. */
typedef struct {
    int rdone, rie, tie, overrun, rferr;
    uint8_t rbuf;
    uint64_t tx_free;           /* cycle at which READY returns */
    uint64_t rx_free;           /* the next character can arrive from here */
    uint64_t frame;             /* cycles of a 10-bit character, at the speed */
    uint64_t frames[3];         /* ... at each speed */
    int spd;                    /* XCSR bits 4-3 */
    int rx_cond_q, tx_cond_q;
} dl11_t;

static int dl11_ready(machine_t *m, dl11_t *s)
{
    return m->cycles >= s->tx_free;
}

static void dl11_update(machine_t *m, device_t *d)
{
    dl11_t *s = d->st;
    int rx = s->rdone && s->rie, tx = dl11_ready(m, s) && s->tie;
    if (!rx)
        machine_irq(m, d->irq, 0);
    else if (!s->rx_cond_q)
        machine_irq(m, d->irq, 1);
    if (!tx)
        machine_irq(m, d->irq2, 0);
    else if (!s->tx_cond_q)
        machine_irq(m, d->irq2, 1);
    s->rx_cond_q = rx;
    s->tx_cond_q = tx;
}

static uint16_t dl11_rd(machine_t *m, device_t *d, uint32_t off)
{
    dl11_t *s = d->st;
    uint16_t v = 0;
    switch (off) {
    case 0: v = (uint16_t)(s->rdone << 7 | s->rie << 6); break;
    case 2:
        v = (uint16_t)((s->rferr | s->overrun) << 15 | s->overrun << 14 | s->rferr << 13 | s->rbuf);
        s->rdone = 0;
        s->overrun = 0;
        dl11_update(m, d);
        break;
    case 4: v = (uint16_t)(dl11_ready(m, s) << 7 | s->tie << 6 | s->spd << 3); break;
    }
    return v;
}

static void dl11_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    dl11_t *s = d->st;
    if (!(sel & 1))
        return;
    if (off == 0)
        s->rie = (v >> 6) & 1;
    else if (off == 4) {
        s->tie = (v >> 6) & 1;
        s->spd = (v >> 3) & 3;
        s->frame = s->frames[s->spd < 3 ? s->spd : 0];
    }
    else if (off == 6 && dl11_ready(m, s)) {
        if (m->host.con_out)
            m->host.con_out(m->host.ctx, (uint8_t)v);
        s->tx_free = m->cycles + s->frame + 2;
        machine_schedule(m, d, s->tx_free);
    }
    dl11_update(m, d);
}

static void dl11_init(machine_t *m, device_t *d)
{
    dl11_t *s = d->st;
    uint64_t frames[3];
    memcpy(frames, s->frames, sizeof frames);
    memset(s, 0, sizeof *s);
    memcpy(s->frames, frames, sizeof frames);
    s->frame = frames[0];
    s->tx_free = s->rx_free = m->cycles;
    machine_irq(m, d->irq, 0);
    machine_irq(m, d->irq2, 0);
}

static void dl11_event(machine_t *m, device_t *d)
{
    dl11_update(m, d);
}

int dl11_input(machine_t *m, device_t *d, uint8_t ch)
{
    dl11_t *s = d->st;
    if (s->rdone || m->cycles < s->rx_free)
        return 0;                       /* polite typing: no overruns */
    s->rbuf = ch;
    s->rferr = 0;
    s->rdone = 1;
    s->rx_free = m->cycles + s->frame;
    dl11_update(m, d);
    return 1;
}

/* ---------------------------------------------------------------- KW11-L */
/* updp11_kw11l.v: a tick every CLK_HZ / LINE_HZ cycles sets MONITOR and,
 * with IE, requests; the request falls with the ack or a write with IE = 0. */
typedef struct {
    int mon, ie;
    uint64_t period, tick;      /* cycles between ticks; cycle of the next one */
} kw11l_t;

static uint16_t kw11l_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m; (void)off;
    kw11l_t *s = d->st;
    return (uint16_t)(s->mon << 7 | s->ie << 6);
}

static void kw11l_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)off;
    kw11l_t *s = d->st;
    if (!(sel & 1))
        return;
    s->ie = (v >> 6) & 1;
    if (!(v & 0200))
        s->mon = 0;
    if (!s->ie)
        machine_irq(m, d->irq, 0);
}

static void kw11l_init(machine_t *m, device_t *d)
{
    kw11l_t *s = d->st;
    s->mon = s->ie = 0;
    machine_irq(m, d->irq, 0);
    s->tick = m->cycles + s->period;
    machine_schedule(m, d, s->tick);
}

static void kw11l_event(machine_t *m, device_t *d)
{
    kw11l_t *s = d->st;
    s->mon = 1;
    if (s->ie)
        machine_irq(m, d->irq, 1);
    s->tick += s->period;
    machine_schedule(m, d, s->tick);
}

/* ------------------------------------------------------------------- SWR */
typedef struct {
    uint16_t sw, disp;
} swr_t;

static uint16_t swr_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m; (void)off;
    return ((swr_t *)d->st)->sw;
}

static void swr_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)m; (void)off;
    swr_t *s = d->st;
    if (sel & 1)
        s->disp = (uint16_t)((s->disp & 0xFF00) | (v & 0xFF));
    if (sel & 2)
        s->disp = (uint16_t)((s->disp & 0x00FF) | (v & 0xFF00));
}

static void swr_init(machine_t *m, device_t *d)
{
    (void)m;
    ((swr_t *)d->st)->disp = 0;
}

void swr_set(device_t *d, uint16_t sw)
{
    ((swr_t *)d->st)->sw = sw;
}

uint16_t swr_display(device_t *d)
{
    return ((swr_t *)d->st)->disp;
}

/* ----------------------------------------------------------------- PSCAL */
/* The PSRAM's calibration (read only): every die calibrated well, as a board
 * with tCKD 3 ns would (delay 64, latency 8, every word, a run of 64) */
typedef struct {
    long dies;
} pscal_t;

static uint16_t pscal_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    if ((long)(off >> 2) >= ((pscal_t *)d->st)->dies)
        return 0;
    return (off & 2) ? 0xD040 : 0xA023;
}

static void pscal_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    (void)m; (void)d; (void)off; (void)sel; (void)v;
}

/* ------------------------------------------------------------------ setup */
int dev_setup(machine_t *m, device_t *d, const cfg_item_t *it, char *err, int errlen)
{
    uint32_t base = (uint32_t)cfg_num(it, "base", 0);
    uint32_t size = 8;
    if (!strcmp(d->type, "dl11")) {
        dl11_t *s = calloc(1, sizeof *s);
        long baud = cfg_num(it, "baud", 115200);
        int fast = (int)cfg_num(it, "fast", 1);
        long div = (m->clock_hz + baud / 2) / baud;
        s->frames[0] = s->frames[1] = s->frames[2] = (uint64_t)(10 * div);
        if (fast) {
            s->frames[1] = (uint64_t)(10 * ((m->clock_hz + 230400) / 460800));
            s->frames[2] = (uint64_t)(10 * ((m->clock_hz + 460800) / 921600));
        }
        s->frame = s->frames[0];
        d->st = s;
        d->rd = dl11_rd;
        d->wr = dl11_wr;
        d->init = dl11_init;
        d->event = dl11_event;
    } else if (!strcmp(d->type, "kw11l")) {
        kw11l_t *s = calloc(1, sizeof *s);
        s->period = (uint64_t)(m->clock_hz / cfg_num(it, "hz", 50));
        d->st = s;
        d->rd = kw11l_rd;
        d->wr = kw11l_wr;
        d->init = kw11l_init;
        d->event = kw11l_event;
        size = 2;
    } else if (!strcmp(d->type, "swr")) {
        d->st = calloc(1, sizeof(swr_t));
        d->rd = swr_rd;
        d->wr = swr_wr;
        d->init = swr_init;
        size = 2;
    } else if (!strcmp(d->type, "pscal")) {
        pscal_t *s = calloc(1, sizeof *s);
        s->dies = cfg_num(it, "dies", 1);
        d->st = s;
        d->rd = pscal_rd;
        d->wr = pscal_wr;
    } else {
        return periph_setup(m, d, it, err, errlen);
    }
    return machine_add_window(m, d, base, size, err, errlen);
}

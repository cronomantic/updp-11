/* serial.c - SPI and I2C masters (updp11_spi.v, updp11_i2c.v)
 *
 * Byte-level: the byte goes to the slave when the transfer starts, and DONE
 * comes back (with the request) when the transfer would end in the RTL:
 *   SPI: 16 SCK edges of DIV + 1 cycles;
 *   I2C: quarter periods of DIV + 1 cycles: 4 for START, 36 for a byte with
 *        its ACK, 4 for STOP.
 * The I2C bus may have an EEPROM like the test bench's (sim/tb/i2c_eeprom.v):
 * 256 bytes, one-byte pointer, sequential read.
 */
#include <stdlib.h>
#include <string.h>

#include "periph.h"

static void req_update(machine_t *m, device_t *d, int ev, int ie_old, int ie, int flag)
{
    if ((ev && ie) || (ie && !ie_old && flag))
        machine_irq(m, d->irq, 1);
    else if (!ie || !flag)
        machine_irq(m, d->irq, 0);
}

/* ------------------------------------------------------------------- SPI */
static uint16_t spi_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    spi_t *s = d->st;
    switch (off) {
    case 0:
        return (uint16_t)(s->cs << 8 | s->done << 7 | s->ie << 6 | s->lsb << 2 | s->cpol << 1 |
                          s->cpha);
    case 2: return s->sr;
    case 4: return s->div;
    default: return 0;
    }
}

static void spi_set_cs(spi_t *s, int cs)
{
    for (int i = 0; i < s->ncs; i++) {
        int was = (s->cs >> i) & 1, now = (cs >> i) & 1;
        if (now)
            s->cs_seen |= 1 << i;
        if (was != now && s->slave[i])
            s->slave[i]->select(s->slave[i], now);
    }
    s->cs = cs;
}

static void spi_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    spi_t *s = d->st;
    if (off == 0) {
        if (sel & 1) {
            int ie_old = s->ie;
            s->cpha = v & 1;
            s->cpol = (v >> 1) & 1;
            s->lsb = (v >> 2) & 1;
            s->ie = (v >> 6) & 1;
            req_update(m, d, 0, ie_old, s->ie, s->done);
        }
        if (sel & 2)
            spi_set_cs(s, (v >> 8) & ((1 << s->ncs) - 1));
    } else if (off == 2 && (sel & 1) && s->done) {
        /* every selected slave gets the byte; MISO from the first one */
        int got = 0;
        uint8_t miso = 0xFF;
        for (int i = 0; i < s->ncs; i++)
            if ((s->cs >> i) & 1 && s->slave[i]) {
                uint8_t r = s->slave[i]->xfer(s->slave[i], (uint8_t)v);
                if (!got)
                    miso = r;
                got = 1;
            }
        if (s->loop)
            miso = (uint8_t)v;
        s->rx = miso;
        s->done = 0;
        machine_irq(m, d->irq, 0);
        machine_schedule(m, d, m->cycles + 16u * (s->div + 1u) + 1u);
    } else if (off == 4 && (sel & 1)) {
        s->div = (uint8_t)v;
    }
}

static void spi_event(machine_t *m, device_t *d)
{
    spi_t *s = d->st;
    s->sr = s->rx;
    s->done = 1;
    req_update(m, d, 1, s->ie, s->ie, 1);
}

static void spi_init(machine_t *m, device_t *d)
{
    spi_t *s = d->st;
    spi_set_cs(s, 0);
    s->cpha = s->cpol = s->lsb = s->ie = 0;
    s->done = 1;
    s->div = 0xFF;
    machine_irq(m, d->irq, 0);
    d->next = NEVER;
}

/* ------------------------------------------------------------------- I2C */
static uint16_t i2c_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m;
    i2c_t *s = d->st;
    switch (off) {
    case 0: return (uint16_t)(s->done << 7 | s->ie << 6 | s->rxnak << 5 | s->nak << 4);
    case 2: return s->sr;
    case 4: return s->div;
    default: return 0;
    }
}

/* The byte-level bus: what the slave does with each step */
static void i2c_start(i2c_t *s)
{
    s->addr_phase = 1;
    s->selected = 0;
}

static void i2c_write(i2c_t *s, uint8_t b)
{
    if (s->addr_phase) {
        s->addr_phase = 0;
        s->rw = b & 1;
        s->selected = s->eeprom && (b >> 1) == s->ee_addr;
        s->first = 1;
        s->rxnak = !s->selected;
        return;
    }
    if (!s->selected || s->rw) {
        s->rxnak = 1;
        return;
    }
    if (s->first) {
        s->ee_ptr = b;
        s->first = 0;
    } else {
        s->ee[s->ee_ptr++] = b;
    }
    s->rxnak = 0;
}

static uint8_t i2c_read(i2c_t *s)
{
    if (s->selected && s->rw)
        return s->ee[s->ee_ptr++];
    return 0xFF;
}

static void i2c_wr(machine_t *m, device_t *d, uint32_t off, int sel, uint16_t v)
{
    i2c_t *s = d->st;
    if (!(sel & 1))
        return;
    if (off == 0) {
        int ie_old = s->ie;
        s->ie = (v >> 6) & 1;
        if (s->done && (v & 017)) {
            int start = v & 1, stop = (v >> 1) & 1, wr = (v >> 2) & 1, rd = (v >> 3) & 1;
            s->nak = (v >> 4) & 1;
            unsigned q = 0;
            if (start) {
                i2c_start(s);
                q += 4;
            }
            if (wr || rd) {
                if (rd)
                    s->sr = i2c_read(s);
                else
                    i2c_write(s, s->sr);
                q += 36;
            }
            if (stop) {
                s->selected = 0;
                s->addr_phase = 0;
                q += 4;
            }
            s->done = 0;
            machine_irq(m, d->irq, 0);
            machine_schedule(m, d, m->cycles + q * (s->div + 1u) + 1u);
        } else {
            req_update(m, d, 0, ie_old, s->ie, s->done);
        }
    } else if (off == 2 && s->done) {
        s->sr = (uint8_t)v;
    } else if (off == 4) {
        s->div = (uint8_t)v;
    }
}

static void i2c_event(machine_t *m, device_t *d)
{
    i2c_t *s = d->st;
    s->done = 1;
    req_update(m, d, 1, s->ie, s->ie, 1);
}

static void i2c_init(machine_t *m, device_t *d)
{
    i2c_t *s = d->st;
    s->done = 1;
    s->ie = s->nak = s->rxnak = 0;
    s->div = 0xFF;
    s->selected = s->addr_phase = 0;
    machine_irq(m, d->irq, 0);
    d->next = NEVER;
}

void i2c_eeprom(device_t *d, uint8_t addr)
{
    i2c_t *s = d->st;
    s->eeprom = 1;
    s->ee_addr = addr;
    memset(s->ee, 0xEE, sizeof s->ee);
}

/* ------------------------------------------------------------------ setup */
int serial_setup(machine_t *m, device_t *d, const cfg_item_t *it)
{
    (void)m;
    if (!strcmp(d->type, "spi")) {
        spi_t *s = calloc(1, sizeof *s);
        s->ncs = (int)cfg_num(it, "cs", 1);
        if (s->ncs < 1 || s->ncs > 4)
            s->ncs = 1;
        s->done = 1;
        s->div = 0xFF;
        d->st = s;
        d->rd = spi_rd;
        d->wr = spi_wr;
        d->init = spi_init;
        d->event = spi_event;
        return 1;
    }
    if (!strcmp(d->type, "i2c")) {
        i2c_t *s = calloc(1, sizeof *s);
        s->done = 1;
        s->div = 0xFF;
        d->st = s;
        d->rd = i2c_rd;
        d->wr = i2c_wr;
        d->init = i2c_init;
        d->event = i2c_event;
        return 1;
    }
    return 0;
}

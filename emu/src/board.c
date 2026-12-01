/* board.c - Board connections and the peripherals test bench (board.h) */
#include "board.h"

#include <stdio.h>
#include <string.h>

#include "periph.h"

static const cfg_item_t *item_of(machine_t *m, const char *name)
{
    for (int i = 0; i < m->cfg.nitems; i++)
        if (!strcmp(m->cfg.item[i].name, name))
            return &m->cfg.item[i];
    return NULL;
}

int board_attach(machine_t *m, const board_opts_t *o, char *err, int errlen)
{
    int flashes = 0, sds = 0;
    for (int i = 0; i < m->ndev; i++) {
        device_t *d = &m->dev[i];
        if (strcmp(d->type, "spi"))
            continue;
        spi_t *s = d->st;
        const cfg_item_t *it = item_of(m, d->name);
        char a[16];
        for (int k = 0; k < s->ncs && it && !cfg_list(it, "attach", k, a, sizeof a); k++) {
            if (!strcmp(a, "flash")) {
                s->slave[k] = flash_new(flashes++ ? NULL : o->flash);
            } else if (!strcmp(a, "sd")) {
                s->slave[k] = sd_new(sds++ ? NULL : o->sd, !o->sd_sc);
            } else if (strcmp(a, "none")) {
                snprintf(err, errlen, "%s: unknown attachment '%s'", d->name, a);
                return -1;
            }
        }
    }
    if (o->flash && !flashes) {
        snprintf(err, errlen, "--flash: the machine has no flash");
        return -1;
    }
    if (o->sd && !sds) {
        snprintf(err, errlen, "--sd: the machine has no SD card slot");
        return -1;
    }
    return 0;
}

void board_save(machine_t *m)
{
    for (int i = 0; i < m->ndev; i++)
        if (!strcmp(m->dev[i].type, "spi")) {
            spi_t *s = m->dev[i].st;
            for (int k = 0; k < 4; k++)
                if (s->slave[k])
                    s->slave[k]->save(s->slave[k]);
        }
}

/* The SPI slot with the attachment kind -> the SPI's state and the chip select */
static spi_t *slot_of(machine_t *m, const char *kind, int *cs)
{
    for (int i = 0; i < m->ndev; i++) {
        device_t *d = &m->dev[i];
        if (strcmp(d->type, "spi"))
            continue;
        spi_t *s = d->st;
        const cfg_item_t *it = item_of(m, d->name);
        char a[16];
        for (int k = 0; k < s->ncs && it && !cfg_list(it, "attach", k, a, sizeof a); k++)
            if (!strcmp(a, kind)) {
                *cs = k;
                return s;
            }
    }
    return NULL;
}

int board_has(machine_t *m, const char *kind)
{
    int cs;
    return slot_of(m, kind, &cs) != NULL;
}

int board_swap(machine_t *m, const char *kind, const char *image, int sd_sc,
               char *err, int errlen)
{
    int cs;
    spi_t *s = slot_of(m, kind, &cs);
    if (!s) {
        snprintf(err, errlen, "the machine has no %s", !strcmp(kind, "sd") ? "SD card slot" : kind);
        return -1;
    }
    spi_slave_t *n = !strcmp(kind, "sd") ? sd_new(image, !sd_sc) : flash_new(image);
    if (!n) {
        snprintf(err, errlen, "%s: cannot open", image ? image : kind);
        return -1;
    }
    int active = (s->cs >> cs) & 1;         /* (selected now: the new one too) */
    if (s->slave[cs]) {
        if (active)
            s->slave[cs]->select(s->slave[cs], 0);
        s->slave[cs]->save(s->slave[cs]);
        s->slave[cs]->destroy(s->slave[cs]);
    }
    s->slave[cs] = n;
    if (active)
        n->select(n, 1);
    return 0;
}

void board_free(machine_t *m)
{
    for (int i = 0; i < m->ndev; i++)
        if (!strcmp(m->dev[i].type, "spi")) {
            spi_t *s = m->dev[i].st;
            for (int k = 0; k < 4; k++)
                if (s->slave[k]) {
                    s->slave[k]->destroy(s->slave[k]);
                    s->slave[k] = NULL;
                }
        }
}

/* ------------------------------------------------------------ test bench */
const char *const bench_sets[] = {
    "soc.clock_hz=100000000", "kw11l.hz=1", "dl11.baud=6250000", NULL
};

typedef struct {
    device_t *buttons, *kbd;
    uint64_t toggle_at;
    int sent;
} bench_t;

static bench_t bench;

static uint16_t bench_rd(machine_t *m, device_t *d, uint32_t off)
{
    (void)m; (void)d; (void)off;
    return 0;
}

static void bench_event(machine_t *m, device_t *d)
{
    if (!bench.sent && m->cycles >= 5000) {         /* 50 us */
        bench.sent = 1;
        if (bench.kbd)
            ps2_send(m, bench.kbd, 0x5A);
    }
    while (bench.toggle_at <= m->cycles) {
        if (bench.buttons) {
            gpio_t *g = bench.buttons->st;
            gpio_set_pins(m, bench.buttons, g->ext ^ 1);
        }
        bench.toggle_at += 3000;
    }
    uint64_t next = bench.toggle_at;
    if (!bench.sent && next > 5000)
        next = 5000;
    machine_schedule(m, d, next);
}

int bench_setup(machine_t *m, char *err, int errlen)
{
    memset(&bench, 0, sizeof bench);
    for (int i = 0; i < m->ndev; i++) {
        device_t *d = &m->dev[i];
        if (!strcmp(d->name, "gpio0"))
            gpio_set_pins(m, d, 0xA0);
        else if (!strcmp(d->name, "buttons"))
            bench.buttons = d;
        else if (!strcmp(d->type, "ps2"))
            bench.kbd = d;
        else if (!strcmp(d->type, "spi"))
            ((spi_t *)d->st)->loop = 1;
        else if (!strcmp(d->type, "i2c"))
            i2c_eeprom(d, 0x50);
        else if (!strcmp(d->type, "sound")) {
            sound_t *s = d->st;
            s->track_pin = 1;
            s->pt = m->cycles;
            s->ptoggle = s->toggle;
            s->pw = s->wave;
        }
    }
    device_t *b = machine_add_dev(m, "bench", "bench", err, errlen);
    if (!b)
        return -1;
    b->rd = bench_rd;
    b->event = bench_event;
    bench.toggle_at = 3000;
    machine_schedule(m, b, 3000);
    return 0;
}

int bench_check(machine_t *m)
{
    int bad = 0;
    if (!m->cpu.halted) {
        fprintf(stderr, "[bench: FAIL: does not reach HALT]\n");
        bad++;
    }
    for (int i = 0; i < m->ndev; i++) {
        device_t *d = &m->dev[i];
        if (!strcmp(d->type, "timer") && ((tim_t *)d->st)->out_changes < 4) {
            fprintf(stderr, "[bench: FAIL: the timer output does not change]\n");
            bad++;
        } else if (!strcmp(d->type, "sound")) {
            /* the bench keeps looking for 20 bits of its UART after HALT */
            if (sound_pin_pulses(d, m->cycles + 20 * 16) < 10) {
                fprintf(stderr, "[bench: FAIL: the sound output does not move]\n");
                bad++;
            }
        } else if (!strcmp(d->type, "spi") && (((spi_t *)d->st)->cs_seen & 2)) {
            fprintf(stderr, "[bench: FAIL: SPI CS1 active]\n");
            bad++;
        } else if (!strcmp(d->type, "i2c")) {
            i2c_t *s = d->st;
            if (s->ee[020] != 021 || s->ee[021] != 042 || s->ee[022] != 063) {
                fprintf(stderr, "[bench: FAIL: the EEPROM does not hold what was written]\n");
                bad++;
            }
        }
    }
    if (!bad)
        fprintf(stderr, "[bench: ok]\n");
    return bad;
}

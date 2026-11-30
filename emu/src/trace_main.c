/* trace_main.c - Headless run of the functional CPU, for the lockstep check
 *
 *   emu-trace [options] prog.hex prog.init trace.out mem.out
 *
 * prog.hex: 32768 words in hex, one per line (address 0 first); prog.init:
 * R0-R6 and the PSW in hex. Flat 64 KB memory, as the core testbench
 * (sim/tb/tb_updp11_core.v). Options:
 *   --start PC      start address in octal (default 1000)
 *   --nxm LO HI     non-existent byte range [LO, HI), octal (also for fetches)
 *   --devices       the testbench devices: NXM at 177000-177377 and the
 *                   interrupt generator at 177400 (see below)
 *   --max N         stop after N steps (default 2000000)
 *   --noeis         without EIS (MUL, DIV, ASH, ASHC are reserved)
 *
 * The interrupt generator: a word write v to 177400 schedules a request after
 * v[15:4] steps with priority v[2:0]; the vector is the word at 177402 (bits
 * 8:2) when it fires. The request is held until the CPU takes it, at the next
 * instruction boundary where its priority is above the PSW's. (In the
 * testbench the count is in cycles; here it is in steps, a functional run.)
 *
 * The trace, one line per step (values in hex):
 *   T pc r0..r6 psw     after an instruction (or trap) at pc
 *   I vec pri           an interrupt is taken; the next T has the return pc
 *                       and the state after the entry
 *   S halted=.. waiting=.. steps=.. resets=.. irqs=..
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "cpu.h"

typedef struct {
    uint8_t mem[65536];
    unsigned nxm_lo, nxm_hi;    /* hi = 0: none */
    int devices;
    long irq_cnt;               /* steps until the request; -1 = none */
    int irq_req, irq_pri;
    uint16_t irq_vec;
} sys_t;

static int is_nxm(sys_t *s, uint16_t a)
{
    return s->nxm_hi && a >= s->nxm_lo && a < s->nxm_hi;
}

static int bus_rd(void *ctx, uint16_t a, int byte, int fetch, uint16_t *v)
{
    sys_t *s = ctx;
    (void)fetch;
    if (is_nxm(s, a))
        return 1;
    if (byte)
        *v = s->mem[a];
    else
        *v = (uint16_t)(s->mem[a] | (s->mem[(uint16_t)(a + 1)] << 8));
    return 0;
}

static int bus_wr(void *ctx, uint16_t a, int byte, uint16_t v)
{
    sys_t *s = ctx;
    if (is_nxm(s, a))
        return 1;
    if (byte) {
        s->mem[a] = (uint8_t)v;
    } else {
        s->mem[a] = (uint8_t)v;
        s->mem[(uint16_t)(a + 1)] = (uint8_t)(v >> 8);
        if (s->devices && a == 0177400) {
            s->irq_cnt = v >> 4;
            s->irq_pri = v & 7;
        }
    }
    return 0;
}

static void irq_tick(sys_t *s)
{
    if (s->irq_cnt == 0) {
        s->irq_req = 1;
        s->irq_vec = (uint16_t)((s->mem[0177402] | (s->mem[0177403] << 8)) & 0774);
        s->irq_cnt = -1;
    } else if (s->irq_cnt > 0) {
        s->irq_cnt--;
    }
}

static void put_state(FILE *f, uint16_t pc, const cpu_t *c)
{
    fprintf(f, "T %04x", pc);
    for (int i = 0; i < 7; i++)
        fprintf(f, " %04x", c->r[i]);
    fprintf(f, " %04x\n", c->psw);
}

static void usage(void)
{
    fprintf(stderr, "usage: emu-trace [--start PC] [--nxm LO HI] [--devices] [--max N] "
                    "prog.hex prog.init trace.out mem.out\n");
    exit(2);
}

int main(int argc, char **argv)
{
    static sys_t s;
    static cpu_t c;
    unsigned start = 01000;
    long max = 2000000;
    int eis = 1;
    const char *files[4];
    int nf = 0;

    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--start") && i + 1 < argc)
            start = (unsigned)strtoul(argv[++i], NULL, 8);
        else if (!strcmp(argv[i], "--nxm") && i + 2 < argc) {
            s.nxm_lo = (unsigned)strtoul(argv[++i], NULL, 8);
            s.nxm_hi = (unsigned)strtoul(argv[++i], NULL, 8);
        } else if (!strcmp(argv[i], "--devices")) {
            s.devices = 1;
            s.nxm_lo = 0177000;
            s.nxm_hi = 0177400;
        } else if (!strcmp(argv[i], "--noeis")) {
            eis = 0;
        } else if (!strcmp(argv[i], "--max") && i + 1 < argc)
            max = strtol(argv[++i], NULL, 10);
        else if (argv[i][0] == '-' || nf == 4)
            usage();
        else
            files[nf++] = argv[i];
    }
    if (nf != 4)
        usage();

    FILE *f = fopen(files[0], "r");
    if (!f) { perror(files[0]); return 1; }
    for (unsigned a = 0; a < 65536; a += 2) {
        unsigned w;
        if (fscanf(f, "%x", &w) != 1) { fprintf(stderr, "%s: short\n", files[0]); return 1; }
        s.mem[a] = (uint8_t)w;
        s.mem[a + 1] = (uint8_t)(w >> 8);
    }
    fclose(f);

    cpu_init(&c, &s, bus_rd, bus_wr);
    c.eis = (uint8_t)eis;
    f = fopen(files[1], "r");
    if (!f) { perror(files[1]); return 1; }
    for (int i = 0; i < 8; i++) {
        unsigned v;
        if (fscanf(f, "%x", &v) != 1) { fprintf(stderr, "%s: short\n", files[1]); return 1; }
        if (i < 7)
            c.r[i] = (uint16_t)v;
        else
            c.psw = (uint16_t)v;
    }
    fclose(f);
    c.r[7] = (uint16_t)start;
    s.irq_cnt = -1;

    FILE *t = fopen(files[2], "w");
    if (!t) { perror(files[2]); return 1; }
    static char tbuf[1 << 16];
    setvbuf(t, tbuf, _IOFBF, sizeof tbuf);

    long steps = 0, irqs = 0;
    while (!c.halted && steps < max) {
        if (s.irq_req && s.irq_pri > ((c.psw >> 5) & 7)) {
            uint16_t ret = c.r[7];
            fprintf(t, "I %04x %x\n", s.irq_vec, s.irq_pri);
            s.irq_req = 0;
            cpu_interrupt(&c, s.irq_vec);
            put_state(t, ret, &c);
            irqs++;
            steps++;
            irq_tick(&s);
            continue;
        }
        if (c.waiting) {
            if (!s.irq_req && s.irq_cnt < 0)
                break;                          /* nothing will wake it up */
            irq_tick(&s);
            steps++;
            continue;
        }
        cpu_step(&c);
        put_state(t, c.ipc, &c);
        steps++;
        irq_tick(&s);
    }
    fprintf(t, "S halted=%d waiting=%d steps=%ld resets=%u irqs=%ld\n",
            c.halted, c.waiting, steps, (unsigned)c.resets, irqs);
    fclose(t);

    f = fopen(files[3], "w");
    if (!f) { perror(files[3]); return 1; }
    for (unsigned a = 0; a < 65536; a += 2)
        fprintf(f, "%04x\n", s.mem[a] | (s.mem[a + 1] << 8));
    fclose(f);
    return 0;
}

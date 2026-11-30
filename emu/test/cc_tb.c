/* cc_tb.c - The cycle model (emu/src/cc*.c) in the world of
 * sim/tb/tb_updp11_core.v with -DUNIFIED and FAST = 1: a bus slave that
 * answers the cycle after each request, with no stall, the same reset
 * sequence, the optional devices (non-existent memory at 177000-177377 and the
 * interrupt generator at 177400) and the same trace:
 *   T pc r0..r6 psw cycle      an instruction (or trap entry) retires
 *   R                          the interrupt request rises
 *   I vec pri                  the core takes an interrupt
 *   S halted=.. cycles=.. ...
 *
 *   cc_tb [--devices] [--nxm LO HI] [--start PC] [--max N] prog.hex prog.init trace.out mem.out
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "cc.h"
#include "ctime.h"

static uint16_t mem[32768];
static int devices;
static unsigned nxm_lo, nxm_hi;

static int nxm(uint16_t a)
{
    return (devices && a >= 0177000 && a < 0177400) || (a >= nxm_lo && a < nxm_hi);
}

/* The dbus slave of the testbench, FAST */
#define QN 16
static uint16_t dq_d[QN];
static int dq_e[QN];
static unsigned dq_h, dq_t;
static int s_ack, s_err;
static uint16_t s_dat;
/* Interrupt generator */
static long irq_cnt = -1;
static int irq_req, irq_pri;
static uint16_t irq_vec;

static void slave_clock(const cc_bus_out_t *o, int irq_ack)
{
    if (s_ack || s_err)
        dq_h++;
    if (o->cyc && o->stb) {                     /* never stalls */
        uint16_t w = o->adr >> 1;
        dq_e[dq_t % QN] = nxm(o->adr);
        if (o->we) {
            if (!nxm(o->adr)) {
                if (o->sel & 1)
                    mem[w] = (uint16_t)((mem[w] & 0xFF00) | (o->dat & 0x00FF));
                if (o->sel & 2)
                    mem[w] = (uint16_t)((mem[w] & 0x00FF) | (o->dat & 0xFF00));
            }
            if (devices && w == 0x7F80 && o->sel == 3) {
                irq_cnt = o->dat >> 4;
                irq_pri = o->dat & 7;
            }
            dq_d[dq_t % QN] = 0xDEAD;
        } else
            dq_d[dq_t % QN] = mem[w];
        dq_t++;
    }
    if (dq_h != dq_t) {
        s_ack = !dq_e[dq_h % QN];
        s_err = dq_e[dq_h % QN];
        s_dat = dq_d[dq_h % QN];
    } else {
        s_ack = s_err = 0;
    }
    if (irq_ack)
        irq_req = 0;
    if (irq_cnt == 0) {
        irq_req = 1;
        irq_vec = mem[0x7F81] & 0774;
        irq_cnt = -1;
    } else if (irq_cnt > 0)
        irq_cnt--;
}

int main(int argc, char **argv)
{
    unsigned start = 01000;
    long max = 200000;
    const char *files[4];
    int nf = 0, notrace = 0;
    const char *calib = NULL;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--notrace"))
            notrace = 1;
        else if (!strcmp(argv[i], "--calibrate") && i + 1 < argc)
            calib = argv[++i];
        else if (!strcmp(argv[i], "--devices"))
            devices = 1;
        else if (!strcmp(argv[i], "--nxm") && i + 2 < argc) {
            nxm_lo = (unsigned)strtoul(argv[++i], NULL, 8);
            nxm_hi = (unsigned)strtoul(argv[++i], NULL, 8);
        } else if (!strcmp(argv[i], "--start") && i + 1 < argc)
            start = (unsigned)strtoul(argv[++i], NULL, 8);
        else if (!strcmp(argv[i], "--max") && i + 1 < argc)
            max = strtol(argv[++i], NULL, 10);
        else if (nf < 4)
            files[nf++] = argv[i];
    }
    if (nf != 4) {
        fprintf(stderr, "usage: cc_tb [--devices] [--nxm LO HI] [--start PC] [--max N] "
                        "prog.hex prog.init trace.out mem.out\n");
        return 2;
    }
    FILE *f = fopen(files[0], "r");
    for (int i = 0; f && i < 32768; i++) {
        unsigned w;
        if (fscanf(f, "%x", &w) != 1)
            return 1;
        mem[i] = (uint16_t)w;
    }
    if (f)
        fclose(f);
    unsigned init[8] = { 0 };
    f = fopen(files[1], "r");
    for (int i = 0; f && i < 8; i++)
        if (fscanf(f, "%x", &init[i]) != 1)
            return 1;
    if (f)
        fclose(f);

    static cc_core_t core;
    cc_core_t *c = &core;
    memset(c, 0, sizeof *c);
    cc_reset(c, (uint16_t)start, 0340);
    for (int i = 0; i < 7; i++)
        c->rf[i] = (uint16_t)init[i];

    cc_bus_in_t in = { 0 };
    cc_bus_out_t out;
    /* the first edge after the reset; then the PSW through the back door */
    in.ack = s_ack; in.err = s_err; in.dat = s_dat; in.irq_req = irq_req; in.irq_pri = irq_pri;
    in.irq_vec = irq_vec;
    cc_cycle(c, &in, &out);
    slave_clock(&out, c->irq_ack);
    c->psw = (uint16_t)init[7];

    FILE *t = fopen(files[2], "w");
    long i, retired = 0, resets = 0, irqs = 0;
    int irq_q = 0, done = 0, irq_entry = 0;
    unsigned pen = 0;
    ct_cal_t *cal = calib ? ct_cal_new() : NULL;
    for (i = 0; i < max && !done; i++) {
        in.ack = s_ack; in.err = s_err; in.dat = s_dat; in.stall = 0;
        in.irq_req = irq_req; in.irq_pri = irq_pri; in.irq_vec = irq_vec;
        int req_now = irq_req;
        cc_cycle(c, &in, &out);
        if (c->bus_init)
            resets++;
        if (req_now && !irq_q)
            fprintf(t, "R\n");
        irq_q = req_now;
        if (c->irq_ack) {
            fprintf(t, "I %04x %x\n", irq_vec, irq_pri);
            irqs++;
            irq_entry = 1;
        }
        pen += (unsigned)c->eis_started;
        if (cal && c->retired) {
            ct_cal_retire(cal, c->retired_pc, irq_entry ? 0000003 : mem[c->retired_pc >> 1],
                          (uint64_t)i, pen);
            pen = 0;
            irq_entry = 0;
        }
        slave_clock(&out, c->irq_ack);
        if (c->retired && notrace)
            retired++;
        else if (c->retired) {
            fprintf(t, "T %04x %04x %04x %04x %04x %04x %04x %04x %04x %ld\n", c->retired_pc,
                    c->rf[0], c->rf[1], c->rf[2], c->rf[3], c->rf[4], c->rf[5], c->rf[6], c->psw, i);
            retired++;
        }
        if (c->halted)
            done = 1;
    }
    fprintf(t, "S halted=%d cycles=%ld instructions=%ld uops=0 resets=%ld irqs=%ld\n",
            c->halted, i, retired, resets, irqs);
    fclose(t);
    if (cal) {
        FILE *cf = fopen(calib, "w");
        ct_cal_write(cal, cf);
        fclose(cf);
        ct_cal_free(cal);
    }
    f = fopen(files[3], "w");
    for (int k = 0; k < 32768; k++)
        fprintf(f, "%04x\n", mem[k]);
    fclose(f);
    return 0;
}

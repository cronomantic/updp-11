/* machine_exact.c - Exact mode: the machine runs on the cycle model.
 *
 * The SoC as the generated Verilog builds it (rtl/soc/updp11_soc_*.v):
 *   core (cc_core.c) -> [debugger arbiter: idle, transparent]
 *   -> mapping registers (16-bit address -> physical)
 *   -> with SRAM: the cache (cc_mem.c), which goes to the serial SRAM for the
 *      RAM and to the decoder for the rest, one at a time
 *   -> decoder (updp11_wb_dec, all slaves of fixed latency: the answer comes
 *      on the next cycle) -> the devices of the emulator.
 * One iteration is one clock cycle: m->cycles counts real cycles, and the
 * devices see the CPU's accesses on the cycle the hardware does them.
 */
#include <stdio.h>
#include <stdlib.h>

#include "cc.h"
#include "cc_mem.h"
#include "ctime.h"
#include "machine.h"

struct exact {
    cc_core_t core;
    int sram;
    cc_cache_t cache;
    cc_sqi_t sqi;
    uint8_t *old_ram;
    int dec_ack, dec_err;       /* decoder response registers (from the slaves) */
    uint16_t dec_dat;
    uint8_t fio;                /* mapping: the frame of page n is the I/O frame (registered) */
    FILE *trace;
    /* calibration of the fast mode (--calibrate) */
    ct_cal_t *cal;
    FILE *cal_file;
    unsigned pen;               /* cycles of memory and EIS since the last retirement */
    int ev_kind, ev_cycles, prev_st;
    int irq_entry;              /* the next retirement is an interrupt entry */
};

int machine_calibrate(machine_t *m, const char *path, char *err, int errlen)
{
    struct exact *x = m->x;
    if (!x || !(x->cal_file = fopen(path, "w"))) {
        snprintf(err, errlen, "%s: cannot write (and --calibrate needs --exact)", path);
        return -1;
    }
    x->cal = ct_cal_new();
    x->ev_kind = -1;
    return 0;
}

int machine_exact(machine_t *m, const char *cctrace, char *err, int errlen)
{
    struct exact *x = calloc(1, sizeof *x);
    const cfg_item_t *mem = cfg_find(&m->cfg, "memory"), *cpu = cfg_find(&m->cfg, "cpu");
    if (!cfg_num(cpu, "eis", 1)) {
        snprintf(err, errlen, "exact mode: only with EIS (the cycle model has it)");
        free(x);
        return -1;
    }
    x->sram = (int)cfg_num(mem, "sram", 0);
    if (x->sram) {
        uint32_t top = m->mapping ? m->io_base : m->ram_top;
        cc_cache_init(&x->cache, m->paw, top, (int)cfg_num(mem, "cache_kb", 8));
        /* (its timing is the serial SRAM's; its size, the whole physical space) */
        cc_sqi_init(&x->sqi, (int)cfg_num(mem, "sqi_half", 1),
                    (int)cfg_num(mem, "sqi_init", m->clock_hz / 5000),
                    1u << (m->paw > 18 ? m->paw : 18));
        /* the RAM is the SRAM: what the loaders put in m->ram goes there */
        memcpy(x->sqi.mem, m->ram, m->ram_top);
        x->old_ram = m->ram;
        m->ram = x->sqi.mem;
    }
    if (cctrace && !(x->trace = fopen(cctrace, "w"))) {
        snprintf(err, errlen, "%s: cannot write", cctrace);
        return -1;
    }
    memset(&x->core, 0, sizeof x->core);
    cc_reset(&x->core, m->cpu.r[7], m->cpu.psw);
    for (int i = 0; i < 7; i++)
        x->core.rf[i] = m->cpu.r[i];
    m->x = x;
    return 0;
}

void machine_exact_free(machine_t *m)
{
    struct exact *x = m->x;
    if (!x)
        return;
    if (x->sram) {
        m->ram = x->old_ram;
        cc_cache_free(&x->cache);
        cc_sqi_free(&x->sqi);
    }
    if (x->trace)
        fclose(x->trace);
    if (x->cal) {
        ct_cal_write(x->cal, x->cal_file);
        fclose(x->cal_file);
        ct_cal_free(x->cal);
    }
    free(x);
    m->x = NULL;
}

int machine_exact_peek(machine_t *m, uint32_t pa, uint16_t *v)
{
    struct exact *x = m->x;
    if (x->sram)
        cc_cache_peek(&x->cache, &x->sqi, pa, v);
    else
        *v = (uint16_t)(m->ram[pa & ~1u] | m->ram[(pa & ~1u) + 1] << 8);
    return 0;
}

/* A transaction on the decoder, at the edge it is accepted: the slave
 * registers its answer for the next cycle */
static void decoder(machine_t *m, struct exact *x, uint32_t pa, int we, int sel, uint16_t dat)
{
    pa &= ~1u;
    x->dec_ack = 1;
    x->dec_err = 0;
    if (pa < m->ram_top && !x->sram) {          /* block RAM */
        if (we) {
            if (sel & 1)
                m->ram[pa] = (uint8_t)dat;
            if (sel & 2)
                m->ram[pa + 1] = (uint8_t)(dat >> 8);
        } else
            x->dec_dat = (uint16_t)(m->ram[pa] | m->ram[pa + 1] << 8);
        return;
    }
    device_t *d = machine_dev_at(m, pa);
    if (!d) {
        x->dec_ack = 0;
        x->dec_err = 1;
        m->bus_errors++;
        return;
    }
    if (we) {
        if (d->wr)
            d->wr(m, d, pa - d->base, sel, dat);
    } else
        x->dec_dat = d->rd(m, d, pa - d->base);
}

void machine_run_exact(machine_t *m, uint64_t until, volatile int *stop)
{
    struct exact *x = m->x;
    cc_core_t *c = &x->core;
    m->brk = BRK_NONE;
    while (m->cycles < until && !*stop) {
        if (m->cycles >= m->next)
            machine_events(m);
        if (c->halted) {
            m->brk = BRK_HALT;
            m->cpu.halted = 1;
            break;
        }
        /* Interrupt controller (updp11_intc): the highest priority, the lowest index */
        int best = -1, pri = 0;
        for (int i = m->nirq - 1; i >= 0; i--)
            if (m->irq_req[i] && m->irq_pri[i] >= pri) {
                best = i;
                pri = m->irq_pri[i];
            }
        cc_bus_in_t in = { 0 };
        in.irq_req = best >= 0;
        in.irq_pri = pri;
        in.irq_vec = best >= 0 ? m->irq_vec[best] : 0;
        if (x->sram) {
            in.ack = x->cache.s_ack;
            in.err = x->cache.s_err;
            in.dat = x->cache.s_dat;
            in.stall = x->cache.stall_r;
        } else {
            in.ack = x->dec_ack;
            in.err = x->dec_err;
            in.dat = x->dec_dat;
        }
        cc_bus_out_t out;
        cc_cycle(c, &in, &out);
        if (c->irq_ack && best >= 0) {
            m->irq_req[best] = 0;
            m->irqs_taken++;
            x->irq_entry = 1;
        }
        if (x->cal) {
            /* memory events: the cache away from serving the CPU (states:
             * 0 INV, 1 RUN, 2 UNC, 3 MTAG ... 5 WB0 ... 9 DONE, 10 REPLAY) */
            /* the cache does not serve the CPU: stalled (an uncached access
             * is accepted in RUN with stall up) or away from RUN */
            int st = x->sram ? x->cache.st : 1;
            int busy = x->sram && st != 0 && (st != 1 || x->cache.stall_r);
            if (busy) {
                x->pen++;
                if (x->ev_kind < 0 || (x->ev_kind == CT_UNC && st >= 3))
                    x->ev_kind = st >= 3 ? CT_MISS : CT_UNC;
                if (st == 5)
                    x->ev_kind = CT_MISS_DIRTY;
                x->ev_cycles++;
            } else if (x->ev_kind >= 0) {
                ct_cal_event(x->cal, x->ev_kind, (unsigned)x->ev_cycles);
                x->ev_kind = -1;
                x->ev_cycles = 0;
            }
            x->pen += (unsigned)c->eis_started;
        }

        /* Mapping registers: the physical address of this request */
        uint32_t pa = machine_translate(m, out.adr);
        unsigned page = out.adr >> 13;
        int io = m->mapping ? (m->map_en ? (x->fio >> page) & 1 : page == 7) : pa >= m->io_base;
        uint8_t fio_n = 0;
        for (int p = 0; p < 8; p++)
            if (((uint32_t)m->frame[p] << 13) == m->io_base)
                fio_n |= (uint8_t)(1 << p);

        if (x->sram) {
            cc_cache_t *k = &x->cache;
            /* the values before the edge, for the decoder and the SQI */
            int mreq = k->m_cyc && k->m_stb, mwe = k->m_we, msel = k->m_sel;
            uint32_t madr = k->m_adr;
            uint16_t mdat = k->m_dat;
            int qs = k->q_start, qwe = k->q_we;
            uint32_t qa = k->q_addr;
            uint16_t dq = k->d_q;
            cc_cache_in_t ci = {
                .s_cyc = out.cyc, .s_stb = out.stb, .s_we = out.we, .s_sel = out.sel, .s_io = io,
                .s_adr = pa, .s_dat = out.dat, .m_ack = x->dec_ack, .m_err = x->dec_err,
                .m_stall = 0, .m_dat = x->dec_dat, .q_ready = x->sqi.ready,
                .q_busy = cc_sqi_busy(&x->sqi), .q_wnext = x->sqi.wnext,
                .q_rvalid = x->sqi.rvalid, .q_rdata = x->sqi.rdata
            };
            cc_cache_clock(k, &ci);
            cc_sqi_clock(&x->sqi, qs, qwe, qa, dq);
            if (mreq)
                decoder(m, x, madr, mwe, msel, mdat);
            else
                x->dec_ack = x->dec_err = 0;
        } else {
            if (out.cyc && out.stb)
                decoder(m, x, pa, out.we, out.sel, out.dat);
            else
                x->dec_ack = x->dec_err = 0;
        }
        x->fio = fio_n;
        if (c->bus_init)
            machine_bus_init(m);

        /* The architectural view, for the debugger */
        m->cpu.waiting = (uint8_t)c->waiting;
        if (c->retired) {
            for (int i = 0; i < 7; i++)
                m->cpu.r[i] = c->rf[i];
            m->cpu.psw = c->psw;
            m->cpu.ipc = c->retired_pc;
            m->cpu.r[7] = c->retired_npc;
            m->cpu.instret++;
            if (x->trace)
                fprintf(x->trace, "T %04x %llu\n", c->retired_pc, (unsigned long long)m->cycles);
            if (x->cal) {
                uint16_t ir = 0000003;          /* an interrupt entry: the shape of a trap */
                if (!x->irq_entry)
                    machine_vread(m, c->retired_pc, &ir);
                x->irq_entry = 0;
                ct_cal_retire(x->cal, c->retired_pc, ir, m->cycles, x->pen);
                x->pen = 0;
            }
            if (m->trace)
                m->trace(m, m->trace_ctx);
        }
        m->cycles++;
        if (c->retired && m->steps > 0 && --m->steps == 0) {
            m->brk = BRK_STEPS;
            break;
        }
    }
}

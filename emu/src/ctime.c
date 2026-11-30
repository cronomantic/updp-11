/* ctime.c - Timing of the calibrated fast mode (see ctime.h) */
#include "ctime.h"

#include <stdlib.h>
#include <string.h>

#include "cc.h"

enum { C_OPER, C_TRAP, C_RTI, C_RTS, C_MARK, C_SOB, C_BCC, C_ONE };

uint32_t ct_key(uint16_t ir, int taken)
{
    cc_pd_t p;
    cc_predecode_ir(ir, &p);
    unsigned eis = p.is_eis ? (unsigned)(p.aluop & 3) + 1 : 0;
    return (uint32_t)p.cls | (uint32_t)(p.pres & 0xFFFF) << 3 | (uint32_t)(taken != 0) << 19 |
           eis << 20;
}

int ct_taken(uint16_t ir, uint16_t pc, uint16_t npc)
{
    return npc != (uint16_t)(pc + 2 * cc_ilen(ir));
}

int ct_eis_edges(int op, uint16_t ra, uint16_t ph, uint16_t pl)
{
    if (op == 0)
        return 2;
    if (op == 1) {
        if (ra == 0)
            return 2;
        uint32_t d = (uint32_t)ph << 16 | pl;
        uint32_t dmag = (ph & 0x8000) ? (uint32_t)(0 - d) : d;
        uint16_t mag = (ra & 0x8000) ? (uint16_t)(0 - ra) : ra;
        return (dmag >> 16) >= mag ? 3 : 20;
    }
    int k = ra & 077;
    int cnt = (k & 040) ? ((64 - k) & 077) : k;
    return 3 + (cnt > 1 ? cnt : 1);
}

/* ---------------------------------------------------------- calibration */
#define CAL_N 8192

struct ct_cal {
    struct {
        uint32_t key;
        int used;
        double sum;
        uint64_t n;
    } cell[CAL_N];
    double ev_sum[3];
    uint64_t ev_n[3];
    int have_prev;
    uint16_t prev_pc, prev_ir;
    uint64_t prev_cycle;
    double prev_cost;
};

ct_cal_t *ct_cal_new(void)
{
    return calloc(1, sizeof(ct_cal_t));
}

void ct_cal_free(ct_cal_t *c)
{
    free(c);
}

static void add(ct_cal_t *c, uint32_t key, double v)
{
    unsigned h = (key * 2654435761u) % CAL_N;
    while (c->cell[h].used && c->cell[h].key != key)
        h = (h + 1) % CAL_N;
    c->cell[h].used = 1;
    c->cell[h].key = key;
    c->cell[h].sum += v;
    c->cell[h].n++;
}

void ct_cal_retire(ct_cal_t *c, uint16_t pc, uint16_t ir, uint64_t cycle, unsigned pen)
{
    /* the previous instruction is complete now that we know where it went */
    if (c->have_prev)
        add(c, ct_key(c->prev_ir, ct_taken(c->prev_ir, c->prev_pc, pc)), c->prev_cost);
    double cost = c->have_prev ? (double)(cycle - c->prev_cycle) - pen : 0;
    c->have_prev = 1;
    c->prev_pc = pc;
    c->prev_ir = ir;
    c->prev_cycle = cycle;
    c->prev_cost = cost;
}

void ct_cal_event(ct_cal_t *c, int kind, unsigned cycles)
{
    c->ev_sum[kind] += cycles;
    c->ev_n[kind]++;
}

void ct_cal_write(ct_cal_t *c, FILE *f)
{
    static const char *const EV[3] = { "miss", "miss_dirty", "uncached" };
    for (int k = 0; k < 3; k++)
        fprintf(f, "event %s %.0f %llu\n", EV[k], c->ev_sum[k], (unsigned long long)c->ev_n[k]);
    for (int i = 0; i < CAL_N; i++)
        if (c->cell[i].used)
            fprintf(f, "shape %u %.0f %llu\n", c->cell[i].key, c->cell[i].sum,
                    (unsigned long long)c->cell[i].n);
}

/* ------------------------------------------------------------ fast mode */
/* A shape that the calibration did not see: one cycle per micro-op, plus
 * the refill of the fetch unit after a jump */
static unsigned fallback(uint16_t ir, int taken)
{
    cc_pd_t p;
    cc_predecode_ir(ir, &p);
    unsigned uops = 0;
    for (unsigned v = p.pres & 0xFFFF; v; v &= v - 1)
        uops++;
    return (uops ? uops : 1) * 256 + (taken ? 3 * 256 : 0);
}

static int lookup(const ct_entry_t *tab, int n, uint32_t key, unsigned *cost)
{
    for (int i = 0; i < n; i++)
        if (tab[i].key == key) {
            *cost = tab[i].cost;
            return 1;
        }
    return 0;
}

void ct_costs_build(ct_costs_t *t, int cache)
{
    const ct_entry_t *mine = cache ? ct_table_cache : ct_table_ram;
    const ct_entry_t *other = cache ? ct_table_ram : ct_table_cache;
    int nm = cache ? ct_table_cache_n : ct_table_ram_n;
    int no = cache ? ct_table_ram_n : ct_table_cache_n;
    uint64_t scale = ct_scale[cache != 0] ? ct_scale[cache != 0] : 65536;
    for (int k = 0; k < 3; k++)
        t->pen[k] = (unsigned)(ct_penalty[k] * scale >> 16);
    uint32_t keys[2];
    for (unsigned ir = 0; ir < 65536; ir++) {
        keys[0] = ct_key((uint16_t)ir, 0);
        keys[1] = keys[0] | 1u << 19;               /* taken */
        for (int taken = 0; taken < 2; taken++) {
            unsigned cost;
            if (!lookup(mine, nm, keys[taken], &cost) && !lookup(other, no, keys[taken], &cost))
                cost = fallback((uint16_t)ir, taken);
            cost = (unsigned)(cost * scale >> 16);
            t->base[ir][taken] = (uint16_t)(cost > 65535 ? 65535 : cost);
        }
    }
}

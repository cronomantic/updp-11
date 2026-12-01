/* cc_mem.c - The memory system of the cycle model: the write-back cache and
 * the serial SRAM controller, translations of rtl/soc/updp11_cache.v and
 * rtl/periph/updp11_sqi.v. The cache keeps its tag and data memories (it hits
 * or misses as the hardware does); the SQI keeps the contents of the 23AA02M
 * (256 KB) instead of its pins. */
#include <stdlib.h>

#include "cc_mem.h"

/* ================================================================ cache */
enum { ST_INV, ST_RUN, ST_UNC, ST_MTAG, ST_MCHK, ST_WB0, ST_WB, ST_RF0, ST_RF, ST_DONE, ST_REPLAY };

void cc_cache_init(cc_cache_t *k, int paw, uint32_t top, int kb)
{
    memset(k, 0, sizeof *k);
    k->paw = paw;
    k->qmask = (1u << (paw > 18 ? paw : 18)) - 1;   /* q_addr: 18 bits, or more */
    k->top = top;
    int aw = 0;
    while ((1 << aw) < kb * 1024)
        aw++;
    k->aw = aw;
    k->iw = aw - 4;
    k->tw = paw - aw;
    k->dlo = calloc((size_t)1 << (aw - 1), 1);
    k->dhi = calloc((size_t)1 << (aw - 1), 1);
    k->tmem = calloc((size_t)1 << k->iw, sizeof *k->tmem);
    cc_cache_reset(k);
}

void cc_cache_free(cc_cache_t *k)
{
    free(k->dlo);
    free(k->dhi);
    free(k->tmem);
}

void cc_cache_reset(cc_cache_t *k)
{
    k->st = ST_INV;
    k->stall_r = 1;
    k->inv = 0;
    k->b_v = 0;
    k->n_v = 0;
    k->m_cyc = 0;
    k->m_stb = 0;
    k->s_ack = k->s_err = 0;
    k->d_we = 0;
    k->t_we = 0;
    k->q_start = 0;
    k->lw_v = k->lw2_v = 0;
}

#define BIT(v, n) (((v) >> (n)) & 1)

void cc_cache_clock(cc_cache_t *k, const cc_cache_in_t *in)
{
    unsigned tw = (unsigned)k->tw, iw = (unsigned)k->iw, aw = (unsigned)k->aw;
    unsigned t_valid = BIT(k->t_q, tw + 1), t_dirty = BIT(k->t_q, tw);
    unsigned t_tag = k->t_q & ((1u << tw) - 1);
    int s_req = in->s_cyc && in->s_stb;
    int accept = s_req && !k->stall_r;
    int s_cached = k->paw > 16 ? !in->s_io : in->s_adr < k->top;
    unsigned b_idx = (k->b_adr >> 4) & ((1u << iw) - 1);
    unsigned b_word = (k->b_adr >> 1) & 7;
    unsigned b_tag = (k->b_adr >> aw) & ((1u << tw) - 1);
    int hit = t_valid && t_tag == b_tag;
    unsigned bw = b_idx << 3 | b_word;
    int lw_hit = k->lw_v && k->lw_a == bw, lw2_hit = k->lw2_v && k->lw2_a == bw;
    uint16_t b_rd = (uint16_t)(((lw_hit && (k->lw_s & 2)) ? (k->lw_d & 0xFF00) :
                                (lw2_hit && (k->lw2_s & 2)) ? (k->lw2_d & 0xFF00) : (k->d_q & 0xFF00)) |
                               ((lw_hit && (k->lw_s & 1)) ? (k->lw_d & 0xFF) :
                                (lw2_hit && (k->lw2_s & 1)) ? (k->lw2_d & 0xFF) : (k->d_q & 0xFF)));
    /* memory read addresses */
    unsigned d_ra = (in->s_adr >> 1) & ((1u << (aw - 1)) - 1);
    unsigned t_ra = (in->s_adr >> 4) & ((1u << iw) - 1);
    switch (k->st) {
    case ST_MTAG: case ST_MCHK: case ST_WB0:
        d_ra = b_idx << 3;
        t_ra = b_idx;
        break;
    case ST_WB:
        d_ra = b_idx << 3 | k->wi;
        break;
    case ST_REPLAY:
        d_ra = (k->n_adr >> 1) & ((1u << (aw - 1)) - 1);
        t_ra = (k->n_adr >> 4) & ((1u << iw) - 1);
        break;
    default:
        break;
    }

    /* ---- the memories (they use the registered write port) */
    uint16_t d_q_n = (uint16_t)(k->dhi[d_ra] << 8 | k->dlo[d_ra]);
    unsigned t_q_n = k->tmem[t_ra];
    if (k->d_we & 1)
        k->dlo[k->d_wa] = (uint8_t)k->d_wd;
    if (k->d_we & 2)
        k->dhi[k->d_wa] = (uint8_t)(k->d_wd >> 8);
    if (k->t_we)
        k->tmem[k->t_wa] = (uint16_t)k->t_wd;

    /* ---- the state machine (registers: next values) */
    int s_ack = 0, s_err = 0, d_we = 0, t_we = 0, q_start = 0, lw_v = 0;
    int lw2_v = k->lw_v;
    unsigned lw2_a = k->lw_a, lw2_s = k->lw_s;
    uint16_t lw2_d = k->lw_d;
    switch (k->st) {
    case ST_INV: {
        unsigned top = BIT(k->inv, iw);
        k->t_wa = k->inv & ((1u << iw) - 1);
        k->t_wd = 0;
        t_we = !top;
        k->inv++;
        if (top) {
            k->st = ST_RUN;
            k->stall_r = 0;
        }
        break;
    }
    case ST_RUN: {
        int b_miss = k->b_v && k->b_c && !hit;
        if (k->b_v && k->b_c) {
            if (hit) {
                s_ack = 1;
                k->s_dat = b_rd;
                if (k->b_we) {
                    k->d_wa = bw;
                    k->d_wd = k->b_dat;
                    d_we = k->b_sel;
                    lw_v = 1;
                    k->lw_a = bw;
                    k->lw_d = k->b_dat;
                    k->lw_s = k->b_sel;
                    if (!t_dirty) {
                        k->t_wa = b_idx;
                        k->t_wd = 3u << tw | b_tag;
                        t_we = 1;
                    }
                }
            } else {
                k->st = ST_MTAG;
                k->stall_r = 1;
            }
        } else if (k->b_v && !k->b_c) {
            k->st = ST_UNC;
            k->m_cyc = 1;
            k->m_stb = 1;
            k->m_we = k->b_we;
            k->m_adr = k->b_adr;
            k->m_sel = k->b_sel;
            k->m_dat = k->b_dat;
        }
        if (accept) {
            if (b_miss) {
                k->n_v = 1;
                k->n_we = in->s_we;
                k->n_c = s_cached;
                k->n_adr = in->s_adr;
                k->n_sel = in->s_sel;
                k->n_dat = in->s_dat;
            } else {
                k->b_v = 1;
                k->b_we = in->s_we;
                k->b_c = s_cached;
                k->b_adr = in->s_adr;
                k->b_sel = in->s_sel;
                k->b_dat = in->s_dat;
                if (!s_cached)
                    k->stall_r = 1;
            }
        } else if (!b_miss)
            k->b_v = 0;
        break;
    }
    case ST_UNC:
        if (k->m_stb && !in->m_stall)
            k->m_stb = 0;
        if (in->m_ack || in->m_err) {
            k->m_cyc = 0;
            k->m_stb = 0;
            s_ack = in->m_ack;
            s_err = in->m_err;
            k->s_dat = in->m_dat;
            k->b_v = 0;
            k->st = ST_RUN;
            k->stall_r = 0;
        }
        break;
    case ST_MTAG:
        k->st = ST_MCHK;
        break;
    case ST_MCHK:
        k->vtag = t_tag;
        k->vdirty = t_valid && t_dirty;
        if (in->q_ready && !in->q_busy)
            k->st = (t_valid && t_dirty) ? ST_WB0 : ST_RF0;
        break;
    case ST_WB0:
        q_start = 1;
        k->q_we = 1;
        k->q_addr = (k->vtag << aw | b_idx << 4) & k->qmask;
        k->wi = 0;
        k->st = ST_WB;
        break;
    case ST_WB:
        if (in->q_wnext)
            k->wi = (k->wi + 1) & 7;
        if (!in->q_busy && !k->q_start)
            k->st = ST_RF0;
        break;
    case ST_RF0:
        q_start = 1;
        k->q_we = 0;
        k->q_addr = (b_tag << aw | b_idx << 4) & k->qmask;
        k->ri = 0;
        k->st = ST_RF;
        break;
    case ST_RF:
        if (in->q_rvalid) {
            k->d_wa = b_idx << 3 | k->ri;
            d_we = 3;
            if (k->ri == b_word) {
                k->rword = in->q_rdata;
                k->d_wd = k->b_we ? (uint16_t)(((k->b_sel & 2) ? (k->b_dat & 0xFF00) : (in->q_rdata & 0xFF00)) |
                                               ((k->b_sel & 1) ? (k->b_dat & 0xFF) : (in->q_rdata & 0xFF)))
                                  : in->q_rdata;
            } else
                k->d_wd = in->q_rdata;
            k->ri = (k->ri + 1) & 7;
        }
        if (!in->q_busy && !k->q_start) {
            k->t_wa = b_idx;
            k->t_wd = 1u << (tw + 1) | (unsigned)k->b_we << tw | b_tag;
            t_we = 1;
            k->st = ST_DONE;
        }
        break;
    case ST_DONE:
        s_ack = 1;
        k->s_dat = k->rword;
        k->b_v = 0;
        if (k->n_v)
            k->st = ST_REPLAY;
        else {
            k->st = ST_RUN;
            k->stall_r = 0;
        }
        break;
    case ST_REPLAY:
        k->b_v = 1;
        k->b_we = k->n_we;
        k->b_c = k->n_c;
        k->b_adr = k->n_adr;
        k->b_sel = k->n_sel;
        k->b_dat = k->n_dat;
        k->n_v = 0;
        k->st = ST_RUN;
        k->stall_r = !k->n_c;
        break;
    default:
        k->st = ST_RUN;
    }
    k->s_ack = s_ack;
    k->s_err = s_err;
    k->d_we = d_we;
    k->t_we = t_we;
    k->q_start = q_start;
    k->lw_v = lw_v;
    k->lw2_v = lw2_v;
    k->lw2_a = lw2_a;
    k->lw2_d = lw2_d;
    k->lw2_s = lw2_s;
    k->d_q = d_q_n;
    k->t_q = t_q_n;
}

/* A word as the CPU would read it: from the cache if the line is there */
int cc_cache_peek(const cc_cache_t *k, const cc_sqi_t *q, uint32_t pa, uint16_t *v)
{
    unsigned aw = (unsigned)k->aw, iw = (unsigned)k->iw, tw = (unsigned)k->tw;
    unsigned idx = (pa >> 4) & ((1u << iw) - 1), tag = (pa >> aw) & ((1u << tw) - 1);
    unsigned t = k->tmem[idx];
    if (BIT(t, tw + 1) && (t & ((1u << tw) - 1)) == tag) {
        unsigned w = (pa >> 1) & ((1u << (aw - 1)) - 1);
        *v = (uint16_t)(k->dhi[w] << 8 | k->dlo[w]);
        return 1;
    }
    *v = (uint16_t)(q->mem[pa & q->amask] | q->mem[(pa & q->amask) + 1] << 8);
    return 0;
}

/* ================================================================== SQI */
enum { S_WAIT, S_RST, S_GAP1, S_EQIO, S_GAP2, S_IDLE, S_HDR, S_DUMMY, S_DATA, S_END, S_GAP,
       S_WRSR, S_GAP3 };

void cc_sqi_init(cc_sqi_t *q, int half, int init_cyc, uint32_t bytes)
{
    memset(q, 0, sizeof *q);
    q->half = half;
    q->init_cyc = init_cyc;
    q->mem = calloc(bytes, 1);
    q->amask = (bytes - 1) & ~1u;
    cc_sqi_reset(q);
}

void cc_sqi_free(cc_sqi_t *q)
{
    free(q->mem);
}

void cc_sqi_reset(cc_sqi_t *q)
{
    q->st = S_WAIT;
    q->wait_c = 0;
    q->ready = 0;
    q->cs_n = 1;
    q->sck = 0;
    q->h = 0;
    q->rvalid = 0;
    q->wnext = 0;
}

/* The SQI state machine, without the pins: the data goes to / comes from mem
 * (a READ word is the one the SRAM would send; a WRITE word is stored when
 * the controller takes it) */
void cc_sqi_clock(cc_sqi_t *q, int start, int we, uint32_t addr, uint16_t wdata)
{
    int last_h = q->h == 2 * q->half - 1, launch = q->h == 0, rise = q->h == q->half;
    int rvalid = 0, wnext = 0;
    int active = q->st == S_RST || q->st == S_EQIO || q->st == S_WRSR || q->st == S_HDR ||
                 q->st == S_DUMMY || q->st == S_DATA;
    int h_n = q->h;
    if (active) {
        h_n = last_h ? 0 : q->h + 1;
        if (launch)
            q->sck = 0;
        if (rise)
            q->sck = 1;
    }
    switch (q->st) {
    case S_WAIT:
        q->wait_c = (q->wait_c + 1) & 0xFFFF;
        if (((q->wait_c - 1) & 0xFFFF) == (unsigned)(q->init_cyc & 0xFFFF)) {
            q->st = S_RST;
            q->cs_n = 0;
            q->per = 8;
            h_n = 0;
        }
        break;
    case S_RST:
    case S_EQIO:
    case S_WRSR:
        if (last_h) {
            q->per--;
            if (q->per == 0)
                q->st = q->st == S_RST ? S_GAP1 : q->st == S_EQIO ? S_GAP2 : S_GAP3;
        }
        break;
    case S_GAP1:
    case S_GAP2:
    case S_GAP3:
        if (q->sck)
            q->sck = 0;
        else if (!q->cs_n)
            q->cs_n = 1;
        else if (q->st == S_GAP3) {
            q->st = S_IDLE;
            q->ready = 1;
        } else {
            q->cs_n = 0;
            q->per = q->st == S_GAP1 ? 8 : 6;
            h_n = 0;
            q->st = q->st == S_GAP1 ? S_EQIO : S_WRSR;
        }
        break;
    case S_IDLE:
        if (start) {
            q->wr = we;
            q->addr = addr & q->amask;
            q->word = 0;
            q->cs_n = 0;
            q->st = S_HDR;
            q->per = 8;
            h_n = 0;
        }
        break;
    case S_HDR:
        if (last_h) {
            q->per--;
            if (q->per == 0) {
                q->nib = 0;
                if (q->wr) {
                    q->st = S_DATA;
                    q->per = 8 * 4;
                } else {
                    q->st = S_DUMMY;
                    q->per = 2;
                }
            }
        }
        break;
    case S_DUMMY:
        if (last_h) {
            q->per--;
            if (q->per == 0) {
                q->st = S_DATA;
                q->per = 8 * 4;
            }
        }
        break;
    case S_DATA:
        if (q->wr) {
            if (launch && q->nib == 0) {        /* takes the word */
                uint32_t a = (q->addr + 2u * q->word) & q->amask;
                q->mem[a] = (uint8_t)wdata;
                q->mem[a + 1] = (uint8_t)(wdata >> 8);
                q->word++;
                wnext = 1;
            }
        } else if (rise && q->nib == 3) {       /* the last nibble of a word */
            uint32_t a = (q->addr + 2u * q->word) & q->amask;
            q->rdata = (uint16_t)(q->mem[a] | q->mem[a + 1] << 8);
            q->word++;
            rvalid = 1;
        }
        if (last_h) {
            q->nib = (q->nib + 1) & 3;
            q->per--;
            if (q->per == 0)
                q->st = S_END;
        }
        break;
    case S_END:
        q->sck = 0;
        q->st = S_GAP;
        break;
    case S_GAP:
        if (q->cs_n)
            q->st = S_IDLE;
        q->cs_n = 1;
        break;
    default:
        q->st = S_IDLE;
    }
    q->h = h_n;
    q->rvalid = rvalid;
    q->wnext = wnext;
}

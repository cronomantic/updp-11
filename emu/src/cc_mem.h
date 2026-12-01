/* cc_mem.h - Cache and serial SRAM controller of the cycle model (cc_mem.c) */
#ifndef UPDP11_CC_MEM_H
#define UPDP11_CC_MEM_H

#include <stdint.h>
#include <string.h>

typedef struct {
    int paw, aw, iw, tw;
    uint32_t qmask;             /* q_addr bits */
    uint32_t top;
    uint8_t *dlo, *dhi;
    uint16_t *tmem;
    /* registers */
    int st, stall_r, s_ack, s_err, m_cyc, m_stb, m_we, m_sel;
    uint16_t s_dat, m_dat;
    uint32_t m_adr;
    int b_v, b_we, b_c, b_sel, n_v, n_we, n_c, n_sel;
    uint32_t b_adr, n_adr;
    uint16_t b_dat, n_dat;
    int lw_v, lw2_v;
    unsigned lw_a, lw2_a, lw_s, lw2_s;
    uint16_t lw_d, lw2_d;
    unsigned inv, wi, ri, vtag;
    int vdirty;
    uint16_t rword;
    /* memory ports */
    unsigned d_wa, t_wa, t_wd;
    uint16_t d_wd, d_q;
    unsigned t_q;
    int d_we, t_we;
    /* to the SQI */
    int q_start, q_we;
    uint32_t q_addr;
} cc_cache_t;

typedef struct {
    int s_cyc, s_stb, s_we, s_sel, s_io;
    uint32_t s_adr;             /* physical byte address */
    uint16_t s_dat;
    int m_ack, m_err, m_stall;  /* from the decoder */
    uint16_t m_dat;
    int q_ready, q_busy, q_wnext, q_rvalid;     /* from the SQI */
    uint16_t q_rdata;
} cc_cache_in_t;

typedef struct cc_sqi_s {
    int half, init_cyc;
    uint8_t *mem;               /* the SRAM: 256 KB (or the PSRAM's size) */
    uint32_t amask;             /* its byte address bits, word aligned */
    /* registers */
    int st, ready, cs_n, sck, rvalid, wnext, wr, nib, h, per;
    unsigned wait_c, word;
    uint32_t addr;
    uint16_t rdata;
} cc_sqi_t;

void cc_cache_init(cc_cache_t *k, int paw, uint32_t top, int kb);
void cc_cache_free(cc_cache_t *k);
void cc_cache_reset(cc_cache_t *k);
void cc_cache_clock(cc_cache_t *k, const cc_cache_in_t *in);
/* A word of memory as the CPU sees it (the line in the cache, else the SRAM);
 * returns 1 if it came from the cache */
int  cc_cache_peek(const cc_cache_t *k, const struct cc_sqi_s *q, uint32_t pa, uint16_t *v);

void cc_sqi_init(cc_sqi_t *q, int half, int init_cyc, uint32_t bytes);
void cc_sqi_free(cc_sqi_t *q);
void cc_sqi_reset(cc_sqi_t *q);
void cc_sqi_clock(cc_sqi_t *q, int start, int we, uint32_t addr, uint16_t wdata);
static inline int cc_sqi_busy(const cc_sqi_t *q) { return q->st != 5; /* S_IDLE */ }

#endif

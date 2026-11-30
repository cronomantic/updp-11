/* cc.h - Cycle model of the uPDP-11 core: a translation of the RTL
 * (rtl/core/updp11_*.v) to C, register by register, so that it takes the
 * same number of cycles as the hardware.
 *
 * Each call to cc_cycle() is one clock cycle: it evaluates the combinational
 * logic in the order the signals flow in the RTL (slave responses, arbiter,
 * WB, MEM request, arbiter selection and stall, RR/EX, redirects, decoder)
 * and then updates every register, as the clock edge does. Values come from
 * the same ALU and EIS functions as the functional CPU (cpu.c), which match
 * the RTL (tests alu and eis_*).
 *
 * The core is updp11_core_unified: one Wishbone B4 pipelined port, with the
 * arbiter inside (data before instructions, MAX_OUT = 2). Parameters as the
 * SoCs use them: HAS_EIS = 1, EIS_MUL_HW = 1, EIS_DIV_BITS = 1,
 * EIS_SHIFT_BARREL = 0, HAS_PSW_MMIO = 1. The hardware debug port is left out.
 */
#ifndef UPDP11_CC_H
#define UPDP11_CC_H

#include <stdint.h>
#include <string.h>

/* updp11_defs.vh */
enum {
    CC_ALU_ADD, CC_ALU_SUB, CC_ALU_CMP, CC_ALU_BIT, CC_ALU_BIC, CC_ALU_BIS, CC_ALU_XOR,
    CC_ALU_MOV, CC_ALU_CLR, CC_ALU_COM, CC_ALU_INC, CC_ALU_DEC, CC_ALU_NEG, CC_ALU_ADC,
    CC_ALU_SBC, CC_ALU_TST, CC_ALU_ROR, CC_ALU_ROL, CC_ALU_ASR, CC_ALU_ASL, CC_ALU_SWAB,
    CC_ALU_SXT, CC_ALU_CCOP
};
enum { CC_UK_ALU, CC_UK_LD, CC_UK_ST, CC_UK_BR, CC_UK_EIS, CC_UK_SYS };
enum { CC_SYS_MTPS, CC_SYS_SPL, CC_SYS_RESET };
enum { CC_EIS_MUL, CC_EIS_DIV, CC_EIS_ASH, CC_EIS_ASHC, CC_EIS_LDP, CC_EIS_LO };
#define CC_BR_REGNZ 0

/* A micro-op (the u_* outputs of the decoder) */
typedef struct {
    int valid, kind, op, byte, rd, rs1, rs2, a_imm, b_imm, setcc, last;
    uint16_t imm, next_pc, pc;
} cc_uop_t;

/* ---------------------------------------------------------------- IF */
typedef struct {
    int running, req_valid, req_live, fl_live, fl_count, inflight_cur, q_count;
    uint16_t req_addr, fetch_pc, q_pc;
    uint16_t qd[4];
    uint8_t ql[4], qe;
} cc_fetch_t;

typedef struct {
    int stb, cyc;
    uint16_t adr;               /* byte address (bit 0 = 0) */
} cc_ibus_m_t;

typedef struct {
    int redirect, hold, consume, ack, err, stall;
    uint16_t redirect_pc, dat;
} cc_fetch_in_t;

int  cc_ilen(uint16_t w);
void cc_fetch_reset(cc_fetch_t *f);
void cc_fetch_out(const cc_fetch_t *f, cc_ibus_m_t *bus);
void cc_fetch_clock(cc_fetch_t *f, const cc_fetch_in_t *in);

/* ---------------------------------------------------------------- ID */
typedef struct {
    int len, fetch_bad, p_trap, cls, rd_en;
    unsigned pres;
    uint16_t next_pc, t_pc, t_vec, a_k, d_k;
    int a_rb, d_rb, a_loc, a_reg, a_pv, d_pv, a_pre, d_pre, a_mat, mov_ld, mov_st, opbyte;
    int j_ea, jsr_pc, aluop, is_mtps, is_eis, eis_rhi, eis_rlo, op_rs1, op_rs2, op_rd;
    int op_aimm, op_bimm, is_ccop, is_spl, is_halt, is_wait, sr, dr, b15;
    uint16_t ir;
} cc_pd_t;

typedef struct {
    /* registers */
    int busy, last, halted, hcause, waiting, id_redirect;
    unsigned rem;
    uint16_t id_redirect_pc;
    cc_uop_t u;                         /* output register (u_valid ...) */
    int s_cls, s_one, s_sr, s_dr, s_b15, s_arb, s_drb, s_aloc, s_areg, s_apv, s_dpv;
    int s_apre, s_dpre, s_amat, s_movld, s_movst, s_byte, s_jea, s_jsrpc, s_aluop;
    int s_mtps, s_eis, s_erhi, s_erlo, s_op_rs1, s_op_rs2, s_op_rd, s_op_aimm, s_op_bimm;
    uint16_t s_ir, s_pc, s_npc, s_tvec, s_ak, s_dk;
    /* this cycle (combinational) */
    cc_pd_t pd;
    int c_emit, c_start, c_irq_take;
} cc_decode_t;

typedef struct {
    int flush, trap_req, u_ready, irq_req, irq_pri, psw_prio, pipe_empty;
    uint16_t trap_vec, trap_pc, trap_ipc, irq_vec;
} cc_decode_in_t;

typedef struct {
    int q_consume, irq_ack, idle, stop;
} cc_decode_out_t;

void cc_decode_reset(cc_decode_t *d);
void cc_predecode_ir(uint16_t ir, cc_pd_t *p);   /* the shape of an instruction */
void cc_decode_comb(cc_decode_t *d, const cc_fetch_t *q, const cc_decode_in_t *in,
                    cc_decode_out_t *o);
void cc_decode_clock(cc_decode_t *d, const cc_fetch_t *q, const cc_decode_in_t *in);

/* ------------------------------------------------------------- the core */
typedef struct {
    /* to the slave, this cycle */
    int cyc, stb, we, sel;
    uint16_t adr, dat;
} cc_bus_out_t;

typedef struct {
    /* from the slave, this cycle (its registered outputs, and its stall) */
    int ack, err, stall;
    uint16_t dat;
    /* interrupt request, already arbitrated */
    int irq_req, irq_pri;
    uint16_t irq_vec;
} cc_bus_in_t;

typedef struct {
    int busy, done;             /* cycles left until done; done */
    uint16_t ph, pl, hi, lo;
    unsigned cc;
} cc_eis_t;

typedef struct {
    cc_fetch_t f;
    cc_decode_t d;
    cc_eis_t eis;
    uint16_t rf[12];            /* R0-R5, SP, (unused 7), T0-T3 */
    uint16_t psw, reset_pc;
    int booted, smc_hold;
    /* registered flush */
    int fl_q, fl_redir, fl_trap, fl_smc;
    uint16_t fl_pc, fl_tpc, fl_tipc;
    /* skid buffer */
    cc_uop_t sk;
    /* X */
    cc_uop_t x;                 /* x.valid, kind, op... */
    uint16_t x_a, x_b, x_psw, x_smc_k;
    int sa_m, sa_w, sa_x, sb_m, sb_w, sb_x, x_psw_op, x_alu_op, x_alu_byte, x_cc_alu;
    int x_eis_op, x_smc, eis_go;
    /* M */
    int m_valid, m_ld, m_st, m_byte, m_gpr_we, m_psw_we, m_ld_psw, m_last, m_reset, m_rd;
    uint16_t m_res, m_sd, m_psw, m_pc, m_next_pc;
    /* W */
    int w_valid, w_ld, w_bus, w_byte, w_gpr_we, w_psw_we, w_ld_psw, w_reset, w_rd, w_last;
    uint16_t w_res, w_psw, w_next_pc, w_pc;
    /* arbiter (updp11_wb_arb2, MAX_OUT = 2): [0] the oldest */
    int a_ids, a_live, a_count, a_locked, a_lock_sel;

    /* What happened this cycle (for the testbench and the emulator) */
    int retired;                /* an instruction (or trap entry) retired in WB */
    uint16_t retired_pc, retired_npc;
    int irq_ack, bus_init, halted, waiting;
    int eis_started;            /* the EIS unit started this cycle: its edges until done */
} cc_core_t;

void cc_reset(cc_core_t *c, uint16_t reset_pc, uint16_t reset_psw);
void cc_cycle(cc_core_t *c, const cc_bus_in_t *in, cc_bus_out_t *out);

#endif

/* cc_decode.c - ID stage of the cycle model (PD + SQ): a translation of
 * rtl/core/updp11_decode.v (HAS_EIS = 1) and updp11_ea.v. The hardware debug
 * port (dbg_halt, dbg_run, dbg_step, breakpoints) is left out: its inputs are
 * 0 in the emulator, which has its own debugger; HALT stays. */
#include "cc.h"

enum { ZR = 15, T0 = 8, T1 = 9, T2 = 10, T3 = 11, SP = 6, PC = 7, PSWR = 12 };
enum { P_SPRE, P_SACC, P_SPOST, P_DPRE, P_DLD, P_EA, P_OP, P_ST, P_DPOST, P_JRET,
       P_JPUSH, P_JSPD, P_JSETR, P_JUMP };
enum { C_OPER, C_TRAP, C_RTI, C_RTS, C_MARK, C_SOB, C_BCC, C_ONE };
enum { O_CCOP, O_SPL, O_RESET };

/* ------------------------------------------------------------- updp11_ea */
typedef struct {
    int has_ext, is_reg, is_imm, resv, pre, post;
    uint16_t imm_val, pre_off, off, post_val;
    int pre_base, base;
} ea_t;

static ea_t ea(int mode, int r, int bytesz, int is_src, uint16_t x, uint16_t pcb)
{
    ea_t e = { 0 };
    int is_pc = r == 7;
    uint16_t inc = (bytesz && r < 6) ? 1 : 2;
    /* pcb + 2 + x (the RTL writes it in pieces; the value is the same) */
    uint16_t pcx = (uint16_t)((((pcb >> 1) + (x >> 1) + 1) << 1) | (x & 1));
    e.has_ext = mode == 6 || mode == 7 || (is_pc && (mode == 2 || mode == 3));
    e.pre_base = ZR;
    e.base = ZR;
    switch (mode) {
    case 0:
        if (is_pc) {
            e.is_imm = 1;
            e.imm_val = pcb;
        } else
            e.is_reg = 1;
        break;
    case 1:
        if (is_pc)
            e.off = pcb;
        else
            e.base = r;
        break;
    case 2:
        if (is_pc) {
            if (is_src) {
                e.is_imm = 1;
                e.imm_val = x;
            } else
                e.off = pcb;
        } else {
            e.base = r;
            e.post = 1;
            e.post_val = inc;
        }
        break;
    case 3:
        if (is_pc)
            e.off = x;
        else {
            e.pre = 1;
            e.pre_base = r;
            e.base = T2;
            e.post = 1;
            e.post_val = 2;
        }
        break;
    case 4:
        if (is_pc)
            e.resv = 1;
        else {
            e.base = r;
            e.off = (uint16_t)(0 - inc);
            e.post = 1;
            e.post_val = (uint16_t)(0 - inc);
        }
        break;
    case 5:
        if (is_pc)
            e.resv = 1;
        else {
            e.pre = 1;
            e.pre_base = r;
            e.pre_off = 0xFFFE;
            e.base = T2;
            e.post = 1;
            e.post_val = 0xFFFE;
        }
        break;
    case 6:
        if (is_pc)
            e.off = pcx;
        else {
            e.base = r;
            e.off = x;
        }
        break;
    default:
        e.pre = 1;
        if (is_pc) {
            e.pre_base = ZR;
            e.pre_off = pcx;
        } else {
            e.pre_base = r;
            e.pre_off = x;
        }
        e.base = T2;
    }
    return e;
}

static int one_left(unsigned v)
{
    v &= 0xFFFF;
    return (v & (v - 1) & 0xFFFF) == 0;
}

static int lowest(unsigned v)
{
    for (int n = 0; n < 16; n++)
        if (v & (1u << n))
            return n;
    return 0;
}

void cc_decode_reset(cc_decode_t *d)
{
    d->busy = 0;
    d->rem = 0;
    d->last = 1;
    d->halted = 0;
    d->hcause = 1;
    d->waiting = 0;
    d->u.valid = 0;
    d->id_redirect = 0;
}

/* ---------------------------------------------------------- PD (comb.) */

static void predecode(const cc_fetch_t *q, cc_pd_t *p)
{
    uint16_t c_ir = q->qd[0], c_x1 = q->qd[1], c_x2 = q->qd[2], c_pc = q->q_pc;
    int b15 = c_ir >> 15, op3 = (c_ir >> 12) & 7, op6 = (c_ir >> 6) & 077;
    int sm = (c_ir >> 9) & 7, sr = (c_ir >> 6) & 7, dm = (c_ir >> 3) & 7, dr = c_ir & 7;
    int g0 = op3 == 0, is_dop = op3 != 0 && op3 != 7, is_mov = is_dop && op3 == 1;
    int is_halt = c_ir == 0, is_wait = c_ir == 1, is_rti = c_ir == 2 || c_ir == 6;
    int is_bpt = c_ir == 3, is_iot = c_ir == 4, is_reset = c_ir == 5;
    int is_jmp = (c_ir >> 6) == 00001, is_rts = (c_ir >> 3) == 000020;
    int is_spl = (c_ir >> 3) == 000023, is_ccop = (c_ir >> 5) == 00005;
    int is_swab = (c_ir >> 6) == 00003;
    int is_bxx = ((c_ir >> 11) & 017) == 0 && (b15 || ((c_ir >> 8) & 7) != 0);
    int is_br = is_bxx && !b15 && ((c_ir >> 8) & 7) == 1;
    int is_jsr = !b15 && ((c_ir >> 9) & 077) == 004;
    int is_emt = (c_ir >> 8) == 0210, is_trapi = (c_ir >> 8) == 0211;
    int is_sgl = (g0 && ((op6 >= 050 && op6 <= 063) || (!b15 && op6 == 067))) || is_swab;
    int is_mark = !b15 && g0 && op6 == 064;
    int is_mtps = b15 && g0 && op6 == 064, is_mfps = b15 && g0 && op6 == 067;
    int is_xor = !b15 && op3 == 7 && sm == 4;
    int is_sob = !b15 && op3 == 7 && sm == 7 && sr != 7;
    int is_eisf = !b15 && op3 == 7 && sm < 4, is_eis = is_eisf;
    int eis_pair = is_eis && (sm & 1), eis_lo = is_eis && sm != 2;
    int eis_pcin = is_eis && (sr == 7 || (sr == 6 && eis_pair));
    int eis_pcout = is_eis && (sr == 7 || (sr == 6 && eis_lo));
    int eis_rhi = sr == 7 ? T1 : sr;
    int eis_rlo = (sr | 1) == 7 ? T1 : (sr | 1);
    int eis_rd = sr == 7 ? (eis_lo ? ZR : T1) : sr;
    int is_known = is_halt | is_wait | is_rti | is_bpt | is_iot | is_reset | is_jmp | is_rts |
                   is_spl | is_ccop | is_bxx | is_jsr | is_emt | is_trapi | is_sgl | is_mark |
                   is_mtps | is_mfps | is_xor | is_sob | is_dop | is_eis;
    int a_en = is_dop | is_mtps | is_xor | is_eisf;
    int d_en = is_dop | is_sgl | is_xor | is_mfps | is_jmp | is_jsr;
    int a_mode = (is_mtps | is_eisf) ? dm : is_xor ? 0 : sm;
    int a_reg = (is_mtps | is_eisf) ? dr : sr;
    int opbyte = (is_dop && b15 && op3 != 6) || (is_sgl && b15) || is_mtps || is_mfps;
    uint16_t p1 = (uint16_t)(c_pc + 2);
    ea_t A = ea(a_mode, a_reg, opbyte, 1, c_x1, p1);
    int a_ext = a_en && A.has_ext;
    uint16_t pa = (uint16_t)(p1 + (a_ext ? 2 : 0));
    ea_t D = ea(dm, dr, opbyte, 0, a_ext ? c_x2 : c_x1, pa);
    int len = q->ql[0];
    uint16_t next_pc = (uint16_t)(c_pc + 2 * len);
    int a_mem = a_en && !A.is_reg && !A.is_imm && !A.resv;
    int d_reg0 = d_en && dm == 0, d_pc0 = d_reg0 && dr == 7;
    int d_mem = d_en && !d_reg0 && !D.resv;
    int sgl_clr = is_sgl && op6 == 050, sgl_tst = is_sgl && op6 == 057;
    int sgl_sxt = is_sgl && op6 == 067;
    int d_rd = (is_dop && !is_mov) || (is_sgl && !sgl_clr && !sgl_sxt) || is_xor;
    int d_wr = (is_dop && op3 != 2 && op3 != 3) || (is_sgl && !sgl_tst) || is_xor || is_mfps;
    int aluop = CC_ALU_MOV;
    if (is_eisf)
        aluop = sm & 3;
    else if (is_dop) {
        static const int D2[7] = { 0, CC_ALU_MOV, CC_ALU_CMP, CC_ALU_BIT, CC_ALU_BIC, CC_ALU_BIS, 0 };
        aluop = op3 == 6 ? (b15 ? CC_ALU_SUB : CC_ALU_ADD) : D2[op3];
    } else if (is_swab)
        aluop = CC_ALU_SWAB;
    else if (is_xor)
        aluop = CC_ALU_XOR;
    else if (is_mfps)
        aluop = CC_ALU_MOV;
    else if (is_mtps)
        aluop = CC_SYS_MTPS;
    else if (is_sgl)
        aluop = op6 >= 050 && op6 <= 063 ? CC_ALU_CLR + (op6 - 050) : CC_ALU_SXT;
    int mov_ld = is_mov && d_reg0 && !d_pc0 && a_mem && !(A.post && a_reg == dr);
    int mov_st = is_mov && d_mem && !A.is_imm;
    int a_mat = d_pc0 && d_rd && A.is_imm;
    int jj = is_jmp | is_jsr;
    int j_known = D.base == ZR && !D.pre;
    int j_ea = !j_known && (is_jsr || (D.post && D.base != T2));
    int jsr_pc = sr == 7;
    int8_t off8 = (int8_t)(c_ir & 0xFF);
    uint16_t br_tgt = (uint16_t)(p1 + 2 * off8);
    uint16_t sob_tgt = (uint16_t)(p1 - 2 * (c_ir & 077));
    uint16_t mark_sp = (uint16_t)(p1 + 2 * (c_ir & 077));
    int br_pred = (c_ir >> 7) & 1;
    int qv0 = q->q_count >= 1, qv1 = q->q_count >= 2, qv2 = q->q_count >= 3;
    int fetch_bad = (c_pc & 1) || ((q->qe & 1) && qv0) || ((q->qe & 2) && qv1 && len >= 2) ||
                    ((q->qe & 4) && qv2 && len == 3);
    int illegal = jj && d_reg0;
    int reserved = !is_known || (a_en && A.resv) || (d_en && D.resv);
    uint16_t dvec = is_emt ? 030 : is_trapi ? 034 : is_bpt ? 014 : is_iot ? 020 : illegal ? 004 : 010;
    int dec_trap = is_emt | is_trapi | is_bpt | is_iot | illegal | reserved;
    int p_trap = fetch_bad | dec_trap;
    int cls = C_OPER;
    unsigned pres = 0;
    if (p_trap) {
        cls = C_TRAP;
        pres = 0xFF;
    } else if (is_rti) {
        cls = C_RTI;
        pres = 0xF;
    } else if (is_rts) {
        cls = C_RTS;
        pres = dr == 7 ? 0xE : dr == 6 ? 0xB : 0xF;
    } else if (is_mark) {
        cls = C_MARK;
        pres = 0x1F;
    } else if (is_sob) {
        cls = C_SOB;
        pres = 3;
    } else if (is_bxx) {
        cls = C_BCC;
        pres = is_br ? 0 : 1;
    } else if (is_ccop || is_spl || is_reset) {
        cls = C_ONE;
        pres = (is_ccop && (c_ir & 017) == 0) ? 0 : 1;
    } else if (is_halt || is_wait) {
        cls = C_ONE;
        pres = 0;
    } else if (jj) {
        pres = (unsigned)(D.pre << P_DPRE | j_ea << P_EA | D.post << P_DPOST |
                          (is_jsr && jsr_pc) << P_JRET | is_jsr << P_JPUSH | is_jsr << P_JSPD |
                          (is_jsr && !jsr_pc) << P_JSETR | (!j_known) << P_JUMP);
    } else {
        pres = (unsigned)((a_mem && A.pre) << P_SPRE | (a_mem || a_mat) << P_SACC |
                          (a_mem && A.post) << P_SPOST | ((d_mem && D.pre) || eis_pcin) << P_DPRE |
                          ((d_mem && d_rd) || eis_pair) << P_DLD | (!mov_ld && !mov_st) << P_OP |
                          ((d_mem && d_wr) || eis_lo) << P_ST |
                          ((d_mem && D.post) || eis_pcout) << P_DPOST);
    }
    uint16_t a_k = A.pre ? A.pre_off : A.is_imm ? A.imm_val : A.off;
    uint16_t d_k = is_bxx ? br_tgt : is_sob ? sob_tgt : is_mark ? mark_sp :
                   D.pre ? D.pre_off : D.is_imm ? D.imm_val : D.off;
    int a_useimm = a_en && A.is_imm && !a_mat;
    int a_loc = (a_mem || a_mat) ? T0 : a_reg;

    p->len = len;
    p->fetch_bad = fetch_bad;
    p->p_trap = p_trap;
    p->cls = cls;
    p->pres = pres;
    p->rd_en = (is_bxx && (is_br || br_pred)) || is_sob || (jj && j_known);
    p->next_pc = next_pc;
    p->t_vec = fetch_bad ? 004 : dvec;
    p->t_pc = fetch_bad ? c_pc : p1;
    p->a_k = a_k;
    p->d_k = d_k;
    p->a_rb = A.pre ? A.pre_base : A.base;
    p->d_rb = D.pre ? D.pre_base : D.base;
    p->a_loc = a_loc;
    p->a_reg = a_reg;
    p->a_pv = ((A.post_val >> 15) & 1) << 1 | (~A.post_val & 1);
    p->d_pv = ((D.post_val >> 15) & 1) << 1 | (~D.post_val & 1);
    p->a_pre = A.pre;
    p->d_pre = D.pre;
    p->a_mat = a_mat;
    p->mov_ld = mov_ld;
    p->mov_st = mov_st;
    p->opbyte = opbyte;
    p->j_ea = j_ea;
    p->jsr_pc = jsr_pc;
    p->aluop = aluop;
    p->is_mtps = is_mtps;
    p->is_eis = is_eis;
    p->eis_rhi = eis_rhi;
    p->eis_rlo = eis_rlo;
    p->op_rs1 = is_mfps ? PSWR : (a_en && !a_useimm) ? a_loc : ZR;
    p->op_aimm = !is_mfps && a_useimm;
    p->op_bimm = d_en && !d_mem && d_pc0 && !is_mov;
    p->op_rs2 = is_eis ? ((sm & 1) == 0 ? eis_rhi : ZR) :
                (!d_en || (d_pc0 && !d_mem)) ? ZR : d_mem ? T1 : dr;
    p->op_rd = is_eis ? eis_rd : !d_wr ? ZR : d_mem ? T1 : dr;
    p->is_ccop = is_ccop;
    p->is_spl = is_spl;
    p->is_halt = is_halt;
    p->is_wait = is_wait;
    p->sr = sr;
    p->dr = dr;
    p->b15 = b15;
    p->ir = c_ir;
}

/* ---------------------------------------------------------- SQ (comb.) */
static void gen(const cc_decode_t *d, cc_uop_t *g)
{
    memset(g, 0, sizeof *g);
    g->kind = CC_UK_ALU;
    g->op = CC_ALU_ADD;
    g->rd = g->rs1 = g->rs2 = ZR;
    int cur = lowest(d->rem);
    unsigned apv = d->s_apv, dpv = d->s_dpv;
    uint16_t a_pvv = (apv & 2) ? (uint16_t)(0xFFFE | (~apv & 1)) : (uint16_t)((apv & 1) << 1 | (~apv & 1));
    uint16_t d_pvv = (dpv & 2) ? (uint16_t)(0xFFFE | (~dpv & 1)) : (uint16_t)((dpv & 1) << 1 | (~dpv & 1));
    int a_mb = d->s_apre ? T2 : d->s_arb;
    uint16_t a_mo = d->s_apre ? 0 : d->s_ak;
    int d_mb = d->s_dpre ? T2 : d->s_drb;
    uint16_t d_mo = d->s_dpre ? 0 : d->s_dk;
#define ALU(rd_, rs1_, imm_) (g->kind = CC_UK_ALU, g->op = CC_ALU_ADD, g->rd = (rd_), \
                              g->rs1 = (rs1_), g->b_imm = 1, g->imm = (uint16_t)(imm_))
#define LD(rd_, base_, off_, b_) (g->kind = CC_UK_LD, g->rd = (rd_), g->rs1 = (base_), \
                                  g->b_imm = 1, g->imm = (uint16_t)(off_), g->byte = (b_))
#define ST(base_, off_, data_, b_) (g->kind = CC_UK_ST, g->rd = ZR, g->rs1 = (base_), \
                                    g->rs2 = (data_), g->b_imm = 1, g->imm = (uint16_t)(off_), \
                                    g->byte = (b_))
    switch (d->s_cls) {
    case C_TRAP:
        switch (cur) {
        case 0: ALU(T1, ZR, d->s_npc); break;
        case 1: LD(T0, ZR, d->s_tvec, 0); break;
        case 2: LD(T3, ZR, d->s_tvec + 2, 0); break;
        case 3: ST(SP, 0xFFFE, PSWR, 0); break;
        case 4: ST(SP, 0xFFFC, T1, 0); break;
        case 5: ALU(SP, SP, 0xFFFC); break;
        case 6: ALU(PSWR, T3, 0); break;
        default: ALU(PC, T0, 0);
        }
        break;
    case C_RTI:
        switch (cur) {
        case 0: LD(T0, SP, 0, 0); break;
        case 1: LD(PSWR, SP, 2, 0); break;
        case 2: ALU(SP, SP, 4); break;
        default: ALU(PC, T0, 0);
        }
        break;
    case C_RTS:
        switch (cur) {
        case 0: ALU(T0, d->s_dr, 0); break;
        case 1: LD(d->s_dr == 7 ? T0 : d->s_dr, SP, 0, 0); break;
        case 2: ALU(SP, SP, 2); break;
        default: ALU(PC, T0, 0);
        }
        break;
    case C_MARK:
        switch (cur) {
        case 0: ALU(SP, ZR, d->s_dk); break;
        case 1: ALU(T0, 5, 0); break;
        case 2: LD(5, SP, 0, 0); break;
        case 3: ALU(SP, SP, 2); break;
        default: ALU(PC, T0, 0);
        }
        break;
    case C_SOB:
        if (cur == 0)
            ALU(d->s_sr, d->s_sr, 0xFFFF);
        else {
            g->kind = CC_UK_BR;
            g->op = 0x10 | CC_BR_REGNZ;
            g->rs1 = d->s_sr;
            g->b_imm = 1;
            g->imm = d->s_dk;
        }
        break;
    case C_BCC:
        g->kind = CC_UK_BR;
        g->op = ((d->s_ir >> 7) & 1) << 4 | d->s_b15 << 3 | ((d->s_ir >> 8) & 7);
        g->b_imm = 1;
        g->imm = d->s_dk;
        break;
    case C_ONE:
        if (d->s_one == O_CCOP) {
            g->kind = CC_UK_ALU;
            g->op = CC_ALU_CCOP;
            g->a_imm = 1;
            g->imm = d->s_ir & 037;
            g->setcc = 1;
        } else if (d->s_one == O_SPL) {
            g->kind = CC_UK_SYS;
            g->op = CC_SYS_SPL;
            g->imm = d->s_ir & 7;
        } else {
            g->kind = CC_UK_SYS;
            g->op = CC_SYS_RESET;
        }
        break;
    default:                            /* C_OPER */
        switch (cur) {
        case P_SPRE: LD(T2, d->s_arb, d->s_ak, 0); break;
        case P_SACC:
            if (d->s_amat)
                ALU(T0, ZR, d->s_ak);
            else {
                LD(d->s_movld ? d->s_dr : T0, a_mb, a_mo, d->s_byte);
                g->setcc = d->s_movld;
            }
            break;
        case P_SPOST: ALU(d->s_areg, d->s_areg, a_pvv); break;
        case P_DPRE:
            if (d->s_eis)
                ALU(T1, ZR, d->s_npc);
            else
                LD(T2, d->s_drb, d->s_dk, 0);
            break;
        case P_DLD:
            if (d->s_eis) {
                g->kind = CC_UK_EIS;
                g->op = CC_EIS_LDP;
                g->rs1 = d->s_erhi;
                g->rs2 = d->s_erlo;
            } else
                LD(T1, d_mb, d_mo, d->s_byte);
            break;
        case P_EA: ALU(T0, d_mb, d_mo); break;
        case P_OP:
            g->kind = d->s_mtps ? CC_UK_SYS : d->s_eis ? CC_UK_EIS : CC_UK_ALU;
            g->op = d->s_aluop;
            g->byte = d->s_byte;
            g->setcc = !d->s_mtps;
            g->rs1 = d->s_op_rs1;
            g->rs2 = d->s_op_rs2;
            g->rd = d->s_op_rd;
            g->a_imm = d->s_op_aimm;
            g->b_imm = d->s_op_bimm;
            g->imm = d->s_op_bimm ? d->s_dk : d->s_op_aimm ? d->s_ak : 0;
            break;
        case P_ST:
            if (d->s_eis) {
                g->kind = CC_UK_EIS;
                g->op = CC_EIS_LO;
                g->rd = d->s_erlo;
            } else {
                ST(d_mb, d_mo, d->s_movst ? d->s_aloc : T1, d->s_byte);
                g->setcc = d->s_movst;
            }
            break;
        case P_DPOST:
            if (d->s_eis)
                ALU(PC, T1, 0);
            else
                ALU(d->s_dr, d->s_dr, d_pvv);
            break;
        case P_JRET: ALU(T1, ZR, d->s_npc); break;
        case P_JPUSH: ST(SP, 0xFFFE, d->s_jsrpc ? T1 : d->s_sr, 0); break;
        case P_JSPD: ALU(SP, SP, 0xFFFE); break;
        case P_JSETR: ALU(d->s_sr, ZR, d->s_npc); break;
        default:                        /* P_JUMP */
            if (d->s_jea)
                ALU(PC, T0, 0);
            else
                ALU(PC, d_mb, d_mo);
        }
    }
#undef ALU
#undef LD
#undef ST
}

/* -------------------------------------------------- outputs and clock */
void cc_decode_comb(cc_decode_t *d, const cc_fetch_t *q, const cc_decode_in_t *in,
                    cc_decode_out_t *o)
{
    cc_pd_t *p = &d->pd;
    /* The full predecode is only needed in the cycle an instruction starts;
     * to decide it, the length and the fetch errors are enough */
    int len = q->ql[0];
    int fetch_bad = (q->q_pc & 1) || ((q->qe & 1) && q->q_count >= 1) ||
                    ((q->qe & 2) && q->q_count >= 2 && len >= 2) ||
                    ((q->qe & 4) && q->q_count >= 3 && len == 3);
    int hold_go = d->halted;
    int out_free = !d->u.valid || in->u_ready;
    int emit = !in->flush && !in->trap_req && d->busy && out_free;
    int sq_free = !d->busy || (emit && d->last);
    int irq_want = in->irq_req && !hold_go && in->irq_pri > in->psw_prio;
    int irq_take = irq_want && !d->busy && !d->u.valid && !d->id_redirect && in->pipe_empty;
    int qv[3] = { q->q_count >= 1, q->q_count >= 2, q->q_count >= 3 };
    int can_go = sq_free && !hold_go && !d->waiting && !irq_want && !d->id_redirect && qv[0] &&
                 (fetch_bad || (len >= 1 && qv[len - 1]));   /* len 0: x in the RTL */
    int start = !in->flush && !in->trap_req && can_go;
    if (start)
        predecode(q, p);
    d->c_emit = emit;
    d->c_start = start;
    d->c_irq_take = irq_take;
    o->q_consume = (start && !fetch_bad) ? len : 0;
    o->irq_ack = !in->flush && !in->trap_req && irq_take;
    o->idle = !d->busy && !d->u.valid;
    o->stop = d->halted;
}

void cc_decode_clock(cc_decode_t *d, const cc_fetch_t *q, const cc_decode_in_t *in)
{
    const cc_pd_t *p = &d->pd;
    if (in->flush || in->trap_req) {
        d->u.valid = 0;
        d->id_redirect = 0;
        d->busy = in->trap_req;
        d->rem = 0xFF;
        d->last = 0;
        d->s_cls = C_TRAP;
        d->s_tvec = in->trap_vec;
        d->s_npc = in->trap_pc;
        d->s_pc = in->trap_ipc;
        d->halted = 0;
        d->waiting = 0;
        return;
    }
    if (in->u_ready)
        d->u.valid = 0;
    d->id_redirect = 0;
    if (d->c_emit) {
        cc_uop_t g;
        gen(d, &g);
        g.valid = 1;
        g.last = d->last;
        g.next_pc = d->s_npc;
        g.pc = d->s_pc;
        d->u = g;
        unsigned rem_n = d->rem & (d->rem - 1) & 0xFFFF;
        d->rem = rem_n;
        if (d->last)
            d->busy = 0;
        d->last = one_left(rem_n);
    }
    if (d->c_irq_take) {
        d->busy = 1;
        d->rem = 0xFF;
        d->last = 0;
        d->s_cls = C_TRAP;
        d->s_tvec = (uint16_t)(in->irq_vec & 0774);
        d->s_npc = q->q_pc;
        d->s_pc = q->q_pc;
        d->waiting = 0;
    } else if (d->c_start) {
        d->busy = p->pres != 0;
        d->rem = p->pres;
        d->last = one_left(p->pres);
        d->s_cls = p->cls;
        d->s_one = p->is_ccop ? O_CCOP : p->is_spl ? O_SPL : O_RESET;
        d->s_sr = p->sr;
        d->s_dr = p->dr;
        d->s_ir = p->ir & 03777;
        d->s_b15 = p->b15;
        d->s_pc = q->q_pc;
        d->s_npc = p->p_trap ? p->t_pc : p->next_pc;
        d->s_tvec = p->t_vec;
        d->s_ak = p->a_k;
        d->s_dk = p->d_k;
        d->s_arb = p->a_rb;
        d->s_drb = p->d_rb;
        d->s_aloc = p->a_loc;
        d->s_areg = p->a_reg;
        d->s_apv = p->a_pv;
        d->s_dpv = p->d_pv;
        d->s_apre = p->a_pre;
        d->s_dpre = p->d_pre;
        d->s_amat = p->a_mat;
        d->s_movld = p->mov_ld;
        d->s_movst = p->mov_st;
        d->s_byte = p->opbyte;
        d->s_jea = p->j_ea;
        d->s_jsrpc = p->jsr_pc;
        d->s_aluop = p->aluop;
        d->s_mtps = p->is_mtps;
        d->s_eis = p->is_eis;
        d->s_erhi = p->eis_rhi;
        d->s_erlo = p->eis_rlo;
        d->s_op_rs1 = p->op_rs1;
        d->s_op_rs2 = p->op_rs2;
        d->s_op_rd = p->op_rd;
        d->s_op_aimm = p->op_aimm;
        d->s_op_bimm = p->op_bimm;
        if (!p->p_trap) {
            d->id_redirect = p->rd_en;
            d->id_redirect_pc = p->d_k;
            if (p->is_halt) {
                d->halted = 1;
                d->hcause = 1;
            }
            if (p->is_wait)
                d->waiting = 1;
        }
    }
}

/* The shape of an instruction, from its first word only (the predecode of
 * the decoder with the instruction alone at the head of the queue): its class
 * and its vector of phases, which fix its micro-ops. For the calibrated fast
 * mode (ctime.c). */
void cc_predecode_ir(uint16_t ir, cc_pd_t *p)
{
    cc_fetch_t q;
    memset(&q, 0, sizeof q);
    q.qd[0] = ir;
    q.ql[0] = (uint8_t)cc_ilen(ir);
    q.q_count = 3;
    q.q_pc = 01000;
    predecode(&q, p);
}

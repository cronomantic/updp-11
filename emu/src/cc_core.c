/* cc_core.c - RR, EX, MEM and WB of the cycle model, the EIS unit and the
 * arbiter: a translation of rtl/core/updp11_core.v, updp11_eis.v,
 * updp11_wb_arb2.v and updp11_core_unified.v (see cc.h). */
#include "cc.h"
#include "cpu.h"

enum { PSWI = 12, PCI = 7, ZRI = 15 };

static int is_gpr(int r)
{
    return r < 12 && r != PCI;
}

static uint16_t sext8(unsigned v)
{
    v &= 0xFF;
    return (uint16_t)((v & 0x80) ? (v | 0xFF00) : v);
}

/* The MOV flags of a data value: N, Z, V = 0, C unchanged */
static uint16_t mov_cc(uint16_t psw, uint16_t d, int bsz)
{
    int n = bsz ? (d >> 7) & 1 : (d >> 15) & 1;
    int z = bsz ? (d & 0xFF) == 0 : d == 0;
    return (uint16_t)((psw & 0xFFF0) | n << 3 | z << 2 | (psw & 1));
}

void cc_reset(cc_core_t *c, uint16_t reset_pc, uint16_t reset_psw)
{
    uint16_t rf[12];
    memcpy(rf, c->rf, sizeof rf);       /* the register file is not reset */
    memset(c, 0, sizeof *c);
    memcpy(c->rf, rf, sizeof rf);
    c->reset_pc = reset_pc;
    c->psw = reset_psw;
    cc_fetch_reset(&c->f);
    cc_decode_reset(&c->d);
}

/* ------------------------------------------------------------- EIS unit */
/* Edges from the start to done (MUL_HW = 1, DIV_BITS = 1, SHIFT_BARREL = 0) */
static int eis_edges(int op, uint16_t ra, uint16_t ph, uint16_t pl)
{
    if (op == 0)                                        /* MUL: PREP, FIN */
        return 2;
    if (op == 1) {                                      /* DIV */
        if (ra == 0)
            return 2;
        uint32_t d = (uint32_t)ph << 16 | pl;
        uint32_t dmag = (ph & 0x8000) ? (uint32_t)(0 - d) : d;
        uint16_t mag = (ra & 0x8000) ? (uint16_t)(0 - ra) : ra;
        if ((dmag >> 16) >= mag)                        /* DCHK: overflow */
            return 3;
        return 4 + 16;                                  /* PREP DCHK RUN*16 FIX FIN */
    }
    int k = ra & 077;
    int cnt = (k & 040) ? ((64 - k) & 077) : k;         /* right: 64 - k */
    return 3 + (cnt > 1 ? cnt : 1);                     /* PREP RUN*max(cnt,1) FIX FIN */
}

/* ----------------------------------------------------------------- cycle */
void cc_cycle(cc_core_t *c, const cc_bus_in_t *in, cc_bus_out_t *out)
{
    cc_uop_t *x = &c->x;

    /* ---- Arbiter: responses (in order) to their master */
    int d_cyc = (c->m_valid && (c->m_ld || c->m_st)) || (c->w_valid && c->w_bus);
    cc_ibus_m_t ib;
    cc_fetch_out(&c->f, &ib);
    int resp = in->ack || in->err;
    int head_id = c->a_ids & 1, head_live = (c->a_live & 1) && c->a_count != 0;
    int to_m0 = resp && head_live && !head_id && d_cyc;
    int to_m1 = resp && head_live && head_id && ib.cyc;
    int d_ack = to_m0 && in->ack, d_err = to_m0 && in->err;
    int i_ack = to_m1 && in->ack, i_err = to_m1 && in->err;
    uint16_t dat = in->dat;

    /* ---- WB */
    int w_wait = c->w_valid && c->w_bus && !d_ack && !d_err;
    int fault_w = c->w_valid && c->w_bus && d_err;
    int w_fire = c->w_valid && (!c->w_bus || d_ack);
    int w_free = !c->w_valid || w_fire;
    uint16_t ld_val = c->w_byte ? sext8((c->w_res & 1) ? dat >> 8 : dat) : dat;
    uint16_t w_val = c->w_ld ? ld_val : c->w_res;
    uint16_t w_psw_v = !c->w_ld_psw ? c->w_psw :
                       c->w_rd == PSWI ? ld_val : mov_cc(c->psw, ld_val, c->w_byte);
    int w_psw_wr = c->w_psw_we || c->w_ld_psw;
    int wb_gpr = w_fire && c->w_gpr_we;
    int wb_psw = w_fire && w_psw_wr;

    /* ---- MEM: request on dbus */
    int m_bus = c->m_ld || c->m_st;
    int w_ok = !c->w_valid || (w_fire && !d_err);
    int d_stb = c->m_valid && m_bus && w_ok;
    int d_sel = !c->m_byte ? 3 : (c->m_res & 1) ? 2 : 1;
    uint16_t d_dat = c->m_byte ? (uint16_t)((c->m_sd & 0xFF) * 0x101) : c->m_sd;

    /* ---- Arbiter: selection (data first) and stall */
    int req0 = d_cyc && d_stb, req1 = ib.cyc && ib.stb;
    int sel = c->a_locked ? c->a_lock_sel : !req0;
    int any = sel ? req1 : req0;
    int full = c->a_count == 2;
    out->cyc = d_cyc || ib.cyc || c->a_count != 0;
    out->stb = any && !full;
    out->we = sel ? 0 : c->m_st;
    out->adr = sel ? ib.adr : (uint16_t)(c->m_res & 0xFFFE);
    out->sel = sel ? 3 : d_sel;
    out->dat = sel ? 0 : d_dat;
    int accept = out->stb && !in->stall;
    int d_stall = !(accept && !sel), i_stall = !(accept && sel);

    int m_fire = c->m_valid && w_ok && (!m_bus || !d_stall);

    /* ---- RR: the micro-op of the skid buffer or of the decoder */
    const cc_uop_t *u = c->sk.valid ? &c->sk : &c->d.u;
    int u_valid = c->sk.valid || c->d.u.valid;
    uint16_t rf1 = u->rs1 < 12 ? c->rf[u->rs1] : 0, rf2 = u->rs2 < 12 ? c->rf[u->rs2] : 0;
    uint16_t psw_rr = wb_psw ? w_psw_v : c->psw;
    uint16_t rr_a = u->rs1 == PSWI ? psw_rr : (wb_gpr && c->w_rd == u->rs1) ? w_val : rf1;
    uint16_t rr_b = u->rs2 == PSWI ? psw_rr : (wb_gpr && c->w_rd == u->rs2) ? w_val : rf2;

    /* ---- EX */
    int m_fwd = c->m_valid && !c->m_ld;
    int m_psw_fwd = c->m_valid && c->m_psw_we && !c->m_ld_psw;
    uint16_t psw_x = m_psw_fwd ? c->m_psw :
                     (c->w_valid && c->w_psw_we && !c->w_ld_psw) ? c->w_psw : c->x_psw;
    uint16_t psw_ref = m_psw_fwd ? c->m_psw : wb_psw ? w_psw_v : c->x_psw;
    uint16_t ref_a = x->rs1 == PSWI ? psw_ref :
                     (m_fwd && c->m_gpr_we && c->m_rd == x->rs1) ? c->m_res :
                     (wb_gpr && c->w_rd == x->rs1) ? w_val : c->x_a;
    uint16_t ref_b = x->rs2 == PSWI ? psw_ref :
                     (m_fwd && c->m_gpr_we && c->m_rd == x->rs2) ? c->m_res :
                     (wb_gpr && c->w_rd == x->rs2) ? w_val : c->x_b;
    uint16_t ea = (uint16_t)((c->sa_m ? c->m_res : 0) | (c->sa_w ? c->w_res : 0) | (c->sa_x ? c->x_a : 0));
    uint16_t eb = (uint16_t)((c->sb_m ? c->m_res : 0) | (c->sb_w ? c->w_res : 0) | (c->sb_x ? c->x_b : 0));
    uint16_t fa = ea, fb = eb;
    int x_mem = x->kind == CC_UK_LD || x->kind == CC_UK_ST;

    unsigned alu_cc = psw_x & 017;
    uint16_t alu_y = 0;
    if (!x->valid) {
        /* nothing in EX: the ALU result is not used */
    } else if (c->x_alu_op == CC_ALU_CCOP) {
        alu_y = 0;
        alu_cc = (ea & 020) ? (alu_cc | (ea & 017)) : (alu_cc & ~ea & 017);
    } else {
        alu_y = pdp_alu(c->x_alu_op, c->x_alu_byte, ea, eb, &alu_cc);
    }
    uint16_t addr = (uint16_t)(fa + x->imm);
    int mmio = x_mem && (addr & 0xFFFE) == 0177776;
    int odd = x_mem && !x->byte && (addr & 1);
    int smc_now = x->kind == CC_UK_ST && !mmio && ((uint16_t)(fa + c->x_smc_k) >> 5) == 0;
    int pn = (psw_x >> 3) & 1, pz = (psw_x >> 2) & 1, pv = (psw_x >> 1) & 1, pcy = psw_x & 1;
    int br_cond;
    switch (x->op & 15) {
    case 0: br_cond = fa != 0; break;
    case 1: br_cond = 1; break;
    case 2: br_cond = !pz; break;
    case 3: br_cond = pz; break;
    case 4: br_cond = !(pn ^ pv); break;
    case 5: br_cond = pn ^ pv; break;
    case 6: br_cond = !(pz | (pn ^ pv)); break;
    case 7: br_cond = pz | (pn ^ pv); break;
    case 8: br_cond = !pn; break;
    case 9: br_cond = pn; break;
    case 10: br_cond = !(pcy | pz); break;
    case 11: br_cond = pcy | pz; break;
    case 12: br_cond = !pv; break;
    case 13: br_cond = pv; break;
    case 14: br_cond = !pcy; break;
    default: br_cond = pcy;
    }
    uint16_t mmio_rd = x->byte ? sext8((addr & 1) ? psw_x >> 8 : psw_x) : psw_x;
    uint16_t mmio_base = x->setcc ? mov_cc(psw_x, fb, x->byte) : psw_x;
    uint16_t mmio_wr0 = x->byte ? ((addr & 1) ? (uint16_t)((fb & 0xFF) << 8 | (mmio_base & 0xFF))
                                              : (uint16_t)((mmio_base & 0xFF00) | (fb & 0xFF)))
                                : fb;
    uint16_t mmio_wr = (uint16_t)((mmio_wr0 & ~020) | (psw_x & 020));

    int e_ld = 0, e_st = 0, e_gpr_we = 0, e_psw_we = 0, e_ld_psw = 0, e_reset = 0;
    uint16_t e_res = x_mem ? addr : alu_y, e_psw = psw_x;
    switch (x->kind) {
    case CC_UK_ALU:
        e_gpr_we = is_gpr(x->rd);
        if (x->rd == PSWI) {
            e_psw_we = 1;
            e_psw = alu_y;
        } else if (x->setcc) {
            e_psw_we = 1;
            e_psw = (uint16_t)((psw_x & 0xFFF0) | alu_cc);
        }
        break;
    case CC_UK_LD:
        e_gpr_we = is_gpr(x->rd);
        if (mmio) {
            e_res = mmio_rd;
            if (x->rd == PSWI) {
                e_psw_we = 1;
                e_psw = mmio_rd;
            } else if (x->setcc) {
                e_psw_we = 1;
                e_psw = mov_cc(psw_x, mmio_rd, x->byte);
            }
        } else {
            e_ld = 1;
            e_ld_psw = x->setcc || x->rd == PSWI;
        }
        break;
    case CC_UK_ST:
        if (mmio) {
            e_psw_we = 1;
            e_psw = mmio_wr;
        } else {
            e_st = 1;
            if (x->setcc) {
                e_psw_we = 1;
                e_psw = mov_cc(psw_x, fb, x->byte);
            }
        }
        break;
    case CC_UK_SYS:
        if (x->op == CC_SYS_MTPS) {
            e_psw_we = 1;
            e_psw = (uint16_t)((psw_x & 0xFF00) | (ea & 0340) | (psw_x & 020) | (ea & 017));
        } else if (x->op == CC_SYS_SPL) {
            e_psw_we = 1;
            e_psw = (uint16_t)((psw_x & 0xFF00) | (x->imm & 7) << 5 | (psw_x & 037));
        } else
            e_reset = 1;
        break;
    case CC_UK_EIS:
        e_gpr_we = is_gpr(x->rd);
        e_res = x->op == CC_EIS_LO ? c->eis.lo : c->eis.hi;
        if (x->setcc) {
            e_psw_we = 1;
            e_psw = (uint16_t)((psw_x & 0xFFF0) | c->eis.cc);
        }
        break;
    default:
        break;
    }

    int x_use1 = !x->a_imm && x->rs1 != ZRI;
    int x_use2 = (!x->b_imm || x->kind == CC_UK_ST) && x->rs2 != ZRI;
    int x_use_psw = x->setcc || x->kind == CC_UK_BR || x->kind == CC_UK_SYS || x_mem ||
                    x->rs1 == PSWI || x->rs2 == PSWI;
    int ld_haz = (c->m_valid && c->m_ld &&
                  ((x_use1 && c->m_gpr_we && c->m_rd == x->rs1) ||
                   (x_use2 && c->m_gpr_we && c->m_rd == x->rs2) || (x_use_psw && c->m_ld_psw))) ||
                 (c->w_valid && c->w_ld &&
                  ((x_use1 && c->w_gpr_we && c->w_rd == x->rs1) ||
                   (x_use2 && c->w_gpr_we && c->w_rd == x->rs2) || (x_use_psw && c->w_ld_psw)));
    int m_free = !c->m_valid || m_fire;
    int psw_haz = c->x_psw_op && ((c->m_valid && (c->m_psw_we || c->m_ld_psw)) ||
                                  (c->w_valid && (c->w_psw_we || c->w_ld_psw)));
    int x_eis_run = x->valid && c->x_eis_op;
    int eis_start = x_eis_run && !c->eis_go && !ld_haz && !psw_haz;
    int eis_wait = x_eis_run && !(c->eis_go && c->eis.done);
    int x_hold = x->valid && (!m_free || ld_haz || psw_haz || w_wait || eis_wait);
    int x_fire = x->valid && !x_hold && !fault_w;
    int fault_x = x_fire && odd;
    int x_pass = x_fire && !odd;
    int br_redir = x->kind == CC_UK_BR && br_cond != ((x->op >> 4) & 1);
    int pc_write = x->kind == CC_UK_ALU && x->rd == PCI;
    int smc_redir = x->last && (c->x_smc || smc_now);
    int ex_redir = x_pass && (pc_write || br_redir || smc_redir);
    int ex_req = ex_redir || fault_x;
    int x_free = !x->valid || x_fire;
    int u_ready = x_free && !fault_w;
    int u_b_val = !u->b_imm || u->kind == CC_UK_ST;
    int x_wr_gpr = x->valid && (x->kind == CC_UK_ALU || x->kind == CC_UK_LD || x->kind == CC_UK_EIS) &&
                   is_gpr(x->rd);
    int a_fx = x_wr_gpr && x->rd == u->rs1;
    int a_fm = !a_fx && c->m_valid && c->m_gpr_we && c->m_rd == u->rs1;
    int b_fx = x_wr_gpr && x->rd == u->rs2;
    int b_fm = !b_fx && c->m_valid && c->m_gpr_we && c->m_rd == u->rs2;
    int a_m = a_fx || (a_fm && !m_fire), a_w = a_fm && m_fire;
    int b_m = b_fx || (b_fm && !m_fire), b_w = b_fm && m_fire;
    int ldp = x_fire && x->kind == CC_UK_EIS && x->op == CC_EIS_LDP;

    /* ---- Redirects to the fetch unit */
    int id_flush = c->fl_q;
    int f_redirect = !c->booted || (c->fl_q && c->fl_redir) || (c->d.id_redirect && !id_flush);
    uint16_t f_redirect_pc = !c->booted ? c->reset_pc : (c->fl_q && c->fl_redir) ? c->fl_pc :
                             c->d.id_redirect_pc;
    int smc_flush = c->fl_q && c->fl_smc;

    /* ---- ID */
    int pipe_empty = !c->sk.valid && !x->valid && !c->m_valid && !c->w_valid;
    cc_decode_in_t din = {
        .flush = id_flush, .trap_req = c->fl_q && c->fl_trap, .u_ready = !c->sk.valid,
        .irq_req = in->irq_req, .irq_pri = in->irq_pri, .psw_prio = (c->psw >> 5) & 7,
        .pipe_empty = pipe_empty, .trap_vec = 004, .trap_pc = c->fl_tpc, .trap_ipc = c->fl_tipc,
        .irq_vec = in->irq_vec
    };
    cc_decode_out_t dout;
    cc_decode_comb(&c->d, &c->f, &din, &dout);

    /* What this cycle shows outside */
    c->retired = w_fire && c->w_last;
    c->retired_pc = c->w_pc;
    c->retired_npc = c->w_next_pc;
    c->irq_ack = c->booted && dout.irq_ack;
    c->bus_init = w_fire && c->w_reset;
    c->halted = dout.stop && dout.idle && pipe_empty && !c->d.id_redirect;
    c->waiting = c->d.waiting;

    /* =================================================== clock edge */
    c->eis_started = 0;
    cc_uop_t u0 = *u, du0 = c->d.u;     /* before the decoder changes them */
    if (!c->booted)
        cc_decode_reset(&c->d);
    else
        cc_decode_clock(&c->d, &c->f, &din);
    cc_fetch_in_t fin = {
        .redirect = f_redirect, .hold = c->smc_hold || smc_flush, .consume = c->booted ? dout.q_consume : 0,
        .ack = i_ack, .err = i_err, .stall = i_stall, .redirect_pc = f_redirect_pc, .dat = dat
    };
    cc_fetch_clock(&c->f, &fin);

    /* skid buffer */
    if (id_flush)
        c->sk.valid = 0;
    else if (c->sk.valid) {
        if (u_ready)
            c->sk.valid = 0;
    } else if (du0.valid && !u_ready) {
        c->sk = du0;
        c->sk.valid = 1;
    }

    /* EIS unit (before X changes: it uses ea, eb, x->op) */
    if (fault_w) {
        c->eis.busy = 0;
        c->eis.done = 0;
    } else {
        if (ldp) {
            c->eis.ph = ea;
            c->eis.pl = eb;
        }
        if (c->eis.busy == 0 && eis_start) {
            int op = x->op & 3;
            uint16_t hi = (op & 1) ? c->eis.ph : eb, lo = c->eis.pl;
            unsigned cc = 0;
            c->eis.busy = eis_edges(op, ea, c->eis.ph, c->eis.pl);
            c->eis_started = c->eis.busy;
            pdp_eis(op, &hi, &lo, ea, &cc);
            c->eis.hi = hi;
            c->eis.lo = lo;
            c->eis.cc = cc;
            c->eis.done = 0;
        } else if (c->eis.busy > 0) {
            if (--c->eis.busy == 0)
                c->eis.done = 1;
        }
    }

    c->booted = 1;
    c->fl_q = fault_w || ex_req;
    if (fault_w) {
        c->fl_redir = 0;
        c->fl_trap = 1;
        c->fl_smc = 0;
        c->fl_tpc = c->w_next_pc;
        c->fl_tipc = c->w_pc;
    } else {
        c->fl_redir = ex_redir;
        c->fl_trap = fault_x;
        c->fl_smc = ex_redir && smc_redir && !pc_write && !br_redir;
        c->fl_pc = pc_write ? alu_y : br_redir ? (br_cond ? eb : x->next_pc) : x->next_pc;
        c->fl_tpc = x->next_pc;
        c->fl_tipc = x->pc;
    }
    if (smc_flush)
        c->smc_hold = 1;
    else if (!c->m_valid && !c->w_valid)
        c->smc_hold = 0;
    if (wb_gpr && c->w_rd < 12)
        c->rf[c->w_rd] = w_val;
    if (wb_psw)
        c->psw = w_psw_v;

    /* W <- M */
    if (fault_w)
        c->w_valid = 0;
    else if (w_free) {
        c->w_valid = m_fire;
        if (m_fire) {
            c->w_ld = c->m_ld;
            c->w_bus = m_bus;
            c->w_byte = c->m_byte;
            c->w_rd = c->m_rd;
            c->w_gpr_we = c->m_gpr_we;
            c->w_psw_we = c->m_psw_we;
            c->w_ld_psw = c->m_ld_psw;
            c->w_res = c->m_res;
            c->w_psw = c->m_psw;
            c->w_last = c->m_last;
            c->w_pc = c->m_pc;
            c->w_next_pc = c->m_next_pc;
            c->w_reset = c->m_reset;
        }
    }
    /* M <- X */
    if (fault_w)
        c->m_valid = 0;
    else if (m_free) {
        c->m_valid = x_pass;
        if (x_pass) {
            c->m_ld = e_ld;
            c->m_st = e_st;
            c->m_byte = x->byte;
            c->m_rd = x->rd;
            c->m_gpr_we = e_gpr_we;
            c->m_psw_we = e_psw_we;
            c->m_ld_psw = e_ld_psw;
            c->m_res = e_res;
            c->m_sd = fb;
            c->m_last = x->last;
            c->m_psw = e_psw;           /* the ALU flags, merged (alu_late) */
            c->m_pc = x->pc;
            c->m_next_pc = x->next_pc;
            c->m_reset = e_reset;
        }
    }
    if (fault_w || x_fire)
        c->eis_go = 0;
    else if (eis_start)
        c->eis_go = 1;
    /* X <- RR */
    int x_valid_n = x->valid;
    if (fault_w || fault_x) {
        x_valid_n = 0;
        c->x_smc = 0;
    } else if (!x_hold) {
        if (x_fire)
            c->x_smc = (c->x_smc || smc_now) && !x->last;
        x_valid_n = u_valid && u_ready && !id_flush && !ex_req;
    }
    if (x_hold) {
        c->x_a = ref_a;
        c->x_b = ref_b;
        c->x_psw = psw_ref;
        c->sa_m = c->sa_w = 0;
        c->sa_x = 1;
        c->sb_m = c->sb_w = 0;
        c->sb_x = 1;
    } else if (u_valid && u_ready) {
        c->sa_m = a_m;
        c->sa_w = a_w;
        c->sa_x = !a_m && !a_w;
        c->sb_m = u_b_val && b_m;
        c->sb_w = u_b_val && b_w;
        c->sb_x = !(u_b_val && (b_m || b_w));
        c->x_psw_op = (!u0.a_imm && u0.rs1 == PSWI) || (u_b_val && u0.rs2 == PSWI);
        c->x_alu_op = u0.kind == CC_UK_ALU ? u0.op : CC_ALU_ADD;
        c->x_alu_byte = u0.kind == CC_UK_ALU ? u0.byte : 0;
        c->x_eis_op = u0.kind == CC_UK_EIS && (u0.op >> 2) == 0;
        c->x_cc_alu = u0.kind == CC_UK_ALU && u0.rd != PSWI && u0.setcc;
        c->x_smc_k = (uint16_t)(u0.imm - u0.next_pc);
        *x = u0;
        c->x_a = u0.a_imm ? u0.imm : rr_a;
        c->x_b = u_b_val ? rr_b : u0.imm;
        c->x_psw = psw_rr;
    }
    x->valid = x_valid_n;

    /* Arbiter registers */
    {
        int pop = resp && c->a_count != 0, push = accept;
        int alive = 0;
        for (int k = 0; k < 2; k++)
            if (((c->a_live >> k) & 1) && (((c->a_ids >> k) & 1) ? ib.cyc : d_cyc))
                alive |= 1 << k;
        int ids_pop = pop ? c->a_ids >> 1 : c->a_ids;
        int live_pop = pop ? alive >> 1 : alive;
        int cnt_pop = pop ? c->a_count - 1 : c->a_count;
        int ids = 0, live = 0;
        for (int k = 0; k < 2; k++) {
            if (push && cnt_pop == k) {
                ids |= sel << k;
                live |= 1 << k;
            } else {
                ids |= ((ids_pop >> k) & 1) << k;
                live |= ((live_pop >> k) & 1) << k;
            }
        }
        c->a_ids = ids;
        c->a_live = live;
        c->a_count = cnt_pop + push;
        c->a_locked = any && !accept;
        c->a_lock_sel = sel;
    }
}

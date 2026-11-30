/* cpu.c - Functional PDP-11 CPU of the uPDP-11 emulator (see cpu.h)
 *
 * A line-by-line translation of model/pdp11_isa.py (and alu_ref.py), which is
 * the reference: sim/emu_check.py runs both in lockstep. Faults are taken with
 * longjmp back to cpu_step, as the model does with exceptions:
 *   F_TRAP   instruction trap (reserved, EMT, TRAP...): registers restored,
 *            pushes the address after the opcode
 *   F_FETCH  odd or non-existent fetch (also of an extension word): registers
 *            restored, trap to 004 pushing the instruction address
 *   F_BUS    odd word data access or bus error: side effects stay, trap to 004
 *            pushing the address after the whole instruction
 * A fault while taking a trap halts the CPU (double fault).
 */
#include "cpu.h"

#include <string.h>

enum { F_TRAP = 1, F_FETCH, F_BUS };

#define PSW_ADDR 0177776u

/* ------------------------------------------------------------------ ALU */
enum {
    A_ADD, A_SUB, A_CMP, A_BIT, A_BIC, A_BIS, A_XOR, A_MOV,
    A_CLR, A_COM, A_INC, A_DEC, A_NEG, A_ADC, A_SBC, A_TST,
    A_ROR, A_ROL, A_ASR, A_ASL, A_SWAB, A_SXT
};

/* a = source, b = destination; flags NZVC in *cc (in and out); returns the
 * result (in byte mode merged with the high byte of b, or sign-extended for
 * MOV). The operations are numbered as in the core (updp11_defs.vh). */
uint16_t pdp_alu(int op, int byte, uint16_t a, uint16_t b, unsigned *pcc)
{
    if (op == A_SWAB || op == A_SXT)
        byte = 0;
    unsigned m = byte ? 0377 : 0177777;
    unsigned sign = byte ? 0200 : 0100000;
    unsigned mn = sign, mx = byte ? 0177 : 077777;
    unsigned cc = *pcc & 017;
    unsigned N = (cc >> 3) & 1, Z = (cc >> 2) & 1, V = (cc >> 1) & 1, C = cc & 1;
    unsigned src = a & m, src2 = b & m, dst = 0, we = 017;

#define NZ(d) do { N = ((d) & sign) ? 1 : 0; Z = ((d) == 0); } while (0)
    switch (op) {
    case A_ADD:
        dst = (src2 + src) & m; NZ(dst);
        V = ((~src ^ src2) & (src ^ dst) & sign) ? 1 : 0;
        C = dst < src;
        break;
    case A_SUB:
        dst = (src2 - src) & m; NZ(dst);
        V = ((src ^ src2) & (~src ^ dst) & sign) ? 1 : 0;
        C = src2 < src;
        break;
    case A_CMP:
        dst = (src - src2) & m; NZ(dst);
        V = ((src ^ src2) & (~src2 ^ dst) & sign) ? 1 : 0;
        C = src < src2;
        break;
    case A_BIT: dst = src2 & src; NZ(dst); V = 0; we = 016; break;
    case A_BIC: dst = src2 & ~src & m; NZ(dst); V = 0; we = 016; break;
    case A_BIS: dst = src2 | src; NZ(dst); V = 0; we = 016; break;
    case A_XOR: dst = src ^ src2; NZ(dst); V = 0; we = 016; break;
    case A_MOV: dst = src; NZ(dst); V = 0; we = 016; break;
    case A_CLR: dst = 0; N = 0; Z = 1; V = 0; C = 0; break;
    case A_COM: dst = src2 ^ m; NZ(dst); V = 0; C = 1; break;
    case A_INC: dst = (src2 + 1) & m; NZ(dst); V = dst == mn; we = 016; break;
    case A_DEC: dst = (src2 - 1) & m; NZ(dst); V = dst == mx; we = 016; break;
    case A_NEG: dst = (0u - src2) & m; NZ(dst); V = dst == mn; C = Z ^ 1; break;
    case A_ADC: dst = (src2 + C) & m; NZ(dst); V = C && dst == mn; C = C & Z; break;
    case A_SBC: dst = (src2 - C) & m; NZ(dst); V = C && dst == mx; C = C && dst == m; break;
    case A_TST: dst = src2; NZ(dst); V = 0; C = 0; break;
    case A_ROR:
        dst = (src2 >> 1) | (C ? sign : 0); NZ(dst);
        C = src2 & 1; V = N ^ C;
        break;
    case A_ROL:
        dst = ((src2 << 1) | C) & m; NZ(dst);
        C = (src2 & sign) ? 1 : 0; V = N ^ C;
        break;
    case A_ASR:
        dst = (src2 >> 1) | (src2 & sign); NZ(dst);
        C = src2 & 1; V = N ^ C;
        break;
    case A_ASL:
        dst = (src2 << 1) & m; NZ(dst);
        C = (src2 & sign) ? 1 : 0; V = N ^ C;
        break;
    case A_SWAB:
        dst = ((src2 >> 8) | (src2 << 8)) & 0177777;
        N = (dst & 0200) ? 1 : 0; Z = (dst & 0377) == 0; V = 0; C = 0;
        break;
    case A_SXT:
        dst = N ? 0177777 : 0; Z = N ^ 1; V = 0; we = 006;
        break;
    }
#undef NZ
    uint16_t y;
    if (byte)
        y = (op == A_MOV) ? (uint16_t)((dst & 0200) ? (0177400 | dst) : dst)
                          : (uint16_t)((b & 0177400) | dst);
    else
        y = (uint16_t)dst;
    unsigned nw = (N << 3) | (Z << 2) | (V << 1) | C;
    *pcc = (nw & we) | (cc & ~we & 017);
    return y;
}

static uint16_t alu(cpu_t *c, int op, int byte, uint16_t a, uint16_t b)
{
    unsigned cc = c->psw & 017;
    uint16_t y = pdp_alu(op, byte, a, b, &cc);
    c->psw = (uint16_t)((c->psw & ~017) | cc);
    return y;
}

/* ------------------------------------------------------------------ EIS */
static int32_t s16(uint32_t v) { return (int16_t)(v & 0xFFFF); }

/* MUL (0), DIV (1), ASH (2), ASHC (3) as in SIMH: hi = R, lo = R|1 */
void pdp_eis(int op, uint16_t *phi, uint16_t *plo, uint16_t src2, unsigned *pcc)
{
    uint32_t hi = *phi, lo = *plo;
    int n = 0, z = 0, v = 0, c = 0;
    if (op == 0) {                                          /* MUL */
        int32_t d = s16(hi) * s16(src2);
        hi = ((uint32_t)d >> 16) & 0xFFFF;
        lo = (uint32_t)d & 0xFFFF;
        n = d < 0; z = d == 0; c = !(d >= -0100000 && d <= 077777);
    } else if (op == 1) {                                   /* DIV */
        uint32_t src = (hi << 16) | lo;
        if (src2 == 0) {
            z = v = c = 1;
        } else if (src == 0x80000000u && src2 == 0xFFFF) {
            v = 1;
        } else {
            int64_t s = (int32_t)src, d2 = s16(src2);
            int64_t q = (s < 0 ? -s : s) / (d2 < 0 ? -d2 : d2);
            if ((s < 0) != (d2 < 0))
                q = -q;
            n = q < 0;
            if (!(q >= -0100000 && q <= 077777)) {
                v = 1;
            } else {
                hi = (uint32_t)q & 0xFFFF;
                lo = (uint32_t)(s - d2 * q) & 0xFFFF;
                z = q == 0;
            }
        }
    } else if (op == 2) {                                   /* ASH */
        int k = src2 & 077;
        int sign = (hi >> 15) & 1;
        int64_t src = s16(hi), d;
        if (k == 0) {
            d = src;
        } else if (k <= 15) {
            d = src * ((int64_t)1 << k);
            int64_t i = (src >> (16 - k)) & 0xFFFF;
            v = i != ((d & 0x8000) ? 0xFFFF : 0);
            c = (int)(i & 1);
        } else if (k <= 31) {
            d = 0;
            v = src != 0;
            c = (int)((src * ((int64_t)1 << (k - 16))) & 1);
        } else if (k == 32) {
            d = -sign;
            c = sign;
        } else {
            d = (src >> (64 - k)) | ((int64_t)-sign * ((int64_t)1 << (k - 32)));
            c = (int)((src >> (63 - k)) & 1);
        }
        hi = (uint32_t)d & 0xFFFF;
        n = (hi >> 15) & 1; z = hi == 0;
    } else {                                                /* ASHC */
        int k = src2 & 077;
        int sign = (hi >> 15) & 1;
        int64_t src = (int32_t)((hi << 16) | lo), d;
        if (k == 0) {
            d = src;
        } else if (k <= 31) {
            d = (src * ((int64_t)1 << k)) & 0xFFFFFFFF;
            int64_t i = (src >> (32 - k)) | ((int64_t)-sign * ((int64_t)1 << k));
            v = i != ((d & 0x80000000) ? -1 : 0);
            c = (int)(i & 1);
        } else if (k == 32) {
            d = -sign;
            c = sign;
        } else {
            d = (src >> (64 - k)) | ((int64_t)-sign * ((int64_t)1 << (k - 32)));
            c = (int)((src >> (63 - k)) & 1);
        }
        hi = (uint32_t)(d >> 16) & 0xFFFF;
        lo = (uint32_t)d & 0xFFFF;
        n = (hi >> 15) & 1; z = (hi | lo) == 0;
    }
    *phi = (uint16_t)hi;
    *plo = (uint16_t)lo;
    *pcc = ((unsigned)!!n << 3) | ((unsigned)!!z << 2) | ((unsigned)!!v << 1) | (unsigned)!!c;
}

/* --------------------------------------------------------------- memory */
static _Noreturn void fault(cpu_t *c, int kind, uint16_t vec)
{
    c->trapvec = vec;
    longjmp(c->jb, kind);
}

static int is_psw(cpu_t *c, uint16_t a)
{
    return c->psw_mmio && (a & 0xFFFE) == PSW_ADDR;
}

static void set_psw_mmio(cpu_t *c, uint16_t v)
{
    c->psw = (uint16_t)((v & ~020) | (c->psw & 020));      /* the T bit is not written */
}

static uint16_t rw(cpu_t *c, uint16_t a)
{
    uint16_t v;
    if (a & 1)
        fault(c, F_BUS, 4);
    if (is_psw(c, a))
        return c->psw;
    if (c->rd(c->ctx, a, 0, 0, &v))
        fault(c, F_BUS, 4);
    return v;
}

static void ww(cpu_t *c, uint16_t a, uint16_t v)
{
    if (a & 1)
        fault(c, F_BUS, 4);
    if (is_psw(c, a)) {
        set_psw_mmio(c, v);
        return;
    }
    if (c->wr(c->ctx, a, 0, v))
        fault(c, F_BUS, 4);
}

static uint16_t rb(cpu_t *c, uint16_t a)
{
    uint16_t v;
    if (is_psw(c, a))
        return (a & 1) ? (uint16_t)(c->psw >> 8) : (uint16_t)(c->psw & 0xFF);
    if (c->rd(c->ctx, a, 1, 0, &v))
        fault(c, F_BUS, 4);
    return v & 0xFF;
}

static void wb(cpu_t *c, uint16_t a, uint16_t v)
{
    if (is_psw(c, a)) {
        if (a & 1)
            set_psw_mmio(c, (uint16_t)((c->psw & 0xFF) | ((v & 0xFF) << 8)));
        else
            set_psw_mmio(c, (uint16_t)((c->psw & 0xFF00) | (v & 0xFF)));
        return;
    }
    if (c->wr(c->ctx, a, 1, v & 0xFF))
        fault(c, F_BUS, 4);
}

static uint16_t fetch(cpu_t *c)
{
    uint16_t a = c->r[7], v;
    if ((a & 1) || c->rd(c->ctx, a, 0, 1, &v))
        fault(c, F_FETCH, 4);
    c->r[7] = (uint16_t)(a + 2);
    return v;
}

/* ------------------------------------------------------------- operands */
static uint16_t ea(cpu_t *c, int mode, int reg, int byte)
{
    int inc = (byte && reg < 6) ? 1 : 2;
    uint16_t *r = c->r, a, x;
    switch (mode) {
    case 1: return r[reg];
    case 2: a = r[reg]; r[reg] = (uint16_t)(r[reg] + inc); return a;
    case 3: a = rw(c, r[reg]); r[reg] = (uint16_t)(r[reg] + 2); return a;
    case 4:
        if (reg == 7)
            fault(c, F_TRAP, 010);
        r[reg] = (uint16_t)(r[reg] - inc);
        return r[reg];
    case 5:
        if (reg == 7)
            fault(c, F_TRAP, 010);
        r[reg] = (uint16_t)(r[reg] - 2);
        return rw(c, r[reg]);
    case 6: x = fetch(c); return (uint16_t)(r[reg] + x);
    default: x = fetch(c); return rw(c, (uint16_t)(r[reg] + x));
    }
}

static void check_resv(cpu_t *c, int mode, int reg)
{
    if (reg == 7 && (mode == 4 || mode == 5))
        fault(c, F_TRAP, 010);
}

/* Read an operand: value; *addr = its address, or -1 for a register */
static uint16_t read_op(cpu_t *c, int mode, int reg, int byte, int32_t *addr)
{
    check_resv(c, mode, reg);
    if (mode == 0) {
        *addr = -1;
        return byte ? (c->r[reg] & 0xFF) : c->r[reg];
    }
    uint16_t a = ea(c, mode, reg, byte);
    *addr = a;
    return byte ? rb(c, a) : rw(c, a);
}

static int32_t dst_addr(cpu_t *c, int mode, int reg, int byte)
{
    check_resv(c, mode, reg);
    return mode == 0 ? -1 : ea(c, mode, reg, byte);
}

static void write_dst(cpu_t *c, int reg, int32_t addr, int byte, uint16_t v, int sext)
{
    if (addr < 0) {
        if (byte) {
            if (sext)
                c->r[reg] = (v & 0200) ? (uint16_t)(0177400 | (v & 0377)) : (uint16_t)(v & 0377);
            else
                c->r[reg] = (uint16_t)((c->r[reg] & 0xFF00) | (v & 0xFF));
        } else {
            c->r[reg] = v;
        }
    } else if (byte) {
        wb(c, (uint16_t)addr, v);
    } else {
        ww(c, (uint16_t)addr, v);
    }
}

static void push(cpu_t *c, uint16_t v)
{
    c->r[6] = (uint16_t)(c->r[6] - 2);
    ww(c, c->r[6], v);
}

static uint16_t pop(cpu_t *c)
{
    uint16_t v = rw(c, c->r[6]);
    c->r[6] = (uint16_t)(c->r[6] + 2);
    return v;
}

/* As in SIMH: read the vector, then push PSW and PC */
static void trap(cpu_t *c, uint16_t vec, uint16_t pc)
{
    c->in_trap = 1;
    uint16_t new_pc = rw(c, vec);
    uint16_t new_psw = rw(c, (uint16_t)(vec + 2));
    uint16_t sp = c->r[6];
    ww(c, (uint16_t)(sp - 2), c->psw);
    ww(c, (uint16_t)(sp - 4), pc);
    c->r[6] = (uint16_t)(sp - 4);
    c->r[7] = new_pc;
    c->psw = new_psw;
    c->in_trap = 0;
    c->trapped = 1;
    c->trapvec = vec;
}

int cpu_n_ext(uint16_t ir)
{
#define EXT(f) ((((f) >> 3 & 7) == 6 || ((f) >> 3 & 7) == 7 || \
                 (((f) & 7) == 7 && (((f) >> 3 & 7) == 2 || ((f) >> 3 & 7) == 3))) ? 1 : 0)
    int b15 = ir >> 15, op3 = (ir >> 12) & 7, op6 = (ir >> 6) & 077;
    if (op3 >= 1 && op3 <= 6)
        return EXT((ir >> 6) & 077) + EXT(ir & 077);
    int one = 0;
    if (op3 == 7 && !b15 && ((ir >> 9) & 7) <= 4)
        one = 1;
    else if (op3 == 0) {
        if ((op6 >= 050 && op6 <= 063) || op6 == 067 || (b15 && op6 == 064))
            one = 1;
        else if (!b15 && (op6 == 001 || op6 == 003 || (ir >> 9) == 004))
            one = 1;
    }
    return one ? EXT(ir & 077) : 0;
#undef EXT
}

/* Reserved modes in any operand: trap before executing */
static void precheck(cpu_t *c, uint16_t ir)
{
    int b15 = ir >> 15, op3 = (ir >> 12) & 7, op6 = (ir >> 6) & 077;
    int sm = (ir >> 9) & 7, sr = (ir >> 6) & 7, dm = (ir >> 3) & 7, dr = ir & 7;
    if (op3 >= 1 && op3 <= 6) {
        check_resv(c, sm, sr);
        check_resv(c, dm, dr);
    } else if ((op3 == 7 && !b15 && sm == 4) || (op3 == 7 && !b15 && sm < 4 && c->eis) ||
               (op3 == 0 && ((op6 >= 050 && op6 <= 063) || op6 == 067 ||
                             (!b15 && (op6 == 001 || op6 == 003)) || (b15 && op6 == 064) ||
                             (!b15 && (ir >> 9) == 004)))) {
        check_resv(c, dm, dr);
    }
}

static int cond(cpu_t *c, int cc)
{
    int n = (c->psw >> 3) & 1, z = (c->psw >> 2) & 1, v = (c->psw >> 1) & 1, cy = c->psw & 1;
    switch (cc) {
    case 1: return 1;
    case 2: return !z;
    case 3: return z;
    case 4: return !(n ^ v);
    case 5: return n ^ v;
    case 6: return !(z || (n ^ v));
    case 7: return z || (n ^ v);
    case 8: return !n;
    case 9: return n;
    case 10: return !(cy || z);
    case 11: return cy || z;
    case 12: return !v;
    case 13: return v;
    case 14: return !cy;
    default: return cy;
    }
}

static void execute(cpu_t *c, uint16_t ir)
{
    uint16_t *r = c->r;
    int b15 = ir >> 15, op3 = (ir >> 12) & 7, op6 = (ir >> 6) & 077;
    int sm = (ir >> 9) & 7, sr = (ir >> 6) & 7, dm = (ir >> 3) & 7, dr = ir & 7;
    int32_t addr, saddr;
    uint16_t src, dst, v;

    /* ---- double operand */
    if (op3 >= 1 && op3 <= 6) {
        int byte = b15 && op3 != 6;
        static const int ops[7] = { 0, A_MOV, A_CMP, A_BIT, A_BIC, A_BIS, A_ADD };
        int op = (op3 == 6 && b15) ? A_SUB : ops[op3];
        src = read_op(c, sm, sr, byte, &saddr);
        if (op == A_MOV) {
            addr = dst_addr(c, dm, dr, byte);
            v = alu(c, A_MOV, byte, src, 0);
            write_dst(c, dr, addr, byte, v, 1);
        } else if (op == A_CMP || op == A_BIT) {
            dst = read_op(c, dm, dr, byte, &addr);
            alu(c, op, byte, src, dst);
        } else {
            dst = read_op(c, dm, dr, byte, &addr);
            v = alu(c, op, byte, src, dst);
            write_dst(c, dr, addr, byte, v, 0);
        }
        return;
    }

    if (op3 == 7) {
        if (b15)
            fault(c, F_TRAP, 010);                          /* FPU */
        if (sm == 4) {                                      /* XOR */
            src = r[sr];
            dst = read_op(c, dm, dr, 0, &addr);
            write_dst(c, dr, addr, 0, alu(c, A_XOR, 0, src, dst), 0);
            return;
        }
        if (sm == 7) {                                      /* SOB */
            if (sr == 7)
                fault(c, F_TRAP, 010);
            r[sr] = (uint16_t)(r[sr] - 1);
            if (r[sr] != 0)
                r[7] = (uint16_t)(r[7] - 2 * (ir & 077));
            return;
        }
        if (sm < 4 && c->eis) {                             /* MUL, DIV, ASH, ASHC */
            uint16_t src2 = read_op(c, dm, dr, 0, &addr);
            uint16_t hi = r[sr], lo = r[sr | 1];
            unsigned cc;
            c->eis_op = sm + 1;
            c->eis_ra = src2;
            c->eis_ph = hi;
            c->eis_pl = lo;
            pdp_eis(sm, &hi, &lo, src2, &cc);
            r[sr] = hi;
            if (sm != 2)
                r[sr | 1] = lo;
            c->psw = (uint16_t)((c->psw & ~017) | cc);
            return;
        }
        fault(c, F_TRAP, 010);                              /* FIS, 076 */
    }

    /* ---- op3 == 0 */
    if (((ir >> 11) & 017) == 0 && (b15 || ((ir >> 8) & 7))) {    /* branches */
        int cc = (b15 << 3) | ((ir >> 8) & 7);
        if (cond(c, cc)) {
            int off = ir & 0xFF;
            if (off & 0x80)
                off -= 0x100;
            r[7] = (uint16_t)(r[7] + 2 * off);
        }
        return;
    }
    if (b15 && (ir >> 8) == 0210)
        fault(c, F_TRAP, 030);                              /* EMT */
    if (b15 && (ir >> 8) == 0211)
        fault(c, F_TRAP, 034);                              /* TRAP */

    if (!b15) {
        if (ir == 0) { c->halted = 1; return; }
        if (ir == 1) { c->waiting = 1; return; }
        if (ir == 2 || ir == 6) {                           /* RTI, RTT */
            r[7] = pop(c);
            c->psw = pop(c);
            return;
        }
        if (ir == 3) fault(c, F_TRAP, 014);
        if (ir == 4) fault(c, F_TRAP, 020);
        if (ir == 5) {                                      /* RESET */
            c->resets++;
            if (c->on_reset)
                c->on_reset(c->ctx);
            return;
        }
        if (op6 == 001) {                                   /* JMP */
            if (dm == 0)
                fault(c, F_TRAP, 4);
            r[7] = (uint16_t)dst_addr(c, dm, dr, 0);
            return;
        }
        if ((ir >> 3) == 00020) {                           /* RTS */
            r[7] = r[dr];
            r[dr] = pop(c);
            return;
        }
        if ((ir >> 3) == 00023) {                           /* SPL */
            c->psw = (uint16_t)((c->psw & ~0340) | ((ir & 7) << 5));
            return;
        }
        if ((ir >> 5) == 0005) {                            /* condition codes */
            uint16_t mask = ir & 017;
            if (ir & 020)
                c->psw |= mask;
            else
                c->psw &= (uint16_t)~mask;
            return;
        }
        if (op6 == 003) {                                   /* SWAB */
            dst = read_op(c, dm, dr, 0, &addr);
            write_dst(c, dr, addr, 0, alu(c, A_SWAB, 0, 0, dst), 0);
            return;
        }
        if ((ir >> 9) == 004) {                             /* JSR */
            if (dm == 0)
                fault(c, F_TRAP, 4);
            uint16_t t = (uint16_t)dst_addr(c, dm, dr, 0);
            push(c, r[sr]);
            r[sr] = r[7];
            r[7] = t;
            return;
        }
        if (op6 == 064) {                                   /* MARK */
            r[6] = (uint16_t)(r[7] + 2 * (ir & 077));
            r[7] = r[5];
            r[5] = pop(c);
            return;
        }
        if (op6 == 067) {                                   /* SXT */
            addr = dst_addr(c, dm, dr, 0);
            write_dst(c, dr, addr, 0, alu(c, A_SXT, 0, 0, 0), 0);
            return;
        }
    }

    if (op6 >= 050 && op6 <= 063) {                         /* single operand */
        static const int ops[12] = { A_CLR, A_COM, A_INC, A_DEC, A_NEG, A_ADC, A_SBC, A_TST,
                                     A_ROR, A_ROL, A_ASR, A_ASL };
        int op = ops[op6 - 050], byte = b15;
        if (op == A_CLR) {
            addr = dst_addr(c, dm, dr, byte);
            write_dst(c, dr, addr, byte, alu(c, A_CLR, byte, 0, 0), 0);
        } else if (op == A_TST) {
            dst = read_op(c, dm, dr, byte, &addr);
            alu(c, A_TST, byte, 0, dst);
        } else {
            dst = read_op(c, dm, dr, byte, &addr);
            write_dst(c, dr, addr, byte, alu(c, op, byte, 0, dst), 0);
        }
        return;
    }

    if (b15 && op6 == 064) {                                /* MTPS */
        src = read_op(c, dm, dr, 1, &addr);
        c->psw = (uint16_t)((c->psw & ~0357) | (src & 0357));
        return;
    }
    if (b15 && op6 == 067) {                                /* MFPS */
        addr = dst_addr(c, dm, dr, 1);
        v = alu(c, A_MOV, 1, c->psw & 0xFF, 0);
        write_dst(c, dr, addr, 1, v, 1);
        return;
    }

    fault(c, F_TRAP, 010);
}

/* ----------------------------------------------------------- execution */
void cpu_init(cpu_t *c, void *ctx, cpu_rd_fn rd, cpu_wr_fn wr)
{
    memset(c, 0, sizeof *c);
    c->ctx = ctx;
    c->rd = rd;
    c->wr = wr;
    c->eis = 1;
    c->psw_mmio = 1;
}

void cpu_step(cpu_t *c)
{
    c->ipc = c->r[7];
    c->ir = 0;
    c->trapped = 0;
    c->saved = 0;
    c->in_trap = 0;
    int k = setjmp(c->jb);
    if (k == 0) {
        c->ir = fetch(c);
        memcpy(c->save, c->r, sizeof c->save);
        c->saved = 1;
        precheck(c, c->ir);
        execute(c, c->ir);
        c->instret++;
        return;
    }
    if (c->in_trap) {                   /* a fault while taking a trap */
        c->in_trap = 0;
        c->halted = 1;
        return;
    }
    uint16_t vec = c->trapvec;
    switch (k) {
    case F_TRAP:
        memcpy(c->r, c->save, sizeof c->r);
        trap(c, vec, (uint16_t)(c->ipc + 2));
        break;
    case F_FETCH:
        if (c->saved)
            memcpy(c->r, c->save, sizeof c->r);
        trap(c, 4, c->ipc);
        break;
    default:                            /* F_BUS */
        trap(c, 4, (uint16_t)(c->ipc + 2 + 2 * cpu_n_ext(c->ir)));
        break;
    }
    c->instret++;
}

void cpu_interrupt(cpu_t *c, uint16_t vec)
{
    c->waiting = 0;
    c->in_trap = 0;
    if (setjmp(c->jb) == 0) {
        trap(c, vec, c->r[7]);
        return;
    }
    c->in_trap = 0;
    c->halted = 1;                      /* fault while taking the interrupt */
}

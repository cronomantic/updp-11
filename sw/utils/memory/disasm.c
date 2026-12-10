/* disasm.c - the PDP-11 instructions as text (disasm.h) */
#include <string.h>
#include "disasm.h"

static char *o;                 /* where the text goes */
static unsigned pc;             /* the address of the next word */
static unsigned (*get)(unsigned);
static int words;

static void put(const char *s)
{
    while (*s)
        *o++ = *s++;
    *o = 0;
}

static void putc_(int c)
{
    *o++ = (char)c;
    *o = 0;
}

static void oct(unsigned v)
{
    char t[7];
    int k = 0;
    do {
        t[k++] = '0' + (v & 7);
        v >>= 3;
    } while (v);
    while (k)
        putc_(t[--k]);
}

static unsigned next(void)
{
    unsigned w = get(pc);
    pc += 2;
    words++;
    return w;
}

static const char *const regs[8] = {"R0", "R1", "R2", "R3", "R4", "R5", "SP", "PC"};

static void reg(int r) { put(regs[r & 7]); }

/* an operand: mode and register (6 bits) */
static void operand(int mr)
{
    int m = mr >> 3 & 7, r = mr & 7;
    if (r == 7 && (m == 2 || m == 3 || m == 6 || m == 7)) {
        unsigned x = next();
        if (m == 2) { putc_('#'); oct(x); return; }
        if (m == 3) { put("@#"); oct(x); return; }
        if (m == 7) putc_('@');
        oct((x + pc) & 0177777);        /* relative: the address itself */
        return;
    }
    switch (m) {
    case 0: reg(r); break;
    case 1: putc_('('); reg(r); putc_(')'); break;
    case 2: putc_('('); reg(r); put(")+"); break;
    case 3: put("@("); reg(r); put(")+"); break;
    case 4: put("-("); reg(r); putc_(')'); break;
    case 5: put("@-("); reg(r); putc_(')'); break;
    case 6: case 7: {
        unsigned x = next();
        if (m == 7) putc_('@');
        if (x >= 0177400) {     /* a small negative index: -n */
            putc_('-');
            x = (0 - x) & 0177777;
        }
        oct(x);
        putc_('('); reg(r); putc_(')');
        break;
    }
    }
}

static void name(const char *s, int byte)
{
    put(s);
    if (byte)
        putc_('B');
    putc_(' ');
}

static const char *const dbl[8] = {0, "MOV", "CMP", "BIT", "BIC", "BIS", "ADD", 0};
static const char *const single[16] = {   /* 0050DD-0063DD, then 0067DD */
    "CLR", "COM", "INC", "DEC", "NEG", "ADC", "SBC", "TST",
    "ROR", "ROL", "ASR", "ASL", 0, 0, 0, 0};
static const char *const branch[16] = {
    0, "BR", "BNE", "BEQ", "BGE", "BLT", "BGT", "BLE",
    "BPL", "BMI", "BHI", "BLOS", "BVC", "BVS", "BCC", "BCS"};
static const char *const eis[5] = {"MUL", "DIV", "ASH", "ASHC", "XOR"};

int disasm(unsigned addr, unsigned (*fetch)(unsigned), char *out)
{
    o = out;
    *o = 0;
    get = fetch;
    pc = addr & ~1u;
    words = 0;
    unsigned w = next();
    int byte = w >> 15;
    int op = w >> 12 & 7;

    if (op >= 1 && op <= 6 && dbl[op]) {               /* double operand */
        name(op == 6 ? (byte ? "SUB" : "ADD") : dbl[op], op != 6 && byte);
        operand(w >> 6);
        putc_(',');
        operand(w);
        return words;
    }
    if (!byte && op == 7) {                             /* EIS, XOR, SOB */
        int k = w >> 9 & 7;
        if (k <= 3) {
            name(eis[k], 0); operand(w); putc_(','); reg(w >> 6);
        } else if (k == 4) {
            name("XOR", 0); reg(w >> 6); putc_(','); operand(w);
        } else if (k == 7) {
            name("SOB", 0); reg(w >> 6); putc_(','); oct((pc - 2 * (w & 077)) & 0177777);
        } else {
            goto unknown;
        }
        return words;
    }
    unsigned hi = w & 0177400;
    if ((w & 0074000) == 0 && (byte || (hi & 0003400))) {  /* branches */
        int k = (int)(w >> 8 & 7) | (byte << 3);
        if (!branch[k])
            goto unknown;
        name(branch[k], 0);
        int d = (signed char)(w & 0377);
        oct((pc + 2 * d) & 0177777);
        return words;
    }
    if (hi == 0104000 || hi == 0104400) {
        name(hi == 0104000 ? "EMT" : "TRAP", 0);
        oct(w & 0377);
        return words;
    }
    if ((w & 0177000) == 0004000) {                       /* JSR */
        name("JSR", 0); reg(w >> 6); putc_(','); operand(w);
        return words;
    }
    unsigned s = w & 0077700;
    if (s >= 005000 && s <= 006300) {                     /* single operand */
        name(single[(s - 005000) >> 6], byte);
        operand(w);
        return words;
    }
    if (s == 006700 && !byte) { name("SXT", 0); operand(w); return words; }
    if (w >> 6 == 01064) { name("MTPS", 0); operand(w); return words; }
    if (w >> 6 == 01067) { name("MFPS", 0); operand(w); return words; }
    if (w >> 6 == 00001) { name("JMP", 0); operand(w); return words; }
    if (w >> 6 == 00003) { name("SWAB", 0); operand(w); return words; }
    if ((w & 0177700) == 0006400) { name("MARK", 0); oct(w & 077); return words; }
    if ((w & 0177770) == 0000200) { name("RTS", 0); reg(w); return words; }
    if ((w & 0177770) == 0000230) { name("SPL", 0); oct(w & 7); return words; }
    if (w >= 0000240 && w <= 0000277) {                   /* the flags */
        static const char *const cc[] = {"NOP", "CLC", "CLV", 0, "CLZ", 0, 0, 0,
                                         "CLN", 0, 0, 0, 0, 0, 0, "CCC"};
        static const char *const sc[] = {0, "SEC", "SEV", 0, "SEZ", 0, 0, 0,
                                          "SEN", 0, 0, 0, 0, 0, 0, "SCC"};
        const char *n = (w & 020 ? sc : cc)[w & 017];
        if (w == 0260) {
            put("NOP");         /* (260 sets nothing either) */
            return words;
        }
        if (!n) {               /* several flags: CLC!CLV... */
            int k = 0;
            for (int b = 3; b >= 0; b--)
                if (w & (1 << b)) {
                    if (k++)
                        putc_('!');
                    put((w & 020 ? sc : cc)[1 << b]);
                }
            return words;
        }
        put(n);
        return words;
    }
    if (w <= 6) {
        static const char *const misc[7] = {"HALT", "WAIT", "RTI", "BPT", "IOT", "RESET", "RTT"};
        put(misc[w]);
        return words;
    }
unknown:
    put(".WORD ");
    oct(w);
    return words;
}

/* dis.c - PDP-11 disassembler and symbol tables (see dis.h) */
#include "dis.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* ---------------------------------------------------------------- symbols */
static int by_val(const void *a, const void *b)
{
    const sym_t *x = a, *y = b;
    return (int)x->val - (int)y->val;
}

void sym_add(symtab_t *t, const char *name, uint16_t val)
{
    if (t->n == t->cap) {
        t->cap = t->cap ? 2 * t->cap : 256;
        t->s = realloc(t->s, (size_t)t->cap * sizeof *t->s);
    }
    sym_t *s = &t->s[t->n++];
    snprintf(s->name, sizeof s->name, "%s", name);
    s->val = val;
    qsort(t->s, (size_t)t->n, sizeof *t->s, by_val);   /* stable enough: few, at load */
}

int sym_load(symtab_t *t, const char *path)
{
    FILE *f = fopen(path, "r");
    if (!f)
        return -1;
    char name[64];
    unsigned v;
    int n = 0;
    while (fscanf(f, "%63s %o", name, &v) == 2) {
        sym_add(t, name, (uint16_t)v);
        n++;
    }
    fclose(f);
    return n;
}

void sym_free(symtab_t *t)
{
    free(t->s);
    t->s = NULL;
    t->n = t->cap = 0;
}

const char *sym_exact(const symtab_t *t, uint16_t v)
{
    if (!t)
        return NULL;
    int lo = 0, hi = t->n - 1;
    while (lo <= hi) {
        int mid = (lo + hi) / 2;
        if (t->s[mid].val < v)
            lo = mid + 1;
        else
            hi = mid - 1;
    }
    return lo < t->n && t->s[lo].val == v ? t->s[lo].name : NULL;
}

const char *sym_below(const symtab_t *t, uint16_t v, uint16_t *off)
{
    if (!t || !t->n || t->s[0].val > v)
        return NULL;
    int lo = 0, hi = t->n - 1;
    while (lo < hi) {                   /* last with val <= v */
        int mid = (lo + hi + 1) / 2;
        if (t->s[mid].val <= v)
            lo = mid;
        else
            hi = mid - 1;
    }
    /* among equal values, the first one */
    while (lo > 0 && t->s[lo - 1].val == t->s[lo].val)
        lo--;
    *off = (uint16_t)(v - t->s[lo].val);
    return t->s[lo].name;
}

int sym_lookup(const symtab_t *t, const char *name, uint16_t *v)
{
    for (int i = 0; t && i < t->n; i++) {
        const char *a = t->s[i].name, *b = name;
        while (*a && *b && toupper((unsigned char)*a) == toupper((unsigned char)*b))
            a++, b++;
        if (!*a && !*b) {
            *v = t->s[i].val;
            return 0;
        }
    }
    return -1;
}

/* ----------------------------------------------------------- disassembler */
typedef struct {
    uint16_t pc;                /* address of the next word to read */
    dis_rd_fn rd;
    void *ctx;
    const symtab_t *sym;
    uint16_t *w;
    int nw, bad;
} st_t;

static const char *const REG[8] = { "r0", "r1", "r2", "r3", "r4", "r5", "sp", "pc" };

static uint16_t next_word(st_t *s)
{
    uint16_t v = 0;
    if (s->rd(s->ctx, s->pc, &v))
        s->bad = 1;
    s->pc = (uint16_t)(s->pc + 2);
    if (s->nw < 3)
        s->w[s->nw] = v;
    s->nw++;
    return v;
}

static void addr(st_t *s, char *o, size_t n, uint16_t a)
{
    const char *name = sym_exact(s->sym, a);
    if (name)
        snprintf(o, n, "%s", name);
    else
        snprintf(o, n, "%o", a);
}

/* Operand of a 6-bit field into o */
static void operand(st_t *s, int f, char *o, size_t n)
{
    int m = (f >> 3) & 7, r = f & 7;
    char a[40];
    if (r == 7 && (m == 2 || m == 3 || m == 6 || m == 7)) {
        uint16_t x = next_word(s);
        switch (m) {
        case 2: snprintf(o, n, "#%o", x); return;
        case 3: addr(s, a, sizeof a, x); snprintf(o, n, "@#%s", a); return;
        case 6: addr(s, a, sizeof a, (uint16_t)(s->pc + x)); snprintf(o, n, "%s", a); return;
        default: addr(s, a, sizeof a, (uint16_t)(s->pc + x)); snprintf(o, n, "@%s", a); return;
        }
    }
    switch (m) {
    case 0: snprintf(o, n, "%s", REG[r]); break;
    case 1: snprintf(o, n, "(%s)", REG[r]); break;
    case 2: snprintf(o, n, "(%s)+", REG[r]); break;
    case 3: snprintf(o, n, "@(%s)+", REG[r]); break;
    case 4: snprintf(o, n, "-(%s)", REG[r]); break;
    case 5: snprintf(o, n, "@-(%s)", REG[r]); break;
    default: {
        uint16_t x = next_word(s);
        const char *at = m == 7 ? "@" : "";
        if (x >= 0177400)               /* a small negative offset */
            snprintf(o, n, "%s-%o(%s)", at, (unsigned)(0x10000 - x), REG[r]);
        else
            snprintf(o, n, "%s%o(%s)", at, x, REG[r]);
    }
    }
}

int dis(uint16_t pc, dis_rd_fn rd, void *ctx, const symtab_t *sym, char *out, int outlen,
        uint16_t w[3])
{
    st_t s = { pc, rd, ctx, sym, w, 0, 0 };
    uint16_t ir = next_word(&s);
    size_t n = (size_t)outlen;
    char a[48], b[48];
    int b15 = ir >> 15, op3 = (ir >> 12) & 7, op6 = (ir >> 6) & 077;
    int sf = (ir >> 6) & 077, df = ir & 077, sr = (ir >> 6) & 7, dr = ir & 7;
    const char *bs = b15 ? "b" : "";

    if (op3 >= 1 && op3 <= 6) {                         /* double operand */
        static const char *const D[7] = { "", "mov", "cmp", "bit", "bic", "bis", "add" };
        const char *name = op3 == 6 ? (b15 ? "sub" : "add") : D[op3];
        operand(&s, sf, a, sizeof a);
        operand(&s, df, b, sizeof b);
        snprintf(out, n, "%s%s %s, %s", name, op3 == 6 ? "" : bs, a, b);
        goto done;
    }
    if (op3 == 7 && !b15) {
        int sm = (ir >> 9) & 7;
        static const char *const E[5] = { "mul", "div", "ash", "ashc", "xor" };
        if (sm <= 3) {                                  /* MUL src, r */
            operand(&s, df, a, sizeof a);
            snprintf(out, n, "%s %s, %s", E[sm], a, REG[sr]);
            goto done;
        }
        if (sm == 4) {                                  /* XOR r, dst */
            operand(&s, df, a, sizeof a);
            snprintf(out, n, "xor %s, %s", REG[sr], a);
            goto done;
        }
        if (sm == 7) {                                  /* SOB */
            addr(&s, a, sizeof a, (uint16_t)(s.pc - 2 * (ir & 077)));
            snprintf(out, n, "sob %s, %s", REG[sr], a);
            goto done;
        }
    }
    if (op3 == 0) {
        if (((ir >> 11) & 017) == 0 && (b15 || ((ir >> 8) & 7))) {     /* branches */
            static const char *const B[16] = { "", "br", "bne", "beq", "bge", "blt", "bgt", "ble",
                                               "bpl", "bmi", "bhi", "blos", "bvc", "bvs", "bcc", "bcs" };
            int off = ir & 0xFF;
            if (off & 0x80)
                off -= 0x100;
            addr(&s, a, sizeof a, (uint16_t)(s.pc + 2 * off));
            snprintf(out, n, "%s %s", B[(b15 << 3) | ((ir >> 8) & 7)], a);
            goto done;
        }
        if (b15 && (ir >> 8) == 0210) {
            snprintf(out, n, "emt %o", ir & 0377);
            goto done;
        }
        if (b15 && (ir >> 8) == 0211) {
            snprintf(out, n, "trap %o", ir & 0377);
            goto done;
        }
        if (!b15) {
            static const char *const Z[7] = { "halt", "wait", "rti", "bpt", "iot", "reset", "rtt" };
            if (ir <= 6) {
                snprintf(out, n, "%s", Z[ir]);
                goto done;
            }
            if (op6 == 001) {
                operand(&s, df, a, sizeof a);
                snprintf(out, n, "jmp %s", a);
                goto done;
            }
            if ((ir >> 3) == 00020) {
                snprintf(out, n, "rts %s", REG[dr]);
                goto done;
            }
            if ((ir >> 3) == 00023) {
                snprintf(out, n, "spl %o", ir & 7);
                goto done;
            }
            if ((ir >> 5) == 0005) {                    /* condition codes */
                static const struct { uint16_t v; const char *s; } C[] = {
                    { 0240, "nop" }, { 0241, "clc" }, { 0242, "clv" }, { 0244, "clz" },
                    { 0250, "cln" }, { 0257, "ccc" }, { 0261, "sec" }, { 0262, "sev" },
                    { 0264, "sez" }, { 0270, "sen" }, { 0277, "scc" } };
                for (size_t k = 0; k < sizeof C / sizeof C[0]; k++)
                    if (C[k].v == ir) {
                        snprintf(out, n, "%s", C[k].s);
                        goto done;
                    }
                goto word;                              /* a combination: no name in asm11 */
            }
            if (op6 == 003) {
                operand(&s, df, a, sizeof a);
                snprintf(out, n, "swab %s", a);
                goto done;
            }
            if ((ir >> 9) == 004) {
                operand(&s, df, a, sizeof a);
                snprintf(out, n, "jsr %s, %s", REG[sr], a);
                goto done;
            }
            if (op6 == 064) {
                snprintf(out, n, "mark %o", ir & 077);
                goto done;
            }
            if (op6 == 067) {
                operand(&s, df, a, sizeof a);
                snprintf(out, n, "sxt %s", a);
                goto done;
            }
        }
        if (op6 >= 050 && op6 <= 063) {                 /* single operand */
            static const char *const S[12] = { "clr", "com", "inc", "dec", "neg", "adc", "sbc",
                                               "tst", "ror", "rol", "asr", "asl" };
            operand(&s, df, a, sizeof a);
            snprintf(out, n, "%s%s %s", S[op6 - 050], bs, a);
            goto done;
        }
        if (b15 && (op6 == 064 || op6 == 067)) {
            operand(&s, df, a, sizeof a);
            snprintf(out, n, "%s %s", op6 == 064 ? "mtps" : "mfps", a);
            goto done;
        }
    }
word:
    s.nw = 1;                                           /* not an instruction */
    s.bad = 0;
    snprintf(out, n, ".word %o", ir);
done:
    return s.nw;
}

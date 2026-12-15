/* asm_expr.c - Asm: characters, expressions and operands (asm.h) */
#include <string.h>
#include "asm.h"

uint8_t undef;
uint16_t last_seg;

int is_digit(int c)
{
    return c >= '0' && c <= '9';
}

int upper(int c)
{
    return c >= 'a' && c <= 'z' ? c - 32 : c;
}

int is_name1(int c)
{
    c = upper(c);
    return (c >= 'A' && c <= 'Z') || c == '_' || c == '$';
}

int is_name(int c)
{
    return is_name1(c) || is_digit(c) || c == '.';
}

static int is_space(int c)
{
    return c == ' ' || c == '\t' || c == '\r';
}

char *skip(char *s)
{
    while (is_space(*s))
        s++;
    return s;
}

char *trim(char *s)
{
    char *e;
    s = skip(s);
    e = s + strlen(s);
    while (e > s && is_space(e[-1]))
        e--;
    *e = 0;
    return s;
}

/* ---------------------------------------------------------- expressions */
static const char INVALID[] = "invalid expression";

enum { T_END, T_NUMBER, T_LOCAL, T_NAME, T_OP, T_BAD };

static const char *at;                  /* what is left of it */
static const char *tok;                 /* the term or the sign read: where, its length */
static int tokn;

static int digit_of(int c)
{
    c = upper(c);
    return is_digit(c) ? c - '0' : c >= 'A' && c <= 'F' ? c - 'A' + 10 : 16;
}

static int token(void)
{
    const char *p = at;
    int t;
    while (is_space(*p))
        p++;
    tok = p;
    if (!*p)
        t = T_END;
    else if (*p == '0' && upper(p[1]) == 'X' && digit_of(p[2]) < 16) {
        p += 2;
        while (digit_of(*p) < 16)
            p++;
        t = T_NUMBER;
    } else if (is_digit(*p)) {
        while (is_digit(*p))
            p++;
        t = *p == '$' ? T_LOCAL : T_NUMBER;
        if (*p == '$' || *p == '.')
            p++;
    } else if (is_name1(*p) || *p == '.') {
        while (is_name(*p))
            p++;
        t = T_NAME;
    } else
        t = strchr("-+*/&!<>", *p++) ? T_OP : T_BAD;
    tokn = (int)(p - tok);
    at = p;
    return t;
}

static uint16_t constant(void)
{
    uint16_t v = 0;
    int base = 8, k = 0, n = tokn;
    if (n > 2 && upper(tok[1]) == 'X') {
        base = 16;
        k = 2;
    } else if (tok[n - 1] == '.') {
        base = 10;
        n--;
    }
    for (; k < n; k++) {
        int d = digit_of(tok[k]);
        if (d >= base) {
            fail_n("invalid number", tok, tokn);
            return 0;
        }
        v = (uint16_t)(v * (unsigned)base + (unsigned)d);
    }
    return v;
}

static uint16_t term(int t)
{
    uint16_t v = 0;
    int flags;
    last_seg = SEG_ABS;
    if (t == T_NUMBER)
        return constant();
    if (tokn == 1 && *tok == '.') {
        last_seg = cur_seg;
        return pc;
    }
    flags = sym_get(tok, tokn, &v);
    if (flags & S_VALUE) {
        last_seg = sym_e.seg;
        return v;
    }
    if ((flags & S_GLOBL) && as_passes) {       /* (in the first one it may come later) */
        last_seg = sym_at;
        return 0;
    }
    if (final_pass && !as_err)
        fail_n(t == T_LOCAL ? "local label not defined in this block" : "undefined symbol", tok, tokn);
    undef = 1;
    return 0;
}

/* The segment of a + b, or a - b: an address and a number, or the distance between
   two of the same one */
static uint16_t seg_add(uint16_t a, uint16_t b, int minus)
{
    if (b == SEG_ABS)
        return a;
    if (!minus && a == SEG_ABS)
        return b;
    if (final_pass && !(minus && a == b))
        fail("not relocatable", "");
    return SEG_ABS;
}

/* from left to right, up to its end or (inside < >) the > */
static uint16_t sum(int inside)
{
    uint16_t total = 0, v, seg = SEG_ABS;
    char op = '+';
    int neg = 0, expect = 1, t;
    while ((t = token()) != T_END) {
        char c = t == T_OP ? *tok : 0;
        if (c == '>')
            break;
        if (c && c != '<') {
            if (!expect) {
                op = c;
                expect = 1;
            } else if (c == '-')
                neg = !neg;
            else if (c != '+') {
                fail(INVALID, "");
                return 0;
            }
            continue;
        }
        if (!expect) {
            fail(INVALID, "");
            return 0;
        }
        v = c ? sum(1) : term(t);
        if (as_err)
            return 0;
        if (neg) {
            v = (uint16_t)-v;
            last_seg = seg_add(SEG_ABS, last_seg, 1);
        }
        if (op == '+' || op == '-')
            seg = seg_add(seg, last_seg, op == '-');
        else if (seg | last_seg)
            seg = seg_add(1, 2, 0);     /* (wrong) */
        if (as_err)
            return 0;
        switch (op) {
        case '+':
            total = (uint16_t)(total + v);
            break;
        case '-':
            total = (uint16_t)(total - v);
            break;
        case '*':
            total = (uint16_t)((unsigned)total * v);
            break;
        case '/':
            if (v)
                total /= v;
            else {
                if (final_pass) {
                    fail("division by zero", "");
                    return 0;
                }
                total = 0;
            }
            break;
        case '&':
            total &= v;
            break;
        default:
            total |= v;
        }
        neg = expect = 0;
    }
    if (expect)
        fail(INVALID, "");
    else if (inside && t == T_END)
        fail("unbalanced <>", "");
    else if (!inside && t != T_END)
        fail(INVALID, "");
    last_seg = seg;
    return total;
}

uint16_t expr(char *s)
{
    uint16_t v;
    int t;
    if (as_err)
        return 0;
    s = trim(s);
    if (!*s) {
        fail("empty expression", "");
        return 0;
    }
    at = s;
    while ((t = token()) != T_END)      /* (a wrong character, before anything else) */
        if (t == T_BAD) {
            fail(INVALID, s);
            return 0;
        }
    at = s;
    v = sum(0);
    if (as_err == INVALID)
        fail(INVALID, s);
    return v;
}

uint16_t number(char *s)
{
    uint16_t v = expr(s);
    if (last_seg && final_pass && !as_err)
        fail("an address where a number goes", trim(s));
    return v;
}

/* ------------------------------------------------------------- operands */
static void value(struct operand *o, char *s)
{
    o->w = expr(s);
    o->seg = last_seg;
}

int reg_number(const char *s, int n)
{
    int a, b;
    if (n != 2)
        return -1;
    a = upper(s[0]);
    b = upper(s[1]);
    if (a == 'R' && b >= '0' && b <= '7')
        return b - '0';
    if (a == 'S' && b == 'P')
        return 6;
    return a == 'P' && b == 'C' ? 7 : -1;
}

void operand(char *s, struct operand *o)
{
    char *p;
    int n, r, def, minus;
    memset(o, 0, sizeof *o);
    if (as_err)
        return;
    s = trim(s);
    n = (int)strlen(s);
    r = reg_number(s, n);
    if (r >= 0) {
        o->field = (uint8_t)r;
        return;
    }
    def = *s == '@';
    p = s + def;                        /* (R), (R)+, -(R), maybe with @ */
    minus = *p == '-' && p[1] == '(';
    p += minus;
    if (*p == '(' && p[1] && p[2] && p[3] == ')' && (r = reg_number(p + 1, 2)) >= 0) {
        int plus = !minus && p[4] == '+';
        if (!p[4 + plus]) {
            int mode = minus ? 4 + def : plus ? 2 + def : def ? 7 : 1;
            o->field = (uint8_t)(mode << 3 | r);
            o->words = mode == 7;       /* (@(R) is @0(R)) */
            return;
        }
    }
    o->words = 1;
    if (def && s[1] == '#') {
        o->field = 037;
        value(o, s + 2);
        return;
    }
    if (*s == '#') {
        o->field = 027;
        value(o, s + 1);
        return;
    }
    if (n > 4 && s[n - 1] == ')' && s[n - 4] == '(' && (r = reg_number(s + n - 3, 2)) >= 0) {
        s[n - 4] = 0;                   /* x(R), @x(R) */
        o->field = (uint8_t)((6 + def) << 3 | r);
        value(o, s + def);
        return;
    }
    o->field = def ? 077 : 067;
    o->pcrel = 1;
    value(o, s + def);
}

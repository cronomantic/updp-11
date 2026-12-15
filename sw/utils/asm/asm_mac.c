/* asm_mac.c - Asm: macros, repetitions and conditionals (asm.h)
 *
 * In their region, one after the other: the macros defined in the pass, and for
 * each expansion what it needs, which is let go when it ends (if no macro was
 * defined inside).
 *   a body       its lines: the file (1), the line (2), the length (1), the
 *                characters; then a 255 in the place of the file
 *   a list       names and values in turn: the length (1), the characters
 *   a macro      where its list is, its length and where its body is (2 each);
 *                the values of its list are those of what is not given
 * An expansion is not copied: its lines are read from the body one by one, each
 * parameter changed for its value then.
 */
#include <string.h>
#include "disk.h"
#include "asm.h"

#define TOP 0xf000u                     /* (the expansions from here on, below) */
#define DEPTH 50

int mac_depth;
uint16_t mac_pos;

static struct frame {                   /* the expansion being read */
    uint16_t body;
    uint16_t pos;                       /* mac_pos, while another inside it is read */
    uint16_t list, listn;               /* its list; for .irp and .irpc, the symbol alone, */
    uint16_t value, next;               /* where its value is, and the next one */
    uint16_t left;                      /* how many times more */
    uint16_t scope, block;              /* the local labels' outside */
    uint16_t before, after;             /* the region's end without it, and with it */
    struct place from;                  /* the line it comes from */
    uint8_t conds;
} f;

static uint16_t top;                    /* the region's end */
static uint16_t count;                  /* the expansions of the pass */
static uint8_t list[256];               /* f's list, with the value */
static int listn;
static int nmac;

/* the conditionals open: a byte each */
#define CONDS 64
#define C_OUTER 1                       /* what is outside is assembled */
#define C_TRUE 2
#define C_IFF 4                         /* after .iff; .iftf; (else .ift) */
#define C_IFTF 8
static uint8_t conds[CONDS];
static int ncond;

void mac_pass(void)
{
    mac_depth = nmac = ncond = 0;
    count = 0;
    top = 2;                            /* (0 is nowhere) */
}

int mac_conds(void)
{
    return ncond;
}

int mac_active(void)
{
    uint8_t c;
    if (!ncond)
        return 1;
    c = conds[ncond - 1];
    return (c & C_OUTER) && ((c & C_IFTF) || !(c & C_IFF) == !!(c & C_TRUE));
}

/* ------------------------------------------------------------ arguments */

/* The next argument of *p, which is cut: up to a comma outside < >, trimmed, and
   without the < > if they are around it all. *p is 0 after the last one */
static char *arg(char **p)
{
    char *b = *p, *q;
    int depth = 0, n;
    if (!b)
        return 0;
    for (q = b; *q && (*q != ',' || depth); q++)
        depth += (*q == '<') - (*q == '>');
    *p = *q ? q + 1 : 0;
    *q = 0;
    b = trim(b);
    n = (int)strlen(b);
    if (*b == '<' && b[n - 1] == '>') {
        for (q = b, depth = 0; *q; q++) {
            depth += (*q == '<') - (*q == '>');
            if (!depth)
                break;
        }
        if (q == b + n - 1) {
            *q = 0;
            b++;
        }
    }
    return b;
}

static int full_name(const char *s)
{
    if (!is_name1(*s))
        return 0;
    while (is_name(*s))
        s++;
    return !*s;
}

static void capitals(char *s)
{
    for (; *s; s++)
        *s = (char)upper(*s);
}

/* n bytes at the region's end */
static void keep(const void *p, int n)
{
    if (as_err)
        return;
    if (top > TOP - (unsigned)n) {
        as_stop();
        fail("the macros are too long", "");
        return;
    }
    scr_put(R_MAC, top, p, (unsigned)n);
    top = (uint16_t)(top + n);
}

/* a name or a value of a list: its length and it */
static void keep_text(const char *s)
{
    uint8_t n = (uint8_t)strlen(s);
    if (strlen(s) > AS_LINE) {
        fail("the arguments are too long", "");
        return;
    }
    keep(&n, 1);
    keep(s, n);
}

/* -------------------------------------------------------- conditionals */
enum { EQ, NE, GT, LT, GE, LE, DF, NDF, BL, NB, IDN, DIF, Z, NZ, G, L, CONDITIONS };
static const char conditions[CONDITIONS][4] = {
    "EQ", "NE", "GT", "LT", "GE", "LE", "DF", "NDF", "B", "NB", "IDN", "DIF", "Z", "NZ", "G", "L"};

/* the condition's word at *s into word, in capitals, and *s past it and a comma
   -> 0 if there is none */
static int cond_word(char **s, char *word)
{
    char *q = *s;
    int n = 0;
    while (is_name(*q) && *q != '.' && *q != '$') {
        if (n < 7)
            word[n++] = (char)upper(*q);
        q++;
    }
    word[n] = 0;
    q = skip(q);
    if (*q == ',')
        q++;
    *s = skip(q);
    if (!n)
        fail("needs a condition", "");
    return n;
}

static int holds(const char *word, char *args)
{
    char *a, *b;
    int k, v, n;
    uint16_t x;
    for (k = 0; k < CONDITIONS && strcmp(word, conditions[k]); k++)
        ;
    switch (k) {
    case CONDITIONS:
        fail("unknown condition", word);
        return 0;
    case DF:
    case NDF:
        a = trim(args);
        n = (int)strlen(a);
        v = is_name1(*a) && n <= AS_NAME && (sym_get(a, n, &x) & S_VALUE);
        return (k == DF) == !!v;
    case BL:
    case NB:
        a = arg(&args);
        return (k == BL) == !*skip(a);
    case IDN:
    case DIF:
        a = arg(&args);
        b = arg(&args);
        if (!b || args) {
            fail("needs two arguments", word);
            return 0;
        }
        a = trim(a);
        b = trim(b);
        capitals(a);
        capitals(b);
        return (k == IDN) == !strcmp(a, b);
    }
    v = (int16_t)number(args);
    switch (k) {
    case EQ:
    case Z:
        return v == 0;
    case NE:
    case NZ:
        return v != 0;
    case GT:
    case G:
        return v > 0;
    case LT:
    case L:
        return v < 0;
    case GE:
        return v >= 0;
    }
    return v <= 0;
}

void mac_if(int d, char *rest)
{
    char word[8];
    uint8_t c;
    if (d == D_IF) {
        if (!cond_word(&rest, word))
            return;
        c = mac_active() ? C_OUTER : 0;
        if (c && holds(word, rest))
            c |= C_TRUE;
        if (!as_err && ncond == CONDS)
            fail(".if nested too deeply", "");
        if (!as_err)
            conds[ncond++] = c;
    } else if (!ncond)
        fail("without .if", "");
    else if (d == D_ENDC)
        ncond--;
    else
        conds[ncond - 1] = (uint8_t)((conds[ncond - 1] & (C_OUTER | C_TRUE)) |
                                     (d == D_IFF ? C_IFF : d == D_IFTF ? C_IFTF : 0));
}

char *mac_iif(char *rest)
{
    char word[8], *s = rest, *q;
    int n, depth = 0;
    if (!cond_word(&s, word))
        return 0;
    n = !strcmp(word, conditions[IDN]) || !strcmp(word, conditions[DIF]) ? 2 : 1;
    for (q = s; *q; q++) {              /* past its arguments */
        depth += (*q == '<') - (*q == '>');
        if (*q == ',' && !depth && !--n)
            break;
    }
    if (!*q) {
        fail(".iif needs a statement", "");
        return 0;
    }
    *q = 0;
    return holds(word, s) && !as_err ? trim(q + 1) : 0;
}

/* ---------------------------------------------------------- expansions */

/* f's list, from the region: for .irp, with the value there is now */
static void load_list(void)
{
    uint8_t n;
    listn = f.listn;
    scr_get(R_MAC, f.list, list, f.listn);
    if (f.value) {
        scr_get(R_MAC, f.value, &n, 1);
        scr_get(R_MAC, f.value, list + listn, 1u + n);
        listn += 1 + n;
    }
}

/* s, a line of the body, into raw with the parameters changed; an apostrophe
   next to one joins its value to what is around */
static void change(const char *s, char *raw)
{
    const char *p = s;
    int n = 0, k;
    while (*p) {
        const char *start = p + (*p == '\'');
        const uint8_t *l, *hit = 0, *v;
        if (*p == '\'' || p == s || !is_name(p[-1]))
            for (l = list; l < list + listn; l = v + 1 + *v) {  /* (of two alike, the last) */
                for (k = 0; k < *l && upper(start[k]) == l[1 + k]; k++)
                    ;
                if (k == *l && !is_name(start[k]))
                    hit = l;
                v = l + 1 + *l;
            }
        if (hit) {
            p = start + *hit;
            if (*p == '\'')
                p++;
            v = hit + 1 + *hit;
            for (k = 1; k <= *v && n <= AS_LINE; k++)
                raw[n++] = (char)v[k];
        } else {
            if (n <= AS_LINE)
                raw[n++] = *p;
            p++;
        }
    }
    raw[n] = 0;
    if (n > AS_LINE)
        fail("the line is over 160 characters", "");
}

int mac_line(char *raw)
{
    char body[AS_LINE + 1];
    uint8_t h[4];
    scr_get(R_MAC, mac_pos, h, 4);
    if (h[0] == 255)
        return 0;
    at_line.file = h[0];
    at_line.line = (uint16_t)(h[1] | h[2] << 8);
    scr_get(R_MAC, mac_pos + 4u, body, h[3]);
    mac_pos = (uint16_t)(mac_pos + 4 + h[3]);
    body[h[3]] = 0;
    if (listn)
        change(body, raw);
    else
        strcpy(raw, body);
    return 1;
}

/* f's body once, or once more: with its own local labels -> 0 if it cannot be */
static int begin(void)
{
    uint8_t n;
    if (++count == 0xffff) {
        as_stop();
        fail("too many expansions", "");
        return 0;
    }
    sym_scope = count;
    sym_block = 0;
    mac_pos = f.body;
    if (f.next) {
        scr_get(R_MAC, f.next, &n, 1);
        f.value = f.next;
        f.next = (uint16_t)(f.next + 1 + n);
        if (f.listn + 1u + n > sizeof list) {
            fail("the arguments are too long", "");
            return 0;
        }
    }
    load_list();
    return 1;
}

/* back to what is outside of f */
static void leave(void)
{
    at_line = f.from;
    sym_scope = f.scope;
    sym_block = f.block;
    if (top == f.after)
        top = f.before;
    if (--mac_depth) {
        scr_get(R_MAC, TOP + (unsigned)(mac_depth - 1) * sizeof f, &f, sizeof f);
        mac_pos = f.pos;
        load_list();
    }
}

/* the expansion g, after the line that is being assembled */
static void expand(struct frame *g)
{
    if (mac_depth == DEPTH) {
        as_stop();
        fail("expansions nested too deeply", "");
        return;
    }
    if (mac_depth) {
        f.pos = mac_pos;
        scr_put(R_MAC, TOP + (unsigned)(mac_depth - 1) * sizeof f, &f, sizeof f);
    }
    g->scope = sym_scope;
    g->block = sym_block;
    g->conds = (uint8_t)ncond;
    g->from = at_line;
    g->after = top;
    f = *g;
    mac_depth++;
    if (!begin())
        leave();
}

void mac_end(int how)
{
    int open;
    as_err = 0;
    if (how == 1 && ncond > f.conds)
        ncond = f.conds;
    open = ncond != f.conds;
    if (ncond > f.conds)
        ncond = f.conds;
    if (!open && how != 2 && f.left) {
        sym_scope = f.scope;            /* (as begin() found them) */
        f.left--;
        if (begin())
            return;
    }
    leave();
    if (open)
        fail(".if without .endc in", "");
}

/* --------------------------------------------------------- definitions */

/* The lines up to the one that closes it (.endm, or .endr), as a body at the
   region's end -> where it is, or 0 */
static uint16_t collect(int macro)
{
    char raw[AS_LINE + 2];
    struct place opened = at_line;
    uint16_t start = top;
    uint8_t h[4];
    int depth = 1, d, n;
    src_keep();
    while (src_line(raw) && !as_err) {
        d = as_directive(raw);
        if (macro ? d == D_MACRO : d == D_REPT || d == D_IRP || d == D_IRPC)
            depth++;
        else if (d == (macro ? D_ENDM : D_ENDR) && !--depth) {
            h[0] = 255;
            keep(h, 1);
            at_line = opened;
            return start;
        }
        n = (int)strlen(raw);
        h[0] = at_line.file;
        h[1] = (uint8_t)at_line.line;
        h[2] = (uint8_t)(at_line.line >> 8);
        h[3] = (uint8_t)n;
        keep(h, 4);
        keep(raw, n);
    }
    top = start;
    if (as_err)                         /* (a file not found, a line too long...) */
        return 0;
    src_again();                        /* (the lines after it, as they are) */
    at_line = opened;
    fail(macro ? ".macro without .endm" : ".rept without .endr", "");
    return 0;
}

/* a parameter, NAME or NAME=VALUE, to the list */
static void parameter(char *p)
{
    char *v;
    p = trim(p);
    if (!*p)
        return;
    v = strchr(p, '=');
    if (v)
        *v++ = 0;
    p = trim(p);
    if (!full_name(p)) {
        fail("bad macro parameter", p);
        return;
    }
    capitals(p);
    keep_text(p);
    keep_text(v ? trim(v) : "");
}

static void define(char *rest)
{
    uint16_t m[3], start = top;
    char *a, *p;
    if (!(m[2] = collect(1)))
        return;
    a = arg(&rest);
    for (p = a; *p && p == skip(p); p++)
        ;
    if (*p)
        *p++ = 0;
    m[0] = top;
    if (!full_name(a))
        fail(".macro needs a name", "");
    else {
        capitals(a);
        for (; p && !as_err; p = arg(&rest))
            parameter(p);
        m[1] = (uint16_t)(top - m[0]);
        if (!as_err && ins_known(a))
            fail("a macro cannot be called like an instruction", a);
        if (!as_err && m[1] > sizeof list)
            fail("the arguments are too long", "");
        sym_macro(a, top);
        keep(m, sizeof m);
        nmac++;
    }
    if (as_err)
        top = start;
}

/* the characters of s as values, one by one -> how many */
static uint16_t each(const char *s, int *spaces, int more)
{
    uint16_t n = 0;
    char c[2] = {0, 0};
    for (; *s && !as_err; s++) {
        if (*s == ' ' || *s == '\t') {  /* (those at either end of it all do not count) */
            *spaces += more || n;
            continue;
        }
        for (; *spaces; --*spaces, n++)
            keep_text(" ");
        c[0] = *s;
        keep_text(c);
        n++;
    }
    return n;
}

static void repeat(int d, char *rest)
{
    struct frame g;
    char *p, *s;
    int inner, spaces = 0;
    memset(&g, 0, sizeof g);
    g.before = top;
    if (!(g.body = collect(0)))
        return;
    if (d == D_REPT) {
        g.left = number(rest);
        if (g.left >= 0x8000u)
            g.left = 0;
    } else {
        s = trim(arg(&rest));
        if (!full_name(s))
            fail("needs a symbol", "");
        capitals(s);
        g.list = top;
        keep_text(s);
        g.listn = (uint16_t)(top - g.list);
        g.next = top;
        p = arg(&rest);
        if (d == D_IRP) {
            inner = p && !rest;
            if (inner) {                /* (one alone: what it has between its commas) */
                rest = trim(p);
                p = arg(&rest);
            }
            for (; p && !as_err; p = arg(&rest)) {
                keep_text(inner ? p : trim(p));
                g.left++;
            }
        } else {
            for (; p; p = arg(&rest)) { /* (the commas between them too) */
                g.left = (uint16_t)(g.left + each(p, &spaces, g.left > 0));
                if (rest)
                    g.left = (uint16_t)(g.left + each(",", &spaces, 1));
            }
        }
    }
    if (as_err || !g.left) {
        top = g.before;
        return;
    }
    g.left--;
    expand(&g);
}

void mac_open(int d, char *rest)
{
    if (d == D_MACRO)
        define(rest);
    else
        repeat(d, rest);
}

int mac_call(const char *name, char *args)
{
    struct frame g;
    uint16_t at, m[3];
    uint8_t was[sizeof list], *l;
    char v[AS_LINE + 1], *a;
    if (!nmac || !(at = sym_is_macro(name)))
        return 0;
    memset(&g, 0, sizeof g);
    g.before = g.list = top;
    scr_get(R_MAC, at, m, sizeof m);
    g.body = m[2];
    scr_get(R_MAC, m[0], was, m[1]);
    if (args && !*skip(args))
        args = 0;
    for (l = was; l < was + m[1]; l += 1 + *l) {        /* each name, and its value now */
        keep(l, 1 + *l);
        l += 1 + *l;
        a = arg(&args);
        memcpy(v, l + 1, *l);
        v[*l] = 0;
        keep_text(a && *a ? a : v);
    }
    g.listn = (uint16_t)(top - g.list);
    if (args)
        fail("too many arguments", name);
    else if (!as_err && g.listn > sizeof list)
        fail("the arguments are too long", "");
    if (as_err)
        top = g.before;
    else
        expand(&g);
    return 1;
}

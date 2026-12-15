/* asm_line.c - Asm: the passes, the lines, the directives and the code (asm.h) */
#include <string.h>
#include "disk.h"
#include "text.h"
#include "asm.h"

struct as_error as_errors[AS_ERRORS];
unsigned as_nerrors;
uint16_t as_low, as_entry;
unsigned long as_len, as_size;
unsigned as_passes;

const char *as_err;
static char err_what[20];
uint8_t final_pass, changed;
uint16_t pc;
static uint8_t ended, has_entry, wrote;
static uint8_t again;                   /* the source has sections: from the start */
static uint8_t placed;                  /* every section has its place */

uint8_t as_object, seg_used;
uint16_t cur_seg, seg_base[SEGS];
unsigned long seg_size[SEGS];
static uint16_t seg_pc[SEGS];

void as_stop(void)
{
    ended = 1;
}

static uint16_t last;                   /* the highest byte written */

void fail_n(const char *msg, const char *what, int n)
{
    if (n > (int)sizeof err_what - 1)
        n = sizeof err_what - 1;
    as_err = msg;
    memcpy(err_what, what, (size_t)n);
    err_what[n] = 0;
}

void fail(const char *msg, const char *what)
{
    fail_n(msg, what, (int)strlen(what));
}

/* ------------------------------------------------------------- the code */

/* the section goes as far as end, at least */
static void grown(unsigned long end)
{
    if (end > seg_size[cur_seg])
        seg_size[cur_seg] = end;
}

/* n bytes at pc, which do not go past 177777 */
static void write_code(const void *b, unsigned n)
{
    if (final_pass && placed) {
        uint16_t end = (uint16_t)(pc + (n - 1));
        scr_put(R_CODE, (uint16_t)(pc + seg_base[cur_seg]), b, n);
        if (!wrote || pc < as_low)
            as_low = pc;
        if (!wrote || end > last)
            last = end;
        wrote = 1;
    }
    grown((unsigned long)pc + n);
    pc = (uint16_t)(pc + n);
}

static const char BSS[] = "a bss section holds only .blkw, .blkb";

static int in_bss(void)
{
    if (cur_seg == SEG_BSS)
        fail(BSS, "");
    return cur_seg == SEG_BSS;
}

void emit_byte(int b)
{
    uint8_t c = (uint8_t)b;
    if (!as_err && !in_bss())
        write_code(&c, 1);
}

/* can a word go here? */
static int word_here(void)
{
    if (as_err || in_bss())
        return 0;
    if (pc & 1)
        fail("word at odd address", "");
    return !as_err;
}

void emit(uint16_t w)
{
    if (word_here())
        write_code(&w, 2);
}

static uint16_t base_of(uint16_t seg)
{
    return seg < SEGS ? seg_base[seg] : sym_address(seg);
}

void emit_word(uint16_t w, uint16_t seg)
{
    if (word_here())
        emit((uint16_t)(w + base_of(seg)));
}

void emit_rel(uint16_t target, uint16_t seg)
{
    if (word_here())
        emit((uint16_t)(target + base_of(seg) - (seg_base[cur_seg] + pc + 2)));
}

static const char none[64];

static void zeros(uint16_t n)
{
    if (cur_seg == SEG_BSS) {
        grown((unsigned long)pc + n);
        pc = (uint16_t)(pc + n);
        return;
    }
    while (n) {
        unsigned k = n < sizeof none ? n : sizeof none;
        if (pc > 0xffffu - (k - 1))
            k = 0x10000ul - pc;         /* (up to 177777, and on from 0) */
        write_code(none, k);
        n = (uint16_t)(n - k);
    }
}

/* ------------------------------------------------------------ the lines */

/* The next argument of *p, which is cut: up to a comma which is not inside
   ( ). *p is 0 after the last one */
char *next_arg(char **p)
{
    char *b = *p, *q, *r;
    if (!b)
        return 0;
    for (q = b; *q; q++)
        if (*q == ',') {
            for (r = q + 1; *r && *r != '(' && *r != ')'; r++)
                ;
            if (*r != ')')
                break;
        }
    *p = *q ? q + 1 : 0;
    *q = 0;
    return trim(b);
}

/* past the label at s (name: or 1$:, and the spaces after it), or 0; *n is its
   length */
static char *label(char *s, int *n)
{
    char *q = s;
    if (is_digit(*q)) {
        while (is_digit(*q))
            q++;
        if (*q++ != '$')
            return 0;
    } else if (is_name1(*q)) {
        while (is_name(*q))
            q++;
    } else
        return 0;
    *n = (int)(q - s);
    q = skip(q);
    return *q == ':' ? skip(q + 1) : 0;
}

/* is the word at s this one (in capitals)? */
static int is_word(const char *s, const char *w)
{
    while (*w && upper(*s) == *w) {
        s++;
        w++;
    }
    return !*w && !is_name(*s);
}

#define OUT (2 * AS_LINE)
static char out[OUT + 1];               /* the line without its comment */
static int outn;

static void put(int c)
{
    if (outn < OUT)
        out[outn++] = (char)c;
}

static void put_number(unsigned v)
{
    char d[6];
    int k = 0;
    do {
        d[k++] = (char)('0' + v % 10);
        v /= 10;
    } while (v);
    while (k)
        put(d[--k]);
    put('.');
}

/* up to end or a comment: 'c and "cc as their codes */
static void codes(const char *p, const char *end)
{
    while (p < end && *p != ';') {
        if (*p == '\'' && p + 1 < end) {
            put_number(p[1] & 0377);
            p += 2;
        } else if (*p == '"' && p + 2 < end) {
            put_number((p[1] & 0377u) | (p[2] & 0377u) << 8);
            p += 3;
        } else
            put(*p++);
    }
}

/* raw without its comment, into out: the characters as their codes, but in the
   texts of .ascii and .asciz */
static void uncomment(char *raw)
{
    char *p = skip(raw), *q;
    int n;
    outn = 0;
    while ((q = label(p, &n)))
        p = q;
    if (!is_word(p, ".ASCII") && !is_word(p, ".ASCIZ"))
        codes(raw, raw + strlen(raw));
    else {
        for (p += 6, q = raw; q < p; q++)
            put(*q);
        while (*p && *p != ';') {
            if (p != skip(p)) {
                put(*p++);
                continue;
            }
            q = strchr(p + 1, *p == '<' ? '>' : *p);
            if (!q) {                   /* (text() will say it) */
                while (*p)
                    put(*p++);
                break;
            }
            if (*p == '<') {            /* <n> */
                put('<');
                codes(p + 1, q);
                put('>');
                p = q + 1;
            } else                      /* a text between two characters alike */
                while (p <= q)
                    put(*p++);
        }
    }
    out[outn] = 0;
}

/* the texts of .ascii and .asciz */
static void text(char *p)
{
    static const char BAD[] = "badly delimited text";
    char *q;
    p = trim(p);
    if (!*p)
        fail(BAD, "");
    while (*p && !as_err) {
        if (p != skip(p)) {
            p++;
            continue;
        }
        q = strchr(p + 1, *p == '<' ? '>' : *p);
        if (!q)
            fail(*p == '<' ? "unbalanced <>" : BAD, "");
        else if (*p == '<') {
            *q = 0;
            emit_byte(expr(p + 1));
            p = q + 1;
        } else {
            while (++p < q)
                emit_byte(*p);
            p++;
        }
    }
}

static const char directives[DIRECTIVES][8] = {
    "IF", "IFF", "IFT", "IFTF", "ENDC", "MACRO", "REPT", "IRP", "IRPC", "MEXIT", "ENDM", "ENDR",
    "ASCII", "ASCIZ", "BYTE", "WORD", "BLKB", "BLKW", "EVEN", "END", "ERROR", "IIF", "INCLUDE",
    "TEXT", "DATA", "BSS", "GLOBL"};

int as_directive(const char *s)
{
    const char *w;
    int d;
    s = skip((char *)s);
    if (*s++ != '.')
        return -1;
    for (d = 0; d < DIRECTIVES; d++) {
        int k = 0;
        for (w = directives[d]; w[k] && upper(s[k]) == w[k]; k++)
            ;
        if (!w[k] && (!s[k] || s[k] == ';' || s + k != skip((char *)s + k)))
            return d;
    }
    return -1;
}

void as_look(char *raw)
{
    char *p = skip(raw), *q;
    int n;
    if (as_object || as_passes)
        return;
    while ((q = label(p, &n)))
        p = q;
    if (as_directive(p) >= D_TEXT)
        as_object = again = ended = 1;
}

static void section(int s)
{
    seg_pc[cur_seg] = pc;
    cur_seg = (uint16_t)s;
    pc = seg_pc[s];
    seg_used |= (uint8_t)(1 << s);
}

static void globl(char *args)
{
    char *a, *e;
    do {
        a = next_arg(&args);
        for (e = a; a && is_name(*e); e++)
            ;
        if (!a || *e || !is_name1(*a))
            fail(".globl needs names", a ? a : "");
        else
            sym_globl(a, (int)(e - a));
    } while (args && !as_err);
}

static void statement(char *s);

static void directive(int d, char *rest)
{
    char *a, *args = *rest ? rest : 0;
    uint16_t v;
    switch (d) {
    case D_ASCII:
    case D_ASCIZ:
        text(rest);
        if (d == D_ASCIZ)
            emit_byte(0);
        break;
    case D_BYTE:
    case D_WORD:
        while (!as_err && (a = next_arg(&args))) {
            if (d == D_BYTE)
                emit_byte(number(a));
            else {
                v = expr(a);
                emit_word(v, last_seg);
            }
        }
        break;
    case D_BLKB:
    case D_BLKW:
        if (!(a = next_arg(&args))) {
            fail("an operand is missing", "");
            break;
        }
        v = number(a);
        if (as_err || (!v && cur_seg != SEG_BSS))
            break;
        if (d == D_BLKB)
            zeros(v);
        else if (pc & 1)
            fail("word at odd address", "");
        else {
            zeros(v);                   /* (2 v may not fit in 16 bits) */
            zeros(v);
        }
        break;
    case D_EVEN:
        pc = (uint16_t)((pc + 1) & ~1u);
        grown(pc);
        break;
    case D_END:
        ended = 1;
        if ((a = next_arg(&args)) && *a) {
            v = expr(a);
            if (last_seg >= SEGS && final_pass && !as_err)
                fail("the entry must be in this source", "");
            if (!as_err) {
                as_entry = (uint16_t)(v + (last_seg < SEGS ? seg_base[last_seg] : 0));
                has_entry = 1;
            }
        }
        break;
    case D_ERROR:
        if (final_pass)
            fail(".error", rest);
        break;
    case D_IIF:
        if ((a = mac_iif(rest)))
            statement(a);
        break;
    case D_TEXT:
    case D_DATA:
    case D_BSS:
    case D_GLOBL:
        if (!as_object)                 /* (the word came out of a macro) */
            fail("unknown instruction", "");
        else if (d == D_GLOBL)
            globl(args);
        else
            section(d - D_TEXT + SEG_TEXT);
    }                                   /* (D_INCLUDE: src_line has gone into it) */
}

static void statement(char *s)
{
    char *r, *e;
    int n, flags;
    uint16_t v = 0, old;
    while ((r = label(s, &n))) {
        flags = sym_get(s, n, &v);
        if (as_err)
            return;
        if (flags & S_HERE) {
            fail_n(is_digit(*s) ? "local label defined twice in this block" : "label defined twice", s, n);
            return;
        }
        if (!is_digit(*s))
            sym_block++;
        sym_set(s, n, pc, cur_seg, S_LABEL | S_HERE);
        if (as_err)
            return;
        s = r;
    }
    if (!*s)
        return;
    r = skip(s + 1);
    if (*s == '.' && *r == '=' && *skip(r + 1)) {
        v = expr(r + 1);
        if (final_pass && !as_err && last_seg != cur_seg)
            fail("in a section, . takes an address of the same section", "");
        if (!as_err) {
            pc = v;
            grown(pc);
        }
        return;
    }
    if (is_name1(*s)) {
        for (e = s; is_name(*e); e++)
            ;
        r = skip(e);
        if (*r == '=' && *skip(r + 1)) {
            n = (int)(e - s);
            if (sym_get(s, n, &v) & S_LABEL) {
                fail_n("assignment to a label", s, n);
                return;
            }
            v = expr(r + 1);
            if (last_seg >= SEGS && final_pass && !as_err && (sym_get(s, n, &old) & S_GLOBL))
                fail_n("a global cannot be another's", s, n);
            else if (!as_err)
                sym_set(s, n, v, last_seg, 0);
            return;
        }
    }
    for (e = s; *e && e == skip(e); e++)        /* the word, in capitals, and the rest */
        *e = (char)upper(*e);
    r = skip(e);
    *e = 0;
    if ((n = as_directive(s)) > D_ENDR)
        directive(n, r);
    else
        instruction(s, *r ? r : 0);
}

/* a line */
static void assemble(char *raw)
{
    char *s, *rest;
    int d;
    uncomment(raw);
    s = trim(out);
    d = as_directive(s);
    for (rest = s; *rest && rest == skip(rest); rest++)
        ;
    rest = skip(rest);
    if (d >= 0 && d <= D_ENDC)
        mac_if(d, rest);
    else if (!mac_active())
        ;
    else if (d < 0 || d > D_ENDR)
        statement(s);
    else if (d <= D_IRPC)
        mac_open(d, rest);
    else if (d != D_MEXIT)
        fail("without its opening", d == D_ENDM ? ".endm" : ".endr");
    else if (mac_depth)
        mac_end(1);
    else
        fail(".mexit outside a macro", "");
}

/* ----------------------------------------------------------- the passes */
static void keep_error(void)
{
    if (!as_err || !final_pass)
        return;
    if (as_nerrors < AS_ERRORS) {
        struct as_error *e = &as_errors[as_nerrors];
        e->file = at_line.file;
        e->file_line = at_line.line;
        e->line = at_line.file ? main_line : at_line.line;
        e->msg = as_err;
        strcpy(e->what, err_what);
    }
    as_nerrors++;
}

static void pass(void)
{
    char raw[AS_LINE + 2];
    pc = 0;
    ended = has_entry = wrote = changed = 0;
    memset(seg_pc, 0, sizeof seg_pc);
    memset(seg_size, 0, sizeof seg_size);
    cur_seg = SEG_ABS;
    if (as_object)                      /* (it begins in .text) */
        section(SEG_TEXT);
    ins_pass();
    sym_pass();
    src_pass();
    mac_pass();
    while (!ended) {
        if (src_line(raw)) {
            if (!as_err)
                assemble(raw);
        } else if (mac_depth)
            mac_end(0);
        else
            break;
        keep_error();
    }
    while (mac_depth) {                 /* (.end inside them) */
        mac_end(2);
        keep_error();
    }
    if (mac_conds()) {
        fail(".if without .endc", "");
        keep_error();
    }
}

#define MAX_PASSES 30

/* an error of the whole program */
static void general(void)
{
    at_line.file = 0;
    at_line.line = 0;
    keep_error();
}

int as_run(void)
{
    int settled;
    as_nerrors = as_passes = 0;
    as_low = as_entry = 0;
    as_len = as_size = 0;
    final_pass = as_object = seg_used = 0;
    memset(seg_base, 0, sizeof seg_base);
    src_clear();
    do {
        if (!as_passes) {
            sym_clear();
            ins_clear();
        }
        again = 0;
        pass();
        if (again) {
            settled = 0;
            continue;
        }
        settled = sym_settled() && !changed && as_passes;
        as_passes++;
    } while (!settled && as_passes < MAX_PASSES);
    if (!settled) {
        final_pass = 1;
        fail("the sizes do not settle", "");
        general();
        scr_unmap();
        return 0;
    }
    for (unsigned k = 0; k < 0x10000ul / sizeof none; k++)
        scr_put(R_CODE, k * (unsigned)sizeof none, none, sizeof none);
    final_pass = 1;
    placed = !as_object || as_link();
    if (!placed)
        general();
    pass();
    as_passes++;
    if (as_object)
        as_low = BASE;
    else if (wrote)
        as_size = as_len = (unsigned long)(last - as_low) + 1;
    if (!has_entry)
        as_entry = as_low;
    scr_unmap();
    return !as_nerrors;
}

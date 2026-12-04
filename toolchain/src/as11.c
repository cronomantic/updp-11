/* as11.c - The PDP-11 assembler of the uPDP-11 toolchain (docs/toolchain.md)
 *
 *   as11 [-I dir]... [-o image.bin [--base ADDR --size N]] [-l listing] [--sym file]
 *        [--name NAME] [--dump] source.s | -
 *
 * The syntax of asm11, a MACRO-11 subset (docs/programming.md §4), with the same
 * results: the same bytes, symbols, entry address, listing and messages for every
 * source (sim/as11_check.py compares them). It is a translation of tools/asm11.py,
 * function by function, down to its corners: expressions left to right with no
 * precedence, passes until the sizes settle (the long jumps, Jxx), local labels
 * n$ by stretch and by expansion, macros, .rept/.irp/.irpc and conditional
 * assembly. The source is UTF-8; characters count as Python counts them (a
 * character literal 'c is its code point).
 *
 * A source that uses .text, .data, .bss, .psect, .globl or .weak anywhere is an
 * object one: -o writes an object (obj.h) for ld11, with sections, globals and
 * relocations (symbol +- constant; docs/toolchain.md §4). Any other is absolute,
 * as with asm11: the image is the bytes from address 0 to 177777. After .case,
 * symbols keep their case (as cc11 writes C names); before it they are folded
 * to upper case.
 *   -I dir         a directory for .include (looked up first next to the file
 *                  that includes; as many as needed, in order)
 *   -o FILE        the image, binary: from the lowest address written to the
 *                  highest (whole words; the gaps are 0), or with --base and
 *                  --size that range (a byte outside it is an error)
 *   -l FILE        the listing (as asm11's)
 *   --sym FILE     the symbols, "NAME octal" by value (for the debugger)
 *   --name NAME    the source's name when it comes from stdin (-): for the
 *                  messages and for .include next to it
 *   --dump         for tools/as11.py: on stdout the entry (E), the symbols (S,
 *                  in the order they were defined), the bytes (B, by runs) and,
 *                  after a line "L", the listing
 * Without -o, -l, --sym or --dump it lists address: word, as asm11 does.
 * Errors go to stderr (every error of the program, one per line, up to 50);
 * the exit status is 1, or 2 for a bad command line.
 */
#include <setjmp.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

#include "obj.h"
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#endif

#define MAX_ERRORS 50
#define MAX_PASSES 30
#define MAX_DEPTH  50               /* nested expansions */
#define MAX_EXPANSIONS 100000       /* expansions in a pass (a macro that calls itself
                                       twice would otherwise go on 2^50 times) */

#define ISDIGIT(c) ((c) >= '0' && (c) <= '9')
#define ISALPHA(c) (((c) >= 'A' && (c) <= 'Z') || ((c) >= 'a' && (c) <= 'z'))
#define ISXDIGIT(c) (ISDIGIT(c) || ((c) >= 'A' && (c) <= 'F') || ((c) >= 'a' && (c) <= 'f'))
#define NAME_START(c) (ISALPHA(c) || (c) == '_' || (c) == '$')
#define NAME_CHAR(c) (NAME_START(c) || ISDIGIT(c) || (c) == '.')

#if defined(__GNUC__)
#define NORETURN __attribute__((noreturn))
#else
#define NORETURN
#endif

/* ------------------------------------------------------------------ memory and text */
static void *xmalloc(size_t n)
{
    void *p = malloc(n ? n : 1);
    if (!p) {
        fputs("as11: out of memory\n", stderr);
        exit(3);
    }
    return p;
}

static void *xrealloc(void *p, size_t n)
{
    p = realloc(p, n ? n : 1);
    if (!p) {
        fputs("as11: out of memory\n", stderr);
        exit(3);
    }
    return p;
}

#define GROW(v, n, cap) do { if ((n) >= (cap)) { (cap) = (cap) ? 2 * (cap) : 16; \
    (v) = xrealloc((v), (size_t)(cap) * sizeof *(v)); } } while (0)

static char *xstrndup(const char *s, size_t n)
{
    char *p = xmalloc(n + 1);
    memcpy(p, s, n);
    p[n] = 0;
    return p;
}

static char *xstrdup(const char *s)
{
    return xstrndup(s, strlen(s));
}

static char *vfmt(const char *f, va_list a)
{
    va_list b;
    va_copy(b, a);
    int n = vsnprintf(NULL, 0, f, b);
    va_end(b);
    char *p = xmalloc((size_t)n + 1);
    vsnprintf(p, (size_t)n + 1, f, a);
    return p;
}

static char *fmt(const char *f, ...)
{
    va_list a;
    va_start(a, f);
    char *p = vfmt(f, a);
    va_end(a);
    return p;
}

typedef struct {
    char *s;
    size_t n, cap;
} sb_t;

static void sb_putn(sb_t *b, const char *s, size_t n)
{
    if (b->n + n + 1 > b->cap) {
        while (b->n + n + 1 > b->cap)
            b->cap = b->cap ? 2 * b->cap : 64;
        b->s = xrealloc(b->s, b->cap);
    }
    memcpy(b->s + b->n, s, n);
    b->n += n;
    b->s[b->n] = 0;
}

static void sb_puts(sb_t *b, const char *s)
{
    sb_putn(b, s, strlen(s));
}

static void sb_putc(sb_t *b, char c)
{
    sb_putn(b, &c, 1);
}

static void sb_printf(sb_t *b, const char *f, ...)
{
    va_list a;
    va_start(a, f);
    char *p = vfmt(f, a);
    va_end(a);
    sb_puts(b, p);
    free(p);
}

static char *sb_take(sb_t *b)
{
    if (!b->s)
        return xstrdup("");
    return b->s;
}

/* A UTF-8 character: its code point and its length (a bad byte: itself, 1) */
static uint32_t u8dec(const char *s, int *len)
{
    const unsigned char *p = (const unsigned char *)s;
    if (p[0] < 0x80) {
        *len = 1;
        return p[0];
    }
    int n = p[0] >= 0xF0 ? 4 : p[0] >= 0xE0 ? 3 : p[0] >= 0xC0 ? 2 : 1;
    if (n == 1) {
        *len = 1;
        return p[0];
    }
    uint32_t c = p[0] & (0x3Fu >> (n - 1));
    for (int k = 1; k < n; k++) {
        if ((p[k] & 0xC0) != 0x80) {
            *len = 1;
            return p[0];
        }
        c = c << 6 | (p[k] & 0x3F);
    }
    *len = n;
    return c;
}

/* Python's whitespace (str.isspace, \s) */
static int py_space(uint32_t c)
{
    return c == ' ' || (c >= 0x09 && c <= 0x0D) || (c >= 0x1C && c <= 0x1F) || c == 0x85 ||
           c == 0xA0 || c == 0x1680 || (c >= 0x2000 && c <= 0x200A) || c == 0x2028 ||
           c == 0x2029 || c == 0x202F || c == 0x205F || c == 0x3000;
}

/* Is there a whitespace character at s (its length in *len)? */
static int space_at(const char *s, int *len)
{
    if (!*s) {
        *len = 0;
        return 0;
    }
    return py_space(u8dec(s, len));
}

static const char *skip_space(const char *s)
{
    int l;
    while (*s && space_at(s, &l))
        s += l;
    return s;
}

/* \w of Python, by bytes: letters, digits, _ and any non-ASCII byte */
static int is_w(unsigned char c)
{
    return ISALPHA(c) || ISDIGIT(c) || c == '_' || c >= 0x80;
}

static char *strip(const char *s)
{
    const char *b = skip_space(s), *e = b, *p = b;
    int l;
    while (*p) {
        int sp = space_at(p, &l);
        p += l;
        if (!sp)
            e = p;
    }
    return xstrndup(b, (size_t)(e - b));
}

static char *rstrip(const char *s)
{
    const char *e = s, *p = s;
    int l;
    while (*p) {
        int sp = space_at(p, &l);
        p += l;
        if (!sp)
            e = p;
    }
    return xstrndup(s, (size_t)(e - s));
}

/* Python's s.split(None, 1): the first word (NULL if none) and the rest ("" if none) */
static char *split1(const char *s, const char **rest)
{
    int l;
    const char *b = skip_space(s), *p = b;
    *rest = "";
    if (!*b)
        return NULL;
    while (*p && !space_at(p, &l))
        p += l ? l : 1;
    char *w = xstrndup(b, (size_t)(p - b));
    p = skip_space(p);
    *rest = p;
    return w;
}

static char *upper(const char *s)
{
    char *u = xstrdup(s);
    for (char *p = u; *p; p++)
        if (*p >= 'a' && *p <= 'z')
            *p = (char)(*p - 32);
    return u;
}

/* A symbol's key: in upper case, or as it is after .case */
static int casemode;
static char *symkey(const char *s)
{
    return casemode ? xstrdup(s) : upper(s);
}

static char *lower(const char *s)
{
    char *u = xstrdup(s);
    for (char *p = u; *p; p++)
        if (*p >= 'A' && *p <= 'Z')
            *p = (char)(*p + 32);
    return u;
}

/* The number of characters (code points) */
static int ulen(const char *s)
{
    int n = 0, l;
    while (*s) {
        u8dec(s, &l);
        s += l;
        n++;
    }
    return n;
}

static int full_name(const char *s)
{
    if (!NAME_START((unsigned char)*s))
        return 0;
    for (s++; *s; s++)
        if (!NAME_CHAR((unsigned char)*s))
            return 0;
    return 1;
}

/* Python's repr() of a string (the message of a KeyError) */
static char *pyrepr(const char *s)
{
    char q = (strchr(s, '\'') && !strchr(s, '"')) ? '"' : '\'';
    sb_t b = { 0 };
    sb_putc(&b, q);
    for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
        if (*p == '\\' || *p == (unsigned char)q) {
            sb_putc(&b, '\\');
            sb_putc(&b, (char)*p);
        } else if (*p == '\t')
            sb_puts(&b, "\\t");
        else if (*p == '\n')
            sb_puts(&b, "\\n");
        else if (*p == '\r')
            sb_puts(&b, "\\r");
        else if (*p < 0x20 || *p == 0x7F)
            sb_printf(&b, "\\x%02x", *p);
        else
            sb_putc(&b, (char)*p);
    }
    sb_putc(&b, q);
    return sb_take(&b);
}

/* ------------------------------------------------------------------ maps (insertion order) */
typedef struct {
    char **key;
    int *val;
    int n, cap;
    int *tab;
    int tcap;
} map_t;

static uint32_t hash(const char *s)
{
    uint32_t h = 2166136261u;
    for (; *s; s++)
        h = (h ^ (unsigned char)*s) * 16777619u;
    return h;
}

static int map_find(const map_t *m, const char *k)
{
    if (!m->tcap)
        return -1;
    uint32_t h = hash(k) & (uint32_t)(m->tcap - 1);
    while (m->tab[h] >= 0) {
        if (!strcmp(m->key[m->tab[h]], k))
            return m->tab[h];
        h = (h + 1) & (uint32_t)(m->tcap - 1);
    }
    return -1;
}

static void map_rehash(map_t *m, int tcap)
{
    free(m->tab);
    m->tcap = tcap;
    m->tab = xmalloc((size_t)tcap * sizeof *m->tab);
    for (int i = 0; i < tcap; i++)
        m->tab[i] = -1;
    for (int i = 0; i < m->n; i++) {
        uint32_t h = hash(m->key[i]) & (uint32_t)(tcap - 1);
        while (m->tab[h] >= 0)
            h = (h + 1) & (uint32_t)(tcap - 1);
        m->tab[h] = i;
    }
}

static int map_put(map_t *m, const char *k, int v)
{
    int i = map_find(m, k);
    if (i >= 0) {
        m->val[i] = v;
        return i;
    }
    if (2 * (m->n + 1) > m->tcap)
        map_rehash(m, m->tcap ? 2 * m->tcap : 64);
    if (m->n >= m->cap) {
        m->cap = m->cap ? 2 * m->cap : 64;
        m->key = xrealloc(m->key, (size_t)m->cap * sizeof *m->key);
        m->val = xrealloc(m->val, (size_t)m->cap * sizeof *m->val);
    }
    m->key[m->n] = xstrdup(k);
    m->val[m->n] = v;
    uint32_t h = hash(k) & (uint32_t)(m->tcap - 1);
    while (m->tab[h] >= 0)
        h = (h + 1) & (uint32_t)(m->tcap - 1);
    m->tab[h] = m->n;
    return m->n++;
}

static void map_clear(map_t *m)
{
    for (int i = 0; i < m->n; i++)
        free(m->key[i]);
    m->n = 0;
    for (int i = 0; i < m->tcap; i++)
        m->tab[i] = -1;
}

/* ------------------------------------------------------------------ the instructions */
typedef struct {
    const char *name;
    unsigned code;
} op_t;

static const op_t DOUBLE[] = {
    { "MOV", 001 }, { "CMP", 002 }, { "BIT", 003 }, { "BIC", 004 }, { "BIS", 005 },
    { "ADD", 006 }, { "SUB", 016 }, { "MOVB", 011 }, { "CMPB", 012 }, { "BITB", 013 },
    { "BICB", 014 }, { "BISB", 015 }, { NULL, 0 } };
static const op_t SINGLE[] = {
    { "CLR", 0050 }, { "COM", 0051 }, { "INC", 0052 }, { "DEC", 0053 }, { "NEG", 0054 },
    { "ADC", 0055 }, { "SBC", 0056 }, { "TST", 0057 }, { "ROR", 0060 }, { "ROL", 0061 },
    { "ASR", 0062 }, { "ASL", 0063 }, { "SWAB", 0003 }, { "SXT", 0067 }, { "MTPS", 01064 },
    { "MFPS", 01067 }, { "JMP", 0001 },
    { "CLRB", 01050 }, { "COMB", 01051 }, { "INCB", 01052 }, { "DECB", 01053 },
    { "NEGB", 01054 }, { "ADCB", 01055 }, { "SBCB", 01056 }, { "TSTB", 01057 },
    { "RORB", 01060 }, { "ROLB", 01061 }, { "ASRB", 01062 }, { "ASLB", 01063 }, { NULL, 0 } };
static const op_t EIS[] = { { "MUL", 0 }, { "DIV", 1 }, { "ASH", 2 }, { "ASHC", 3 }, { NULL, 0 } };
static const op_t BRANCH[] = {
    { "BR", 0000400 }, { "BNE", 0001000 }, { "BEQ", 0001400 }, { "BGE", 0002000 },
    { "BLT", 0002400 }, { "BGT", 0003000 }, { "BLE", 0003400 }, { "BPL", 0100000 },
    { "BMI", 0100400 }, { "BHI", 0101000 }, { "BLOS", 0101400 }, { "BVC", 0102000 },
    { "BVS", 0102400 }, { "BCC", 0103000 }, { "BHIS", 0103000 }, { "BCS", 0103400 },
    { "BLO", 0103400 }, { NULL, 0 } };
static const char *const OPPOSITE[][2] = {
    { "BNE", "BEQ" }, { "BGE", "BLT" }, { "BGT", "BLE" }, { "BPL", "BMI" }, { "BHI", "BLOS" },
    { "BVC", "BVS" }, { "BCC", "BCS" }, { "BHIS", "BLO" }, { NULL, NULL } };
static const op_t NOOP[] = {
    { "HALT", 0 }, { "WAIT", 1 }, { "RTI", 2 }, { "BPT", 3 }, { "IOT", 4 }, { "RESET", 5 },
    { "RTT", 6 }, { "NOP", 0240 }, { "CLC", 0241 }, { "CLV", 0242 }, { "CLZ", 0244 },
    { "CLN", 0250 }, { "CCC", 0257 }, { "SEC", 0261 }, { "SEV", 0262 }, { "SEZ", 0264 },
    { "SEN", 0270 }, { "SCC", 0277 }, { NULL, 0 } };
static const char *const OTHERS[] = { "SOB", "JSOB", "JSR", "XOR", "RTS", "MARK", "SPL", "EMT",
                                      "TRAP", NULL };
#define JMP_REL 0000167             /* JMP with a PC-relative operand */

static const op_t *find_op(const op_t *t, const char *name)
{
    for (; t->name; t++)
        if (!strcmp(t->name, name))
            return t;
    return NULL;
}

static const char *opposite(const char *b)
{
    for (int i = 0; OPPOSITE[i][0]; i++) {
        if (!strcmp(OPPOSITE[i][0], b))
            return OPPOSITE[i][1];
        if (!strcmp(OPPOSITE[i][1], b))
            return OPPOSITE[i][0];
    }
    return NULL;
}

/* Jxx -> its branch (JBR -> BR), or NULL */
static const char *jump_branch(const char *op)
{
    if (!strcmp(op, "JBR"))
        return "BR";
    if (op[0] != 'J' || !op[1])
        return NULL;
    char b[8];
    if (strlen(op) > 6)
        return NULL;
    snprintf(b, sizeof b, "B%s", op + 1);
    for (int i = 0; OPPOSITE[i][0]; i++) {
        if (!strcmp(OPPOSITE[i][0], b))
            return OPPOSITE[i][0];
        if (!strcmp(OPPOSITE[i][1], b))
            return OPPOSITE[i][1];
    }
    return NULL;
}

static int is_instruction(const char *n)
{
    if (find_op(DOUBLE, n) || find_op(SINGLE, n) || find_op(EIS, n) || find_op(BRANCH, n) ||
        find_op(NOOP, n) || jump_branch(n))
        return 1;
    for (int i = 0; OTHERS[i]; i++)
        if (!strcmp(OTHERS[i], n))
            return 1;
    return 0;
}

static int reg_index(const char *u)
{
    if (u[0] == 'R' && u[1] >= '0' && u[1] <= '7' && !u[2])
        return u[1] - '0';
    if (!strcmp(u, "SP"))
        return 6;
    if (!strcmp(u, "PC"))
        return 7;
    return -1;
}

/* ------------------------------------------------------------------ the assembler's state */
typedef struct {
    const char *where, *raw;
} line_t;

typedef struct {
    line_t *v;
    int n, cap;
} lines_t;

static void lines_add(lines_t *L, const char *where, const char *raw)
{
    GROW(L->v, L->n, L->cap);
    L->v[L->n].where = where;
    L->v[L->n].raw = raw;
    L->n++;
}

typedef struct {
    char kind;                      /* 'w' or 'b' */
    char rel;                       /* relocated (marked ' in the listing) */
    uint16_t adr, v;
} code_t;

typedef struct {
    const char *where, *raw;
    uint16_t pc;
    char skipped;
    int depth;
    code_t *code;
    int ncode, ccode;
} lst_t;

typedef struct {
    int n;
    char **name, **dflt;
    lines_t body;
} macro_t;

typedef struct {
    int parent, value;
    char mode;                      /* 'T', 'F' or 'B' (.iftf) */
} cond_t;

static char **incdirs;
static int nincdirs, cincdirs;

static map_t sym;                   /* name (upper case) -> value */
static map_t locals_;               /* "n$@scope" -> value */
static map_t all_labels;            /* normal labels of every pass */
static map_t labels;                /* normal labels of this pass */
static map_t seen;                  /* local labels defined in this pass */
static map_t macros;                /* name -> index in macv */
static macro_t *macv;
static int nmac, cmac;
static char *jlong;                 /* Jxx number -> the long form */
static int njlong;
static uint8_t abs_mem[65536], abs_written[65536];
static uint8_t *mem = abs_mem, *written = abs_written;    /* the current section's */
static int has_entry;
static uint16_t entry;

/* ---- object mode: sections, the section of each value, globals, relocations.
   A source is an object one if it uses .text, .data, .bss, .psect or .globl
   anywhere (objmode); otherwise everything is absolute, as in asm11. */
#define SEG_ABS (-1)                /* the segment of a value: absolute, */
#define SEG_EXT 0x10000             /* SEG_EXT + n: the external n (in globls), or a section */
typedef struct {
    char *name;
    int flags;                      /* SECT_* of obj.h */
    uint8_t *mem, *written;
    uint16_t pc;                    /* where it is */
    int hw;                         /* its size: as far as anything has gone */
} sect_t;
static int objmode;
static sect_t *sects;
static int nsects, csects;
static int cursect = SEG_ABS;       /* the section being assembled into */
static int *symseg, csymseg;        /* the segment of each symbol (by its index in sym) */
static int *locseg, clocseg;        /* and of each local label */
static map_t globls;                /* .globl names (every pass) */
static map_t weaks;                 /* .weak names (also in globls) */
static int entry_seg;
typedef struct {
    int sect;
    uint16_t offset;
    int kind;                       /* REL_ABS16 or REL_PCREL16 */
    int seg;                        /* the target: SEG_ABS (none), a section, SEG_EXT + n */
} reloc_t;
static reloc_t *relocs;
static int nrelocs, crelocs;
static int term_seg, last_seg;      /* the segment of the last term, and expression */
static int passes_done;             /* passes before this one */
static uint16_t pc;
static int final_, ended, undef, changed, depth_, nexp, jcount, block;
static const char *scope = "";
static cond_t *condv;
static int ncond, ccond;
static char **errors;
static int nerrors, cerrors;
static lst_t *lst;
static int nlst, clst;
static int cur = -1;                /* the listing line being assembled */

/* AsmError and _MacroExit of asm11.py: a long jump to the handler of the line */
enum { J_ERR = 1, J_MEXIT = 2 };
static jmp_buf *jb;
static char *errtext;

static NORETURN void fail(const char *f, ...)
{
    va_list a;
    va_start(a, f);
    errtext = vfmt(f, a);
    va_end(a);
    longjmp(*jb, J_ERR);
}

/* ------------------------------------------------------------------ symbols and sections */
static int split_args(const char *s, char ***out);

static void sym_set(const char *u, uint16_t v, int seg)
{
    int i = map_put(&sym, u, v);
    if (i >= csymseg) {
        csymseg = 2 * (i + 1);
        symseg = xrealloc(symseg, (size_t)csymseg * sizeof *symseg);
    }
    symseg[i] = seg;
}

static void loc_set(const char *key, uint16_t v, int seg)
{
    int i = map_put(&locals_, key, v);
    if (i >= clocseg) {
        clocseg = 2 * (i + 1);
        locseg = xrealloc(locseg, (size_t)clocseg * sizeof *locseg);
    }
    locseg[i] = seg;
}

static int in_bss(void)
{
    return cursect != SEG_ABS && (sects[cursect].flags & SECT_BSS);
}

static int find_sect(const char *name, int flags)
{
    for (int i = 0; i < nsects; i++)
        if (!strcmp(sects[i].name, name))
            return i;
    GROW(sects, nsects, csects);
    sect_t *s = &sects[nsects];
    memset(s, 0, sizeof *s);
    s->name = xstrdup(name);
    s->flags = flags;
    s->mem = calloc(65536, 1);
    s->written = calloc(65536, 1);
    if (!s->mem || !s->written) {
        fputs("as11: out of memory\n", stderr);
        exit(3);
    }
    return nsects++;
}

static void switch_section(const char *name, int flags)
{
    int i = find_sect(name, flags);
    if (sects[i].flags != flags && final_)
        fail("section %s: it was %s", name, (sects[i].flags & SECT_BSS) ? "bss" :
             (sects[i].flags & SECT_CODE) ? "code" : "data");
    if (cursect != SEG_ABS)
        sects[cursect].pc = pc;
    cursect = i;
    mem = sects[i].mem;
    written = sects[i].written;
    pc = sects[i].pc;
}

/* .text, .data, .bss, .psect name [, code | data | bss], .globl a, b...:
   1 if op is one of them */
static int section_directive(const char *op, const char *rest)
{
    if (!strcmp(op, ".TEXT"))
        switch_section("text", SECT_CODE);
    else if (!strcmp(op, ".DATA"))
        switch_section("data", SECT_DATA);
    else if (!strcmp(op, ".BSS"))
        switch_section("bss", SECT_BSS);
    else if (!strcmp(op, ".PSECT")) {
        char **a;
        int n = split_args(rest, &a);
        char *name = strip(a[0]);
        if (!full_name(name))
            fail(".psect needs a name");
        int flags = SECT_CODE;
        if (n > 1) {
            char *k = lower(strip(a[1]));
            if (!strcmp(k, "data"))
                flags = SECT_DATA;
            else if (!strcmp(k, "bss"))
                flags = SECT_BSS;
            else if (strcmp(k, "code") || n > 2)
                fail(".psect name [, code | data | bss]");
        }
        switch_section(name, flags);
    } else if (!strcmp(op, ".GLOBL")) {
        char **a;
        int n = split_args(rest, &a);
        for (int k = 0; k < n; k++) {
            char *name = strip(a[k]);
            if (!full_name(name))
                fail(".globl needs names: %s", name);
            map_put(&globls, symkey(name), 0);
        }
    } else if (!strcmp(op, ".WEAK")) {
        char **a;
        int n = split_args(rest, &a);
        for (int k = 0; k < n; k++) {
            char *name = strip(a[k]);
            if (!full_name(name))
                fail(".weak needs names: %s", name);
            map_put(&globls, symkey(name), 0);
            map_put(&weaks, symkey(name), 0);
        }
    } else if (!strcmp(op, ".CASE")) {
        if (*skip_space(rest))
            fail(".case takes nothing");
        casemode = 1;
    } else
        return 0;
    return 1;
}

/* ------------------------------------------------------------------ expressions */
enum { T_QUOTE, T_NUM, T_LOCAL, T_NAME, T_OP };

typedef struct {
    int type;
    const char *s;
    int n;
    uint32_t cp;                    /* T_QUOTE: the character */
} tok_t;

static uint32_t parse_number(const char *t)
{
    size_t n = strlen(t);
    uint32_t v = 0;
    if (n > 2 && t[0] == '0' && (t[1] == 'x' || t[1] == 'X')) {
        int ok = 1;
        for (size_t i = 2; i < n; i++)
            ok &= ISXDIGIT((unsigned char)t[i]);
        if (ok) {
            for (size_t i = 2; i < n; i++) {
                char c = t[i];
                int d = ISDIGIT(c) ? c - '0' : (c | 32) - 'a' + 10;
                v = (v * 16 + (uint32_t)d) & 0xFFFF;
            }
            return v;
        }
    }
    if (n > 1 && t[n - 1] == '.') {
        int ok = 1;
        for (size_t i = 0; i + 1 < n; i++)
            ok &= ISDIGIT(t[i]);
        if (ok) {
            for (size_t i = 0; i + 1 < n; i++)
                v = (v * 10 + (uint32_t)(t[i] - '0')) & 0xFFFF;
            return v;
        }
    }
    int ok = n > 0;
    for (size_t i = 0; i < n; i++)
        ok &= t[i] >= '0' && t[i] <= '7';
    if (ok) {
        for (size_t i = 0; i < n; i++)
            v = (v * 8 + (uint32_t)(t[i] - '0')) & 0xFFFF;
        return v;
    }
    fail("invalid number: %s", t);
}

static uint32_t local_value(const char *t)
{
    char *key = fmt("%s@%s%d", t, scope, block);
    int i = map_find(&locals_, key);
    free(key);
    if (i >= 0) {
        term_seg = locseg[i];
        return (uint32_t)locals_.val[i];
    }
    if (final_)
        fail("local label not defined in this block: %s", t);
    undef = 1;
    return 0;
}

/* A term's value; its segment in term_seg */
static uint32_t term(const tok_t *k)
{
    term_seg = SEG_ABS;
    if (k->type == T_QUOTE)
        return k->cp;
    char *t = xstrndup(k->s, (size_t)k->n);
    if (!strcmp(t, ".")) {
        term_seg = objmode ? cursect : SEG_ABS;
        return pc;
    }
    if (k->type == T_LOCAL)
        return local_value(t);
    if (ISDIGIT((unsigned char)t[0]))
        return parse_number(t);
    char *u = symkey(t);
    int i = map_find(&sym, u);
    if (i >= 0) {
        free(u);
        term_seg = symseg[i];
        return (uint32_t)sym.val[i];
    }
    /* an external: a .globl not defined in the source. In the first pass it may still
       be a label further on (not known yet, as any other forward reference) */
    if (objmode && passes_done > 0 && (i = map_find(&globls, u)) >= 0) {
        free(u);
        term_seg = SEG_EXT + i;
        return 0;
    }
    free(u);
    if (final_)
        fail("undefined symbol: %s", t);
    undef = 1;
    return 0;
}

/* The segment of a + or - of two values (symbol +- constant, or the difference of
   two of the same section); a wrong one is an error in the final pass, absolute
   before */
static int seg_add(int a, int b, int minus, const char *s)
{
    if (b == SEG_ABS)
        return a;
    if (!minus && a == SEG_ABS)
        return b;
    if (minus && a == b)
        return SEG_ABS;
    if (final_)
        fail("not relocatable (only symbol +- constant): %s", s);
    return SEG_ABS;
}

static int is_op(const tok_t *k, char c)
{
    return k->type == T_OP && k->s[0] == c;
}

static uint32_t expr_(const tok_t *t, int n, int *ip, const char *s, int *segp)
{
    uint32_t total = 0;
    char op = '+';
    int neg = 0, expect = 1, i = *ip, tseg = SEG_ABS, vseg;
    while (i < n) {
        const tok_t *k = &t[i];
        if (is_op(k, '>'))
            break;
        i++;
        if (k->type == T_OP && strchr("+-*/&!", k->s[0])) {
            if (expect) {
                if (k->s[0] == '-')
                    neg = !neg;
                else if (k->s[0] != '+')
                    fail("invalid expression: %s", s);
            } else {
                op = k->s[0];
                expect = 1;
            }
            continue;
        }
        if (!expect)
            fail("invalid expression: %s", s);
        uint32_t v;
        if (is_op(k, '<')) {
            v = expr_(t, n, &i, s, &vseg);
            if (i >= n || !is_op(&t[i], '>'))
                fail("unbalanced <>: %s", s);
            i++;
        } else {
            v = term(k);
            vseg = term_seg;
        }
        v &= 0xFFFF;
        if (neg) {
            v = (0x10000 - v) & 0xFFFF;
            vseg = seg_add(SEG_ABS, vseg, 1, s);
        }
        if (op == '+' || op == '-')
            tseg = seg_add(tseg, vseg, op == '-', s);
        else if (tseg != SEG_ABS || vseg != SEG_ABS) {     /* * / & ! of an address */
            if (final_)
                fail("not relocatable (only symbol +- constant): %s", s);
            tseg = SEG_ABS;
        }
        switch (op) {
        case '+': total += v; break;
        case '-': total -= v; break;
        case '*': total *= v; break;
        case '/':
            if (v == 0) {
                if (final_)
                    fail("division by zero");
                total = 0;
            } else
                total = (total & 0xFFFF) / v;
            break;
        case '&': total &= v; break;
        default: total |= v; break;
        }
        total &= 0xFFFF;
        neg = 0;
        expect = 0;
    }
    if (expect)
        fail("invalid expression: %s", s);
    *ip = i;
    *segp = tseg;
    return total;
}

static uint16_t expr(const char *s0)
{
    char *s = strip(s0);
    if (!*s)
        fail("empty expression");
    tok_t *t = NULL;
    int n = 0, cap = 0, bad = 0;
    const char *p = s;
    while (*p) {
        unsigned char c = (unsigned char)*p;
        int l;
        GROW(t, n, cap);
        tok_t *k = &t[n];
        k->s = p;
        if (c == '\'' && p[1] && p[1] != '\n') {
            k->type = T_QUOTE;
            k->cp = u8dec(p + 1, &l);
            k->n = 1 + l;
        } else if (c == '0' && (p[1] == 'x' || p[1] == 'X') && ISXDIGIT((unsigned char)p[2])) {
            const char *q = p + 2;
            while (ISXDIGIT((unsigned char)*q))
                q++;
            k->type = T_NUM;
            k->n = (int)(q - p);
        } else if (ISDIGIT(c)) {
            const char *q = p;
            while (ISDIGIT(*q))
                q++;
            if (*q == '$') {
                q++;
                k->type = T_LOCAL;
            } else {
                if (*q == '.')
                    q++;
                k->type = T_NUM;
            }
            k->n = (int)(q - p);
        } else if (NAME_START(c) || c == '.') {
            const char *q = p + 1;
            while (NAME_CHAR((unsigned char)*q))
                q++;
            k->type = T_NAME;
            k->n = (int)(q - p);
        } else if (strchr("-+*/&!<>", c)) {
            k->type = T_OP;
            k->n = 1;
        } else {
            if (space_at(p, &l)) {
                while (*p && space_at(p, &l))
                    p += l;
            } else {
                bad = 1;
                u8dec(p, &l);
                p += l;
            }
            continue;
        }
        p += k->n;
        n++;
    }
    if (bad || n == 0)
        fail("invalid expression: %s", s);
    int i = 0, seg;
    uint32_t v = expr_(t, n, &i, s, &seg);
    if (i != n)
        fail("invalid expression: %s", s);
    free(t);
    last_seg = seg;
    return (uint16_t)(v & 0xFFFF);
}

/* An expression that must be a number (a count, a vector...): not an address */
static uint16_t nexpr(const char *s)
{
    uint16_t v = expr(s);
    if (last_seg != SEG_ABS && final_)
        fail("an address where a number goes: %s", strip(s));
    return v;
}

/* ------------------------------------------------------------------ output */
static int pending_rel;             /* the next word of the listing is relocated */

static void code_add(char kind, uint16_t adr, uint16_t v)
{
    int rel = pending_rel;
    pending_rel = 0;
    if (cur < 0)
        return;
    lst_t *e = &lst[cur];
    GROW(e->code, e->ncode, e->ccode);
    e->code[e->ncode].kind = kind;
    e->code[e->ncode].adr = adr;
    e->code[e->ncode].v = v;
    e->code[e->ncode].rel = (char)rel;
    e->ncode++;
}

/* The size of the current section: as far as anything has gone */
static void high_water(void)
{
    if (cursect != SEG_ABS && pc > sects[cursect].hw)
        sects[cursect].hw = pc;
}

static void grown(int end)
{
    if (cursect != SEG_ABS && end > sects[cursect].hw)
        sects[cursect].hw = end;
}

static void emit(uint32_t w)
{
    if (in_bss())
        fail("a bss section holds only .blkw, .blkb and . = .+n");
    if (pc & 1)
        fail("word at odd address %06o", pc);
    mem[pc] = (uint8_t)(w & 0xFF);
    mem[pc + 1] = (uint8_t)((w >> 8) & 0xFF);
    written[pc] = written[pc + 1] = 1;
    code_add('w', pc, (uint16_t)(w & 0xFFFF));
    grown(pc + 2);
    pc = (uint16_t)(pc + 2);
}

static void emitb(uint32_t b)
{
    if (in_bss())
        fail("a bss section holds only .blkw, .blkb and . = .+n");
    mem[pc] = (uint8_t)(b & 0xFF);
    written[pc] = 1;
    code_add('b', pc, (uint16_t)(b & 0xFF));
    grown(pc + 1);
    pc = (uint16_t)(pc + 1);
}

/* A relocation for the word about to be emitted at pc (in the final pass) */
static void relocate(int kind, int seg)
{
    if (!final_)
        return;
    GROW(relocs, nrelocs, crelocs);
    relocs[nrelocs].sect = cursect;
    relocs[nrelocs].offset = pc;
    relocs[nrelocs].kind = kind;
    relocs[nrelocs].seg = seg;
    nrelocs++;
    pending_rel = 1;                /* (the listing marks the word) */
}

/* A word that may be an address (seg): S + A when linked */
static void emitw(uint16_t w, int seg)
{
    if (seg != SEG_ABS && !(pc & 1))
        relocate(REL_ABS16, seg);
    emit(w);
}

/* A PC-relative word to target (seg): target - (P + 2), P being where it goes. In
   the same section (or an absolute source) the assembler knows it; otherwise the
   word keeps the target's offset (or address) and the linker subtracts */
static void emitpc(uint16_t target, int seg)
{
    if (!objmode || seg == cursect) {
        emit((uint16_t)(target - (pc + 2)));
        return;
    }
    if (!(pc & 1))
        relocate(REL_PCREL16, seg);
    emit(target);
}

/* ------------------------------------------------------------------ operands */
typedef struct {
    int field;                      /* the 6-bit mode and register */
    int n;                          /* extension words: 0 or 1 */
    uint16_t w;                     /* the word, or (pcrel) the target */
    int seg;                        /* its segment */
    int pcrel;                      /* modes 67 and 77: relative to the PC */
} opd_t;

/* The extension word of an operand, if it has one (where it goes: the pc) */
static void emit_ext(const opd_t *o)
{
    if (!o->n)
        return;
    if (o->pcrel)
        emitpc(o->w, o->seg);
    else
        emitw(o->w, o->seg);
}

static opd_t operand(const char *s0)
{
    char *s = strip(s0), *u = upper(s);
    opd_t o = { 0, 0, 0, SEG_ABS, 0 };
    int r = reg_index(u);
    if (r >= 0) {
        o.field = r;
        return o;
    }
    /* (@?)\((\w+)\)(\+?) and (@?)-\((\w+)\) */
    const char *p = u;
    int at = 0;
    if (*p == '@') {
        at = 1;
        p++;
    }
    int minus = *p == '-';
    if (*p == '(' || (minus && p[1] == '(')) {
        const char *q = p + (minus ? 2 : 1), *b = q;
        while (is_w((unsigned char)*q))
            q++;
        if (q > b && *q == ')') {
            char *name = xstrndup(b, (size_t)(q - b));
            int plus = !minus && q[1] == '+';
            if (!q[1 + plus] && (r = reg_index(name)) >= 0) {
                if (minus)
                    o.field = ((at ? 5 : 4) << 3) | r;
                else if (plus)
                    o.field = ((at ? 3 : 2) << 3) | r;
                else if (at) {
                    o.field = (7 << 3) | r;         /* @(R) = @0(R) */
                    o.n = 1;
                    o.w = 0;
                } else
                    o.field = (1 << 3) | r;
                return o;
            }
        }
    }
    if (u[0] == '@' && u[1] == '#') {
        o.field = 037;
        o.n = 1;
        o.w = expr(s + 2);
        o.seg = last_seg;
        return o;
    }
    if (u[0] == '#') {
        o.field = 027;
        o.n = 1;
        o.w = expr(s + 1);
        o.seg = last_seg;
        return o;
    }
    /* (@?)(.+)\((\w+)\): the last ( ... ) at the end */
    size_t n = strlen(s);
    if (n >= 1 && s[n - 1] == ')') {
        char *q = strrchr(s, '(');
        if (q && q + 1 < s + n - 1) {
            int ok = 1;
            for (const char *x = q + 1; x < s + n - 1; x++)
                ok &= is_w((unsigned char)*x);
            size_t plen = (size_t)(q - s);
            if (ok && plen >= 1) {
                char *name = upper(xstrndup(q + 1, (size_t)(s + n - 1 - (q + 1))));
                if ((r = reg_index(name)) >= 0) {
                    int def = s[0] == '@' && plen >= 2;
                    o.field = ((def ? 7 : 6) << 3) | r;
                    o.n = 1;
                    o.w = expr(xstrndup(s + def, plen - (size_t)def));
                    o.seg = last_seg;
                    return o;
                }
            }
        }
    }
    int deferred = s[0] == '@';
    o.w = expr(deferred ? s + 1 : s);
    o.seg = last_seg;
    o.field = deferred ? 077 : 067;
    o.n = 1;
    o.pcrel = 1;
    return o;
}

/* ------------------------------------------------------------------ instructions */
static int reg_arg(const char *a)
{
    char *u = upper(strip(a));
    int r = reg_index(u);
    if (r < 0)
        fail("%s", pyrepr(u));
    return r;
}

static const char *arg(char **args, int nargs, int k)
{
    if (k >= nargs)
        fail("list index out of range");
    return args[k];
}

/* A branch (or SOB) reaches only its own section */
static void same_section(int seg, const char *what)
{
    if (objmode && seg != cursect && final_)
        fail("%s to another section or an external: use %s", what,
             !strcmp(what, "SOB") ? "DEC and JNE" : "a Jxx (JBR, JNE...)");
}

static void branch(const char *op, uint16_t target, uint16_t pc0)
{
    same_section(last_seg, "a branch");
    int off = (uint16_t)(target - (pc0 + 2));
    if (off & 0x8000)
        off -= 0x10000;
    if (final_ && ((off & 1) || off < -256 || off > 254)) {
        if (strcmp(op, "BR"))
            fail("branch out of range (%d): use J%s", off, op + 1);
        fail("branch out of range (%d): use JBR", off);
    }
    emit(find_op(BRANCH, op)->code | (((unsigned)(off & 0xFFFF) >> 1) & 0xFF));
}

/* The next Jxx (or JSOB): its number, with room for its long-form flag */
static int next_jump(void)
{
    jcount++;
    int k = jcount;
    if (k >= njlong) {
        int n = njlong ? njlong : 64;
        while (n <= k)
            n *= 2;
        jlong = xrealloc(jlong, (size_t)n);
        memset(jlong + njlong, 0, (size_t)(n - njlong));
        njlong = n;
    }
    return k;
}

static void jump(const char *op, uint16_t target, uint16_t pc0)
{
    int seg = last_seg;
    int k = next_jump();
    const char *b = jump_branch(op);
    if (!final_ && !jlong[k] && !undef) {
        int off = (uint16_t)(target - (pc0 + 2));
        if (off & 0x8000)
            off -= 0x10000;
        if ((off & 1) || off < -256 || off > 254 || (objmode && seg != cursect)) {
            jlong[k] = 1;           /* (out of reach, or in another section) */
            changed = 1;
        }
    }
    if (!jlong[k]) {
        last_seg = seg;
        branch(b, target, pc0);
    } else if (!strcmp(b, "BR")) {
        emit(JMP_REL);
        emitpc(target, seg);
    } else {
        emit(find_op(BRANCH, opposite(b))->code | 2);   /* over the JMP */
        emit(JMP_REL);
        emitpc(target, seg);
    }
}

static void instr(const char *op, char **args, int nargs)
{
    uint16_t pc0 = pc;
    const op_t *t;
    if ((t = find_op(NOOP, op)) != NULL) {
        emit(t->code);
        return;
    }
    if ((t = find_op(DOUBLE, op)) != NULL) {
        if (nargs != 2)
            fail("%s needs 2 operands", op);
        opd_t s = operand(args[0]);
        opd_t d = operand(args[1]);
        emit((t->code << 12) | ((unsigned)s.field << 6) | (unsigned)d.field);
        emit_ext(&s);
        emit_ext(&d);
        return;
    }
    if ((t = find_op(SINGLE, op)) != NULL) {
        opd_t d = operand(arg(args, nargs, 0));
        emit((t->code << 6) | (unsigned)d.field);
        emit_ext(&d);
        return;
    }
    if (find_op(BRANCH, op)) {
        branch(op, expr(arg(args, nargs, 0)), pc0);
        return;
    }
    if (jump_branch(op)) {
        undef = 0;
        const char *a = arg(args, nargs, 0);
        jump(op, expr(a), pc0);
        return;
    }
    if (!strcmp(op, "JSOB")) {      /* SOB if the target is within reach, else DEC and JNE */
        int r = reg_arg(arg(args, nargs, 0));
        undef = 0;
        uint16_t target = expr(arg(args, nargs, 1));
        int seg = last_seg;
        int k = next_jump();
        if (!final_ && !jlong[k] && !undef) {
            uint16_t off = (uint16_t)((pc0 + 2) - target);
            if ((off & 1) || off > 126 || (objmode && seg != cursect)) {
                jlong[k] = 1;
                changed = 1;
            }
        }
        if (!jlong[k]) {
            uint16_t off = (uint16_t)((pc0 + 2) - target);
            last_seg = seg;
            same_section(last_seg, "SOB");
            if (final_ && ((off & 1) || off > 126))
                fail("SOB out of range");
            emit(0077000u | ((unsigned)r << 6) | ((off >> 1) & 077));
        } else {
            emit(0005300u | (unsigned)r);                   /* DEC r */
            last_seg = seg;
            jump("JNE", target, (uint16_t)(pc0 + 2));
        }
        return;
    }
    if (!strcmp(op, "SOB")) {
        int r = reg_arg(arg(args, nargs, 0));
        uint16_t off = (uint16_t)((pc0 + 2) - expr(arg(args, nargs, 1)));
        same_section(last_seg, "SOB");
        if (final_ && ((off & 1) || off > 126))
            fail("SOB out of range");
        emit(0077000u | ((unsigned)r << 6) | ((off >> 1) & 077));
        return;
    }
    if (!strcmp(op, "JSR") || !strcmp(op, "XOR")) {
        int r = reg_arg(arg(args, nargs, 0));
        opd_t d = operand(arg(args, nargs, 1));
        emit((op[0] == 'J' ? 0004000u : 0074000u) | ((unsigned)r << 6) | (unsigned)d.field);
        emit_ext(&d);
        return;
    }
    if ((t = find_op(EIS, op)) != NULL) {             /* MUL src,R  (register second) */
        if (nargs != 2)
            fail("%s needs 2 operands", op);
        opd_t s = operand(args[0]);
        int r = reg_arg(args[1]);
        emit(0070000u | (t->code << 9) | ((unsigned)r << 6) | (unsigned)s.field);
        emit_ext(&s);
        return;
    }
    if (!strcmp(op, "RTS")) {
        emit(0000200u | (unsigned)reg_arg(arg(args, nargs, 0)));
        return;
    }
    if (!strcmp(op, "MARK")) {
        emit(0006400u | (nexpr(arg(args, nargs, 0)) & 077));
        return;
    }
    if (!strcmp(op, "SPL")) {
        emit(0000230u | (nexpr(arg(args, nargs, 0)) & 7));
        return;
    }
    if (!strcmp(op, "EMT") || !strcmp(op, "TRAP")) {
        unsigned n = 0;
        if (nargs && *strip(args[0]))
            n = nexpr(args[0]);
        emit((op[0] == 'E' ? 0104000u : 0104400u) | (n & 0377));
        return;
    }
    fail("unknown instruction: %s", op);
}

/* ------------------------------------------------------------------ comments and literals */
/* 'c and "cc -> their codes in decimal, up to the comment (which is dropped) */
static void literals(sb_t *out, const char *t, size_t n)
{
    const char *p = t, *end = t + n;
    while (p < end) {
        int l;
        uint32_t c = u8dec(p, &l);
        if (c == '\'' && p + 1 < end) {
            int l1;
            uint32_t c1 = u8dec(p + 1, &l1);
            sb_printf(out, "%lu.", (unsigned long)c1);
            p += 1 + l1;
            continue;
        }
        if (c == '"' && p + 1 < end) {
            int l1, l2;
            uint32_t c1 = u8dec(p + 1, &l1);
            if (p + 1 + l1 < end) {
                uint32_t c2 = u8dec(p + 1 + l1, &l2);
                sb_printf(out, "%llu.", (unsigned long long)c1 | (unsigned long long)c2 << 8);
                p += 1 + l1 + l2;
                continue;
            }
        }
        if (c == ';')
            break;
        sb_putn(out, p, (size_t)l);
        p += l;
    }
}

/* Case-insensitive prefix (ASCII) */
static int ci_prefix(const char *s, const char *pre)
{
    for (; *pre; s++, pre++) {
        char a = *s, b = *pre;
        if (a >= 'a' && a <= 'z')
            a = (char)(a - 32);
        if (b >= 'a' && b <= 'z')
            b = (char)(b - 32);
        if (a != b)
            return 0;
    }
    return 1;
}

/* A label at s (LABEL of asm11: (NAME|[0-9]+\$)\s*:\s*): its end, or NULL */
static const char *label_at(const char *s)
{
    const char *q = s;
    if (ISDIGIT(*q)) {
        while (ISDIGIT(*q))
            q++;
        if (*q != '$')
            return NULL;
        q++;
    } else if (NAME_START((unsigned char)*q)) {
        q++;
        while (NAME_CHAR((unsigned char)*q))
            q++;
    } else
        return NULL;
    q = skip_space(q);
    if (*q != ':')
        return NULL;
    return skip_space(q + 1);
}

/* Strip the comment (;...) keeping the text of .ascii/.asciz; replace 'c and "cc
   with their codes */
static char *strip_comment(const char *raw)
{
    sb_t out = { 0 };
    const char *p = skip_space(raw);
    if (ci_prefix(p, ".include") && !is_w((unsigned char)p[8])) {
        const char *c = strchr(raw, ';');
        return xstrndup(raw, c ? (size_t)(c - raw) : strlen(raw));
    }
    const char *q;
    while ((q = label_at(p)) != NULL)
        p = q;
    if (!(ci_prefix(p, ".ASCI") && (p[5] == 'i' || p[5] == 'I' || p[5] == 'z' || p[5] == 'Z') &&
          !is_w((unsigned char)p[6]))) {
        literals(&out, raw, strlen(raw));
        return sb_take(&out);
    }
    p += 6;
    sb_putn(&out, raw, (size_t)(p - raw));
    while (*p) {                    /* <n> and delimited texts, up to a ; */
        int l;
        uint32_t ch = u8dec(p, &l);
        if (py_space(ch)) {
            sb_putn(&out, p, (size_t)l);
            p += l;
        } else if (ch == ';')
            break;
        else if (ch == '<') {
            const char *j = strchr(p, '>');
            if (!j) {
                sb_puts(&out, p);
                break;
            }
            sb_putc(&out, '<');
            literals(&out, p + 1, (size_t)(j - p - 1));
            sb_putc(&out, '>');
            p = j + 1;
        } else {
            char d[5];
            memcpy(d, p, (size_t)l);
            d[l] = 0;
            const char *j = strstr(p + l, d);
            if (!j) {
                sb_puts(&out, p);
                break;
            }
            sb_putn(&out, p, (size_t)(j + l - p));
            p = j + l;
        }
    }
    return sb_take(&out);
}

/* Arguments separated by commas, outside <>; <...> around one is removed */
static int matched(const char *a)
{
    int depth = 0;
    for (const char *p = a; *p; p++) {
        depth += *p == '<';
        depth -= *p == '>';
        if (depth == 0)
            return p[1] == 0;
    }
    return 0;
}

static int split_args(const char *s, char ***out)
{
    char **v = NULL;
    int n = 0, cap = 0, depth = 0;
    const char *b = s;
    for (const char *p = s;; p++) {
        if (*p == '<')
            depth++;
        else if (*p == '>')
            depth--;
        if ((*p == ',' && depth == 0) || !*p) {
            char *a = strip(xstrndup(b, (size_t)(p - b)));
            size_t l = strlen(a);
            if (l && a[0] == '<' && a[l - 1] == '>' && matched(a))
                a = xstrndup(a + 1, l - 2);
            GROW(v, n, cap);
            v[n++] = a;
            if (!*p)
                break;
            b = p + 1;
        }
    }
    *out = v;
    return n;
}

/* re.split(r",(?![^(]*\))", s): commas not inside ( ) */
static int split_commas(const char *s, char ***out)
{
    char **v = NULL;
    int n = 0, cap = 0;
    const char *b = s;
    for (const char *p = s;; p++) {
        int cut = !*p;
        if (*p == ',') {
            const char *q = p + 1;
            while (*q && *q != '(' && *q != ')')
                q++;
            cut = *q != ')';
        }
        if (cut) {
            GROW(v, n, cap);
            v[n++] = xstrndup(b, (size_t)(p - b));
            if (!*p)
                break;
            b = p + 1;
        }
    }
    *out = v;
    return n;
}

/* ------------------------------------------------------------------ passes */
static void process(lines_t *L);
static void line(const char *text);

static void record(const char *where, const char *raw, int skipped)
{
    if (!final_) {
        cur = -1;
        return;
    }
    GROW(lst, nlst, clst);
    lst_t *e = &lst[nlst];
    memset(e, 0, sizeof *e);
    e->where = where;
    e->raw = raw;
    e->pc = pc;
    e->skipped = (char)skipped;
    e->depth = depth_;
    cur = nlst++;
}

static void lst_plain(const char *where, const char *raw)
{
    GROW(lst, nlst, clst);
    lst_t *e = &lst[nlst++];
    memset(e, 0, sizeof *e);
    e->where = where;
    e->raw = raw;
    e->pc = pc;
    e->depth = depth_;
}

static void add_error(char *msg)
{
    GROW(errors, nerrors, cerrors);
    errors[nerrors++] = msg;
}

static int active(void)
{
    if (!ncond)
        return 1;
    cond_t *c = &condv[ncond - 1];
    return c->parent && (c->mode == 'B' || (c->mode == 'T') == c->value);
}

/* The body up to the matching close -> the index after it */
static int collect(lines_t *L, int i, int all_opens, const char *close, lines_t *body)
{
    int depth = 1;
    while (i < L->n) {
        const char *w = L->v[i].where, *raw = L->v[i].raw;
        i++;
        const char *rest;
        char *k0 = split1(strip(strip_comment(raw)), &rest);
        char *k = lower(k0 ? k0 : "");
        int open = !strcmp(k, all_opens ? ".rept" : ".macro") ||
                   (all_opens && (!strcmp(k, ".irp") || !strcmp(k, ".irpc")));
        if (open)
            depth++;
        else if (!strcmp(k, close)) {
            depth--;
            if (depth == 0) {
                if (final_)
                    lst_plain(w, raw);
                return i;
            }
        }
        lines_add(body, w, raw);
        if (final_)
            lst_plain(w, raw);
    }
    fail("%s without %s", all_opens ? ".rept" : ".macro", close);
}

/* ---- conditionals */
static int condition(const char *cond, const char *args)
{
    char *c = upper(cond);
    if (!strcmp(c, "EQ") || !strcmp(c, "Z") || !strcmp(c, "NE") || !strcmp(c, "NZ") ||
        !strcmp(c, "GT") || !strcmp(c, "G") || !strcmp(c, "LT") || !strcmp(c, "L") ||
        !strcmp(c, "GE") || !strcmp(c, "LE")) {
        int v = nexpr(args);
        if (v & 0x8000)
            v -= 0x10000;
        if (!strcmp(c, "EQ") || !strcmp(c, "Z"))
            return v == 0;
        if (!strcmp(c, "NE") || !strcmp(c, "NZ"))
            return v != 0;
        if (!strcmp(c, "GT") || !strcmp(c, "G"))
            return v > 0;
        if (!strcmp(c, "LT") || !strcmp(c, "L"))
            return v < 0;
        if (!strcmp(c, "GE"))
            return v >= 0;
        return v <= 0;
    }
    if (!strcmp(c, "DF") || !strcmp(c, "NDF")) {
        int known = map_find(&sym, symkey(strip(args))) >= 0;
        return c[0] == 'D' ? known : !known;
    }
    if (!strcmp(c, "B") || !strcmp(c, "NB")) {
        char *a = "";
        if (*strip(args)) {
            char **v;
            split_args(args, &v);
            a = v[0];
        }
        return (*strip(a) == 0) == (c[0] == 'B');
    }
    if (!strcmp(c, "IDN") || !strcmp(c, "DIF")) {
        char **v;
        int n = split_args(args, &v);
        if (n != 2)
            fail(".if %s needs two arguments", cond);
        int same = !strcmp(upper(strip(v[0])), upper(strip(v[1])));
        return c[0] == 'I' ? same : !same;
    }
    fail("unknown condition: %s", cond);
}

/* (\w+)\s*,?\s*(.*): the condition and the rest; 0 if it does not match */
static int cond_head(const char *rest, char **cond, const char **tail)
{
    const char *q = rest;
    while (is_w((unsigned char)*q))
        q++;
    if (q == rest)
        return 0;
    *cond = xstrndup(rest, (size_t)(q - rest));
    q = skip_space(q);
    if (*q == ',')
        q++;
    *tail = skip_space(q);
    return 1;
}

static void conditional(const char *word, const char *rest)
{
    if (!strcmp(word, ".if")) {
        char *c;
        const char *a;
        if (!cond_head(rest, &c, &a))
            fail(".if needs a condition");
        int parent = active();
        int value = parent ? condition(c, a) : 0;
        GROW(condv, ncond, ccond);
        condv[ncond].parent = parent;
        condv[ncond].value = value;
        condv[ncond].mode = 'T';
        ncond++;
        return;
    }
    if (!ncond)
        fail("%s without .if", word);
    if (!strcmp(word, ".endc"))
        ncond--;
    else
        condv[ncond - 1].mode = !strcmp(word, ".iff") ? 'F' : !strcmp(word, ".ift") ? 'T' : 'B';
}

/* .iif cond args, statement */
static void immediate_if(const char *rest)
{
    char *c0;
    const char *tail;
    if (!cond_head(rest, &c0, &tail))
        fail(".iif needs a condition");
    char *c = upper(c0);
    int n = (!strcmp(c, "IDN") || !strcmp(c, "DIF")) ? 2 : 1;
    int nparts = 0, depth = 0;
    size_t k = 0;
    sb_t parts = { 0 };
    for (size_t j = 0; tail[j]; j++) {          /* the n arguments, then the statement */
        depth += tail[j] == '<';
        depth -= tail[j] == '>';
        if (tail[j] == ',' && depth == 0) {
            if (nparts)
                sb_putc(&parts, ',');
            sb_putn(&parts, tail + k, j - k);
            nparts++;
            k = j + 1;
            if (nparts == n)
                break;
        }
    }
    if (nparts < n)
        fail(".iif needs a statement");
    if (condition(c, parts.s ? parts.s : ""))
        line(strip(tail + k));
}

/* ---- macros */
static void define(const char *rest, lines_t *body)
{
    char **a;
    int na = split_args(rest, &a);
    const char *hrest;
    char *name0 = split1(a[0], &hrest);
    if (!name0 || !full_name(name0))
        fail(".macro needs a name");
    char *name = upper(name0);
    macro_t m = { 0, NULL, NULL, *body };
    int cap = 0;
    for (int k = *hrest ? -1 : 0; k < na; k++) {
        if (k == 0)
            continue;
        char *p = strip(k < 0 ? hrest : a[k]);
        if (!*p)
            continue;
        char *eq = strchr(p, '=');
        char *key = strip(eq ? xstrndup(p, (size_t)(eq - p)) : p);
        if (!full_name(key))
            fail("bad macro parameter: %s", p);
        GROW(m.name, m.n, cap);
        m.dflt = xrealloc(m.dflt, (size_t)cap * sizeof *m.dflt);
        m.name[m.n] = upper(key);
        m.dflt[m.n] = strip(eq ? eq + 1 : "");
        m.n++;
    }
    if (is_instruction(name))
        fail("a macro cannot be called like an instruction: %s", name);
    GROW(macv, nmac, cmac);
    macv[nmac] = m;
    map_put(&macros, name, nmac++);
}

/* The body with every parameter replaced (an apostrophe next to it joins) */
static lines_t substitute(const lines_t *body, int n, char **names, char **vals)
{
    lines_t out = { 0 };
    if (!n) {
        for (int i = 0; i < body->n; i++)
            lines_add(&out, body->v[i].where, body->v[i].raw);
        return out;
    }
    int *ord = xmalloc((size_t)n * sizeof *ord);    /* longest first (a stable sort) */
    for (int i = 0; i < n; i++)
        ord[i] = i;
    for (int i = 1; i < n; i++)
        for (int j = i; j > 0 && strlen(names[ord[j]]) > strlen(names[ord[j - 1]]); j--) {
            int t = ord[j];
            ord[j] = ord[j - 1];
            ord[j - 1] = t;
        }
    for (int i = 0; i < body->n; i++) {
        const char *raw = body->v[i].raw, *p = raw;
        sb_t o = { 0 };
        while (*p) {
            const char *start = p + (*p == '\'');
            int ok = *p == '\'' || p == raw || !NAME_CHAR((unsigned char)p[-1]);
            int hit = -1;
            for (int k = 0; ok && k < n; k++) {
                size_t l = strlen(names[ord[k]]);
                if (ci_prefix(start, names[ord[k]]) && !NAME_CHAR((unsigned char)start[l])) {
                    hit = ord[k];
                    break;
                }
            }
            if (hit < 0) {
                sb_putc(&o, *p++);
                continue;
            }
            sb_puts(&o, vals[hit]);
            p = start + strlen(names[hit]);
            if (*p == '\'')
                p++;
        }
        lines_add(&out, body->v[i].where, sb_take(&o));
    }
    return out;
}

/* Assemble expanded lines with their own local labels */
static void expansion(const lines_t *L, const char *tag)
{
    if (depth_ >= MAX_DEPTH) {      /* a runaway: the pass stops here */
        ended = 1;
        fail("expansions nested too deeply (a macro that calls itself?)");
    }
    if (nexp >= MAX_EXPANSIONS) {
        ended = 1;
        fail("too many expansions (a macro that calls itself?)");
    }
    const char *s_scope = scope;
    int s_block = block, s_cond = ncond;
    nexp++;
    scope = fmt("x%d.", nexp);
    block = 0;
    depth_++;
    lines_t T = { 0 };
    for (int i = 0; i < L->n; i++)
        lines_add(&T, fmt("%s (%s)", L->v[i].where, tag), L->v[i].raw);
    jmp_buf here, *saved = jb;
    jb = &here;
    /* (as del cond[n:] of Python: the stack is cut back, never made longer; an .endc
       in the expansion may have closed an .if from outside it) */
    if (setjmp(here) == 0)
        process(&T);
    else if (ncond > s_cond)        /* .mexit */
        ncond = s_cond;
    jb = saved;
    depth_--;
    scope = s_scope;
    block = s_block;
    if (ncond != s_cond) {
        if (ncond > s_cond)
            ncond = s_cond;
        fail(".if without .endc in %s", tag);
    }
}

static void call(const char *name, const char *rest)
{
    macro_t *m = &macv[macros.val[map_find(&macros, name)]];
    char **a = NULL;
    int na = *strip(rest) ? split_args(rest, &a) : 0;
    if (na > m->n)
        fail("%s: too many arguments", name);
    /* as a dict of Python: a repeated parameter keeps its first place and its last value */
    char **names = xmalloc((size_t)(m->n ? m->n : 1) * sizeof *names);
    char **vals = xmalloc((size_t)(m->n ? m->n : 1) * sizeof *vals);
    int nv = 0;
    for (int k = 0; k < m->n; k++) {
        char *v = k < na && a[k][0] ? a[k] : m->dflt[k];
        int j = 0;
        while (j < nv && strcmp(names[j], m->name[k]))
            j++;
        if (j == nv)
            names[nv++] = m->name[k];
        vals[j] = v;
    }
    lines_t L = substitute(&m->body, nv, names, vals);
    char *tag = lower(name);
    expansion(&L, tag);
}

static void repeat(const char *word, const char *rest, const lines_t *body)
{
    if (!strcmp(word, ".rept")) {
        uint16_t n = nexpr(rest);
        for (unsigned k = 0; k < (n < 0x8000 ? n : 0u); k++)
            expansion(body, ".rept");
        return;
    }
    char **a;
    int na = split_args(rest, &a);
    if (na < 1 || !full_name(strip(a[0])))
        fail("%s needs a symbol", word);
    char *p = upper(strip(a[0]));
    char **items = NULL;
    int ni = 0, ci = 0;
    if (!strcmp(word, ".irpc")) {
        sb_t j = { 0 };
        for (int k = 1; k < na; k++) {
            if (k > 1)
                sb_putc(&j, ',');
            sb_puts(&j, a[k]);
        }
        char *s = strip(j.s ? j.s : "");
        for (const char *q = s; *q;) {
            int l;
            u8dec(q, &l);
            GROW(items, ni, ci);
            items[ni++] = xstrndup(q, (size_t)l);
            q += l;
        }
    } else {
        for (int k = 1; k < na; k++) {
            GROW(items, ni, ci);
            items[ni++] = strip(a[k]);
        }
        if (ni == 1)
            ni = split_args(items[0], &items);
    }
    for (int k = 0; k < ni; k++) {
        lines_t L = substitute(body, 1, &p, &items[k]);
        expansion(&L, word);
    }
}

/* ---- lines */
static void text(const char *t0)
{
    char *t = strip(t0);
    if (!*t)
        fail("badly delimited text");
    const char *p = t;
    while (*p) {
        int l;
        uint32_t ch = u8dec(p, &l);
        if (py_space(ch))
            p += l;
        else if (ch == '<') {
            const char *j = strchr(p, '>');
            if (!j)
                fail("unbalanced <>");
            emitb(expr(xstrndup(p + 1, (size_t)(j - p - 1))));
            p = j + 1;
        } else {
            char d[5];
            memcpy(d, p, (size_t)l);
            d[l] = 0;
            const char *j = strstr(p + l, d);
            if (!j)
                fail("badly delimited text");
            for (const char *q = p + l; q < j;) {
                int m;
                emitb(u8dec(q, &m));
                q += m;
            }
            p = j + l;
        }
    }
}

static void line(const char *L)
{
    for (;;) {                      /* the labels */
        const char *p = L, *q = p;
        if (ISDIGIT(*q)) {
            while (ISDIGIT(*q))
                q++;
            if (*q != '$')
                break;
            q++;
        } else if (NAME_START((unsigned char)*q)) {
            q++;
            while (NAME_CHAR((unsigned char)*q))
                q++;
        } else
            break;
        const char *r = skip_space(q);
        if (*r != ':')
            break;
        r = skip_space(r + 1);
        char *name = xstrndup(p, (size_t)(q - p));
        if (ISDIGIT(name[0])) {     /* local: valid up to the next normal label */
            char *key = fmt("%s@%s%d", name, scope, block);
            if (map_find(&seen, key) >= 0)
                fail("local label defined twice in this block: %s", name);
            map_put(&seen, key, 0);
            loc_set(key, pc, objmode ? cursect : SEG_ABS);
        } else {
            char *u = symkey(name);
            if (map_find(&labels, u) >= 0)
                fail("label defined twice: %s", name);
            map_put(&labels, u, 0);
            map_put(&all_labels, u, 0);
            block++;
            sym_set(u, pc, objmode ? cursect : SEG_ABS);
        }
        L = r;
    }
    if (!*L)
        return;
    if (L[0] == '.') {              /* .= expression */
        const char *r = skip_space(L + 1);
        if (*r == '=' && *skip_space(r + 1)) {
            uint16_t v = expr(skip_space(r + 1));
            if (objmode && last_seg != cursect && final_)
                fail("in a section, . takes an address of the same section (. = .+n)");
            pc = v;
            high_water();
            return;
        }
    }
    if (NAME_START((unsigned char)L[0])) {       /* name = expression */
        const char *q = L + 1;
        while (NAME_CHAR((unsigned char)*q))
            q++;
        const char *r = skip_space(q);
        if (*r == '=' && *skip_space(r + 1)) {
            char *name = xstrndup(L, (size_t)(q - L)), *u = symkey(name);
            if (map_find(&all_labels, u) >= 0)  /* (case does not count, but after .case) */
                fail("assignment to a label: %s", name);
            uint16_t v = expr(skip_space(r + 1));
            sym_set(u, v, last_seg);
            return;
        }
    }
    const char *rest;
    char *op = upper(split1(L, &rest));
    if (map_find(&macros, op) >= 0) {
        call(op, rest);
        return;
    }
    if (objmode && section_directive(op, rest))
        return;
    if (!strcmp(op, ".ASCII") || !strcmp(op, ".ASCIZ")) {
        text(rest);
        if (!strcmp(op, ".ASCIZ"))
            emitb(0);
        return;
    }
    if (!strcmp(op, ".IIF")) {
        immediate_if(rest);
        return;
    }
    if (!strcmp(op, ".INCLUDE"))    /* (expand() has put its lines after this one) */
        return;
    if (!strcmp(op, ".ERROR")) {    /* (as in MACRO-11; usually under .if or .iif) */
        if (final_)
            fail("%s", strip(fmt(".error %s", rest)));
        return;
    }
    char **args = NULL;
    int nargs = *rest ? split_commas(rest, &args) : 0;
    if (!strcmp(op, ".END")) {
        ended = 1;
        if (nargs && *strip(args[0])) {
            entry = expr(args[0]);
            entry_seg = last_seg;
            has_entry = 1;
        }
        return;
    }
    if (!strcmp(op, ".BYTE")) {
        for (int k = 0; k < nargs; k++)
            emitb(nexpr(args[k]));
        return;
    }
    if (!strcmp(op, ".BLKB")) {
        uint16_t n = nexpr(arg(args, nargs, 0));
        if (in_bss()) {
            grown(pc + n);
            pc = (uint16_t)(pc + n);
            return;
        }
        for (unsigned k = 0; k < n; k++)
            emitb(0);
        return;
    }
    if (!strcmp(op, ".WORD")) {
        for (int k = 0; k < nargs; k++) {
            uint16_t v = expr(args[k]);
            emitw(v, last_seg);
        }
    } else if (!strcmp(op, ".BLKW")) {
        uint16_t n = nexpr(arg(args, nargs, 0));
        if (in_bss()) {
            if (pc & 1)
                fail("word at odd address %06o", pc);
            grown(pc + 2 * n);
            pc = (uint16_t)(pc + 2 * n);
            return;
        }
        for (unsigned k = 0; k < n; k++)
            emit(0);
    } else if (!strcmp(op, ".EVEN")) {
        pc = (uint16_t)((pc + 1) & 0xFFFE);
        high_water();
    } else
        instr(op, args, nargs);
}

static void process(lines_t *L)
{
    volatile int i = 0;
    while (i < L->n && !ended) {
        const char *where = L->v[i].where, *raw = L->v[i].raw;
        i++;
        jmp_buf here, *volatile saved = jb;
        jb = &here;
        int r = setjmp(here);
        if (r == 0) {
            char *text_ = strip(strip_comment(raw));
            const char *rest;
            char *w0 = split1(text_, &rest);
            char *word = lower(w0 ? w0 : "");
            if (!strcmp(word, ".if") || !strcmp(word, ".iff") || !strcmp(word, ".ift") ||
                !strcmp(word, ".iftf") || !strcmp(word, ".endc")) {
                record(where, raw, 0);
                conditional(word, rest);
            } else if (!active())
                record(where, raw, 1);
            else if (!strcmp(word, ".macro") || !strcmp(word, ".rept") || !strcmp(word, ".irp") ||
                     !strcmp(word, ".irpc")) {
                record(where, raw, 0);
                int mac = !strcmp(word, ".macro");
                lines_t *body = xmalloc(sizeof *body);
                memset(body, 0, sizeof *body);
                i = collect(L, i, !mac, mac ? ".endm" : ".endr", body);
                if (mac)
                    define(rest, body);
                else
                    repeat(word, rest, body);
            } else if (!strcmp(word, ".mexit")) {
                record(where, raw, 0);
                if (!depth_)
                    fail(".mexit outside a macro");
                jb = saved;
                longjmp(*saved, J_MEXIT);
            } else if (!strcmp(word, ".endm") || !strcmp(word, ".endr"))
                fail("%s without its opening", word);
            else {
                record(where, raw, 0);
                line(text_);
            }
        } else if (r == J_ERR) {
            if (final_)
                add_error(fmt("%s: %s: %s", where, errtext, strip(raw)));
        } else {                    /* (only from the .mexit line itself) */
            jb = saved;
            longjmp(*saved, r);
        }
        jb = saved;
    }
}

/* ---- the source and its .include files */
static int is_file(const char *p)
{
    struct stat st;
    return stat(p, &st) == 0 && (st.st_mode & S_IFMT) == S_IFREG;
}

static int is_sep(char c)
{
#ifdef _WIN32
    return c == '/' || c == '\\';
#else
    return c == '/';
#endif
}

static int is_abs(const char *p)
{
#ifdef _WIN32
    return is_sep(p[0]) || (p[0] && p[1] == ':');
#else
    return p[0] == '/';
#endif
}

static char *dir_of(const char *path)
{
    size_t n = strlen(path);
    while (n > 0 && !is_sep(path[n - 1]))
        n--;
    if (n == 0)
        return xstrdup(".");
    return xstrndup(path, n);
}

static const char *base_of(const char *path)
{
    const char *b = path;
    for (const char *p = path; *p; p++)
        if (is_sep(*p))
            b = p + 1;
    return b;
}

static char *join(const char *d, const char *rel)
{
    if (is_abs(rel))
        return xstrdup(rel);
    size_t n = strlen(d);
    return n && is_sep(d[n - 1]) ? fmt("%s%s", d, rel) : fmt("%s/%s", d, rel);
}

static char *read_file(const char *path, FILE *f)
{
    FILE *g = f ? f : fopen(path, "rb");
    if (!g)
        return NULL;
    sb_t b = { 0 };
    char buf[65536];
    size_t n;
    while ((n = fread(buf, 1, sizeof buf, g)) > 0)
        sb_putn(&b, buf, n);
    if (!f)
        fclose(g);
    return sb_take(&b);
}

/* Python's str.splitlines() (after the universal newlines of open()) */
static int splitlines(const char *t, char ***out)
{
    char **v = NULL;
    int n = 0, cap = 0;
    const char *b = t, *p = t;
    while (*p) {
        int sep = 0;
        unsigned char c = (unsigned char)*p;
        if (c == '\r')
            sep = p[1] == '\n' ? 2 : 1;
        else if (c == '\n' || c == 0x0B || c == 0x0C || (c >= 0x1C && c <= 0x1E))
            sep = 1;
        else if (c == 0xC2 && (unsigned char)p[1] == 0x85)
            sep = 2;
        else if (c == 0xE2 && (unsigned char)p[1] == 0x80 &&
                 ((unsigned char)p[2] == 0xA8 || (unsigned char)p[2] == 0xA9))
            sep = 3;
        if (sep) {
            GROW(v, n, cap);
            v[n++] = xstrndup(b, (size_t)(p - b));
            p += sep;
            b = p;
        } else
            p++;
    }
    if (p > b) {
        GROW(v, n, cap);
        v[n++] = xstrndup(b, (size_t)(p - b));
    }
    *out = v;
    return n;
}

/* An error before the passes (the .include files): the message, and the end */
static char *early_error;

/* .include "file": the name, or NULL */
static char *include_name(const char *raw)
{
    char *s = strip(strip_comment(raw));
    if (!ci_prefix(s, ".include"))
        return NULL;
    const char *p = s + 8;
    int l;
    if (!space_at(p, &l))
        return NULL;
    p = skip_space(p);
    if (!*p)
        return NULL;
    u8dec(p, &l);                   /* the delimiter */
    size_t n = strlen(p);
    if (n < (size_t)(2 * l + 1) || memcmp(p, p + n - (size_t)l, (size_t)l))
        return NULL;
    return xstrndup(p + l, n - 2 * (size_t)l);
}

static int expand(lines_t *out, const char *text_, const char *path, int depth)
{
    char *here = path ? dir_of(path) : xstrdup(".");
    const char *name = path ? base_of(path) : NULL;
    char **v;
    int n = splitlines(text_, &v);
    for (int k = 0; k < n; k++) {
        char *where = name ? fmt("%s:%d", name, k + 1) : fmt("line %d", k + 1);
        char *inc = include_name(v[k]);
        if (!inc) {
            lines_add(out, where, v[k]);
            continue;
        }
        if (depth > 8) {
            early_error = fmt("%s: .include nested too deeply", where);
            return -1;
        }
        char *f = NULL;
        for (int d = -1; d < nincdirs; d++) {
            char *c = join(d < 0 ? here : incdirs[d], inc);
            if (is_file(c)) {
                f = c;
                break;
            }
        }
        if (!f) {
            early_error = fmt("%s: cannot find %s", where, inc);
            return -1;
        }
        lines_add(out, where, v[k]);
        char *t = read_file(f, NULL);
        if (!t) {
            early_error = fmt("%s: cannot read %s", where, f);
            return -1;
        }
        if (expand(out, t, f, depth + 1))
            return -1;
    }
    return 0;
}

static void one_pass(lines_t *L, int fin)
{
    final_ = fin;
    pc = 0;
    memset(abs_mem, 0, sizeof abs_mem);
    memset(abs_written, 0, sizeof abs_written);
    mem = abs_mem;
    written = abs_written;
    cursect = SEG_ABS;
    for (int i = 0; i < nsects; i++) {
        sects[i].pc = 0;
        sects[i].hw = 0;
        memset(sects[i].mem, 0, 65536);
        memset(sects[i].written, 0, 65536);
    }
    if (objmode)                    /* (an object starts in .text) */
        switch_section("text", SECT_CODE);
    nrelocs = 0;
    pending_rel = 0;
    entry_seg = SEG_ABS;
    has_entry = 0;
    ended = 0;
    scope = "";
    block = 0;
    nexp = 0;
    map_clear(&seen);
    map_clear(&labels);
    map_clear(&macros);
    casemode = 0;
    ncond = 0;
    jcount = 0;
    changed = 0;
    depth_ = 0;
    nerrors = 0;
    nlst = 0;
    cur = -1;
    jmp_buf top;
    jb = &top;
    if (setjmp(top) == 0)
        process(L);
    if (ncond && fin)
        add_error(fmt(".if without .endc (%d)", ncond));
    passes_done++;
}

/* The state after a pass, to know when the sizes have settled */
typedef struct {
    int nsym, nloc;
    int *sym, *loc;
} snap_t;

static snap_t snapshot(void)
{
    snap_t s = { sym.n, locals_.n, NULL, NULL };   /* (values and segments) */
    s.sym = xmalloc((size_t)(2 * sym.n + 1) * sizeof *s.sym);
    s.loc = xmalloc((size_t)(2 * locals_.n + 1) * sizeof *s.loc);
    for (int i = 0; i < sym.n; i++) {
        s.sym[2 * i] = sym.val[i];
        s.sym[2 * i + 1] = symseg[i];
    }
    for (int i = 0; i < locals_.n; i++) {
        s.loc[2 * i] = locals_.val[i];
        s.loc[2 * i + 1] = locseg[i];
    }
    return s;
}

static int snap_eq(const snap_t *a, const snap_t *b)
{
    return a->nsym == b->nsym && a->nloc == b->nloc &&
           !memcmp(a->sym, b->sym, (size_t)(2 * a->nsym) * sizeof *a->sym) &&
           !memcmp(a->loc, b->loc, (size_t)(2 * a->nloc) * sizeof *a->loc);
}

/* An object source: one that uses .text, .data, .bss, .psect or .globl anywhere */
static int is_object(const lines_t *L)
{
    static const char *const DIRS[] = { ".TEXT", ".DATA", ".BSS", ".PSECT", ".GLOBL", ".WEAK", NULL };
    for (int i = 0; i < L->n; i++) {
        const char *p = skip_space(strip_comment(L->v[i].raw)), *q;
        while ((q = label_at(p)) != NULL)
            p = q;
        const char *rest;
        char *w = split1(p, &rest);
        if (!w)
            continue;
        char *u = upper(w);
        for (int k = 0; DIRS[k]; k++)
            if (!strcmp(u, DIRS[k]))
                return 1;
    }
    return 0;
}

/* Assembles; returns the message of the errors, or NULL */
static char *assemble(const char *text_, const char *path)
{
    lines_t L = { 0 };
    if (expand(&L, text_, path, 0))
        return early_error;
    objmode = is_object(&L);
    snap_t prev = { -1, -1, NULL, NULL };
    int settled = 0;
    for (int k = 0; k < MAX_PASSES; k++) {
        one_pass(&L, 0);
        snap_t now = snapshot();
        if (!changed && snap_eq(&now, &prev)) {
            settled = 1;
            break;
        }
        free(prev.sym);
        free(prev.loc);
        prev = now;
    }
    if (!settled)
        return xstrdup("the sizes do not settle (a symbol that depends on itself?)");
    one_pass(&L, 1);
    if (!nerrors)
        return NULL;
    sb_t m = { 0 };
    for (int k = 0; k < nerrors && k < MAX_ERRORS; k++) {
        if (k)
            sb_putc(&m, '\n');
        sb_puts(&m, errors[k]);
    }
    if (nerrors > MAX_ERRORS)
        sb_printf(&m, "\n... and %d more", nerrors - MAX_ERRORS);
    return sb_take(&m);
}

/* ------------------------------------------------------------------ the listing */
static void pad(sb_t *b, const char *s, int width)
{
    sb_puts(b, s);
    for (int n = ulen(s); n < width; n++)
        sb_putc(b, ' ');
}

static char *expandtabs(const char *s)
{
    sb_t b = { 0 };
    int col = 0, l;
    sb_puts(&b, "");
    for (const char *p = s; *p; p += l) {
        u8dec(p, &l);
        if (*p == '\t') {
            int n = 8 - col % 8;
            for (int k = 0; k < n; k++)
                sb_putc(&b, ' ');
            col += n;
        } else {
            sb_putn(&b, p, (size_t)l);
            col = (*p == '\n' || *p == '\r') ? 0 : col + 1;
        }
    }
    return sb_take(&b);
}

static void item(char *buf, const code_t *c)
{
    if (c->kind == 'w')
        sprintf(buf, "%06o (%04X)%s", c->v, c->v, c->rel ? "'" : "");
    else
        sprintf(buf, "   %03o (%02X)", c->v, c->v);
}

static int by_name(const void *a, const void *b)
{
    return strcmp(sym.key[*(const int *)a], sym.key[*(const int *)b]);
}

static char *listing(void)
{
    sb_t out = { 0 };
    char it[32];
    sb_puts(&out, "");
    for (int i = 0; i < nlst; i++) {
        const lst_t *e = &lst[i];
        char *raw = expandtabs(rstrip(e->raw));
        char mark = e->skipped ? '-' : (e->depth ? '+' : ' ');
        sb_t first = { 0 };
        sb_puts(&first, "");
        for (int k = 0; k < e->ncode && k < 3; k++) {
            item(it, &e->code[k]);
            if (k)
                sb_puts(&first, "  ");
            sb_puts(&first, it);
        }
        if (e->ncode)
            sb_printf(&out, "%06o (%04X)  ", e->code[0].adr, e->code[0].adr);
        else
            sb_puts(&out, "             " "  ");
        pad(&out, first.s, 44);
        sb_printf(&out, "%c ", mark);
        pad(&out, e->where, 16);
        sb_printf(&out, " %s\n", raw);
        int nrest = e->ncode > 3 ? e->ncode - 3 : 0, tail = 0;
        if (nrest > 6) {            /* .blkb, long texts: the start */
            nrest = 3;
            tail = 1;
        }
        for (int j = 0; j < nrest; j += 3) {
            const code_t *c = &e->code[3 + j];
            sb_printf(&out, "%06o (%04X)  ", c->adr, c->adr);
            for (int k = j; k < j + 3 && k < nrest; k++) {
                item(it, &e->code[3 + k]);
                if (k > j)
                    sb_puts(&out, "  ");
                sb_puts(&out, it);
            }
            sb_putc(&out, '\n');
        }
        if (tail)
            sb_printf(&out, "               ... %d more\n", e->ncode - 6);
    }
    sb_puts(&out, "\nSymbols\n");
    int *ord = xmalloc((size_t)(sym.n + 1) * sizeof *ord);
    for (int i = 0; i < sym.n; i++)
        ord[i] = i;
    qsort(ord, (size_t)sym.n, sizeof *ord, by_name);
    for (int i = 0; i < sym.n; i++) {
        char *name = sym.key[ord[i]];
        int v = sym.val[ord[i]];
        sb_puts(&out, "  ");
        pad(&out, name, 20);
        sb_printf(&out, "%06o (%04X)", v, v);
        if (objmode) {              /* its section, and whether it is global */
            int seg = symseg[ord[i]];
            sb_printf(&out, "  %s%s", seg == SEG_ABS ? "abs" : sects[seg].name,
                      map_find(&globls, name) >= 0 ? " global" : "");
        }
        sb_putc(&out, '\n');
    }
    if (objmode) {
        int first = 1;
        for (int i = 0; i < globls.n; i++)
            if (map_find(&sym, globls.key[i]) < 0) {
                if (first)
                    sb_puts(&out, "\nExternal\n");
                first = 0;
                sb_printf(&out, "  %s\n", globls.key[i]);
            }
        sb_puts(&out, "\nSections\n");
        for (int i = 0; i < nsects; i++)
            sb_printf(&out, "  %-20s%06o (%04X) bytes, %s\n", sects[i].name, sects[i].hw,
                      sects[i].hw, (sects[i].flags & SECT_BSS) ? "bss" :
                      (sects[i].flags & SECT_CODE) ? "code" : "data");
    }
    return sb_take(&out);
}

/* ------------------------------------------------------------------ the object file */
static void put16(sb_t *b, unsigned v)
{
    char c[2] = { (char)(v & 0xFF), (char)((v >> 8) & 0xFF) };
    sb_putn(b, c, 2);
}

static void put32(sb_t *b, unsigned long v)
{
    put16(b, (unsigned)(v & 0xFFFF));
    put16(b, (unsigned)((v >> 16) & 0xFFFF));
}

/* The .o (obj.h); returns 0, or -1 with a message on stderr */
static int write_object(const char *path)
{
    sb_t str = { 0 };
    sb_putc(&str, 0);               /* (offset 0: no name) */
    int *ext = xmalloc((size_t)(globls.n + 1) * sizeof *ext);   /* external -> its symbol */
    int nsym = sym.n;
    for (int i = 0; i < globls.n; i++)
        ext[i] = map_find(&sym, globls.key[i]) >= 0 ? -1 : nsym++;
    if (has_entry && entry_seg >= SEG_EXT) {
        fprintf(stderr, "as11: .end: the entry must be in this source\n");
        return -1;
    }
    sb_t secs = { 0 }, syms = { 0 }, rels = { 0 }, data = { 0 };
    unsigned long head = 32, base = head + 16ul * (unsigned)nsects + 12ul * (unsigned)nsym +
                                    8ul * (unsigned)nrelocs;
    /* the strings first (their size fixes where the data starts) */
    unsigned long *sname = xmalloc((size_t)(nsects + 1) * sizeof *sname);
    unsigned long *yname = xmalloc((size_t)(nsym + 1) * sizeof *yname);
    for (int i = 0; i < nsects; i++) {
        sname[i] = str.n;
        sb_putn(&str, sects[i].name, strlen(sects[i].name) + 1);
    }
    for (int i = 0; i < sym.n; i++) {
        yname[i] = str.n;
        sb_putn(&str, sym.key[i], strlen(sym.key[i]) + 1);
    }
    for (int i = 0; i < globls.n; i++)
        if (ext[i] >= 0) {
            yname[ext[i]] = str.n;
            sb_putn(&str, globls.key[i], strlen(globls.key[i]) + 1);
        }
    unsigned long at = base + str.n;
    for (int i = 0; i < nsects; i++) {
        int bss = sects[i].flags & SECT_BSS;
        if (sects[i].hw > 0xFFFF) {
            fprintf(stderr, "as11: section %s: more than 177777 bytes\n", sects[i].name);
            return -1;
        }
        put32(&secs, sname[i]);
        put16(&secs, (unsigned)sects[i].hw);
        put16(&secs, 2);
        put16(&secs, (unsigned)sects[i].flags);
        put16(&secs, 0);
        put32(&secs, bss ? 0 : at);
        if (!bss) {
            sb_putn(&data, (const char *)sects[i].mem, (size_t)sects[i].hw);
            at += (unsigned long)sects[i].hw;
        }
    }
    for (int i = 0; i < sym.n; i++) {
        int seg = symseg[i], global = map_find(&globls, sym.key[i]) >= 0;
        if (seg >= SEG_EXT && global) {     /* (x = ext+2: a local name for it only) */
            fprintf(stderr, "as11: %s: a global is defined here (a label or a value), "
                            "or external\n", sym.key[i]);
            return -1;
        }
        put32(&syms, yname[i]);
        put16(&syms, seg == SEG_ABS ? OBJ_ABS : seg >= SEG_EXT ? OBJ_NONE : (unsigned)seg);
        put16(&syms, (unsigned)sym.val[i]);
        put16(&syms, !global ? 0 : SYM_GLOBAL | (map_find(&weaks, sym.key[i]) >= 0 ? SYM_WEAK : 0));
        put16(&syms, 0);
    }
    for (int i = 0; i < globls.n; i++)
        if (ext[i] >= 0) {
            put32(&syms, yname[ext[i]]);
            put16(&syms, OBJ_NONE);
            put16(&syms, 0);
            put16(&syms, SYM_GLOBAL | (map_find(&weaks, globls.key[i]) >= 0 ? SYM_WEAK : 0));
            put16(&syms, 0);
        }
    for (int i = 0; i < nrelocs; i++) {
        const reloc_t *r = &relocs[i];
        unsigned kind = (unsigned)r->kind, target = 0;
        if (r->seg == SEG_ABS)
            kind |= REL_NOTARG;
        else if (r->seg < SEG_EXT) {
            kind |= REL_SECT;
            target = (unsigned)r->seg;
        } else
            target = (unsigned)ext[r->seg - SEG_EXT];
        put16(&rels, (unsigned)r->sect);
        put16(&rels, r->offset);
        put16(&rels, kind);
        put16(&rels, target);
    }
    sb_t f = { 0 };
    sb_putn(&f, OBJ_MAGIC, 4);
    put16(&f, OBJ_VERSION);
    put16(&f, 0);
    put16(&f, (unsigned)nsects);
    put16(&f, (unsigned)nsym);
    put16(&f, (unsigned)nrelocs);
    put16(&f, !has_entry ? OBJ_NONE : entry_seg == SEG_ABS ? OBJ_ABS : (unsigned)entry_seg);
    put16(&f, entry);
    put16(&f, 0);
    put32(&f, str.n);
    put32(&f, 0);
    put32(&f, 0);
    if (secs.n)
        sb_putn(&f, secs.s, secs.n);
    if (syms.n)
        sb_putn(&f, syms.s, syms.n);
    if (rels.n)
        sb_putn(&f, rels.s, rels.n);
    sb_putn(&f, str.s, str.n);
    if (data.n)
        sb_putn(&f, data.s, data.n);
    FILE *o = fopen(path, "wb");
    if (!o || fwrite(f.s, 1, f.n, o) != f.n || fclose(o)) {
        fprintf(stderr, "as11: %s: cannot write\n", path);
        return -1;
    }
    return 0;
}

/* ------------------------------------------------------------------ the command line */
static int by_value(const void *a, const void *b)
{
    int x = *(const int *)a, y = *(const int *)b;
    if (sym.val[x] != sym.val[y])
        return sym.val[x] - sym.val[y];
    return strcmp(sym.key[x], sym.key[y]);
}

static NORETURN void usage(void)
{
    fputs("usage: as11 [-I dir]... [-o image.bin [--base ADDR --size N]] [-l listing]\n"
          "            [--sym file] [--name NAME] [--dump] source.s | -\n", stderr);
    exit(2);
}

static int number(const char *s, unsigned long *v)
{
    char *end;
    *v = strtoul(s, &end, 0);
    return *s && !*end;
}

int main(int argc, char **argv)
{
    const char *src = NULL, *out = NULL, *lstf = NULL, *symf = NULL, *name = NULL;
    unsigned long base = 0, size = 0;
    int ranged = 0, dump = 0;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (!strcmp(a, "-I") && i + 1 < argc) {
            GROW(incdirs, nincdirs, cincdirs);
            incdirs[nincdirs++] = argv[++i];
        } else if (!strncmp(a, "-I", 2) && a[2]) {
            GROW(incdirs, nincdirs, cincdirs);
            incdirs[nincdirs++] = (char *)a + 2;
        } else if (!strcmp(a, "-o") && i + 1 < argc)
            out = argv[++i];
        else if (!strcmp(a, "-l") && i + 1 < argc)
            lstf = argv[++i];
        else if (!strcmp(a, "--sym") && i + 1 < argc)
            symf = argv[++i];
        else if (!strcmp(a, "--name") && i + 1 < argc)
            name = argv[++i];
        else if (!strcmp(a, "--base") && i + 1 < argc) {
            if (!number(argv[++i], &base) || base > 0xFFFF)
                usage();
            ranged |= 1;
        } else if (!strcmp(a, "--size") && i + 1 < argc) {
            if (!number(argv[++i], &size) || size > 0x10000)
                usage();
            ranged |= 2;
        } else if (!strcmp(a, "--dump"))
            dump = 1;
        else if ((a[0] == '-' && a[1]) || src)
            usage();
        else
            src = a;
    }
    if (!src || (ranged && ranged != 3) || (ranged && !out))
        usage();
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
    _setmode(_fileno(stderr), _O_BINARY);
#endif
    int is_stdin = !strcmp(src, "-");
    char *t = read_file(src, is_stdin ? stdin : NULL);
    if (!t) {
        fprintf(stderr, "as11: %s: cannot read\n", src);
        return 1;
    }
    const char *path = name ? name : (is_stdin ? NULL : src);
    char *err = assemble(t, path);
    if (err) {
        if (dump)
            fprintf(stderr, "%s\n", err);
        else
            fprintf(stderr, "%s:\n%s\n", path ? path : "-", err);
        return 1;
    }
    if (objmode) {                  /* an object: -o writes the .o */
        if (dump || ranged || (!out && !lstf && !symf)) {
            fprintf(stderr, "as11: %s: an object source (sections, .globl): -o file.o%s\n",
                    path ? path : "-", dump || ranged ? " (not --dump, --base or --size)" : "");
            return 1;
        }
        if (out && write_object(out))
            return 1;
        out = NULL;
    }
    if (dump) {
        sb_t b = { 0 };
        if (has_entry)
            sb_printf(&b, "E %06o\n", entry);
        else
            sb_puts(&b, "E -\n");
        for (int i = 0; i < sym.n; i++)
            sb_printf(&b, "S %s %06o\n", sym.key[i], sym.val[i]);
        for (long a = 0; a < 65536;) {
            if (!written[a]) {
                a++;
                continue;
            }
            sb_printf(&b, "B %06lo ", a);
            for (int k = 0; k < 64 && a < 65536 && written[a]; k++, a++)
                sb_printf(&b, "%02x", mem[a]);
            sb_putc(&b, '\n');
        }
        sb_puts(&b, "L\n");
        sb_puts(&b, listing());
        fwrite(b.s, 1, b.n, stdout);
    }
    if (lstf) {
        FILE *f = fopen(lstf, "w");
        if (!f || fputs(listing(), f) < 0 || fclose(f)) {
            fprintf(stderr, "as11: %s: cannot write\n", lstf);
            return 1;
        }
    }
    if (symf) {
        FILE *f = fopen(symf, "w");
        int *ord = xmalloc((size_t)(sym.n + 1) * sizeof *ord);
        for (int i = 0; i < sym.n; i++)
            ord[i] = i;
        qsort(ord, (size_t)sym.n, sizeof *ord, by_value);
        for (int i = 0; f && i < sym.n; i++)
            fprintf(f, "%s %o\n", sym.key[ord[i]], sym.val[ord[i]]);
        if (!f || fclose(f)) {
            fprintf(stderr, "as11: %s: cannot write\n", symf);
            return 1;
        }
    }
    if (out) {
        long lo = 0, hi = -1;
        if (ranged) {
            lo = (long)base;
            hi = (long)base + (long)size - 1;
            for (long a = 0; a < 65536; a++)
                if (written[a] && (a < lo || a > hi)) {
                    fprintf(stderr, "as11: byte at %06lo outside the image (%06lo-%06lo)\n",
                            a, (unsigned long)lo, (unsigned long)hi);
                    return 1;
                }
        } else {
            for (long a = 0; a < 65536; a++)
                if (written[a]) {
                    if (hi < 0)
                        lo = a & ~1L;
                    hi = a | 1;
                }
        }
        FILE *f = fopen(out, "wb");
        if (!f || (hi >= lo && fwrite(mem + lo, 1, (size_t)(hi - lo + 1), f) != (size_t)(hi - lo + 1)) ||
            fclose(f)) {
            fprintf(stderr, "as11: %s: cannot write\n", out);
            return 1;
        }
    }
    if (!dump && !out && !lstf && !symf && !objmode) {
        for (long a = 0; a < 65536; a += 2)
            if (written[a] || written[a + 1]) {
                unsigned w = mem[a] | (unsigned)mem[a + 1] << 8;
                printf("%06lo (%04lX): %06o (%04X)\n", a, a, w, w);
            }
    }
    if (lstf && !dump && !objmode) {
        long words = 0;
        for (long a = 0; a < 65536; a += 2)
            words += written[a] || written[a + 1];
        printf("%s: %ld words\n", lstf, words);
    }
    return 0;
}

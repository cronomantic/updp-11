/* ld11.c - The linker of the uPDP-11 toolchain (docs/toolchain.md)
 *
 *   ld11 [-o prog.px] [--base ADDR] [--stack ADDR] [--entry NAME] [--needs LIST]
 *        [-M map] [--sym file] [--defsym NAME=VALUE]... file.o... lib.a...
 *        [--bank N file.o...]...
 *   ld11 --bin -o image.bin [--base ADDR] [--size N] ... (an absolute image)
 *
 * It links objects (as11 -o) and the members of libraries (ar11) that define
 * something still undefined, into an executable (.px, obj.h) or a binary image.
 * The sections of the same name are put together, each object's piece on a
 * word, in the order they first appear: the code ones first, then the data,
 * then the BSS (zero-filled: not in the file). Everything is one block from
 * --base (001000 by default; 000400-000777 is the system area); a .px must end
 * below 160000 (page 7 is the I/O page). The relocations are those of obj.h:
 * symbol +- constant, absolute or PC relative.
 *   --entry NAME   the entry (else the .end of the one object that has one, else
 *                  the base)
 *   --stack ADDR   the initial SP of the .px (160000; 120000 with banks)
 *   --bank N       the code of the objects after it goes to bank N (1-48; 0:
 *                  resident again): a program bigger than 56 KB. Each bank is up
 *                  to 8 KB at 140000-157777 (page 6, the window), mapped when one
 *                  of its functions is called; the resident part ends below
 *                  120000, where the stack starts (page 5 is libsys's window
 *                  into the extra memory). Their data and the libraries
 *                  stay resident. A call to a function of a bank from outside it,
 *                  or its address taken (a pointer), goes through a stub the
 *                  linker makes (the registers and the stack as a direct call
 *                  leaves them; on the way back the C flag kept, not N Z V); a
 *                  jump into another bank is an error. Interrupt routines stay
 *                  resident.
 *   --needs LIST   what the program needs, the .px flags: some of eis, gpu,
 *                  audio, map23, separated by commas (none: it runs anywhere;
 *                  the loader refuses it on a machine without them)
 *   --bin          the image as it goes in memory, from the base to the end of
 *                  the data (no BSS); --size N pads it to N bytes (more is an error)
 *   -M FILE        the map: where each piece went, and the globals by address
 *   --sym FILE     every named symbol, "NAME octal" by value (for the debugger)
 *   --defsym NAME=VALUE  the global NAME defined as VALUE: a number, or another
 *                  global (an alias: what refers to NAME gets that one, pulled
 *                  from a library if needed)
 * A weak symbol (.weak) gives way: its definition to another that is not weak
 * (else the first one stays), and a weak reference pulls nothing from a library
 * and may stay undefined (0).
 * The numbers are octal with a leading 0, hex with 0x, else decimal ... or plain
 * octal: 1000, 174000. Errors go to stderr; the exit status is 1 (2: usage).
 */
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "objread.h"

#define MAX_INPUTS 4096

typedef struct {                    /* an output section */
    const char *name;
    int flags;
    long addr, size;
} osec_t;

typedef struct {                    /* a loaded object */
    obj_t *o;
    long *base;                     /* the address of each of its sections */
    int bank;                       /* --bank: where its code goes (0: resident) */
    int *stub;                      /* each symbol's bank call (-1: none) */
} lobj_t;

typedef struct {                    /* a library */
    const char *path;
    uint8_t *b;
    size_t n;
    int nmember, nindex;
    char *loaded;                   /* members already in */
} lib_t;

static lobj_t objs[MAX_INPUTS];
static int nobjs;
static lib_t libs[MAX_INPUTS];
static int nlibs;
static osec_t osecs[256];
static int nosecs;
static int errors;

/* ---- banks: the code of the objects after --bank n goes to bank n, from
   140000 (page 6, the window) up to 157777; the stack starts at 120000 (page 5
   is libsys's window into the extra memory) and the resident part ends below */
#define MAX_BANKS 48                /* (the loader's table, 000600-000737) */
#define BANK_WIN 0140000
#define BANK_TOP 0120000            /* the resident part's end and the stack's start */
#define BANK_DEPTH 64               /* bank calls inside each other */
#define KISAR6 0172354
#define BANK_TABLE 0600             /* the loader's: bank n's KISAR6 value at 0600 + 2(n-1) */
static int cur_bank, nbanks;
static long bank_size[MAX_BANKS + 1];
typedef struct {                    /* a bank call: a stub for a function in a bank */
    int obj, sym;
    long addr;
} stub_t;
static stub_t *stubs;
static int nstubs;
static long bk_call, bk_ret, bk_sp, bk_stack;   /* the bank calls' code and stack */

static void error(const char *f, ...)
{
    va_list a;
    va_start(a, f);
    fputs("ld11: ", stderr);
    vfprintf(stderr, f, a);
    fputc('\n', stderr);
    va_end(a);
    errors++;
}

/* ---- the global symbols */
typedef struct {
    const char *name;
    int obj, sym;                   /* where it is defined (obj -1: not yet) */
    int referenced;                 /* (by a reference that is not weak) */
    int weak;                       /* its definition is weak */
    int alias;                      /* --defsym NAME=other: the other's index */
    long absval;                    /* --defsym NAME=number: the number */
} glob_t;

static glob_t *globs;
static int nglobs, cglobs;

static int glob_find(const char *name)
{
    for (int i = 0; i < nglobs; i++)            /* (a few thousand at most) */
        if (!strcmp(globs[i].name, name))
            return i;
    return -1;
}

static int glob_add(const char *name)
{
    int i = glob_find(name);
    if (i >= 0)
        return i;
    if (nglobs >= cglobs) {
        cglobs = cglobs ? 2 * cglobs : 256;
        globs = realloc(globs, (size_t)cglobs * sizeof *globs);
    }
    globs[nglobs].name = name;
    globs[nglobs].obj = -1;
    globs[nglobs].sym = -1;
    globs[nglobs].referenced = 0;
    globs[nglobs].weak = 0;
    globs[nglobs].alias = -1;
    globs[nglobs].absval = -1;
    return nglobs++;
}

static int defined(int g)
{
    return globs[g].obj >= 0 || globs[g].alias >= 0 || globs[g].absval >= 0;
}

static long sym_value(int k, int i);

/* The final value of a global (-1: undefined) */
static long glob_value(int g)
{
    for (int n = 0; globs[g].alias >= 0; n++) {
        if (n > nglobs)
            return -1;                          /* (a loop of aliases) */
        g = globs[g].alias;
    }
    if (globs[g].absval >= 0)
        return globs[g].absval;
    return globs[g].obj < 0 ? -1 : sym_value(globs[g].obj, globs[g].sym);
}

static void add_object(obj_t *o)
{
    if (nobjs >= MAX_INPUTS) {
        error("too many objects");
        return;
    }
    int k = nobjs++;
    objs[k].o = o;
    objs[k].base = calloc((size_t)o->nsect + 1, sizeof(long));
    objs[k].bank = 0;
    objs[k].stub = malloc(((size_t)o->nsym + 1) * sizeof(int));
    for (int i = 0; i <= o->nsym; i++)
        objs[k].stub[i] = -1;
    char *used = calloc((size_t)o->nsym + 1, 1);   /* the externals a relocation uses */
    for (int r = 0; r < o->nreloc; r++)
        if (!(o->reloc[r].kind & (REL_SECT | REL_NOTARG)))
            used[o->reloc[r].target] = 1;
    for (int i = 0; i < o->nsym; i++) {
        const osym_t *s = &o->sym[i];
        if (!(s->flags & SYM_GLOBAL))
            continue;
        int g = glob_add(s->name);
        int weak = (s->flags & SYM_WEAK) != 0;
        if (s->sect == OBJ_NONE) {
            if (used[i] && !weak)           /* (declared but not used: not needed) */
                globs[g].referenced = 1;
        } else if (globs[g].alias >= 0 || globs[g].absval >= 0)
            error("%s: defined by --defsym and in %s", s->name, o->name);
        else if (globs[g].obj >= 0 && (weak || !globs[g].weak)) {
            if (!weak && !globs[g].weak)
                error("%s: defined in %s and in %s", s->name, objs[globs[g].obj].o->name, o->name);
        } else {                            /* (the first, or one not weak after a weak one) */
            globs[g].obj = k;
            globs[g].sym = i;
            globs[g].weak = weak;
        }
    }
}

/* The members of the libraries that define something undefined, until none */
static void pull_members(void)
{
    char err[512];
    for (int more = 1; more && !errors;) {
        more = 0;
        for (int g = 0; g < nglobs; g++)            /* (an alias wanted: its target too) */
            if (globs[g].referenced && globs[g].alias >= 0)
                globs[globs[g].alias].referenced = 1;
        for (int l = 0; l < nlibs; l++) {
            lib_t *L = &libs[l];
            const uint8_t *b = L->b;
            unsigned long strsize = get32(b + 12);
            unsigned long idx = 16 + 12ul * (unsigned)L->nmember, str = idx + 8ul * (unsigned)L->nindex;
            for (int i = 0; i < L->nindex; i++) {
                const char *name = str_at(b + str, strsize, get32(b + idx + 8ul * (unsigned)i));
                int m = (int)get16(b + idx + 8ul * (unsigned)i + 4);
                int g = name ? glob_find(name) : -1;
                if (g < 0 || defined(g) || !globs[g].referenced || m >= L->nmember ||
                    L->loaded[m])
                    continue;
                unsigned long ent = 16 + 12ul * (unsigned)m;
                const char *mname = str_at(b + str, strsize, get32(b + ent));
                unsigned long off = get32(b + ent + 4), size = get32(b + ent + 8);
                if (!mname || off + size > L->n) {
                    error("%s: a broken library", L->path);
                    return;
                }
                size_t ln = strlen(L->path) + strlen(mname) + 3;
                char *full = malloc(ln);
                snprintf(full, ln, "%s(%s)", L->path, mname);
                obj_t *o = obj_parse(full, b + off, size, err, sizeof err);
                if (!o) {
                    error("%s", err);
                    return;
                }
                L->loaded[m] = 1;
                add_object(o);
                more = 1;
            }
        }
    }
}

/* ---- the layout */
static int osec_find(const char *name, int flags)
{
    for (int i = 0; i < nosecs; i++)
        if (!strcmp(osecs[i].name, name)) {
            if (osecs[i].flags != flags)
                error("section %s: code, data or bss in different objects", name);
            return i;
        }
    if (nosecs >= 256) {
        error("too many sections");
        return 0;
    }
    osecs[nosecs].name = name;
    osecs[nosecs].flags = flags;
    osecs[nosecs].size = 0;
    return nosecs++;
}

static int kind_order(int flags)
{
    return (flags & SECT_CODE) ? 0 : (flags & SECT_BSS) ? 2 : 1;
}

/* The bank of a piece: its object's for code, else 0 (data stay resident) */
static int piece_bank(int k, int i)
{
    return (objs[k].o->sect[i].flags & SECT_CODE) ? objs[k].bank : 0;
}

/* An object of libsys (a member of a libsys.a) or crt0.o: what runs, or is
   touched, while libsys has page 5 on another frame, or by an interrupt then */
static int system_object(const char *name)
{
    const char *p = strstr(name, "libsys.a(");
    if (p && (p == name || p[-1] == '/' || p[-1] == '\\'))
        return 1;
    const char *b = name;
    for (const char *q = name; *q && *q != '('; q++)
        if (*q == '/' || *q == '\\')
            b = q + 1;
    return !strcmp(b, "crt0.o");
}

/* The bank calls' code (from bk_call: __bkcall, __bkret, __bksp), 44 words.
   A stub is "jsr r0,@#__bkcall; .word function, 2 x bank": __bkcall puts the
   return address and the window's frame (KISAR6) on its own stack, the return
   address on the stack becomes __bkret's, maps the bank (the loader's table)
   and goes to the function with every register and the stack as a direct call
   leaves them; __bkret puts back the frame and returns, the C flag kept (only
   mov). 64 calls inside each other at most (else a bpt). */
#define BK_WORDS 44
static void bank_code(uint16_t *w)
{
    const uint16_t sp = (uint16_t)bk_sp, stk = (uint16_t)bk_stack, ret = (uint16_t)bk_ret;
    const uint16_t code[BK_WORDS] = {
        /* __bkcall: R0 -> {function, 2 x bank}; on the stack R0, the return address */
        0010146,                    /* mov r1,-(sp)             */
        0013701, sp,                /* mov @#__bksp,r1          */
        0162701, 4,                 /* sub #4,r1                */
        0020127, stk,               /* cmp r1,#__bkstk          */
        0103001,                    /* bhis .+4                 */
        0000003,                    /* bpt (too deep)           */
        0010137, sp,                /* mov r1,@#__bksp          */
        0016661, 4, 2,              /* mov 4(sp),2(r1)  the return address */
        0013711, KISAR6,            /* mov @#KISAR6,(r1)  the window's frame */
        0012766, ret, 4,            /* mov #__bkret,4(sp)       */
        0016001, 2,                 /* mov 2(r0),r1             */
        0016137, BANK_TABLE - 2, KISAR6,   /* mov 576(r1),@#KISAR6  the bank */
        0011001,                    /* mov (r0),r1  the function */
        0016600, 2,                 /* mov 2(sp),r0             */
        0010166, 2,                 /* mov r1,2(sp)             */
        0012601,                    /* mov (sp)+,r1             */
        0000207,                    /* rts pc  (to the function; SP on __bkret) */
        /* __bkret */
        0010146,                    /* mov r1,-(sp)             */
        0013701, sp,                /* mov @#__bksp,r1          */
        0012137, KISAR6,            /* mov (r1)+,@#KISAR6       */
        0012146,                    /* mov (r1)+,-(sp)          */
        0010137, sp,                /* mov r1,@#__bksp          */
        0016601, 2,                 /* mov 2(sp),r1             */
        0012616,                    /* mov (sp)+,(sp)           */
        0000207,                    /* rts pc                   */
        /* __bksp */
        (uint16_t)(bk_stack + 4 * BANK_DEPTH),
    };
    memcpy(w, code, sizeof code);
}

/* Addresses for every piece: returns the end (one past the last byte), and in
   *data_end the end of what is not BSS. The resident code, then the bank calls
   (if there are banks), the data of every object, the bank calls' stack, the
   BSS; each bank's code from 140000. */
static long layout(long base, long *data_end)
{
    for (int k = 0; k < nobjs; k++)                 /* the sections, by first appearance */
        for (int i = 0; i < objs[k].o->nsect; i++)
            osec_find(objs[k].o->sect[i].name, objs[k].o->sect[i].flags);
    long at = base;
    *data_end = base;
    for (int kind = 0; kind < 3; kind++) {
        if (kind == 2 && nbanks) {                  /* the bank calls' stack: before the BSS
                                                       (crtend's __end, malloc's, stays last) */
            at = (at + 1) & ~1L;
            bk_stack = at;
            at += 4 * BANK_DEPTH;
        }
        for (int s = 0; s < nosecs; s++) {
            if (kind_order(osecs[s].flags) != kind)
                continue;
            at = (at + 1) & ~1L;
            osecs[s].addr = at;
            for (int k = 0; k < nobjs; k++)
                for (int i = 0; i < objs[k].o->nsect; i++) {
                    const osect_t *p = &objs[k].o->sect[i];
                    if (strcmp(p->name, osecs[s].name) || piece_bank(k, i))
                        continue;
                    at = (at + 1) & ~1L;
                    objs[k].base[i] = at;
                    at += p->size;
                }
            osecs[s].size = at - osecs[s].addr;
            if (kind < 2)
                *data_end = at;
        }
        if (kind == 0 && nbanks) {                  /* the bank calls */
            at = (at + 1) & ~1L;
            bk_call = at;
            bk_ret = at + 62;
            bk_sp = at + 2 * (BK_WORDS - 1);
            at += 2 * BK_WORDS;
            for (int i = 0; i < nstubs; i++, at += 8)
                stubs[i].addr = at;
            *data_end = at;
        }
    }
    for (int b = 1; b <= nbanks; b++) {
        long bat = BANK_WIN;
        for (int s = 0; s < nosecs; s++)
            for (int k = 0; k < nobjs; k++)
                for (int i = 0; i < objs[k].o->nsect; i++)
                    if (piece_bank(k, i) == b && !strcmp(objs[k].o->sect[i].name, osecs[s].name)) {
                        bat = (bat + 1) & ~1L;
                        objs[k].base[i] = bat;
                        bat += objs[k].o->sect[i].size;
                    }
        bank_size[b] = bat - BANK_WIN;
    }
    return at;
}

/* ---- the targets of the relocations, for the bank calls */

/* A name that may be a function (not a label of cc11, L.N, or a local one, n$) */
static int fname(const char *s)
{
    return strncmp(s, "L.", 2) && !strchr(s, '$');
}

/* The symbol a relocation of object k reaches, as (*tk, return value), or -1:
   a symbol of another object, of this one, or a section of this one at the
   offset of one of its named symbols (the word: offset + constant, constant 0) */
static int reloc_target(int k, const oreloc_t *x, int *tk)
{
    const obj_t *o = objs[k].o;
    if (x->kind & REL_NOTARG)
        return -1;
    const uint8_t *d = o->sect[x->sect].data;
    long a = d ? d[x->offset] | d[x->offset + 1] << 8 : 0;
    if (x->kind & REL_SECT) {
        int best = -1;
        for (int i = 0; i < o->nsym; i++)
            if (o->sym[i].sect == x->target && o->sym[i].value == a && fname(o->sym[i].name) &&
                (best < 0 || (o->sym[i].flags & SYM_GLOBAL)))
                best = i;
        *tk = k;
        return best;
    }
    if (a)
        return -1;                                  /* (f+2: not a call of f) */
    const osym_t *s = &o->sym[x->target];
    if (s->sect != OBJ_NONE) {
        *tk = k;
        return fname(s->name) ? x->target : -1;
    }
    int g = glob_find(s->name);
    for (int n = 0; g >= 0 && globs[g].alias >= 0 && n <= nglobs; n++)
        g = globs[g].alias;
    if (g < 0 || globs[g].obj < 0)
        return -1;
    *tk = globs[g].obj;
    return globs[g].sym;
}

/* The bank of symbol i of object k (0: resident, or not code) */
static int sym_bank(int k, int i)
{
    unsigned s = objs[k].o->sym[i].sect;
    return s < (unsigned)objs[k].o->nsect ? piece_bank(k, (int)s) : 0;
}

/* The bank of what symbol i of object k names (defined there or elsewhere) */
static int ref_bank(int k, int i)
{
    const osym_t *s = &objs[k].o->sym[i];
    if (s->sect != OBJ_NONE)
        return sym_bank(k, i);
    int g = glob_find(s->name);
    for (int n = 0; g >= 0 && globs[g].alias >= 0 && n <= nglobs; n++)
        g = globs[g].alias;
    return g < 0 || globs[g].obj < 0 ? 0 : sym_bank(globs[g].obj, globs[g].sym);
}

/* The stubs: every function in a bank whose address is taken (an absolute
   relocation) or that is called from outside its bank */
static void find_stubs(void)
{
    for (int k = 0; k < nobjs; k++) {
        const obj_t *o = objs[k].o;
        for (int r = 0; r < o->nreloc; r++) {
            int tk, t = reloc_target(k, &o->reloc[r], &tk);
            if (t < 0 || objs[tk].stub[t] >= 0)
                continue;
            int bt = sym_bank(tk, t);
            if (!bt || ((o->reloc[r].kind & REL_KIND) == REL_PCREL16 &&
                        piece_bank(k, o->reloc[r].sect) == bt))
                continue;
            if (nstubs % 64 == 0)
                stubs = realloc(stubs, (size_t)(nstubs + 64) * sizeof *stubs);
            stubs[nstubs].obj = tk;
            stubs[nstubs].sym = t;
            objs[tk].stub[t] = nstubs++;
        }
    }
}

/* The final value of a symbol of an object (-1: undefined) */
static long sym_value(int k, int i)
{
    const osym_t *s = &objs[k].o->sym[i];
    if (s->sect == OBJ_ABS)
        return s->value;
    if (s->sect != OBJ_NONE)
        return (objs[k].base[s->sect] + s->value) & 0xFFFF;
    int g = glob_find(s->name);
    long v = g < 0 ? -1 : glob_value(g);
    return v < 0 && (s->flags & SYM_WEAK) ? 0 : v;     /* (weak and undefined: 0) */
}

/* ---- output */
static uint8_t image[65536 + 2];
static uint8_t *bank_image[MAX_BANKS + 1];          /* (each from 140000) */

/* Where address p of bank b is in the images */
static uint8_t *at_addr(int b, long p)
{
    return b ? bank_image[b] + (p - BANK_WIN) : image + p;
}

static void relocate_all(void)
{
    for (int b = 1; b <= nbanks; b++)
        bank_image[b] = calloc(8192 + 2, 1);
    for (int k = 0; k < nobjs; k++) {
        const obj_t *o = objs[k].o;
        for (int i = 0; i < o->nsect; i++)          /* the data first */
            if (o->sect[i].data)
                memcpy(at_addr(piece_bank(k, i), objs[k].base[i]), o->sect[i].data,
                       (size_t)o->sect[i].size);
        for (int r = 0; r < o->nreloc; r++) {
            const oreloc_t *x = &o->reloc[r];
            long p = objs[k].base[x->sect] + x->offset, s = 0;
            int bp = piece_bank(k, x->sect), bt = 0, tk = k, t = reloc_target(k, x, &tk);
            int stub = t >= 0 ? objs[tk].stub[t] : -1;
            int pcrel = (x->kind & REL_KIND) == REL_PCREL16;
            uint8_t *w = at_addr(bp, p);
            if (stub >= 0 && !(pcrel && bp == sym_bank(tk, t))) {
                s = stubs[stub].addr;               /* (a bank call: the stub instead) */
                w[0] = w[1] = 0;
            } else if (x->kind & REL_SECT) {
                s = objs[k].base[x->target];
                bt = piece_bank(k, x->target);
            } else if (!(x->kind & REL_NOTARG)) {
                s = sym_value(k, x->target);
                if (s < 0) {
                    error("%s: undefined: %s", o->name, o->sym[x->target].name);
                    continue;
                }
                bt = ref_bank(k, x->target);
            }
            if (bt && pcrel && bt != bp) {
                error("%s: a jump or reference to bank %d from %s", o->name, bt,
                      bp ? "another bank" : "outside it");
                continue;
            }
            if (p & 1) {
                error("%s: a relocation at an odd address", o->name);
                continue;
            }
            long a = w[0] | w[1] << 8, v;
            if ((x->kind & REL_KIND) == REL_ABS16)
                v = s + a;
            else
                v = s + a - (p + 2);
            w[0] = (uint8_t)(v & 0xFF);
            w[1] = (uint8_t)((v >> 8) & 0xFF);
        }
    }
}

static void put16(FILE *f, unsigned v)
{
    fputc((int)(v & 0xFF), f);
    fputc((int)((v >> 8) & 0xFF), f);
}

typedef struct {
    const char *name;
    long value;
    int global;
    int bank;
} out_sym_t;

static int by_value(const void *a, const void *b)
{
    const out_sym_t *x = a, *y = b;
    if (x->bank != y->bank)
        return x->bank < y->bank ? -1 : 1;
    if (x->value != y->value)
        return x->value < y->value ? -1 : 1;
    return strcmp(x->name, y->name);
}

static out_sym_t *all_symbols(int *n, int globals_only)
{
    int cap = 64;
    out_sym_t *v = malloc((size_t)cap * sizeof *v);
    *n = 0;
    for (int k = 0; k < nobjs; k++)
        for (int i = 0; i < objs[k].o->nsym; i++) {
            const osym_t *s = &objs[k].o->sym[i];
            if (s->sect == OBJ_NONE || (globals_only && !(s->flags & SYM_GLOBAL)))
                continue;
            if (*n >= cap)
                v = realloc(v, (size_t)(cap *= 2) * sizeof *v);
            v[*n].name = s->name;
            v[*n].value = sym_value(k, i);
            v[*n].global = s->flags & SYM_GLOBAL;
            v[*n].bank = sym_bank(k, i);
            (*n)++;
        }
    qsort(v, (size_t)*n, sizeof *v, by_value);
    return v;
}

static int write_map(const char *path, long base, long end, long entry)
{
    FILE *f = fopen(path, "w");
    if (!f)
        return -1;
    fprintf(f, "Base %06lo (%04lX), end %06lo (%04lX), entry %06lo (%04lX)\n\nSections\n",
            base, base, end & 0xFFFF, end & 0xFFFF, entry, entry);
    for (int s = 0; s < nosecs; s++) {
        fprintf(f, "  %-16s %06lo (%04lX)  %06lo (%04lX) bytes  %s\n", osecs[s].name,
                osecs[s].addr, osecs[s].addr, osecs[s].size, osecs[s].size,
                (osecs[s].flags & SECT_BSS) ? "bss" :
                (osecs[s].flags & SECT_CODE) ? "code" : "data");
        for (int k = 0; k < nobjs; k++)
            for (int i = 0; i < objs[k].o->nsect; i++)
                if (!strcmp(objs[k].o->sect[i].name, osecs[s].name) && !piece_bank(k, i))
                    fprintf(f, "    %06lo (%04lX)  %06o (%04X)  %s\n", objs[k].base[i],
                            objs[k].base[i], objs[k].o->sect[i].size, objs[k].o->sect[i].size,
                            objs[k].o->name);
    }
    if (nbanks) {
        fprintf(f, "\nBank calls %06lo (%04lX), their stack %06lo (%04lX)\n", bk_call, bk_call,
                bk_stack, bk_stack);
        for (int i = 0; i < nstubs; i++)
            fprintf(f, "  %06lo (%04lX)  %s, bank %d\n", stubs[i].addr, stubs[i].addr,
                    objs[stubs[i].obj].o->sym[stubs[i].sym].name,
                    sym_bank(stubs[i].obj, stubs[i].sym));
    }
    for (int b = 1; b <= nbanks; b++) {
        fprintf(f, "\nBank %d  %06o (%04X) bytes\n", b, (unsigned)bank_size[b], (unsigned)bank_size[b]);
        for (int s = 0; s < nosecs; s++)
            for (int k = 0; k < nobjs; k++)
                for (int i = 0; i < objs[k].o->nsect; i++)
                    if (!strcmp(objs[k].o->sect[i].name, osecs[s].name) && piece_bank(k, i) == b)
                        fprintf(f, "    %06lo (%04lX)  %06o (%04X)  %s %s\n", objs[k].base[i],
                                objs[k].base[i], objs[k].o->sect[i].size,
                                objs[k].o->sect[i].size, osecs[s].name, objs[k].o->name);
    }
    int n;
    out_sym_t *v = all_symbols(&n, 1);
    fputs("\nGlobals\n", f);
    for (int i = 0; i < n; i++)
        if (v[i].bank)
            fprintf(f, "  %06lo (%04lX)  %s  [bank %d]\n", v[i].value, v[i].value, v[i].name,
                    v[i].bank);
        else
            fprintf(f, "  %06lo (%04lX)  %s\n", v[i].value, v[i].value, v[i].name);
    return fclose(f);
}

static int write_syms(const char *path)
{
    FILE *f = fopen(path, "w");
    if (!f)
        return -1;
    int n;
    out_sym_t *v = all_symbols(&n, 0);
    for (int i = 0; i < n; i++)
        fprintf(f, "%s %lo\n", v[i].name, v[i].value);
    return fclose(f);
}

static void usage(void)
{
    fputs("usage: ld11 [-o prog.px] [--base ADDR] [--stack ADDR] [--entry NAME]\n"
          "            [--needs eis,gpu,audio,map23] [-M map] [--sym file]\n"
          "            [--defsym NAME=VALUE]... file.o... lib.a... [--bank N file.o...]...\n"
          "       ld11 --bin -o image.bin [--base ADDR] [--size N] ...\n", stderr);
    exit(2);
}

/* 174000, 0174000 (octal), 0x1F00, 64. (decimal) */
static int number(const char *s, long *v)
{
    char *end;
    size_t n = strlen(s);
    if (n && s[n - 1] == '.')
        *v = strtol(s, &end, 10), end += *end == '.';
    else if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X'))
        *v = strtol(s, &end, 16);
    else
        *v = strtol(s, &end, 8);
    return n && !*end && *v >= 0;
}

/* "eis,gpu" -> PX_EIS | PX_GPU; -1 if a name is not one of them */
static int needs(const char *s)
{
    static const struct {
        const char *name;
        int flag;
    } t[] = {{"eis", PX_EIS}, {"gpu", PX_GPU}, {"audio", PX_AUDIO}, {"map23", PX_MAP23}};
    int flags = 0;
    while (*s) {
        size_t n = strcspn(s, ",");
        int k = 0;
        while (k < 4 && !(strlen(t[k].name) == n && !strncmp(s, t[k].name, n)))
            k++;
        if (k == 4)
            return -1;
        flags |= t[k].flag;
        s += n + (s[n] == ',');
    }
    return flags;
}

int main(int argc, char **argv)
{
    const char *out = "a.px", *map = NULL, *symf = NULL, *entry_name = NULL;
    long base = 01000, stack = -1, size = -1;
    int bin = 0, ninputs = 0, pxflags = 0;
    char err[512];
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        if (!strcmp(a, "-o") && i + 1 < argc)
            out = argv[++i];
        else if (!strcmp(a, "-M") && i + 1 < argc)
            map = argv[++i];
        else if (!strcmp(a, "--sym") && i + 1 < argc)
            symf = argv[++i];
        else if (!strcmp(a, "--entry") && i + 1 < argc)
            entry_name = argv[++i];
        else if (!strcmp(a, "--base") && i + 1 < argc) {
            if (!number(argv[++i], &base) || base > 0xFFFF)
                usage();
        } else if (!strcmp(a, "--stack") && i + 1 < argc) {
            if (!number(argv[++i], &stack) || stack > 0xFFFF)
                usage();
        } else if (!strcmp(a, "--size") && i + 1 < argc) {
            if (!number(argv[++i], &size) || size > 0x10000)
                usage();
        } else if (!strcmp(a, "--needs") && i + 1 < argc) {
            if ((pxflags = needs(argv[++i])) < 0)
                usage();
        } else if (!strcmp(a, "--defsym") && i + 1 < argc) {
            const char *d = argv[++i], *eq = strchr(d, '=');
            if (!eq || eq == d || !eq[1])
                usage();
            size_t n = (size_t)(eq - d);
            char *name = malloc(n + 1);
            memcpy(name, d, n);
            name[n] = 0;
            int g = glob_add(name);
            long v;
            if (defined(g))
                error("%s: defined twice (--defsym)", name);
            else if (number(eq + 1, &v)) {
                if (v > 0xFFFF)
                    usage();
                globs[g].absval = v;
            } else
                globs[g].alias = glob_add(eq + 1);
        } else if (!strcmp(a, "--bank") && i + 1 < argc) {
            long b;
            if (!number(argv[++i], &b) || b > MAX_BANKS)    /* (decimal or octal: 1-7 alike) */
                usage();
            cur_bank = (int)b;
        } else if (!strcmp(a, "--bin"))
            bin = 1;
        else if (a[0] == '-')
            usage();
        else {
            size_t n;
            uint8_t *b = read_all(a, &n);
            ninputs++;
            if (!b) {
                error("%s: cannot read", a);
                continue;
            }
            if (is_library(b, n)) {
                if (cur_bank)
                    error("%s: a library is resident (put it before --bank, or after --bank 0)", a);
                lib_t *L = &libs[nlibs++];
                L->path = a;
                L->b = b;
                L->n = n;
                L->nmember = (int)get16(b + 6);
                L->nindex = (int)get16(b + 8);
                L->loaded = calloc((size_t)L->nmember + 1, 1);
                if (get16(b + 4) != AR_VERSION ||
                    16 + 12ul * (unsigned)L->nmember + 8ul * (unsigned)L->nindex + get32(b + 12) > n)
                    error("%s: a broken library", a);
            } else {
                obj_t *o = obj_parse(a, b, n, err, sizeof err);
                if (!o)
                    error("%s", err);
                else {
                    add_object(o);
                    objs[nobjs - 1].bank = cur_bank;
                }
            }
        }
    }
    if (!ninputs || (size >= 0 && !bin))
        usage();
    if (errors)
        return 1;
    pull_members();
    if (errors)
        return 1;
    for (int g = 0; g < nglobs; g++)
        if (globs[g].referenced && !defined(g)) {
            int who = 0;
            for (int k = 0; k < nobjs; k++)         /* (who wants it) */
                for (int i = 0; i < objs[k].o->nsym; i++)
                    if (objs[k].o->sym[i].sect == OBJ_NONE && !(objs[k].o->sym[i].flags & SYM_WEAK) &&
                        !strcmp(objs[k].o->sym[i].name, globs[g].name)) {
                        error("%s: undefined: %s", objs[k].o->name, globs[g].name);
                        who = 1;
                        break;
                    }
            if (!who)
                error("undefined: %s (by --defsym)", globs[g].name);
        }
    if (errors)
        return 1;
    for (int k = 0; k < nobjs; k++)                 /* the banks: 1, 2... each with code */
        for (int i = 0; i < objs[k].o->nsect; i++)
            if (piece_bank(k, i) > nbanks && objs[k].o->sect[i].size)
                nbanks = piece_bank(k, i);
    for (int b = 1; b <= nbanks; b++) {
        int any = 0;
        for (int k = 0; k < nobjs; k++)
            for (int i = 0; i < objs[k].o->nsect; i++)
                any |= piece_bank(k, i) == b && objs[k].o->sect[i].size;
        if (!any)
            error("bank %d has no code (the banks go 1, 2, 3... without a gap)", b);
    }
    if (nbanks && bin)
        error("--bin: no banks in an image");
    if (stack < 0)
        stack = nbanks ? BANK_TOP : 0160000;
    else if (nbanks && stack > BANK_TOP)
        error("--stack %06lo: with banks it is at most 120000 (pages 5 and 6 are libsys's and "
              "the banks' windows)", stack);
    if (errors)
        return 1;
    if (nbanks)
        find_stubs();
    long data_end, end = layout(base, &data_end);
    if (errors)
        return 1;
    for (int b = 1; b <= nbanks; b++)
        if (bank_size[b] > 8192)
            error("bank %d: %ld bytes (8192 at most)", b, bank_size[b]);
    if (nbanks && end > BANK_TOP) {
        error("the resident part goes past 117777 (pages 5 and 6 are libsys's and the banks' "
              "windows): it ends at %06lo", end);
        return 1;
    }
    if (!bin && !nbanks)                            /* libsys and crt0 below page 5 */
        for (int k = 0; k < nobjs; k++) {
            if (!system_object(objs[k].o->name))
                continue;
            for (int i = 0; i < objs[k].o->nsect; i++) {
                long a = objs[k].base[i], n = objs[k].o->sect[i].size;
                if (n && a + n > BANK_TOP) {
                    error("%s: at %06lo-%06lo, past 117777: page 5 is libsys's window into the "
                          "extra memory, so libsys and crt0 must end below it; put some of the "
                          "program's code in banks (--bank)", objs[k].o->name, a, a + n - 1);
                    return 1;
                }
            }
        }
    if (end > 0x10000) {
        error("the program goes past 177777 (from %06lo, %ld bytes)", base, end - base);
        return 1;
    }
    if (!bin && end > 0160000) {
        error("the program goes past 157777 (page 7 is the I/O page): it ends at %06lo", end);
        return 1;
    }
    if (bin && size >= 0 && data_end - base > size) {
        error("the image (%ld bytes) is bigger than --size %ld", data_end - base, size);
        return 1;
    }
    relocate_all();
    if (nbanks) {
        uint16_t w[BK_WORDS];
        bank_code(w);
        for (int i = 0; i < BK_WORDS; i++) {
            image[bk_call + 2 * i] = (uint8_t)(w[i] & 0xFF);
            image[bk_call + 2 * i + 1] = (uint8_t)(w[i] >> 8);
        }
        for (int i = 0; i < nstubs; i++) {          /* jsr r0,@#__bkcall; .word f, 2 x bank */
            long f = sym_value(stubs[i].obj, stubs[i].sym);
            uint16_t sw[4] = {0004037, (uint16_t)bk_call, (uint16_t)f,
                              (uint16_t)(2 * sym_bank(stubs[i].obj, stubs[i].sym))};
            for (int j = 0; j < 4; j++) {
                image[stubs[i].addr + 2 * j] = (uint8_t)(sw[j] & 0xFF);
                image[stubs[i].addr + 2 * j + 1] = (uint8_t)(sw[j] >> 8);
            }
        }
    }
    if (errors)
        return 1;
    /* the entry */
    long entry = base;
    int nentry = 0;
    for (int k = 0; k < nobjs; k++) {
        const obj_t *o = objs[k].o;
        if (o->entry_sect == OBJ_NONE)
            continue;
        entry = o->entry_sect == OBJ_ABS ? o->entry : (objs[k].base[o->entry_sect] + o->entry) & 0xFFFF;
        if (o->entry_sect != OBJ_ABS && piece_bank(k, o->entry_sect) && !entry_name)
            error("%s: the entry is in bank %d (it must be resident)", o->name,
                  piece_bank(k, o->entry_sect));
        if (nentry++ && !entry_name)
            error("%s: another .end with an entry (only one object can have it)", o->name);
    }
    if (entry_name) {
        int g = glob_find(entry_name);
        if (g < 0 || (entry = glob_value(g)) < 0) {
            error("--entry %s: no such global", entry_name);
            return 1;
        }
        for (int n = 0; globs[g].alias >= 0 && n <= nglobs; n++)
            g = globs[g].alias;
        if (globs[g].obj >= 0 && sym_bank(globs[g].obj, globs[g].sym))
            error("--entry %s: in bank %d (it must be resident)", entry_name,
                  sym_bank(globs[g].obj, globs[g].sym));
    }
    if (errors)
        return 1;
    FILE *f = fopen(out, "wb");
    if (!f) {
        error("%s: cannot write", out);
        return 1;
    }
    if (bin) {
        long n = size >= 0 ? size : data_end - base;
        fwrite(image + base, 1, (size_t)(data_end - base), f);
        for (long k = data_end - base; k < n; k++)
            fputc(0, f);
    } else {
        long fsize = data_end - base, msize = end - base;
        unsigned sum = 0;
        for (long a = base; a < data_end; a += 2)
            sum += image[a] | (a + 1 < data_end ? image[a + 1] << 8 : 0);
        for (int b = 1; b <= nbanks; b++)
            for (long a = 0; a < bank_size[b]; a += 2)
                sum += bank_image[b][a] | (a + 1 < bank_size[b] ? bank_image[b][a + 1] << 8 : 0);
        fwrite(PX_MAGIC, 1, 4, f);
        put16(f, PX_VERSION);
        put16(f, (unsigned)pxflags);                /* flags: what it needs */
        put16(f, (unsigned)entry);
        put16(f, (unsigned)stack);
        put16(f, (unsigned)(1 + nbanks));
        put16(f, sum & 0xFFFF);
        unsigned long off = 16 + 12ul * (unsigned)(1 + nbanks);
        put16(f, (unsigned)base);                   /* one resident segment */
        put16(f, (unsigned)fsize);
        put16(f, (unsigned)msize);
        put16(f, 0);
        put16(f, (unsigned)(off & 0xFFFF));
        put16(f, (unsigned)(off >> 16));
        off += (unsigned long)fsize;
        for (int b = 1; b <= nbanks; b++) {         /* then one segment a bank */
            put16(f, BANK_WIN);
            put16(f, (unsigned)bank_size[b]);
            put16(f, (unsigned)bank_size[b]);
            put16(f, (unsigned)b);
            put16(f, (unsigned)(off & 0xFFFF));
            put16(f, (unsigned)(off >> 16));
            off += (unsigned long)bank_size[b];
        }
        fwrite(image + base, 1, (size_t)fsize, f);
        for (int b = 1; b <= nbanks; b++)
            fwrite(bank_image[b], 1, (size_t)bank_size[b], f);
    }
    if (fclose(f)) {
        error("%s: cannot write", out);
        return 1;
    }
    if (map && write_map(map, base, end, entry))
        error("%s: cannot write", map);
    if (symf && write_syms(symf))
        error("%s: cannot write", symf);
    return errors ? 1 : 0;
}

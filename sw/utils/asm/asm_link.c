/* asm_link.c - Asm: the linker (asm.h), with the results of ld11
 *
 * The sizes of the program's sections are settled, and the externals it uses are
 * known. The modules of LIBSYS.A (docs/toolchain.md section 5: a library, in its
 * region) that define them are taken, and those that these need, in ld11's
 * order; everything gets its place from 001000, the code first, then the data
 * and the .bss, the program's piece of each before the modules'; and the modules
 * are copied there and their words changed. The program itself is written by the
 * last pass, which knows then every address.
 */
#include <string.h>
#include "disk.h"
#include "asm.h"
#include "obj.h"

#define TOP 0160000ul                   /* (page 7 is the I/O page) */
#define PAGE5 0120000ul                 /* libsys's window: it cannot be there itself */
#define MEMBERS 32

static const char BROKEN[] = "LIBSYS.A is broken";
const char *link_missing;

static uint8_t have;                    /* the library is in its region */
static uint16_t nmember;
static uint8_t order[MEMBERS], norder;  /* those taken */
static uint8_t taken[MEMBERS];         /* (then a bit for each section it has) */
static uint16_t part[MEMBERS][SEG_BSS]; /* the size of each section, and then where it goes */
static uint8_t there;                   /* a bit for each section something has */

/* the module looked at: where it is, its counts and tables, and the segment of
   each of its sections */
static uint16_t mod, nsect, nsym, nreloc, sects, syms, relocs, strings;
static uint8_t segs[SEG_BSS];

static char name[AS_NAME + 1];

static uint16_t word(uint16_t at)
{
    uint16_t w;
    scr_get(R_LIB, at, &w, 2);
    return w;
}

/* the name at at, in name -> its length */
static int get_name(uint16_t at)
{
    if (at > 0xffffu - AS_NAME)
        at = 0;
    scr_get(R_LIB, at, name, AS_NAME);
    return (int)strlen(name);           /* (name's last is always 0) */
}

/* LIBSYS.A in its region, once, and its globals among the symbols */
static int library(void)
{
    uint16_t index, n;
    if (!have) {
        scr_unmap();
        if (as_include("LIBSYS.A", R_LIB, 0, 0xffffu) < 16) {
            link_missing = "there is no LIBSYS.A";
            return 0;
        }
        have = 1;
    }
    nmember = word(6);
    if (word(0) != ('u' | 'P' << 8) || word(2) != ('A' | '1' << 8) || word(4) != AR_VERSION || nmember > MEMBERS) {
        have = 0;
        fail(BROKEN, "");
        return 0;
    }
    n = word(8);
    index = (uint16_t)(16 + 12 * nmember);
    for (uint16_t k = 0; k < n && !as_err; k++, index += 8) {
        uint16_t m = word(index + 4);
        sym_enter(name, get_name((uint16_t)(16 + 12 * nmember + 8 * n + word(index))), K_LIB);
        if (sym_e.old || m >= nmember)  /* (a second one of that name: the first stays) */
            continue;
        sym_e.old = (uint16_t)(m + 1);
        if (!as_err)
            sym_save();
    }
    return !as_err;
}

/* Is there a global of the program of that name (in sym_e)? */
static int own(int n)
{
    return sym_find(name, n, K_NAME) && (sym_e.flags & (S_GLOBL | S_VALUE)) == (S_GLOBL | S_VALUE) &&
           sym_e.seg < SEGS;
}

/* name is needed -> 0 if nothing has it */
static int want(int n)
{
    if (own(n))
        return 1;
    if (!sym_find(name, n, K_LIB))
        return 0;
    if (!(sym_e.flags & S_USED)) {
        sym_e.flags |= S_USED;
        sym_save();
    }
    return 1;
}

static void open_module(int m)
{
    uint16_t h[7];                      /* (the start of an obj_head) */
    mod = word((uint16_t)(16 + 12 * m + 4));
    scr_get(R_LIB, mod, h, sizeof h);
    nsect = h[4];
    nsym = h[5];
    nreloc = h[6];
    sects = (uint16_t)(mod + 32);
    syms = (uint16_t)(sects + 16 * nsect);
    relocs = (uint16_t)(syms + 12 * nsym);
    strings = (uint16_t)(relocs + 8 * nreloc);
    for (unsigned k = 0; k < nsect && k < SEG_BSS; k++) {
        uint16_t f = word((uint16_t)(sects + 16 * k + 8));
        segs[k] = f & SECT_CODE ? SEG_TEXT : f & SECT_BSS ? SEG_BSS : SEG_DATA;
    }
}

/* The name of symbol k of the module, and itself in y -> the name's length */
static uint16_t y[6];
static int symbol(uint16_t k)
{
    scr_get(R_LIB, (uint16_t)(syms + 12 * k), y, sizeof y);
    return get_name((uint16_t)(strings + y[0]));
}

/* Module m: its sizes, its globals, and what it needs */
static void take(int m)
{
    uint16_t r[4];
    int n;
    uint8_t has = 1;
    order[norder++] = (uint8_t)m;
    open_module(m);
    if (word(mod) != ('u' | 'P' << 8) || nsect > SEG_BSS) {
        fail(BROKEN, "");
        return;
    }
    for (unsigned k = 0; k < nsect; k++) {
        if (has & 1 << segs[k])
            fail(BROKEN, "");
        has |= (uint8_t)(1 << segs[k]);
        part[m][segs[k] - 1] = word((uint16_t)(sects + 16 * k + 4));
    }
    taken[m] = has;
    there |= has;
    for (uint16_t k = 0; k < nsym && !as_err; k++) {
        n = symbol(k);
        if (!(y[4] & SYM_GLOBAL) || y[2] == OBJ_NONE)
            continue;
        if (own(n))
            fail("it is in LIBSYS.A too", name);
        else if (sym_find(name, n, K_LIB) && sym_e.old == m + 1) {
            sym_e.value = y[3];
            sym_e.seg = y[2] == OBJ_ABS ? SEG_ABS : segs[y[2]];
            sym_save();
        }
    }
    for (uint16_t k = 0; k < nreloc && !as_err; k++) {
        scr_get(R_LIB, (uint16_t)(relocs + 8 * k), r, sizeof r);
        if (!(r[2] & (REL_SECT | REL_NOTARG)) && !want(symbol(r[3])))
            fail("LIBSYS.A needs it", name);
    }
}

/* The final address of name, which is somewhere */
static uint16_t address(int n)
{
    if (own(n))
        return (uint16_t)(sym_e.value + seg_base[sym_e.seg]);
    sym_find(name, n, K_LIB);
    return (uint16_t)(sym_e.value + (sym_e.seg ? part[sym_e.old - 1][sym_e.seg - 1] : 0));
}

/* The modules, until nothing more is needed */
static void take_all(void)
{
    int more = 1;
    while (more && !as_err) {
        more = 0;
        for (sym_at = 0; !as_err && sym_next();)
            if (sym_e.name[0] == K_LIB && (sym_e.flags & S_USED) && !taken[sym_e.old - 1]) {
                uint16_t at = sym_at;
                take(sym_e.old - 1);
                sym_at = at;
                more = 1;
            }
    }
}

static void layout(void)
{
    unsigned long at = BASE, end = BASE, n;
    for (int s = SEG_TEXT; s <= SEG_BSS; s++) {
        if (!(there & 1 << s))
            continue;
        at = (at + 1) & ~1ul;
        seg_base[s] = (uint16_t)at;
        at += seg_size[s];
        for (int k = 0; k < norder; k++) {
            uint16_t *p = &part[order[k]][s - 1];
            if (!(taken[order[k]] & 1 << s))
                continue;
            at = (at + 1) & ~1ul;
            n = *p;
            *p = (uint16_t)at;
            at += n;
            if (n && at > PAGE5 && !as_err)
                fail("LIBSYS.A goes past 117777", "");
        }
        if (s != SEG_BSS)
            end = at;
    }
    if (at > TOP && !as_err)
        fail("the program goes past 157777", "");
    as_low = BASE;
    as_len = end - BASE;
    as_size = at - BASE;
}

/* Module m in its place */
static void put_module(int m)
{
    static uint8_t buf[128];
    uint16_t r[4], at, from, w, s;
    open_module(m);
    for (unsigned k = 0; k < nsect; k++) {
        if (segs[k] == SEG_BSS)
            continue;
        at = part[m][segs[k] - 1];
        from = (uint16_t)(mod + word((uint16_t)(sects + 16 * k + 12)));
        for (uint16_t left = word((uint16_t)(sects + 16 * k + 4)), n; left; left -= n, at += n, from += n) {
            n = left < sizeof buf ? left : sizeof buf;
            scr_get(R_LIB, from, buf, n);
            scr_put(R_CODE, at, buf, n);
        }
    }
    for (uint16_t k = 0; k < nreloc; k++) {
        scr_get(R_LIB, (uint16_t)(relocs + 8 * k), r, sizeof r);
        at = (uint16_t)(part[m][segs[r[0]] - 1] + r[1]);
        s = r[2] & REL_NOTARG ? 0 : r[2] & REL_SECT ? part[m][segs[r[3]] - 1] : address(symbol(r[3]));
        scr_get(R_CODE, at, &w, 2);
        w = (uint16_t)(w + s);
        if ((r[2] & REL_KIND) == REL_PCREL16)
            w = (uint16_t)(w - (at + 2));
        scr_put(R_CODE, at, &w, 2);
    }
}

/* The externals the program uses: are they somewhere? or (last) where */
static void externals(int last)
{
    for (sym_at = 0; !as_err && sym_next() && sym_e.name[0] != K_LIB;) {
        uint16_t at = sym_at, v = 0;
        int n = sym_e.len, found;
        if (!(sym_e.flags & (last ? S_FOUND : S_USED)))
            continue;
        memcpy(name, sym_e.name, (size_t)n);
        name[n] = 0;
        found = last ? 1 : want(n);
        if (last)
            v = address(n);
        sym_look(at);
        if (found) {
            sym_e.flags |= S_FOUND;
            sym_e.old = v;
            sym_save();
        }
    }
}

int as_link(void)
{
    int used = 0;
    as_err = 0;
    norder = 0;
    memset(taken, 0, sizeof taken);
    there = seg_used;
    link_missing = "not here nor in LIBSYS.A";
    for (sym_at = 0; sym_next();)
        used |= sym_e.flags & S_USED;
    if (used && library()) {
        externals(0);
        take_all();
    }
    if (!as_err)
        layout();
    if (!as_err) {
        externals(1);
        for (int k = 0; k < norder; k++)
            put_module(order[k]);
    }
    return !as_err;
}

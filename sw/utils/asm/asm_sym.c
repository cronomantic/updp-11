/* asm_sym.c - Asm: the symbols (asm.h), in their region
 *
 * Each one is a struct sym, up to the end of its name (in capitals); next is the
 * next one of its list, whose heads are here. The name of a local label is a 1
 * (no name begins so), its stretch, its expansion and its digits; a macro's has
 * a 2 before, and one of the library's a 3.
 */
#include <stddef.h>
#include <string.h>
#include "disk.h"
#include "asm.h"

#define HEAD offsetof(struct sym, name)
#define LISTS 256
#define FIRST 8                         /* (0 is no symbol, and up to SEGS a segment) */

uint16_t sym_block, sym_scope;
struct sym sym_e;
uint16_t sym_at;
static uint16_t heads[LISTS];
static uint16_t top;                    /* the first free byte */
static int count;

void sym_clear(void)
{
    memset(heads, 0, sizeof heads);
    top = FIRST;
    count = 0;
}

int sym_count(void)
{
    return count;
}

static char key[AS_NAME + 6];
static int keyn, hash;

static void make_key(const char *s, int n, int kind)
{
    keyn = hash = 0;
    if (kind)
        key[keyn++] = (char)kind;
    if (is_digit(*s)) {
        key[0] = 1;
        memcpy(key + 1, &sym_block, 2);
        memcpy(key + 3, &sym_scope, 2);
        keyn = 5;
        n--;                            /* (the $) */
    }
    if (n > AS_NAME) {
        fail_n("the name is too long", s, n);
        n = AS_NAME;
    }
    for (int k = 0; k < n; k++)
        key[keyn++] = (char)upper(s[k]);
    for (int k = 0; k < keyn; k++)
        hash = (hash * 5 + key[k]) & (LISTS - 1);
}

int sym_find(const char *s, int n, int kind)
{
    make_key(s, n, kind);
    for (sym_at = heads[hash]; sym_at; sym_at = sym_e.next) {
        scr_get(R_SYM, sym_at, &sym_e, HEAD);
        if (sym_e.len == keyn) {
            scr_get(R_SYM, sym_at + HEAD, sym_e.name, (unsigned)keyn);
            if (!memcmp(sym_e.name, key, (size_t)keyn))
                return 1;
        }
    }
    return 0;
}

int sym_get(const char *s, int n, uint16_t *v)
{
    if (!sym_find(s, n, K_NAME))
        return 0;
    *v = sym_e.value;
    return sym_e.flags;
}

void sym_save(void)
{
    scr_put(R_SYM, sym_at, &sym_e, HEAD);
}

void sym_enter(const char *s, int n, int kind)
{
    if (as_err || sym_find(s, n, kind) || as_err)
        return;
    if (top > 0xfff0u - sizeof sym_e) {
        fail("too many symbols", "");
        return;
    }
    memset(&sym_e, 0, HEAD);
    sym_at = top;
    top = (uint16_t)(top + HEAD + keyn);
    sym_e.next = heads[hash];
    sym_e.len = (uint8_t)keyn;
    memcpy(sym_e.name, key, (size_t)keyn);
    scr_put(R_SYM, sym_at + HEAD, key, (unsigned)keyn);
    heads[hash] = sym_at;
    count++;
    sym_save();
}

void sym_set(const char *s, int n, uint16_t v, uint16_t seg, int flags)
{
    sym_enter(s, n, flags & S_MACRO ? K_MACRO : K_NAME);
    if (as_err)
        return;
    sym_e.value = v;
    sym_e.seg = seg;
    sym_e.flags |= (uint8_t)(flags | S_VALUE);
    sym_save();
}

void sym_globl(const char *s, int n)
{
    sym_enter(s, n, K_NAME);
    if (as_err || (sym_e.flags & S_GLOBL))
        return;
    sym_e.flags |= S_GLOBL;
    sym_save();
}

void sym_macro(const char *name, uint16_t at)
{
    if (!as_err)
        sym_set(name, (int)strlen(name), at, SEG_ABS, S_MACRO | S_HERE);
}

uint16_t sym_is_macro(const char *name)
{
    int n = (int)strlen(name);
    if (n > AS_NAME || !is_name1(*name))
        return 0;
    return sym_find(name, n, K_MACRO) && (sym_e.flags & S_HERE) ? sym_e.value : 0;
}

void sym_look(uint16_t at)
{
    sym_at = at;
    scr_get(R_SYM, at, &sym_e, HEAD);
    scr_get(R_SYM, at + HEAD, sym_e.name, sym_e.len);
}

int sym_next(void)
{
    uint8_t n;
    if (!sym_at)
        sym_at = FIRST;
    else {
        scr_get(R_SYM, sym_at + offsetof(struct sym, len), &n, 1);
        sym_at = (uint16_t)(sym_at + HEAD + n);
    }
    if (sym_at >= top)
        return 0;
    sym_look(sym_at);
    return 1;
}

/* (and the values are kept, for the next pass) */
int sym_settled(void)
{
    int same = 1;
    for (sym_at = FIRST; sym_at < top; sym_at = (uint16_t)(sym_at + HEAD + sym_e.len)) {
        scr_get(R_SYM, sym_at, &sym_e, HEAD);
        if ((sym_e.flags & (S_MACRO | S_VALUE)) != S_VALUE ||
            (sym_e.there && sym_e.value == sym_e.old && sym_e.seg == sym_e.old_seg))
            continue;
        same = 0;
        sym_e.old = sym_e.value;
        sym_e.old_seg = sym_e.seg;
        sym_e.there = 1;
        sym_save();
    }
    return same;
}

void sym_pass(void)
{
    sym_block = sym_scope = 0;
    for (sym_at = FIRST; sym_at < top; sym_at = (uint16_t)(sym_at + HEAD + sym_e.len)) {
        scr_get(R_SYM, sym_at, &sym_e, HEAD);
        if (sym_e.flags & (S_HERE | S_USED)) {
            sym_e.flags &= (uint8_t)~(S_HERE | S_USED);
            sym_save();
        }
    }
}

uint16_t sym_address(uint16_t seg)
{
    sym_look(seg);
    if (final_pass) {
        if (!(sym_e.flags & S_FOUND))
            fail_n(link_missing, sym_e.name, sym_e.len);
    } else if (!(sym_e.flags & S_USED)) {
        sym_e.flags |= S_USED;
        sym_save();
    }
    return sym_e.old;
}

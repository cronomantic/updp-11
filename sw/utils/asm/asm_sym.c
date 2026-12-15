/* asm_sym.c - Asm: the symbols (asm.h), in their region
 *
 * A symbol: the next one of its list (2), its value (2), the one it had after
 * the pass before (2), its flags (1), whether it was there then (1), the length
 * of its name (1) and the name, in capitals. The name of a local label is a 1
 * (no name begins so), its stretch, its expansion and its digits; a macro's has
 * a 2 before. The lists' heads are here.
 */
#include <string.h>
#include "disk.h"
#include "asm.h"

#define HEAD 9
#define LISTS 256

uint16_t sym_block, sym_scope;
static uint16_t heads[LISTS];
static uint16_t top;                    /* the first free byte (0 is no symbol) */
static int count;
static struct {
    uint8_t h[HEAD], name[AS_NAME + 6];
} e;                                    /* the symbol looked at */

static uint16_t word(const uint8_t *p)
{
    return (uint16_t)(p[0] | p[1] << 8);
}

static void put(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
}

void sym_clear(void)
{
    memset(heads, 0, sizeof heads);
    top = 2;
    count = 0;
}

int sym_count(void)
{
    return count;
}

static uint8_t key[AS_NAME + 6];
static int keyn, hash;

static void make_key(const char *s, int n, int macro)
{
    keyn = hash = 0;
    if (macro)
        key[keyn++] = 2;
    if (is_digit(*s)) {
        key[0] = 1;
        put(key + 1, sym_block);
        put(key + 3, sym_scope);
        keyn = 5;
        n--;                            /* (the $) */
    }
    if (n > AS_NAME) {
        fail_n("the name is too long", s, n);
        n = AS_NAME;
    }
    for (int k = 0; k < n; k++)
        key[keyn++] = (uint8_t)upper(s[k]);
    for (int k = 0; k < keyn; k++)
        hash = (hash * 5 + key[k]) & (LISTS - 1);
}

/* the symbol of key -> where it is (and it in e), or 0 */
static uint16_t look(void)
{
    uint16_t at = heads[hash];
    while (at) {
        scr_get(R_SYM, at, e.h, HEAD);
        if (e.h[8] == keyn) {
            scr_get(R_SYM, at + HEAD, e.name, (unsigned)keyn);
            if (!memcmp(e.name, key, (size_t)keyn))
                return at;
        }
        at = word(e.h);
    }
    return 0;
}

int sym_get(const char *s, int n, uint16_t *v)
{
    make_key(s, n, 0);
    if (!look())
        return 0;
    *v = word(e.h + 2);
    return e.h[6];
}

static void set(const char *s, int n, uint16_t v, int flags)
{
    uint16_t at;
    make_key(s, n, flags & S_MACRO);
    if (as_err)
        return;
    at = look();
    if (!at) {
        if (top > 0xfff0u - sizeof e) {
            fail("too many symbols", "");
            return;
        }
        at = top;
        top = (uint16_t)(top + HEAD + keyn);
        memset(e.h, 0, HEAD);
        put(e.h, heads[hash]);
        e.h[8] = (uint8_t)keyn;
        scr_put(R_SYM, at + HEAD, key, (unsigned)keyn);
        heads[hash] = at;
        count++;
    }
    put(e.h + 2, v);
    e.h[6] |= (uint8_t)(flags | S_VALUE);
    scr_put(R_SYM, at, e.h, HEAD);
}

void sym_set(const char *s, int n, uint16_t v, int flags)
{
    set(s, n, v, flags);
}

void sym_macro(const char *name, uint16_t at)
{
    if (!as_err)
        set(name, (int)strlen(name), at, S_MACRO | S_HERE);
}

uint16_t sym_is_macro(const char *name)
{
    int n = (int)strlen(name);
    if (n > AS_NAME || !is_name1(*name))
        return 0;
    make_key(name, n, 1);
    return look() && (e.h[6] & S_HERE) ? word(e.h + 2) : 0;
}

/* (and the values are kept, for the next pass) */
int sym_settled(void)
{
    int same = 1;
    for (uint16_t at = 2; at < top; at = (uint16_t)(at + HEAD + e.h[8])) {
        scr_get(R_SYM, at, e.h, HEAD);
        if ((e.h[6] & S_MACRO) || (e.h[7] && e.h[2] == e.h[4] && e.h[3] == e.h[5]))
            continue;
        same = 0;
        e.h[4] = e.h[2];
        e.h[5] = e.h[3];
        e.h[7] = 1;
        scr_put(R_SYM, at, e.h, HEAD);
    }
    return same;
}

void sym_pass(void)
{
    sym_block = sym_scope = 0;
    for (uint16_t at = 2; at < top; at = (uint16_t)(at + HEAD + e.h[8])) {
        scr_get(R_SYM, at, e.h, HEAD);
        if (e.h[6] & S_HERE) {
            e.h[6] &= (uint8_t)~S_HERE;
            scr_put(R_SYM, at + 6, e.h + 6, 1);
        }
    }
}

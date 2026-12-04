/* objread.h - Reading the toolchain's objects and libraries (obj.h), for ld11 and ar11
 *
 *   obj_t *o = obj_parse(name, bytes, size, err, errlen)   an object in memory
 *   uint8_t *read_all(path, &size)                         a whole file (NULL: cannot)
 *   is_object(bytes, size), is_library(bytes, size)
 * The functions are static: each tool includes this once.
 */
#ifndef UPDP11_OBJREAD_H
#define UPDP11_OBJREAD_H

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "obj.h"

typedef struct {
    const char *name;
    int size, flags;
    const uint8_t *data;            /* NULL for BSS */
} osect_t;

typedef struct {
    const char *name;
    int sect;                       /* a section, OBJ_ABS or OBJ_NONE */
    int value, flags;
} osym_t;

typedef struct {
    int sect, offset, kind, target;
} oreloc_t;

typedef struct {
    const char *name;               /* the file (or library(member)) */
    int nsect, nsym, nreloc;
    osect_t *sect;
    osym_t *sym;
    oreloc_t *reloc;
    int entry_sect, entry;
} obj_t;

static unsigned get16(const uint8_t *p)
{
    return (unsigned)p[0] | (unsigned)p[1] << 8;
}

static unsigned long get32(const uint8_t *p)
{
    return get16(p) | (unsigned long)get16(p + 2) << 16;
}

static uint8_t *read_all(const char *path, size_t *size)
{
    FILE *f = fopen(path, "rb");
    if (!f)
        return NULL;
    size_t cap = 65536, n = 0, k;
    uint8_t *b = malloc(cap);
    while (b && (k = fread(b + n, 1, cap - n, f)) > 0) {
        n += k;
        if (n == cap) {
            uint8_t *c = realloc(b, cap *= 2);
            if (!c) {
                free(b);
                b = NULL;
            } else
                b = c;
        }
    }
    fclose(f);
    *size = n;
    return b;
}

static int is_object(const uint8_t *b, size_t n)
{
    return n >= 32 && !memcmp(b, OBJ_MAGIC, 4);
}

static int is_library(const uint8_t *b, size_t n)
{
    return n >= 16 && !memcmp(b, AR_MAGIC, 4);
}

/* A name in a string table, checked */
static const char *str_at(const uint8_t *str, unsigned long size, unsigned long at)
{
    if (at >= size || !memchr(str + at, 0, size - at))
        return NULL;
    return (const char *)str + at;
}

static obj_t *obj_parse(const char *name, const uint8_t *b, size_t n, char *err, int errlen)
{
    if (!is_object(b, n) || get16(b + 4) != OBJ_VERSION) {
        snprintf(err, (size_t)errlen, "%s: not an object of this toolchain (uPO1)", name);
        return NULL;
    }
    obj_t *o = calloc(1, sizeof *o);
    o->name = name;
    o->nsect = (int)get16(b + 8);
    o->nsym = (int)get16(b + 10);
    o->nreloc = (int)get16(b + 12);
    o->entry_sect = (int)get16(b + 14);
    o->entry = (int)get16(b + 16);
    unsigned long strsize = get32(b + 20);
    unsigned long at = 32, str = at + 16ul * (unsigned)o->nsect + 12ul * (unsigned)o->nsym +
                                 8ul * (unsigned)o->nreloc;
    if (str + strsize > n) {
        snprintf(err, (size_t)errlen, "%s: a broken object (too short)", name);
        return NULL;
    }
    o->sect = calloc((size_t)o->nsect + 1, sizeof *o->sect);
    o->sym = calloc((size_t)o->nsym + 1, sizeof *o->sym);
    o->reloc = calloc((size_t)o->nreloc + 1, sizeof *o->reloc);
    for (int i = 0; i < o->nsect; i++, at += 16) {
        osect_t *s = &o->sect[i];
        s->name = str_at(b + str, strsize, get32(b + at));
        s->size = (int)get16(b + at + 4);
        s->flags = (int)get16(b + at + 8);
        unsigned long d = get32(b + at + 12);
        if (!s->name || (!(s->flags & SECT_BSS) && d + (unsigned)s->size > n)) {
            snprintf(err, (size_t)errlen, "%s: a broken object (section %d)", name, i);
            return NULL;
        }
        s->data = (s->flags & SECT_BSS) ? NULL : b + d;
    }
    for (int i = 0; i < o->nsym; i++, at += 12) {
        osym_t *s = &o->sym[i];
        s->name = str_at(b + str, strsize, get32(b + at));
        s->sect = (int)get16(b + at + 4);
        s->value = (int)get16(b + at + 6);
        s->flags = (int)get16(b + at + 8);
        if (!s->name || (s->sect != OBJ_ABS && s->sect != OBJ_NONE && s->sect >= o->nsect)) {
            snprintf(err, (size_t)errlen, "%s: a broken object (symbol %d)", name, i);
            return NULL;
        }
    }
    for (int i = 0; i < o->nreloc; i++, at += 8) {
        oreloc_t *r = &o->reloc[i];
        r->sect = (int)get16(b + at);
        r->offset = (int)get16(b + at + 2);
        r->kind = (int)get16(b + at + 4);
        r->target = (int)get16(b + at + 6);
        int k = r->kind & REL_KIND;
        if (r->sect >= o->nsect || r->offset + 2 > o->sect[r->sect].size ||
            (k != REL_ABS16 && k != REL_PCREL16) || !o->sect[r->sect].data ||
            ((r->kind & REL_SECT) && r->target >= o->nsect) ||
            (!(r->kind & (REL_SECT | REL_NOTARG)) && r->target >= o->nsym)) {
            snprintf(err, (size_t)errlen, "%s: a broken object (relocation %d)", name, i);
            return NULL;
        }
    }
    if (o->entry_sect != OBJ_NONE && o->entry_sect != OBJ_ABS && o->entry_sect >= o->nsect) {
        snprintf(err, (size_t)errlen, "%s: a broken object (entry)", name);
        return NULL;
    }
    return o;
}

#endif

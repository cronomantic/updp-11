/* ar11.c - The librarian of the uPDP-11 toolchain (docs/toolchain.md)
 *
 *   ar11 c lib.a file.o...      create the library (replacing it) with the objects
 *                               (@list: the names in the file list)
 *   ar11 t lib.a                list its members and the globals each one defines
 *   ar11 x lib.a [member...]    extract the members (all by default) here
 *   ar11 s out.a lib.a          copy it with only the symbols a link needs: the
 *                               globals and the externals used (for the machine's own
 *                               assembler, sw/utils/asm: a third of the size)
 *
 * A library (obj.h) keeps whole objects, with an index of the globals they
 * define: ld11 takes a member only if it defines something still undefined.
 * A member is named after its file (without the directory); two with the same
 * name, or a global defined by two members, are an error.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "objread.h"

static void put16(FILE *f, unsigned v)
{
    fputc((int)(v & 0xFF), f);
    fputc((int)((v >> 8) & 0xFF), f);
}

static void put32(FILE *f, unsigned long v)
{
    put16(f, (unsigned)(v & 0xFFFF));
    put16(f, (unsigned)((v >> 16) & 0xFFFF));
}

static const char *base_of(const char *p)
{
    const char *b = p;
    for (; *p; p++)
        if (*p == '/' || *p == '\\')
            b = p + 1;
    return b;
}

/* The library, of the n objects data[i] (size[i] bytes), named after files[i] */
static int write_lib(const char *lib, int n, char **files, uint8_t **data, size_t *size)
{
    char err[512];
    obj_t **obj = calloc((size_t)n + 1, sizeof *obj);
    unsigned long strsize = 0;
    int nindex = 0;
    for (int i = 0; i < n; i++) {
        if (!(obj[i] = obj_parse(files[i], data[i], size[i], err, sizeof err))) {
            fprintf(stderr, "ar11: %s\n", err);
            return 1;
        }
        for (int j = 0; j < i; j++)
            if (!strcmp(base_of(files[i]), base_of(files[j]))) {
                fprintf(stderr, "ar11: two members named %s\n", base_of(files[i]));
                return 1;
            }
        strsize += strlen(base_of(files[i])) + 1;
        for (int s = 0; s < obj[i]->nsym; s++) {
            const osym_t *y = &obj[i]->sym[s];
            if (!(y->flags & SYM_GLOBAL) || y->sect == OBJ_NONE)
                continue;
            for (int j = 0; j <= i; j++)        /* (defined twice?) */
                for (int t = 0; t < obj[j]->nsym && (j < i || t < s); t++) {
                    const osym_t *z = &obj[j]->sym[t];
                    if ((z->flags & SYM_GLOBAL) && z->sect != OBJ_NONE && !strcmp(z->name, y->name) &&
                        !((y->flags | z->flags) & SYM_WEAK)) {      /* (a weak one may be twice) */
                        fprintf(stderr, "ar11: %s: defined in %s and in %s\n", y->name,
                                files[j], files[i]);
                        return 1;
                    }
                }
            strsize += strlen(y->name) + 1;
            nindex++;
        }
    }
    FILE *f = fopen(lib, "wb");
    if (!f) {
        fprintf(stderr, "ar11: %s: cannot write\n", lib);
        return 1;
    }
    unsigned long head = 16, str = head + 12ul * (unsigned)n + 8ul * (unsigned)nindex;
    unsigned long at = str + strsize, name = 0;
    fwrite(AR_MAGIC, 1, 4, f);
    put16(f, AR_VERSION);
    put16(f, (unsigned)n);
    put16(f, (unsigned)nindex);
    put16(f, 0);
    put32(f, strsize);
    for (int i = 0; i < n; i++) {               /* the members */
        put32(f, name);
        put32(f, at);
        put32(f, size[i]);
        name += strlen(base_of(files[i])) + 1;
        at += size[i];
    }
    for (int i = 0; i < n; i++)                 /* the index */
        for (int s = 0; s < obj[i]->nsym; s++) {
            const osym_t *y = &obj[i]->sym[s];
            if (!(y->flags & SYM_GLOBAL) || y->sect == OBJ_NONE)
                continue;
            put32(f, name);
            put16(f, (unsigned)i);
            put16(f, 0);
            name += strlen(y->name) + 1;
        }
    for (int i = 0; i < n; i++)                 /* the strings, in the same order */
        fwrite(base_of(files[i]), 1, strlen(base_of(files[i])) + 1, f);
    for (int i = 0; i < n; i++)
        for (int s = 0; s < obj[i]->nsym; s++) {
            const osym_t *y = &obj[i]->sym[s];
            if ((y->flags & SYM_GLOBAL) && y->sect != OBJ_NONE)
                fwrite(y->name, 1, strlen(y->name) + 1, f);
        }
    for (int i = 0; i < n; i++)
        fwrite(data[i], 1, size[i], f);
    if (fclose(f)) {
        fprintf(stderr, "ar11: %s: cannot write\n", lib);
        return 1;
    }
    return 0;
}

static int create(const char *lib, int n, char **files)
{
    uint8_t **data = calloc((size_t)n + 1, sizeof *data);
    size_t *size = calloc((size_t)n + 1, sizeof *size);
    for (int i = 0; i < n; i++)
        if (!(data[i] = read_all(files[i], &size[i]))) {
            fprintf(stderr, "ar11: %s: cannot read\n", files[i]);
            return 1;
        }
    return write_lib(lib, n, files, data, size);
}

static int open_lib(const char *lib, uint8_t **b, size_t *n)
{
    *b = read_all(lib, n);
    if (!*b) {
        fprintf(stderr, "ar11: %s: cannot read\n", lib);
        return 1;
    }
    if (!is_library(*b, *n) || get16(*b + 4) != AR_VERSION ||
        16 + 12ul * get16(*b + 6) + 8ul * get16(*b + 8) + get32(*b + 12) > *n) {
        fprintf(stderr, "ar11: %s: not a library of this toolchain (uPA1)\n", lib);
        return 1;
    }
    return 0;
}

static int list_or_extract(const char *lib, int extract, int n, char **names)
{
    uint8_t *b;
    size_t size;
    if (open_lib(lib, &b, &size))
        return 1;
    int nmember = (int)get16(b + 6), nindex = (int)get16(b + 8);
    unsigned long strsize = get32(b + 12), idx = 16 + 12ul * (unsigned)nmember;
    const uint8_t *str = b + idx + 8ul * (unsigned)nindex;
    int done = 0;
    for (int m = 0; m < nmember; m++) {
        unsigned long ent = 16 + 12ul * (unsigned)m;
        const char *name = str_at(str, strsize, get32(b + ent));
        unsigned long off = get32(b + ent + 4), len = get32(b + ent + 8);
        if (!name || off + len > size) {
            fprintf(stderr, "ar11: %s: a broken library\n", lib);
            return 1;
        }
        int wanted = n == 0;
        for (int k = 0; k < n; k++)
            wanted |= !strcmp(names[k], name);
        if (!wanted)
            continue;
        done++;
        if (extract) {
            FILE *f = fopen(name, "wb");
            if (!f || fwrite(b + off, 1, len, f) != len || fclose(f)) {
                fprintf(stderr, "ar11: %s: cannot write\n", name);
                return 1;
            }
            continue;
        }
        printf("%s  %lu bytes\n", name, len);
        for (int i = 0; i < nindex; i++)
            if ((int)get16(b + idx + 8ul * (unsigned)i + 4) == m) {
                const char *g = str_at(str, strsize, get32(b + idx + 8ul * (unsigned)i));
                printf("    %s\n", g ? g : "?");
            }
    }
    if (n && done < n) {
        fprintf(stderr, "ar11: %s: some of the members are not there\n", lib);
        return 1;
    }
    return 0;
}

/* ---- the copy without symbols */
typedef struct {
    uint8_t *b;
    size_t n;
} buf_t;

static void add(buf_t *o, const void *p, size_t n)
{
    o->b = realloc(o->b, o->n + n + 1);
    if (n)
        memcpy(o->b + o->n, p, n);
    o->n += n;
}

static void add16(buf_t *o, unsigned v)
{
    uint8_t b[2] = {(uint8_t)(v & 0xFF), (uint8_t)(v >> 8 & 0xFF)};
    add(o, b, 2);
}

static void add32(buf_t *o, unsigned long v)
{
    add16(o, (unsigned)(v & 0xFFFF));
    add16(o, (unsigned)(v >> 16 & 0xFFFF));
}

/* o with the globals it defines and what its relocations refer to, no more */
static buf_t stripped(const obj_t *o)
{
    buf_t f = {0}, str = {0};
    int *now = calloc((size_t)o->nsym + 1, sizeof *now), nsym = 0;      /* its new index, + 1 */
    for (int r = 0; r < o->nreloc; r++)
        if (!(o->reloc[r].kind & (REL_SECT | REL_NOTARG)))
            now[o->reloc[r].target] = 1;
    for (int i = 0; i < o->nsym; i++) {
        const osym_t *y = &o->sym[i];
        if (now[i] || ((y->flags & SYM_GLOBAL) && y->sect != OBJ_NONE))
            now[i] = ++nsym;
    }
    add(&str, "", 1);
    add(&f, OBJ_MAGIC, 4);
    add16(&f, OBJ_VERSION);
    add16(&f, 0);
    add16(&f, (unsigned)o->nsect);
    add16(&f, (unsigned)nsym);
    add16(&f, (unsigned)o->nreloc);
    add16(&f, (unsigned)o->entry_sect);
    add16(&f, (unsigned)o->entry);
    add16(&f, 0);
    unsigned long strsize = 1, at;
    for (int i = 0; i < o->nsect; i++)
        strsize += strlen(o->sect[i].name) + 1;
    for (int i = 0; i < o->nsym; i++)
        if (now[i])
            strsize += strlen(o->sym[i].name) + 1;
    strsize = (strsize + 1) & ~1ul;             /* (the data on a word) */
    add32(&f, strsize);
    add32(&f, 0);
    add32(&f, 0);
    at = 32 + 16ul * (unsigned)o->nsect + 12ul * (unsigned)nsym + 8ul * (unsigned)o->nreloc + strsize;
    for (int i = 0; i < o->nsect; i++) {
        const osect_t *t = &o->sect[i];
        add32(&f, str.n);
        add(&str, t->name, strlen(t->name) + 1);
        add16(&f, (unsigned)t->size);
        add16(&f, 2);
        add16(&f, (unsigned)t->flags);
        add16(&f, 0);
        add32(&f, t->data ? at : 0);
        if (t->data)
            at += (unsigned long)t->size;
    }
    for (int i = 0; i < o->nsym; i++) {
        const osym_t *y = &o->sym[i];
        if (!now[i])
            continue;
        add32(&f, str.n);
        add(&str, y->name, strlen(y->name) + 1);
        add16(&f, (unsigned)y->sect);
        add16(&f, (unsigned)y->value);
        add16(&f, (unsigned)y->flags);
        add16(&f, 0);
    }
    for (int r = 0; r < o->nreloc; r++) {
        const oreloc_t *x = &o->reloc[r];
        add16(&f, (unsigned)x->sect);
        add16(&f, (unsigned)x->offset);
        add16(&f, (unsigned)x->kind);
        add16(&f, x->kind & (REL_SECT | REL_NOTARG) ? (unsigned)x->target : (unsigned)now[x->target] - 1);
    }
    if (str.n < strsize)
        add(&str, "", 1);
    add(&f, str.b, str.n);
    for (int i = 0; i < o->nsect; i++)
        if (o->sect[i].data)
            add(&f, o->sect[i].data, (size_t)o->sect[i].size);
    return f;
}

static int strip_lib(const char *out, const char *lib)
{
    uint8_t *b;
    size_t size;
    char err[512];
    if (open_lib(lib, &b, &size))
        return 1;
    int n = (int)get16(b + 6);
    const uint8_t *str = b + 16 + 12ul * (unsigned)n + 8ul * get16(b + 8);
    char **names = calloc((size_t)n + 1, sizeof *names);
    uint8_t **data = calloc((size_t)n + 1, sizeof *data);
    size_t *sizes = calloc((size_t)n + 1, sizeof *sizes);
    for (int m = 0; m < n; m++) {
        unsigned long ent = 16 + 12ul * (unsigned)m;
        const char *name = str_at(str, get32(b + 12), get32(b + ent));
        unsigned long off = get32(b + ent + 4), len = get32(b + ent + 8);
        obj_t *o;
        if (!name || off + len > size) {
            fprintf(stderr, "ar11: %s: a broken library\n", lib);
            return 1;
        }
        if (!(o = obj_parse(name, b + off, len, err, sizeof err))) {
            fprintf(stderr, "ar11: %s(%s)\n", lib, err);
            return 1;
        }
        buf_t f = stripped(o);
        names[m] = strdup(name);
        data[m] = f.b;
        sizes[m] = f.n;
    }
    return write_lib(out, n, names, data, sizes);
}

/* @file in the arguments: the names in the file (separated by blanks or
   lines), for lists longer than a command line takes (Windows: 32 KB) */
static char **expand_args(int *argc, char **argv)
{
    int n = 0, cap = *argc + 16;
    char **out = malloc(sizeof(char *) * (size_t)cap);
    for (int i = 0; i < *argc; i++) {
        if (argv[i][0] != '@' || i < 2) {
            if (n + 1 >= cap)
                out = realloc(out, sizeof(char *) * (size_t)(cap *= 2));
            out[n++] = argv[i];
            continue;
        }
        FILE *f = fopen(argv[i] + 1, "r");
        if (!f) {
            fprintf(stderr, "ar11: %s: cannot open\n", argv[i] + 1);
            exit(1);
        }
        char word[1024];
        while (fscanf(f, "%1023s", word) == 1) {
            if (n + 1 >= cap)
                out = realloc(out, sizeof(char *) * (size_t)(cap *= 2));
            out[n++] = strdup(word);
        }
        fclose(f);
    }
    out[n] = NULL;
    *argc = n;
    return out;
}

int main(int argc, char **argv)
{
    argv = expand_args(&argc, argv);
    if (argc >= 4 && !strcmp(argv[1], "c"))
        return create(argv[2], argc - 3, argv + 3);
    if (argc == 3 && !strcmp(argv[1], "t"))
        return list_or_extract(argv[2], 0, 0, NULL);
    if (argc >= 3 && !strcmp(argv[1], "x"))
        return list_or_extract(argv[2], 1, argc - 3, argv + 3);
    if (argc == 4 && !strcmp(argv[1], "s"))
        return strip_lib(argv[2], argv[3]);
    fputs("usage: ar11 c lib.a file.o...   (create)\n"
          "       ar11 t lib.a             (list)\n"
          "       ar11 x lib.a [member...] (extract)\n"
          "       ar11 s out.a lib.a       (copy, only with the symbols a link needs)\n", stderr);
    return 2;
}

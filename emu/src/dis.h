/* dis.h - PDP-11 disassembler (the instruction set of the core, with EIS)
 * and symbol tables.
 *
 * The text is asm11 syntax (tools/asm11.py), so it assembles back to the same
 * words: numbers in octal, registers r0-r5, sp, pc; PC-relative operands and
 * branch targets as absolute addresses (or their symbol). */
#ifndef UPDP11_DIS_H
#define UPDP11_DIS_H

#include <stdint.h>

typedef struct {
    char name[32];
    uint16_t val;
} sym_t;

typedef struct {
    sym_t *s;                   /* sorted by value */
    int n, cap;
} symtab_t;

/* "NAME value" lines (value in octal), as tools/emu.py writes them */
int  sym_load(symtab_t *t, const char *path);
void sym_add(symtab_t *t, const char *name, uint16_t val);
void sym_free(symtab_t *t);
const char *sym_exact(const symtab_t *t, uint16_t v);
int  sym_lookup(const symtab_t *t, const char *name, uint16_t *v);   /* 0 if found */
/* The closest symbol at or below v (NULL if none); *off = v - its value */
const char *sym_below(const symtab_t *t, uint16_t v, uint16_t *off);

/* Reads the word at a (0) or fails (non-zero) */
typedef int (*dis_rd_fn)(void *ctx, uint16_t a, uint16_t *v);

/* Disassembles the instruction at pc into out; returns its length in words
 * (1 to 3), with the words in w[]. sym may be NULL. */
int dis(uint16_t pc, dis_rd_fn rd, void *ctx, const symtab_t *sym, char *out, int outlen,
        uint16_t w[3]);

#endif

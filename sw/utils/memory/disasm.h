/* disasm.h - the PDP-11 instructions of the uPDP-11 (docs/isa.md) as text,
 * the way MACRO-11 writes them, numbers in octal */
#ifndef DISASM_H
#define DISASM_H

/* the instruction at addr (its words through fetch) into out (40 bytes)
   -> its length in words (1-3) */
int disasm(unsigned addr, unsigned (*fetch)(unsigned addr), char *out);

#endif

; emt.s - libsys: the object of emt (its code is ../emt.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  ccol, crow, edline, emt_isr, kb_break, kb_layout, k_getc, k_key
        .globl  puts, p_putc
        .text
        .include "../emt.s"

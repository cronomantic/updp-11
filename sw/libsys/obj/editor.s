; editor.s - libsys: the object of editor (its code is ../editor.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  crow, edline, edline_from, k_getc, logical, puts, p_putc, rowlink
        .text
        .include "../editor.s"

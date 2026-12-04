; screen.s - libsys: the object of screen (its code is ../screen.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  ccol, color, crow, cur_blink, cur_hide, logical, outhook, p_init
        .globl  p_putc, rowlink
        .text
        .include "../screen.s"

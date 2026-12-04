; sys.s - libsys: the object of sys (its code is ../sys.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  sys_err, sys_blk, sb_mag
        .text
        .include "../sys.s"

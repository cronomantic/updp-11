; xmem.s - libsys: the object of xmem (its code is ../xmem.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  xm_init, xm_bank, xm_peek, xm_deek, xm_poke, xm_doke, xm_free, bank
        .globl  sys_err, sys_blk, xm_map, xm_win, xm_off, xm_p5, rd_top, rd_check, rd_end, st_dev
        .text
        .include "../xmem.s"

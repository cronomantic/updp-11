; exec.s - libsys: the object of exec (its code is ../exec.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  exec, exit
        .globl  sys_err, sys_blk, sb_mag, hdbuf, kb_layout, rd_end, rd_top, stname
        .globl  st_dev, st_find, st_ftype, st_getc, st_len, st_pos, st_posh, st_setlen, st_rclose
        .globl  st_ready, st_ropen, st_slot, st_sum, xm_off
        .text
        .include "../exec.s"

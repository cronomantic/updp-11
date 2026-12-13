; stcore.s - libsys: the object of stcore (its code is ../stcore.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  sys_err, hdbuf, rd_addr, rd_check, rd_end
        .globl  rd_next, rd_top, sdbuf, sd_init, sd_read, sd_write, stname, st_aux1
        .globl  st_aux2, st_create, st_dev, st_find, st_ftype, st_getc, st_hdr
        .globl  st_kill, st_len, st_nslots, st_putc, st_rclose, st_ready, st_ropen
        .globl  st_slot, st_sname, st_sum, st_used, st_wclose, st_wopen, st_wtype
        .globl  st_pos, st_posh, st_lenh, st_setlen, st_span, st_next
        .globl  xm_map, xm_off, xm_win, xm_p5
        .text
        .include "../stcore.s"

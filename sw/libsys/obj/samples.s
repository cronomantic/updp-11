; samples.s - libsys: the object of samples (its code is ../samples.s, which
; absolute programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  sm_new, sm_stop, sm_load, sm_play, sm_vol, sm_rate, sm_busy
        .globl  sys_err, g_clipall, g_reclip, hdbuf, st_find, st_getc, st_len, st_lenh, st_setlen
        .globl  st_rclose, st_ready, st_ropen, st_slot, st_sum
        .text
        .include "../samples.s"

; keyboard.s - libsys: the object of keyboard (its code is ../keyboard.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  cur_blink, cur_hide, kb_break, kb_head, kb_hook, kb_isr, kb_layout
        .globl  kb_mod, kb_prefix, kb_tail, k_getc, k_init
        .globl  k_key, tk_esa, tk_esn, tk_ess, tk_usn, tk_uss, sys_blk
        .text
        .include "../keyboard.s"

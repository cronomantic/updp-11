; keymaps.s - libsys: the object of keymaps (its code is ../keymaps.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  tk_esa, tk_esn, tk_ess, tk_usn, tk_uss
        .text
        .include "../keymaps.s"

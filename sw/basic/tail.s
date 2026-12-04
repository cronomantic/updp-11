; tail.s - The BASIC's buffers and the start of the program text: last in the
; image (a .data section: after all the code, libsys's too)

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  linbuf, tokbuf, txtbeg
        .data

linbuf: .blkb 82.
tokbuf: .blkb 84.
        .even
txtbeg:                         ; the BASIC program, from here on
        .word 0
fw_end:

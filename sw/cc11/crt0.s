; crt0.s - the start of a C program for cc11, an executable (.px) on libsys
; (docs/cc11.md section 5, docs/loader.md section 4)
;
; The loader (exec) jumps here at priority 7 with SP from the .px header and
; the program's frames zeroed (the bss needs nothing). The vectors: libsys's
; errors (sys_err), the keyboard, the bus error and the reserved instruction;
; the extra memory, the keyboard and the screen ready; then exit(main()).
; cc11 (the driver) links it first, and crtend.o last.
        .include "updp11_soc.mac"
        .include "libsys.mac"
        .case
        .data                           ; (data and bss appear here first: crtend's
        .bss                            ; section stays the last of all)
        .text
        .globl  _main, _exit, __syserr, __trap4, __trap10
        .globl  SYS_ERR, KB_ISR, XM_INIT, K_INIT, P_INIT

start:  mov     #__syserr,SYS_ERR
        mov     #KB_ISR,@#VEC_KBD
        mov     #340,@#VEC_KBD+2
        mov     #__trap4,@#4
        mov     #340,@#6
        mov     #__trap10,@#10
        mov     #340,@#12
        jsr     pc,XM_INIT
        jsr     pc,K_INIT
        jsr     pc,P_INIT
        mtps    #0
        clr     -(sp)                   ; main(0, 0): no arguments
        clr     -(sp)
        jsr     pc,_main
        mov     r0,-(sp)
        jsr     pc,_exit
        .end    start

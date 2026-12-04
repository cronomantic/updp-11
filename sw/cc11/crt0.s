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
        .psect  initarr, data           ; the constructors (cc11: GNU constructor),
        .globl  ___bothinit_array_start ; which picolibc's __libc_init_array calls;
___bothinit_array_start:                ; ld11 lays the sections out as they first
        .psect  initend, data           ; appear, so every piece of initarr (the
        .globl  ___bothinit_array_end   ; members of libraries too, which come after
___bothinit_array_end:                  ; crtend) lies between these two labels
        .psect  finiarr, data           ; the destructors, for __libc_fini_array (exit)
        .globl  ___fini_array_start
___fini_array_start:
        .psect  finiend, data
        .globl  ___fini_array_end
___fini_array_end:
        .text
        .globl  _main, _exit, __syserr, __trap4, __trap10, ___libc_init_array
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
        jsr     pc,___libc_init_array   ; the constructors (stdout's flush at the exit...)
        clr     -(sp)                   ; main(0, 0): no arguments
        clr     -(sp)
        jsr     pc,_main
        mov     r0,-(sp)
        jsr     pc,_exit
        .end    start

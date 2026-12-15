; greet.s - A program with libsys (docs/libsys.md), for Asm, the assembler that
; runs on the machine (docs/utils.md section 6): it asks for a name and greets it
;
; On the card: this file, UPDP11_SOC.MAC (the board's, sw/socs/<board>) and
; LIBSYS.A (build/utils/<board>). On the PC:
;   as11 -I sw/socs/tang9k -o greet.o sw/examples/greet.s
;   ld11 -o greet.px greet.o build/tang9k/cc11/libsys.a

        .include "updp11_soc.mac"
        .globl  sys_err, kb_isr, xm_init, k_init, p_init, p_putc, k_getc, exit

        .text
start:  mov     #wrong, sys_err         ; libsys's errors go there,
        mov     #kb_isr, @#VEC_KBD      ; and the keyboard's interrupt to it
        mov     #340, @#VEC_KBD+2
        jsr     pc, xm_init             ; the extra memory, the keyboard, the screen
        jsr     pc, k_init
        jsr     pc, p_init
        mtps    #0                      ; interrupts from now on

        mov     #ask, r2
        jsr     pc, print
        mov     #name, r3
1$:     jsr     pc, k_getc              ; the name, until Enter
        cmp     r0, #15
        beq     2$
        cmp     r3, #name+19.           ; (there is no more room)
        bhis    1$
        movb    r0, (r3)+
        jsr     pc, p_putc
        br      1$
2$:     clrb    (r3)
        mov     #hello, r2
        jsr     pc, print
        mov     #name, r2
        jsr     pc, print
        clr     r0
        jmp     exit                    ; back, with exit code 0

wrong:  jmp     exit                    ; (with the error's code, which is in r0)

; the text at r2, up to a 0
print:  movb    (r2)+, r0
        beq     1$
        jsr     pc, p_putc
        br      print
1$:     rts     pc

        .data
ask:    .asciz  /WHAT IS YOUR NAME? /
hello:  .asciz  <12>/HELLO, /

        .bss
name:   .blkb   20.

        .end    start

; udiv.s - libcc11: unsigned division of words (docs/cc11.md section 4)
;
; __udiv: R0 / R1, unsigned -> R0 the quotient, R1 the remainder; R2-R5 kept.
; (DIV is signed, and its quotient must fit in 15 bits: here, shift and
; subtract, 16 steps.) A division by 0 gives 177777 and the dividend.

        .case                   ; (names as C writes them)
        .text
        .globl  __udiv

__udiv: mov     r2,-(sp)
        mov     r3,-(sp)
        mov     r1,r3           ; the divisor
        clr     r2              ; the remainder
        mov     #16.,r1
1$:     asl     r0              ; the next bit of the dividend into the remainder,
        rol     r2              ; and the quotient's bit in its place
        bcs     3$              ; (17 bits: certainly not below the divisor)
        cmp     r2,r3
        blo     2$
3$:     sub     r3,r2
        inc     r0
2$:     sob     r1,1$
        mov     r2,r1
        mov     (sp)+,r3
        mov     (sp)+,r2
        rts     pc

; mul32.s - libcc11: 32-bit multiplication, division and remainder
; (docs/cc11.md section 4)
;
; The operands: a in R0:R1, b in R2:R3 (the high words in R0 and R2); the
; result in R0:R1. R2-R4 may change; R5 is kept. Shift and add or subtract,
; 32 steps (an optimizer can do better later). A division by 0 gives all ones
; and the dividend as the remainder (as C leaves it undefined). __udiv32
; leaves the remainder in R2:R3: cc11 takes both from one call when a program
; wants the quotient and the remainder of the same operands.

        .case                   ; (names as C writes them)
        .text
        .globl  __mul32, __udiv32, __umod32, __div32, __mod32

; a * b: the low 32 bits (the same for signed and unsigned)
__mul32:
        mov     r5,-(sp)
        clr     r4              ; the product in R4:R5
        clr     r5
        mov     #32.,-(sp)
1$:     clc                     ; b >>= 1: its low bit in C
        ror     r2
        ror     r3
        bcc     2$
        add     r1,r5           ; product += a
        adc     r4
        add     r0,r4
2$:     asl     r1              ; a <<= 1
        rol     r0
        dec     (sp)
        bne     1$
        tst     (sp)+
        mov     r4,r0
        mov     r5,r1
        mov     (sp)+,r5
        rts     pc

; a / b, unsigned: the quotient in R0:R1, the remainder in R2:R3
udm32:  mov     r5,-(sp)
        clr     r4              ; the remainder in R4:R5
        clr     r5
        mov     #32.,-(sp)
1$:     asl     r1              ; the next bit of a into the remainder, and the
        rol     r0              ; quotient's bit in its place
        rol     r5
        rol     r4
        bcs     3$              ; (33 bits: certainly not below b)
        cmp     r4,r2
        blo     2$
        bhi     3$
        cmp     r5,r3
        blo     2$
3$:     sub     r3,r5           ; remainder -= b
        sbc     r4
        sub     r2,r4
        inc     r1
2$:     dec     (sp)
        bne     1$
        tst     (sp)+
        mov     r4,r2
        mov     r5,r3
        mov     (sp)+,r5
        rts     pc

__udiv32:
        jmp     udm32

__umod32:
        jsr     pc,udm32
        mov     r2,r0
        mov     r3,r1
        rts     pc

; |a| and |b|
abs32:  tst     r0
        bpl     1$
        neg     r0
        neg     r1
        sbc     r0
1$:     tst     r2
        bpl     2$
        neg     r2
        neg     r3
        sbc     r2
2$:     rts     pc

; a / b, signed: the quotient negative when the signs differ
__div32:
        mov     r2,r4
        xor     r0,r4           ; (the sign of the quotient)
        mov     r4,-(sp)
        jsr     pc,abs32
        jsr     pc,udm32
        tst     (sp)+
        bpl     1$
        neg     r0
        neg     r1
        sbc     r0
1$:     rts     pc

; a % b, signed: the remainder with the sign of a
__mod32:
        mov     r0,-(sp)
        jsr     pc,abs32
        jsr     pc,udm32
        mov     r2,r0
        mov     r3,r1
        tst     (sp)+
        bpl     1$
        neg     r0
        neg     r1
        sbc     r0
1$:     rts     pc

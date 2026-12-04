; mul64.s - libcc11: 64-bit multiplication, division and remainder
; (docs/cc11.md section 4)
;
; The operands: a in R0-R3 (R0 the highest word), b on the stack, pushed by
; the caller (its highest word at 2(SP) on entry; the caller removes it, and
; it may change here); the result in R0-R3. R4 may change; R5 is kept. Shift
; and add or subtract, 64 steps. A division by 0 gives all ones and the
; dividend as the remainder.

        .case                   ; (names as C writes them)
        .text
        .globl  __mul64, __udiv64, __umod64, __div64, __mod64

; a * b: the low 64 bits (the same for signed and unsigned)
__mul64:
        mov     r5,-(sp)
        mov     sp,r5           ; b at 4(r5)-10.(r5)
        clr     -(sp)           ; the product at -8.(r5)-(-2)(r5)
        clr     -(sp)
        clr     -(sp)
        clr     -(sp)
        mov     #64.,r4
1$:     clc                     ; b >>= 1: its low bit in C
        ror     4(r5)
        ror     6(r5)
        ror     8.(r5)
        ror     10.(r5)
        bcc     2$
        add     r3,-2(r5)       ; product += a
        adc     -4(r5)
        adc     -6(r5)
        adc     -8.(r5)
        add     r2,-4(r5)
        adc     -6(r5)
        adc     -8.(r5)
        add     r1,-6(r5)
        adc     -8.(r5)
        add     r0,-8.(r5)
2$:     asl     r3              ; a <<= 1
        rol     r2
        rol     r1
        rol     r0
        dec     r4
        bne     1$
        mov     -8.(r5),r0
        mov     -6(r5),r1
        mov     -4(r5),r2
        mov     -2(r5),r3
        mov     r5,sp
        mov     (sp)+,r5
        rts     pc

; a / b, unsigned; the flag on the stack: 0 the quotient, 1 the remainder
__udiv64:
        clr     -(sp)
        br      udm64
__umod64:
        mov     #1,-(sp)
udm64:  mov     r5,-(sp)
        mov     sp,r5           ; the flag at 2(r5), b at 6(r5)-12.(r5)
        clr     -(sp)           ; the remainder at -8.(r5)-(-2)(r5)
        clr     -(sp)
        clr     -(sp)
        clr     -(sp)
        mov     #64.,r4
1$:     asl     r3              ; the next bit of a into the remainder, and the
        rol     r2              ; quotient's bit in its place
        rol     r1
        rol     r0
        rol     -2(r5)
        rol     -4(r5)
        rol     -6(r5)
        rol     -8.(r5)
        bcs     3$              ; (65 bits: certainly not below b)
        cmp     -8.(r5),6(r5)
        blo     2$
        bhi     3$
        cmp     -6(r5),8.(r5)
        blo     2$
        bhi     3$
        cmp     -4(r5),10.(r5)
        blo     2$
        bhi     3$
        cmp     -2(r5),12.(r5)
        blo     2$
3$:     sub     12.(r5),-2(r5)  ; remainder -= b
        sbc     -4(r5)
        sbc     -6(r5)
        sbc     -8.(r5)
        sub     10.(r5),-4(r5)
        sbc     -6(r5)
        sbc     -8.(r5)
        sub     8.(r5),-6(r5)
        sbc     -8.(r5)
        sub     6(r5),-8.(r5)
        inc     r3
2$:     dec     r4
        bne     1$
        tst     2(r5)
        beq     4$
        mov     -8.(r5),r0
        mov     -6(r5),r1
        mov     -4(r5),r2
        mov     -2(r5),r3
4$:     mov     r5,sp
        mov     (sp)+,r5
        tst     (sp)+           ; (the flag)
        rts     pc

; -a, in R0-R3
neg64:  com     r0
        com     r1
        com     r2
        com     r3
        add     #1,r3
        adc     r2
        adc     r1
        adc     r0
        rts     pc

; |a| in R0-R3 and |b| at 4(r5) (the frame of __div64 or __mod64)
abs64:  tst     r0
        bpl     1$
        jsr     pc,neg64
1$:     tst     4(r5)
        bpl     2$
        com     4(r5)
        com     6(r5)
        com     8.(r5)
        com     10.(r5)
        add     #1,10.(r5)
        adc     8.(r5)
        adc     6(r5)
        adc     4(r5)
2$:     rts     pc

; b again on the stack for __udiv64 or __umod64, and the call: R4 its address
sdm64:  mov     (sp)+,r4        ; (the return address)
        mov     10.(r5),-(sp)
        mov     8.(r5),-(sp)
        mov     6(r5),-(sp)
        mov     4(r5),-(sp)
        mov     r4,-(sp)
        rts     pc

; a / b, signed: the quotient negative when the signs differ
__div64:
        mov     r5,-(sp)
        mov     sp,r5           ; b at 4(r5)-10.(r5)
        mov     4(r5),r4
        xor     r0,r4
        mov     r4,-(sp)        ; -2(r5): the sign of the quotient
        jsr     pc,abs64
        jsr     pc,sdm64
        jsr     pc,__udiv64
        add     #8.,sp
        tst     -2(r5)
        bpl     1$
        jsr     pc,neg64
1$:     mov     r5,sp
        mov     (sp)+,r5
        rts     pc

; a % b, signed: the remainder with the sign of a
__mod64:
        mov     r5,-(sp)
        mov     sp,r5
        mov     r0,-(sp)        ; -2(r5): the sign of a
        jsr     pc,abs64
        jsr     pc,sdm64
        jsr     pc,__umod64
        add     #8.,sp
        tst     -2(r5)
        bpl     1$
        jsr     pc,neg64
1$:     mov     r5,sp
        mov     (sp)+,r5
        rts     pc

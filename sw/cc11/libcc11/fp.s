; fp.s - libcc11: IEEE 754 float and double in software (docs/cc11.md section 4)
;
; libgcc's routines with cc11's calling convention: the arguments on the
; stack (the first at 2(sp) on entry), a float in two words and a double in
; four, the high word first; the result in R0:R1 (float, 32-bit integer),
; R0-R3 (double, 64-bit integer) or R0 (int). R2-R5 are kept, but R2 and R3
; under a result of four words. Round to nearest, ties to even; subnormals,
; infinities and NaNs as the standard says (a NaN operand comes back quiet;
; an invalid operation gives the quiet NaN 7FC00000 / 7FF8000000000000); no
; exception flags nor other rounding modes.
;
; The model and reference is the C of ref/ (fp.h): sim/softfp_check.py checks
; that one against the PC's FPU and these routines against the PC on the
; ISA model.
;
; Both formats go through one unpacked form (U, 7 words): its kind (0, a
; finite number, an infinity, a NaN), its sign (0 or 100000), its exponent
; (unbiased) and a 64-bit significand with the leading bit at bit 62 (bit 14
; of its first word; a NaN keeps its fraction below that bit). The value is
; significand * 2^(exponent - 62). The arithmetic gives a significand cut to
; 64 bits with the bits below ORed into bit 0 (sticky): pack rounds it once
; to the format of the result.
        .case
        .text
        .globl  ___addsf3, ___subsf3, ___mulsf3, ___divsf3
        .globl  ___adddf3, ___subdf3, ___muldf3, ___divdf3
        .globl  ___extendsfdf2, ___truncdfsf2
        .globl  ___fixsfsi, ___fixunssfsi, ___fixsfdi, ___fixunssfdi
        .globl  ___fixdfsi, ___fixunsdfsi, ___fixdfdi, ___fixunsdfdi
        .globl  ___floatsisf, ___floatunsisf, ___floatdisf, ___floatundisf
        .globl  ___floatsidf, ___floatunsidf, ___floatdidf, ___floatundidf
        .globl  ___eqsf2, ___nesf2, ___ltsf2, ___lesf2, ___gtsf2, ___gesf2, ___unordsf2
        .globl  ___eqdf2, ___nedf2, ___ltdf2, ___ledf2, ___gtdf2, ___gedf2, ___unorddf2

; U: its words
UKIND   = 0
USIGN   = 2
UEXP    = 4
USIG    = 6
KZERO   = 0
KFIN    = 1
KINF    = 2
KNAN    = 3

; a format: the fraction's shift up to bit 61, the bias, the largest
; exponent, where the word of the sign and exponent is (bytes, in four words:
; a float in the last two), the exponent's shift in it (and its negative),
; the bits of the sign and exponent there, the words of a value
TS      = 0
TBIAS   = 2
TMAXE   = 4
TEOFF   = 6
TESH    = 8.
TNESH   = 10.
TEMASK  = 12.
TNW     = 14.
FFMT:   .word   39., 127., 255., 4, 7, -7, 177600, 2
DFMT:   .word   10., 1023., 2047., 0, 4, -4, 177760, 4

; the frame of fpdo (below R5)
FMT     = -2.                           ; the format of the operands (itof: the words of the integer)
RFMT    = -4.                           ; the format of the result (ftoi: its bits)
CORE    = -6.                           ; the operation (itof, ftoi: signed or not)
RESW    = -8.                           ; the words of the result
PSIGN   = -10.
PBASE   = -12.                          ; pack: the exponent field to add
PHALF   = -14.                          ; pack: the last bit shifted out
PSTK    = -16.                          ; pack: any bit before it
PNORND  = -18.                          ; pack: no rounding (a NaN)
TEXP    = -20.                          ; an exponent, or a count
RAW     = -28.                          ; four words
UA      = -42.                          ; the first operand
UB      = -56.                          ; the second
UR      = -70.                          ; the result
PROD    = -86.                          ; eight words: a product, a quotient
NLOC    = 86.

; ---- the routines: jsr r1,fpdo and its four words (the driver, two formats
; or what it takes instead, the operation or a flag)
___addsf3:
        jsr     r1,fpdo
        .word   binop, FFMT, FFMT, fadd
___subsf3:
        jsr     r1,fpdo
        .word   binop, FFMT, FFMT, fsub
___mulsf3:
        jsr     r1,fpdo
        .word   binop, FFMT, FFMT, fmul
___divsf3:
        jsr     r1,fpdo
        .word   binop, FFMT, FFMT, fdiv
___adddf3:
        jsr     r1,fpdo
        .word   binop, DFMT, DFMT, fadd
___subdf3:
        jsr     r1,fpdo
        .word   binop, DFMT, DFMT, fsub
___muldf3:
        jsr     r1,fpdo
        .word   binop, DFMT, DFMT, fmul
___divdf3:
        jsr     r1,fpdo
        .word   binop, DFMT, DFMT, fdiv
___extendsfdf2:
        jsr     r1,fpdo
        .word   unop, FFMT, DFMT, 0
___truncdfsf2:
        jsr     r1,fpdo
        .word   unop, DFMT, FFMT, 0
___fixsfsi:
        jsr     r1,fpdo
        .word   ftoi, FFMT, 32., 1
___fixunssfsi:
        jsr     r1,fpdo
        .word   ftoi, FFMT, 32., 0
___fixsfdi:
        jsr     r1,fpdo
        .word   ftoi, FFMT, 64., 1
___fixunssfdi:
        jsr     r1,fpdo
        .word   ftoi, FFMT, 64., 0
___fixdfsi:
        jsr     r1,fpdo
        .word   ftoi, DFMT, 32., 1
___fixunsdfsi:
        jsr     r1,fpdo
        .word   ftoi, DFMT, 32., 0
___fixdfdi:
        jsr     r1,fpdo
        .word   ftoi, DFMT, 64., 1
___fixunsdfdi:
        jsr     r1,fpdo
        .word   ftoi, DFMT, 64., 0
___floatsisf:
        jsr     r1,fpdo
        .word   itof, 2, FFMT, 1
___floatunsisf:
        jsr     r1,fpdo
        .word   itof, 2, FFMT, 0
___floatdisf:
        jsr     r1,fpdo
        .word   itof, 4, FFMT, 1
___floatundisf:
        jsr     r1,fpdo
        .word   itof, 4, FFMT, 0
___floatsidf:
        jsr     r1,fpdo
        .word   itof, 2, DFMT, 1
___floatunsidf:
        jsr     r1,fpdo
        .word   itof, 2, DFMT, 0
___floatdidf:
        jsr     r1,fpdo
        .word   itof, 4, DFMT, 1
___floatundidf:
        jsr     r1,fpdo
        .word   itof, 4, DFMT, 0

; the comparisons: jsr r1,fcmp and the words of a value, the result when a
; NaN is in it (unordered), and 1 for __unord (only that)
___eqsf2:
        jsr     r1,fcmp
        .word   2, 1, 0
___nesf2:
        jsr     r1,fcmp
        .word   2, 1, 0
___ltsf2:
        jsr     r1,fcmp
        .word   2, 1, 0
___lesf2:
        jsr     r1,fcmp
        .word   2, 1, 0
___gtsf2:
        jsr     r1,fcmp
        .word   2, -1, 0
___gesf2:
        jsr     r1,fcmp
        .word   2, -1, 0
___unordsf2:
        jsr     r1,fcmp
        .word   2, 1, 1
___eqdf2:
        jsr     r1,fcmp
        .word   4, 1, 0
___nedf2:
        jsr     r1,fcmp
        .word   4, 1, 0
___ltdf2:
        jsr     r1,fcmp
        .word   4, 1, 0
___ledf2:
        jsr     r1,fcmp
        .word   4, 1, 0
___gtdf2:
        jsr     r1,fcmp
        .word   4, -1, 0
___gedf2:
        jsr     r1,fcmp
        .word   4, -1, 0
___unorddf2:
        jsr     r1,fcmp
        .word   4, 1, 1

; ---- the frame, R2-R4 saved, the four words; then to the driver
fpdo:   tst     (sp)+                   ; (R1's value: free)
        mov     r5,-(sp)
        mov     sp,r5                   ; 2(r5) the return, 4(r5) the arguments
        sub     #NLOC,sp
        mov     r2,-(sp)
        mov     r3,-(sp)
        mov     r4,-(sp)
        mov     (r1)+,r0
        mov     (r1)+,FMT(r5)
        mov     (r1)+,RFMT(r5)
        mov     (r1),CORE(r5)
        jmp     (r0)

; the end: R2-R4 back (not R2 and R3 under a result of four words)
fpexit: mov     -NLOC-6(r5),r4
        cmp     RESW(r5),#4
        beq     1$
        mov     -NLOC-4(r5),r3
        mov     -NLOC-2(r5),r2
1$:     mov     r5,sp
        mov     (sp)+,r5
        rts     pc

; a op b: unpacked into UA and UB; a NaN is the result, else the operation
binop:  mov     RFMT(r5),r0
        mov     TNW(r0),RESW(r5)
        mov     r5,r0
        add     #4,r0                   ; a
        mov     r5,r4
        add     #UA,r4
        jsr     pc,unpack
        mov     FMT(r5),r0
        mov     TNW(r0),r0
        asl     r0
        add     r5,r0
        add     #4,r0                   ; b, after a
        mov     r5,r4
        add     #UB,r4
        jsr     pc,unpack
        mov     #UA,r0
        cmp     UA+UKIND(r5),#KNAN
        beq     bonan
        mov     #UB,r0
        cmp     UB+UKIND(r5),#KNAN
        beq     bonan
        jsr     pc,@CORE(r5)
        br      bopack
bonan:  add     r5,r0
        jsr     pc,tour
bopack: mov     r5,r4
        add     #UR,r4
        jsr     pc,pack
        jmp     fpexit

; a value to the other format (exact, or rounded once)
unop:   mov     RFMT(r5),r0
        mov     TNW(r0),RESW(r5)
        mov     r5,r0
        add     #4,r0
        mov     r5,r4
        add     #UA,r4
        jsr     pc,unpack
        mov     r5,r0
        add     #UA,r0
        jsr     pc,tour
        br      bopack

; the U at (R0) to UR
tour:   mov     r5,r1
        add     #UR,r1
        mov     #7,r2
1$:     mov     (r0)+,(r1)+
        sob     r2,1$
        rts     pc

; ---- the value at (R0), of the format FMT(r5), unpacked into the U at (R4)
unpack: mov     r4,-(sp)                ; (the U)
        mov     FMT(r5),r4
        mov     r0,r1
        cmp     TNW(r4),#4
        beq     1$
        clr     RAW(r5)
        clr     RAW+2(r5)
        mov     (r1)+,RAW+4(r5)
        mov     (r1),RAW+6(r5)
        br      2$
1$:     mov     (r1)+,RAW(r5)
        mov     (r1)+,RAW+2(r5)
        mov     (r1)+,RAW+4(r5)
        mov     (r1),RAW+6(r5)
2$:     mov     r5,r1
        add     #RAW,r1
        add     TEOFF(r4),r1            ; the word of the sign and the exponent
        mov     (sp),r2
        mov     (r1),r0
        bic     #77777,r0
        mov     r0,USIGN(r2)
        mov     (r1),r0
        bic     #100000,r0
        ash     TNESH(r4),r0            ; the exponent field
        mov     r0,TEXP(r5)
        bic     TEMASK(r4),(r1)         ; the fraction alone
        mov     TS(r4),r4
        mov     RAW(r5),r0
        mov     RAW+2(r5),r1
        mov     RAW+4(r5),r2
        mov     RAW+6(r5),r3
3$:     asl     r3                      ; the fraction up to bit 61
        rol     r2
        rol     r1
        rol     r0
        sob     r4,3$
        mov     FMT(r5),r4
        cmp     TEXP(r5),TMAXE(r4)
        bne     5$
        mov     (sp)+,r4                ; an infinity, or a NaN (a fraction)
        mov     #KINF,UKIND(r4)
        mov     r0,-(sp)
        bis     r1,(sp)
        bis     r2,(sp)
        bis     r3,(sp)
        tst     (sp)+
        beq     9$
        mov     #KNAN,UKIND(r4)
        br      9$
5$:     tst     TEXP(r5)
        bne     7$
        mov     r0,-(sp)                ; 0, or a subnormal
        bis     r1,(sp)
        bis     r2,(sp)
        bis     r3,(sp)
        tst     (sp)+
        bne     6$
        mov     (sp)+,r4
        mov     #KZERO,UKIND(r4)
        br      9$
6$:     mov     #1,TEXP(r5)             ; a subnormal: normalized
        sub     TBIAS(r4),TEXP(r5)
61$:    bit     #40000,r0
        bne     8$
        asl     r3
        rol     r2
        rol     r1
        rol     r0
        dec     TEXP(r5)
        br      61$
7$:     bis     #40000,r0               ; the implicit bit
        sub     TBIAS(r4),TEXP(r5)
8$:     mov     (sp)+,r4
        mov     #KFIN,UKIND(r4)
        mov     TEXP(r5),UEXP(r4)
9$:     mov     r0,USIG(r4)
        mov     r1,USIG+2(r4)
        mov     r2,USIG+4(r4)
        mov     r3,USIG+6(r4)
        rts     pc

; ---- the U at (R4) packed into the format RFMT(r5), rounded to nearest
; even: the value in R0-R3 (a float in R0:R1). The significand goes down to
; the format's bits (and further for a subnormal); the bits shifted out
; decide the rounding; the exponent field is added on (with the implicit
; bit: a carry of the rounding goes on into it)
pack:   mov     USIGN(r4),PSIGN(r5)
        clr     PNORND(r5)
        clr     PHALF(r5)
        clr     PSTK(r5)
        mov     RFMT(r5),r1
        mov     TS(r1),r2               ; the shift
        mov     UKIND(r4),r0
        cmp     r0,#KFIN
        beq     3$
        clr     PBASE(r5)
        tst     r0
        beq     2$                      ; 0
        mov     TMAXE(r1),r0
        cmp     UKIND(r4),#KINF
        beq     1$
        dec     r0                      ; a NaN: its fraction, quiet
        ash     TESH(r1),r0
        mov     r0,PBASE(r5)
        inc     PNORND(r5)
        mov     r2,TEXP(r5)
        mov     USIG(r4),r0
        bis     #60000,r0               ; (the implicit bit and the quiet one)
        mov     USIG+2(r4),r1
        mov     USIG+4(r4),r2
        mov     USIG+6(r4),r3
        br      5$
1$:     ash     TESH(r1),r0             ; an infinity: the largest exponent
        mov     r0,PBASE(r5)
2$:     clr     r0
        clr     r1
        clr     r2
        clr     r3
        jbr     8$
3$:     mov     UEXP(r4),r0
        add     TBIAS(r1),r0            ; the biased exponent
        cmp     r0,TMAXE(r1)
        blt     4$
        mov     TMAXE(r1),r0            ; too large: an infinity
        br      1$
4$:     mov     r2,TEXP(r5)
        tst     r0
        bgt     41$
        neg     r0                      ; 0 or less: a subnormal, 1 - E more
        inc     r0
        add     r0,TEXP(r5)
        cmp     TEXP(r5),#70.
        blos    42$
        mov     #70.,TEXP(r5)
42$:    clr     PBASE(r5)
        br      43$
41$:    dec     r0
        ash     TESH(r1),r0
        mov     r0,PBASE(r5)
43$:    mov     USIG(r4),r0
        mov     USIG+2(r4),r1
        mov     USIG+4(r4),r2
        mov     USIG+6(r4),r3
5$:     mov     TEXP(r5),r4
6$:     bis     PHALF(r5),PSTK(r5)
        clr     PHALF(r5)
        clc
        ror     r0
        ror     r1
        ror     r2
        ror     r3
        adc     PHALF(r5)
        sob     r4,6$
        tst     PNORND(r5)
        bne     8$
        tst     PHALF(r5)
        beq     8$
        tst     PSTK(r5)
        bne     7$
        bit     #1,r3
        beq     8$
7$:     add     #1,r3
        adc     r2
        adc     r1
        adc     r0
8$:     mov     RFMT(r5),r4
        cmp     TNW(r4),#4
        bne     9$
        add     PBASE(r5),r0
        bis     PSIGN(r5),r0
        rts     pc
9$:     add     PBASE(r5),r2
        bis     PSIGN(r5),r2
        mov     r2,r0
        mov     r3,r1
        rts     pc

; ---- the operations: UA and UB (no NaN) into UR

; the quiet NaN of an invalid operation
defnan: mov     #KNAN,UR+UKIND(r5)
        clr     UR+USIGN(r5)
        clr     UR+USIG(r5)
        clr     UR+USIG+2(r5)
        clr     UR+USIG+4(r5)
        clr     UR+USIG+6(r5)
        rts     pc

; a - b, a + b
fsub:   add     #100000,UB+USIGN(r5)    ; -b
fadd:   cmp     UA+UKIND(r5),#KINF
        bne     1$
        cmp     UB+UKIND(r5),#KINF
        jne     faa
        cmp     UA+USIGN(r5),UB+USIGN(r5)
        jeq     faa
        br      defnan                  ; inf - inf
1$:     cmp     UB+UKIND(r5),#KINF
        jeq     fab
        tst     UA+UKIND(r5)
        bne     2$
        tst     UB+UKIND(r5)
        jne     fab
        mov     UB+USIGN(r5),r0         ; 0 + 0: -0 only for -0 + -0
        com     r0
        mov     UA+USIGN(r5),r1
        bic     r0,r1
        clr     UR+UKIND(r5)
        mov     r1,UR+USIGN(r5)
        rts     pc
2$:     tst     UB+UKIND(r5)
        jeq     faa
        cmp     UA+UEXP(r5),UB+UEXP(r5) ; a the larger
        bgt     fago
        blt     faswap
        cmp     UA+USIG(r5),UB+USIG(r5)
        bhi     fago
        blo     faswap
        cmp     UA+USIG+2(r5),UB+USIG+2(r5)
        bhi     fago
        blo     faswap
        cmp     UA+USIG+4(r5),UB+USIG+4(r5)
        bhi     fago
        blo     faswap
        cmp     UA+USIG+6(r5),UB+USIG+6(r5)
        bhis    fago
faswap: mov     r5,r0
        add     #UA,r0
        mov     r5,r1
        add     #UB,r1
        mov     #7,r2
3$:     mov     (r0),r3
        mov     (r1),(r0)+
        mov     r3,(r1)+
        sob     r2,3$
fago:   mov     UA+UEXP(r5),r4          ; b down to a's exponent
        sub     UB+UEXP(r5),r4
        mov     UB+USIG(r5),r0
        mov     UB+USIG+2(r5),r1
        mov     UB+USIG+4(r5),r2
        mov     UB+USIG+6(r5),r3
        clr     PSTK(r5)
        tst     r4
        beq     5$
        cmp     r4,#65.
        blos    4$
        mov     #65.,r4
4$:     clc
        ror     r0
        ror     r1
        ror     r2
        ror     r3
        adc     PSTK(r5)
        sob     r4,4$
        tst     PSTK(r5)
        beq     5$
        bis     #1,r3                   ; (sticky)
5$:     mov     UA+UEXP(r5),r4
        cmp     UA+USIGN(r5),UB+USIGN(r5)
        bne     fasub
        add     UA+USIG+6(r5),r3        ; the same signs: the sum
        adc     r2
        adc     r1
        adc     r0
        add     UA+USIG+4(r5),r2
        adc     r1
        adc     r0
        add     UA+USIG+2(r5),r1
        adc     r0
        add     UA+USIG(r5),r0
        bit     #100000,r0
        beq     fadone
        clc                             ; past bit 62: one down
        ror     r0
        ror     r1
        ror     r2
        ror     r3
        bcc     6$
        bis     #1,r3
6$:     inc     r4
        br      fadone
fasub:  sub     UA+USIG+6(r5),r3        ; b - a, then negated
        sbc     r2
        sbc     r1
        sbc     r0
        sub     UA+USIG+4(r5),r2
        sbc     r1
        sbc     r0
        sub     UA+USIG+2(r5),r1
        sbc     r0
        sub     UA+USIG(r5),r0
        com     r0
        com     r1
        com     r2
        com     r3
        add     #1,r3
        adc     r2
        adc     r1
        adc     r0
        mov     r0,-(sp)
        bis     r1,(sp)
        bis     r2,(sp)
        bis     r3,(sp)
        tst     (sp)+
        bne     7$
        clr     UR+UKIND(r5)            ; x - x is +0
        clr     UR+USIGN(r5)
        rts     pc
7$:     bit     #40000,r0               ; up to bit 62
        bne     fadone
        asl     r3
        rol     r2
        rol     r1
        rol     r0
        dec     r4
        br      7$
fadone: mov     #KFIN,UR+UKIND(r5)
        mov     UA+USIGN(r5),UR+USIGN(r5)
urset:  mov     r4,UR+UEXP(r5)
        mov     r0,UR+USIG(r5)
        mov     r1,UR+USIG+2(r5)
        mov     r2,UR+USIG+4(r5)
        mov     r3,UR+USIG+6(r5)
        rts     pc
faa:    mov     r5,r0
        add     #UA,r0
        jbr     tour
fab:    mov     r5,r0
        add     #UB,r0
        jbr     tour

; the sign of a product or a quotient into UR; R4 the kind of a, R3 of b
xsign:  mov     UA+USIGN(r5),r0
        mov     UB+USIGN(r5),r1
        xor     r1,r0
        mov     r0,UR+USIGN(r5)
        mov     UA+UKIND(r5),r4
        mov     UB+UKIND(r5),r3
        rts     pc

; a * b
fmul:   jsr     pc,xsign
        cmp     r4,#KINF
        bne     1$
        tst     r3
        jeq     defnan                  ; inf * 0
        jbr      urinf
1$:     cmp     r3,#KINF
        bne     2$
        tst     r4
        jeq     defnan
        jbr      urinf
2$:     tst     r4
        jeq     urzero
        tst     r3
        jeq     urzero
        mov     UA+UEXP(r5),r4
        add     UB+UEXP(r5),r4
        mov     r4,TEXP(r5)
        mov     r5,r0                   ; the product (8 words) 0
        add     #PROD,r0
        mov     #8.,r1
3$:     clr     (r0)+
        sob     r1,3$
        mov     UB+USIG(r5),r0          ; b a bit at a time, from the lowest:
        mov     UB+USIG+2(r5),r1        ; a added to the high half, the whole
        mov     UB+USIG+4(r5),r2        ; down one (under 2^63 each: no carry
        mov     UB+USIG+6(r5),r3        ; out of the sum)
        mov     #64.,r4
4$:     clc
        ror     r0
        ror     r1
        ror     r2
        ror     r3
        bcc     5$
        add     UA+USIG+6(r5),PROD+6(r5)
        adc     PROD+4(r5)
        adc     PROD+2(r5)
        adc     PROD(r5)
        add     UA+USIG+4(r5),PROD+4(r5)
        adc     PROD+2(r5)
        adc     PROD(r5)
        add     UA+USIG+2(r5),PROD+2(r5)
        adc     PROD(r5)
        add     UA+USIG(r5),PROD(r5)
5$:     clc
        ror     PROD(r5)
        ror     PROD+2(r5)
        ror     PROD+4(r5)
        ror     PROD+6(r5)
        ror     PROD+8.(r5)
        ror     PROD+10.(r5)
        ror     PROD+12.(r5)
        ror     PROD+14.(r5)
        dec     r4
        jne     4$
        mov     TEXP(r5),r4             ; the leading bit at 125 or 124: to 126
        bit     #20000,PROD(r5)
        beq     6$
        inc     r4
        br      7$
6$:     jsr     pc,prodl
7$:     jsr     pc,prodl
        mov     PROD+8.(r5),r0          ; the low half: sticky
        bis     PROD+10.(r5),r0
        bis     PROD+12.(r5),r0
        bis     PROD+14.(r5),r0
        beq     8$
        bis     #1,PROD+6(r5)
8$:     mov     #KFIN,UR+UKIND(r5)
        mov     PROD(r5),r0
        mov     PROD+2(r5),r1
        mov     PROD+4(r5),r2
        mov     PROD+6(r5),r3
        jbr     urset

; the product one bit up
prodl:  asl     PROD+14.(r5)
        rol     PROD+12.(r5)
        rol     PROD+10.(r5)
        rol     PROD+8.(r5)
        rol     PROD+6(r5)
        rol     PROD+4(r5)
        rol     PROD+2(r5)
        rol     PROD(r5)
        rts     pc

urinf:  mov     #KINF,UR+UKIND(r5)
        rts     pc
urzero: clr     UR+UKIND(r5)
        rts     pc

; a / b
fdiv:   jsr     pc,xsign
        cmp     r4,#KINF
        bne     1$
        cmp     r3,#KINF
        jeq     defnan                  ; inf / inf
        br      urinf
1$:     cmp     r3,#KINF
        beq     urzero
        tst     r4
        bne     2$
        tst     r3
        jeq     defnan                  ; 0 / 0
        br      urzero
2$:     tst     r3
        beq     urinf                   ; x / 0
        mov     UA+UEXP(r5),TEXP(r5)
        sub     UB+UEXP(r5),TEXP(r5)
        mov     UA+USIG(r5),r0          ; the remainder: a, in [b, 2b)
        mov     UA+USIG+2(r5),r1
        mov     UA+USIG+4(r5),r2
        mov     UA+USIG+6(r5),r3
        jsr     pc,cmprb
        bhis    3$
        asl     r3
        rol     r2
        rol     r1
        rol     r0
        dec     TEXP(r5)
3$:     clr     PROD(r5)                ; the quotient, 63 bits
        clr     PROD+2(r5)
        clr     PROD+4(r5)
        clr     PROD+6(r5)
        mov     #63.,r4
4$:     asl     PROD+6(r5)
        rol     PROD+4(r5)
        rol     PROD+2(r5)
        rol     PROD(r5)
        jsr     pc,cmprb
        blo     5$
        sub     UB+USIG+6(r5),r3
        sbc     r2
        sbc     r1
        sbc     r0
        sub     UB+USIG+4(r5),r2
        sbc     r1
        sbc     r0
        sub     UB+USIG+2(r5),r1
        sbc     r0
        sub     UB+USIG(r5),r0
        bis     #1,PROD+6(r5)
5$:     asl     r3
        rol     r2
        rol     r1
        rol     r0
        sob     r4,4$
        bis     r1,r0                   ; a remainder: sticky
        bis     r2,r0
        bis     r3,r0
        beq     6$
        bis     #1,PROD+6(r5)
6$:     mov     TEXP(r5),r4
        mov     #KFIN,UR+UKIND(r5)
        mov     PROD(r5),r0
        mov     PROD+2(r5),r1
        mov     PROD+4(r5),r2
        mov     PROD+6(r5),r3
        jbr     urset

; R0-R3 against b's significand, unsigned: the flags as for cmp r,b
cmprb:  cmp     r0,UB+USIG(r5)
        bne     1$
        cmp     r1,UB+USIG+2(r5)
        bne     1$
        cmp     r2,UB+USIG+4(r5)
        bne     1$
        cmp     r3,UB+USIG+6(r5)
1$:     rts     pc

; ---- an integer (FMT(r5) words; CORE(r5): signed) to the format RFMT(r5)
itof:   mov     RFMT(r5),r0
        mov     TNW(r0),RESW(r5)
        clr     r0
        clr     r1
        cmp     FMT(r5),#4
        bne     1$
        mov     4(r5),r0
        mov     6(r5),r1
        mov     8.(r5),r2
        mov     10.(r5),r3
        br      2$
1$:     mov     4(r5),r2
        mov     6(r5),r3
        tst     CORE(r5)
        beq     2$
        tst     r2
        bpl     2$
        com     r0                      ; (its sign extended)
        com     r1
2$:     clr     UR+USIGN(r5)
        tst     CORE(r5)
        beq     3$
        tst     r0
        bpl     3$
        jsr     pc,neg64
        mov     #100000,UR+USIGN(r5)
3$:     mov     r0,r4
        bis     r1,r4
        bis     r2,r4
        bis     r3,r4
        bne     4$
        clr     UR+UKIND(r5)            ; 0
        jbr     bopack
4$:     mov     #62.,r4
        tst     r0
        bpl     5$
        clc                             ; 2^63 or more: one down (sticky)
        ror     r0
        ror     r1
        ror     r2
        ror     r3
        bcc     41$
        bis     #1,r3
41$:    inc     r4
        br      6$
5$:     bit     #40000,r0               ; up to bit 62
        bne     6$
        asl     r3
        rol     r2
        rol     r1
        rol     r0
        dec     r4
        br      5$
6$:     mov     #KFIN,UR+UKIND(r5)
        jsr     pc,urset
        jbr     bopack

; R0-R3 negated
neg64:  com     r0
        com     r1
        com     r2
        com     r3
        add     #1,r3
        adc     r2
        adc     r1
        adc     r0
        rts     pc

; ---- the format FMT(r5) to an integer of RFMT(r5) bits (CORE(r5): signed),
; toward 0; out of range the nearest end (a NaN by its sign); an unsigned one
; 0 below
ftoi:   mov     #2,RESW(r5)
        cmp     RFMT(r5),#64.
        bne     1$
        mov     #4,RESW(r5)
1$:     mov     r5,r0
        add     #4,r0
        mov     r5,r4
        add     #UA,r4
        jsr     pc,unpack
        clr     r0
        clr     r1
        clr     r2
        clr     r3
        mov     UA+UKIND(r5),r4
        beq     fidone                  ; 0
        tst     CORE(r5)
        bne     fisgn
        cmp     r4,#KNAN                ; unsigned
        beq     fiones
        tst     UA+USIGN(r5)
        bne     fidone
        cmp     r4,#KINF
        beq     fiones
        tst     UA+UEXP(r5)
        blt     fidone
        cmp     UA+UEXP(r5),RFMT(r5)
        bge     fiones
        br      fishft
fisgn:  cmp     r4,#KINF
        bge     fisat
        tst     UA+UEXP(r5)
        blt     fidone
        mov     RFMT(r5),r4
        dec     r4
        cmp     UA+UEXP(r5),r4
        bge     fisat
fishft: mov     UA+USIG(r5),r0          ; down to the units
        mov     UA+USIG+2(r5),r1
        mov     UA+USIG+4(r5),r2
        mov     UA+USIG+6(r5),r3
        mov     #62.,r4
        sub     UA+UEXP(r5),r4
        beq     3$
        bpl     2$
        asl     r3                      ; (2^63 or more, unsigned: one up)
        rol     r2
        rol     r1
        rol     r0
        br      3$
2$:     clc
        ror     r0
        ror     r1
        ror     r2
        ror     r3
        sob     r4,2$
3$:     tst     CORE(r5)
        beq     fidone
        tst     UA+USIGN(r5)
        beq     fidone
        jsr     pc,neg64
        br      fidone
fisat:  mov     #77777,r0               ; the largest, or the smallest
        mov     #-1,r1
        mov     #-1,r2
        mov     #-1,r3
        tst     UA+USIGN(r5)
        beq     4$
        mov     #100000,r0
        clr     r1
        clr     r2
        clr     r3
4$:     cmp     RFMT(r5),#64.
        beq     fidone
        mov     r0,r2                   ; (32 bits: those two)
        mov     r1,r3
        br      fidone
fiones: mov     #-1,r0
        mov     #-1,r1
        mov     #-1,r2
        mov     #-1,r3
fidone: cmp     RFMT(r5),#64.
        beq     5$
        mov     r2,r0
        mov     r3,r1
5$:     jmp     fpexit

; ---- comparisons, as libgcc's: <0, 0, >0 as a < b, a == b, a > b (+0 and
; -0 equal), or the unordered value when a NaN is in it; the words after
; the jsr: a value's words, the unordered value, 1 for __unord
fcmp:   tst     (sp)+                   ; (R1's value)
        mov     r2,-(sp)
        mov     r3,-(sp)
        mov     r4,-(sp)
        mov     (r1)+,r4                ; the words
        mov     sp,r2
        add     #8.,r2                  ; a
        mov     r4,r3
        asl     r3
        add     r2,r3                   ; b
        mov     r2,r0
        jsr     pc,isnan
        bcs     8$
        mov     r3,r0
        jsr     pc,isnan
        bcs     8$
        clr     r0
        tst     2(r1)
        bne     9$                      ; __unord: ordered
        mov     (r2),r0                 ; both 0?
        bis     (r3),r0
        bic     #100000,r0
        mov     r4,-(sp)
        mov     r2,-(sp)
        mov     r3,-(sp)
1$:     dec     4(sp)
        beq     2$
        add     #2,2(sp)
        add     #2,(sp)
        bis     @2(sp),r0
        bis     @(sp),r0
        br      1$
2$:     add     #6,sp
        tst     r0
        beq     9$
        bit     #100000,(r2)
        beq     4$
        bit     #100000,(r3)
        bne     3$
        mov     #-1,r0                  ; a negative, b not
        br      9$
3$:     mov     r2,r0                   ; both negative: b against a
        mov     r3,r2
        mov     r0,r3
        br      5$
4$:     bit     #100000,(r3)
        beq     5$
        mov     #1,r0                   ; b negative, a not
        br      9$
5$:     cmp     (r2)+,(r3)+             ; as unsigned integers
        bhi     6$
        blo     7$
        sob     r4,5$
        clr     r0
        br      9$
6$:     mov     #1,r0
        br      9$
7$:     mov     #-1,r0
        br      9$
8$:     mov     (r1),r0                 ; unordered
9$:     mov     (sp)+,r4
        mov     (sp)+,r3
        mov     (sp)+,r2
        rts     pc

; C set when the value at (R0) (R4 words) is a NaN
isnan:  mov     r1,-(sp)
        mov     (r0)+,r1
        bic     #100000,r1
        mov     #77600,-(sp)            ; the infinity's high word
        cmp     r4,#4
        bne     1$
        mov     #77760,(sp)
1$:     cmp     r1,(sp)+
        bhi     3$
        blo     4$
        mov     r4,r1                   ; the infinity's, or a NaN's
        dec     r1
2$:     tst     (r0)+
        bne     3$
        sob     r1,2$
4$:     mov     (sp)+,r1
        clc
        rts     pc
3$:     mov     (sp)+,r1
        sec
        rts     pc

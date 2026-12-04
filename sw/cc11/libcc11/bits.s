; bits.s - libcc11: GCC's __builtin_clz, __builtin_ctz and __builtin_ffs
; (docs/cc11.md section 4)
;
; cc11's calling convention: the argument on the stack (an int, a long or a
; long long), the result in R0; R1 may change, R2-R5 are kept.
;   clz: the zero bits above the highest one (all the bits for 0)
;   ctz: the zero bits below the lowest one (all the bits for 0)
;   ffs: 1 + the place of the lowest one bit, 0 for 0
        .case
        .text
        .globl  ___clzhi2, ___clzsi2, ___clzdi2
        .globl  ___ctzhi2, ___ctzsi2, ___ctzdi2
        .globl  ___ffshi2, ___ffssi2, ___ffsdi2

___clzhi2:
        mov     #1,r0                   ; the words of the argument
        br      clz
___clzsi2:
        mov     #2,r0
        br      clz
___clzdi2:
        mov     #4,r0
clz:    mov     r2,-(sp)
        mov     r3,-(sp)
        mov     r0,r2
        mov     sp,r1
        add     #6,r1                   ; the argument, its highest word first
        clr     r0
1$:     mov     (r1)+,r3
        bne     2$
        add     #16.,r0
        sob     r2,1$
        br      4$
2$:     tst     r3
        bmi     4$
3$:     inc     r0
        asl     r3
        bpl     3$
4$:     mov     (sp)+,r3
        mov     (sp)+,r2
        rts     pc

___ctzhi2:
        mov     #1,r0                   ; the words, and R1: ffs or not
        clr     r1
        br      ctz
___ctzsi2:
        mov     #2,r0
        clr     r1
        br      ctz
___ctzdi2:
        mov     #4,r0
        clr     r1
        br      ctz
___ffshi2:
        mov     #1,r0
        mov     #1,r1
        br      ctz
___ffssi2:
        mov     #2,r0
        mov     #1,r1
        br      ctz
___ffsdi2:
        mov     #4,r0
        mov     #1,r1
ctz:    mov     r2,-(sp)
        mov     r3,-(sp)
        mov     r1,-(sp)                ; (ffs)
        mov     r0,r2
        mov     sp,r1
        add     #8.,r1                  ; the argument
        add     r0,r1
        add     r0,r1                   ; past its lowest word
        clr     r0
1$:     mov     -(r1),r3
        bne     2$
        add     #16.,r0
        sob     r2,1$
        tst     (sp)                    ; 0: ffs gives 0
        beq     4$
        clr     r0
        br      4$
2$:     bit     #1,r3
        bne     3$
        inc     r0
        clc
        ror     r3
        br      2$
3$:     add     (sp),r0                 ; (ffs: one more)
4$:     tst     (sp)+
        mov     (sp)+,r3
        mov     (sp)+,r2
        rts     pc

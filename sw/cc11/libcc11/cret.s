; cret.s - the common return of the functions that keep locals in R2-R4
; (docs/cc11.md section 4: the optimizer, stage 3)
;
; Such a function saves R2 (R3, R4) right below its frame pointer: R2 at
; -2(r5), R3 at -4(r5), R4 at -6(r5); its return is `jmp __cretN`, which takes
; them back, removes the frame and returns. R0 and R1 (the result) are kept.
        .case
        .text
        .globl  __cret1, __cret2, __cret3

__cret3: mov    -6(r5),r4
__cret2: mov    -4(r5),r3
__cret1: mov    -2(r5),r2
        mov     r5,sp
        mov     (sp)+,r5
        rts     pc

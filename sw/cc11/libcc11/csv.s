; csv.s - the common entry of the functions that keep locals in R2-R4, with
; -Os (docs/cc11.md section 4: the optimizer), the pair of cret.s
;
; `jsr r5,__csvN` in place of mov r5,-(sp); mov sp,r5; mov r2,-(sp)... (N
; registers: 2 words in place of 2 + N): JSR pushes the caller's R5 and
; puts the return address into R5; here R5 becomes the frame pointer and
; R2 (R3, R4) go right below it, as cret.s takes them back. R0 is free at a
; function's entry (its arguments are on the stack). Three instructions
; more than the prologue written out: smaller, a little slower.
        .case
        .text
        .globl  __csv1, __csv2, __csv3

__csv3: mov     r5,r0
        mov     sp,r5
        mov     r2,-(sp)
        mov     r3,-(sp)
        mov     r4,-(sp)
        jmp     (r0)

__csv2: mov     r5,r0
        mov     sp,r5
        mov     r2,-(sp)
        mov     r3,-(sp)
        jmp     (r0)

__csv1: mov     r5,r0
        mov     sp,r5
        mov     r2,-(sp)
        jmp     (r0)

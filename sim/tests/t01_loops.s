; Backward loops, subroutines, recursion and MARK
;
; EXPECT res1 67       ; sum 1..10 = 55.
; EXPECT res2 144      ; count up to 100.
; EXPECT res3 77       ; 7 x 9 = 63.
; EXPECT res4 11660    ; 7! = 5040.
; EXPECT res5 5555     ; 1234 + 4321 (octal)
; EXPECT res6 333      ; 111 + 222 via MARK
; EXPECT res7 stack    ; SP restored after MARK

        . = 1000
start:  mov #stack, sp

; 1) SOB: sum 1..10
        clr r0
        mov #10., r1
l1:     add r1, r0
        sob r1, l1
        mov r0, @#res1

; 2) Loop with CMP and a backward BNE
        clr r2
l2:     inc r2
        cmp r2, #100.
        bne l2
        mov r2, @#res2

; 3) Nested loops
        clr r3
        mov #7, r4
l3o:    mov #9., r5
l3i:    inc r3
        sob r5, l3i
        sob r4, l3o
        mov r3, @#res3

; 4) Recursive factorial with JSR PC / RTS PC
        mov #7, r0
        jsr pc, fact
        mov r1, @#res4

; 5) JSR R5 with inline arguments
        jsr r5, addarg
        .word 1234, 4321
        mov r0, @#res5

; 6) Calling convention with MARK (the MARK instruction runs on the stack)
        mov r5, -(sp)
        mov #111, -(sp)
        mov #222, -(sp)
        mov #006402, -(sp)      ; MARK 2
        mov sp, r5
        jsr pc, msub
        mov r0, @#res6
        mov sp, @#res7
        halt

; r0 = n -> r1 = n!
fact:   cmp r0, #1
        bgt frec
        mov #1, r1
        rts pc
frec:   mov r0, -(sp)
        dec r0
        jsr pc, fact
        mov (sp)+, r0
        mov r1, r2              ; r1 = r1 * r0 by repeated addition
        mov r0, r3
        dec r3
        beq fdone
fmul:   add r2, r1
        sob r3, fmul
fdone:  rts pc

addarg: mov (r5)+, r0
        add (r5)+, r0
        rts r5

msub:   mov 2(r5), r0           ; second argument
        add 4(r5), r0           ; first argument
        rts r5                  ; jumps to the MARK on the stack

        . = 3000
stack:
        . = 4000
res1:   .word 0
res2:   .word 0
res3:   .word 0
res4:   .word 0
res5:   .word 0
res6:   .word 0
res7:   .word 0

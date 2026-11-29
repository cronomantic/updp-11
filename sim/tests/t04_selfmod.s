; Self-modifying code
;
; EXPECT res1 1        ; the next instruction was rewritten (INC R1)
; EXPECT res2 2        ; an instruction a few words ahead
; EXPECT res3 17       ; a loop that rewrites its own immediate: 5+4+3+2+1
; EXPECT res4 7        ; a far instruction (outside the 16-word window)

        . = 1000
start:  mov #stack, sp

; 1) The instruction right after the store
        clr r1
        mov #005201, @#p1       ; INC R1
p1:     nop
        mov r1, @#res1

; 2) A few words ahead
        clr r2
        mov #005202, p2         ; INC R2 (PC-relative)
        nop
        nop
        nop
p2:     nop
        inc r2
        mov r2, @#res2

; 3) Loop that rewrites the immediate of its own ADD
        clr r3
        mov #5, r0
l3:     mov r0, @#l3add+2
l3add:  add #0, r3
        sob r0, l3
        mov r3, @#res3

; 4) A far instruction, not fetched yet (outside the 16-word window).
;    It is reached linearly, through 40 NOPs.
        clr r4
        mov #012704, @#p4       ; MOV #7, R4 (the next word is already 7)
        .word 240, 240, 240, 240, 240, 240, 240, 240
        .word 240, 240, 240, 240, 240, 240, 240, 240
        .word 240, 240, 240, 240, 240, 240, 240, 240
        .word 240, 240, 240, 240, 240, 240, 240, 240
        .word 240, 240, 240, 240, 240, 240, 240, 240
p4:     nop
        .word 7
        mov r4, @#res4
        halt

        . = 3000
stack:
        . = 4000
res1:   .word 0
res2:   .word 0
res3:   .word 0
res4:   .word 0

; Interrupts, priority masking and WAIT
;
; Testbench generator: write (delay << 4) | priority to IRQ;
; the vector is the word at IVEC.
;
; EXPECT count 5
; EXPECT res1 1        ; with SPL 7 it does not arrive
; EXPECT res2 3        ; WAIT wakes up on the interrupt
; EXPECT res3 3        ; priority equal to the PSW's: not taken

IRQ  = 177400
IVEC = 177402

        . = 100
        .word isr, 340          ; the handler runs at priority 7

        . = 1000
start:  mov #stack, sp
        clr @#count
        mov #100, @#IVEC

; 1) Simple interrupt
        mov #0x144, @#IRQ       ; 20 cycles, priority 4
w1:     tst @#count
        beq w1

; 2) Masked with SPL 7, then the priority is lowered
        spl 7
        mov #0x054, @#IRQ       ; 5 cycles, priority 4
        mov #50., r0
w2:     sob r0, w2
        mov @#count, @#res1
        spl 0
        nop
w3:     cmp @#count, #2
        bne w3

; 3) WAIT
        mov #0x1006, @#IRQ      ; 256 cycles, priority 6
        wait
        mov @#count, @#res2

; 4) Request priority equal to the PSW's
        mtps #200               ; priority 4
        mov #0x024, @#IRQ       ; 2 cycles, priority 4
        mov #40., r0
w4:     sob r0, w4
        mov @#count, @#res3
        mtps #0
w5:     cmp @#count, #4
        bne w5

; 5) With the pipeline always full (back-to-back single micro-op instructions):
;    the interrupt must be taken within a few instructions, not at the end of the block
        mov #0x034, @#IRQ       ; 3 cycles, priority 4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
        inc r1
        inc r2
        inc r3
        inc r4
w6:     cmp @#count, #5
        bne w6
        halt

isr:    inc @#count
        mov 2(sp), @#last       ; interrupted PSW
        rti

        . = 3000
stack:
        . = 4000
count:  .word 0
last:   .word 0
res1:   .word 0
res2:   .word 0
res3:   .word 0

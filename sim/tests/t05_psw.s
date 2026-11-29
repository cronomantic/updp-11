; PSW mapped at 177776 (FFFE)
;
; EXPECT res1 17       ; MOV #17 to the PSW and read back
; EXPECT res2 340      ; MFPS after MOVB #340 to the low byte
; EXPECT res3 740      ; MOVB to the high byte: MOVB's flags end up in the low one
; EXPECT res4 740      ; the T bit cannot be set by writing the PSW
; EXPECT res5 1        ; CLR of the PSW and SEC

PSW = 177776

        . = 1000
start:  mov #stack, sp
        mov #17, @#PSW
        mov @#PSW, @#res1
        movb #340, @#PSW
        mfps @#res2
        movb #1, @#PSW+1
        mov @#PSW, @#res3
        bis #20, @#PSW
        mov @#PSW, @#res4
        clr @#PSW
        sec
        mov @#PSW, r0
        mov r0, @#res5
        halt

        . = 3000
stack:
        . = 4000
res1:   .word 0
res2:   .word 0
res3:   .word 0
res4:   .word 0
res5:   .word 0

; PSW mapeado en 177776 (FFFE)
;
; EXPECT res1 17       ; MOV #17 al PSW y lectura
; EXPECT res2 340      ; MFPS tras MOVB #340 al byte bajo
; EXPECT res3 740      ; MOVB al byte alto: los flags del MOVB quedan en el bajo
; EXPECT res4 740      ; el bit T no se puede poner escribiendo el PSW
; EXPECT res5 1        ; CLR del PSW y SEC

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

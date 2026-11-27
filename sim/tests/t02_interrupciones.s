; Interrupciones, enmascarado por prioridad y WAIT
;
; Generador del testbench: escribir en IRQ el valor (retardo << 4) | prioridad;
; el vector es la palabra de IVEC.
;
; EXPECT count 5
; EXPECT res1 1        ; con SPL 7 no llega
; EXPECT res2 3        ; WAIT despierta con la interrupción
; EXPECT res3 3        ; prioridad igual a la del PSW: no se acepta

IRQ  = 177400
IVEC = 177402

        . = 100
        .word isr, 340          ; el manejador corre con prioridad 7

        . = 1000
start:  mov #stack, sp
        clr @#count
        mov #100, @#IVEC

; 1) Interrupción simple
        mov #0x144, @#IRQ       ; 20 ciclos, prioridad 4
w1:     tst @#count
        beq w1

; 2) Enmascarada con SPL 7, luego se baja la prioridad
        spl 7
        mov #0x054, @#IRQ       ; 5 ciclos, prioridad 4
        mov #50., r0
w2:     sob r0, w2
        mov @#count, @#res1
        spl 0
        nop
w3:     cmp @#count, #2
        bne w3

; 3) WAIT
        mov #0x1006, @#IRQ      ; 256 ciclos, prioridad 6
        wait
        mov @#count, @#res2

; 4) Prioridad de la petición igual a la del PSW
        mtps #200               ; prioridad 4
        mov #0x024, @#IRQ       ; 2 ciclos, prioridad 4
        mov #40., r0
w4:     sob r0, w4
        mov @#count, @#res3
        mtps #0
w5:     cmp @#count, #4
        bne w5

; 5) Con el pipeline siempre lleno (instrucciones de una micro-op seguidas):
;    la interrupción debe entrar en pocas instrucciones, no al final del bloque
        mov #0x034, @#IRQ       ; 3 ciclos, prioridad 4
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
        mov 2(sp), @#last       ; PSW interrumpido
        rti

        . = 3000
stack:
        . = 4000
count:  .word 0
last:   .word 0
res1:   .word 0
res2:   .word 0
res3:   .word 0

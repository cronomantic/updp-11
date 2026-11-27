; Código automodificable
;
; EXPECT res1 1        ; la instrucción siguiente se reescribió (INC R1)
; EXPECT res2 2        ; una instrucción unas palabras más adelante
; EXPECT res3 17       ; un bucle que reescribe su propio inmediato: 5+4+3+2+1
; EXPECT res4 7        ; una instrucción lejos (fuera de la ventana de 16 palabras)

        . = 1000
start:  mov #stack, sp

; 1) La instrucción justo detrás del store
        clr r1
        mov #005201, @#p1       ; INC R1
p1:     nop
        mov r1, @#res1

; 2) Unas palabras más adelante
        clr r2
        mov #005202, p2         ; INC R2 (relativo al PC)
        nop
        nop
        nop
p2:     nop
        inc r2
        mov r2, @#res2

; 3) Bucle que reescribe el inmediato de su propio ADD
        clr r3
        mov #5, r0
l3:     mov r0, @#l3add+2
l3add:  add #0, r3
        sob r0, l3
        mov r3, @#res3

; 4) Una instrucción lejana, aún no leída (fuera de la ventana de 16 palabras).
;    Se llega a ella de forma lineal, a través de 40 NOP.
        clr r4
        mov #012704, @#p4       ; MOV #7, R4 (la palabra siguiente ya es 7)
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

; Bucles hacia atrás, subrutinas, recursión y MARK
;
; EXPECT res1 67       ; suma 1..10 = 55.
; EXPECT res2 144      ; cuenta hasta 100.
; EXPECT res3 77       ; 7 x 9 = 63.
; EXPECT res4 11660    ; 7! = 5040.
; EXPECT res5 5555     ; 1234 + 4321 (octal)
; EXPECT res6 333      ; 111 + 222 vía MARK
; EXPECT res7 stack    ; SP restaurado tras MARK

        . = 1000
start:  mov #stack, sp

; 1) SOB: suma 1..10
        clr r0
        mov #10., r1
l1:     add r1, r0
        sob r1, l1
        mov r0, @#res1

; 2) Bucle con CMP y BNE hacia atrás
        clr r2
l2:     inc r2
        cmp r2, #100.
        bne l2
        mov r2, @#res2

; 3) Bucles anidados
        clr r3
        mov #7, r4
l3o:    mov #9., r5
l3i:    inc r3
        sob r5, l3i
        sob r4, l3o
        mov r3, @#res3

; 4) Factorial recursivo con JSR PC / RTS PC
        mov #7, r0
        jsr pc, fact
        mov r1, @#res4

; 5) JSR R5 con argumentos en línea
        jsr r5, addarg
        .word 1234, 4321
        mov r0, @#res5

; 6) Convención de llamada con MARK (la instrucción MARK se ejecuta en la pila)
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
        mov r1, r2              ; r1 = r1 * r0 por sumas
        mov r0, r3
        dec r3
        beq fdone
fmul:   add r2, r1
        sob r3, fmul
fdone:  rts pc

addarg: mov (r5)+, r0
        add (r5)+, r0
        rts r5

msub:   mov 2(r5), r0           ; segundo argumento
        add 4(r5), r0           ; primer argumento
        rts r5                  ; salta al MARK de la pila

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

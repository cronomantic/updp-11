; cuadrados.s - Tabla de cuadrados por la consola, por sondeo
;
;   python tools/cargar.py cuadrados.s
;
; Muestra subrutinas con JSR PC / RTS PC, la pila, MUL y DIV.

XCSR = 177564                   ; consola: estado de transmisión (bit 7 READY)
XBUF = 177566                   ; consola: dato a transmitir

        . = 1000
inicio: mov #crlf, r0
        jsr pc, puts            ; empieza en una línea nueva
        mov #1, r4              ; r4 = n
lazo:   mov r4, r1
        jsr pc, putdec          ; n
        mov #por, r0
        jsr pc, puts            ; " * "
        mov r4, r1
        jsr pc, putdec          ; n
        mov #igual, r0
        jsr pc, puts            ; " = "
        mov r4, r1
        mul r4, r1              ; r1 = r1 * r4 (R impar: solo la parte baja)
        jsr pc, putdec          ; n*n
        mov #crlf, r0
        jsr pc, puts
        inc r4
        cmp r4, #12.
        blos lazo               ; hasta n = 12
        jmp @#174002            ; vuelta al monitor

; putdec: escribe r1 (0..32767) en decimal. Cambia r0 y r1.
putdec: clr r0                  ; dividendo de 32 bits r0:r1 = r1
        div #10., r0            ; r0 = cociente, r1 = resto
        mov r1, -(sp)           ; guarda la cifra
        mov r0, r1              ; ¿quedan cifras de más peso?
        beq pd_1
        jsr pc, putdec          ; primero esas (recursión)
pd_1:   mov (sp)+, r0
        add #'0, r0
        jsr pc, putc
        rts pc

; puts: escribe la cadena terminada en 0 que apunta r0. Cambia r0 y r2.
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

; putc: escribe el carácter de r0, esperando a que el transmisor esté libre.
putc:   tstb @#XCSR             ; N = bit 7 = READY
        bpl putc
        movb r0, @#XBUF
        rts pc

por:    .asciz / * /
igual:  .asciz / = /
crlf:   .byte 15, 12, 0
        .even

        .end inicio

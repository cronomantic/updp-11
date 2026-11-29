; reloj.s - Cuenta 5 segundos con la interrupción del reloj de línea y WAIT
;
;   python tools/cargar.py reloj.s
;
; El KW11-L da 50 tics por segundo. Cada tic interrumpe por el vector 100;
; el programa principal duerme con WAIT entre tic y tic.

LKS  = 177546                   ; KW11-L: bit 7 MONITOR, bit 6 IE
XCSR = 177564
XBUF = 177566
HZ   = 50.                      ; tics por segundo

        . = 100                 ; vector del reloj de línea
        .word tic, 340          ; PC y PSW del manejador (prioridad 7)

        . = 1000
inicio: mov #15, r0
        jsr pc, putc
        mov #12, r0
        jsr pc, putc            ; CR LF
        clr r4                  ; r4 = segundos
        clr @#tics
        mov #100, @#LKS         ; IE: una interrupción por tic
        mtps #0                 ; prioridad 0: el reloj (BR6) ya puede entrar
espera: wait                    ; duerme hasta la siguiente interrupción
        cmp @#tics, #HZ
        blo espera
        sub #HZ, @#tics         ; una sola instrucción: no la corta un tic
        inc r4
        mov r4, r0
        add #'0, r0
        jsr pc, putc            ; "1", "2"...
        mov #' , r0
        jsr pc, putc
        cmp r4, #5
        blo espera
        mtps #340               ; prioridad 7 otra vez
        clr @#LKS               ; sin IE: el reloj deja de interrumpir
        jmp @#174002            ; vuelta al monitor

; Manejador: corre con el PSW del vector (prioridad 7, sin anidar).
tic:    inc @#tics
        rti                     ; recupera PC y PSW de la pila

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

tics:   .word 0

        .end inicio

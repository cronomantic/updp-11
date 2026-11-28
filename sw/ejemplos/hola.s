; hola.s - Escribe un mensaje por la consola y vuelve al monitor
;
;   python tools/cargar.py sw/ejemplos/hola.s

XCSR = 177564                   ; consola DL11: estado de transmisión
XBUF = 177566                   ;               dato a transmitir

        . = 1000
inicio: mov #msg, r1
bucle:  movb (r1)+, r0
        beq fin
espera: tstb @#XCSR             ; bit 7: listo para transmitir
        bpl espera
        movb r0, @#XBUF
        br bucle
fin:    jmp @#172002            ; vuelta al monitor

msg:    .byte 15, 12
        .ascii /Hola desde el uPDP-11/
        .byte 15, 12, 0
        .even

        .end inicio

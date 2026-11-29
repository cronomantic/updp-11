; firmware.s - Firmware de prueba para el arranque desde la flash (prueba flash)
;
; La ROM de la Xyloni (sw/monitor/xyloni.s) lo copia de la flash a 1000 y salta
; aquí. Comprueba que llega con SP = 017400 y la flash deseleccionada, escribe
; "firmware" por la consola y para con R0 = 1 (bien) o R0 = 2 (mal).

        .include "updp11_soc.mac"

        . = 1000
inicio: mov #2, r0
        cmp sp, #017400
        bne fin
        bit #7400, @#SPI0_CSR   ; ningún CS activo
        bne fin
        mov #texto, r1
bucle:  movb (r1)+, r2
        beq bien
espera: tstb @#XCSR
        bpl espera
        movb r2, @#XBUF
        br  bucle
bien:   mov #1, r0
fin:    halt

texto:  .asciz /firmware/
        .even
        .end inicio

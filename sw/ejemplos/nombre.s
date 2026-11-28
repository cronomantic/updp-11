; nombre.s - Lee una línea del teclado con eco y contesta
;
;   python tools/cargar.py nombre.s
;
; Retroceso (010) y DEL (177) borran. Una línea vacía vuelve al monitor.

RCSR = 177560                   ; consola: estado de recepción (bit 7 DONE)
RBUF = 177562                   ; consola: carácter recibido
XCSR = 177564
XBUF = 177566
LMAX = 40.                      ; caracteres como mucho

        . = 1000
inicio: mov #preg, r0
        jsr pc, puts
        mov #buf, r3            ; r3 = siguiente posición libre
leer:   jsr pc, getc
        cmpb r0, #15            ; CR: fin de línea
        beq fin
        cmpb r0, #10            ; retroceso
        beq borra
        cmpb r0, #177           ; DEL
        beq borra
        cmp r3, #buf+LMAX       ; búfer lleno: se ignora
        bhis leer
        movb r0, (r3)+
        jsr pc, putc            ; eco
        br  leer
borra:  cmp r3, #buf            ; nada que borrar
        blos leer
        dec r3
        mov #bs, r0             ; retroceso, espacio, retroceso
        jsr pc, puts
        br  leer
fin:    cmp r3, #buf            ; línea vacía: salir
        beq salir
        clrb (r3)               ; termina la cadena
        mov #hola, r0
        jsr pc, puts
        mov #buf, r0
        jsr pc, puts
        mov #cierre, r0
        jsr pc, puts
        br  inicio
salir:  jmp @#172002

; getc: espera un carácter y lo deja en r0 (7 bits).
getc:   tstb @#RCSR             ; N = bit 7 = DONE
        bpl getc
        movb @#RBUF, r0         ; leer RBUF borra DONE
        bic #177600, r0         ; quita la extensión de signo y el bit 7
        rts pc

; puts y putc como en cuadrados.s
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

preg:   .byte 15, 12
        .asciz /Como te llamas? /
hola:   .byte 15, 12
        .asciz /Hola, /
cierre: .asciz /!/
bs:     .byte 10, 40, 10, 0
buf:    .blkb LMAX+1
        .even

        .end inicio

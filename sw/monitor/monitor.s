; monitor.s - Monitor mínimo de la ROM del uPDP-11 (perfil PDP-11 clásico)
;
; ROM en 172000-173777 (F400-F7FF). Usa la consola DL11 por sondeo (sin
; interrupciones) y la zona alta de la RAM 017400-017777 (1F00-1FFF) para su
; pila y su búfer de línea.
;
; Entradas:
;   172000 (F400)  arranque en frío (tras reset)
;   172002 (F402)  vuelta al monitor sin mensaje de bienvenida: un programa
;                  puede acabar con  JMP @#172002
;
; Órdenes (una por línea; mayúsculas o minúsculas):
;   E dir [n]          examina n palabras (1 por defecto)
;   D dir v1 v2 ...    deposita palabras consecutivas
;   G dir              ejecuta en dir (SP = 017400)
; Los números son octales; con prefijo 0x, hexadecimales. Cada palabra se
; muestra en octal y en hexadecimal:  001000: 012700 15C0

RCSR = 177560
RBUF = 177562
XCSR = 177564
XBUF = 177566
MSTK = 020000                   ; tope de la pila del monitor
BUF  = 017400                   ; búfer de línea (64 bytes)
BUFL = 62.                      ; caracteres útiles
USTK = 017400                   ; SP para los programas (G)

        . = 172000
cold:   br  init
warm:   br  prompt

init:   mov #MSTK, sp
        mov #banner, r0
        jsr pc, puts

; ---------------------------------------------------------------- bucle
prompt: mov #MSTK, sp
        mov #prstr, r0
        jsr pc, puts
        jsr pc, getline
        mov #BUF, r5
        jsr pc, skipsp
        movb (r5)+, r0
        beq prompt
        cmpb r0, #'E
        beq cmd_e
        cmpb r0, #'D
        beq cmd_d
        cmpb r0, #'G
        beq cmd_g
error:  mov #qstr, r0
        jsr pc, puts
        br  prompt

; E dir [n]
cmd_e:  jsr pc, getnum
        bcs error
        bic #1, r1
        mov r1, r4
        mov #1, r3
        jsr pc, getnum
        bcs e_go
        mov r1, r3
        beq prompt
e_go:   jsr pc, endline
        bcs error
e_loop: jsr pc, crlf
        mov r4, r1
        jsr pc, putoct
        mov #':, r0
        jsr pc, putc
        mov #' , r0
        jsr pc, putc
        mov (r4)+, r1
        jsr pc, putwrd
        sob r3, e_loop
        br  prompt

; D dir v1 v2 ...
cmd_d:  jsr pc, getnum
        bcs error
        bic #1, r1
        mov r1, r4
d_loop: jsr pc, getnum
        bcs d_end
        mov r1, (r4)+
        br  d_loop
d_end:  jsr pc, endline
        bcs error
        br  prompt

; G dir
cmd_g:  jsr pc, getnum
        bcs error
        jsr pc, endline
        bcs error
        mov #USTK, sp
        jmp (r1)

; ------------------------------------------------------- entrada de línea
; Lee una línea en BUF (terminada en 0), con eco, en mayúsculas.
; Retroceso (010) y DEL (177) borran.
getline:
        mov #BUF, r2
gl_c:   jsr pc, getc
        cmpb r0, #15
        beq gl_end
        cmpb r0, #10
        beq gl_bs
        cmpb r0, #177
        beq gl_bs
        cmp r2, #BUF+BUFL
        bhis gl_c
        cmpb r0, #'a
        blo gl_put
        cmpb r0, #'z
        bhi gl_put
        bicb #40, r0
gl_put: movb r0, (r2)+
        jsr pc, putc
        br  gl_c
gl_bs:  cmp r2, #BUF
        blos gl_c
        dec r2
        mov #bsstr, r0
        jsr pc, puts
        br  gl_c
gl_end: clrb (r2)
        rts pc

; Salta espacios en (r5)
skipsp: cmpb (r5), #40                 ; espacio
        bne sk_end
        inc r5
        br  skipsp
sk_end: rts pc

; Comprueba que solo quedan espacios: C=1 si hay algo más
endline:
        jsr pc, skipsp
        tstb (r5)
        bne el_bad
        clc
        rts pc
el_bad: sec
        rts pc

; Lee un número en (r5) -> r1. C=1 si no hay número válido.
; Octal por defecto; con 0x, hexadecimal.
getnum: jsr pc, skipsp
        clr r1
        cmpb (r5), #'0
        bne gn_oct
        cmpb 1(r5), #'X
        bne gn_oct
        add #2, r5
gn_hex: movb (r5), r0
        jsr pc, hexdig
        bcs gn_end
        asl r1
        asl r1
        asl r1
        asl r1
        bis r0, r1
        inc r5
        br  gn_hex
gn_oct: movb (r5), r0           ; al menos una cifra
        sub #'0, r0
        cmp r0, #7
        bhi gn_bad
gn_o1:  movb (r5), r0
        sub #'0, r0
        cmp r0, #7
        bhi gn_end
        asl r1
        asl r1
        asl r1
        bis r0, r1
        inc r5
        br  gn_o1
gn_end: tstb (r5)               ; tras el número: fin o espacio
        beq gn_ok
        cmpb (r5), #40                 ; espacio
        beq gn_ok
gn_bad: sec
        rts pc
gn_ok:  clc
        rts pc

; Cifra hexadecimal en r0 (carácter) -> r0 (valor). C=1 si no lo es.
hexdig: sub #'0, r0
        cmp r0, #9.
        blos hd_ok
        sub #'A-'0-10., r0
        cmp r0, #10.
        blo hd_bad
        cmp r0, #15.
        bhi hd_bad
hd_ok:  clc
        rts pc
hd_bad: sec
        rts pc

; ------------------------------------------------------------- salida
; r1 en octal (6 cifras), un espacio y en hexadecimal (4 cifras)
putwrd: jsr pc, putoct
        mov #' , r0
        jsr pc, putc
        jsr pc, puthex
        rts pc

; r1 en octal, 6 cifras (r1 se conserva)
putoct: mov r1, -(sp)
        mov r2, -(sp)
        mov r1, r2
        clr r0
        asl r2
        rol r0
        add #'0, r0
        jsr pc, putc
        mov #5, r1
po_d:   clr r0
        asl r2
        rol r0
        asl r2
        rol r0
        asl r2
        rol r0
        add #'0, r0
        jsr pc, putc
        sob r1, po_d
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; r1 en hexadecimal, 4 cifras (r1 se conserva)
puthex: mov r1, -(sp)
        mov r2, -(sp)
        mov r1, r2
        mov #4, r1
ph_d:   clr r0
        asl r2
        rol r0
        asl r2
        rol r0
        asl r2
        rol r0
        asl r2
        rol r0
        add #'0, r0
        cmp r0, #'9
        blos ph_p
        add #'A-'9-1, r0
ph_p:   jsr pc, putc
        sob r1, ph_d
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

crlf:   mov #crstr, r0
; Escribe la cadena terminada en 0 de r0
puts:   mov r1, -(sp)
        mov r0, r1
ps_c:   movb (r1)+, r0
        beq ps_end
        jsr pc, putc
        br  ps_c
ps_end: mov (sp)+, r1
        rts pc

; ---------------------------------------------------------- consola DL11
getc:   tstb @#RCSR
        bpl getc
        movb @#RBUF, r0
        bic #177600, r0
        rts pc

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

; ------------------------------------------------------------- textos
banner: .byte 15, 12
        .ascii /uPDP-11 monitor/
        .byte 15, 12
        .asciz /E dir [n] | D dir v... | G dir  (octal; 0x = hex)/
prstr:  .byte 15, 12
        .asciz /@ /
qstr:   .asciz / ?/
bsstr:  .byte 10, 40, 10, 0
crstr:  .byte 15, 12, 0
        .even

; pantalla.s - Pantalla de texto de la consola de la Xyloni (40 x 30)
;
; Cada celda es una palabra en VGA_SCREEN: bits 7-0 el carácter, 11-8 la tinta y
; 15-12 el fondo. Las filas son contiguas, así que una línea lógica de dos filas
; (como en el C64: al pasar de la columna 39 la fila siguiente pasa a ser su
; continuación) son 80 celdas seguidas. enlace(f) = 1 si la fila f continúa la
; anterior.
;
; p_putc escribe el carácter de r0 (docs/firmware.md): 00-0F son órdenes,
; 10-FF se escriben tal cual; tras 06 el byte siguiente es el color, y tras 0F
; el siguiente se escribe tal cual aunque sea 00-0F. Conserva los registros.

NCOL   = 40.
NFIL   = 30.
COL_DEF = 037                   ; tinta 15 (blanco) sobre fondo 1 (azul)
ESPACIO = 40

; ---------------------------------------------------------- inicialización
p_init: mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov #VGA_SCREEN, r0       ; tabla de direcciones de las filas
        mov #filas, r1
1$:     mov r0, (r1)+
        add #NCOL+NCOL, r0
        cmp r1, #filas+NFIL+NFIL
        blo 1$
        mov #COL_DEF, color
        clr escest
        clr cur_on
        jsr pc, c_borrar
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; r2 = dirección de la celda del cursor
celda:  mov cfila, r2
        asl r2
        mov filas(r2), r2
        add ccol, r2
        add ccol, r2
        rts pc

; r1 = una celda en blanco con el color actual
blanco: mov color, r1
        swab r1
        bis #ESPACIO, r1
        rts pc

; ------------------------------------------------------------- p_putc
p_putc: mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        bic #177400, r0
        mov escest, r1
        beq 3$
        clr escest
        cmp r1, #1
        bne 2$
        mov r0, color           ; 06: el byte es el color
        br  9$
2$:     jsr pc, imprime         ; 0F: literal
        br  9$
3$:     cmp r0, #20
        bhis 4$
        asl r0
        jsr pc, @ctltab(r0)
        br  9$
4$:     jsr pc, imprime
9$:     mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

ctltab: .word c_nada, c_arriba, c_abajo, c_izq, c_der, c_inicio, c_color, c_pitido
        .word c_retro, c_tab, c_nueva, c_supr, c_borrar, c_retorno, c_insert, c_literal

; Escribe el carácter r0 en el cursor y avanza; al pasar de la columna 39, la
; fila siguiente (nueva, en blanco) continúa la línea, si esta no era ya la
; continuación de otra
imprime:
        jsr pc, celda
        mov color, r1
        swab r1
        bisb r0, r1
        mov r1, (r2)
        inc ccol
        cmp ccol, #NCOL
        blo 9$
        clr ccol
        mov cfila, r1
        tstb enlace(r1)
        bne 2$
        jsr pc, fila_nueva      ; la continuación
        mov cfila, r1
        movb #1, enlace(r1)
        rts pc
2$:     jsr pc, bajar
        mov cfila, r1
        clrb enlace(r1)
9$:     rts pc

; El cursor baja una fila; en la última, la pantalla sube
bajar:  cmp cfila, #NFIL-1
        bhis 1$
        inc cfila
        rts pc
1$:     jsr pc, subir
        rts pc

; El cursor pasa a una fila en blanco debajo: en la última, la pantalla sube;
; si no, se inserta una fila (las de abajo bajan y la última se pierde)
fila_nueva:
        cmp cfila, #NFIL-1
        bhis 1$
        inc cfila
        mov cfila, r0
        jsr pc, ins_fila
        rts pc
1$:     jsr pc, subir
        rts pc

; Sube la pantalla una fila; la última queda en blanco
subir:  mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov #VGA_SCREEN, r2
        mov #VGA_SCREEN+NCOL+NCOL, r3
        mov #NFIL-1*NCOL, r0
1$:     mov (r3)+, (r2)+
        sob r0, 1$
        jsr pc, blanco
        mov #NCOL, r0
2$:     mov r1, (r2)+
        sob r0, 2$
        mov #enlace, r2         ; los enlaces también suben
        mov #NFIL-1, r0
3$:     movb 1(r2), (r2)+
        sob r0, 3$
        clrb (r2)
        clrb enlace
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Inserta una fila en blanco en la fila r0 (0-29): las de abajo bajan
ins_fila:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r0, r1              ; celdas a mover: (29 - r0) x 40
        neg r1
        add #NFIL-1, r1
        beq 2$
        mul #NCOL, r1           ; r1 = celdas (MUL con registro impar: 16 bits)
        mov #NFIL*NCOL*2+VGA_SCREEN, r3   ; fin de la pantalla
        mov r3, r2
        sub #NCOL+NCOL, r2
1$:     mov -(r2), -(r3)
        sob r1, 1$
        mov #enlace+NFIL-1, r2  ; los enlaces de r0 en adelante bajan
        mov r0, r1
        neg r1
        add #NFIL-1, r1
3$:     movb -1(r2), (r2)
        dec r2
        sob r1, 3$
2$:     mov r0, r2              ; la fila r0, en blanco y sin enlace
        clrb enlace(r2)
        asl r2
        mov filas(r2), r2
        jsr pc, blanco
        mov #NCOL, r0
4$:     mov r1, (r2)+
        sob r0, 4$
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Principio y fin de la línea lógica del cursor: r2 = primera celda, r3 = última
logica: mov r1, -(sp)
        mov cfila, r1
        tstb enlace(r1)
        beq 1$
        dec r1
1$:     mov r1, r2
        asl r2
        mov filas(r2), r2
        cmp r1, #NFIL-1
        bhis 2$
        tstb enlace+1(r1)
        beq 2$
        inc r1
2$:     asl r1
        mov filas(r1), r3
        add #NCOL+NCOL-2, r3
        mov (sp)+, r1
        rts pc

; ------------------------------------------------------------- órdenes
c_nada: rts pc

c_arriba:
        tst cfila
        beq 1$
        dec cfila
1$:     rts pc

c_abajo:
        jsr pc, bajar
        rts pc

c_izq:  tst ccol
        beq 1$
        dec ccol
        rts pc
1$:     tst cfila
        beq 2$
        dec cfila
        mov #NCOL-1, ccol
2$:     rts pc

c_der:  inc ccol
        cmp ccol, #NCOL
        blo 1$
        clr ccol
        jsr pc, bajar
1$:     rts pc

c_inicio:
        clr cfila
        clr ccol
        rts pc

c_color:
        mov #1, escest
        rts pc

c_literal:
        mov #2, escest
        rts pc

; 07: un pitido de 1 kHz durante 6 cuadros (0,1 s)
c_pitido:
        mov #1561., @#SOUND_FRQ        ; 25 MHz / 16 / 1000 - 1
        mov #12., @#SOUND_VOL
        mov #6, r1
1$:     mov @#VGA_FRM, r2
2$:     cmp r2, @#VGA_FRM
        beq 2$
        sob r1, 1$
        clr @#SOUND_VOL
        rts pc

; 08: retroceso: a la izquierda (sin salir de la línea lógica) y suprime
c_retro:
        tst ccol
        bne 1$
        mov cfila, r1
        tstb enlace(r1)
        beq 2$
1$:     jsr pc, c_izq
        jsr pc, c_supr
2$:     rts pc

; 09: tabulador: a la siguiente columna múltiplo de 8
c_tab:  bis #7, ccol
        jsr pc, c_der
        rts pc

; 0A: nueva línea: columna 0 de la fila siguiente, que empieza línea lógica
c_nueva:
        clr ccol
        jsr pc, bajar
        mov cfila, r1
        clrb enlace(r1)
        rts pc

; 0B: suprime el carácter del cursor; el resto de la línea lógica se acerca
c_supr: jsr pc, celda
        mov r2, r0
        jsr pc, logica          ; r3 = última celda
1$:     cmp r0, r3
        bhis 2$
        mov 2(r0), (r0)+
        br  1$
2$:     jsr pc, blanco
        mov r1, (r3)
        rts pc

; 0C: borra la pantalla y lleva el cursor arriba a la izquierda
c_borrar:
        jsr pc, blanco
        mov #VGA_SCREEN, r2
        mov #NFIL*NCOL, r0
1$:     mov r1, (r2)+
        sob r0, 1$
        mov #enlace, r2
        mov #NFIL, r0
2$:     clrb (r2)+
        sob r0, 2$
        clr cfila
        clr ccol
        rts pc

; 0D: retorno: columna 0
c_retorno:
        clr ccol
        rts pc

; 0E: inserta un espacio en el cursor; el resto de la línea lógica se aleja
; (el último carácter se pierde)
c_insert:
        jsr pc, logica          ; r3 = última celda
        jsr pc, celda
1$:     cmp r3, r2
        blos 2$
        mov -2(r3), (r3)
        sub #2, r3
        br  1$
2$:     jsr pc, blanco
        mov r1, (r2)
        rts pc

; ---------------------------------------------------------------- cursor
; Se ve (tinta y fondo cambiados) solo mientras se espera una tecla, y
; parpadea con el bit 5 del contador de cuadros (~0,5 s).
cur_parpadeo:
        mov r0, -(sp)
        clr r0
        bit #40, @#VGA_FRM
        bne 1$
        inc r0
1$:     cmp r0, cur_on
        beq 2$
        jsr pc, cur_cambia
2$:     mov (sp)+, r0
        rts pc

cur_quitar:
        tst cur_on
        beq 1$
        jsr pc, cur_cambia
1$:     rts pc

; Cambia tinta y fondo de la celda del cursor
cur_cambia:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        jsr pc, celda
        mov (r2), r0
        mov r0, r1
        bic #170377, r0         ; tinta, en 11-8
        ash #4, r0
        bic #7777, r1           ; fondo, en 15-12
        ash #-4, r1
        bic #170000, r1
        bis r1, r0
        bic #177400, (r2)
        bis r0, (r2)
        com cur_on
        bic #177776, cur_on
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; ---------------------------------------------------------------- datos
cfila:  .word 0                 ; cursor
ccol:   .word 0
color:  .word COL_DEF           ; fondo (7-4) y tinta (3-0)
escest: .word 0                 ; 1: espera el color; 2: espera un literal
cur_on: .word 0                 ; 1: el cursor se ve
filas:  .blkw NFIL              ; dirección de cada fila
enlace: .blkb NFIL              ; 1: la fila continúa la anterior
        .even

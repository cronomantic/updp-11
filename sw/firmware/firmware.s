; firmware.s - Firmware de la Xyloni: consola en la pantalla y el teclado
;
; Va en la flash de configuración (tools/flash.py grabar sw/firmware/firmware.s);
; la ROM lo copia a 001000 y salta a inicio. Pila por debajo de 001000.
;
; Servicios para los programas con EMT n (docs/firmware.md, sw/include/firmware.mac);
; argumentos y resultados en R0 y R1, C = 1 para "no" o error; conservan lo demás:
;   EMT 0  E_PUTC   escribe el carácter R0 (00-0F son órdenes)
;   EMT 1  E_GETC   espera una tecla -> R0 (con el cursor)
;   EMT 2  E_TECLA  R0 = tecla, o C = 1 si no hay ninguna (no espera)
;   EMT 3  E_LINEA  edita en la pantalla hasta Intro; copia la línea lógica del
;                   cursor (sin los espacios del final) a R0 (81 bytes), con un
;                   0 al final -> R0 = longitud
;   EMT 4  E_PUTS   escribe la cadena terminada en 0 de R0
;   EMT 5  E_PARAR  C = 1 si se pulsó Esc o Ctrl+C desde la última vez
;   EMT 6  E_DISTR  distribución del teclado: R0 = 0 española, 1 estadounidense
;   EMT 7  E_CURSOR lleva el cursor a la fila R0 (0-29), columna R1 (0-39)
;   EMT 10 E_DONDE  R0 = fila, R1 = columna del cursor
;
; Tras iniciar la consola, arranca el BASIC (basic.s).

        .include "updp11_soc.mac"

        . = 1000
inicio: mtps #340
        mov #1000, sp
        mov #emt_isr, @#30      ; EMT, con prioridad 0: se atiende el teclado
        clr @#32
        mov #kb_isr, @#VEC_TECLADO
        mov #340, @#VEC_TECLADO+2
        jsr pc, p_init
        jsr pc, k_init
        mtps #0
        jmp basic

; ------------------------------------------------------------------ EMT
NEMT = 9.

emt_isr:
        mov r5, -(sp)
        mov 2(sp), r5           ; PC de vuelta
        mov -2(r5), r5          ; la instrucción EMT
        bic #177400, r5
        cmp r5, #NEMT
        bhis 2$
        asl r5
        jsr pc, @emt_tab(r5)
        bcs 1$
        bic #1, 4(sp)           ; C del PSW guardado
        br  3$
1$:     bis #1, 4(sp)
        br  3$
2$:     bis #1, 4(sp)           ; EMT desconocido: C = 1
3$:     mov (sp)+, r5
        rti

emt_tab: .word e_putc, k_getc, k_tecla, linea, puts, e_parar, e_distr, e_cursor, e_donde

e_putc: jsr pc, p_putc
        clc
        rts pc

e_parar:
        tst kb_parar
        beq 1$
        clr kb_parar
        sec
        rts pc
1$:     clc
        rts pc

e_distr:
        mov r0, kb_dist
        bic #177776, kb_dist
        clc
        rts pc

e_cursor:
        cmp r0, #NFIL
        bhis 1$
        cmp r1, #NCOL
        bhis 1$
        mov r0, cfila
        mov r1, ccol
        clc
        rts pc
1$:     sec
        rts pc

e_donde:
        mov cfila, r0
        mov ccol, r1
        clc
        rts pc

; ------------------------------------------------------------- utilidades
; Escribe la cadena terminada en 0 de r0
puts:   mov r0, -(sp)
        mov r1, -(sp)
        mov r0, r1
1$:     movb (r1)+, r0
        beq 2$
        jsr pc, p_putc
        br  1$
2$:     mov (sp)+, r1
        mov (sp)+, r0
        clc
        rts pc

; ---------------------------------------------------------------- editor
; linea: como el C64, las teclas se escriben en la pantalla (las flechas mueven
; el cursor, Retroceso y Supr borran...) hasta Intro, que entrega la línea
; lógica donde está el cursor. r0 = búfer (81 bytes) -> r0 = longitud.
; linea_desde: igual, sin los r1 primeros caracteres de la línea lógica (INPUT:
; lo que había antes del cursor)
linea:  mov r1, -(sp)
        clr r1
        jsr pc, linea_desde
        mov (sp)+, r1
        rts pc

linea_desde:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r0, r4
1$:     jsr pc, k_getc
        cmp r0, #15             ; Intro
        beq 2$
        jsr pc, p_putc
        br  1$
2$:     jsr pc, logica          ; r2..r3: celdas de la línea lógica
        mov 6(sp), r1           ; sin los primeros (r1 al entrar)
        asl r1
        add r1, r2
        mov r4, r1
        cmp r2, r3
        bhi 4$
3$:     movb (r2)+, (r1)+       ; el carácter (byte bajo)
        inc r2
        cmp r2, r3
        blos 3$
4$:     cmp r1, r4              ; sin los espacios del final
        blos 5$
        cmpb -1(r1), #40
        bne 5$
        dec r1
        br  4$
5$:     clrb (r1)
        sub r4, r1              ; longitud
        mov r1, -(sp)
        mov cfila, r1           ; el cursor, tras la línea lógica
        cmp r1, #NFIL-1
        bhis 6$
        tstb enlace+1(r1)
        beq 6$
        inc cfila
6$:     mov #12, r0
        jsr pc, p_putc
        mov (sp)+, r0
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        clc
        rts pc

        .include "pantalla.s"
        .include "teclado.s"
        .include "teclas.s"
        .include "basic.s"
        .include "bexpr.s"
        .include "bvar.s"
        .include "bes.s"

linbuf: .blkb 82.
tokbuf: .blkb 84.
        .even
txtini:                         ; el programa de BASIC, desde aquí
        .word 0
fin:
        .end inicio

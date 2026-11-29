; bes.s - BASIC de la Xyloni: entrada y salida, pantalla, sonido y memoria

; PRINT [e] [; | , | TAB(n) | SPC(n)]...
s_print:
        mov #1, r4              ; 1: nueva línea al final
1$:     jsr pc, salta_esp
        beq 8$
        cmp r0, #':
        beq 8$
        cmp r0, #T_ELSE
        beq 8$
        cmp r0, #';
        bne 2$
        inc r5
        clr r4
        br  1$
2$:     cmp r0, #',             ; a la siguiente zona de 10 columnas
        bne 3$
        inc r5
        clr r4
21$:    mov #40, r0
        jsr pc, p_putc
        tst ccol
        beq 1$
        mov ccol, r1
        clr r0
        div #10., r0
        tst r1
        bne 21$
        br  1$
3$:     cmp r0, #T_TAB
        bne 4$
        inc r5
        jsr pc, expr_int
        jsr pc, cierra
        clr r4
        cmp r0, #NCOL-1
        ble 31$
        mov #NCOL-1, r0
31$:    cmp ccol, r0
        bge 1$
        mov r0, -(sp)
        mov #40, r0
        jsr pc, p_putc
        mov (sp)+, r0
        br  31$
4$:     cmp r0, #T_SPC
        bne 5$
        inc r5
        jsr pc, expr_int
        jsr pc, cierra
        clr r4
        mov r0, r1
        ble 1$
41$:    mov #40, r0
        jsr pc, p_putc
        sob r1, 41$
        br  1$
5$:     jsr pc, expr
        mov #1, r4
        tst tipo
        bne 6$
        jsr pc, pnum
        br  1$
6$:     jsr pc, p_cadena
        jsr pc, tmp_libera
        br  1$
8$:     tst r4
        beq 9$
        mov #12, r0
        jsr pc, p_putc
9$:     jmp fin_stmt

; Escribe la cadena del descriptor R0
p_cadena:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov (r0), r1
        beq 2$
        mov 2(r0), r2
1$:     movb (r2)+, r0
        jsr pc, p_putc
        sob r1, 1$
2$:     mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; INPUT ["texto" ;|,] v [, w...]
s_input:
        mov r5, inp_ini
1$:     mov inp_ini, r5
        jsr pc, salta_esp
        cmp r0, #'"
        bne 3$
        jsr pc, expr_cad        ; el texto
        jsr pc, p_cadena
        jsr pc, tmp_libera
        jsr pc, salta_esp
        cmp r0, #';
        beq 2$
        cmp r0, #',
        bne 8$
        inc r5                  ; ',': sin "? "
        br  4$
2$:     inc r5
3$:     mov #m_preg, r0
        jsr pc, puts
4$:     mov r5, inp_prog        ; las variables
        mov ccol, r1            ; lo escrito empieza en el cursor
        mov cfila, r0
        tstb enlace(r0)
        beq 41$
        add #NCOL, r1
41$:    mov #linbuf, r0
        jsr pc, linea_desde
        mov #linbuf, inp_dat
5$:     mov inp_prog, r5        ; la siguiente variable
        jsr pc, var_crea
        mov r0, r4
        mov tipo, r3
        mov r5, inp_prog
        mov inp_dat, r5         ; su valor
        tst r3
        bne 6$
        jsr pc, val_num
        bcs 7$
        mov r0, (r4)
        br  61$
6$:     jsr pc, item_cad
        mov r4, r2
        jsr pc, asigna_cad
61$:    jsr pc, salta_esp
        beq 62$
        cmp r0, #',
        bne 7$
        inc r5
62$:    mov r5, inp_dat
        mov inp_prog, r5        ; ¿más variables?
        jsr pc, salta_esp
        cmp r0, #',
        bne 9$
        inc r5
        mov r5, inp_prog
        mov inp_dat, r0
        tstb (r0)
        bne 5$                  ; quedan datos
7$:     mov #m_repite, r0       ; faltan o sobran datos, o no es un número
        jsr pc, puts
        br  1$
8$:     jmp e_sint
9$:     jmp fin_stmt

; GET v: la tecla pulsada, sin esperar (0 o "" si no hay)
s_get:  jsr pc, var_crea
        mov r0, r2
        jsr pc, k_tecla
        bcc 1$
        clr r0
1$:     tst tipo
        bne 2$
        mov r0, (r2)
        jmp fin_stmt
2$:     clr r1
        tst r0
        beq 3$
        movb r0, unchar
        inc r1
3$:     mov r2, -(sp)
        mov #unchar, r2
        jsr pc, tmp_nuevo
        mov (sp)+, r2
        jsr pc, asigna_cad
        jmp fin_stmt

; CLS
s_cls:  mov #14, r0
        jsr pc, p_putc
        jmp fin_stmt

; BEEP
s_beep: mov #7, r0
        jsr pc, p_putc
        jmp fin_stmt

; LOCATE fila, columna (desde 0)
s_locate:
        jsr pc, expr_int
        mov r0, r2
        jsr pc, coma
        jsr pc, expr_int
        cmp r2, #NFIL
        bhis 8$
        cmp r0, #NCOL
        bhis 8$
        mov r2, cfila
        mov r0, ccol
        jmp fin_stmt
8$:     jmp e_valor

; COLOR tinta [, fondo]
s_color:
        jsr pc, expr_int
        cmp r0, #15.
        bhi 8$
        mov color, r2
        bic #17, r2
        bis r0, r2
        jsr pc, salta_esp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        cmp r0, #15.
        bhi 8$
        ash #4, r0
        bic #360, r2
        bis r0, r2
1$:     mov r2, color
        jmp fin_stmt
8$:     jmp e_valor

; CHAR código, f1, ..., f8: carácter de usuario (192-255)
s_char: jsr pc, expr_int
        sub #192., r0
        cmp r0, #63.
        bhi 8$
        asl r0
        asl r0
        asl r0
        mov r0, @#VGA_UADR
        mov #8., r2
1$:     jsr pc, coma
        jsr pc, expr_int
        mov r0, @#VGA_UDAT
        sob r2, 1$
        mov #1, @#VGA_CSR       ; UCH: los códigos C0-FF son de usuario
        jmp fin_stmt
8$:     jmp e_valor

; SOUND frecuencia, volumen [, cuadros]: f en Hz (48 o más; 0 calla), volumen
; 0-15; con cuadros (1/60 s), espera y calla
s_sound:
        jsr pc, expr_int
        mov r0, r2
        jsr pc, coma
        jsr pc, expr_int
        cmp r0, #15.
        bhi 8$
        mov r0, r3
        clr r4
        jsr pc, salta_esp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        tst r0
        bmi 8$
        mov r0, r4
1$:     tst r2
        beq 3$
        bmi 8$
        mov #27, r0             ; 25 MHz / 16 = 1562500 = 27:153604
        mov #153604, r1
        div r2, r0
        bvs 8$
        dec r0
        mov r0, @#SOUND_FRQ
        mov r3, @#SOUND_VOL
        tst r4
        beq 9$
2$:     mov @#VGA_FRM, r0       ; espera R4 cuadros (Esc la corta)
21$:    tst kb_parar
        bne 3$
        cmp r0, @#VGA_FRM
        beq 21$
        sob r4, 2$
3$:     clr @#SOUND_VOL
9$:     jmp fin_stmt
8$:     jmp e_valor

; POKE dirección, byte
s_poke: jsr pc, expr_int
        mov r0, r2
        jsr pc, coma
        jsr pc, expr_int
        movb r0, (r2)
        jmp fin_stmt

; DOKE dirección, palabra
s_doke: jsr pc, expr_int
        mov r0, r2
        jsr pc, coma
        jsr pc, expr_int
        bit #1, r2
        bne 8$
        mov r0, (r2)
        jmp fin_stmt
8$:     jmp e_valor

; SYS dirección: JSR PC a ella (vuelve con RTS PC)
s_sys:  jsr pc, expr_int
        mov r5, -(sp)
        jsr pc, (r0)
        mov (sp)+, r5
        jmp fin_stmt

; KEYB "ES" | "US"
s_keyb: jsr pc, expr_cad
        jsr pc, tmp_libera
        cmp (r0), #2
        bne 8$
        mov 2(r0), r1
        movb (r1)+, r2
        swab r2
        bisb (r1), r2
        clr r1
        cmp r2, #'E*400+'S
        beq 1$
        inc r1
        cmp r2, #'U*400+'S
        bne 8$
1$:     mov r1, kb_dist
        jmp fin_stmt
8$:     jmp e_valor

; Ficheros: en el paso siguiente
s_save:
s_load:
s_dir:
s_kill: jmp e_nodisp

; ---------------------------------------------------------------- datos
inp_ini: .word 0
inp_prog: .word 0
inp_dat: .word 0
m_preg: .asciz /? /
m_repite: .ascii /?REDO FROM START/
        .byte 12, 0
        .even

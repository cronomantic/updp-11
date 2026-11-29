; basic.s - BASIC de la Xyloni: bucle, líneas, errores y control
;
; Enteros de 16 bits con signo, cadenas dinámicas, nombres largos (8 letras),
; palabras clave en inglés (docs/basic.md). Registros: R5 apunta al texto que se
; interpreta (siempre); el resultado de una expresión va en R0 con TIPO = 0
; (entero) o TIPO = 1 (R0 = dirección de un descriptor de cadena: longitud,
; dirección).
;
; Memoria: el programa desde txtini (líneas [enlace][número][texto tokenizado][0],
; en palabras; acaba con un enlace a 0), luego las variables simples (vartab),
; las matrices (arytab-aryend) y el hueco; las cadenas bajan desde STRTOP
; (frestr); la pila de la CPU (con los marcos de FOR y GOSUB), de PILA a STRTOP.

PILA   = 160000                 ; SP al empezar (la pantalla está encima)
STRTOP = 156000                 ; techo de las cadenas: 1 KB de pila debajo de PILA
STKMIN = STRTOP+200             ; menos pila que esto: "Sin memoria"

; Palabras clave (tokens). Las de 200 a 244 son órdenes.
T_END=200
T_FOR=201
T_NEXT=202
T_DATA=203
T_INPUT=204
T_DIM=205
T_READ=206
T_LET=207
T_GOTO=210
T_RUN=211
T_IF=212
T_RESTORE=213
T_GOSUB=214
T_RETURN=215
T_REM=216
T_STOP=217
T_ON=220
T_PRINT=221
T_LIST=222
T_NEW=223
T_CONT=224
T_CLS=225
T_LOCATE=226
T_COLOR=227
T_CHAR=230
T_SOUND=231
T_BEEP=232
T_POKE=233
T_DOKE=234
T_SYS=235
T_SAVE=236
T_LOAD=237
T_DIR=240
T_KILL=241
T_GET=242
T_KEYB=243
T_ELSE=244
T_THEN=245
T_TO=246
T_STEP=247
T_TAB=250
T_SPC=251
T_AND=252
T_OR=253
T_NOT=254
T_XOR=255
T_MOD=256
T_ABS=257
T_SGN=260
T_RND=261
T_PEEK=262
T_DEEK=263
T_LEN=264
T_LEFT=265
T_MID=266
T_RIGHT=267
T_CHR=270
T_ASC=271
T_STR=272
T_VAL=273
T_HEX=274
T_OCT=275
T_FRE=276
T_TIME=277

kwtab:  .asciz /END/
        .asciz /FOR/
        .asciz /NEXT/
        .asciz /DATA/
        .asciz /INPUT/
        .asciz /DIM/
        .asciz /READ/
        .asciz /LET/
        .asciz /GOTO/
        .asciz /RUN/
        .asciz /IF/
        .asciz /RESTORE/
        .asciz /GOSUB/
        .asciz /RETURN/
        .asciz /REM/
        .asciz /STOP/
        .asciz /ON/
        .asciz /PRINT/
        .asciz /LIST/
        .asciz /NEW/
        .asciz /CONT/
        .asciz /CLS/
        .asciz /LOCATE/
        .asciz /COLOR/
        .asciz /CHAR/
        .asciz /SOUND/
        .asciz /BEEP/
        .asciz /POKE/
        .asciz /DOKE/
        .asciz /SYS/
        .asciz /SAVE/
        .asciz /LOAD/
        .asciz /DIR/
        .asciz /KILL/
        .asciz /GET/
        .asciz /KEYB/
        .asciz /ELSE/
        .asciz /THEN/
        .asciz /TO/
        .asciz /STEP/
        .asciz /TAB(/
        .asciz /SPC(/
        .asciz /AND/
        .asciz /OR/
        .asciz /NOT/
        .asciz /XOR/
        .asciz /MOD/
        .asciz /ABS/
        .asciz /SGN/
        .asciz /RND/
        .asciz /PEEK/
        .asciz /DEEK/
        .asciz /LEN/
        .asciz /LEFT$/
        .asciz /MID$/
        .asciz /RIGHT$/
        .asciz /CHR$/
        .asciz /ASC/
        .asciz /STR$/
        .asciz /VAL/
        .asciz /HEX$/
        .asciz /OCT$/
        .asciz /FRE/
        .asciz /TIME/
        .byte 0
        .even

stmtab: .word s_end, s_for, s_next, s_data, s_input, s_dim, s_read, s_let
        .word s_goto, s_run, s_if, s_restore, s_gosub, s_return, s_rem, s_stop
        .word s_on, s_print, s_list, s_new, s_cont, s_cls, s_locate, s_color
        .word s_char, s_sound, s_beep, s_poke, s_doke, s_sys, s_save, s_load
        .word s_dir, s_kill, s_get, s_keyb, s_else

; ------------------------------------------------------------- arranque
basic:  mov #PILA, sp
        mov #4, r0              ; errores de bus e instrucciones ilegales
        mov #t_bus, (r0)+
        mov #340, (r0)+
        mov #t_ilegal, @#10
        mov #340, @#12
        mov @#VGA_FRM, semilla
        bis #1, semilla
        clr @#txtini            ; programa vacío
        mov #txtini, txtfin
        jsr pc, limpia
        mov #m_bienv, r0
        jsr pc, puts
        mov frestr, r0
        sub aryend, r0
        jsr pc, pnum_u
        mov #m_libres, r0
        jsr pc, puts

; ------------------------------------------------------------- "Listo."
listo:  mov #PILA, sp
        clr curlin
        clr tmpsp
        jsr pc, nueva_lin
        mov #m_listo, r0
        jsr pc, puts
leer:   mov #PILA, sp
        clr curlin
        clr tmpsp
        mov #linbuf, r0
        clr r1
        jsr pc, linea_desde
        clr kb_parar            ; Esc mientras se escribe no cuenta
        jsr pc, crunch          ; r0 = número de línea, o -1
        cmp r0, #-1
        beq 2$
        jsr pc, ins_linea
        br  leer
2$:     tstb tokbuf
        beq leer
        mov #tokbuf, r5         ; modo directo
        jmp sig_stmt

; Pasa a una línea nueva si el cursor no está en la columna 0
nueva_lin:
        tst ccol
        beq 1$
        mov r0, -(sp)
        mov #12, r0
        jsr pc, p_putc
        mov (sp)+, r0
1$:     rts pc

; -------------------------------------------------------------- errores
e_sint: mov #1, r0
        br  error
e_mem:  mov #2, r0
        br  error
e_lin:  mov #3, r0
        br  error
e_ret:  mov #4, r0
        br  error
e_next: mov #5, r0
        br  error
e_datos: mov #6, r0
        br  error
e_valor: mov #7, r0
        br  error
e_desb: mov #8., r0
        br  error
e_div0: mov #9., r0
        br  error
e_tipo: mov #10., r0
        br  error
e_ind:  mov #11., r0
        br  error
e_dim:  mov #12., r0
        br  error
e_larga: mov #13., r0
        br  error
e_cont: mov #14., r0
        br  error
e_nodisp: mov #15., r0
        br  error
e_nombre: mov #16., r0
        br  error
e_fich: mov #19., r0
        br  error

t_bus:  mov #17., r0
        br  error
t_ilegal: mov #18., r0

; Error r0: mensaje (y la línea, si corre un programa) y "Listo."
error:  mov #PILA, sp
        mtps #0
        clr @#SONIDO_VOL
        clr tmpsp
        clr cont_lin
        mov r0, r1
        jsr pc, nueva_lin
        mov #'?, r0
        jsr pc, p_putc
        mov #m_err, r0          ; el mensaje r1 (de 1 en adelante)
1$:     dec r1
        beq 3$
2$:     tstb (r0)+
        bne 2$
        br  1$
3$:     jsr pc, puts
        jsr pc, en_linea
        jmp listo

; " en N" si se ejecuta una línea del programa
en_linea:
        tst curlin
        beq 1$
        mov #m_en, r0
        jsr pc, puts
        mov curlin, r0
        mov 2(r0), r0
        jsr pc, pnum_u
1$:     rts pc

; Esc durante un programa, o STOP: "Parado en N"; CONT sigue
parado: mov curlin, cont_lin
        mov r5, cont_txt
        clr kb_parar
        jsr pc, nueva_lin
        mov #m_parado, r0
        jsr pc, puts
        jsr pc, en_linea
        jmp listo

; ---------------------------------------------------------- ejecución
; sig_stmt: ejecuta la orden de R5; fin_stmt: tras una orden; fin_linea: la
; siguiente línea del programa (o "Listo." en modo directo)
sig_stmt:
        tst kb_parar
        bne parado
        clr tmpsp
        jsr pc, salta_esp
        beq fin_linea
        cmp r0, #':
        bne 1$
        inc r5
        br  sig_stmt
1$:     cmp r0, #T_END
        blo 2$
        cmp r0, #T_ELSE
        bhi 3$
        inc r5
        sub #T_END, r0
        asl r0
        jmp @stmtab(r0)
2$:     jsr pc, es_letra        ; LET implícito
        bcs 3$
        jmp s_let
3$:     jmp e_sint

fin_stmt:
        jsr pc, salta_esp
        beq fin_linea
        cmp r0, #':
        bne 1$
        inc r5
        br  sig_stmt
1$:     cmp r0, #T_ELSE         ; tras la parte THEN de un IF: lo demás no
        beq fin_linea
        jmp e_sint

fin_linea:
        mov curlin, r0
        beq 2$                  ; modo directo
        mov (r0), r0            ; la siguiente
        tst (r0)
        beq 1$                  ; fin del programa
        mov r0, curlin
        mov r0, r5
        add #4, r5
        br  sig_stmt
1$:     clr cont_lin
2$:     jmp listo

; ---------------------------------------------------- texto: utilidades
; Salta los espacios de R5; R0 = el byte (sin signo), Z = 1 si es el final
salta_esp:
        cmpb (r5), #40
        bne 1$
        inc r5
        br  salta_esp
1$:     movb (r5), r0
        bic #177400, r0
        rts pc

; Espera el carácter R1 (tras los espacios) y lo salta; si no, error. Conserva R0
espera_c:
        mov r0, -(sp)
        jsr pc, salta_esp
        cmp r0, r1
        bne 1$
        inc r5
        mov (sp)+, r0
        rts pc
1$:     jmp e_sint

coma:   mov r1, -(sp)
        mov #',, r1
        jsr pc, espera_c
        mov (sp)+, r1
        rts pc

abre:   mov r1, -(sp)
        mov #'(, r1
        jsr pc, espera_c
        mov (sp)+, r1
        rts pc

cierra: mov r1, -(sp)
        mov #'), r1
        jsr pc, espera_c
        mov (sp)+, r1
        rts pc

; C = 0 si R0 es una letra A-Z
es_letra:
        cmp r0, #'A
        blo 1$
        cmp r0, #'Z
        bhi 1$
        clc
        rts pc
1$:     sec
        rts pc

; C = 0 si R0 es una cifra
es_cifra:
        cmp r0, #'0
        blo 1$
        cmp r0, #'9
        bhi 1$
        clc
        rts pc
1$:     sec
        rts pc

; Número de línea en R5 (decimal, sin signo) -> R0; C = 1 si no hay
num_lin:
        jsr pc, salta_esp
        jsr pc, es_cifra
        bcs 9$
        mov r1, -(sp)
        clr r1
1$:     movb (r5), r0
        bic #177400, r0
        jsr pc, es_cifra
        bcs 2$
        inc r5
        sub #'0, r0
        mul #10., r1            ; r1 = r1 x 10 (16 bits)
        bcs 3$
        add r0, r1
        bcs 3$
        br  1$
2$:     mov r1, r0
        mov (sp)+, r1
        clc
9$:     rts pc
3$:     jmp e_desb

; Busca la línea R0 -> R0 = su dirección; si no está, error
busca_lin:
        jsr pc, busca_pos
        tst (r1)
        beq 1$
        cmp 2(r1), r0
        bne 1$
        mov r1, r0
        rts pc
1$:     jmp e_lin

; R1 = la primera línea con número >= R0 (o el final del programa)
busca_pos:
        mov #txtini, r1
1$:     tst (r1)
        beq 2$
        cmp 2(r1), r0
        bhis 2$
        mov (r1), r1
        br  1$
2$:     rts pc

; ------------------------------------------------------------ tokenizar
; crunch: linbuf -> tokbuf. R0 = número de línea, o -1 si no lleva
crunch: mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r5, -(sp)
        mov #linbuf, r5
        mov #-1, numlin
        jsr pc, salta_esp
        jsr pc, es_cifra
        bcs 1$
        jsr pc, num_lin
        mov r0, numlin
        jsr pc, salta_esp
1$:     mov #tokbuf, r2
2$:     movb (r5), r0
        bic #177400, r0
        beq 20$
        cmp r0, #'"
        bne 4$
        movb (r5)+, (r2)+       ; cadena: tal cual hasta las otras comillas
3$:     movb (r5), r0
        beq 2$
        movb (r5)+, (r2)+
        cmp r0, #'"
        bne 3$
        br  2$
4$:     cmp r0, #'?             ; ? = PRINT
        bne 5$
        inc r5
        movb #T_PRINT, (r2)+
        br  2$
5$:     cmp r0, #'a             ; minúsculas a mayúsculas
        blo 6$
        cmp r0, #'z
        bhi 6$
        sub #40, r0
        movb r0, (r5)
6$:     jsr pc, es_letra
        bcc 7$
        movb (r5)+, (r2)+       ; otro carácter: tal cual
        br  2$
7$:     jsr pc, palabra         ; R3 = fin de la palabra
        jsr pc, busca_kw        ; R0 = token o 0
        tst r0
        bne 8$
11$:    movb (r5)+, (r2)+       ; no es palabra clave: la copia
        cmp r5, r3
        blo 11$
        br  2$
8$:     movb r0, (r2)+
        mov r3, r5
        cmp r0, #T_REM          ; REM: lo demás, tal cual
        bne 9$
12$:    movb (r5)+, (r2)+
        bne 12$
        br  21$
9$:     cmp r0, #T_DATA         ; DATA: tal cual hasta ':' fuera de comillas
        bne 2$
        clr r4
13$:    movb (r5), r0
        beq 2$
        cmp r0, #'"
        bne 14$
        com r4
14$:    tst r4
        bne 15$
        cmp r0, #':
        beq 2$
15$:    movb (r5)+, (r2)+
        br  13$
20$:    clrb (r2)+
21$:    mov numlin, r0
        mov (sp)+, r5
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; Palabra en R5: letras y cifras (a mayúsculas) y un $ opcional -> R3 = su fin
palabra:
        mov r5, r3
1$:     movb (r3), r0
        bic #177400, r0
        cmp r0, #'a
        blo 2$
        cmp r0, #'z
        bhi 2$
        sub #40, r0
        movb r0, (r3)
2$:     jsr pc, es_letra
        bcc 3$
        jsr pc, es_cifra
        bcs 4$
3$:     inc r3
        br  1$
4$:     cmp r0, #'$
        bne 5$
        inc r3
5$:     rts pc

; ¿Es la palabra R5..R3 una palabra clave? R0 = token, o 0. Las que acaban en
; '(' (TAB(, SPC() piden ese carácter tras la palabra (y R3 lo incluye)
busca_kw:
        mov r1, -(sp)
        mov r4, -(sp)
        mov #kwtab, r1
        mov #T_END, r0
1$:     tstb (r1)
        beq 8$                  ; fin de la tabla
        mov r5, r4
2$:     cmp r4, r3
        beq 4$                  ; palabra entera comparada
        cmpb (r1)+, (r4)+
        beq 2$
3$:     tstb (r1)+              ; a la siguiente
        bne 3$
        inc r0
        br  1$
4$:     tstb (r1)
        beq 9$                  ; igual y de la misma longitud
        cmpb (r1), #'(
        bne 3$
        tstb 1(r1)
        bne 3$
        cmpb (r3), #'(
        bne 3$
        inc r3                  ; TAB( y SPC(: con el paréntesis
        br  9$
8$:     clr r0
9$:     mov (sp)+, r4
        mov (sp)+, r1
        rts pc

; ------------------------------------------------------ líneas: guardar
; ins_linea: la línea R0 con el texto de tokbuf (vacío: se borra)
ins_linea:
        mov r0, r4              ; número
        clr cont_lin
        jsr pc, busca_pos       ; R1 = posición
        tst (r1)
        beq 2$
        cmp 2(r1), r4
        bne 2$
        mov (r1), r2            ; ya existe: se borra
        mov r1, r3
        mov txtfin, r0
        add #2, r0              ; fin de lo que se mueve
1$:     mov (r2)+, (r3)+
        cmp r2, r0
        blo 1$
        jsr pc, encadena
2$:     tstb tokbuf
        beq 9$                  ; solo el número: borrar
        mov #tokbuf, r2         ; longitud de la línea nueva: 4 + texto + 0, par
3$:     tstb (r2)+
        bne 3$
        sub #tokbuf, r2
        inc r2
        bic #1, r2
        add #4, r2
        mov txtfin, r0          ; ¿cabe?
        add r2, r0
        cmp r0, #STRTOP-400
        bhis 8$
        mov txtfin, r3          ; mueve hacia arriba [R1, txtfin+2)
        add #2, r3
        mov r3, r0
        add r2, r0
4$:     mov -(r3), -(r0)
        cmp r3, r1
        bhi 4$
        mov #1, (r1)+           ; enlace provisional (no 0)
        mov r4, (r1)+
        mov #tokbuf, r0
5$:     movb (r0)+, (r1)+
        bne 5$
        jsr pc, encadena
9$:     jsr pc, limpia
        rts pc
8$:     jsr pc, encadena
        jmp e_mem

; Rehace los enlaces de las líneas y txtfin
encadena:
        mov r0, -(sp)
        mov r1, -(sp)
        mov #txtini, r1
1$:     tst (r1)
        beq 3$
        mov r1, r0
        add #4, r0
2$:     tstb (r0)+
        bne 2$
        inc r0
        bic #1, r0
        mov r0, (r1)
        mov r0, r1
        br  1$
3$:     mov r1, txtfin
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Borra las variables, las matrices, las cadenas y los datos
limpia: mov txtfin, r0
        add #2, r0
        mov r0, vartab
        mov r0, arytab
        mov r0, aryend
        mov #STRTOP, frestr
        clr tmpsp
        mov #txtini, datlin
        mov #txtini+4, datptr
        clr datmode
        rts pc

; --------------------------------------------------------------- órdenes
s_end:  clr cont_lin
        jmp listo

s_stop: jmp parado

s_rem:
s_else: jmp fin_linea

s_new:  clr @#txtini
        mov #txtini, txtfin
        jsr pc, limpia
        clr cont_lin
        jmp listo

s_cont: mov cont_lin, r0
        beq 1$
        mov r0, curlin
        mov cont_txt, r5
        jmp sig_stmt
1$:     jmp e_cont

; RUN [n]
s_run:  jsr pc, limpia
        clr cont_lin
        mov #PILA, sp
        jsr pc, num_lin
        bcs 1$
        jsr pc, busca_lin
        br  2$
1$:     mov #txtini, r0
        tst (r0)
        bne 2$
        jmp listo
2$:     mov r0, curlin
        mov r0, r5
        add #4, r5
        jmp sig_stmt

; GOTO n
s_goto: jsr pc, num_lin
        bcc va_a
        jmp e_sint
va_a:   jsr pc, busca_lin
        mov r0, curlin
        mov r0, r5
        add #4, r5
        jmp sig_stmt

; GOSUB n: marco [texto tras la orden][línea][1]
s_gosub:
        jsr pc, num_lin
        bcs 1$
        jsr pc, pila_ok
        mov r5, -(sp)
        mov curlin, -(sp)
        mov #1, -(sp)
        br  va_a
1$:     jmp e_sint

pila_ok:
        cmp sp, #STKMIN
        blos 1$
        rts pc
1$:     jmp e_mem

; RETURN: quita marcos hasta el de GOSUB
s_return:
1$:     cmp sp, #PILA
        bhis 3$
        cmp (sp), #1
        beq 2$
        add #12., sp            ; un marco de FOR
        br  1$
2$:     tst (sp)+
        mov (sp)+, curlin
        mov (sp)+, r5
        jmp fin_stmt
3$:     jmp e_ret

; FOR v = a TO b [STEP s]: marco [texto][línea][paso][límite][variable][2]
s_for:  jsr pc, var_crea        ; R0 = la variable
        tst tipo
        bne 9$
        mov r0, r4
        mov #'=, r1
        jsr pc, espera_c
        jsr pc, expr_int
        mov r0, (r4)
        jsr pc, salta_esp
        cmp r0, #T_TO
        bne 8$
        inc r5
        jsr pc, expr_int
        mov r0, r2              ; límite
        mov #1, r3              ; paso
        jsr pc, salta_esp
        cmp r0, #T_STEP
        bne 1$
        inc r5
        jsr pc, expr_int
        mov r0, r3
1$:     mov sp, r1              ; ¿hay un FOR de la misma variable? se quita
2$:     cmp r1, #PILA
        bhis 5$
        cmp (r1), #1
        beq 5$
        cmp 2(r1), r4
        beq 3$
        add #12., r1
        br  2$
3$:     add #12., r1
        mov r1, sp
5$:     jsr pc, pila_ok
        jsr pc, salta_esp       ; el marco apunta al final de la orden
        mov r5, -(sp)
        mov curlin, -(sp)
        mov r3, -(sp)
        mov r2, -(sp)
        mov r4, -(sp)
        mov #2, -(sp)
        jmp fin_stmt
8$:     jmp e_sint
9$:     jmp e_tipo

; NEXT [v[,w...]]
s_next: clr r4                  ; variable (0: la del último FOR)
        jsr pc, salta_esp
        jsr pc, es_letra
        bcs 1$
        jsr pc, var_crea
        tst tipo
        bne 9$
        mov r0, r4
1$:     cmp sp, #PILA           ; busca el marco
        bhis 8$
        cmp (sp), #2
        bne 8$
        tst r4
        beq 2$
        cmp 2(sp), r4
        beq 2$
        add #12., sp            ; un FOR de otra variable: se cierra
        br  1$
2$:     mov 2(sp), r0           ; la variable
        mov 6(sp), r1           ; paso
        add r1, (r0)
        bvs 4$                  ; se sale de los enteros: acaba
        mov (r0), r0
        tst r1
        bmi 3$
        cmp r0, 4(sp)
        bgt 4$
        br  5$
3$:     cmp r0, 4(sp)
        blt 4$
5$:     mov 10(sp), curlin      ; otra vuelta
        mov 12(sp), r5
        jmp fin_stmt
4$:     add #12., sp            ; acaba
        jsr pc, salta_esp
        cmp r0, #',
        bne 6$
        inc r5
        jsr pc, salta_esp
        br  s_next
6$:     jmp fin_stmt
8$:     jmp e_next
9$:     jmp e_tipo

; IF e THEN ... [ELSE ...]
s_if:   jsr pc, expr_int
        mov r0, r4
        jsr pc, salta_esp
        cmp r0, #T_THEN
        beq 1$
        cmp r0, #T_GOTO
        bne 8$
        tst r4                  ; IF e GOTO n
        beq 3$
        inc r5
        jmp s_goto
1$:     inc r5
        tst r4
        beq 3$
2$:     jsr pc, salta_esp       ; cierta: un número es GOTO; si no, órdenes
        jsr pc, es_cifra
        bcs 21$
        jmp s_goto
21$:    jmp sig_stmt
3$:     movb (r5), r0           ; falsa: busca ELSE en la línea
        bic #177400, r0
        beq 6$
        inc r5
        cmp r0, #'"
        bne 4$
41$:    movb (r5), r0
        beq 6$
        inc r5
        cmp r0, #'"
        bne 41$
        br  3$
4$:     cmp r0, #T_ELSE
        bne 3$
        br  2$
6$:     jmp fin_linea
8$:     jmp e_sint

; ON e GOTO|GOSUB n1, n2...
s_on:   jsr pc, expr_int
        mov r0, r4
        jsr pc, salta_esp
        mov r0, r3              ; GOTO o GOSUB
        cmp r0, #T_GOTO
        beq 1$
        cmp r0, #T_GOSUB
        bne 8$
1$:     inc r5
        clr r2                  ; el número elegido (0: ninguno)
2$:     jsr pc, num_lin
        bcs 8$
        dec r4
        bne 3$
        mov r0, r2
3$:     jsr pc, salta_esp
        cmp r0, #',
        bne 4$
        inc r5
        br  2$
4$:     tst r2                  ; fuera de rango: sigue
        bne 5$
        jmp fin_stmt
5$:     mov r2, r0
        cmp r3, #T_GOSUB
        bne 6$
        jsr pc, pila_ok
        mov r5, -(sp)
        mov curlin, -(sp)
        mov #1, -(sp)
6$:     jmp va_a
8$:     jmp e_sint

; LIST [a][-[b]]
s_list: clr r3                  ; desde
        mov #-1, r4             ; hasta
        jsr pc, num_lin
        bcs 1$
        mov r0, r3
        mov r0, r4
1$:     jsr pc, salta_esp
        cmp r0, #'-
        bne 3$
        inc r5
        mov #-1, r4
        jsr pc, num_lin
        bcs 3$
        mov r0, r4
3$:     mov #txtini, r2
4$:     tst (r2)
        beq 9$
        tst kb_parar
        bne 9$
        cmp 2(r2), r3
        blo 7$
        cmp 2(r2), r4
        bhi 9$
        mov 2(r2), r0
        jsr pc, pnum_u
        mov #40, r0
        jsr pc, p_putc
        mov r2, r1
        add #4, r1
        jsr pc, destok
        mov #12, r0
        jsr pc, p_putc
7$:     mov (r2), r2
        br  4$
9$:     clr kb_parar
        jmp listo

; Escribe el texto tokenizado de R1 (hasta el 0)
destok: mov r2, -(sp)
        clr r2                  ; 1: dentro de comillas; 2: tras REM
1$:     movb (r1)+, r0
        bic #177400, r0
        beq 9$
        tst r2
        bne 5$
        cmp r0, #T_END
        blo 5$
        cmp r0, #T_REM
        bne 2$
        mov #2, r2
2$:     mov r1, -(sp)           ; palabra clave
        mov #kwtab, r1
        sub #T_END, r0
3$:     dec r0
        bmi 4$
31$:    tstb (r1)+
        bne 31$
        br  3$
4$:     mov r1, r0
        jsr pc, puts
        mov (sp)+, r1
        br  1$
5$:     cmp r0, #'"
        bne 6$
        cmp r2, #2
        beq 6$
        com r2                  ; entra o sale de las comillas
        bic #177776, r2
6$:     cmp r0, #20             ; 00-0F: literal
        bhis 7$
        mov r0, -(sp)
        mov #17, r0
        jsr pc, p_putc
        mov (sp)+, r0
7$:     jsr pc, p_putc
        br  1$
9$:     mov (sp)+, r2
        rts pc

; DATA: se salta hasta el final de la orden
s_data: clr r1
1$:     movb (r5), r0
        beq 3$
        cmp r0, #'"
        bne 2$
        com r1
2$:     tst r1
        bne 21$
        cmp r0, #':
        beq 3$
21$:    inc r5
        br  1$
3$:     jmp fin_stmt

; RESTORE [n]
s_restore:
        jsr pc, num_lin
        bcs 1$
        jsr pc, busca_lin
        br  2$
1$:     mov #txtini, r0
2$:     mov r0, datlin
        add #4, r0
        mov r0, datptr
        clr datmode
        jmp fin_stmt

; READ v[, w...]
s_read: jsr pc, var_crea
        mov r0, r4              ; destino
        mov tipo, r3
        mov r5, -(sp)           ; el texto del programa, mientras se lee el dato
        jsr pc, dato            ; R5 = el dato
        tst r3
        bne 2$
        jsr pc, val_num         ; entero (con signo)
        bcs 7$
        mov r0, (r4)
        br  3$
2$:     jsr pc, dato_cad        ; R0 = descriptor
        mov r4, r2
        jsr pc, asigna_cad
3$:     jsr pc, salta_esp       ; tras el dato: ',' sigue; si no, otra DATA
        cmp r0, #',
        bne 4$
        inc r5
        mov r5, datptr
        mov #1, datmode
        br  5$
4$:     mov r5, datptr
        clr datmode
5$:     mov (sp)+, r5
        jsr pc, salta_esp
        cmp r0, #',
        bne 6$
        inc r5
        br  s_read
6$:     jmp fin_stmt
7$:     mov datlin, curlin      ; el error, en la línea del DATA
        jmp e_sint

; R5 = el siguiente dato (buscando DATA si hace falta)
dato:   mov datptr, r5
        tst datmode
        bne 9$
1$:     movb (r5), r0           ; busca un DATA
        bic #177400, r0
        bne 2$
        mov datlin, r0          ; fin de línea: la siguiente
        mov (r0), r0
        tst (r0)
        beq 8$
        mov r0, datlin
        mov r0, r5
        add #4, r5
        br  1$
2$:     inc r5
        cmp r0, #'"
        bne 3$
21$:    movb (r5), r0
        beq 1$
        inc r5
        cmp r0, #'"
        bne 21$
        br  1$
3$:     cmp r0, #T_REM          ; REM: el resto de la línea no cuenta
        bne 4$
31$:    tstb (r5)+
        bne 31$
        dec r5
        br  1$
4$:     cmp r0, #T_DATA
        bne 1$
        mov #1, datmode
9$:     rts pc
8$:     jmp e_datos

; DIM a(n[,m...])[, b$(...)...]
s_dim:  jsr pc, salta_esp
        jsr pc, es_letra
        bcs 8$
        jsr pc, nombre          ; vnom
        jsr pc, salta_esp
        cmp r0, #'(
        bne 8$
        jsr pc, busca_mat
        bcc 7$                  ; ya existe
        jsr pc, indices         ; R1 = cuántos; los valores, en idx
        mov #1, r2              ; DIM n: de 0 a n
        jsr pc, crea_mat
        jsr pc, salta_esp
        cmp r0, #',
        bne 1$
        inc r5
        br  s_dim
1$:     jmp fin_stmt
7$:     jmp e_dim
8$:     jmp e_sint

; ---------------------------------------------------------------- datos
txtfin: .word 0                 ; el enlace 0 del final del programa
vartab: .word 0
arytab: .word 0
aryend: .word 0
frestr: .word 0                 ; la cadena más baja
curlin: .word 0                 ; línea que se ejecuta (0: modo directo)
cont_lin: .word 0               ; para CONT (0: no se puede)
cont_txt: .word 0
datlin: .word 0                 ; READ: línea y posición
datptr: .word 0
datmode: .word 0                ; 1: datptr está en un dato
numlin: .word 0
semilla: .word 1                ; RND

m_bienv: .byte 14, 6, 036
        .ascii /uPDP-11 BASIC/
        .byte 6, 037, 12, 0
m_libres: .ascii / bytes libres/
        .byte 12, 0
m_listo: .ascii /Listo./
        .byte 12, 0
m_en:   .asciz / en /
m_parado: .asciz /Parado/
m_err:  .asciz /Error de sintaxis/
        .asciz /Sin memoria/
        .byte 'L, 22
        .asciz /nea inexistente/
        .asciz /RETURN sin GOSUB/
        .asciz /NEXT sin FOR/
        .asciz /Fuera de datos/
        .ascii /Valor no v/
        .byte 20
        .asciz /lido/
        .asciz /Desbordamiento/
        .ascii /Divisi/
        .byte 23
        .asciz /n por cero/
        .asciz /Tipos distintos/
        .asciz /Indice fuera de rango/
        .asciz /Matriz ya dimensionada/
        .asciz /Cadena demasiado larga/
        .asciz /No se puede continuar/
        .asciz /No disponible/
        .asciz /Nombre demasiado largo/
        .asciz /Error de bus/
        .ascii /Instrucci/
        .byte 23
        .asciz /n ilegal/
        .asciz /Fichero no encontrado/
        .even

; bexpr.s - BASIC de la Xyloni: expresiones, números y funciones
;
; expr: la expresión de R5 -> R0 y TIPO (0 entero; 1 cadena: R0 = descriptor).
; Precedencia, de menos a más: OR XOR; AND; NOT; = <> < > <= >=; + -; * / MOD;
; - unario. Enteros de 16 bits con signo: + - * dan "Desbordamiento" si no caben.
; Las cadenas intermedias son temporales (tmpdesc, se liberan al usarlas y al
; acabar cada orden).

TMPN = 8.                       ; temporales de cadena

; Mira el siguiente byte de R5 (tras los espacios) -> R1, sin tocar R0
mira:   cmpb (r5), #40
        bne 1$
        inc r5
        br  mira
1$:     movb (r5), r1
        bic #177400, r1
        rts pc

ent:    tst tipo
        bne 1$
        rts pc
1$:     jmp e_tipo

cad:    tst tipo
        beq 1$
        rts pc
1$:     jmp e_tipo

expr_int:
        jsr pc, expr
        br  ent

expr_cad:
        jsr pc, expr
        br  cad

; ----------------------------------------------------------------- niveles
; expr conserva R2-R4 (las órdenes guardan ahí los argumentos ya leídos)
expr:   mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        jsr pc, e_or
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc

e_or:   jsr pc, e_and
1$:     jsr pc, mira
        cmp r1, #T_OR
        beq 2$
        cmp r1, #T_XOR
        beq 3$
        rts pc
2$:     inc r5
        jsr pc, ent
        mov r0, -(sp)
        jsr pc, e_and
        jsr pc, ent
        bis (sp)+, r0
        br  1$
3$:     inc r5
        jsr pc, ent
        mov r0, -(sp)
        jsr pc, e_and
        jsr pc, ent
        mov (sp)+, r1
        xor r1, r0
        br  1$

e_and:  jsr pc, e_not
1$:     jsr pc, mira
        cmp r1, #T_AND
        beq 2$
        rts pc
2$:     inc r5
        jsr pc, ent
        mov r0, -(sp)
        jsr pc, e_not
        jsr pc, ent
        mov (sp)+, r1
        com r1
        bic r1, r0
        br  1$

e_not:  jsr pc, mira
        cmp r1, #T_NOT
        bne e_rel
        inc r5
        jsr pc, e_not
        jsr pc, ent
        com r0
        rts pc

; Relación: -1 si se cumple, 0 si no. Bits: 1 menor, 2 igual, 4 mayor
e_rel:  jsr pc, e_add
        clr r2
1$:     jsr pc, mira
        cmp r1, #'<
        bne 2$
        bis #1, r2
        br  4$
2$:     cmp r1, #'=
        bne 3$
        bis #2, r2
        br  4$
3$:     cmp r1, #'>
        bne 5$
        bis #4, r2
4$:     inc r5
        br  1$
5$:     tst r2
        bne 6$
        rts pc
6$:     mov tipo, -(sp)
        mov r0, -(sp)
        mov r2, -(sp)
        jsr pc, e_add
        mov (sp)+, r2
        mov (sp)+, r3           ; izquierda
        cmp (sp)+, tipo
        bne 9$
        tst tipo
        bne 7$
        mov #1, r1              ; enteros
        cmp r3, r0
        blt 8$
        beq 71$
        mov #4, r1
        br  8$
71$:    mov #2, r1
        br  8$
7$:     jsr pc, cmp_cad         ; cadenas
        mov r0, -(sp)
        jsr pc, tmp_libera      ; la derecha
        mov r3, r0
        jsr pc, tmp_libera
        tst (sp)+
8$:     clr r0
        clr tipo
        bit r1, r2
        beq 81$
        com r0
81$:    rts pc
9$:     jmp e_tipo

e_add:  jsr pc, e_mul
1$:     jsr pc, mira
        cmp r1, #'+
        beq 2$
        cmp r1, #'-
        beq 3$
        rts pc
2$:     inc r5
        tst tipo
        bne 4$
        mov r0, -(sp)
        jsr pc, e_mul
        jsr pc, ent
        add (sp)+, r0
        bvs 8$
        br  1$
4$:     mov r0, -(sp)           ; cadenas: concatena
        jsr pc, e_mul
        jsr pc, cad
        mov (sp)+, r1
        jsr pc, concat
        br  1$
3$:     inc r5
        jsr pc, ent
        mov r0, -(sp)
        jsr pc, e_mul
        jsr pc, ent
        mov (sp)+, r1
        sub r0, r1
        bvs 8$
        mov r1, r0
        br  1$
8$:     jmp e_desb

e_mul:  jsr pc, e_un
1$:     jsr pc, mira
        cmp r1, #'*
        beq 2$
        cmp r1, #'/
        beq 3$
        cmp r1, #T_MOD
        beq 3$
        rts pc
2$:     inc r5
        jsr pc, ent
        mov r0, -(sp)
        jsr pc, e_un
        jsr pc, ent
        mov (sp)+, r2
        mul r0, r2              ; R2:R3 = producto; C = 1 si no cabe en 16 bits
        bcs 8$
        mov r3, r0
        br  1$
3$:     inc r5                  ; / y MOD
        mov r1, -(sp)
        jsr pc, ent
        mov r0, -(sp)
        jsr pc, e_un
        jsr pc, ent
        tst r0
        beq 9$
        mov r0, r2
        mov (sp)+, r1           ; dividendo, con su signo en R0
        sxt r0
        div r2, r0              ; R0 = cociente, R1 = resto
        bvs 8$
        cmp (sp)+, #T_MOD
        bne 1$
        mov r1, r0
        br  1$
8$:     jmp e_desb
9$:     jmp e_div0

e_un:   jsr pc, mira
        cmp r1, #'-
        bne 1$
        inc r5
        jsr pc, e_un
        jsr pc, ent
        neg r0
        rts pc
1$:     cmp r1, #'+
        bne e_prim
        inc r5
        br  e_un

; Primario: número, cadena, (expresión), variable o función
e_prim: jsr pc, mira
        cmp r1, #'(
        bne 1$
        inc r5
        cmp sp, #STKMIN
        blos 8$
        jsr pc, expr
        jmp cierra
1$:     cmp r1, #'"
        bne 3$
        inc r5                  ; cadena literal
        mov r5, r2
2$:     movb (r5), r0
        beq 21$
        inc r5
        cmp r0, #'"
        bne 2$
        mov r5, r1
        dec r1
        br  22$
21$:    mov r5, r1
22$:    sub r2, r1              ; longitud
        jmp tmp_nuevo
3$:     cmp r1, #'&
        beq 4$
        mov r1, r0
        jsr pc, es_cifra
        bcs 5$
4$:     jsr pc, num_const
        clr tipo
        rts pc
5$:     jsr pc, es_letra        ; variable
        bcs 6$
        jsr pc, var_lee         ; R0 = valor (o descriptor)
        tst tipo
        bne 51$
        mov (r0), r0
51$:    rts pc
6$:     cmp r1, #T_ABS          ; función
        blo 7$
        cmp r1, #T_TIME
        bhi 7$
        sub #T_ABS, r1
        asl r1
        jmp @ftab(r1)
7$:     jmp e_sint
8$:     jmp e_mem

; ---------------------------------------------------------------- números
; Constante en R5: decimal (hasta 65535), &H hexadecimal o &O octal -> R0
num_const:
        mov r1, -(sp)
        mov r2, -(sp)
        mov #10., r2            ; base
        cmpb (r5), #'&
        bne 2$
        inc r5
        movb (r5)+, r0
        bic #40, r0             ; a mayúsculas
        mov #16., r2
        cmp r0, #'H
        beq 1$
        mov #8., r2
        cmp r0, #'O
        beq 1$
        jmp e_sint
1$:     jsr pc, cifra_base      ; al menos una cifra
        bcs 7$
2$:     clr r1
3$:     jsr pc, cifra_base      ; R0 = valor de la cifra o C = 1
        bcs 5$
        inc r5
        mov r0, -(sp)
        mov r1, r0
        mov r2, r1
        jsr pc, mul_u           ; R0 = R0 x R1, C = 1 si no cabe
        bcs 6$
        add (sp)+, r0
        bcs 8$
        mov r0, r1
        br  3$
5$:     mov r1, r0
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc
6$:     tst (sp)+
8$:     jmp e_desb
7$:     jmp e_sint

; Cifra de la base R2 en (R5) -> R0 = su valor; C = 1 si no lo es
cifra_base:
        movb (r5), r0
        bic #177400, r0
        cmp r0, #'a
        blo 1$
        sub #40, r0
1$:     sub #'0, r0
        cmp r0, #9.
        blos 2$
        sub #'A-'0-10., r0
        cmp r0, #10.
        blo 3$
2$:     cmp r0, r2
        bhis 3$
        clc
        rts pc
3$:     sec
        rts pc

; R0 = R0 x R1 sin signo (16 bits); C = 1 si no cabe
mul_u:  mov r2, -(sp)
        mov r3, -(sp)
        mov r0, r3
        clr r0
        mov #16., r2
1$:     asl r0
        bcs 3$
        asl r3
        bcc 2$
        add r1, r0
        bcs 3$
2$:     sob r2, 1$
        clc
        br  4$
3$:     sec
4$:     mov (sp)+, r3
        mov (sp)+, r2
        rts pc

; Número con signo en R5 (READ, INPUT, VAL) -> R0; C = 1 si no hay número
val_num:
        jsr pc, salta_esp
        clr -(sp)               ; signo
        cmp r0, #'-
        bne 1$
        inc (sp)
        inc r5
        br  2$
1$:     cmp r0, #'+
        bne 2$
        inc r5
2$:     jsr pc, salta_esp
        cmp r0, #'&
        beq 3$
        jsr pc, es_cifra
        bcs 8$
3$:     jsr pc, num_const
        tst (sp)+
        beq 4$
        neg r0
4$:     clc
        rts pc
8$:     tst (sp)+
        sec
        rts pc

; R0 con signo -> numbuf ("-123" o " 123", sin espacio detrás); R1 = numbuf, R0 = longitud
fmt_num:
        mov r2, -(sp)
        mov #40, r2
        tst r0
        bpl 1$
        neg r0
        mov #'-, r2
1$:     jsr pc, cifras          ; R1 = primera cifra (en numbuf)
        movb r2, -(r1)
        br  fmt_fin
; R0 sin signo -> numbuf, sin espacio
fmt_u:  mov r2, -(sp)
        jsr pc, cifras
fmt_fin:
        mov #numfin, r0
        sub r1, r0
        mov (sp)+, r2
        rts pc

; Cifras decimales de R0 (sin signo) que acaban en numfin -> R1 = la primera
cifras: mov r3, -(sp)
        mov #numfin, r3
        clrb (r3)
1$:     mov r0, r1              ; R0:R1 = 0:valor
        clr r0
        div #10., r0            ; R0 = cociente, R1 = resto
        add #'0, r1
        movb r1, -(r3)
        tst r0
        bne 1$
        mov r3, r1
        mov (sp)+, r3
        rts pc

; Escribe R0 con signo, como PRINT: " 12 " o "-12 "
pnum:   mov r0, -(sp)
        mov r1, -(sp)
        jsr pc, fmt_num
        mov r1, r0
        jsr pc, puts
        mov #40, r0
        jsr pc, p_putc
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Escribe R0 sin signo y sin espacios
pnum_u: mov r0, -(sp)
        mov r1, -(sp)
        jsr pc, fmt_u
        mov r1, r0
        jsr pc, puts
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; --------------------------------------------------------- temporales
; tmp_nuevo: cadena de R1 bytes en R2 -> R0 = su descriptor; TIPO = 1
tmp_nuevo:
        mov tmpsp, r0
        cmp r0, #TMPN
        bhis 1$
        inc tmpsp
        asl r0
        asl r0
        add #tmpdesc, r0
        mov r1, (r0)
        mov r2, 2(r0)
        mov #1, tipo
        rts pc
1$:     jmp e_mem

; tmp_libera: si R0 es el último temporal, se libera
tmp_libera:
        mov r1, -(sp)
        mov tmpsp, r1
        beq 1$
        dec r1
        asl r1
        asl r1
        add #tmpdesc, r1
        cmp r1, r0
        bne 1$
        dec tmpsp
1$:     mov (sp)+, r1
        rts pc

; Concatena: R1 = descriptor izquierdo, R0 = derecho -> R0 = el nuevo
concat: mov r2, -(sp)
        mov r3, -(sp)
        mov r1, -(sp)           ; izquierdo
        mov r0, -(sp)           ; derecho
        mov (r1), r0
        add @(sp), r0
        cmp r0, #255.
        bhi 8$
        mov r0, -(sp)           ; longitud
        jsr pc, str_alloc       ; R1 = sitio (las cadenas pueden moverse)
        mov r1, -(sp)
        mov r1, r3
        mov 6(sp), r0           ; izquierdo
        jsr pc, copia_d
        mov 4(sp), r0           ; derecho
        jsr pc, copia_d
        mov (sp)+, r2           ; sitio
        mov (sp)+, r1           ; longitud
        mov (sp)+, r0
        jsr pc, tmp_libera
        mov (sp)+, r0
        jsr pc, tmp_libera
        jsr pc, tmp_nuevo
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc
8$:     jmp e_larga

; Copia la cadena del descriptor R0 a R3 (R3 avanza)
copia_d:
        mov r1, -(sp)
        mov r2, -(sp)
        mov (r0), r1
        beq 2$
        mov 2(r0), r2
1$:     movb (r2)+, (r3)+
        sob r1, 1$
2$:     mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; Compara las cadenas R3 (izquierda) y R0 (derecha) -> R1 = 1, 2 o 4
cmp_cad:
        mov r0, -(sp)
        mov r2, -(sp)
        mov r4, -(sp)
        mov (r3), r1            ; longitudes
        mov (r0), r4
        mov 2(r3), r2
        mov 2(r0), r0
1$:     tst r1
        beq 4$
        tst r4
        beq 5$                  ; la derecha se acaba antes: mayor
        cmpb (r2)+, (r0)+
        bhi 5$
        blo 6$
        dec r1
        dec r4
        br  1$
4$:     tst r4
        bne 6$
        mov #2, r1              ; iguales
        br  9$
5$:     mov #4, r1
        br  9$
6$:     mov #1, r1
9$:     mov (sp)+, r4
        mov (sp)+, r2
        mov (sp)+, r0
        rts pc

; Nueva cadena temporal con los R1 bytes de R2 (los copia al montón) -> R0
cad_nueva:
        mov r3, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r1, r0
        jsr pc, str_alloc       ; R1 = sitio
        mov r1, r3
        mov (sp)+, r2
        mov (sp), r0
        beq 2$
1$:     movb (r2)+, (r3)+
        sob r0, 1$
2$:     mov r1, r2
        mov (sp)+, r1
        jsr pc, tmp_nuevo
        mov (sp)+, r3
        rts pc

; -------------------------------------------------------------- funciones
ftab:   .word f_abs, f_sgn, f_rnd, f_peek, f_deek, f_len, f_left, f_mid
        .word f_right, f_chr, f_asc, f_str, f_val, f_hex, f_oct, f_fre, f_time

; Argumento entero entre paréntesis tras el token
arg_int:
        inc r5
        jsr pc, abre
        jsr pc, expr_int
        jmp cierra

arg_cad:
        inc r5
        jsr pc, abre
        jsr pc, expr_cad
        jmp cierra

f_abs:  jsr pc, arg_int
        tst r0
        bpl 1$
        neg r0
1$:     rts pc

f_sgn:  jsr pc, arg_int
        tst r0
        beq 2$
        bmi 1$
        mov #1, r0
        rts pc
1$:     mov #-1, r0
2$:     rts pc

; RND(n): de 0 a n-1 (n > 0); RND(0): el último; RND(-n): siembra
f_rnd:  jsr pc, arg_int
        tst r0
        bgt 1$
        beq 3$
        neg r0
        bis #1, r0
        mov r0, semilla
        clr r0
        rts pc
1$:     mov r0, -(sp)
        mov semilla, r0         ; xorshift de 16 bits
        mov r0, r1
        ash #7, r1
        xor r1, r0
        mov r0, r1
        clc
        ror r1
        ash #-8., r1
        bic #177600, r1
        xor r1, r0
        mov r0, r1
        swab r1
        clrb r1
        xor r1, r0
        mov r0, semilla
        mov r0, r1              ; R0:R1 = 0:(15 bits): el cociente cabe
        bic #100000, r1
        clr r0
        div (sp)+, r0           ; resto en R1
        mov r1, r0
        rts pc
3$:     mov semilla, r0
        bic #100000, r0
        rts pc

f_peek: jsr pc, arg_int
        movb (r0), r0
        bic #177400, r0
        rts pc

f_deek: jsr pc, arg_int
        mov (r0), r0
        rts pc

f_len:  jsr pc, arg_cad
        jsr pc, tmp_libera
        mov (r0), r0
        clr tipo
        rts pc

; LEFT$(s$, n)
f_left: jsr pc, sub_args1       ; R3 = descriptor, R0 = n
        clr r2                  ; desde el principio
        br  sub_hace
; RIGHT$(s$, n)
f_right:
        jsr pc, sub_args1
        mov (r3), r2
        sub r0, r2              ; desde len - n
        bpl sub_hace
        clr r2
        br  sub_hace
; MID$(s$, i[, n])
f_mid:  inc r5
        jsr pc, abre
        jsr pc, expr_cad
        mov r0, r3
        jsr pc, coma
        jsr pc, expr_int
        dec r0                  ; de 1 en adelante
        bmi 9$
        mov r0, r2
        mov #255., r0
        jsr pc, mira
        cmp r1, #',
        bne 1$
        inc r5
        mov r2, -(sp)
        mov r3, -(sp)
        jsr pc, expr_int
        mov (sp)+, r3
        mov (sp)+, r2
1$:     jsr pc, cierra
        tst r0
        bmi 9$
        br  sub_hace
9$:     jmp e_valor

; (s$, n) -> R3 = descriptor, R0 = n (>= 0)
sub_args1:
        inc r5
        jsr pc, abre
        jsr pc, expr_cad
        mov r0, -(sp)
        jsr pc, coma
        jsr pc, expr_int
        mov (sp)+, r3
        jsr pc, cierra
        tst r0
        bmi 1$
        rts pc
1$:     jmp e_valor

; Subcadena de R3 desde R2 (0...) de R0 bytes como mucho -> temporal
sub_hace:
        mov (r3), r1            ; disponibles desde R2
        sub r2, r1
        bpl 1$
        clr r1
1$:     cmp r0, r1
        bhis 2$
        mov r0, r1              ; R1 = longitud
2$:     mov r3, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r1, r0
        jsr pc, str_alloc       ; R1 = sitio (la fuente puede moverse)
        mov (sp)+, r2
        add 2(r3), r2           ; la fuente, ya en su sitio
        mov r1, r0
        mov (sp), r1            ; longitud
        beq 4$
3$:     movb (r2)+, (r0)+
        sob r1, 3$
4$:     sub (sp), r0            ; el sitio
        mov r0, r2
        mov (sp)+, r1
        mov (sp)+, r0
        jsr pc, tmp_libera      ; la fuente
        jmp tmp_nuevo

f_chr:  jsr pc, arg_int
        cmp r0, #255.
        bhi 1$
        movb r0, unchar
        mov #1, r1
        mov #unchar, r2
        jmp cad_nueva
1$:     jmp e_valor

f_asc:  jsr pc, arg_cad
        jsr pc, tmp_libera
        tst (r0)
        beq 1$
        movb @2(r0), r0
        bic #177400, r0
        clr tipo
        rts pc
1$:     jmp e_valor

f_str:  jsr pc, arg_int
        jsr pc, fmt_num
        mov r0, -(sp)
        mov r1, r2
        mov (sp)+, r1
        jmp cad_nueva

f_hex:  mov #4, -(sp)           ; bits por cifra
        br  f_base
f_oct:  mov #3, -(sp)
f_base: jsr pc, arg_int
        mov (sp)+, r3
        mov #numfin, r2
        clrb (r2)
1$:     mov r0, r1              ; la cifra baja
        bic #177760, r1
        cmp r3, #4
        beq 2$
        bic #10, r1
2$:     add #'0, r1
        cmp r1, #'9
        blos 3$
        add #'A-'9-1, r1
3$:     movb r1, -(r2)
        mov r3, r1              ; R0 >>= R3 (sin signo)
4$:     clc
        ror r0
        sob r1, 4$
        tst r0
        bne 1$
        mov #numfin, r1
        sub r2, r1
        jmp cad_nueva

f_val:  jsr pc, arg_cad
        mov r0, -(sp)
        mov (r0), r1            ; a valbuf, con un 0
        mov 2(r0), r2
        mov #valbuf, r3
        tst r1
        beq 2$
1$:     movb (r2)+, (r3)+
        sob r1, 1$
2$:     clrb (r3)
        mov (sp)+, r0
        jsr pc, tmp_libera
        mov r5, -(sp)
        mov #valbuf, r5
        jsr pc, val_num
        bcc 3$
        clr r0
3$:     mov (sp)+, r5
        clr tipo
        rts pc

; FRE(x): bytes libres (como mucho 32767); con una cadena, recoge antes la basura
f_fre:  inc r5
        jsr pc, abre
        jsr pc, expr
        jsr pc, cierra
        tst tipo
        beq 1$
        jsr pc, tmp_libera
        jsr pc, recoge
1$:     mov frestr, r0
        sub aryend, r0
        bpl 2$
        mov #32767., r0
2$:     clr tipo
        rts pc

f_time: inc r5
        mov @#VGA_FRM, r0
        clr tipo
        rts pc

; ---------------------------------------------------------------- datos
tipo:   .word 0
tmpsp:  .word 0
tmpdesc: .blkw TMPN*2
unchar: .word 0
numbuf: .blkb 8.
numfin: .byte 0
        .even
valbuf: .blkb 256.

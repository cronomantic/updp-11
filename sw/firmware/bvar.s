; bvar.s - BASIC de la Xyloni: variables, matrices y cadenas
;
; Variable simple (12 bytes, de vartab a arytab): nombre (8 bytes, con el bit 7
; del primero a 1 si es de cadena) y valor (entero; o cadena: longitud,
; dirección). Matriz (de arytab a aryend): nombre (8), tamaño total (bytes),
; dimensiones n, n tamaños, y los elementos (2 bytes; 4 las de cadena).
; Las cadenas viven en el montón, que baja desde STRTOP hasta frestr; cuando no
; cabe una, recoge compacta las vivas (las de variables, matrices y temporales).

MARGEN = 100                    ; bytes entre matrices y cadenas

; Nombre en R5 (letras y cifras, hasta 8, y $ opcional) -> vnom y TIPO
nombre: mov r1, -(sp)
        mov r2, -(sp)
        clr vnom
        clr vnom+2
        clr vnom+4
        clr vnom+6
        mov #vnom, r1
        clr r2
1$:     movb (r5), r0
        bic #177400, r0
        jsr pc, es_letra
        bcc 2$
        jsr pc, es_cifra
        bcs 3$
2$:     cmp r2, #8.
        bhis 8$
        movb r0, (r1)+
        inc r2
        inc r5
        br  1$
3$:     clr tipo
        cmp r0, #'$
        bne 4$
        inc r5
        mov #1, tipo
        bisb #200, vnom
4$:     mov (sp)+, r2
        mov (sp)+, r1
        rts pc
8$:     jmp e_nombre

; var_lee: la variable de R5 para leerla (si no existe vale 0 o "" y no se
; crea); var_crea: para escribirla (se crea). -> R0 = dirección del valor
var_lee:
        clr crear
        br  var_ref
var_crea:
        mov #1, crear
var_ref:
        jsr pc, salta_esp
        jsr pc, es_letra
        bcs 9$
        jsr pc, nombre
        jsr pc, mira
        cmp r1, #'(
        beq mat_ref
        jsr pc, busca_var
        bcs 2$
1$:     add #8., r0
        rts pc
2$:     tst crear
        bne 3$
        mov #cero, r0
        clr cero
        clr cero+2
        rts pc
3$:     jsr pc, crea_var
        br  1$
9$:     jmp e_sint

; Busca vnom entre las simples -> R0 = la entrada, C = 0; C = 1 si no está
busca_var:
        mov vartab, r0
1$:     cmp r0, arytab
        bhis 8$
        cmp (r0), vnom
        bne 2$
        cmp 2(r0), vnom+2
        bne 2$
        cmp 4(r0), vnom+4
        bne 2$
        cmp 6(r0), vnom+6
        bne 2$
        clc
        rts pc
2$:     add #12., r0
        br  1$
8$:     sec
        rts pc

; Crea la variable simple vnom (las matrices suben 12 bytes) -> R0 = la entrada
crea_var:
        mov r1, -(sp)
        mov r2, -(sp)
        mov #12., r0
        jsr pc, hueco
        mov aryend, r1
        mov r1, r2
        add #12., r2
1$:     cmp r1, arytab
        blos 2$
        mov -(r1), -(r2)
        br  1$
2$:     mov arytab, r0
        mov vnom, (r0)
        mov vnom+2, 2(r0)
        mov vnom+4, 4(r0)
        mov vnom+6, 6(r0)
        clr 8.(r0)
        clr 10.(r0)
        add #12., arytab
        add #12., aryend
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; Elemento de matriz: vnom( i [, j...] ) -> R0 = su dirección. Si la matriz no
; existe, se crea con 11 elementos (0-10) por dimensión
mat_ref:
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov vnom, -(sp)         ; los índices pueden usar otras variables
        mov vnom+2, -(sp)
        mov vnom+4, -(sp)
        mov vnom+6, -(sp)
        mov tipo, -(sp)
        mov crear, -(sp)
        jsr pc, indices         ; R1 = cuántos, valores en idx
        mov (sp)+, crear
        mov (sp)+, tipo
        mov (sp)+, vnom+6
        mov (sp)+, vnom+4
        mov (sp)+, vnom+2
        mov (sp)+, vnom
        jsr pc, busca_mat
        bcc 1$
        clr r2                  ; no existe: 11 por dimensión
        jsr pc, crea_mat
1$:     mov r0, r4              ; la entrada
        cmp 10.(r4), r1
        bne 8$
        mov r5, -(sp)           ; R5 sirve de puntero a las dimensiones
        mov r4, r5
        add #12., r5
        mov #idx, r2
        clr r3                  ; desplazamiento (en elementos)
2$:     mov (r2)+, r0           ; índice k
        cmp r0, (r5)
        bhis 7$
        mul (r5)+, r3           ; desplazamiento x tamaño de la dimensión k
        add r0, r3
        dec r1
        bne 2$
        mov (sp)+, r5
        tst tipo
        beq 3$
        asl r3                  ; 4 bytes por elemento de cadena
3$:     asl r3
        mov 10.(r4), r0         ; los elementos empiezan tras las dimensiones
        asl r0
        add #12., r0
        add r4, r0
        add r3, r0
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc
7$:     mov (sp)+, r5
8$:     jmp e_ind

; Índices: ( e1 [, e2 ...] ) -> R1 = cuántos (1-4), los valores en idx. Mientras
; se evalúan (puede haber matrices dentro), los valores van en la pila, encima de
; la dirección de vuelta
indices:
        inc r5                  ; '('
        clr r2                  ; cuántos
1$:     mov r2, -(sp)
        jsr pc, expr_int
        mov (sp)+, r2
        mov r0, -(sp)
        inc r2
        cmp r2, #4
        bhi 8$
        jsr pc, mira
        cmp r1, #',
        bne 2$
        inc r5
        br  1$
2$:     cmp r1, #')
        bne 9$
        inc r5
        mov r2, r1
        asl r2
3$:     sub #2, r2
        mov (sp)+, idx(r2)
        tst r2
        bne 3$
        rts pc
8$:     jmp e_ind
9$:     jmp e_sint

; Busca la matriz vnom -> R0 = la entrada, C = 0; C = 1 si no está
busca_mat:
        mov arytab, r0
1$:     cmp r0, aryend
        bhis 8$
        cmp (r0), vnom
        bne 2$
        cmp 2(r0), vnom+2
        bne 2$
        cmp 4(r0), vnom+4
        bne 2$
        cmp 6(r0), vnom+6
        bne 2$
        clc
        rts pc
2$:     add 8.(r0), r0
        br  1$
8$:     sec
        rts pc

; Crea la matriz vnom con R1 dimensiones: R2 = 1, de tamaños idx+1 (DIM);
; R2 = 0, de 11. -> R0 = la entrada (al final de las matrices)
crea_mat:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov #1, r3              ; elementos (R3, impar: MUL de 16 bits)
        clr r4                  ; k (bytes)
        mov r1, -(sp)           ; dimensiones que quedan
1$:     mov #11., r0
        tst r2
        beq 2$
        mov idx(r4), r0
        inc r0
        ble 8$                  ; DIM de un negativo
2$:     mov r0, dims(r4)
        mul r0, r3
        bcs 9$
        tst r3
        bmi 9$
        add #2, r4
        dec (sp)
        bne 1$
        tst (sp)+
        tst tipo
        beq 3$
        asl r3                  ; bytes de los elementos
        bcs 9$
3$:     asl r3
        bcs 9$
        mov r1, r0              ; + cabecera: 12 + 2 x dimensiones
        asl r0
        add #12., r0
        add r0, r3
        bcs 9$
        mov r3, r0
        jsr pc, hueco
        mov aryend, r0
        mov vnom, (r0)
        mov vnom+2, 2(r0)
        mov vnom+4, 4(r0)
        mov vnom+6, 6(r0)
        mov r3, 8.(r0)
        mov r1, 10.(r0)
        mov r0, r2
        add #12., r2
        clr r4
4$:     mov dims(r4), (r2)+     ; tamaños
        add #2, r4
        dec r1
        bne 4$
        mov r0, r1              ; elementos a 0
        add r3, r1
5$:     cmp r2, r1
        bhis 6$
        clr (r2)+
        br  5$
6$:     mov r1, aryend
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc
8$:     jmp e_valor
9$:     jmp e_mem

; Asegura R0 bytes libres encima de las matrices (recogiendo la basura si hace falta)
hueco:  mov r1, -(sp)
        mov aryend, r1
        add r0, r1
        bcs 8$
        add #MARGEN, r1
        bcs 8$
        cmp r1, frestr
        blos 1$
        jsr pc, recoge
        cmp r1, frestr
        bhi 8$
1$:     mov (sp)+, r1
        rts pc
8$:     jmp e_mem

; Reserva R0 bytes en el montón -> R1 = su dirección
str_alloc:
        clr r1
        tst r0
        beq 2$
        mov r0, -(sp)
        jsr pc, hueco           ; puede recoger la basura
        mov frestr, r1
        sub (sp)+, r1
        mov r1, frestr
2$:     rts pc

; Recogida de basura: sube las cadenas vivas hasta STRTOP, de la más alta a la
; más baja, y actualiza sus descriptores
recoge: mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov #STRTOP, r4         ; límite: lo de encima ya está colocado
        mov #STRTOP, nuevo
1$:     clr mejor
        clr mejorp
        mov vartab, r0          ; variables simples
2$:     cmp r0, arytab
        bhis 3$
        tstb (r0)
        bpl 21$
        mov r0, r1
        add #8., r1
        jsr pc, candidato
21$:    add #12., r0
        br  2$
3$:     mov arytab, r0          ; matrices
4$:     cmp r0, aryend
        bhis 5$
        tstb (r0)
        bpl 42$
        mov 10.(r0), r1
        asl r1
        add #12., r1
        add r0, r1
        mov r0, r2
        add 8.(r0), r2
41$:    cmp r1, r2
        bhis 42$
        jsr pc, candidato
        add #4, r1
        br  41$
42$:    add 8.(r0), r0
        br  4$
5$:     mov tmpsp, r2           ; temporales
        beq 6$
        mov #tmpdesc, r1
51$:    jsr pc, candidato
        add #4, r1
        sob r2, 51$
6$:     mov mejor, r1
        beq 9$
        mov (r1), r2            ; la sube justo debajo de lo colocado
        mov 2(r1), r3
        mov r3, r4              ; nuevo límite
        mov nuevo, r0
        sub r2, r0
        mov r0, 2(r1)
        mov r0, nuevo
        add r2, r0              ; copia desde el final (sube)
        add r2, r3
7$:     movb -(r3), -(r0)
        sob r2, 7$
        br  1$
9$:     mov nuevo, frestr
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Descriptor R1: ¿es la cadena viva más alta por debajo del límite R4?
candidato:
        tst (r1)
        beq 1$
        cmp 2(r1), frestr
        blo 1$
        cmp 2(r1), r4
        bhis 1$
        cmp 2(r1), mejorp
        blo 1$
        mov r1, mejor
        mov 2(r1), mejorp
1$:     rts pc

; Asigna la cadena del descriptor R0 a la variable de descriptor R2: si R0 es el
; último temporal y está en el montón, se queda con ella; si no, la copia
asigna_cad:
        mov r1, -(sp)
        mov r3, -(sp)
        tst (r0)
        beq 4$
        mov tmpsp, r1
        beq 2$
        dec r1
        asl r1
        asl r1
        add #tmpdesc, r1
        cmp r1, r0
        bne 2$
        cmp 2(r0), frestr
        blo 2$
        mov (r0), (r2)          ; se la queda
        mov 2(r0), 2(r2)
        dec tmpsp
        br  9$
2$:     mov r0, -(sp)
        mov r2, -(sp)
        mov (r0), r0
        jsr pc, str_alloc       ; R1 = sitio (las cadenas pueden moverse)
        mov (sp)+, r2
        mov (sp)+, r0
        mov r1, r3
        jsr pc, copia_d
        mov (r0), (r2)
        mov r1, 2(r2)
        jsr pc, tmp_libera
        br  9$
4$:     clr (r2)                ; cadena vacía
        clr 2(r2)
        jsr pc, tmp_libera
9$:     mov (sp)+, r3
        mov (sp)+, r1
        rts pc

; Cadena de DATA o de INPUT en R5: entre comillas, o hasta ',' ':' o el final
; (sin los espacios de los lados) -> R0 = descriptor temporal (no copia)
item_cad:
        mov r1, -(sp)
        mov r2, -(sp)
        jsr pc, salta_esp
        cmp r0, #'"
        bne 2$
        inc r5
        mov r5, r2
1$:     movb (r5), r0
        beq 11$
        inc r5
        cmp r0, #'"
        bne 1$
        mov r5, r1
        dec r1
        br  4$
11$:    mov r5, r1
        br  4$
2$:     mov r5, r2
3$:     movb (r5), r0
        beq 31$
        cmp r0, #',
        beq 31$
        cmp r0, #':
        beq 31$
        inc r5
        br  3$
31$:    mov r5, r1              ; sin los espacios del final
32$:    cmp r1, r2
        blos 4$
        cmpb -1(r1), #40
        bne 4$
        dec r1
        br  32$
4$:     sub r2, r1
        jsr pc, tmp_nuevo
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

dato_cad = item_cad

; LET v = e (también sin LET)
s_let:  jsr pc, var_crea
        mov r0, -(sp)
        mov tipo, -(sp)
        mov #'=, r1
        jsr pc, espera_c
        jsr pc, expr
        cmp (sp)+, tipo
        bne 8$
        mov (sp)+, r2
        tst tipo
        bne 1$
        mov r0, (r2)
        jmp fin_stmt
1$:     jsr pc, asigna_cad
        jmp fin_stmt
8$:     jmp e_tipo

; ---------------------------------------------------------------- datos
vnom:   .blkw 4
crear:  .word 0
cero:   .word 0, 0
idx:    .blkw 4
dims:   .blkw 4
nuevo:  .word 0
mejor:  .word 0
mejorp: .word 0

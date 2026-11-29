; teclado.s - Teclado PS/2 de la consola de la Xyloni
;
; La interrupción del teclado (VEC_TECLADO) traduce los códigos de exploración
; del juego 2 a caracteres de la consola con las tablas de teclas.s, según la
; distribución (kb_dist: 0 española, 1 estadounidense), y los deja en un búfer
; de 16. Mayúsculas, Bloq Mayús (solo las letras), Ctrl y AltGr; en la española,
; la tilde y la diéresis muertas (´ + vocal = á é í ó ú; ¨ + u = ü). Esc, o
; Ctrl+C, no van al búfer: encienden kb_parar.

KB_N   = 16.                    ; tamaño del búfer
MOD_SH = 1                      ; kb_mod: mayúsculas (cualquiera)
MOD_SI = 2                      ;   mayúsculas izquierda
MOD_SD = 4                      ;   mayúsculas derecha
MOD_CT = 10                     ;   Ctrl
MOD_AG = 20                     ;   AltGr
MOD_BM = 40                     ;   Bloq Mayús

k_init: clr kb_ini
        clr kb_fin
        clr kb_mod
        clr kb_pref
        clr kb_salta
        clr kb_muerta
        clr kb_parar
        tst @#TECLADO_BUF       ; descarta lo que hubiera
        mov #100, @#TECLADO_CSR ; IE
        rts pc

; ------------------------------------------------------------ interrupción
kb_isr: mov r0, -(sp)
        mov r1, -(sp)
        mov @#TECLADO_BUF, r0
        bpl 1$
        clr kb_pref             ; byte con error: se olvida el prefijo
        br  9$
1$:     bic #177400, r0
        tst kb_salta            ; resto de la secuencia de Pausa
        beq 2$
        dec kb_salta
        br  9$
2$:     cmp r0, #0xE0
        bne 3$
        bis #1, kb_pref
        br  9$
3$:     cmp r0, #0xF0
        bne 4$
        bis #2, kb_pref
        br  9$
4$:     cmp r0, #0xE1           ; Pausa: E1 y 7 bytes más
        bne 5$
        mov #7, kb_salta
        br  9$
5$:     cmp r0, #0x84           ; respuestas del teclado (AA, FA...): nada
        bhis 8$
        bit #1, kb_pref
        bne 6$
        jsr pc, kb_normal
        br  8$
6$:     jsr pc, kb_extend
8$:     clr kb_pref
9$:     mov (sp)+, r1
        mov (sp)+, r0
        rti

; Tecla sin prefijo E0: r0 = código (< 84); kb_pref bit 1 = soltada
kb_normal:
        mov #MOD_SI, r1         ; mayúsculas
        cmp r0, #0x12
        beq kb_modif
        mov #MOD_SD, r1
        cmp r0, #0x59
        beq kb_modif
        mov #MOD_CT, r1
        cmp r0, #0x14
        beq kb_modif
        bit #2, kb_pref         ; lo demás, solo al pulsar
        bne 9$
        cmp r0, #0x58           ; Bloq Mayús
        bne 1$
        mov #MOD_BM, r1
        xor r1, kb_mod
        rts pc
1$:     cmp r0, #0x76           ; Esc
        beq kb_esc
        cmp r0, #0x80
        bhis 9$
        bit #MOD_CT, kb_mod     ; Ctrl+C
        beq 2$
        cmp r0, #0x21
        beq kb_esc
        rts pc                  ; Ctrl con otra tecla: nada
2$:     jsr pc, kb_traduce
        tst r0
        beq 9$
        jsr pc, kb_pon
9$:     rts pc

kb_esc: mov #1, kb_parar
        rts pc

; Mayúsculas, Ctrl o AltGr (r1): pulsada o soltada
kb_modif:
        bit #2, kb_pref
        bne 1$
        bis r1, kb_mod
        br  2$
1$:     bic r1, kb_mod
2$:     bic #MOD_SH, kb_mod     ; MOD_SH = alguna de las dos
        bit #MOD_SI+MOD_SD, kb_mod
        beq 3$
        bis #MOD_SH, kb_mod
3$:     rts pc

; Tecla con prefijo E0: r0 = código
kb_extend:
        mov #MOD_AG, r1         ; Alt derecha: AltGr
        cmp r0, #0x11
        beq kb_modif
        mov #MOD_CT, r1
        cmp r0, #0x14
        beq kb_modif
        bit #2, kb_pref
        bne 9$
        mov #kb_ext, r1         ; pares código, carácter
1$:     tstb (r1)
        beq 9$
        cmpb r0, (r1)+
        beq 2$
        inc r1
        br  1$
2$:     movb (r1), r0
        bic #177400, r0
        cmp r0, #5              ; Mayúsculas + Inicio: borrar la pantalla
        bne 3$
        bit #MOD_SH, kb_mod
        beq 3$
        mov #14, r0
3$:     jsr pc, kb_pon
9$:     rts pc

kb_ext: .byte 0x75, 1, 0x72, 2, 0x6B, 3, 0x74, 4        ; flechas
        .byte 0x6C, 5, 0x70, 16, 0x71, 13               ; Inicio, Insert, Supr
        .byte 0x5A, 15, 0x4A, '/, 0                     ; Intro y / del numérico
        .even

; Carácter de la tecla r0 (< 80) -> r0 (0 = nada), con la distribución, los
; modificadores y las teclas muertas
kb_traduce:
        tst kb_dist
        bne 5$
        ; española
        bit #MOD_AG, kb_mod
        beq 1$
        movb tk_esa(r0), r0
        br  2$
1$:     jsr pc, kb_mayus        ; C = 1: mayúsculas
        bcs 11$
        movb tk_esn(r0), r0
        br  2$
11$:    movb tk_ess(r0), r0
2$:     bic #177400, r0
        cmp r0, #0xFD           ; muertas
        blo 3$
        mov r0, kb_muerta
        clr r0
        rts pc
3$:     tst kb_muerta
        beq 9$
        jsr pc, kb_compone
9$:     rts pc
5$:     ; estadounidense
        jsr pc, kb_mayus
        bcs 6$
        movb tk_usn(r0), r0
        br  7$
6$:     movb tk_uss(r0), r0
7$:     bic #177400, r0
        rts pc

; C = 1 si la tecla r0 va en mayúsculas: Mayúsculas, o Bloq Mayús en una letra
kb_mayus:
        mov r1, -(sp)
        clr r1                  ; r1 = 1: Mayúsculas
        bit #MOD_SH, kb_mod
        beq 1$
        inc r1
1$:     bit #MOD_BM, kb_mod
        beq 2$
        jsr pc, kb_letra
        bcc 2$
        com r1                  ; Bloq Mayús invierte en las letras
        bic #177776, r1
2$:     ror r1                  ; C = r1
        mov (sp)+, r1           ; (MOV no toca C)
        rts pc

; C = 1 si la tecla r0 es de una letra (a-z; y ñ, ç en la española)
kb_letra:
        cmpb tk_usn(r0), #'a
        blo 1$
        cmpb tk_usn(r0), #'z
        blos 2$
1$:     tst kb_dist
        bne 3$
        cmp r0, #0x4C           ; ñ
        beq 2$
        cmp r0, #0x5D           ; ç
        beq 2$
3$:     clc
        rts pc
2$:     sec
        rts pc

; Tecla muerta pendiente (kb_muerta) con el carácter r0 -> r0
kb_compone:
        mov r1, -(sp)
        mov #kb_agudas, r1
        cmp kb_muerta, #0xFE
        beq 1$
        mov #kb_dieres, r1
1$:     clr kb_muerta
2$:     tstb (r1)
        beq 9$                  ; sin pareja: el carácter tal cual
        cmpb r0, (r1)+
        beq 3$
        inc r1
        br  2$
3$:     movb (r1), r0
        bic #177400, r0
9$:     mov (sp)+, r1
        rts pc

kb_agudas:
        .byte 'a, 20, 'e, 21, 'i, 22, 'o, 23, 'u, 24, 40, 47, 0
kb_dieres:
        .byte 'u, 27, 40, 42, 0
        .even

; Pone r0 en el búfer (si cabe)
kb_pon: mov r1, -(sp)
        mov kb_fin, r1
        movb r0, kb_buf(r1)
        inc r1
        bic #177760, r1         ; módulo 16
        cmp r1, kb_ini
        beq 1$                  ; lleno: se pierde
        mov r1, kb_fin
1$:     mov (sp)+, r1
        rts pc

; ------------------------------------------------------------- lectura
; k_tecla: r0 = la siguiente tecla y C = 0; C = 1 si no hay ninguna
k_tecla:
        mov r1, -(sp)
        mov kb_ini, r1
        cmp r1, kb_fin
        beq 1$
        movb kb_buf(r1), r0
        bic #177400, r0
        inc r1
        bic #177760, r1
        mov r1, kb_ini
        mov (sp)+, r1
        clc
        rts pc
1$:     mov (sp)+, r1
        sec
        rts pc

; k_getc: espera una tecla, con el cursor parpadeando -> r0
k_getc: jsr pc, k_tecla
        bcc 1$
        jsr pc, cur_parpadeo
        br  k_getc
1$:     jsr pc, cur_quitar
        rts pc

; ---------------------------------------------------------------- datos
kb_buf: .blkb KB_N
kb_ini: .word 0                 ; lo lee la consola
kb_fin: .word 0                 ; lo escribe la interrupción
kb_mod: .word 0                 ; MOD_*
kb_pref: .word 0                ; bit 0: E0; bit 1: F0 (soltada)
kb_salta: .word 0               ; bytes de la Pausa que quedan
kb_muerta: .word 0              ; FE tilde, FD diéresis, o 0
kb_parar: .word 0               ; 1: se pulsó Esc o Ctrl+C
kb_dist: .word 0                ; 0 española, 1 estadounidense

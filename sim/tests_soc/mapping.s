; mapeo.s - Prueba de los registros de mapeo (updp11_map) con la SRAM serie
;
; Va en la ROM del SoC de prueba sim/socs/mapping.toml (prueba "mapeo") y usa
; su mapa generado (updp11_soc.mac). Escribe "bien" o "mal N" (N = prueba)
; por la consola y HALT.
;
;   1  KISAR: se escriben y se leen; los bits 6-0 se leen a 0
;   2  SR0: bit 0 se escribe y se lee
;   3  mapeo identidad (página 7 a la de E/S): la RAM sigue igual
;   4  la página 1 recorre los marcos 7-36 (de 56 a 248 KB): cada uno
;      guarda lo suyo; el marco 1 no se toca
;   5  dos páginas al mismo marco ven lo mismo
;   6  sin mapeo, la página 1 vuelve al marco 1
;   7  RESET quita el mapeo
;   8  no hubo traps ni interrupciones inesperados

        .include "updp11_soc.mac"

MARCA   = 052525
nbad    = 2000

        . = 174000
start:  mov #1000, sp
        mov #4, r0                      ; vectores 004-374: inesperado
v1:     mov #bad, (r0)+
        mov #340, (r0)+
        cmp r0, #400
        blo v1
        clr @#nbad
        clr r5                          ; prueba en curso

; ---- 1 KISAR
        inc r5
        mov #KISAR0, r0
        clr r1                          ; marco = página: identidad
k1:     mov r1, (r0)+
        add #200, r1
        cmp r0, #KISAR7
        blo k1
        mov #MAP_IO, @#KISAR7
        mov #1234, @#KISAR6             ; los bits 6-0 no cuentan
        cmp @#KISAR6, #1200
        beq .+6
        jmp fallo
        mov #1400, @#KISAR6             ; identidad otra vez
        cmp @#KISAR1, #200
        beq .+6
        jmp fallo
        cmp @#KISAR7, #MAP_IO
        beq .+6
        jmp fallo

; ---- 2 SR0
        inc r5
        tst @#SR0
        beq .+6
        jmp fallo
        mov #MARCA, @#3000              ; para la prueba 3
        mov #MARCA, @#20000             ; marco 1 (para la 4 y la 6)
        mov #MAP_EN, @#SR0
        cmp @#SR0, #MAP_EN
        beq .+6
        jmp fallo

; ---- 3 identidad
        inc r5
        cmp @#3000, #MARCA
        beq .+6
        jmp fallo
        cmp @#20000, #MARCA
        beq .+6
        jmp fallo

; ---- 4 marcos 7-36 por la página 1
        inc r5
        mov #7, r1                      ; marco
m1:     mov r1, r2
        ash #7, r2                      ; KISAR = marco * 200
        mov r2, @#KISAR1
        mov r1, r3
        mul #3, r3                      ; con registro impar, la parte baja
        inc r3                          ; marco * 3 + 1
        mov r3, @#20000                 ; principio y final del marco
        mov r3, @#37776
        inc r1
        cmp r1, #37
        blo m1
        mov #7, r1
m2:     mov r1, r2
        ash #7, r2
        mov r2, @#KISAR1
        mov r1, r3
        mul #3, r3
        inc r3
        cmp @#20000, r3
        beq .+6
        jmp fallo
        cmp @#37776, r3
        beq .+6
        jmp fallo
        inc r1
        cmp r1, #37
        blo m2
        mov #200, @#KISAR1              ; identidad
        cmp @#20000, #MARCA
        beq .+6
        jmp fallo

; ---- 5 dos páginas, un marco
        inc r5
        mov #5000, @#KISAR1             ; marco 24 (20.)
        mov #5000, @#KISAR2
        mov #123456, @#40100
        cmp @#20100, #123456
        beq .+6
        jmp fallo
        mov #400, @#KISAR2

; ---- 6 sin mapeo
        inc r5
        mov #6000, @#KISAR1             ; marco 30 (24.): no cuenta sin mapeo
        clr @#SR0
        cmp @#20000, #MARCA
        beq .+6
        jmp fallo
        mov #MAP_EN, @#SR0              ; con mapeo, el marco 30 (24.)
        cmp @#20000, #111               ; 24. * 3 + 1
        beq .+6
        jmp fallo

; ---- 7 RESET
        inc r5
        reset
        tst @#SR0
        beq .+6
        jmp fallo

; ---- 8 nada inesperado
        inc r5
        tst @#nbad
        beq .+6
        jmp fallo

        mov #bien, r1
        jsr pc, puts
        clr r0
        halt

fallo:  mov #mal, r1
        jsr pc, puts
        mov r5, r0
        add #60, r0
        jsr pc, putc
        mov r5, r0
        halt

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

puts:   movb (r1)+, r0
        beq pu1
        jsr pc, putc
        br puts
pu1:    rts pc

bad:    inc @#nbad
        rti

bien:   .asciz /bien/
mal:    .asciz /mal /
        .even

        .end start

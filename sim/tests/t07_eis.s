; EIS: MUL, DIV, ASH, ASHC, con registro par e impar, operandos en memoria,
; DIV entre cero y con desbordamiento (los registros no cambian) y
; desplazamientos a ambos lados. Los flags se guardan con MFPS (NZVC).
; Valores en octal (hex entre paréntesis).
;
; EXPECT m1hi   17      ; 1750 * 1750 = 1000000 decimal = 000F 4240
; EXPECT m1lo   41100
; EXPECT m1cc   1       ; C: no cabe en 16 bits
; EXPECT m2     177761  ; MUL impar: -3 * 5 = -15 (FFF1), solo la parte baja
; EXPECT m2cc   10      ; N
; EXPECT d1q    11      ; 100 / 7 = 11 resto 1 (64 / 7 = 9 resto 1)
; EXPECT d1r    1
; EXPECT d1cc   0
; EXPECT d2q    177762  ; -100 / 7 = -14 resto -2 (en decimal)
; EXPECT d2r    177776
; EXPECT d2cc   10
; EXPECT d3hi   0       ; entre cero: R y R+1 sin cambios
; EXPECT d3lo   5
; EXPECT d3cc   7       ; Z, V, C
; EXPECT d4hi   1       ; 200000 / 1 desborda: sin cambios
; EXPECT d4lo   0
; EXPECT d4cc   2       ; V
; EXPECT a1     60      ; 3 << 4
; EXPECT a1cc   0
; EXPECT a2     170000  ; 100000 >> 3 (aritmético)
; EXPECT a2cc   10
; EXPECT a3     100000  ; 40000 << 1: cambia el signo
; EXPECT a3cc   12      ; N, V
; EXPECT c1hi   2       ; 0:1 << 21 (17 decimal)
; EXPECT c1lo   0
; EXPECT c1cc   0
; EXPECT c2hi   177777  ; 100000:0 >> 20 (16 decimal)
; EXPECT c2lo   100000
; EXPECT c2cc   10
; EXPECT p1     144     ; MUL con (R4)+ y DIV con @#: 12 * 12 = 144 (10 * 10 = 100), / 3 = 41 (33)
; EXPECT p2     41
; EXPECT p3     ptab+2  ; R4 tras el autoincremento

        . = 1000
start:  mov #stack, sp

        mov #1750, r0           ; MUL par
        mul #1750, r0
        mfps r5
        mov r0, @#m1hi
        mov r1, @#m1lo
        movb r5, @#m1cc

        mov #-3, r3             ; MUL impar
        mul #5, r3
        mfps r5
        mov r3, @#m2
        movb r5, @#m2cc

        clr r0                  ; DIV
        mov #100, r1
        div #7, r0
        mfps r5
        mov r0, @#d1q
        mov r1, @#d1r
        movb r5, @#d1cc

        mov #177777, r2         ; DIV negativo: -100 decimal = 37777777634
        mov #177634, r3
        div #7, r2
        mfps r5
        mov r2, @#d2q
        mov r3, @#d2r
        movb r5, @#d2cc

        clr r0                  ; DIV entre cero
        mov #5, r1
        div #0, r0
        mfps r5
        mov r0, @#d3hi
        mov r1, @#d3lo
        movb r5, @#d3cc

        mov #1, r2              ; DIV que desborda
        clr r3
        div #1, r2
        mfps r5
        mov r2, @#d4hi
        mov r3, @#d4lo
        movb r5, @#d4cc

        mov #3, r0              ; ASH
        ash #4, r0
        mfps r5
        mov r0, @#a1
        movb r5, @#a1cc
        mov #100000, r1
        ash #-3, r1
        mfps r5
        mov r1, @#a2
        movb r5, @#a2cc
        mov #40000, r2
        ash #1, r2
        mfps r5
        mov r2, @#a3
        movb r5, @#a3cc

        clr r0                  ; ASHC
        mov #1, r1
        ashc #21, r0
        mfps r5
        mov r0, @#c1hi
        mov r1, @#c1lo
        movb r5, @#c1cc
        mov #100000, r2
        clr r3
        ashc #-20, r2
        mfps r5
        mov r2, @#c2hi
        mov r3, @#c2lo
        movb r5, @#c2cc

        mov #ptab, r4           ; operandos en memoria
        clr r0
        mov #12, r1
        mul (r4)+, r1
        mov r1, @#p1
        clr r0
        div @#tres, r0
        mov r0, @#p2
        mov r4, @#p3
        bic #177760, @#m1cc     ; solo NZVC
        bic #177760, @#m2cc
        bic #177760, @#d1cc
        bic #177760, @#d2cc
        bic #177760, @#d3cc
        bic #177760, @#d4cc
        bic #177760, @#a1cc
        bic #177760, @#a2cc
        bic #177760, @#a3cc
        bic #177760, @#c1cc
        bic #177760, @#c2cc
        halt

ptab:   .word 12, 0
tres:   .word 3

m1hi:   .word 0
m1lo:   .word 0
m1cc:   .word 0
m2:     .word 0
m2cc:   .word 0
d1q:    .word 0
d1r:    .word 0
d1cc:   .word 0
d2q:    .word 0
d2r:    .word 0
d2cc:   .word 0
d3hi:   .word 0
d3lo:   .word 0
d3cc:   .word 0
d4hi:   .word 0
d4lo:   .word 0
d4cc:   .word 0
a1:     .word 0
a1cc:   .word 0
a2:     .word 0
a2cc:   .word 0
a3:     .word 0
a3cc:   .word 0
c1hi:   .word 0
c1lo:   .word 0
c1cc:   .word 0
c2hi:   .word 0
c2lo:   .word 0
c2cc:   .word 0
p1:     .word 0
p2:     .word 0
p3:     .word 0

        . = 4000
stack:

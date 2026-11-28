; motor.s - Motor de los diagnósticos propios del uPDP-11
;
; Ver docs/diag.md. No se ensambla solo: tools/diag.py le añade al final el
; nombre del grupo (etiqueta "nombre", cadena terminada en 0), el número de
; casos (etiqueta "ncasos") y la tabla de casos (etiqueta "casos", terminada
; en una palabra 0), generada con el modelo ISA.
;
; Cada caso (palabras):
;   n                   palabras de la ranura (1..32)
;   n palabras          código: se copia en SLOT y le sigue JMP @#RET
;   R0..R5, PSW         estado inicial; el caso empieza con RTI desde lo alto de
;                       la ventana: carga el PSW entero (T y byte alto a 0, aunque
;                       el caso anterior los cambiara) y deja en las dos últimas
;                       palabras de la ventana la dirección de SLOT y el PSW
;   semilla             llena la ventana WIN (32 palabras): w = semilla; después
;                       w = swab(w) + 012345 en cada palabra
;   k, k pares          parches de la ventana: dirección, valor
;   R0..R5, SP, PSW     estado esperado al llegar a RET
;   suma                de la ventana: s = rotl(s, 1) + w, desde 0
;
; Todos los vectores de trap apuntan a RET con PSW 340 + código (004: 1,
; 010: 2, 014: 3, 020: 4, 024: 5, 030: 6, 034: 7, 114: 010): un trap llega a
; RET con su código en NZVC y deja PSW y PC apilados en la ventana.
;
; Al acabar: "bien", R0 = 0 y 0 en el registro de visualización (177570);
; HALT. Al primer fallo: el caso (desde 1), lo obtenido y lo esperado por la
; consola (octal y hexadecimal), el número de caso en R0 y en 177570, y HALT
; (la memoria queda como la dejó el caso, para examinarla).

XCSR = 177564
XBUF = 177566
DISP = 177570
PSW  = 177776
SLOT = 3000                     ; código del caso (32 palabras + JMP)
RET  = 3100                     ; fin del caso
WIN  = 4000                     ; ventana de datos y pila (32 palabras)
WINT = 4100                     ; SP al empezar cada caso
MSTK = 3000                     ; pila del motor (crece hacia abajo)

; ---------------------------------------------------------------- vectores
        . = 4
        .word RET, 341          ; 004: dirección impar, error de bus
        .word RET, 342          ; 010: instrucción reservada
        .word RET, 343          ; 014: BPT
        .word RET, 344          ; 020: IOT
        .word RET, 345          ; 024
        .word RET, 346          ; 030: EMT
        .word RET, 347          ; 034: TRAP
        . = 114
        .word RET, 350          ; 114

; ---------------------------------------------------------------- arranque
        . = 1000
start:  mov #MSTK, sp
        clr @#DISP
        mov #t_diag, r1
        jsr pc, puts
        mov #nombre, r1
        jsr pc, puts
        mov #t_dos, r1
        jsr pc, puts
        mov @#ncasos, r1
        jsr pc, putoh
        mov #t_casos, r1
        jsr pc, puts
        mov #casos, @#cp
        clr @#ncase

; ---------------------------------------------------------------- un caso
loop:   mov @#cp, r4
        mov (r4)+, r3           ; palabras de la ranura
        bne l_go
        jmp done
l_go:   mov #SLOT, r2
l_cp:   mov (r4)+, (r2)+
        sob r3, l_cp
        mov #137, (r2)+         ; JMP @#RET
        mov #RET, (r2)+
        mov #ini, r2            ; R0..R5, PSW, semilla
        mov #8., r3
l_in:   mov (r4)+, (r2)+
        sob r3, l_in
        mov @#ini+16, r1        ; ventana
        mov #WIN, r2
        mov #32., r3
l_w:    mov r1, (r2)+
        swab r1
        add #12345, r1
        sob r3, l_w
        mov (r4)+, r3           ; parches
        beq l_np
l_pt:   mov (r4)+, r2
        mov (r4)+, (r2)
        sob r3, l_pt
l_np:   mov r4, @#cp            ; ahora apunta a lo esperado
        mov #WINT, sp
        mov @#ini+12, r5
        mov @#ini+10, r4
        mov @#ini+6, r3
        mov @#ini+4, r2
        mov @#ini+2, r1
        mov @#ini, r0
        mov @#ini+14, -(sp)     ; PSW y PC para RTI (en lo alto de la ventana)
        mov #SLOT, -(sp)
        rti

; Vuelta del caso (por RET): guardar el estado
back:   mov @#PSW, @#sav+16     ; el PSW, antes de tocar los flags
        mov r0, @#sav
        mov r1, @#sav+2
        mov r2, @#sav+4
        mov r3, @#sav+6
        mov r4, @#sav+10
        mov r5, @#sav+12
        mov sp, @#sav+14
        mov #MSTK, sp
        clr r1                  ; suma de la ventana
        mov #WIN, r2
        mov #32., r3
l_s:    asl r1
        adc r1
        add (r2)+, r1
        sob r3, l_s
        mov r1, @#sav+20
        mov @#cp, r4            ; comparar las 9 palabras
        mov #sav, r2
        mov #9., r3
l_c:    cmp (r2)+, (r4)+
        bne fail
        sob r3, l_c
        mov r4, @#cp
        inc @#ncase
        jmp loop

; ---------------------------------------------------------------- final
done:   mov #t_bien, r1
        jsr pc, puts
        mov @#ncase, r1
        jsr pc, putoh
        mov #t_casos, r1
        jsr pc, puts
        mov #t_crlf, r1
        jsr pc, puts
        clr @#DISP
        clr r0
        halt

; Fallo: caso, y obtenido y esperado de las 9 palabras
fail:   mov @#ncase, r5
        inc r5                  ; caso desde 1
        mov r5, @#DISP
        mov #t_fallo, r1
        jsr pc, puts
        mov r5, r1
        jsr pc, putoh
        mov #t_dir, r1
        jsr pc, puts
        mov @#cp, r1
        jsr pc, putoh
        mov @#cp, r4            ; esperado
        mov #sav, r2            ; obtenido
        mov #nombres, r3
        mov #9., @#cnt
f_l:    mov #t_crlf, r1
        jsr pc, puts
        mov r3, r1
        jsr pc, puts
        add #4, r3
        mov #t_obt, r1
        jsr pc, puts
        mov (r2), r1
        jsr pc, putoh
        mov #t_esp, r1
        jsr pc, puts
        mov (r4), r1
        jsr pc, putoh
        cmp (r2)+, (r4)+
        beq f_eq
        mov #t_mal, r1
        jsr pc, puts
f_eq:   dec @#cnt
        bne f_l
        mov #t_crlf, r1
        jsr pc, puts
        mov r5, r0
        halt

; ---------------------------------------------------------------- consola
; putoh: r1 en octal y hexadecimal, "oooooo (hhhh)". Cambia r0 y r1.
putoh:  mov r1, -(sp)
        jsr pc, putoct
        mov #40, r0             ; ' '
        jsr pc, putc
        mov #50, r0             ; '('
        jsr pc, putc
        mov (sp)+, r1
        jsr pc, puthex
        mov #51, r0             ; ')'
        jsr pc, putc
        rts pc

; putoct: r1 en octal, 6 cifras. Cambia r0 y r1.
putoct: mov r2, -(sp)
        clr r0
        asl r1
        rol r0
        add #'0, r0
        jsr pc, putc
        mov #5, r2
po_1:   clr r0
        asl r1
        rol r0
        asl r1
        rol r0
        asl r1
        rol r0
        add #'0, r0
        jsr pc, putc
        sob r2, po_1
        mov (sp)+, r2
        rts pc

; puthex: r1 en hexadecimal, 4 cifras. Cambia r0 y r1.
puthex: mov r2, -(sp)
        mov #4, r2
ph_1:   clr r0
        asl r1
        rol r0
        asl r1
        rol r0
        asl r1
        rol r0
        asl r1
        rol r0
        add #'0, r0
        cmp r0, #'9
        blos ph_2
        add #7, r0
ph_2:   jsr pc, putc
        sob r2, ph_1
        mov (sp)+, r2
        rts pc

; puts: cadena terminada en 0 en r1. Cambia r0 y r1.
puts:   movb (r1)+, r0
        beq ps_e
        jsr pc, putc
        br  puts
ps_e:   rts pc

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

; ---------------------------------------------------------------- datos
cp:     .word 0                 ; caso en curso
ncase:  .word 0                 ; casos pasados
cnt:    .word 0
ini:    .blkw 8.                ; R0..R5, PSW, semilla
sav:    .blkw 9.                ; R0..R5, SP, PSW, suma

nombres: .asciz /R0 /
        .asciz /R1 /
        .asciz /R2 /
        .asciz /R3 /
        .asciz /R4 /
        .asciz /R5 /
        .asciz /SP /
        .asciz /PS /
        .asciz /MEM/
t_diag: .byte 15, 12
        .asciz /diag /
t_dos:  .asciz /: /
t_casos: .asciz / casos/
t_bien: .byte 15, 12
        .asciz /bien: /
t_fallo: .byte 15, 12
        .asciz /FALLO en el caso /
t_dir:  .asciz /, esperado en /
t_obt:  .asciz / obtenido /
t_esp:  .asciz / esperado /
t_mal:  .asciz /  <--/
t_crlf: .byte 15, 12, 0
        .even

; La ranura y RET: el caso vuelve aquí con JMP @#RET
        . = RET
        jmp @#back

; tools/diag.py añade a partir de aquí (en 004200) nombre, ncasos y casos
        . = 4200

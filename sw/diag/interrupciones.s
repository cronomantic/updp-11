; interrupciones.s - Diagnóstico de interrupciones del uPDP-11 (en el SoC)
;
; Ver docs/diag.md. Usa el reloj de línea KW11-L (177546, vector 100, BR6) y
; la transmisión de la consola DL11 (177564, vector 064, BR4). Cada prueba
; escribe una línea; a la primera que falla: su número en R0 y en el registro
; de visualización (177570) y HALT. Todo bien: R0 = 0 y HALT.
;
;   1  el reloj hace tics (MONITOR)
;   2  prioridad 7 y 6: el reloj (BR6) no interrumpe
;   3  prioridad 5: interrumpe; PSW apilado, PSW del vector, RTI devuelve la prioridad
;   4  WAIT despierta con la interrupción y apila la dirección siguiente
;   5  consola (BR4): con prioridad 4 no interrumpe, con 3 sí
;   6  reloj y consola pendientes a la vez: primero el reloj (BR6), luego la consola
;   7  RESET quita los IE: ya no interrumpen
;   8  RTI restaura los códigos de condición
;   9  SPL cambia la prioridad
;   10 no hubo traps ni interrupciones inesperados (vectores 004, 010, 060)

LKS  = 177546
RCSR = 177560
XCSR = 177564
XBUF = 177566
DISP = 177570
PSW  = 177776

        . = 4
        .word bad, 340, bad, 340        ; 004, 010
        . = 60
        .word bad, 340                  ; 060: recepción (no se usa)
        .word ttint, 340                ; 064: transmisión
        . = 100
        .word clkint, 340               ; 100: reloj de línea

        . = 1000
start:  mov #1000, sp
        mtps #340
        clr @#LKS
        clr @#XCSR
        clr @#DISP
        clr @#nbad
        mov #t_ini, r1
        jsr pc, puts

; 1: tics
        mov #1, @#test
        jsr pc, tick
        bcc .+6
        jmp @#fail

; 2: prioridad 7 y 6 enmascaran el reloj
        inc @#test
        jsr pc, clear
        mov #100, @#LKS         ; IE
        jsr pc, tick
        bcc .+6
        jmp @#fail
        mtps #300               ; prioridad 6
        jsr pc, tick
        bcc .+6
        jmp @#fail
        tst @#nclk
        beq .+6
        jmp @#fail

; 3: prioridad 5: entra (estaba pendiente)
        inc @#test
        mtps #241               ; prioridad 5, C = 1: la petición pendiente entra
        jsr pc, nops            ; como mucho 5 instrucciones después (isa.md §6.3)
        mfps r4                 ; tras RTI: prioridad 5 otra vez y C = 1
        cmp @#nclk, #1
        beq .+6
        jmp @#fail
        cmp @#c_old, #241       ; PSW apilado
        beq .+6
        jmp @#fail
        cmp @#c_new, #340       ; PSW del vector
        beq .+6
        jmp @#fail
        bic #177400, r4
        cmp r4, #241
        beq .+6
        jmp @#fail

; 4: WAIT
        inc @#test
        jsr pc, clear
        mtps #0
        mov #100, @#LKS
        wait
w_next: tst @#nclk
        bne .+6
        jmp @#fail
        cmp @#c_pc, #w_next     ; PC apilado: la instrucción siguiente a WAIT
        beq .+6
        jmp @#fail
        mtps #340

; 5: consola, BR4
        inc @#test
        jsr pc, txwait
        jsr pc, clear
        mtps #200               ; prioridad 4
        bis #100, @#XCSR        ; IE con READY: pide interrupción
        mov #100, r2
t5_d:   sob r2, t5_d
        tst @#ntt
        beq .+6
        jmp @#fail
        mtps #140               ; prioridad 3
        jsr pc, nops
        cmp @#ntt, #1
        beq .+6
        jmp @#fail
        mtps #340

; 6: reloj y consola pendientes: primero el reloj
        inc @#test
        jsr pc, txwait
        jsr pc, clear
        mov #100, @#LKS
        jsr pc, tick            ; el reloj queda pendiente
        bcc .+6
        jmp @#fail
        bis #100, @#XCSR        ; la consola también
        mtps #0
        mov #1000, r2
t6_w:   cmp @#nlog, #2
        bhis t6_ok
        sob r2, t6_w
        jmp @#fail
t6_ok:  mtps #340
        cmpb @#log, #'C
        beq .+6
        jmp @#fail
        cmpb @#log+1, #'T
        beq .+6
        jmp @#fail

; 7: RESET quita los IE
        inc @#test
        jsr pc, txwait
        jsr pc, clear
        mov #100, @#LKS
        bis #100, @#XCSR
        reset
        mtps #0
        jsr pc, tick            ; (RESET también borra MONITOR y el contador)
        bcc .+6
        jmp @#fail
        jsr pc, tick
        bcc .+6
        jmp @#fail
        mtps #340
        tst @#nclk
        beq .+6
        jmp @#fail
        tst @#ntt
        beq .+6
        jmp @#fail

; 8: RTI restaura NZVC (y la prioridad)
        inc @#test
        mov #213, -(sp)         ; prioridad 4, N = 1, V = 1, C = 1
        mov #t8, -(sp)
        rti
t8:     mfps r0
        bic #177400, r0
        cmp r0, #213
        beq .+6
        jmp @#fail
        mtps #340

; 9: SPL
        inc @#test
        spl 5
        mfps r0
        bic #177437, r0
        cmp r0, #240
        beq .+6
        jmp @#fail
        spl 0
        mfps r0
        bic #177437, r0
        beq .+6
        jmp @#fail
        mtps #340

; 10: nada inesperado
        inc @#test
        tst @#nbad
        beq .+6
        jmp @#fail

; Todo bien
        mov #t_bien, r1
        jsr pc, puts
        clr @#DISP
        clr r0
        halt

; Fallo: número de prueba
fail:   mtps #340
        clr @#LKS
        clr @#XCSR
        mov #t_fallo, r1
        jsr pc, puts
        mov @#test, r1
        jsr pc, putoh
        mov r4, -(sp)           ; valores: relojes, consolas, PSW apilado, PSW del vector, PC apilado, R4
        mov #nclk, r2
        mov #t_vals, r3
        mov #6, r4
f_v:    mov r3, r1
        jsr pc, puts
        add #6, r3
        cmp r4, #1
        bne f_m
        mov (sp), r1            ; R4
        br  f_p
f_m:    mov (r2)+, r1
        cmp r2, #nbad+2
        bne f_p
        mov (r2)+, r1           ; (salta nbad)
f_p:    jsr pc, putoh
        sob r4, f_v
        tst (sp)+
        mov #t_crlf, r1
        jsr pc, puts
        mov @#test, r0
        mov r0, @#DISP
        halt

; ---------------------------------------------------------------- rutinas
; tick: espera un tic del reloj (MONITOR). C = 1 si no llega (~0,2 s a 31 MHz)
tick:   bic #200, @#LKS         ; borra MONITOR (IE se queda)
        mov #20., r3
tk_o:   clr r2
tk_i:   bit #200, @#LKS
        bne tk_ok
        sob r2, tk_i
        sob r3, tk_o
        sec
        rts pc
tk_ok:  clc
        rts pc

; nops: 8 instrucciones sin tocar los flags (la latencia de una interrupción
; es de como mucho 5 instrucciones: docs/isa.md §6.3)
nops:   nop
        nop
        nop
        nop
        nop
        nop
        rts pc

; clear: contadores y registro de orden a cero
clear:  clr @#nclk
        clr @#ntt
        clr @#nlog
        clr @#log
        rts pc

; txwait: espera a que la consola termine de enviar
txwait: tstb @#XCSR
        bpl txwait
        rts pc

; Reloj: cuenta, guarda los PSW y el PC apilado, anota "C" y quita IE
clkint: mfps @#c_new
        mov 2(sp), @#c_old
        mov (sp), @#c_pc
        inc @#nclk
        clr @#LKS
        mov r0, -(sp)
        mov #'C, r0
        jsr pc, logc
        mov (sp)+, r0
        rti

; Consola: cuenta, anota "T" y quita IE
ttint:  inc @#ntt
        bic #100, @#XCSR
        mov r0, -(sp)
        mov #'T, r0
        jsr pc, logc
        mov (sp)+, r0
        rti

; Trap o interrupción inesperados
bad:    inc @#nbad
        rti

logc:   mov r1, -(sp)
        mov @#nlog, r1
        cmp r1, #8.
        bhis lg_e
        movb r0, log(r1)
        inc @#nlog
lg_e:   mov (sp)+, r1
        rts pc

; putoh, putoct, puthex, puts, putc: como en motor.s
putoh:  mov r1, -(sp)
        jsr pc, putoct
        mov #40, r0
        jsr pc, putc
        mov #50, r0
        jsr pc, putc
        mov (sp)+, r1
        jsr pc, puthex
        mov #51, r0
        jsr pc, putc
        rts pc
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
test:   .word 0
nclk:   .word 0
ntt:    .word 0
nbad:   .word 0
c_old:  .word 0
c_new:  .word 0
c_pc:   .word 0
nlog:   .word 0
log:    .blkw 4
t_ini:  .byte 15, 12
        .asciz /diag interrupciones: 10 pruebas/
t_bien: .byte 15, 12
        .asciz /bien: 10 pruebas/
t_fallo: .byte 15, 12
        .asciz /FALLO en la prueba /
t_vals: .asciz /  nc=/
        .asciz /  nt=/
        .asciz /  po=/
        .asciz /  pn=/
        .asciz /  pc=/
        .asciz /  r4=/
t_crlf: .byte 15, 12, 0
        .even

        .end start

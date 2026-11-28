; Programa para tb_updp11_core_dbg.v (puerto de depuración del core).
; Las direcciones son fijas: el testbench las usa.

        . = 1000
start:  clr r0                  ; 001000
loop:   inc r0                  ; 001002
        br loop                 ; 001004

        . = 1100
hlt:    mov #5, r1              ; 001100
        halt                    ; 001104
        mov #7, r1              ; 001106
hl:     br hl                   ; 001112

        . = 1200
irqp:   mov #1000, sp           ; 001200: pila
        mtps #0                 ; 001204: acepta interrupciones
        clr r2                  ; 001210
il:     br il                   ; 001212

        . = 1400
sp1:    inc r0                  ; 001400: HALT especulativo tras un salto hacia
        bne sp2                 ; 001402  delante (predicho no tomado, se toma)
        halt                    ; 001404
sp2:    br sp1                  ; 001406

        . = 1300
isr:    inc r2                  ; 001300: manejador de la interrupción
        rti

        . = 100
        .word isr, 340          ; vector 100 (40): manejador, prioridad 7

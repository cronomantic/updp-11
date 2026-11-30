; Program for tb_updp11_core_dbg.v (core debug port).
; The addresses are fixed: the testbench uses them.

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
irqp:   mov #1000, sp           ; 001200: stack
        mtps #0                 ; 001204: accept interrupts
        clr r2                  ; 001210
il:     br il                   ; 001212

        . = 1400
sp1:    inc r0                  ; 001400: speculative HALT after a forward
        bne sp2                 ; 001402  branch (predicted not taken, taken)
        halt                    ; 001404
sp2:    br sp1                  ; 001406

        . = 1500
wt:     wait                    ; 001500: WAIT with no interrupt to end it
        br wt                   ; 001502

        . = 1600
aw:     mov #3, r3              ; 001600: after the WAIT, from the debugger
        halt                    ; 001604

        . = 1300
isr:    inc r2                  ; 001300: interrupt handler
        rti

        . = 100
        .word isr, 340          ; vector 100 (40): handler, priority 7

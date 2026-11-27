; EMT, TRAP, BPT, IOT con manejadores que leen el código de la instrucción,
; y RESET (el testbench cuenta los pulsos de bus_init_o)
;
; EXPECT res1 33417    ; 5 + 12 + 7*400 + 10000 + 20000 (octal)

        . = 14
        .word bpth, 0
        . = 20
        .word ioth, 0
        . = 30
        .word emth, 0
        . = 34
        .word traph, 0

        . = 1000
start:  mov #stack, sp
        clr @#acc
        emt 5
        emt 12
        trap 7
        bpt
        iot
        mov @#acc, @#res1
        reset
        reset
        halt

emth:   mov (sp), r0            ; PC tras el EMT
        mov -2(r0), r0          ; la propia instrucción
        bic #177400, r0         ; su código
        add r0, @#acc
        rti

traph:  mov (sp), r0
        mov -2(r0), r0
        bic #177400, r0
        swab r0                 ; x 400
        add r0, @#acc
        rti

bpth:   add #10000, @#acc
        rti

ioth:   add #20000, @#acc
        rtt

        . = 3000
stack:
        . = 4000
acc:    .word 0
res1:   .word 0

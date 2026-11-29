; Fallos: dirección impar, memoria inexistente, saltos a direcciones malas,
; instrucción reservada y JMP con modo 0
;
; La memoria inexistente del testbench está en 177000-177377 (FE00-FEFF).
; El manejador de 004 anota el PC apilado; si "resume" no es cero, vuelve allí.
;
; EXPECT log    f1      ; lectura de palabra impar: PC siguiente
; EXPECT log+2  f2      ; escritura de palabra impar
; EXPECT log+4  f3      ; lectura de memoria inexistente
; EXPECT log+6  f4      ; escritura en memoria inexistente
; EXPECT log+10 f5      ; byte de memoria inexistente
; EXPECT log+12 2001    ; salto a dirección impar: se apila esa dirección
; EXPECT log+14 177100  ; salto a memoria inexistente
; EXPECT log+16 f8      ; reservada (trap a 010): dirección tras el opcode
; EXPECT log+20 f9      ; JMP R0 (trap a 004)
; EXPECT count  110     ; 8 traps a 004 (+1) y uno a 010 (+100)
; EXPECT keep   1234    ; la escritura impar no ha escrito nada

        . = 4
        .word trap4, 0
        . = 10
        .word trap10, 0

        . = 1000
start:  mov #stack, sp
        mov #log, r4

        mov #4001, r1
        mov (r1), r0            ; palabra impar (lectura)
f1:     mov #keep+1, r1
        clr (r1)                ; palabra impar (escritura). No MOV: si su store
                                ; falla, el core no deja los flags del MOV (SIMH sí)
f2:     mov @#177000, r0        ; inexistente (lectura)
f3:     clr @#177376            ; inexistente (escritura)
f4:     movb @#177001, r0       ; inexistente (byte)
f5:     mov #back6, @#resume
        jmp @#2001              ; salto a dirección impar
back6:  mov #back7, @#resume
        jmp @#177100            ; salto a memoria inexistente
back7:  .word 007000            ; reservada
f8:     .word 000100            ; JMP R0
f9:     halt

trap4:  mov (sp), (r4)+
        inc @#count
        tst @#resume
        beq t4ret
        mov @#resume, (sp)
        clr @#resume
t4ret:  rti

trap10: mov (sp), (r4)+
        add #100, @#count
        rti

        . = 3000
stack:
        . = 4000
count:  .word 0
resume: .word 0
keep:   .word 1234
log:    .blkw 12

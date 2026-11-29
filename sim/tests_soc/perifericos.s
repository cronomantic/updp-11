; perifericos.s - Prueba de los periféricos de la biblioteca en un SoC generado
;
; Va en la ROM del SoC de prueba sim/socs/completo.toml (prueba "socgen") y usa
; el mapa generado (updp11_soc.mac). El banco de pruebas (tb_soc_perif.v) une
; las salidas del gpio0 a sus entradas y pone A en los 4 bits altos, cambia
; botones[0] cada poco, une MOSI con MISO del SPI y cuelga una EEPROM I²C en
; la dirección 50. Escribe "bien" o "mal N" (N = prueba) por la consola y HALT.
;
;   1  GPIO: DIR, OUT y la lectura de los pines
;   2  GPIO: interrupción por cambio (botones, BR5); CHG se borra
;   3  temporizador: 3 interrupciones con repetición; sin OVF; para sin REP
;   4  SPI: bytes en eco en los modos 0 y 3; DONE
;   5  I²C: escribir 3 bytes en la EEPROM y leerlos con START repetido
;   6  I²C: NACK de una dirección sin esclavo
;   7  no hubo traps ni interrupciones inesperados

        .include "updp11_soc.mac"
PSW     = 177776

        . = 172000
start:  mov #1000, sp
        mtps #340
        clr r5                          ; prueba en curso
        mov #4, r0                      ; vectores 004-374: inesperado
start1:     mov #bad, (r0)+
        mov #340, (r0)+
        cmp r0, #400
        blo start1
        clr @#nbad
        clr @#nbtn
        clr @#ntim

; ---- 1 GPIO
        inc r5
        mov #17, @#GPIO0_DIR            ; 4 bits bajos de salida
        mov #5, @#GPIO0_OUT
        cmp @#GPIO0_DIR, #17
        beq .+6
        jmp fallo
        cmp @#GPIO0_OUT, #5
        beq .+6
        jmp fallo
        nop
        nop
        nop
        nop
        mov @#GPIO0_IN, r0              ; A en los altos (banco), 5 en los bajos
        cmp r0, #245
        beq .+6
        jmp fallo

; ---- 2 interrupción por cambio
        inc r5
        mov #btnint, @#VEC_BOTONES
        mov #340, @#VEC_BOTONES+2
        clr @#BOTONES_CSR               ; borra CHG
        mov #GPIO_IE, @#BOTONES_CSR
        mtps #0
        mov #60000, r1
start2:     cmp @#nbtn, #2
        bhis start3
        sob r1, start2
        jmp fallo
start3:     mtps #340
        clr @#BOTONES_CSR

; ---- 3 temporizador
        inc r5
        mov #timint, @#VEC_TIM0
        mov #340, @#VEC_TIM0+2
        mov #40., @#TIM0_CSB
        mov #TIM_RUN+TIM_REP+TIM_IE, @#TIM0_CSR
        mtps #0
        mov #60000, r1
start4:     cmp @#ntim, #3
        bhis start5
        sob r1, start4
        jmp fallo
start5:     mtps #340
        bit #TIM_OVF, @#TIM0_CSR
        beq .+6
        jmp fallo
        mov #10., @#TIM0_CSB            ; una sola cuenta, sin REP ni IE
        mov #TIM_RUN, @#TIM0_CSR
        mov #1000, r1
start6:     bit #TIM_DONE, @#TIM0_CSR
        bne start7
        sob r1, start6
        jmp fallo
start7:     bit #TIM_RUN, @#TIM0_CSR        ; sin REP ha parado
        beq .+6
        jmp fallo
        tst @#TIM0_CTR
        beq .+6
        jmp fallo
        clr @#TIM0_CSR

; ---- 4 SPI
        inc r5
        mov #1, @#SPI0_DIV
        mov #SPI_CS0, @#SPI0_CSR        ; modo 0
        mov #132, r0
        jsr pc, spi
        cmp r0, #132
        beq .+6
        jmp fallo
        mov #SPI_CS0+SPI_CPOL+SPI_CPHA, @#SPI0_CSR      ; modo 3
        mov #303, r0
        jsr pc, spi
        cmp r0, #303
        beq .+6
        jmp fallo
        clr @#SPI0_CSR

; ---- 5 I²C: escribir 21 42 63 desde 20 y leerlos
        inc r5
        mov #3, @#I2C0_DIV
        mov #240, r0                    ; 50 + escritura
        mov #I2C_START+I2C_WRITE, r1
        jsr pc, i2c
        mov #20, r0                     ; puntero
        mov #I2C_WRITE, r1
        jsr pc, i2c
        mov #21, r0
        jsr pc, i2c
        mov #42, r0
        jsr pc, i2c
        mov #63, r0
        mov #I2C_WRITE+I2C_STOP, r1
        jsr pc, i2c
        mov #240, r0
        mov #I2C_START+I2C_WRITE, r1
        jsr pc, i2c
        mov #20, r0
        mov #I2C_WRITE, r1
        jsr pc, i2c
        mov #241, r0                    ; START repetido + lectura
        mov #I2C_START+I2C_WRITE, r1
        jsr pc, i2c
        mov #I2C_READ, r1
        jsr pc, i2c
        cmp r0, #21
        beq .+6
        jmp fallo
        jsr pc, i2c
        cmp r0, #42
        beq .+6
        jmp fallo
        mov #I2C_READ+I2C_NAK+I2C_STOP, r1
        jsr pc, i2c
        cmp r0, #63
        beq .+6
        jmp fallo

; ---- 6 I²C: NACK
        inc r5
        mov #244, r0                    ; 52: no hay nadie
        mov #I2C_START+I2C_WRITE+I2C_STOP, r1
        mov r1, r2
        movb r0, @#I2C0_DATA
        mov r1, @#I2C0_CSR
start8:     bit #I2C_DONE, @#I2C0_CSR
        beq start8
        bit #I2C_RXNAK, @#I2C0_CSR
        bne .+6
        jmp fallo

; ---- 7 nada inesperado
        inc r5
        tst @#nbad
        beq .+6
        jmp fallo

        mov #bien, r1
        jsr pc, puts
        clr r0
        halt

fallo:  mtps #340
        mov #mal, r1
        jsr pc, puts
        mov r5, r0
        add #60, r0
        jsr pc, putc
        mov r5, r0
        halt

; SPI: envía R0 (byte bajo) y devuelve lo recibido en R0
spi:    movb r0, @#SPI0_DATA
spi1:     bit #SPI_DONE, @#SPI0_CSR
        beq spi1
        mov @#SPI0_DATA, r0
        rts pc

; I²C: orden R1 con DATA = R0; devuelve DATA en R0; falla con NACK al escribir
i2c:    movb r0, @#I2C0_DATA
        mov r1, @#I2C0_CSR
i2c1:     bit #I2C_DONE, @#I2C0_CSR
        beq i2c1
        bit #I2C_WRITE, r1
        beq i2c2
        bit #I2C_RXNAK, @#I2C0_CSR
        bne i2c3
i2c2:     mov @#I2C0_DATA, r0
        rts pc
i2c3:     tst (sp)+                       ; sin volver
        jmp fallo

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

puts:   movb (r1)+, r0
        beq puts1
        jsr pc, putc
        br puts
puts1:     rts pc

btnint: inc @#nbtn
        mov #GPIO_IE, @#BOTONES_CSR     ; borra CHG
        rti

timint: inc @#ntim
        bic #TIM_DONE, @#TIM0_CSR
        rti

bad:    inc @#nbad
        rti

bien:   .asciz /bien/
mal:    .asciz /mal /
        .even

; Datos en la RAM
nbad    = 2000
nbtn    = 2002
ntim    = 2004

        .end start

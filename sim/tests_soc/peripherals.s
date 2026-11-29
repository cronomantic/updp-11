; peripherals.s - Test of the library peripherals in a generated SoC
;
; Goes in the ROM of the test SoC sim/socs/full.toml (test "socgen") and uses
; the generated map (updp11_soc.mac). The testbench (tb_soc_perif.v) ties
; the gpio0 outputs to its inputs and puts A on the 4 high bits, toggles
; buttons[0] every so often, ties SPI MOSI to MISO, hangs an I2C EEPROM at
; address 50 and sends a byte (5A) on the PS/2 keyboard. Writes "ok" or
; "bad N" (N = test) on the console and HALTs.
;
;   1  GPIO: DIR, OUT and reading the pins
;   2  GPIO: interrupt on change (buttons, BR5); CHG is cleared
;   3  timer: 3 interrupts with repeat; no OVF; stops without REP
;   4  SPI: bytes echoed in modes 0 and 3; DONE
;   5  I2C: write 3 bytes to the EEPROM and read them back with a repeated START
;   6  I2C: NACK from an address with no slave
;   7  VGA: the screen is written and read (words and bytes); VBL interrupt;
;      FRM counts
;   8  PS/2 keyboard: the byte the testbench sends (5A), with interrupt
;   9  sound: FRQ and VOL are written and read back (the testbench sees the pin move)
;   10 no unexpected traps or interrupts

        .include "updp11_soc.mac"
PSW     = 177776

        . = 174000
start:  mov #1000, sp
        mtps #340
        clr r5                          ; current test
        mov #4, r0                      ; vectors 004-374: unexpected
start1:     mov #bad, (r0)+
        mov #340, (r0)+
        cmp r0, #400
        blo start1
        clr @#nbad
        clr @#nbtn
        clr @#ntim
        clr @#nvbl
        clr @#nkbd

; ---- 1 GPIO
        inc r5
        mov #17, @#GPIO0_DIR            ; low 4 bits are outputs
        mov #5, @#GPIO0_OUT
        cmp @#GPIO0_DIR, #17
        beq .+6
        jmp fail
        cmp @#GPIO0_OUT, #5
        beq .+6
        jmp fail
        nop
        nop
        nop
        nop
        mov @#GPIO0_IN, r0              ; A in the high bits (testbench), 5 in the low ones
        cmp r0, #245
        beq .+6
        jmp fail

; ---- 2 interrupt on change
        inc r5
        mov #btnint, @#VEC_BUTTONS
        mov #340, @#VEC_BUTTONS+2
        clr @#BUTTONS_CSR               ; clears CHG
        mov #GPIO_IE, @#BUTTONS_CSR
        mtps #0
        mov #60000, r1
start2:     cmp @#nbtn, #2
        bhis start3
        sob r1, start2
        jmp fail
start3:     mtps #340
        clr @#BUTTONS_CSR

; ---- 3 timer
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
        jmp fail
start5:     mtps #340
        bit #TIM_OVF, @#TIM0_CSR
        beq .+6
        jmp fail
        mov #10., @#TIM0_CSB            ; a single count, no REP nor IE
        mov #TIM_RUN, @#TIM0_CSR
        mov #1000, r1
start6:     bit #TIM_DONE, @#TIM0_CSR
        bne start7
        sob r1, start6
        jmp fail
start7:     bit #TIM_RUN, @#TIM0_CSR        ; without REP it has stopped
        beq .+6
        jmp fail
        tst @#TIM0_CTR
        beq .+6
        jmp fail
        clr @#TIM0_CSR

; ---- 4 SPI
        inc r5
        mov #1, @#SPI0_DIV
        mov #SPI_CS0, @#SPI0_CSR        ; mode 0
        mov #132, r0
        jsr pc, spi
        cmp r0, #132
        beq .+6
        jmp fail
        mov #SPI_CS0+SPI_CPOL+SPI_CPHA, @#SPI0_CSR      ; mode 3
        mov #303, r0
        jsr pc, spi
        cmp r0, #303
        beq .+6
        jmp fail
        clr @#SPI0_CSR

; ---- 5 I2C: write 21 42 63 from 20 and read them back
        inc r5
        mov #3, @#I2C0_DIV
        mov #240, r0                    ; 50 + write
        mov #I2C_START+I2C_WRITE, r1
        jsr pc, i2c
        mov #20, r0                     ; pointer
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
        mov #241, r0                    ; repeated START + read
        mov #I2C_START+I2C_WRITE, r1
        jsr pc, i2c
        mov #I2C_READ, r1
        jsr pc, i2c
        cmp r0, #21
        beq .+6
        jmp fail
        jsr pc, i2c
        cmp r0, #42
        beq .+6
        jmp fail
        mov #I2C_READ+I2C_NAK+I2C_STOP, r1
        jsr pc, i2c
        cmp r0, #63
        beq .+6
        jmp fail

; ---- 6 I2C: NACK
        inc r5
        mov #244, r0                    ; 52: nobody there
        mov #I2C_START+I2C_WRITE+I2C_STOP, r1
        mov r1, r2
        movb r0, @#I2C0_DATA
        mov r1, @#I2C0_CSR
start8:     bit #I2C_DONE, @#I2C0_CSR
        beq start8
        bit #I2C_RXNAK, @#I2C0_CSR
        bne .+6
        jmp fail

; ---- 7 VGA
        inc r5
        mov #vgaint, @#VEC_VGA
        mov #340, @#VEC_VGA+2
        mov #20101, @#VGA_SCREEN          ; 'A' (101), ink 0, background 2
        cmp @#VGA_SCREEN, #20101
        beq .+6
        jmp fail
        movb #102, @#VGA_SCREEN+2         ; cell 1: the character...
        movb #37, @#VGA_SCREEN+3          ; ... and the color
        cmp @#VGA_SCREEN+2, #17502
        beq .+6
        jmp fail
        mov #177777, @#VGA_SCREEN+4536    ; last cell (1199.)
        cmp @#VGA_SCREEN+4536, #177777
        beq .+6
        jmp fail
        mov @#VGA_FRM, r2
        clr @#VGA_CSR                   ; clears VBL
        mov #VGA_IE, @#VGA_CSR
        mtps #0
        clr r1                          ; 65536 iterations: more than a frame
vga1:   tst @#nvbl
        bne vga2
        sob r1, vga1
        jmp fail
vga2:   mtps #340
        clr @#VGA_CSR
        cmp @#VGA_FRM, r2               ; a frame has gone by
        bne .+6
        jmp fail

; ---- 8 keyboard
        inc r5
        mov #kbdint, @#VEC_KBD
        mov #340, @#VEC_KBD+2
        mov #PS2_IE, @#KBD_CSR      ; the byte may have arrived already
        mtps #0
        clr r1
kbd1:   tst @#nkbd
        bne kbd2
        sob r1, kbd1
        jmp fail
kbd2:   mtps #340
        clr @#KBD_CSR
        cmp @#kbuf, #132                ; 5A, no errors
        beq .+6
        jmp fail

; ---- 9 sound
        inc r5
        mov #31., @#SOUND_FRQ          ; period of 16 x 32 = 512 cycles
        mov #12., @#SOUND_VOL
        cmp @#SOUND_FRQ, #31.
        beq .+6
        jmp fail
        cmp @#SOUND_VOL, #12.
        beq .+6
        jmp fail

; ---- 10 nothing unexpected
        inc r5
        tst @#nbad
        beq .+6
        jmp fail

        mov #msgok, r1
        jsr pc, puts
        clr r0
        halt

fail:   mtps #340
        mov #msgbad, r1
        jsr pc, puts
        mov r5, r0
        add #60, r0
        jsr pc, putc
        mov r5, r0
        halt

; SPI: sends R0 (low byte) and returns what was received in R0
spi:    movb r0, @#SPI0_DATA
spi1:     bit #SPI_DONE, @#SPI0_CSR
        beq spi1
        mov @#SPI0_DATA, r0
        rts pc

; I2C: command R1 with DATA = R0; returns DATA in R0; fails on NACK when writing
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
i2c3:     tst (sp)+                       ; no return
        jmp fail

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
        mov #GPIO_IE, @#BUTTONS_CSR     ; clears CHG
        rti

timint: inc @#ntim
        bic #TIM_DONE, @#TIM0_CSR
        rti

vgaint: inc @#nvbl
        mov #VGA_IE, @#VGA_CSR          ; clears VBL
        rti

kbdint: mov @#KBD_BUF, @#kbuf       ; reading BUF clears DONE
        inc @#nkbd
        rti

bad:    inc @#nbad
        rti

msgok:  .asciz /ok/
msgbad: .asciz /bad /
        .even

; Data in RAM
nbad    = 2000
nbtn    = 2002
ntim    = 2004
nvbl    = 2006
nkbd    = 2010
kbuf    = 2012

        .end start

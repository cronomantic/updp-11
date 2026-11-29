; xyloni.s - ROM de la Xyloni: arranca el firmware de la flash o el monitor
;
; ROM en 174000-175777 (F800-FBFF). En el arranque en frío lee la cabecera del
; firmware en la flash de configuración (CS1 del SPI, docs/soc.md §8.9), en
; FL_FW = 0x200000 (2 MB: tras el bitstream y lo que trae la placa de fábrica). Antes
; la despierta (ABh): tras la configuración queda en deep power-down.
;   +0  FW_MAG (050165, "uP")      +6  entrada
;   +2  dirección de carga          +10 suma de las palabras (módulo 2^16)
;   +4  número de palabras          +12 las palabras (byte bajo primero)
; Si es válida, copia las palabras a la RAM, comprueba la suma y salta a la
; entrada (con SP = 017400 y la flash deseleccionada). Si no hay firmware, la
; suma falla o se arranca con BTN2 pulsado, entra en el monitor por la UART
; (nucleo.s), que dice por qué. 174002 vuelve al monitor como en el perfil clásico.

        .include "updp11_soc.mac"

FW_MAG = 050165                 ; "uP"
FL_CS  = 1000                   ; CS1 en el CSR del SPI: la flash
FL_A2  = 40                     ; FL_FW >> 16

        . = 174000
cold:   br  cold1
warm:   br  prompt
cold1:  jmp boot

        .include "nucleo.s"

; ------------------------------------------------------ arranque en frío
boot:   reset                   ; INIT: periféricos y mapeo como tras el reset
        mov #MSTK, sp
        mov #fw_btn, r4
        bit #20, @#GPIO0_IN     ; BTN2: al monitor
        bne fw_no
        clr @#SPI0_DIV          ; SCK = reloj / 2
        mov #FL_CS, @#SPI0_CSR  ; modo 0, flash seleccionada
        mov #253, r0            ; AB: la despierta (tras configurar, queda en
        jsr pc, flx             ; deep power-down)
        clr @#SPI0_CSR
        mov #200, r1
fw_dp:  sob r1, fw_dp           ; tRES1: 3 us
        mov #FL_CS, @#SPI0_CSR
        mov #3, r0              ; lectura
        jsr pc, flx
        mov #FL_A2, r0
        jsr pc, flx
        clr r0
        jsr pc, flx
        clr r0
        jsr pc, flx
        mov #fw_none, r4
        jsr pc, flw
        cmp r0, #FW_MAG
        bne fw_no
        jsr pc, flw
        mov r0, r1              ; dirección de carga
        jsr pc, flw
        mov r0, r2              ; palabras
        jsr pc, flw
        mov r0, r3              ; entrada
        jsr pc, flw
        mov r0, r5              ; suma
        tst r2
        beq fw_sum
fw_cp:  jsr pc, flw
        mov r0, (r1)+
        sub r0, r5
        sob r2, fw_cp
fw_sum: clr @#SPI0_CSR
        mov #fw_bad, r4
        tst r5
        bne fw_no
        mov #USTK, sp
        jmp (r3)

fw_no:  clr @#SPI0_CSR
        mov r4, r0
        jsr pc, puts
        jmp init

; Palabra de la flash -> r0 (byte bajo primero)
flw:    clr r0
        jsr pc, flx
        mov r0, -(sp)
        clr r0
        jsr pc, flx
        swab r0
        bis (sp)+, r0
        rts pc

; Transfiere el byte r0 por el SPI; r0 = byte recibido
flx:    mov r0, @#SPI0_DATA
fx_w:   tstb @#SPI0_CSR
        bpl fx_w
        mov @#SPI0_DATA, r0
        rts pc

fw_btn:  .byte 15, 12
         .asciz /BTN2: sin firmware/
fw_none: .byte 15, 12
         .asciz /No hay firmware en la flash/
fw_bad:  .byte 15, 12
         .asciz /Firmware: la suma no cuadra/
        .even

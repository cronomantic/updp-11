; xyloni.s - Xyloni ROM: boots the firmware from the flash or the monitor
;
; ROM at 174000-175777 (F800-FBFF). On a cold start it reads the firmware header
; from the flash (CS1 of the SPI, docs/soc.md §8.9), at the address of the SoC
; description (FLASH_FW in updp11_soc.mac: 0x200000 on the Xyloni, after the
; bitstream and what the board ships with; 0 on the Tang Nano 9K).
; It wakes the flash up first (ABh): after configuration it is in deep power-down.
;   +0  FW_MAG (050165, "uP")      +6  entry point
;   +2  load address                +10 sum of the words (modulo 2^16)
;   +4  number of words             +12 the words (low byte first)
; If it is valid, it copies the words to RAM, checks the sum and jumps to the
; entry point (with SP = 017400 and the flash deselected). If there is no
; firmware, the sum is wrong or BTN2 is held at boot, it enters the monitor on
; the UART (core.s), which says why. 174002 returns to the monitor as in the
; classic profile.

        .include "updp11_soc.mac"

FW_MAG = 050165                 ; "uP"
FL_CS  = 1000                   ; CS1 in the SPI CSR: the flash
FL_A2  = FLASH_FW                ; bits 23-16 of the firmware's address
BSTK   = 001000                 ; the stack while booting: below the firmware it copies
                                ; (with the monitor's, 020000, the calls of the copy
                                ; wrote over the firmware's words at 017772-017776)

        . = 174000
cold:   br  cold1
warm:   br  prompt
cold1:  jmp boot

        .include "core.s"

; ------------------------------------------------------------ cold start
boot:   reset                   ; INIT: peripherals and mapping as after reset
        mov #BSTK, sp
        mov #fw_btn, r4
        bit #20, @#GPIO0_IN     ; BTN2: to the monitor
        bne fw_no
        clr @#SPI0_DIV          ; SCK = clock / 2
        mov #FL_CS, @#SPI0_CSR  ; mode 0, flash selected
        mov #253, r0            ; AB: wake it up (after configuration it is in
        jsr pc, flx             ; deep power-down)
        clr @#SPI0_CSR
        mov #200, r1
fw_dp:  sob r1, fw_dp           ; tRES1: 3 us
        mov #FL_CS, @#SPI0_CSR
        mov #3, r0              ; read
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
        mov r0, r1              ; load address
        jsr pc, flw
        mov r0, r2              ; words
        jsr pc, flw
        mov r0, r3              ; entry point
        jsr pc, flw
        mov r0, r5              ; sum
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

; Word from the flash -> r0 (low byte first)
flw:    clr r0
        jsr pc, flx
        mov r0, -(sp)
        clr r0
        jsr pc, flx
        swab r0
        bis (sp)+, r0
        rts pc

; Transfer byte r0 over the SPI; r0 = byte received
flx:    mov r0, @#SPI0_DATA
fx_w:   tstb @#SPI0_CSR
        bpl fx_w
        mov @#SPI0_DATA, r0
        rts pc

fw_btn:  .byte 15, 12
         .asciz /BTN2: no firmware/
fw_none: .byte 15, 12
         .asciz /No firmware in flash/
fw_bad:  .byte 15, 12
         .asciz /Firmware: bad checksum/
        .even

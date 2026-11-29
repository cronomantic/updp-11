; firmware.s - Test firmware for booting from the flash (flash test)
;
; The Xyloni ROM (sw/monitor/xyloni.s) copies it from the flash to 1000 and
; jumps here. It checks that it arrives with SP = 017400 and the flash
; deselected, writes "firmware" on the console and halts with R0 = 1 (good)
; or R0 = 2 (bad).

        .include "updp11_soc.mac"

        . = 1000
start:  mov #2, r0
        cmp sp, #017400
        bne done
        bit #7400, @#SPI0_CSR   ; no CS active
        bne done
        mov #text, r1
loop:   movb (r1)+, r2
        beq good
txwait: tstb @#XCSR
        bpl txwait
        movb r2, @#XBUF
        br  loop
good:   mov #1, r0
done:   halt

text:   .asciz /firmware/
        .even
        .end start

; clock.s - Count 5 seconds with the line clock interrupt and WAIT
;
;   python tools/load.py clock.s
;
; The KW11-L gives 50 ticks per second. Each tick interrupts through vector 100;
; the main program sleeps with WAIT between ticks.

LKS  = 177546                   ; KW11-L: bit 7 MONITOR, bit 6 IE
XCSR = 177564
XBUF = 177566
HZ   = 50.                      ; ticks per second

        . = 100                 ; line clock vector
        .word tick, 340         ; handler PC and PSW (priority 7)

        . = 1000
start:  mov #15, r0
        jsr pc, putc
        mov #12, r0
        jsr pc, putc            ; CR LF
        clr r4                  ; r4 = seconds
        clr @#ticks
        mov #100, @#LKS         ; IE: one interrupt per tick
        mtps #0                 ; priority 0: the clock (BR6) can now come in
idle:   wait                    ; sleep until the next interrupt
        cmp @#ticks, #HZ
        blo idle
        sub #HZ, @#ticks        ; a single instruction: a tick cannot split it
        inc r4
        mov r4, r0
        add #'0, r0
        jsr pc, putc            ; "1", "2"...
        mov #' , r0
        jsr pc, putc
        cmp r4, #5
        blo idle
        mtps #340               ; priority 7 again
        clr @#LKS               ; no IE: the clock stops interrupting
        jmp @#174002            ; back to the monitor

; Handler: runs with the vector's PSW (priority 7, no nesting).
tick:   inc @#ticks
        rti                     ; restores PC and PSW from the stack

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

ticks:  .word 0

        .end start

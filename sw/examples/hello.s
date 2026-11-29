; hello.s - Print a message on the console and return to the monitor
;
;   python tools/load.py sw/examples/hello.s

XCSR = 177564                   ; DL11 console: transmitter status
XBUF = 177566                   ;               byte to transmit

        . = 1000
start:  mov #msg, r1
loop:   movb (r1)+, r0
        beq done
txwait: tstb @#XCSR             ; bit 7: ready to transmit
        bpl txwait
        movb r0, @#XBUF
        br loop
done:   jmp @#174002            ; back to the monitor

msg:    .byte 15, 12
        .ascii /Hello from the uPDP-11/
        .byte 15, 12, 0
        .even

        .end start

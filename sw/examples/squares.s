; squares.s - Table of squares on the console, by polling
;
;   python tools/load.py squares.s
;
; Shows subroutines with JSR PC / RTS PC, the stack, MUL and DIV.

XCSR = 177564                   ; console: transmitter status (bit 7 READY)
XBUF = 177566                   ; console: byte to transmit

        . = 1000
start:  mov #crlf, r0
        jsr pc, puts            ; start on a new line
        mov #1, r4              ; r4 = n
loop:   mov r4, r1
        jsr pc, putdec          ; n
        mov #times, r0
        jsr pc, puts            ; " * "
        mov r4, r1
        jsr pc, putdec          ; n
        mov #equals, r0
        jsr pc, puts            ; " = "
        mov r4, r1
        mul r4, r1              ; r1 = r1 * r4 (odd R: low part only)
        jsr pc, putdec          ; n*n
        mov #crlf, r0
        jsr pc, puts
        inc r4
        cmp r4, #12.
        blos loop               ; up to n = 12
        jmp @#174002            ; back to the monitor

; putdec: print r1 (0..32767) in decimal. Changes r0 and r1.
putdec: clr r0                  ; 32-bit dividend r0:r1 = r1
        div #10., r0            ; r0 = quotient, r1 = remainder
        mov r1, -(sp)           ; save the digit
        mov r0, r1              ; any more significant digits left?
        beq pd_1
        jsr pc, putdec          ; those first (recursion)
pd_1:   mov (sp)+, r0
        add #'0, r0
        jsr pc, putc
        rts pc

; puts: print the zero-terminated string pointed to by r0. Changes r0 and r2.
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

; putc: print the character in r0, waiting for the transmitter to be free.
putc:   tstb @#XCSR             ; N = bit 7 = READY
        bpl putc
        movb r0, @#XBUF
        rts pc

times:  .asciz / * /
equals: .asciz / = /
crlf:   .byte 15, 12, 0
        .even

        .end start

; name.s - Read a line from the keyboard with echo and answer
;
;   python tools/load.py name.s
;
; Backspace (010) and DEL (177) erase. An empty line returns to the monitor.

RCSR = 177560                   ; console: receiver status (bit 7 DONE)
RBUF = 177562                   ; console: received character
XCSR = 177564
XBUF = 177566
LMAX = 40.                      ; maximum characters

        . = 1000
start:  mov #prompt, r0
        jsr pc, puts
        mov #buf, r3            ; r3 = next free position
rdloop: jsr pc, getc
        cmpb r0, #15            ; CR: end of line
        beq eol
        cmpb r0, #10            ; backspace
        beq rubout
        cmpb r0, #177           ; DEL
        beq rubout
        cmp r3, #buf+LMAX       ; buffer full: ignored
        bhis rdloop
        movb r0, (r3)+
        jsr pc, putc            ; echo
        br  rdloop
rubout: cmp r3, #buf            ; nothing to erase
        blos rdloop
        dec r3
        mov #bs, r0             ; backspace, space, backspace
        jsr pc, puts
        br  rdloop
eol:    cmp r3, #buf            ; empty line: quit
        beq quit
        clrb (r3)               ; terminate the string
        mov #hello, r0
        jsr pc, puts
        mov #buf, r0
        jsr pc, puts
        mov #bang, r0
        jsr pc, puts
        br  start
quit:   jmp @#174002

; getc: wait for a character and leave it in r0 (7 bits).
getc:   tstb @#RCSR             ; N = bit 7 = DONE
        bpl getc
        movb @#RBUF, r0         ; reading RBUF clears DONE
        bic #177600, r0         ; drop the sign extension and bit 7
        rts pc

; puts and putc as in squares.s
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

prompt: .byte 15, 12
        .asciz /What is your name? /
hello:  .byte 15, 12
        .asciz /Hello, /
bang:   .asciz /!/
bs:     .byte 10, 40, 10, 0
buf:    .blkb LMAX+1
        .even

        .end start

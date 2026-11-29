; memtest.s - RAM test: 56 KB in the serial SRAM with the cache
;
;   python tools/load.py sw/examples/memtest.s
;
; Needs the SRAM (HAS_SRAM = 1): without it there is no memory above 017777.
; Walks 003000-016777 and 020000-157777 (skipping the program and the monitor
; area, 017000-017777). Four word passes with the value (address XOR key) and
; a fifth one writing each word as bytes with MOVB. Each pass writes everything
; and then checks it: with 48 KB above the 8 KB cache, every line is evicted
; (dirty) and read back from the SRAM. On the first error it reports where,
; what it read and what it expected, and returns to the monitor.

XCSR = 177564                   ; console: transmitter status (bit 7 READY)
XBUF = 177566                   ; console: byte to transmit

        . = 1000
start:  mov #title, r0
        jsr pc, puts
        clr r4                  ; r4 = pass, 0..4
pass:   mov r4, r0
        asl r0
        mov keys(r0), r3        ; r3 = key
        cmp r4, #4
        beq pa_1
        jsr pc, fillw           ; passes 0..3: words
        br  pa_2
pa_1:   jsr pc, fillb           ; pass 4: bytes
pa_2:   jsr pc, check
        tst r1
        bne error
        mov #m_pass, r0
        jsr pc, puts            ; "pasada "
        mov r4, r0
        add #'1, r0
        jsr pc, putc            ; number
        mov #m_key, r0
        jsr pc, puts            ; ", clave "
        mov r3, r1
        jsr pc, putoh
        mov #m_ok, r0
        jsr pc, puts            ; ": bien"
        inc r4
        cmp r4, #5
        blo pass
        mov #m_done, r0
        jsr pc, puts
        jmp @#174002            ; back to the monitor

; Error: r1 = address, r0 = expected value
error:  mov r0, -(sp)
        mov r1, -(sp)
        mov #m_err, r0
        jsr pc, puts            ; "ERROR en "
        mov (sp), r1
        jsr pc, putoh
        mov #m_read, r0
        jsr pc, puts            ; ": leido "
        mov (sp), r1
        mov (r1), r1
        jsr pc, putoh
        mov #m_exp, r0
        jsr pc, puts            ; ", esperado "
        mov 2(sp), r1
        jsr pc, putoh
        mov #crlf, r0
        jsr pc, puts
        cmp (sp)+, (sp)+
        jmp @#174002

; fillw: each word of the ranges = address XOR r3. Changes r0, r1, r2, r5.
fillw:  mov #ranges, r5
fw_1:   mov (r5)+, r1           ; start (0: end of the table)
        beq fw_3
        mov (r5)+, r2           ; end, excluded
fw_2:   mov r1, r0
        xor r3, r0
        mov r0, (r1)+
        cmp r1, r2
        blo fw_2
        br  fw_1
fw_3:   rts pc

; fillb: the same, writing each word with two MOVBs (high byte first).
fillb:  mov #ranges, r5
lb_1:   mov (r5)+, r1
        beq lb_3
        mov (r5)+, r2
lb_2:   mov r1, r0
        xor r3, r0
        swab r0
        movb r0, 1(r1)          ; high byte
        swab r0
        movb r0, (r1)           ; low byte
        tst (r1)+
        cmp r1, r2
        blo lb_2
        br  lb_1
lb_3:   rts pc

; check: check the ranges. Returns r1 = 0 if everything is fine; otherwise r1 =
; address of the first error and r0 = expected value. Changes r2 and r5.
check:  mov #ranges, r5
ck_1:   mov (r5)+, r1
        beq ck_3
        mov (r5)+, r2
ck_2:   mov r1, r0
        xor r3, r0
        cmp (r1)+, r0
        bne ck_4
        cmp r1, r2
        blo ck_2
        br  ck_1
ck_3:   rts pc
ck_4:   tst -(r1)               ; back to the failing address
        rts pc

; putoh: print r1 in octal and in hexadecimal: "oooooo (hhhh)". Changes r0 and r1.
putoh:  mov r1, -(sp)
        jsr pc, putoct
        mov #40, r0             ; ' '
        jsr pc, putc
        mov #50, r0             ; '('
        jsr pc, putc
        mov (sp)+, r1
        jsr pc, puthex
        mov #51, r0             ; ')'
        jsr pc, putc
        rts pc

; putoct: r1 in octal, 6 digits. Changes r0 and r1.
putoct: mov r2, -(sp)
        clr r0
        asl r1                  ; first digit: bit 15
        rol r0
        add #'0, r0
        jsr pc, putc
        mov #5, r2
po_1:   clr r0
        asl r1
        rol r0
        asl r1
        rol r0
        asl r1
        rol r0
        add #'0, r0
        jsr pc, putc
        sob r2, po_1
        mov (sp)+, r2
        rts pc

; puthex: r1 in hexadecimal, 4 digits. Changes r0 and r1.
puthex: mov r2, -(sp)
        mov #4, r2
ph_1:   clr r0
        asl r1
        rol r0
        asl r1
        rol r0
        asl r1
        rol r0
        asl r1
        rol r0
        add #'0, r0
        cmp r0, #'9
        blos ph_2
        add #7, r0              ; '9'+1 -> 'A'
ph_2:   jsr pc, putc
        sob r2, ph_1
        mov (sp)+, r2
        rts pc

; puts: print the zero-terminated string pointed to by r0. Changes r0 and r2.
puts:   mov r0, r2
ps_1:   movb (r2)+, r0
        beq ps_2
        jsr pc, putc
        br  ps_1
ps_2:   rts pc

; putc: print the character in r0, waiting for the transmitter to be free.
putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

ranges: .word 3000, 17000       ; [start, end)
        .word 20000, 160000
        .word 0
keys:   .word 0, 177777, 052525, 125252, 031463

title:  .byte 15, 12
        .asciz /memtest: 003000-016777 and 020000-157777/
m_pass: .byte 15, 12
        .asciz /pass /
m_key:  .asciz /, key /
m_ok:   .asciz /: ok/
m_done: .byte 15, 12
        .asciz /memtest: all ok/
m_err:  .byte 15, 12
        .asciz /ERROR at /
m_read: .asciz /: read /
m_exp:  .asciz /, expected /
crlf:   .byte 15, 12, 0
        .even

        .end start

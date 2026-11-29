; core.s - Core of the ROM monitor: E, D and G commands over the DL11 console
;
; Included by monitor.s (classic profile) and xyloni.s (the Xyloni, which first
; looks for the firmware in the flash). The includer defines RCSR, RBUF, XCSR and
; XBUF, puts the entry points at 174000 (cold) and 174002 (return: br prompt) and
; jumps to init on a cold start. Uses the top of RAM 017400-017777 (1F00-1FFF)
; for its stack and its line buffer.

MSTK = 020000                   ; top of the monitor stack
BUF  = 017400                   ; line buffer (64 bytes)
BUFL = 62.                      ; usable characters
USTK = 017400                   ; SP for programs (G)

init:   mov #MSTK, sp
        mov #banner, r0
        jsr pc, puts

; ----------------------------------------------------------------- loop
prompt: mov #MSTK, sp
        mov #prstr, r0
        jsr pc, puts
        jsr pc, getline
        mov #BUF, r5
        jsr pc, skipsp
        movb (r5)+, r0
        beq prompt
        cmpb r0, #'E
        beq cmd_e
        cmpb r0, #'D
        beq cmd_d
        cmpb r0, #'G
        beq cmd_g
error:  mov #qstr, r0
        jsr pc, puts
        br  prompt

; E addr [n]
cmd_e:  jsr pc, getnum
        bcs error
        bic #1, r1
        mov r1, r4
        mov #1, r3
        jsr pc, getnum
        bcs e_go
        mov r1, r3
        beq prompt
e_go:   jsr pc, endline
        bcs error
e_loop: jsr pc, crlf
        mov r4, r1
        jsr pc, putoct
        mov #':, r0
        jsr pc, putc
        mov #' , r0
        jsr pc, putc
        mov (r4)+, r1
        jsr pc, putwrd
        sob r3, e_loop
        br  prompt

; D addr v1 v2 ...
cmd_d:  jsr pc, getnum
        bcs error
        bic #1, r1
        mov r1, r4
d_loop: jsr pc, getnum
        bcs d_end
        mov r1, (r4)+
        br  d_loop
d_end:  jsr pc, endline
        bcs error
        br  prompt

; G addr
cmd_g:  jsr pc, getnum
        bcs error
        jsr pc, endline
        bcs error
        mov #USTK, sp
        jmp (r1)

; ------------------------------------------------------------ line input
; Read a line into BUF (zero-terminated), with echo, in upper case.
; Backspace (010) and DEL (177) erase.
getline:
        mov #BUF, r2
gl_c:   jsr pc, getc
        cmpb r0, #15
        beq gl_end
        cmpb r0, #10
        beq gl_bs
        cmpb r0, #177
        beq gl_bs
        cmp r2, #BUF+BUFL
        bhis gl_c
        cmpb r0, #'a
        blo gl_put
        cmpb r0, #'z
        bhi gl_put
        bicb #40, r0
gl_put: movb r0, (r2)+
        jsr pc, putc
        br  gl_c
gl_bs:  cmp r2, #BUF
        blos gl_c
        dec r2
        mov #bsstr, r0
        jsr pc, puts
        br  gl_c
gl_end: clrb (r2)
        rts pc

; Skip spaces at (r5)
skipsp: cmpb (r5), #40                 ; space
        bne sk_end
        inc r5
        br  skipsp
sk_end: rts pc

; Check that only spaces are left: C=1 if there is anything else
endline:
        jsr pc, skipsp
        tstb (r5)
        bne el_bad
        clc
        rts pc
el_bad: sec
        rts pc

; Read a number at (r5) -> r1. C=1 if there is no valid number.
; Octal by default; with 0x, hexadecimal.
getnum: jsr pc, skipsp
        clr r1
        cmpb (r5), #'0
        bne gn_oct
        cmpb 1(r5), #'X
        bne gn_oct
        add #2, r5
gn_hex: movb (r5), r0
        jsr pc, hexdig
        bcs gn_end
        asl r1
        asl r1
        asl r1
        asl r1
        bis r0, r1
        inc r5
        br  gn_hex
gn_oct: movb (r5), r0           ; at least one digit
        sub #'0, r0
        cmp r0, #7
        bhi gn_bad
gn_o1:  movb (r5), r0
        sub #'0, r0
        cmp r0, #7
        bhi gn_end
        asl r1
        asl r1
        asl r1
        bis r0, r1
        inc r5
        br  gn_o1
gn_end: tstb (r5)               ; after the number: end or space
        beq gn_ok
        cmpb (r5), #40                 ; space
        beq gn_ok
gn_bad: sec
        rts pc
gn_ok:  clc
        rts pc

; Hex digit in r0 (character) -> r0 (value). C=1 if it is not one.
hexdig: sub #'0, r0
        cmp r0, #9.
        blos hd_ok
        sub #'A-'0-10., r0
        cmp r0, #10.
        blo hd_bad
        cmp r0, #15.
        bhi hd_bad
hd_ok:  clc
        rts pc
hd_bad: sec
        rts pc

; ---------------------------------------------------------------- output
; r1 in octal (6 digits), a space and in hexadecimal (4 digits)
putwrd: jsr pc, putoct
        mov #' , r0
        jsr pc, putc
        jsr pc, puthex
        rts pc

; r1 in octal, 6 digits (r1 is preserved)
putoct: mov r1, -(sp)
        mov r2, -(sp)
        mov r1, r2
        clr r0
        asl r2
        rol r0
        add #'0, r0
        jsr pc, putc
        mov #5, r1
po_d:   clr r0
        asl r2
        rol r0
        asl r2
        rol r0
        asl r2
        rol r0
        add #'0, r0
        jsr pc, putc
        sob r1, po_d
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; r1 in hexadecimal, 4 digits (r1 is preserved)
puthex: mov r1, -(sp)
        mov r2, -(sp)
        mov r1, r2
        mov #4, r1
ph_d:   clr r0
        asl r2
        rol r0
        asl r2
        rol r0
        asl r2
        rol r0
        asl r2
        rol r0
        add #'0, r0
        cmp r0, #'9
        blos ph_p
        add #'A-'9-1, r0
ph_p:   jsr pc, putc
        sob r1, ph_d
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

crlf:   mov #crstr, r0
; Write the zero-terminated string at r0
puts:   mov r1, -(sp)
        mov r0, r1
ps_c:   movb (r1)+, r0
        beq ps_end
        jsr pc, putc
        br  ps_c
ps_end: mov (sp)+, r1
        rts pc

; ---------------------------------------------------------- DL11 console
getc:   tstb @#RCSR
        bpl getc
        movb @#RBUF, r0
        bic #177600, r0
        rts pc

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

; ----------------------------------------------------------------- texts
banner: .byte 15, 12
        .ascii /uPDP-11 monitor/
        .byte 15, 12
        .asciz /E addr [n] | D addr v... | G addr  (octal; 0x = hex)/
prstr:  .byte 15, 12
        .asciz /@ /
qstr:   .asciz / ?/
bsstr:  .byte 10, 40, 10, 0
crstr:  .byte 15, 12, 0
        .even

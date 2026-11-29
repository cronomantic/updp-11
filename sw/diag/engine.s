; engine.s - Engine of the uPDP-11's own diagnostics
;
; See docs/diag.md. It is not assembled on its own: tools/diag.py appends the
; group name (label "grpname", 0-terminated string), the number of cases
; (label "ncases") and the case table (label "cases", terminated by a 0
; word), generated with the ISA model.
;
; Each case (words):
;   n                   words in the slot (1..32)
;   n words             code: copied to SLOT and followed by JMP @#RET
;   R0..R5, PSW         initial state; the case starts with RTI from the top of
;                       the window: it loads the whole PSW (T and high byte 0,
;                       even if the previous case changed them) and leaves the
;                       address of SLOT and the PSW in the last two words of
;                       the window
;   seed                fills the window WIN (32 words): w = seed; then
;                       w = swab(w) + 012345 for each word
;   k, k pairs          window patches: address, value
;   R0..R5, SP, PSW     expected state on reaching RET
;   sum                 of the window: s = rotl(s, 1) + w, starting at 0
;
; All trap vectors point to RET with PSW 340 + code (004: 1, 010: 2, 014: 3,
; 020: 4, 024: 5, 030: 6, 034: 7, 114: 010): a trap reaches RET with its code
; in NZVC and leaves PSW and PC stacked in the window.
;
; At the end: "ok", R0 = 0 and 0 in the display register (177570); HALT.
; On the first failure: the case (from 1), what was got and what was expected
; on the console (octal and hexadecimal), the case number in R0 and in 177570,
; and HALT (memory is left as the case left it, for inspection).

XCSR = 177564
XBUF = 177566
DISP = 177570
PSW  = 177776
SLOT = 3000                     ; case code (32 words + JMP)
RET  = 3100                     ; end of the case
WIN  = 4000                     ; data and stack window (32 words)
WINT = 4100                     ; SP at the start of each case
MSTK = 3000                     ; engine stack (grows downwards)

; ---------------------------------------------------------------- vectors
        . = 4
        .word RET, 341          ; 004: odd address, bus error
        .word RET, 342          ; 010: reserved instruction
        .word RET, 343          ; 014: BPT
        .word RET, 344          ; 020: IOT
        .word RET, 345          ; 024
        .word RET, 346          ; 030: EMT
        .word RET, 347          ; 034: TRAP
        . = 114
        .word RET, 350          ; 114

; ---------------------------------------------------------------- start
        . = 1000
start:  mov #MSTK, sp
        clr @#DISP
        mov #t_diag, r1
        jsr pc, puts
        mov #grpname, r1
        jsr pc, puts
        mov #t_colon, r1
        jsr pc, puts
        mov @#ncases, r1
        jsr pc, putoh
        mov #t_cases, r1
        jsr pc, puts
        mov #cases, @#cp
        clr @#npass

; ---------------------------------------------------------------- one case
loop:   mov @#cp, r4
        mov (r4)+, r3           ; words in the slot
        bne l_go
        jmp done
l_go:   mov #SLOT, r2
l_cp:   mov (r4)+, (r2)+
        sob r3, l_cp
        mov #137, (r2)+         ; JMP @#RET
        mov #RET, (r2)+
        mov #ini, r2            ; R0..R5, PSW, seed
        mov #8., r3
l_in:   mov (r4)+, (r2)+
        sob r3, l_in
        mov @#ini+16, r1        ; window
        mov #WIN, r2
        mov #32., r3
l_w:    mov r1, (r2)+
        swab r1
        add #12345, r1
        sob r3, l_w
        mov (r4)+, r3           ; patches
        beq l_np
l_pt:   mov (r4)+, r2
        mov (r4)+, (r2)
        sob r3, l_pt
l_np:   mov r4, @#cp            ; now points to the expected values
        mov #WINT, sp
        mov @#ini+12, r5
        mov @#ini+10, r4
        mov @#ini+6, r3
        mov @#ini+4, r2
        mov @#ini+2, r1
        mov @#ini, r0
        mov @#ini+14, -(sp)     ; PSW and PC for RTI (at the top of the window)
        mov #SLOT, -(sp)
        rti

; Return from the case (through RET): save the state
back:   mov @#PSW, @#sav+16     ; the PSW, before touching the flags
        mov r0, @#sav
        mov r1, @#sav+2
        mov r2, @#sav+4
        mov r3, @#sav+6
        mov r4, @#sav+10
        mov r5, @#sav+12
        mov sp, @#sav+14
        mov #MSTK, sp
        clr r1                  ; window sum
        mov #WIN, r2
        mov #32., r3
l_s:    asl r1
        adc r1
        add (r2)+, r1
        sob r3, l_s
        mov r1, @#sav+20
        mov @#cp, r4            ; compare the 9 words
        mov #sav, r2
        mov #9., r3
l_c:    cmp (r2)+, (r4)+
        bne fail
        sob r3, l_c
        mov r4, @#cp
        inc @#npass
        jmp loop

; ---------------------------------------------------------------- end
done:   mov #t_ok, r1
        jsr pc, puts
        mov @#npass, r1
        jsr pc, putoh
        mov #t_cases, r1
        jsr pc, puts
        mov #t_crlf, r1
        jsr pc, puts
        clr @#DISP
        clr r0
        halt

; Failure: the case, and got and expected for the 9 words
fail:   mov @#npass, r5
        inc r5                  ; case from 1
        mov r5, @#DISP
        mov #t_fail, r1
        jsr pc, puts
        mov r5, r1
        jsr pc, putoh
        mov #t_at, r1
        jsr pc, puts
        mov @#cp, r1
        jsr pc, putoh
        mov @#cp, r4            ; expected
        mov #sav, r2            ; got
        mov #regnames, r3
        mov #9., @#cnt
f_l:    mov #t_crlf, r1
        jsr pc, puts
        mov r3, r1
        jsr pc, puts
        add #4, r3
        mov #t_got, r1
        jsr pc, puts
        mov (r2), r1
        jsr pc, putoh
        mov #t_exp, r1
        jsr pc, puts
        mov (r4), r1
        jsr pc, putoh
        cmp (r2)+, (r4)+
        beq f_eq
        mov #t_bad, r1
        jsr pc, puts
f_eq:   dec @#cnt
        bne f_l
        mov #t_crlf, r1
        jsr pc, puts
        mov r5, r0
        halt

; ---------------------------------------------------------------- console
; putoh: r1 in octal and hexadecimal, "oooooo (hhhh)". Changes r0 and r1.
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
        asl r1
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
        add #7, r0
ph_2:   jsr pc, putc
        sob r2, ph_1
        mov (sp)+, r2
        rts pc

; puts: 0-terminated string at r1. Changes r0 and r1.
puts:   movb (r1)+, r0
        beq ps_e
        jsr pc, putc
        br  puts
ps_e:   rts pc

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

; ---------------------------------------------------------------- data
cp:     .word 0                 ; current case
npass:  .word 0                 ; cases passed
cnt:    .word 0
ini:    .blkw 8.                ; R0..R5, PSW, seed
sav:    .blkw 9.                ; R0..R5, SP, PSW, sum

regnames: .asciz /R0 /
        .asciz /R1 /
        .asciz /R2 /
        .asciz /R3 /
        .asciz /R4 /
        .asciz /R5 /
        .asciz /SP /
        .asciz /PS /
        .asciz /MEM/
t_diag: .byte 15, 12
        .asciz /diag /
t_colon: .asciz /: /
t_cases: .asciz / cases/
t_ok:   .byte 15, 12
        .asciz /ok: /
t_fail: .byte 15, 12
        .asciz /ERROR in case /
t_at:   .asciz /, expected at /
t_got:  .asciz / got /
t_exp:  .asciz / expected /
t_bad:  .asciz /  <--/
t_crlf: .byte 15, 12, 0
        .even

; The slot and RET: the case comes back here with JMP @#RET
        . = RET
        jmp @#back

; tools/diag.py appends grpname, ncases and cases from here on (at 004200)
        . = 4200

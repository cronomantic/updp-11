; cachetest.s - A test of the board's cache: writes that wait while a line of
; code comes into it (docs/tang20k.md section 3). From the BASIC:
;   RUN "SD:CACHETEST"
;   PRINT EXITCODE                      0: good; else the errors (255: or more)
;
; At random: a line F of code that is not in the cache, with an instruction at
; one of its words (and JMP (R4) after it), which reads or writes a word of a
; line Y that is in it. Nothing else of Y may change. The Tang Nano 20K's first
; cache failed here.
;
; No libsys; on the PC:
;   as11 -o cachetest.o sw/examples/cachetest.s
;   ld11 -o cachetest.px cachetest.o

TURNS   = 10.

        .text
start:  mtps    #340
        mov     #117776, sp
        clr     total
        mov     #TURNS, rounds
        mov     #12345, seed
        mov     #30000, pagey
again:  mov     #20000, code            ; line F: page 1
1$:     clr     kop                     ; every instruction, place and word
2$:     clr     kp
3$:     clr     kw
4$:     jsr     pc, one
        add     #2, kw
        cmp     kw, #20
        blo     4$
        add     #2, kp
        cmp     kp, #16
        blo     3$
        add     #2, kop
        cmp     kop, #10
        blo     2$
        add     #20, code
        cmp     code, #27760
        blo     1$
        mov     #110000, r0             ; line Y: from 030000 or from 060000
        sub     pagey, r0
        mov     r0, pagey
        dec     rounds
        bne     again
        mov     total, r0
        cmp     r0, #255.
        blos    5$
        mov     #255., r0
5$:     mov     #504, r1                ; back to the BASIC
        jmp     @#400

one:    add     #1160, line             ; line Y: the next one
        mov     line, r3
        bic     #170017, r3
        add     pagey, r3
        mov     r3, r2
        mov     seed, r0                ; its words: X, at random; F's: their complement
        mul     #20077., r0
        add     #12345., r1
        mov     r1, seed
        mov     r1, r5
        mov     #8., r1
1$:     mov     r5, (r3)+
        sob     r1, 1$
        mov     r2, r3
        mov     r5, r2
        com     r2
        mov     code, r0                ; lines F and F+1
        mov     #16., r1
2$:     mov     r2, (r0)+
        sob     r1, 2$
        mov     code, r2
        mov     r2, r0
        add     kp, r2
        mov     kop, r1
        mov     ops(r1), (r2)
        mov     #114, 2(r2)             ; JMP (R4)
        tst     100000(r0)              ; out of the cache (32 KB on)
        tst     100020(r0)
        mov     r3, r0
        add     kw, r3
        mov     #back, r4
        mov     #8., r1
        jmp     (r2)
back:
3$:     cmp     (r0)+, r5
        beq     4$
        inc     total
        bne     4$
        dec     total
4$:     sob     r1, 3$
        rts     pc

ops:    mov     r5, (r3)                ; (they leave Y as it was)
        tst     (r3)
        movb    r5, (r3)
        bis     r5, (r3)

        .data
code:   .word   0
line:   .word   0
pagey:  .word   0
kop:    .word   0
kp:     .word   0
kw:     .word   0
seed:   .word   0
rounds: .word   0
total:  .word   0
        .end    start

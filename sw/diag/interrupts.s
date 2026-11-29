; interrupts.s - Interrupt diagnostic for the uPDP-11 (in the SoC)
;
; See docs/diag.md. Uses the KW11-L line clock (177546, vector 100, BR6) and
; the DL11 console transmitter (177564, vector 064, BR4). Each test writes a
; line; on the first one that fails: its number in R0 and in the display
; register (177570) and HALT. All passed: R0 = 0 and HALT.
;
;   1  the clock ticks (MONITOR)
;   2  priority 7 and 6: the clock (BR6) does not interrupt
;   3  priority 5: it interrupts; stacked PSW, vector PSW, RTI restores the priority
;   4  WAIT wakes up with the interrupt and stacks the next address
;   5  console (BR4): no interrupt at priority 4, interrupt at 3
;   6  clock and console pending at once: the clock (BR6) first, then the console
;   7  RESET clears the IE bits: no more interrupts
;   8  RTI restores the condition codes
;   9  SPL changes the priority
;   10 no unexpected traps or interrupts (vectors 004, 010, 060)

LKS  = 177546
RCSR = 177560
XCSR = 177564
XBUF = 177566
DISP = 177570
PSW  = 177776

        . = 4
        .word bad, 340, bad, 340        ; 004, 010
        . = 60
        .word bad, 340                  ; 060: receiver (not used)
        .word ttint, 340                ; 064: transmitter
        . = 100
        .word clkint, 340               ; 100: line clock

        . = 1000
start:  mov #1000, sp
        mtps #340
        clr @#LKS
        clr @#XCSR
        clr @#DISP
        clr @#nbad
        mov #t_ini, r1
        jsr pc, puts

; 1: ticks
        mov #1, @#test
        jsr pc, tick
        bcc .+6
        jmp @#fail

; 2: priority 7 and 6 mask the clock
        inc @#test
        jsr pc, clear
        mov #100, @#LKS         ; IE
        jsr pc, tick
        bcc .+6
        jmp @#fail
        mtps #300               ; priority 6
        jsr pc, tick
        bcc .+6
        jmp @#fail
        tst @#nclk
        beq .+6
        jmp @#fail

; 3: priority 5: it is taken (it was pending)
        inc @#test
        mtps #241               ; priority 5, C = 1: the pending request is taken
        jsr pc, nops            ; at most 5 instructions later (isa.md §6.3)
        mfps r4                 ; after RTI: priority 5 again and C = 1
        cmp @#nclk, #1
        beq .+6
        jmp @#fail
        cmp @#c_old, #241       ; stacked PSW
        beq .+6
        jmp @#fail
        cmp @#c_new, #340       ; vector PSW
        beq .+6
        jmp @#fail
        bic #177400, r4
        cmp r4, #241
        beq .+6
        jmp @#fail

; 4: WAIT
        inc @#test
        jsr pc, clear
        mtps #0
        mov #100, @#LKS
        wait
w_next: tst @#nclk
        bne .+6
        jmp @#fail
        cmp @#c_pc, #w_next     ; stacked PC: the instruction after WAIT
        beq .+6
        jmp @#fail
        mtps #340

; 5: console, BR4
        inc @#test
        jsr pc, txwait
        jsr pc, clear
        mtps #200               ; priority 4
        bis #100, @#XCSR        ; IE with READY: requests an interrupt
        mov #100, r2
t5_d:   sob r2, t5_d
        tst @#ntt
        beq .+6
        jmp @#fail
        mtps #140               ; priority 3
        jsr pc, nops
        cmp @#ntt, #1
        beq .+6
        jmp @#fail
        mtps #340

; 6: clock and console pending: the clock first
        inc @#test
        jsr pc, txwait
        jsr pc, clear
        mov #100, @#LKS
        jsr pc, tick            ; the clock is left pending
        bcc .+6
        jmp @#fail
        bis #100, @#XCSR        ; and the console too
        mtps #0
        mov #1000, r2
t6_w:   cmp @#nlog, #2
        bhis t6_ok
        sob r2, t6_w
        jmp @#fail
t6_ok:  mtps #340
        cmpb @#log, #'C
        beq .+6
        jmp @#fail
        cmpb @#log+1, #'T
        beq .+6
        jmp @#fail

; 7: RESET clears the IE bits
        inc @#test
        jsr pc, txwait
        jsr pc, clear
        mov #100, @#LKS
        bis #100, @#XCSR
        reset
        mtps #0
        jsr pc, tick            ; (RESET also clears MONITOR and the counter)
        bcc .+6
        jmp @#fail
        jsr pc, tick
        bcc .+6
        jmp @#fail
        mtps #340
        tst @#nclk
        beq .+6
        jmp @#fail
        tst @#ntt
        beq .+6
        jmp @#fail

; 8: RTI restores NZVC (and the priority)
        inc @#test
        mov #213, -(sp)         ; priority 4, N = 1, V = 1, C = 1
        mov #t8, -(sp)
        rti
t8:     mfps r0
        bic #177400, r0
        cmp r0, #213
        beq .+6
        jmp @#fail
        mtps #340

; 9: SPL
        inc @#test
        spl 5
        mfps r0
        bic #177437, r0
        cmp r0, #240
        beq .+6
        jmp @#fail
        spl 0
        mfps r0
        bic #177437, r0
        beq .+6
        jmp @#fail
        mtps #340

; 10: nothing unexpected
        inc @#test
        tst @#nbad
        beq .+6
        jmp @#fail

; All passed
        mov #t_ok, r1
        jsr pc, puts
        clr @#DISP
        clr r0
        halt

; Failure: test number
fail:   mtps #340
        clr @#LKS
        clr @#XCSR
        mov #t_fail, r1
        jsr pc, puts
        mov @#test, r1
        jsr pc, putoh
        mov r4, -(sp)           ; values: clocks, consoles, stacked PSW, vector PSW, stacked PC, R4
        mov #nclk, r2
        mov #t_vals, r3
        mov #6, r4
f_v:    mov r3, r1
        jsr pc, puts
        add #6, r3
        cmp r4, #1
        bne f_m
        mov (sp), r1            ; R4
        br  f_p
f_m:    mov (r2)+, r1
        cmp r2, #nbad+2
        bne f_p
        mov (r2)+, r1           ; (skips nbad)
f_p:    jsr pc, putoh
        sob r4, f_v
        tst (sp)+
        mov #t_crlf, r1
        jsr pc, puts
        mov @#test, r0
        mov r0, @#DISP
        halt

; ---------------------------------------------------------------- routines
; tick: waits for a clock tick (MONITOR). C = 1 if it does not come (~0.2 s at 31 MHz)
tick:   bic #200, @#LKS         ; clears MONITOR (IE stays)
        mov #20., r3
tk_o:   clr r2
tk_i:   bit #200, @#LKS
        bne tk_ok
        sob r2, tk_i
        sob r3, tk_o
        sec
        rts pc
tk_ok:  clc
        rts pc

; nops: 8 instructions that leave the flags alone (interrupt latency is at
; most 5 instructions: docs/isa.md §6.3)
nops:   nop
        nop
        nop
        nop
        nop
        nop
        rts pc

; clear: counters and order log to zero
clear:  clr @#nclk
        clr @#ntt
        clr @#nlog
        clr @#log
        rts pc

; txwait: waits for the console to finish sending
txwait: tstb @#XCSR
        bpl txwait
        rts pc

; Clock: counts, saves the PSWs and the stacked PC, logs "C" and clears IE
clkint: mfps @#c_new
        mov 2(sp), @#c_old
        mov (sp), @#c_pc
        inc @#nclk
        clr @#LKS
        mov r0, -(sp)
        mov #'C, r0
        jsr pc, logc
        mov (sp)+, r0
        rti

; Console: counts, logs "T" and clears IE
ttint:  inc @#ntt
        bic #100, @#XCSR
        mov r0, -(sp)
        mov #'T, r0
        jsr pc, logc
        mov (sp)+, r0
        rti

; Unexpected trap or interrupt
bad:    inc @#nbad
        rti

logc:   mov r1, -(sp)
        mov @#nlog, r1
        cmp r1, #8.
        bhis lg_e
        movb r0, log(r1)
        inc @#nlog
lg_e:   mov (sp)+, r1
        rts pc

; putoh, putoct, puthex, puts, putc: as in engine.s
putoh:  mov r1, -(sp)
        jsr pc, putoct
        mov #40, r0
        jsr pc, putc
        mov #50, r0
        jsr pc, putc
        mov (sp)+, r1
        jsr pc, puthex
        mov #51, r0
        jsr pc, putc
        rts pc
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
test:   .word 0
nclk:   .word 0
ntt:    .word 0
nbad:   .word 0
c_old:  .word 0
c_new:  .word 0
c_pc:   .word 0
nlog:   .word 0
log:    .blkw 4
t_ini:  .byte 15, 12
        .asciz /diag interrupts: 10 tests/
t_ok:   .byte 15, 12
        .asciz /ok: 10 tests/
t_fail: .byte 15, 12
        .asciz /ERROR in test /
t_vals: .asciz /  nc=/
        .asciz /  nt=/
        .asciz /  po=/
        .asciz /  pn=/
        .asciz /  pc=/
        .asciz /  r4=/
t_crlf: .byte 15, 12, 0
        .even

        .end start

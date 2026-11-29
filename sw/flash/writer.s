; writer.s - Drives the Xyloni configuration flash from RAM
;
; Loaded by tools/flash.py with the debugger: it sets the parameters (p_op ...),
; the buffer, PC = start, and lets it run until the HALT. Result in R0:
;   0 good, 1 unknown operation, 3 verification failed (R1: address of the
;   first differing byte in the buffer)
; Operations (p_op):
;   1  JEDEC ID: R1 = manufacturer, R2 = type (high byte) and capacity (low)
;   2  erase the 4 KB sectors from the address (4 KB aligned) until p_len bytes
;      are covered, program the buffer in 256-byte pages and verify it
;   3  read p_len bytes into the buffer
;   4  raw command: with CS active, send the p_len bytes of the buffer and leave
;      the received ones in it (to try out single commands)
; It starts by waking the flash up (ABh). The flash is on CS1 of the SPI
; (docs/soc.md §8.9). 24-bit addresses: p_ahi (bits 23-16) and p_alo (15-0).
; p_len from 1 to 65535 bytes.

        .include "updp11_soc.mac"

FL_CS = 1000                    ; CS1 in the SPI CSR

        . = 1000
start: mov #stack, sp
        clr @#SPI0_DIV          ; SCK = clock / 2
        jsr pc, sel             ; AB: wake it from deep power-down
        mov #253, r0
        jsr pc, flx
        jsr pc, desel
        mov #200, r1
in_dp:  sob r1, in_dp           ; tRES1: 3 us
        mov p_op, r0
        cmp r0, #1
        beq op_id
        cmp r0, #2
        beq op_pg
        cmp r0, #3
        bne in_4
        jmp op_rd
in_4:   cmp r0, #4
        beq op_raw
        mov #1, r0
        halt

; ----------------------------------------------------------- raw command
op_raw: mov p_buf, r5
        mov p_len, r4
        jsr pc, sel
raw_b:  movb (r5), r0
        jsr pc, flx
        movb r0, (r5)+
        sob r4, raw_b
        jsr pc, desel
        clr r0
        halt

; ---------------------------------------------------------------- JEDEC ID
op_id:  jsr pc, sel
        mov #237, r0            ; 9F
        jsr pc, flx
        clr r0
        jsr pc, flx
        mov r0, r1
        clr r0
        jsr pc, flx
        mov r0, r2
        swab r2
        clr r0
        jsr pc, flx
        bis r0, r2
        jsr pc, desel
        clr r0
        halt

; ------------------------------------------------- erase, program, verify
op_pg:  mov p_ahi, r2
        mov p_alo, r3
        mov p_len, r1
pg_e:   jsr pc, wren
        mov #40, r0             ; 20: erase 4 KB
        jsr pc, cmdadr
        jsr pc, desel
        jsr pc, fl_wait
        add #10000, r3
        adc r2
        cmp r1, #10000
        blos pg_p0
        sub #10000, r1
        br  pg_e

pg_p0:  mov p_ahi, r2
        mov p_alo, r3
        mov p_buf, r5
        mov p_len, r4
pg_p:   tst r4
        beq pg_v0
        jsr pc, wren
        mov #2, r0              ; 02: program a page
        jsr pc, cmdadr
        mov r3, r1              ; bytes up to the end of the page ...
        bic #177400, r1
        neg r1
        add #400, r1
        cmp r1, r4              ; ... or of the data
        blos pg_n
        mov r4, r1
pg_n:   sub r1, r4
        add r1, r3
        adc r2
pg_pb:  movb (r5)+, r0
        jsr pc, flx
        sob r1, pg_pb
        jsr pc, desel
        jsr pc, fl_wait
        br  pg_p

pg_v0:  mov p_ahi, r2
        mov p_alo, r3
        mov p_buf, r5
        mov p_len, r4
        mov #3, r0              ; 03: read
        jsr pc, cmdadr
pg_v:   clr r0
        jsr pc, flx
        cmpb r0, (r5)+
        bne pg_bad
        sob r4, pg_v
        jsr pc, desel
        clr r0
        halt
pg_bad: jsr pc, desel
        dec r5
        mov r5, r1
        mov #3, r0
        halt

; ------------------------------------------------------------------ read
op_rd:  mov p_ahi, r2
        mov p_alo, r3
        mov p_buf, r5
        mov p_len, r4
        mov #3, r0
        jsr pc, cmdadr
rd_b:   clr r0
        jsr pc, flx
        movb r0, (r5)+
        sob r4, rd_b
        jsr pc, desel
        clr r0
        halt

; ------------------------------------------------------------- the flash
sel:    mov #FL_CS, @#SPI0_CSR
        rts pc

desel:  clr @#SPI0_CSR
        rts pc

; Select the flash and send command r0 with the address r2 (23-16), r3 (15-0)
cmdadr: jsr pc, sel
        jsr pc, flx
        mov r2, r0
        jsr pc, flx
        mov r3, r0
        swab r0
        jsr pc, flx
        mov r3, r0
        jsr pc, flx
        rts pc

; 06: write enable
wren:   jsr pc, sel
        mov #6, r0
        jsr pc, flx
        jsr pc, desel
        rts pc

; 05: wait for BUSY (bit 0 of the status) to clear
fl_wait: jsr pc, sel
        mov #5, r0
        jsr pc, flx
wt_b:   clr r0
        jsr pc, flx
        bit #1, r0
        bne wt_b
        jsr pc, desel
        rts pc

; Transfer the low byte of r0; r0 = byte received
flx:    mov r0, @#SPI0_DATA
fx_w:   tstb @#SPI0_CSR
        bpl fx_w
        mov @#SPI0_DATA, r0
        rts pc

; ------------------------------------------------------------ parameters
p_op:   .word 0
p_ahi:  .word 0
p_alo:  .word 0
p_len:  .word 0
p_buf:  .word 0
        .blkw 40
stack:
        .end start

; audio_soc.s - The sound by samples in the whole SoC (test "audio_soc")
;
; Goes in the ROM of sim/socs/audio_soc.toml. Writes "ok" or "bad N" (N = test)
; on the console and HALTs. The bench logs every output sample that is not
; silence (audio_soc.txt); run.py compares them with what these samples make.
;
;   1  16 samples into the VRAM at (0, 1000) (byte 3720000 = 0x1F4000) by the
;      GPU's WRITE, FENCE
;   2  voice 0 on them: 48 kHz, left volume 255, right 128, ONE, its flag
;      interrupting: two interrupts (it starts, it ends), its ON bit back to 0,
;      the flags cleared by the handler
;   3  16 other samples at the same place, and the voice again on 12-14 (the
;      word it kept from the first time) at 3/4 of the rate: it has to play the
;      new ones, not the kept word, interpolated (4 output samples)
;   4  POS of voice 0 and ADRH read back; no unexpected traps or interrupts

        .include "updp11_soc.mac"

nbad    = 2000
nirq    = 2002
fn      = 2004                          ; the last FENCE label

        . = 174000
start:  mov #1000, sp
        mov #4, r0                      ; vectors 004-374: unexpected
v1:     mov #bad, (r0)+
        mov #340, (r0)+
        cmp r0, #400
        blo v1
        mov #aint, @#VEC_AUDIO
        clr @#nbad
        clr @#nirq
        clr @#fn
        clr r5

; ---- 1 the samples
        inc r5
        mov #s1, r2
        jsr pc, load
        mov #1, r1
        jsr pc, fwait

; ---- 2 voice 0, with its interrupts
        inc r5
        mov #40000, r3
        mov #16., r4
        mov #AUDIO_R48, r1
        jsr pc, play
        cmp @#nirq, #2
        beq .+6
        jmp fail
        tst @#AUDIO_CSR
        beq .+6
        jmp fail

; ---- 3 new samples at the same place
        inc r5
        mov #s2, r2
        jsr pc, load
        mov #2, r1
        jsr pc, fwait
        clr @#nirq
        mov #40014, r3                  ; samples 12-14
        mov #3, r4
        mov #6000, r1                   ; 0x0C00: 3/4
        jsr pc, play
        cmp @#nirq, #2
        beq .+6
        jmp fail

; ---- 4 read back
        inc r5
        cmp @#AUDIO_ADRH, #37
        beq .+6
        jmp fail
        cmp @#AUDIO_RATE, #6000
        beq .+6
        jmp fail
        tst @#nbad
        beq .+6
        jmp fail

        mov #msgok, r1
        jsr pc, puts
        clr r0
        halt

; 16 samples (8 words at R2) to (0, 1000) of the VRAM; FENCE R1 (in R1: 1, then 2)
load:   mov #GPU_CMD, r0
        mov #7, (r0)                    ; WRITE 16 x 1 at (0, 1000)
        clr (r0)
        mov #1000., (r0)
        mov #16., (r0)
        mov #1, (r0)
        mov #8., r3
1$:     mov (r2)+, (r0)
        sob r3, 1$
        mov #14, (r0)                   ; FENCE
        inc @#fn
        mov @#fn, (r0)
        rts pc

; Voice 0 on (0, 1000) + R3 - 40000, R4 samples, RATE R1, ONE, interrupting; wait for
; it to end
play:   clr @#AUDIO_VSEL
        mov r3, @#AUDIO_ADRL            ; 3720000: 0x1F4000
        mov #37, @#AUDIO_ADRH
        mov r4, @#AUDIO_LENL
        clr @#AUDIO_LENH
        mov r1, @#AUDIO_RATE
        mov #100377, @#AUDIO_VOL        ; left 255, right 128
        mov #AUDIO_ONE, @#AUDIO_CTL
        mov #1, @#AUDIO_IE
        mtps #0
        mov #1, @#AUDIO_ON
        mov #60000., r2                 ; (16 samples: 16800 cycles)
1$:     bit #1, @#AUDIO_ON
        beq 2$
        sob r2, 1$
        jmp fail
2$:     mov #200., r2                   ; (its last interrupt)
3$:     sob r2, 3$
        mtps #340
        tst @#AUDIO_POS                 ; (stopped at the end: 0)
        beq .+6
        jmp fail
        rts pc

; The interrupt: count it, clear the flags
aint:   inc @#nirq
        mov #377, @#AUDIO_CSR
        rti

fail:   mov #msgbad, r1
        jsr pc, puts
        mov r5, r0
        add #60, r0
        jsr pc, putc
        mov r5, r0
        halt

; Wait for FENCE = R1 (for a while: then fail)
fwait:  mov #60000., r2
1$:     cmp @#GPU_FENCE, r1
        beq 2$
        sob r2, 1$
        jmp fail
2$:     rts pc

putc:   tstb @#XCSR
        bpl putc
        movb r0, @#XBUF
        rts pc

puts:   movb (r1)+, r0
        beq pu1
        jsr pc, putc
        br puts
pu1:    rts pc

bad:    inc @#nbad
        rti

; The samples, two a word (low byte first): none 0 (the bench logs what is not silence)
s1:     .word 010001, 030040, 050060, 077170, 160220, 140200, 120300, 100360
s2:     .word 004003, 177001, 001177, 100200, 012345, 054321, 107070, 020202

msgok:  .asciz /ok/
msgbad: .asciz /bad /
        .even

        .end start

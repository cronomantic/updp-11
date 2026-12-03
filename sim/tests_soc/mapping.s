; mapping.s - Test of the mapping registers (updp11_map)
;
; Goes in the ROM of the test SoCs sim/socs/mapping.toml (test "mapping": 18
; bits, the serial SRAM), sim/socs/mapping22.toml (test "mapping22": 22 bits,
; the PSRAM) and sim/socs/mapping23.toml (test "mapping23": 23 bits with MAPX0-7,
; the two PSRAM dies) and uses their generated map (updp11_soc.mac: MAP_IO, the
; I/O frame, MAP_NFR, the RAM frames, and with 23 bits MAPX0-7).
; Writes "ok" or "bad N" (N = test) on the console and HALTs.
;
;   1  KISAR: written and read back; bits 6-0 read as 0, and every frame bit
;      is kept (all ones: the I/O frame); MAPX0-7: bit 0 kept, the others read as 0
;   2  SR0: bit 0 is written and read back
;   3  identity mapping (page 7 to the I/O page): RAM stays the same
;   4  page 1 walks frames 7 to MAP_NFR - 1 (from 56 KB to the I/O page: 248
;      KB with 18 bits, 4088 KB with 22, 8184 KB with 23): each one keeps its
;      own data; frame 1 is not touched
;   5  two pages on the same frame see the same data
;   6  without mapping, page 1 goes back to frame 1
;   7  RESET turns mapping off
;   8  no unexpected traps or interrupts
;   9  with the PSRAM: the calibration registers (PS_D0A...) say every die
;      calibrated well (and a second die's words read 0 with one die)
;  10  with 23 bits and the RAM short of the I/O page (sram_top: the Tang Nano
;      20K, whose top 2 MB are the GPU's): the first and the last frame past
;      the RAM give a bus error (trap to 4), reading and writing
;  11  with 23 bits: page 7 is the I/O page with KISAR7 177600 and MAPX7 at 0
;      (as on a KT11) or 1 (the last frame); on page 1, KISAR 177600 with MAPX 0
;      is RAM (the frame below 4 MB), with MAPX 1 the I/O page

        .include "updp11_soc.mac"

MARK    = 052525
nbad    = 2000

        . = 174000
start:  mov #1000, sp
        mov #4, r0                      ; vectors 004-374: unexpected
v1:     mov #bad, (r0)+
        mov #340, (r0)+
        cmp r0, #400
        blo v1
        clr @#nbad
        clr r5                          ; current test

; ---- 1 KISAR
        inc r5
        mov #KISAR0, r0
        clr r1                          ; frame = page: identity
k1:     mov r1, (r0)+
        add #200, r1
        cmp r0, #KISAR7
        blo k1
        mov #MAP_IO, @#KISAR7
        mov #1234, @#KISAR6             ; bits 6-0 do not count
        cmp @#KISAR6, #1200
        beq .+6
        jmp fail
        mov #177777, @#KISAR6           ; every frame bit: the I/O frame
        cmp @#KISAR6, #MAP_IO
        beq .+6
        jmp fail
        mov #1400, @#KISAR6             ; identity again
        cmp @#KISAR1, #200
        beq .+6
        jmp fail
        cmp @#KISAR7, #MAP_IO
        beq .+6
        jmp fail
        .if df MAPX
        mov #177777, @#MAPX0            ; one bit each (23 bits)
        mov #177776, @#MAPX7
        cmp @#MAPX0, #1
        beq .+6
        jmp fail
        tst @#MAPX7
        beq .+6
        jmp fail
        mov #MAPX0, r0                  ; all 0: below 4 MB, page 7 on the I/O page
k2:     clr (r0)+
        cmp r0, #MAPX7+2
        blo k2
        .endc

; ---- 2 SR0
        inc r5
        tst @#SR0
        beq .+6
        jmp fail
        mov #MARK, @#3000               ; for test 3
        mov #MARK, @#20000              ; frame 1 (for tests 4 and 6)
        mov #MAP_EN, @#SR0
        cmp @#SR0, #MAP_EN
        beq .+6
        jmp fail

; ---- 3 identity
        inc r5
        cmp @#3000, #MARK
        beq .+6
        jmp fail
        cmp @#20000, #MARK
        beq .+6
        jmp fail

; ---- 4 frames 7 to MAP_NFR - 1 through page 1
        inc r5
        mov #7, r1                      ; frame
m1:
        jsr pc, kis1
        mov r1, r3
        mul #3, r3                      ; odd register: the low part
        inc r3                          ; frame * 3 + 1
        mov r3, @#20000                 ; start and end of the frame
        mov r3, @#37776
        inc r1
        cmp r1, #MAP_NFR
        blo m1
        mov #7, r1
m2:
        jsr pc, kis1
        mov r1, r3
        mul #3, r3
        inc r3
        cmp @#20000, r3
        beq .+6
        jmp fail
        cmp @#37776, r3
        beq .+6
        jmp fail
        inc r1
        cmp r1, #MAP_NFR
        blo m2
        mov #1, r1                      ; identity
        jsr pc, kis1
        cmp @#20000, #MARK
        beq .+6
        jmp fail

; ---- 5 two pages, one frame
        inc r5
        mov #5000, @#KISAR1             ; frame 24 (20.)
        mov #5000, @#KISAR2
        mov #123456, @#40100
        cmp @#20100, #123456
        beq .+6
        jmp fail
        mov #400, @#KISAR2

; ---- 6 without mapping
        inc r5
        mov #6000, @#KISAR1             ; frame 30 (24.): does not count without mapping
        clr @#SR0
        cmp @#20000, #MARK
        beq .+6
        jmp fail
        mov #MAP_EN, @#SR0              ; with mapping, frame 30 (24.)
        cmp @#20000, #111               ; 24. * 3 + 1
        beq .+6
        jmp fail

; ---- 7 RESET
        inc r5
        reset
        tst @#SR0
        beq .+6
        jmp fail

; ---- 8 nothing unexpected
        inc r5
        tst @#nbad
        beq .+6
        jmp fail

; ---- 9 the PSRAM's calibration
        inc r5
        .if df PS_D0A
        mov #PS_D0A, r0
        jsr pc, psok
        .if df MAPX
        mov #PS_D1A, r0                 ; two dies
        jsr pc, psok
        .iff
        tst @#PS_D1A                    ; one: nothing there
        beq .+6
        jmp fail
        tst @#PS_D1B
        beq .+6
        jmp fail
        .endc
        .endc

; ---- 10 past the RAM: a bus error
        inc r5
        .if df MAPX
        .if ne MAP_NFR-1777
        mov #tr4, @#4                   ; the traps are expected now
        mov #MAP_EN, @#SR0              ; (test 7 turned mapping off)
        mov #MAP_NFR, r1                ; the first frame past the RAM
        jsr pc, gap
        mov #1776, r1                   ; the last one, below the I/O frame
        jsr pc, gap
        mov #bad, @#4
        mov #1, r1                      ; identity
        jsr pc, kis1
        cmp @#20000, #MARK              ; (and the RAM is still there)
        beq .+6
        jmp fail
        clr @#SR0
        .endc
        .endc

; ---- 11 KISAR 177600: page 7, the I/O page; page 1, RAM with MAPX 0
        .if df MAPX
        inc r5
        mov #MAP_EN, @#SR0
        mov #1, @#MAPX7                 ; page 7 on the last frame: still the I/O
        tst @#nbad                      ; (and this code, in the ROM, still runs)
        clr @#MAPX7
        mov #777, r1                    ; page 1: KISAR 177600, MAPX 0: RAM
        jsr pc, kis1
        mov #MARK, @#KISAR0-140000      ; (where KISAR0 would be on the I/O page)
        cmp @#KISAR0, #0                ; KISAR0 untouched
        beq .+6
        jmp fail
        cmp @#KISAR0-140000, #MARK
        beq .+6
        jmp fail
        mov #1777, r1                   ; KISAR 177600, MAPX 1: the last frame, the I/O
        jsr pc, kis1
        cmp @#KISAR0-140000, @#KISAR0
        beq .+6
        jmp fail
        mov #1, r1                      ; identity
        jsr pc, kis1
        cmp @#20000, #MARK
        beq .+6
        jmp fail
        clr @#SR0
        .endc

        mov #msgok, r1
        jsr pc, puts
        clr r0
        halt

fail:   mov #msgbad, r1
        jsr pc, puts
        mov r5, r0
        add #60, r0
        jsr pc, putc
        mov r5, r0
        halt

; The die whose words are at R0 calibrated well: A good, RWDS and DQ seen; B
; every step, 16 words
        .if df PS_D0A
psok:   mov (r0)+, r1
        bic #177777-<PS_GOOD!PS_RWDS!PS_DQ>, r1
        cmp r1, #PS_GOOD!PS_RWDS!PS_DQ
        bne 1$
        mov (r0), r1
        bic #177777-<PS_DONE!17400>, r1 ; (bits 12-8: the words)
        cmp r1, #PS_DONE!10000
        bne 1$
        rts pc
1$:     jmp fail
        .endc

; Page 1 on frame R1, which is not RAM: a read and a write each trap to 4 once
        .if df MAPX
gap:    jsr pc, kis1
        clr r4
        tst @#20000
        cmp r4, #1
        bne 1$
        mov #MARK, @#37776
        cmp r4, #2
        bne 1$
        rts pc
1$:     jmp fail
tr4:    inc r4
        rti
        .endc

; Page 1 on frame R1 (KISAR1 = frame x 200; with MAPX, the bits from 9 up in MAPX1)
kis1:   mov r1, r2
        ash #7, r2
        mov r2, @#KISAR1
        .if df MAPX
        mov r1, r2
        ash #-9., r2
        mov r2, @#MAPX1
        .endc
        rts pc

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

msgok:  .asciz /ok/
msgbad: .asciz /bad /
        .even

        .end start

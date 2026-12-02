; gpu_dma.s - The GPU's DMA in the whole SoC: coherent with the cache (test "gpu_dma")
;
; Goes in the ROM of sim/socs/gpu_dma.toml. Writes "ok" or "bad N" (N = test)
; on the console and HALTs.
;
;   1  mapping on (page 2 on frame 100, page 3 on frame 200, the others on
;      themselves, page 7 on the I/O page: the DMA's physical addresses are not
;      the CPU's); 256 bytes of a pattern at 40000 (physical 3100000),
;      written by the CPU: dirty in the write-back cache, not yet in the SDRAM;
;      the 256 bytes at 50000 (3110000) read, so that they are in the cache
;   2  DMAIN 16 x 16 from 40000 to the VRAM at (100, 50), DMAOUT of it to 50000,
;      FENCE: the DMA has to read the cache's dirty lines and write over the
;      cached ones at 50000
;   3  the CPU reads 50000: the pattern (not the old data in its cache)
;   4  odd addresses and width: DMAIN of 7 x 3 from 40001 to (200, 60), DMAOUT
;      to 60001; the 21 bytes match and the bytes around (60000, 60026) keep
;      what the CPU wrote there (the byte selects)
;   5  a DMA past the RAM (physical 6 MB, the GPU's 2 MB: a bus error for the
;      DMA) does not hang: the FENCE after it comes
;   6  no unexpected traps or interrupts

        .include "updp11_soc.mac"

nbad    = 2000

        . = 174000
start:  mov #1000, sp
        mov #4, r0                      ; vectors 004-374: unexpected
v1:     mov #bad, (r0)+
        mov #340, (r0)+
        cmp r0, #400
        blo v1
        clr @#nbad
        clr r5

; ---- 1 mapping, the pattern, the stale lines
        inc r5
        mov #KISAR0, r0
        clr r1
k1:     mov r1, (r0)+
        add #200, r1
        cmp r0, #KISAR7
        blo k1
        mov #MAP_IO, @#KISAR7
        mov #31000, @#KISAR2            ; frame 100. (physical 3100000)
        mov #62000, @#KISAR3            ; frame 200. (physical 6200000)
        mov #MAP_XIO, @#MAPX
        mov #MAP_EN, @#SR0
        mov #40000, r0
        mov #128., r1
        mov #12345, r2
p1:     mov r2, (r0)+
        add #3517, r2
        sob r1, p1
        mov #50000, r0                  ; old data at 50000, in the cache
        mov #128., r1
p2:     mov #-1, (r0)+
        sob r1, p2
        mov #50000, r0
        mov #128., r1
p3:     tst (r0)+
        sob r1, p3
        mov #60000, r0                  ; around 60001: 377
        mov #20., r1
p4:     mov #-1, (r0)+
        sob r1, p4

; ---- 2 DMAIN, DMAOUT, FENCE
        inc r5
        mov #GPU_CMD, r0
        mov #10, (r0)                   ; DMAIN from 3100000 (40000)
        mov #100000, (r0)
        mov #14, (r0)
        mov #100., (r0)
        mov #50., (r0)
        mov #16., (r0)
        mov #16., (r0)
        mov #11, (r0)                   ; DMAOUT to 3110000 (50000)
        mov #110000, (r0)
        mov #14, (r0)
        mov #100., (r0)
        mov #50., (r0)
        mov #16., (r0)
        mov #16., (r0)
        mov #14, (r0)                   ; FENCE 1
        mov #1, (r0)
        mov #1, r1
        jsr pc, fwait

; ---- 3 the CPU sees what the DMA wrote
        inc r5
        mov #40000, r0
        mov #50000, r1
        mov #128., r2
c3:     cmp (r0)+, (r1)+
        beq .+6
        jmp fail
        sob r2, c3

; ---- 4 odd
        inc r5
        mov #GPU_CMD, r0
        mov #10, (r0)                   ; DMAIN 7 x 3 from 40001 (3100001) to (200, 60)
        mov #100001, (r0)
        mov #14, (r0)
        mov #200., (r0)
        mov #60., (r0)
        mov #7, (r0)
        mov #3, (r0)
        mov #11, (r0)                   ; DMAOUT (200, 60) 7 x 3 to 60001 (6200001)
        mov #1, (r0)
        mov #31, (r0)
        mov #200., (r0)
        mov #60., (r0)
        mov #7, (r0)
        mov #3, (r0)
        mov #14, (r0)                   ; FENCE 2
        mov #2, (r0)
        mov #2, r1
        jsr pc, fwait
        mov #40001, r0
        mov #60001, r1
        mov #21., r2
c4:     cmpb (r0)+, (r1)+
        beq .+6
        jmp fail
        sob r2, c4
        cmpb @#60000, #377
        beq .+6
        jmp fail
        cmpb @#60026, #377
        beq .+6
        jmp fail

; ---- 5 past the RAM
        inc r5
        mov #GPU_CMD, r0
        mov #10, (r0)                   ; DMAIN 4 x 2 from physical 6 MB (30000000)
        clr (r0)
        mov #140, (r0)
        mov #300., (r0)
        mov #60., (r0)
        mov #4, (r0)
        mov #2, (r0)
        mov #14, (r0)                   ; FENCE 3
        mov #3, (r0)
        mov #3, r1
        jsr pc, fwait

; ---- 6 nothing unexpected
        inc r5
        tst @#nbad
        beq .+6
        jmp fail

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

msgok:  .asciz /ok/
msgbad: .asciz /bad /
        .even

        .end start

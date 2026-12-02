; gpu_feed.s - Feeds the GPU a command stream from the RAM (test "emu_gpu")
;
; In the ROM of the Tang Nano 20K's machine, in the emulator: the word at 17776
; is the number of words, which follow from 20000 (the emulator loads them
; with --load); they all go to CMD, then it waits for the GPU to be idle and
; HALTs.

        .include "updp11_soc.mac"

        . = 174000
start:  mov #1000, sp
        mov @#17776, r1
        mov #20000, r0
1$:     mov (r0)+, @#GPU_CMD
        sob r1, 1$
2$:     bit #GPU_BUSY, @#GPU_CSR
        bne 2$
        halt

        .end start

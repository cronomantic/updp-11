; xmem.s - The extra memory through the mapping registers (libsys, docs/libsys.md)
;
; A program sees pages 0-6 (the first 56 KB) and page 7 is the I/O page. The
; rest (frames 7 to MAP_NFR - 1: 192 KB on the Xyloni, 8128 KB with the 23-bit
; mapping of the Tang Nano 9K, 6088 KB on the 20K) is reached by mapping a frame
; into page 5 (120000-137777) for a moment (xm_win, xm_off: stcore.s); the code
; and everything the interrupts touch must be below it.
;
; A bank (0-XM_LAST) is 64 KB of the physical memory: bank n from n x 64 KB (the
; last ends with the I/O page, or with the RAM where it stops short of it).
; xm_peek, xm_deek, xm_poke and xm_doke reach the bank chosen with xm_bank, or the
; program's own memory with no bank (-1).
;
; The RAM: disk (stcore.s) takes the blocks from frame 7 up, from rd_top down are
; the program's (the BASIC's big arrays): xm_free gives what is left between.

        .include "libsys.mac"

; Mapping on, every page on its own frame (page 7 on the I/O page); no bank; the
; RAM: chain checked (it survives the reset button if it looks right). A program
; started by exec keeps the mapping it was given, and its rd_top is the bottom of
; its frames (the system block: docs/loader.md); xm_off puts its page 5 back on
; its own frame, not on frame 5 (the BASIC's).
xm_init:
        mov #-1, bank
        mov #RD_BLKS, rd_top
        jsr pc, sys_blk
        bcs 1$
        tst @#SA_BLK+SB_RDTOP  ; (0: all of it)
        beq 2$
        mov @#SA_BLK+SB_RDTOP, rd_top
        br  2$
1$:     jsr pc, xm_map
2$:     mov @#KISAR5, xm_p5    ; page 5's frame, for xm_off
        jmp rd_check

; The bank R0 (-1: none); ER_VALUE past XM_LAST
xm_bank:
        cmp r0, #-1
        beq 1$
        cmp r0, #XM_LAST
        bhi 8$
1$:     mov r0, bank
        rts pc
8$:     mov #ER_VALUE, r0
        jmp @sys_err

; R0 = address -> R0 = the byte (xm_peek) or the word (xm_deek: ER_BUS if odd,
; in a bank; with none, the CPU's trap) there
xm_peek:
        tst bank
        bmi 1$
        mov r1, -(sp)
        mov r0, r1
        mov bank, r0
        jsr pc, xm_win
        movb (r1), r0
        jsr pc, xm_off
        mov (sp)+, r1
        br  2$
1$:     movb (r0), r0
2$:     bic #177400, r0
        rts pc

xm_deek:
        tst bank
        bmi 1$
        bit #1, r0
        bne 8$
        mov r1, -(sp)
        mov r0, r1
        mov bank, r0
        jsr pc, xm_win
        mov (r1), r0
        jsr pc, xm_off
        mov (sp)+, r1
        rts pc
1$:     mov (r0), r0
        rts pc
8$:     mov #ER_BUS, r0
        jmp @sys_err

; The byte (xm_poke) or the word (xm_doke) R1 at the address R0
xm_poke:
        tst bank
        bmi 1$
        mov r0, -(sp)
        mov r1, -(sp)
        mov r0, r1
        mov bank, r0
        jsr pc, xm_win
        movb (sp), (r1)
        jsr pc, xm_off
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc
1$:     movb r1, (r0)
        rts pc

xm_doke:
        tst bank
        bmi 1$
        mov r0, -(sp)
        mov r1, -(sp)
        mov r0, r1
        mov bank, r0
        jsr pc, xm_win
        mov (sp), (r1)
        jsr pc, xm_off
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc
1$:     mov r1, (r0)
        rts pc

; R0 = the free 512-byte blocks between the end of the RAM: disk and rd_top
xm_free:
        mov r1, -(sp)
        mov st_dev, -(sp)
        mov #2, st_dev
        jsr pc, rd_end
        mov (sp)+, st_dev
        mov rd_top, r0
        sub r1, r0
        bpl 1$
        clr r0
1$:     mov (sp)+, r1
        rts pc

bank:   .word -1                ; the bank of xm_peek... (-1: none)

; xmem.s - The 248 KB of RAM through the mapping registers: BANK and the RAM: disk
;
; The BASIC sees pages 0-6 (the first 56 KB) and page 7 is the I/O page. The
; other 192 KB (frames 7-30) are reached by mapping a frame into page 5
; (120000-137777) for a moment: the firmware, its buffers and everything the
; interrupts touch are below it, and an error puts the page back (basic.s).
;
; BANK n (0-3): PEEK, POKE, DEEK and DOKE go to physical address n x 64 KB +
; address (bank 3 ends with the I/O page); BANK alone, back to the normal view.
;
; RAM: disk: 384 blocks of 512 bytes from physical 160000 (frame 7), with the
; files packed one after the other from block 0, each as on the SD card (a
; header block and the text blocks). The first block without "uPB1" ends the
; chain. KILL moves the files behind down. The big arrays will grow from the
; top (rd_top). At power-up the chain is kept if it looks right: the disk
; survives the reset button.

XM_PAGE = 120000                ; page 5: the window
XM_ID5 = 1200                   ; page 5 on its own frame
RD_BASE = 160000                ; physical address of block 0 (frame 7)
RD_BLKS = 384.                  ; frames 7-30

; Mapping on, every page on its own frame (page 7 on the I/O page); the RAM:
; chain checked
xm_init:
        mov #KISAR0, r0
        clr r1
        mov #7, r2
1$:     mov r1, (r0)+
        add #200, r1
        sob r2, 1$
        mov #7600, (r0)
        mov #MAP_EN, @#SR0
        mov #-1, bank
        mov #RD_BLKS, rd_top
        jmp rd_check

; Physical address R0 (bits 17-16) : R1 -> R1 = its address in the window,
; with its frame mapped into page 5 (until xm_off)
xm_win: mov r1, -(sp)
        ashc #-6, r0            ; R1 = address / 64
        bic #177, r1            ; the 8 KB frame
        mov r1, @#KISAR5
        mov #MAP_EN, @#SR0      ; (a RESET in SYS code turns it off)
        mov (sp)+, r1
        bic #160000, r1
        add #XM_PAGE, r1
        rts pc

xm_off: mov #XM_ID5, @#KISAR5
        rts pc

; ----------------------------------------------------------------- BANK
; BANK [n]
s_bank: mov #-1, bank
        jsr pc, skip_sp
        beq 9$
        cmp r0, #':
        beq 9$
        cmp r0, #T_ELSE
        beq 9$
        jsr pc, expr_int
        cmp r0, #3
        bhi 8$
        mov r0, bank
9$:     jmp end_stmt
8$:     jmp e_value

; PEEK, DEEK: R0 = address -> R0 = the byte or the word, in the BANK
xm_rb:  tst bank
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

xm_rw:  tst bank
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
8$:     jmp t_bus

; POKE, DOKE: the byte or the word R0 at the address R2, in the BANK
xm_wb:  tst bank
        bmi 1$
        mov r0, -(sp)
        mov r2, r1
        mov bank, r0
        jsr pc, xm_win
        movb (sp)+, (r1)
        jmp xm_off
1$:     movb r0, (r2)
        rts pc

xm_ww:  tst bank
        bmi 1$
        mov r0, -(sp)
        mov r2, r1
        mov bank, r0
        jsr pc, xm_win
        mov (sp)+, (r1)
        jmp xm_off
1$:     mov r0, (r2)
        rts pc

; ------------------------------------------------------------ RAM: disk
; Block R3 -> R0:R1 = its physical address
rd_addr:
        mov r3, r1
        clr r0
        ashc #9., r0
        add #RD_BASE, r1
        adc r0
        rts pc

; Read or write block R3 from or to the 512 bytes at R4 (keep every register;
; C = 0, as sd_read and sd_write when they work)
rd_read:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r4, -(sp)
        jsr pc, rd_addr
        jsr pc, xm_win
        mov #256., r2
1$:     mov (r1)+, (r4)+
        sob r2, 1$
        br  rd_done

rd_write:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r4, -(sp)
        jsr pc, rd_addr
        jsr pc, xm_win
        mov #256., r2
1$:     mov (r4)+, (r1)+
        sob r2, 1$
rd_done:
        jsr pc, xm_off
        mov (sp)+, r4
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        clc
        rts pc

; Mark block R3 as the end of the chain (if it is on the disk)
rd_mark:
        cmp r3, #RD_BLKS
        bhis 9$
        mov r0, -(sp)
        mov r1, -(sp)
        jsr pc, rd_addr
        jsr pc, xm_win
        clr (r1)+               ; no "uPB1"
        clr (r1)
        jsr pc, xm_off
        mov (sp)+, r1
        mov (sp)+, r0
9$:     rts pc

; R1 = the block after the file whose header is in hdbuf (at block R1)
rd_next:
        mov r0, -(sp)
        mov hdbuf+20., r0       ; 1 + (length + 511) / 512
        add #511., r0
        ror r0                  ; (the carry of the add is bit 16)
        ash #-8., r0
        bic #177400, r0
        add r0, r1
        inc r1
        mov (sp)+, r0
        rts pc

; Look for the file stname -> R1 = its block, C = 0, header in hdbuf; if it is
; not there, C = 1 and R1 = the end of the chain (where a new one goes)
rd_find:
        clr r1
1$:     cmp r1, rd_top
        bhis 8$
        jsr pc, st_hdr
        jsr pc, st_used
        bcs 8$
        mov #hdbuf+4, r0        ; same name?
        mov #stname, r2
        mov #8., r3
2$:     cmp (r0)+, (r2)+
        bne 3$
        sob r3, 2$
        clc
        rts pc
3$:     jsr pc, rd_next
        br  1$
8$:     sec
        rts pc

; R1 = the end of the chain
rd_end: clr r1
1$:     cmp r1, rd_top
        bhis 9$
        jsr pc, st_hdr
        jsr pc, st_used
        bcs 9$
        jsr pc, rd_next
        br  1$
9$:     rts pc

; At power-up: a chain that runs off the disk or with a wrong length is not
; ours: the disk starts empty
rd_check:
        mov #2, st_dev
        clr r1
1$:     cmp r1, #RD_BLKS
        beq 9$
        bhi 8$
        jsr pc, st_hdr
        jsr pc, st_used
        bcs 9$
        cmp hdbuf+20., #TXT_MAX
        bhi 8$
        jsr pc, rd_next
        br  1$
8$:     clr r3
        jsr pc, rd_mark
9$:     clr st_dev
        rts pc

; Delete the file at block R1 (header in hdbuf): the files behind move down
rd_del: mov r1, r2              ; R2 = destination
        jsr pc, rd_next         ; R1 = source
        mov r1, -(sp)
        jsr pc, rd_end
        mov r1, r0              ; R0 = the end of the chain
        mov (sp)+, r1
        mov #sdbuf, r4
1$:     cmp r1, r0
        bhis 2$
        mov r1, r3
        jsr pc, rd_read
        mov r2, r3
        jsr pc, rd_write
        inc r1
        inc r2
        br  1$
2$:     mov r2, r3
        jmp rd_mark

; DIR "RAM:": the files and the KB free
rd_dir: clr r1
1$:     tst kb_break
        bne 9$
        cmp r1, rd_top
        bhis 9$
        jsr pc, st_hdr
        jsr pc, st_used
        bcs 9$
        jsr pc, dir_entry
        jsr pc, rd_next
        br  1$
9$:     clr kb_break
        mov rd_top, r0          ; free blocks / 2 = KB
        sub r1, r0
        bpl 2$
        clr r0
2$:     asr r0
        jsr pc, pnum_u
        mov #m_kfree, r0
        jsr pc, puts
        jmp end_stmt

m_kfree: .ascii / KB FREE/
        .byte 12, 0
        .even

; ------------------------------------------------------------------- data
bank:   .word -1                ; BANK: -1 the normal view, 0-3 64 KB banks
rd_top: .word RD_BLKS           ; first block that is not the disk's (big arrays above)

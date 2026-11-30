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
; top (rd_top, DIM BANK, below). At power-up the chain is kept if it looks
; right: the disk survives the reset button.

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

; ------------------------------------------------------------ big arrays
; DIM BANK a(...): integer arrays in the extra memory, from the top down
; (rd_top, in blocks); the RAM: disk stays below them. The entry stays among
; the arrays: name, size of the entry, the number of dimensions | 100000, the
; sizes and the physical address of the elements (high, low). An element is
; copied into xrcell (var_get) or into xwcell (var_make: after the store,
; xa_wback writes it back). RUN, NEW and LOAD free them (clear_vars).

; R0 = free blocks between the RAM: disk and the big arrays
xa_free:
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

; R0:R1 x R2 -> R0:R1 (unsigned; the result fits in 32 bits; R2 is lost)
xa_mul: mov r3, -(sp)
        mov r4, -(sp)
        mov r0, r3
        mov r1, r4
        clr r0
        clr r1
1$:     tst r2
        beq 9$
        clc
        ror r2
        bcc 2$
        add r4, r1
        adc r0
        add r3, r0
2$:     asl r4
        rol r3
        br  1$
9$:     mov (sp)+, r4
        mov (sp)+, r3
        rts pc

; Clear block R3 of the extra memory
rd_zero:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        jsr pc, rd_addr
        jsr pc, xm_win
        mov #256., r2
1$:     clr (r1)+
        sob r2, 1$
        jsr pc, xm_off
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; make_arr for DIM BANK: R1 dimensions with sizes idx+1 -> R0 = the entry
xa_make:
        tst etype
        bne 7$
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r1, r4              ; dimensions left
        clr r3                  ; k (bytes)
        clr r0                  ; elements, 32 bits
        mov #1, r1
1$:     mov idx(r3), r2
        inc r2
        ble 8$                  ; DIM of a negative number
        mov r2, dims(r3)
        jsr pc, xa_mul
        cmp r0, #2              ; more elements than 192 KB hold
        bhis 9$
        add #2, r3
        sob r4, 1$
        add #255., r1           ; blocks = (2 x elements + 511) / 512
        adc r0
        ashc #-8., r0
        mov r1, r4              ; R4 = blocks
        mov 6(sp), r1           ; the entry: 12 + 2 n + 4 bytes
        mov r1, r0
        asl r0
        add #16., r0
        mov r0, r3
        jsr pc, room
        jsr pc, xa_free
        cmp r4, r0
        bhi 9$
        sub r4, rd_top          ; the elements, set to 0
        mov rd_top, r3
2$:     jsr pc, rd_zero
        inc r3
        sob r4, 2$
        mov 6(sp), r1
        mov aryend, r0
        mov vname, (r0)
        mov vname+2, 2(r0)
        mov vname+4, 4(r0)
        mov vname+6, 6(r0)
        mov #16., 8.(r0)
        add r1, 8.(r0)
        add r1, 8.(r0)
        mov r1, 10.(r0)
        bis #100000, 10.(r0)    ; a big array
        mov r0, r2
        add #12., r2
        clr r4
3$:     mov dims(r4), (r2)+     ; sizes
        add #2, r4
        sob r1, 3$
        mov r0, r4
        mov rd_top, r3          ; where the elements are
        jsr pc, rd_addr
        mov r0, (r2)+
        mov r1, (r2)+
        mov r2, aryend
        mov r4, r0
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc
7$:     jmp e_type
8$:     jmp e_value
9$:     jmp e_mem

; Element of the big array at R4 with the R1 subscripts in idx -> R0 = the
; cell with its value (arr_ref)
xa_ref: mov r5, -(sp)
        mov r4, r5
        add #12., r5            ; the sizes
        mov r1, r4              ; subscripts left
        mov #idx, r2
        clr r0                  ; offset in elements, 32 bits
        clr r1
1$:     cmp (r2), (r5)
        bhis 8$
        mov r2, -(sp)
        mov (r5)+, r2           ; offset x size + subscript
        jsr pc, xa_mul
        mov (sp)+, r2
        add (r2)+, r1
        adc r0
        sob r4, 1$
        asl r1                  ; bytes, from the address of the elements
        rol r0
        add 2(r5), r1
        adc r0
        add (r5), r0
        mov (sp)+, r5
        tst mkflag
        bne 2$
        jsr pc, xm_win          ; to read it
        mov (r1), xrcell
        jsr pc, xm_off
        mov #xrcell, r0
        rts pc
2$:     mov r0, xw_hi           ; to write it: xa_wback after the store
        mov r1, xw_lo
        jsr pc, xm_win
        mov (r1), xwcell
        jsr pc, xm_off
        mov #1, xpend
        mov #xwcell, r0
        rts pc
8$:     mov (sp)+, r5
        jmp e_subscr

; After a store in a variable (LET, INPUT, READ, GET): if it was an element
; of a big array, write it back (keeps every register)
xa_wback:
        tst xpend
        beq 9$
        clr xpend
        mov r0, -(sp)
        mov r1, -(sp)
        mov xw_hi, r0
        mov xw_lo, r1
        jsr pc, xm_win
        mov xwcell, (r1)
        jsr pc, xm_off
        mov (sp)+, r1
        mov (sp)+, r0
9$:     rts pc

; ------------------------------------------------------------------- data
bank:   .word -1                ; BANK: -1 the normal view, 0-3 64 KB banks
rd_top: .word RD_BLKS           ; first block that is not the disk's (big arrays above)
xdim:   .word 0                 ; 1: DIM BANK
xpend:  .word 0                 ; 1: xwcell has to be written back
xw_hi:  .word 0                 ; its physical address
xw_lo:  .word 0
xwcell: .word 0
xrcell: .word 0

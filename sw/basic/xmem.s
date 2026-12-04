; xmem.s - The RAM through the mapping registers: BANK and the RAM: disk
;
; The BASIC sees pages 0-6 (the first 56 KB) and page 7 is the I/O page. The
; rest (frames 7 to MAP_NFR - 1: 192 KB on the Xyloni, 8128 KB with the 23-bit
; mapping of the Tang Nano 9K, 6088 KB on the 20K) is reached by mapping a frame into page 5
; (120000-137777) for a moment: the firmware, its buffers and everything the
; interrupts touch are below it, and an error puts the page back (basic.s).
;
; BANK n (0-XM_BANK: 3 on the Xyloni, 127 on the Tang Nano 9K, 95 on the 20K):
; PEEK, POKE, DEEK and DOKE go to physical address n x 64 KB + address (the last
; bank ends with the I/O page, or with the RAM where it stops short of it);
; BANK alone, back to the normal view.
;
; RAM: disk (stcore.s, with the window xm_win): RD_BLKS blocks of 512 bytes from
; physical 160000 (frame 7), with the files packed one after the other from
; block 0, each as on the SD card (a header block and the file blocks). The
; first block without a magic ends the chain. KILL moves the files behind
; down. The big arrays grow from the top (rd_top, DIM BANK, below). At power-up
; the chain is kept if it looks right: the disk survives the reset button.

; Mapping on, every page on its own frame (page 7 on the I/O page); the RAM:
; chain checked
        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  t_bus
        .globl  aryend, dims, dir_entry, end_stmt, etype, expr_int, e_mem, e_subscr
        .globl  e_type, e_value, idx, kb_break, mkflag, pnum_u, puts, rd_addr
        .globl  rd_check, rd_dir, rd_end, rd_next, rd_top, room, skip_sp, st_dev
        .globl  st_hdr, st_used, s_bank, vname, xa_free, xa_make, xa_ref, xa_wback
        .globl  xdim, xm_init, xm_map, xm_off, xm_rb, xm_rw, xm_wb, xm_win, xm_ww
        .globl  xpend, xwcell
        .text

XM_BANK = <MAP_NFR + 1> / 8. - 1 ; the last BANK (the one with the I/O page, or the RAM's end)
XA_HI   = <MAP_NFR + 15.> / 16. ; DIM BANK: elements / 65536 must stay below

xm_init:
        jsr pc, xm_map
        mov #-1, bank
        mov #RD_BLKS, rd_top
        jmp rd_check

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
        cmp r0, #XM_BANK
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
        cmp r0, #XA_HI          ; more elements than the extra memory holds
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
bank:   .word -1                ; BANK: -1 the normal view, 0-XM_BANK 64 KB banks
xdim:   .word 0                 ; 1: DIM BANK
xpend:  .word 0                 ; 1: xwcell has to be written back
xw_hi:  .word 0                 ; its physical address
xw_lo:  .word 0
xwcell: .word 0
xrcell: .word 0

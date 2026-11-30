; storage.s - Programs on the configuration flash and the microSD (SAVE, LOAD, DIR, KILL)
;
; Both devices are divided into 64 KB slots. The first 512 bytes of a slot are
; its header, the program text (as LIST prints it, one line per LF) follows:
;   +0  "uPB1"   magic
;   +4  name     16 bytes, upper case, padded with 0
;   +20 length   bytes of text (up to 65024)
;   +22 sum      of the text bytes, modulo 2^16
; A slot without the magic is free. Flash (CS1 of the SPI): FL_SLOTS slots from
; 0x300000 (after the bitstream, the factory data and the firmware). SD (CS0):
; the whole card is ours, SD_SLOTS slots from block 0, 128 blocks each. RAM:
; (xmem.s), files packed in the extra memory, in 512-byte blocks as on the SD;
; its "slot" is the block of the header.
; docs/basic.md §7 and docs/firmware.md.

FL_SLOTS = 208.                 ; 0x300000-0xFFFFFF
FL_BASE  = 60                   ; address bits 23-16 of slot 0 (0x30)
SD_SLOTS = 128.                 ; 8 MB of the card
HDR_LEN  = 24.                  ; bytes of the header that are used
TXT_MAX  = 65024.               ; 64 KB - 512
FL_CS    = 1000                 ; CS1: the flash
SD_CS    = 400                  ; CS0: the card

; ------------------------------------------------------------------ SPI
; Transfer the low byte of R0; R0 = the byte received
spx:    mov r0, @#SPI0_DATA
1$:     tstb @#SPI0_CSR
        bpl 1$
        mov @#SPI0_DATA, r0
        rts pc

; Send 0xFF R1 times (keeps R0)
spff:   mov r0, -(sp)
1$:     mov #377, r0
        jsr pc, spx
        sob r1, 1$
        mov (sp)+, r0
        rts pc

; ---------------------------------------------------------------- flash
fl_sel: mov #FL_CS, @#SPI0_CSR
        rts pc

fl_des: clr @#SPI0_CSR
        rts pc

; Wake the flash up (ABh, then tRES1) at full speed
fl_wake:
        mov r1, -(sp)
        clr @#SPI0_DIV          ; SCK = clock / 2
        jsr pc, fl_sel
        mov #253, r0
        jsr pc, spx
        jsr pc, fl_des
        mov #200, r1
1$:     sob r1, 1$              ; tRES1: 3 us
        mov (sp)+, r1
        rts pc

; Select and send command R0 with the address R2 (23-16), R3 (15-0)
fl_cmd: jsr pc, fl_sel
        jsr pc, spx
        mov r2, r0
        jsr pc, spx
        mov r3, r0
        swab r0
        jsr pc, spx
        mov r3, r0
        jsr pc, spx
        rts pc

; Write enable (06), then wait for the end of a program or erase (05, BUSY)
fl_wren:
        jsr pc, fl_sel
        mov #6, r0
        jsr pc, spx
        jsr pc, fl_des
        rts pc

fl_wait:
        jsr pc, fl_sel
        mov #5, r0
        jsr pc, spx
1$:     clr r0
        jsr pc, spx
        bit #1, r0
        bne 1$
        jsr pc, fl_des
        rts pc

; Program R1 bytes (1-256, within a page) from R4 at R2:R3
fl_prog:
        mov r1, -(sp)
        mov r4, -(sp)
        jsr pc, fl_wren
        mov #2, r0
        jsr pc, fl_cmd
1$:     movb (r4)+, r0
        jsr pc, spx
        sob r1, 1$
        jsr pc, fl_des
        jsr pc, fl_wait
        mov (sp)+, r4
        mov (sp)+, r1
        rts pc

; Erase the 4 KB sector R2:R3 (20h)
fl_erase:
        jsr pc, fl_wren
        mov #40, r0
        jsr pc, fl_cmd
        jsr pc, fl_des
        jsr pc, fl_wait
        rts pc

; ------------------------------------------------------------------- SD
sd_sel: mov #SD_CS, @#SPI0_CSR
        mov #377, r0
        jsr pc, spx
        rts pc

sd_des: clr @#SPI0_CSR
        mov #377, r0            ; 8 clocks: the card releases MISO
        jsr pc, spx
        rts pc

; Command R0 with the argument R2 (high word), R3 (low word) and CRC R1
; -> R0 = R1 response (377 if none)
sd_cmd: mov r4, -(sp)
        bis #100, r0
        jsr pc, spx
        mov r2, r0
        swab r0
        jsr pc, spx
        mov r2, r0
        jsr pc, spx
        mov r3, r0
        swab r0
        jsr pc, spx
        mov r3, r0
        jsr pc, spx
        mov r1, r0
        jsr pc, spx
        mov #10., r4
1$:     mov #377, r0
        jsr pc, spx
        bic #177400, r0
        tstb r0
        bpl 2$
        sob r4, 1$
2$:     mov (sp)+, r4
        rts pc

; Initialize the card -> C = 1 if there is none or it fails. Leaves SCK fast.
sd_init:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        clr sd_hc
        clr @#SPI0_CSR
        mov #77, @#SPI0_DIV     ; ~195 kHz at 25 MHz
        mov #10., r1            ; 80 clocks with CS high
        jsr pc, spff
        clr r2                  ; CMD0: idle state
        clr r3
        mov #10., r4
1$:     jsr pc, sd_sel
        clr r0
        mov #225, r1            ; CRC 95
        jsr pc, sd_cmd
        mov r0, -(sp)
        jsr pc, sd_des
        cmp (sp)+, #1
        beq 2$
        sob r4, 1$
        br  9$
2$:     jsr pc, sd_sel          ; CMD8: v2 card?
        mov #8., r0
        mov #652, r3            ; 1AA
        mov #207, r1            ; CRC 87
        jsr pc, sd_cmd
        clr sd_v2
        cmp r0, #1
        bne 3$
        mov #4, r1              ; R7: skip the 4 bytes (assume 1AA)
        jsr pc, spff
        inc sd_v2
3$:     jsr pc, sd_des
        mov #4000., r4          ; ACMD41 until not busy
4$:     jsr pc, sd_sel
        mov #55., r0
        clr r2
        clr r3
        mov #1, r1
        jsr pc, sd_cmd
        mov #41., r0
        clr r2
        tst sd_v2
        beq 41$
        mov #40000, r2          ; HCS
41$:    jsr pc, sd_cmd
        mov r0, -(sp)
        jsr pc, sd_des
        tst (sp)+
        beq 5$
        sob r4, 4$
        br  9$
5$:     tst sd_v2               ; CMD58: CCS
        beq 6$
        jsr pc, sd_sel
        mov #58., r0
        clr r2
        clr r3
        mov #1, r1
        jsr pc, sd_cmd
        mov r0, -(sp)
        mov #377, r0
        jsr pc, spx             ; OCR byte 0: bit 6 = CCS
        bit #100, r0
        beq 51$
        inc sd_hc
51$:    mov #3, r1
        jsr pc, spff
        jsr pc, sd_des
        tst (sp)+
        bne 9$
6$:     tst sd_hc               ; SDSC: 512-byte blocks
        bne 7$
        jsr pc, sd_sel
        mov #16., r0
        clr r2
        mov #1000, r3
        mov #1, r1
        jsr pc, sd_cmd
        mov r0, -(sp)
        jsr pc, sd_des
        tst (sp)+
        bne 9$
7$:     clr @#SPI0_DIV          ; 12.5 MHz
        clc
        br  10$
9$:     clr @#SPI0_DIV
        sec
10$:    mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; Argument of block R3 -> R2:R3 (bytes on SDSC)
sd_arg: clr r2
        tst sd_hc
        bne 1$
        mov r3, r2              ; R2:R3 = block x 512
        ash #-7, r2
        bic #177000, r2
        ash #9., r3
1$:     rts pc

; Read block R3 into R4 (512 bytes) -> C = 1 on error
sd_read:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        jsr pc, sd_sel
        jsr pc, sd_arg
        mov #17., r0
        mov #1, r1
        jsr pc, sd_cmd
        tst r0
        bne 8$
        mov #60000., r1         ; data token
1$:     mov #377, r0
        jsr pc, spx
        cmpb r0, #377
        bne 2$
        sob r1, 1$
2$:     cmpb r0, #376
        bne 8$
        mov #512., r1
3$:     mov #377, r0
        jsr pc, spx
        movb r0, (r4)+
        sob r1, 3$
        mov #2, r1              ; CRC (not checked)
        jsr pc, spff
        jsr pc, sd_des
        clc
        br  9$
8$:     jsr pc, sd_des
        sec
9$:     mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; Write block R3 from R4 (512 bytes) -> C = 1 on error
sd_write:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        jsr pc, sd_sel
        jsr pc, sd_arg
        mov #24., r0
        mov #1, r1
        jsr pc, sd_cmd
        tst r0
        bne 8$
        mov #377, r0
        jsr pc, spx
        mov #376, r0            ; start token
        jsr pc, spx
        mov #512., r1
1$:     movb (r4)+, r0
        jsr pc, spx
        sob r1, 1$
        mov #2, r1              ; CRC (not checked)
        jsr pc, spff
        mov #377, r0            ; data response: 05 = accepted
        jsr pc, spx
        bic #177740, r0
        cmp r0, #5
        bne 8$
        mov #60000., r1         ; busy while writing: MISO low
2$:     mov #377, r0
        jsr pc, spx
        tstb r0
        bne 3$
        sob r1, 2$
        br  8$
3$:     jsr pc, sd_des
        clc
        br  9$
8$:     jsr pc, sd_des
        sec
9$:     mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; ---------------------------------------------------------------- slots
; Get the device ready (st_dev): flash awake, or card initialized
st_ready:
        tst st_dev
        bne 1$
        jsr pc, fl_wake
        rts pc
1$:     cmp st_dev, #2          ; RAM: always ready
        beq 3$
        jsr pc, sd_init
        bcs 2$
3$:     rts pc
2$:     jmp e_device

; Read the header of slot R1 into hdbuf (HDR_LEN bytes; on the SD, the whole
; block into sdbuf, which hdbuf is the start of)
st_hdr: mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        tst st_dev
        bne 2$
        mov r1, r2              ; flash: slot address
        add #FL_BASE, r2
        clr r3
        mov #3, r0              ; read
        jsr pc, fl_cmd
        mov #hdbuf, r4
        mov #HDR_LEN, r3
1$:     clr r0
        jsr pc, spx
        movb r0, (r4)+
        sob r3, 1$
        jsr pc, fl_des
        br  9$
2$:     jsr pc, st_b0           ; SD or RAM: the first block
        mov #sdbuf, r4
        jsr pc, bk_read
        bcc 9$
        jmp e_device
9$:     mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc

; R3 = the first block of slot R1 (SD: slot x 128; RAM: the slot is a block)
st_b0:  mov r1, r3
        cmp st_dev, #2
        beq 1$
        ash #7, r3
1$:     rts pc

; Read or write block R3 at R4, on the SD or the RAM: (C = 1: error)
bk_read:
        cmp st_dev, #2
        bne 1$
        jmp rd_read
1$:     jmp sd_read

bk_write:
        cmp st_dev, #2
        bne 1$
        jmp rd_write
1$:     jmp sd_write

; C = 0 if hdbuf is a used slot (magic "uPB1")
st_used:
        cmp hdbuf, magic
        bne 1$
        cmp hdbuf+2, magic+2
        bne 1$
        clc
        rts pc
1$:     sec
        rts pc

; Number of slots of the device -> R0
st_nslots:
        mov #FL_SLOTS, r0
        tst st_dev
        beq 1$
        mov #SD_SLOTS, r0
1$:     rts pc

; Look for the file stname -> R1 = its slot, C = 0; if it is not there, C = 1
; and R1 = the first free slot (or -1 if there is none)
st_find:
        cmp st_dev, #2
        bne 0$
        mov r2, -(sp)           ; RAM: the chain (xmem.s)
        mov r3, -(sp)
        jsr pc, rd_find
        mov (sp)+, r3           ; (MOV keeps C)
        mov (sp)+, r2
        rts pc
0$:     mov r2, -(sp)
        mov #-1, r2             ; first free slot
        jsr pc, st_nslots
        mov r0, -(sp)
        clr r1
1$:     cmp r1, (sp)
        bhis 8$
        jsr pc, st_hdr
        jsr pc, st_used
        bcs 3$
        mov #hdbuf+4, r0        ; same name?
        mov #stname, -(sp)
        mov #8., -(sp)
2$:     cmp (r0)+, @2(sp)
        bne 21$
        add #2, 2(sp)
        dec (sp)
        bne 2$
        cmp (sp)+, (sp)+
        tst (sp)+
        mov (sp)+, r2
        clc
        rts pc
21$:    cmp (sp)+, (sp)+
        br  4$
3$:     tst r2
        bpl 4$
        mov r1, r2
4$:     inc r1
        br  1$
8$:     tst (sp)+
        mov r2, r1
        mov (sp)+, r2
        sec
        rts pc

; ---------------------------------------------------------- text stream
; Reading: st_ropen (slot st_slot, length from its header), st_getc -> R0
; (C = 1 at the end), st_rclose
st_ropen:
        clr st_pos
        clr st_sum
        tst st_dev
        bne 1$
        mov r2, -(sp)           ; flash: one read from the text onwards
        mov r3, -(sp)
        mov st_slot, r2
        add #FL_BASE, r2
        mov #1000, r3           ; + 512
        mov #3, r0
        jsr pc, fl_cmd
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc
1$:     mov #512., st_bix       ; SD, RAM: the first getc reads a block
        mov r1, -(sp)
        mov r3, -(sp)
        mov st_slot, r1         ; block 0 of the slot (the header)
        jsr pc, st_b0
        mov r3, st_blk
        mov (sp)+, r3
        mov (sp)+, r1
        rts pc

st_getc:
        cmp st_pos, st_len
        blo 1$
        sec
        rts pc
1$:     inc st_pos
        tst st_dev
        bne 2$
        clr r0
        jsr pc, spx
        br  4$
2$:     cmp st_bix, #512.
        blo 3$
        mov r3, -(sp)
        mov r4, -(sp)
        inc st_blk
        mov st_blk, r3
        mov #sdbuf, r4
        jsr pc, bk_read
        mov (sp)+, r4
        mov (sp)+, r3
        bcc 21$
        jmp e_device
21$:    clr st_bix
3$:     mov st_bix, r0
        inc st_bix
        movb sdbuf(r0), r0
4$:     bic #177400, r0
        add r0, st_sum
        clc
        rts pc

st_rclose:
        tst st_dev
        bne 1$
        jsr pc, fl_des
1$:     rts pc

; Writing: st_wopen (slot st_slot; on the flash, erases the 64 KB), st_putc R0,
; st_wclose (writes the rest and the header with stname, length and sum)
st_wopen:
        clr st_pos
        clr st_sum
        clr st_bix
        mov r1, -(sp)
        mov r3, -(sp)
        mov st_slot, r1         ; SD, RAM: block 0 of the slot (the header)
        jsr pc, st_b0
        mov r3, st_blk
        mov (sp)+, r3
        mov (sp)+, r1
        tst st_dev
        bne 9$
        mov r2, -(sp)           ; flash: 16 sectors of 4 KB
        mov r3, -(sp)
        mov st_slot, r2
        add #FL_BASE, r2
        clr r3
1$:     jsr pc, fl_erase
        add #10000, r3
        bne 1$
        mov (sp)+, r3
        mov (sp)+, r2
9$:     rts pc

; Write R0 to the file (an output hook for p_putc: keeps every register)
st_putc:
        mov r0, -(sp)
        bic #177400, r0
        cmp st_pos, #TXT_MAX
        bhis 8$
        inc st_pos
        add r0, st_sum
        mov r1, -(sp)
        mov st_bix, r1
        movb r0, sdbuf(r1)
        inc r1
        mov r1, st_bix
        mov (sp)+, r1
        tst st_dev
        bne 1$
        cmp st_bix, #256.       ; flash: by 256-byte pages
        blo 9$
        jsr pc, st_flush
        br  9$
1$:     cmp st_bix, #512.       ; SD: by blocks
        blo 9$
        jsr pc, st_flush
9$:     mov (sp)+, r0
        rts pc
8$:     clr outhook
        jmp e_long              ; more than TXT_MAX bytes: STRING TOO LONG

; Write what is in sdbuf (st_bix bytes) at the current position of the file
st_flush:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov st_bix, r1
        beq 9$
        tst st_dev
        bne 1$
        mov st_slot, r2         ; flash: page at slot + 512 + pos - bix
        add #FL_BASE, r2
        mov st_pos, r3
        sub r1, r3
        add #1000, r3
        mov #sdbuf, r4
        jsr pc, fl_prog
        br  8$
1$:     mov #sdbuf, r4          ; SD: pad the block with 0 and write it
        add r1, r4
2$:     cmp r1, #512.
        bhis 3$
        clrb (r4)+
        inc r1
        br  2$
3$:     inc st_blk
        mov st_blk, r3
        cmp st_dev, #2          ; RAM: up to the big arrays
        bne 4$
        cmp r3, rd_top
        blo 4$
        clr outhook
        jmp e_full
4$:     mov #sdbuf, r4
        jsr pc, bk_write
        bcc 8$
        clr outhook
        jmp e_device
8$:     clr st_bix
9$:     mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

st_wclose:
        jsr pc, st_flush
        mov #sdbuf, r0          ; the header, in sdbuf (the SD writes a whole block)
        mov #256., r1
1$:     clr (r0)+
        sob r1, 1$
        mov magic, sdbuf
        mov magic+2, sdbuf+2
        mov #stname, r0
        mov #sdbuf+4, r1
        mov #8., r2
2$:     mov (r0)+, (r1)+
        sob r2, 2$
        mov st_pos, sdbuf+20.
        mov st_sum, sdbuf+22.
        tst st_dev
        bne 3$
        mov st_slot, r2         ; flash: page 0 of the slot (erased)
        add #FL_BASE, r2
        clr r3
        mov #HDR_LEN, r1
        mov #sdbuf, r4
        jsr pc, fl_prog
        rts pc
3$:     mov st_slot, r1         ; SD, RAM: block 0 of the slot
        jsr pc, st_b0
        mov #sdbuf, r4
        jsr pc, bk_write
        bcc 4$
        jmp e_device
4$:     cmp st_dev, #2          ; RAM: the chain ends after it
        bne 5$
        mov st_blk, r3
        inc r3
        jsr pc, rd_mark
5$:     rts pc

; ---------------------------------------------------------------- names
; The file name in the string at descriptor R0 -> st_dev and stname. "SD:"
; at the front selects the card, "RAM:" the RAM disk; the rest (1-16
; characters) goes to upper case.
; An empty name (only allowed by DIR) leaves stname empty.
st_name:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov (r0), r1            ; length
        mov 2(r0), r2           ; text
        jsr pc, tmp_free
        clr st_dev
        cmp r1, #3
        blo 2$
        movb (r2), r0           ; "SD:"?
        bic #40, r0
        cmp r0, #'S
        bne 2$
        movb 1(r2), r0
        bic #40, r0
        cmp r0, #'D
        bne 2$
        cmpb 2(r2), #':
        bne 2$
        inc st_dev
        add #3, r2
        sub #3, r1
        br  21$
2$:     cmp r1, #4              ; "RAM:"?
        blo 21$
        movb (r2), r0
        bic #40, r0
        cmp r0, #'R
        bne 21$
        movb 1(r2), r0
        bic #40, r0
        cmp r0, #'A
        bne 21$
        movb 2(r2), r0
        bic #40, r0
        cmp r0, #'M
        bne 21$
        cmpb 3(r2), #':
        bne 21$
        mov #2, st_dev
        add #4, r2
        sub #4, r1
21$:    mov #stname, r3         ; clear the name
        mov #8., r0
3$:     clr (r3)+
        sob r0, 3$
        cmp r1, #16.
        bhi 8$
        tst r1
        beq 9$
        mov #stname, r3
4$:     movb (r2)+, r0
        cmp r0, #'a
        blo 5$
        cmp r0, #'z
        bhi 5$
        bic #40, r0
5$:     cmp r0, #40             ; no control characters or spaces
        ble 8$
        movb r0, (r3)+
        sob r1, 4$
9$:     mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc
8$:     jmp e_value

; Name argument of SAVE, LOAD, KILL (required) -> stname, st_dev
st_arg: jsr pc, expr_str
        jsr pc, st_name
        tst stname
        beq 1$
        rts pc
1$:     jmp e_value

; ---------------------------------------------------------------- BASIC
; SAVE "[SD:|RAM:]NAME": the program as LIST prints it
s_save: jsr pc, st_arg
        jsr pc, st_ready
        jsr pc, st_find         ; the same name, or a free slot
        bcc 4$
        cmp st_dev, #2          ; RAM: at the end of the chain
        beq 5$
        tst r1
        bpl 1$
        jmp e_full
4$:     cmp st_dev, #2
        bne 1$
        jsr pc, rd_del          ; RAM: the old one goes, the new one at the end
        jsr pc, rd_end
5$:     cmp r1, rd_top
        blo 1$
        jmp e_full
1$:     mov r1, st_slot
        jsr pc, st_wopen
        mov #st_putc, outhook   ; LIST, to the file
        mov #txtbeg, r2
2$:     tst (r2)
        beq 3$
        mov 2(r2), r0
        jsr pc, pnum_u
        mov #40, r0
        jsr pc, p_putc
        mov r2, r1
        add #4, r1
        jsr pc, detok
        mov #12, r0
        jsr pc, p_putc
        mov (r2), r2
        br  2$
3$:     clr outhook
        jsr pc, st_wclose
        jmp end_stmt

; LOAD "[SD:|RAM:]NAME": NEW and the lines of the file, as if typed
s_load: jsr pc, st_arg
        jsr pc, st_ready
        jsr pc, st_find
        bcc ld_found
        jmp e_file
ld_found:                       ; (autoboot) R1 = slot, header in hdbuf
        mov r1, st_slot
        mov hdbuf+20., st_len
        mov hdbuf+22., -(sp)    ; expected sum
        clr @#txtbeg            ; NEW
        mov #txtbeg, txtend
        jsr pc, clear_vars
        clr cont_line
        jsr pc, st_ropen
2$:     mov #linbuf, r2         ; a line
3$:     jsr pc, st_getc
        bcs 5$
        cmp r0, #12
        beq 4$
        cmp r2, #linbuf+80.
        bhis 8$
        movb r0, (r2)+
        br  3$
4$:     clrb (r2)
        jsr pc, ld_line
        br  2$
5$:     clrb (r2)               ; the last line, without LF
        cmp r2, #linbuf
        beq 6$
        jsr pc, ld_line
6$:     jsr pc, st_rclose
        cmp st_sum, (sp)+
        bne 9$
        tst st_run              ; autoboot: RUN it
        bne 7$
        jmp ready
7$:     clr st_run
        mov #STACK, sp
        jmp run_all
8$:     jsr pc, st_rclose
9$:     jmp e_badfile

; Store the line in linbuf (with its number) in the program. The flash read
; stays open meanwhile: nothing else uses the SPI
ld_line:
        mov r2, -(sp)
        jsr pc, crunch
        cmp r0, #-1
        beq 1$
        jsr pc, ins_line
1$:     mov (sp)+, r2
        rts pc

; KILL "[SD:|RAM:]NAME": the slot becomes free (RAM: the files behind move down)
s_kill: jsr pc, st_arg
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        jmp e_file
1$:     cmp st_dev, #2
        bne 11$
        jsr pc, rd_del
        jmp end_stmt
11$:    tst st_dev
        bne 2$
        mov r1, r2              ; flash: erase its first sector
        add #FL_BASE, r2
        clr r3
        jsr pc, fl_erase
        jmp end_stmt
2$:     mov #sdbuf, r0          ; SD: a block of zeros as its header
        mov #256., r2
3$:     clr (r0)+
        sob r2, 3$
        mov r1, r3
        ash #7, r3
        mov #sdbuf, r4
        jsr pc, sd_write
        bcs 4$
        jmp end_stmt
4$:     jmp e_device

; At power-up: if there is a program called BOOT (on the flash, otherwise on
; the card), it is loaded and run, unless Esc (or Ctrl+C) is pressed within
; half a second. A missing card is not an error here (errjmp)
autoboot:
        mov #stname, r0         ; the name: BOOT
        mov #'O*400+'B, (r0)+     ; "BO"
        mov #'T*400+'O, (r0)+     ; "OT"
        mov #6, r1
1$:     clr (r0)+
        sob r1, 1$
        clr st_dev              ; the flash
        mov #9$, errjmp
        jsr pc, st_ready
        jsr pc, st_find
        bcc 2$
        inc st_dev              ; the card
        jsr pc, st_ready
        jsr pc, st_find
        bcs 9$
2$:     clr errjmp
        mov r1, -(sp)
        clr kb_break            ; half a second to press Esc
        mov @#VGA_FRM, r1
3$:     tst kb_break
        bne 8$
        mov @#VGA_FRM, r0
        sub r1, r0
        cmp r0, #30.
        blo 3$
        mov (sp)+, r1
        mov #1, st_run
        jsr pc, st_hdr          ; hdbuf again (st_find may have read further)
        jmp ld_found
8$:     clr kb_break
9$:     clr errjmp
        clr @#SPI0_CSR
        jmp ready

; DIR ["SD:"|"RAM:"]: the files (name and bytes) and the free slots (RAM: KB)
s_dir:  clr st_dev
        jsr pc, skip_sp
        beq 1$
        cmp r0, #':
        beq 1$
        cmp r0, #T_ELSE
        beq 1$
        jsr pc, expr_str
        jsr pc, st_name
1$:     jsr pc, st_ready
        jsr pc, fresh_line
        cmp st_dev, #2
        bne 11$
        jmp rd_dir
11$:    clr r2                  ; free slots
        jsr pc, st_nslots
        mov r0, r3
        clr r1
2$:     tst kb_break
        bne 6$
        jsr pc, st_hdr
        jsr pc, st_used
        bcc 3$
        inc r2
        br  5$
3$:     jsr pc, dir_entry
5$:     inc r1
        cmp r1, r3
        blo 2$
6$:     clr kb_break
        mov r2, r0
        jsr pc, pnum_u
        mov #m_slots, r0
        jsr pc, puts
        jmp end_stmt

; A line of DIR: "NAME"    length, from hdbuf
dir_entry:
        mov r4, -(sp)
        mov #42, r0
        jsr pc, p_putc
        mov #hdbuf+4, r4
        mov #16., r0
        mov r0, -(sp)
1$:     movb (r4)+, r0
        beq 2$
        jsr pc, p_putc
        dec (sp)
        bne 1$
2$:     mov #42, r0
        jsr pc, p_putc
3$:     mov #40, r0             ; to column 20
        jsr pc, p_putc
        cmp ccol, #20.
        blo 3$
        tst (sp)+
        mov hdbuf+20., r0
        jsr pc, pnum_u
        mov #12, r0
        jsr pc, p_putc
        mov (sp)+, r4
        rts pc

; ---------------------------------------------------------------- data
magic:  .ascii /uPB1/
m_slots: .ascii / SLOTS FREE/
        .byte 12, 0
        .even
outhook: .word 0                ; if not 0, p_putc goes there (SAVE)
st_dev: .word 0                 ; 0 flash, 1 SD, 2 RAM
st_run: .word 0                 ; LOAD then RUN (autoboot)
errjmp: .word 0                 ; if not 0, an error jumps there quietly
st_slot: .word 0
st_pos: .word 0                 ; bytes read or written
st_len: .word 0                 ; length (reading)
st_sum: .word 0
st_bix: .word 0                 ; position in sdbuf
st_blk: .word 0                 ; SD: current block
sd_hc:  .word 0                 ; 1: SDHC (block addressing)
sd_v2:  .word 0
stname: .blkw 8.                ; name (16 bytes)
sdbuf:                          ; block buffer; the header is read here
hdbuf:  .blkb 512.

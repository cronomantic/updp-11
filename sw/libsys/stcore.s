; stcore.s - Files on the configuration flash, the microSD and the RAM: disk
;
; The layer the firmware's BASIC (storage.s) and the support libraries of
; tools/conv6502.py (sw/include/conv6502/) share: the SPI, the flash, the card,
; the RAM: disk, the slots and a byte stream to read or write a file.
;
; Both devices are divided into 64 KB slots. The first 512 bytes of a slot are
; its header, the file follows, on into the next slots if it is longer than
; 65024 bytes (a file of n slots holds n x 64 KB - 512 bytes; the slots after
; the first have no header: the ones that walk the slots go past a file's,
; st_next):
;   +0  "uPB1"   a BASIC program (its text as LIST prints it, one line per LF)
;       "uPD1"   data: any bytes (the files of converted programs)
;       "uPX1"   an executable: the .px as ld11 wrote it (docs/loader.md)
;   +4  name     16 bytes, upper case, padded with 0
;   +20 length   bytes of the file: the low word
;   +22 sum      of its bytes, modulo 2^16
;   +24 aux1     data: free for the program (the BBC load address)
;   +26 aux2     data: idem (the BBC execution address)
;   +28 length   the high word (177777 on the flash, as an old file has it there:
;                0; st_hdr makes it 0)
; A slot without one of these magics is free. Flash (CS1 of the SPI): FL_SLOTS slots
; from FL_BASE, as the SoC description has them ([flash]: FLASH_SLOTS and
; FLASH_NSLOTS in updp11_soc.mac; on the Tang Nano 9K, 60 from 0x040000). SD
; (CS0): the whole card is ours, SD_SLOTS slots from block 0, 128 blocks each.
; RAM: the extra memory (frames 7 up to MAP_NFR - 1: 7-1022 with the
; 23-bit mapping of the Tang Nano 9K), files packed in 512-byte blocks as
; on the SD; its "slot" is the block of the header.
;
; Errors go through libsys's vector (sys.s, docs/libsys.md): ER_DEVICE (no card,
; or it does not answer), ER_FULL (no free slot, or the next slot of a growing
; file is not free, or the device ends) and ER_NAME (a bad name). docs/basic.md
; section 7 and docs/firmware.md.

        .include "libsys.mac"

FL_SLOTS = FLASH_NSLOTS
FL_BASE  = FLASH_SLOTS          ; address bits 23-16 of slot 0
SD_SLOTS = 128.                 ; 8 MB of the card
HDR_LEN  = 30.                  ; bytes of the header that are used
FL_CS    = 1000                 ; CS1: the flash
SD_CS    = 400                  ; CS0: the card

XM_PAGE = 120000                ; page 5: the window
XM_ID5 = 1200                   ; page 5 on its own frame
RD_BASE = 160000                ; physical address of block 0 (frame 7)

; ------------------------------------------------------------------ errors
; Through libsys's vector (each jump to these is as long as a jmp to an error)
st_edev: mov #ER_DEVICE, r0
        jmp @sys_err
st_efull: mov #ER_FULL, r0
        jmp @sys_err
st_ename: mov #ER_NAME, r0
        jmp @sys_err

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
2$:     jmp st_edev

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
        cmp hdbuf+28., #-1      ; (an old file on the flash: 0)
        bne 9$
        clr hdbuf+28.
        br  9$
2$:     jsr pc, st_b0           ; SD or RAM: the first block
        mov #sdbuf, r4
        jsr pc, bk_read
        bcc 9$
        jmp st_edev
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

; C = 0 if hdbuf is a used slot ("uPB1", "uPD1" or "uPX1"; st_ftype = 0, 1 or 2)
st_used:
        cmp hdbuf, magic
        bne 1$
        clr st_ftype
        cmp hdbuf+2, magic+2
        beq 2$
        inc st_ftype
        cmp hdbuf+2, magic+6
        beq 2$
        inc st_ftype
        cmp hdbuf+2, magic+10.
        bne 1$
2$:     clc
        rts pc
1$:     sec
        rts pc

; The length of the file whose header is in hdbuf -> st_len, st_lenh (to read it)
st_setlen:
        mov hdbuf+20., st_len
        mov hdbuf+28., st_lenh
        rts pc

; R0 = the slots of the file whose header is in hdbuf: (length + 511) / 64 KB + 1
st_span:
        mov hdbuf+20., r0
        add #511., r0
        mov hdbuf+28., r0
        adc r0
        inc r0
        rts pc

; R1 = the slot after slot R1, whose header is in hdbuf: after all the slots of
; its file, or the next one if it is free (flash, SD)
st_next:
        mov r0, -(sp)
        jsr pc, st_used
        bcs 1$
        jsr pc, st_span
        add r0, r1
        br  2$
1$:     inc r1
2$:     mov (sp)+, r0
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
        jsr pc, st_span         ; past all its slots
        add r0, r1
        br  1$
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

; The slot to write the file stname in -> R1 (and st_slot): its own if it
; exists (deleted first, so its other slots are free; RAM: the old one goes,
; the new one at the end of the chain), or a free one; ER_FULL if there is none.
; A file longer than a slot goes on into the next ones while they are free.
st_create:
        jsr pc, st_find
        bcc 4$
        cmp st_dev, #2          ; RAM: at the end of the chain
        beq 5$
        tst r1
        bpl 1$
        jmp st_efull
4$:     cmp st_dev, #2
        beq 6$
        jsr pc, st_kill
        br  1$
6$:     jsr pc, rd_del
        jsr pc, rd_end
5$:     cmp r1, rd_top
        blo 1$
        jmp st_efull
1$:     mov r1, st_slot
        rts pc

; Delete the file at slot R1 (header in hdbuf, as st_find leaves it): the
; start of each of its slots cleared
st_kill:
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        cmp st_dev, #2
        bne 1$
        jsr pc, rd_del          ; RAM: the files behind move down
        br  9$
1$:     mov r1, -(sp)
        jsr pc, st_span
        mov r0, -(sp)           ; its slots
10$:    tst st_dev
        bne 2$
        mov r1, r2              ; flash: erase the slot's first sector
        add #FL_BASE, r2
        clr r3
        jsr pc, fl_erase
        br  7$
2$:     mov #sdbuf, r0          ; SD: a block of zeros as the slot's header
        mov #256., r2
3$:     clr (r0)+
        sob r2, 3$
        mov r1, r3
        ash #7, r3
        mov #sdbuf, r4
        jsr pc, sd_write
        bcc 7$
        jmp st_edev
7$:     inc r1
        jsr pc, st_nslots       ; (not past the device's end)
        cmp r1, r0
        bhis 8$
        dec (sp)
        bne 10$
8$:     tst (sp)+
        mov (sp)+, r1
9$:     mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc

; ---------------------------------------------------------- byte stream
; Reading: st_ropen (slot st_slot; the length into st_len and st_lenh first:
; st_setlen), st_getc -> R0 (C = 1 at the end), st_rclose. The position, bytes
; read: st_pos, st_posh (its high word).
st_ropen:
        clr st_pos
        clr st_posh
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
        cmp st_posh, st_lenh
        blo 1$
        bhi 8$
        cmp st_pos, st_len
        blo 1$
8$:     sec
        rts pc
1$:     inc st_pos
        bne 11$
        inc st_posh
11$:    tst st_dev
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
        jmp st_edev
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

; Writing: st_wopen (slot st_slot), st_putc R0, st_wclose (writes the rest and
; the header with stname, length and sum). On the flash each 4 KB sector is
; erased when the file reaches it; a file that reaches the next slot needs it
; free (ER_FULL).
st_wopen:
        clr st_pos
        clr st_posh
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
        mov r2, -(sp)           ; flash: the first sector (the header's)
        mov r3, -(sp)
        mov st_slot, r2
        add #FL_BASE, r2
        clr r3
        jsr pc, fl_erase
        mov (sp)+, r3
        mov (sp)+, r2
9$:     rts pc

; Write R0 to the file (an output hook for p_putc: keeps every register)
st_putc:
        mov r0, -(sp)
        bic #177400, r0
        tst st_bix              ; a slot's first byte (512 + pos = n x 64 KB)
        bne 7$
        cmp st_pos, #TXT_MAX
        bne 7$
        jsr pc, st_cross
7$:     inc st_pos
        bne 71$
        inc st_posh
71$:    add r0, st_sum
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

; The file goes on into the next slot: it must be on the device, and free
; (ER_FULL); flash and SD (keeps every register; sdbuf is empty)
st_cross:
        cmp st_dev, #2
        beq 9$
        mov r0, -(sp)
        mov r1, -(sp)
        mov st_slot, r1
        add st_posh, r1
        inc r1
        jsr pc, st_nslots
        cmp r1, r0
        bhis 8$
        jsr pc, st_hdr
        jsr pc, st_used
        bcc 8$
        mov (sp)+, r1
        mov (sp)+, r0
9$:     rts pc
8$:     jmp st_efull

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
        add st_posh, r2
        mov st_pos, r3
        sub r1, r3
        sbc r2
        add #1000, r3
        adc r2
        bit #7777, r3           ; a sector's first page: erase it first
        bne 11$
        jsr pc, fl_erase
11$:    mov #sdbuf, r4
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
        jmp st_efull
4$:     mov #sdbuf, r4
        jsr pc, bk_write
        bcc 8$
        jmp st_edev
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
        mov st_wtype, r0        ; "uPB1", "uPD1" or "uPX1"
        asl r0
        asl r0
        mov magic(r0), sdbuf
        mov magic+2(r0), sdbuf+2
        mov #stname, r0
        mov #sdbuf+4, r1
        mov #8., r2
2$:     mov (r0)+, (r1)+
        sob r2, 2$
        mov st_pos, sdbuf+20.
        mov st_sum, sdbuf+22.
        mov st_aux1, sdbuf+24.
        mov st_aux2, sdbuf+26.
        mov st_posh, sdbuf+28.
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
        jmp st_edev
4$:     cmp st_dev, #2          ; RAM: the chain ends after it
        bne 5$
        mov st_blk, r3
        inc r3
        jsr pc, rd_mark
5$:     rts pc

; ------------------------------------------------------------ RAM: disk
; Mapping on, every page on its own frame (page 7 on the I/O page)
xm_map: mov #KISAR0, r0
        clr r1
        mov #7, r2
1$:     mov r1, (r0)+
        add #200, r1
        sob r2, 1$
        mov #MAP_IO, (r0)
        .if df MAPX
        mov #MAPX0, r0          ; (over 22 bits: every page below 4 MB; page 7,
        mov #8., r2             ; with MAPX7 0 and KISAR7 MAP_IO, the I/O page)
2$:     clr (r0)+
        sob r2, 2$
        .endc
        mov #MAP_EN, @#SR0
        rts pc

; Physical address R0 (bits 22-16) : R1 -> R1 = its address in the window,
; with its frame mapped into page 5 (until xm_off)
xm_win: mov r1, -(sp)
        ashc #-6, r0            ; R1 = address / 64 (R0: bit 22)
        bic #177, r1            ; the 8 KB frame
        mov r1, @#KISAR5
        .if df MAPX
        mov r0, @#MAPX5         ; (R0: the bits from 22 up)
        .endc
        mov #MAP_EN, @#SR0      ; (a RESET in SYS code turns it off)
        mov (sp)+, r1
        bic #160000, r1
        add #XM_PAGE, r1
        rts pc

; Page 5 back on its frame: its own (XM_ID5), or for a program that exec
; started, the frame it was given (xm_init keeps it in xm_p5)
xm_off: mov xm_p5, @#KISAR5
        .if df MAPX
        clr @#MAPX5
        .endc
        rts pc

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
        mfps -(sp)              ; (no interrupt while page 5 is moved: in a
        mtps #340               ; converted program, they may touch it)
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
        mfps -(sp)
        mtps #340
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
        mtps (sp)+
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
        clr (r1)+               ; no magic
        clr (r1)
        jsr pc, xm_off
        mov (sp)+, r1
        mov (sp)+, r0
9$:     rts pc

; R1 = the block after the file whose header is in hdbuf (at block R1)
rd_next:
        mov r2, -(sp)
        mov r3, -(sp)
        mov hdbuf+28., r2       ; 1 + (length + 511) / 512
        mov hdbuf+20., r3
        add #511., r3
        adc r2
        ashc #-9., r2
        add r3, r1
        inc r1
        mov (sp)+, r3
        mov (sp)+, r2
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
        cmp hdbuf+28., #RD_BLKS/128.    ; (not longer than the disk)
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

; ---------------------------------------------------------------- names
; The file name of R1 characters at R2 -> st_dev and stname. "SD:" at the
; front selects the card, "RAM:" the RAM disk; the rest (1-16 characters, no
; spaces or control characters) goes to upper case; ER_NAME otherwise. An
; empty name (only allowed by DIR) leaves stname empty.
st_sname:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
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
8$:     jmp st_ename

; ---------------------------------------------------------------- data
magic:  .ascii /uPB1/                   ; (st_wtype 0)
        .ascii /uPD1/                   ; (st_wtype 1)
        .ascii /uPX1/                   ; (st_wtype 2)
st_dev: .word 0                 ; 0 flash, 1 SD, 2 RAM
xm_p5:  .word XM_ID5            ; page 5's frame between windows (xm_off)
st_slot: .word 0
st_pos: .word 0                 ; bytes read or written
st_posh: .word 0                ; (its high word)
st_len: .word 0                 ; length (reading)
st_lenh: .word 0                ; (its high word)
st_sum: .word 0
st_bix: .word 0                 ; position in sdbuf
st_blk: .word 0                 ; SD: current block
sd_hc:  .word 0                 ; 1: SDHC (block addressing)
sd_v2:  .word 0
stname: .blkw 8.                ; name (16 bytes)
sdbuf:                          ; block buffer; the header is read here
hdbuf:  .blkb 512.
st_ftype: .word 0               ; type of the slot st_used saw: 0 program, 1 data, 2 executable
st_wtype: .word 0               ; type st_wclose writes
st_aux1: .word 0                ; aux1 and aux2 st_wclose writes
st_aux2: .word 0
rd_top: .word RD_BLKS           ; first block that is not the disk's (big arrays above)

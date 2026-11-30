; bbc.s - Support for BBC Micro (mode 7) programs converted by tools/conv6502.py
;
; python tools/conv6502.py game.asm --platform bbc --support puts an .include of
; this file in the output (docs/conv6502.md §8). The converted program runs on
; its own on the Xyloni (no firmware): this file gives it
;   - mode 7: the VBL interrupt draws the teletext screen at $7C00 (40 x 25) on
;     the VGA from its third row: the rows that changed (or that flash).
;     Alphanumeric and graphics colours, contiguous mosaics (the font's
;     sextants; separated ones are drawn contiguous: the 64 user characters
;     would replace all of them), hold, conceal, flash, new and black
;     background; double height shows the top half and leaves the next row
;     blank. The SAA5050 signs (pound, halves, arrows) as the nearest glyphs;
;   - OSWRCH ($FFEE) as the mode 7 VDU driver (cursor in $318/$319, as the MOS
;     keeps it; the codes 7, 8-13, 22, 30, 31 and 127; the other VDU commands
;     take their bytes and do nothing), OSASCI, OSNEWL;
;   - OSRDCH ($FFE0) and the keys: caps lock on (letters in upper case), the
;     cursor keys 136-139, Delete 127; Escape (Esc) sets the escape flag ($FF
;     bit 7) until OSBYTE 126 or 124;
;   - OSBYTE ($FFF4): 0, 13 and 14 (the vertical sync event, 4), 15 and 21,
;     19 (wait for the vertical sync), 124, 126, 129 (INKEY: a key with a time
;     limit, or a negative number: is that key down?), 134, 135;
;   - OSWORD ($FFF1): 0 (read a line), 1 and 2 (the centisecond clock), 7
;     (SOUND on the Xyloni's one voice: the last one plays; pitch 53 is middle
;     C, amplitude -15..0, an envelope plays at 10, duration in 20ths);
;     OSCLI does nothing;
;   - the vertical sync event: with OSBYTE 14,4, the routine in EVNTV ($220)
;     is called at every frame with A = 4;
;   - the hardware: system VIA IFR ($FE4D) bit 1 (CA1, the vertical sync,
;     cleared by writing it), and the keyboard: the key number written at
;     $FE4F (or $FE41) reads back with bit 7 = pressed. Others read $FF.
; The keys come from the firmware's keyboard driver (sw/firmware/keyboard.s):
; the characters for OSRDCH and INKEY, and every key up or down (kb_hook) by
; position for the negative INKEY and the VIA. Uses B6, hwv6, s6 and the
; helpers jmpi6 and rts6 of the converted program.

        .include "../../socs/xyloni/updp11_soc.mac"

B_SCR  = 0x7C00                 ; the mode 7 screen in the 6502 memory
B_ESC  = 0xFF                   ; the escape flag (bit 7)
B_EVNTV = 0x220                 ; the event vector
B_CURX = 0x318                  ; the text cursor
B_CURY = 0x319
B_ROW0 = 2                      ; first VGA row of the screen
B_FLASH = 32.                   ; frames of each flash phase

; ------------------------------------------------------------------ start
sup_init:
        mtps #340
        mov #sup_vbl, @#VEC_VGA
        mov #340, @#VEC_VGA+2
        mov #kb_isr, @#VEC_KBD
        mov #340, @#VEC_KBD+2
        clr kb_layout
        jsr pc, k_init
        mov #b_khook, kb_hook
        mov #b_keys, r5                 ; no key down
        mov #128., r4
1$:     clrb (r5)+
        sob r4, 1$
        mov #VGA_SCREEN, r5             ; the VGA screen, black
        mov #1200., r4
2$:     clr (r5)+
        sob r4, 2$
        mov #B6+B_SCR, r5               ; mode 7: spaces; the copy, all different
        mov #b_shadow, r4
3$:     movb #40, (r5)+
        clrb (r4)+
        cmp r5, #B6+B_SCR+1000.
        blo 3$
        clrb @#B6+B_CURX
        clrb @#B6+B_CURY
        clrb @#B6+B_ESC
        movb #377, @#B6+B_EVNTV         ; no event routine
        movb #377, @#B6+B_EVNTV+1
        clr b_ev4
        clr b_vq
        clr b_sndf
        clr b_cs0
        clr b_cs1
        mov #VGA_IE, @#VGA_CSR
        clr r4
        mtps #0
        rts pc

; The program went back (its last RTS): the screen stays
sup_exit:
1$:     wait
        br  1$

; JMP (ind) to an address with no translated code (R5): the event vector's
; own value is an RTS
sup_jmpx:
        cmp r5, #177777
        bne 1$
        jmp rts6
1$:     halt                            ; *** a JMP to an address with no code (R5)

; ------------------------------------------------------------------- VBL
sup_vbl:
        bic #VGA_VBL, @#VGA_CSR
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r5, -(sp)
        bis #2, b_ifr                   ; system VIA CA1: the vertical sync
        mov #2, r0                      ; the centisecond clock: 2, 2, 1...
        inc b_cs3
        cmp b_cs3, #3
        blo 1$
        clr b_cs3
        dec r0
1$:     add r0, b_cs0
        adc b_cs1
        tst b_sndf                      ; the end of a SOUND
        beq 2$
        dec b_sndf
        bne 2$
        clr @#SOUND_VOL
2$:     tst kb_break                    ; Escape
        beq 3$
        bisb #200, @#B6+B_ESC
3$:     inc b_ftick                     ; the flash phase
        clr b_fnew
        cmp b_ftick, #B_FLASH
        blo 4$
        clr b_ftick
        com b_fphase
        inc b_fnew
4$:     jsr pc, b_screen
        tst b_ev4                       ; the vertical sync event (4)
        beq 9$
        cmpb @#B6+B_EVNTV, #377
        bne 5$
        cmpb @#B6+B_EVNTV+1, #377
        beq 9$
5$:     mov #6$, r5                     ; called as with JSR, A = 4
        swab r5
        movb r5, @s6
        dec s6
        swab r5
        movb r5, @s6
        dec s6
        mov #4, r0
        clr r5
        bisb @#B6+B_EVNTV+1, r5
        swab r5
        bisb @#B6+B_EVNTV, r5
        jmp jmpi6
6$:
9$:     mov (sp)+, r5
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rti

; ------------------------------------------------------------- teletext
; The rows that changed since the last frame (and those that flash, when the
; phase changes, and the one under a double height row)
b_screen:
        mov #B6+B_SCR, r1               ; the row
        mov #b_shadow, r2               ; its copy
        mov #VGA_SCREEN+<B_ROW0*80.>, r3
        clr r4                          ; row number
        clr b_force
1$:     tst b_force
        bne 3$
        mov r1, r0                      ; the same as the copy?
        mov r2, r5
        mov #20., -(sp)
2$:     cmp (r0)+, (r5)+
        bne 21$
        dec (sp)
        bne 2$
        tst (sp)+
        tst b_fnew
        beq 4$
        tstb b_rflash(r4)
        beq 4$
        br  3$
21$:    tst (sp)+
3$:     jsr pc, b_row
        br  5$
4$:     clr b_force
5$:     add #40., r1
        add #40., r2
        add #80., r3
        inc r4
        cmp r4, #25.
        blo 1$
        rts pc

; Draw row R4 (from R1, its copy at R2, on the VGA at R3)
b_row:  clr b_force
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov #20., r0                    ; the copy
1$:     mov (r1)+, (r2)+
        sob r0, 1$
        mov 4(sp), r1
        movb b_rdh(r4), -(sp)           ; its double height before
        clrb b_rflash(r4)
        clrb b_rdh(r4)
        tst r4                          ; under a double height row: blank
        beq 2$
        tstb b_rdh-1(r4)
        beq 2$
        mov #40., r0
11$:    mov #40, (r3)+
        sob r0, 11$
        br  8$
2$:     mov #7, b_fg                    ; the start of a row
        clr b_bg
        clr b_gfx
        clr b_hold
        mov #40, b_held
        clr b_fl
        clr b_conc
        jsr pc, b_attr
        mov #40., b_cnt
3$:     movb (r1)+, r0
        bic #177600, r0
        cmp r0, #40
        bhis 5$
        jsr pc, b_ctl                   ; a control code: shown as a space
        br  6$                          ; (or the held mosaic)
5$:     tst b_gfx
        beq 51$
        bit #40, r0
        beq 51$
        mov r0, r5                      ; a mosaic: the sextant of its 6 bits
        bic #177740, r5
        bic #177677, r0
        asr r0
        bis r5, r0
        bis #300, r0
        mov r0, b_held
        br  52$
51$:    movb b_alpha(r0), r0
        bic #177400, r0
52$:    tst b_conc
        bne 53$
        tst b_fl
        beq 54$
        tst b_fphase
        beq 54$
53$:    mov #40, r0
54$:    bis b_aw, r0
        mov r0, (r3)+
6$:     dec b_cnt
        bne 3$
8$:     movb (sp)+, r0                  ; double height changed: draw the next row
        cmpb r0, b_rdh(r4)
        beq 9$
        mov #1, b_force
9$:     tstb b_rdh(r4)
        beq 91$
        mov #1, b_force
91$:    mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; A control code R0 (0-37): the ones that act at once, the cell, then the
; ones that act after it
b_ctl:  cmp r0, #11                     ; steady
        bne 1$
        clr b_fl
1$:     cmp r0, #14                     ; normal height
        bne 2$
        mov #40, b_held
2$:     cmp r0, #30                     ; conceal
        bne 3$
        mov #1, b_conc
3$:     cmp r0, #34                     ; black background
        bne 4$
        clr b_bg
        jsr pc, b_attr
4$:     cmp r0, #35                     ; new background
        bne 5$
        mov b_fg, b_bg
        jsr pc, b_attr
5$:     cmp r0, #36                     ; hold graphics
        bne 6$
        mov #1, b_hold
6$:     mov r0, -(sp)
        mov #40, r0                     ; the cell
        tst b_hold
        beq 61$
        tst b_gfx
        beq 61$
        mov b_held, r0
61$:    bis b_aw, r0
        mov r0, (r3)+
        mov (sp)+, r0
        cmp r0, #10                     ; flash
        bne 7$
        mov #1, b_fl
        movb #1, b_rflash(r4)
7$:     cmp r0, #15                     ; double height
        bne 8$
        movb #1, b_rdh(r4)
        mov #40, b_held
8$:     cmp r0, #37                     ; release graphics
        bne 9$
        clr b_hold
9$:     cmp r0, #1                      ; alphanumeric colour
        blo 11$
        cmp r0, #7
        bhi 10$
        mov r0, b_fg
        tst b_gfx
        beq 91$
        mov #40, b_held
91$:    clr b_gfx
        clr b_conc
        br  b_attr
10$:    cmp r0, #21                     ; graphics colour
        blo 11$
        cmp r0, #27
        bhi 11$
        sub #20, r0
        mov r0, b_fg
        tst b_gfx
        bne 101$
        mov #40, b_held
101$:   mov #1, b_gfx
        clr b_conc
        br  b_attr
11$:    rts pc

; b_aw: the colours of the cell (background in bits 15-12, ink in 11-8)
b_attr: mov r0, -(sp)
        mov b_bg, r0
        movb b_tcol(r0), r0
        swab r0
        asl r0
        asl r0
        asl r0
        asl r0
        mov r0, b_aw
        mov b_fg, r0
        movb b_tcol(r0), r0
        swab r0
        bis r0, b_aw
        mov (sp)+, r0
        rts pc

; ------------------------------------------------------------------- VDU
; OSWRCH: the character in A (R0) to the VDU driver; A, X and Y are kept
sys_oswrch:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r5, -(sp)
        bic #177400, r0
        tst b_vq                        ; a byte of a VDU command
        beq 1$
        mov b_vi, r5
        movb r0, (r5)+
        mov r5, b_vi
        dec b_vq
        bne 9$
        jsr pc, @b_vcmd
        br  9$
1$:     cmp r0, #40
        bhis 3$
        movb b_vnum(r0), r5             ; a control code: its bytes first
        asl r0
        mov b_vtab(r0), b_vcmd
        tst r5
        beq 2$
        mov r5, b_vq
        mov #b_vpar, b_vi
        br  9$
2$:     jsr pc, @b_vcmd
        br  9$
3$:     cmp r0, #177                    ; delete
        bne 4$
        jsr pc, b_left
        jsr pc, b_cell
        movb #40, (r5)
        br  9$
4$:     cmp r0, #43                     ; mode 7: # _ and ` as the MOS
        bne 41$
        mov #137, r0
        br  5$
41$:    cmp r0, #137
        bne 42$
        mov #140, r0
        br  5$
42$:    cmp r0, #140
        bne 5$
        mov #43, r0
5$:     jsr pc, b_cell
        movb r0, (r5)
        jsr pc, b_right
9$:     mov (sp)+, r5
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; OSASCI: 13 is a new line; OSNEWL: a new line
sys_osasci:
        cmpb r0, #15
        bne sys_oswrch
sys_osnewl:
        mov r0, -(sp)
        mov #12, r0
        jsr pc, sys_oswrch
        mov #15, r0
        jsr pc, sys_oswrch
        mov (sp)+, r0
        rts pc

; R5 = the address of the cursor's cell
b_cell: mov r1, -(sp)
        clr r5
        bisb @#B6+B_CURY, r5
        asl r5
        asl r5
        asl r5
        mov r5, r1
        asl r5
        asl r5
        add r1, r5
        clr r1
        bisb @#B6+B_CURX, r1
        add r1, r5
        add #B6+B_SCR, r5
        mov (sp)+, r1
        rts pc

b_none: rts pc

b_bell: mov #1561., @#SOUND_FRQ         ; 1 kHz for a tenth of a second
        mov #12., @#SOUND_VOL
        mov #6, b_sndf
        rts pc

b_left: tstb @#B6+B_CURX
        beq 1$
        decb @#B6+B_CURX
        rts pc
1$:     tstb @#B6+B_CURY
        beq 2$
        movb #39., @#B6+B_CURX
        decb @#B6+B_CURY
2$:     rts pc

b_right:
        incb @#B6+B_CURX
        cmpb @#B6+B_CURX, #40.
        blo b_rts
        clrb @#B6+B_CURX
b_down: incb @#B6+B_CURY
        cmpb @#B6+B_CURY, #25.
        blo b_rts
        movb #24., @#B6+B_CURY          ; scroll up a row
        mov r1, -(sp)
        mov r2, -(sp)
        mov #B6+B_SCR, r1
        mov #B6+B_SCR+40., r2
        mov #480., -(sp)
1$:     mov (r2)+, (r1)+
        dec (sp)
        bne 1$
        mov #20., (sp)
2$:     mov #20040, (r1)+
        dec (sp)
        bne 2$
        tst (sp)+
        mov (sp)+, r2
        mov (sp)+, r1
b_rts:  rts pc

b_up:   tstb @#B6+B_CURY
        beq 1$
        decb @#B6+B_CURY
1$:     rts pc

b_cls:  mov r5, -(sp)
        mov #B6+B_SCR, r5
1$:     mov #20040, (r5)+
        cmp r5, #B6+B_SCR+1000.
        blo 1$
        mov (sp)+, r5
b_home: clrb @#B6+B_CURX
        clrb @#B6+B_CURY
        rts pc

b_cr:   clrb @#B6+B_CURX
        rts pc

b_mode: br  b_cls                       ; VDU 22: any mode is mode 7 here

b_tab:  cmpb b_vpar, #40.               ; VDU 31, x, y
        bhis 1$
        cmpb b_vpar+1, #25.
        bhis 1$
        movb b_vpar, @#B6+B_CURX
        movb b_vpar+1, @#B6+B_CURY
1$:     rts pc

; ------------------------------------------------------------------ keys
; OSRDCH: a key (A, C = 0); with Escape, A = 27 and C = 1
sys_osrdch:
1$:     tst kb_break
        bne 8$
        jsr pc, k_key                   ; (keeps R1)
        bcs 1$
        bic #177400, r0
        movb b_key(r0), r0
        bic #177400, r0
        beq 1$
        movb r0, r3
        clr r4
        rts pc
8$:     bisb #200, @#B6+B_ESC
        mov #33, r0
        mov #1, r4
        mov #1, r3
        rts pc

; Every key code from the keyboard driver: its BBC key up or down
b_khook:
        mov r0, -(sp)
        mov r1, -(sp)
        bit #1, kb_prefix
        bne 1$
        movb b_kmap(r0), r1
        br  3$
1$:     mov #b_kext, r1                 ; with E0
2$:     tstb (r1)
        beq 9$
        cmpb r0, (r1)+
        beq 21$
        inc r1
        br  2$
21$:    movb (r1), r1
3$:     cmp r1, #-1
        beq 9$
        bic #177600, r1
        clrb b_keys(r1)                 ; up
        bit #2, kb_prefix
        bne 9$
        incb b_keys(r1)                 ; down
9$:     mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; ---------------------------------------------------------------- OSBYTE
sys_osbyte:
        tst r0                          ; 0: the OS version (1)
        bne 1$
        mov #1, r1
        rts pc
1$:     cmp r0, #23                     ; 19: wait for the vertical sync
        bne 2$
        mov @#VGA_FRM, r5
11$:    cmp r5, @#VGA_FRM
        beq 11$
        rts pc
2$:     cmp r0, #176                    ; 126: acknowledge Escape
        bne 3$
        clr r1
        tstb @#B6+B_ESC
        bpl 21$
        mov #377, r1
21$:    bicb #200, @#B6+B_ESC
        clr kb_break
        rts pc
3$:     cmp r0, #174                    ; 124: clear the Escape condition
        bne 4$
        bicb #200, @#B6+B_ESC
        clr kb_break
        rts pc
4$:     cmp r0, #17                     ; 15 and 21: flush the buffers
        beq 41$
        cmp r0, #25
        bne 5$
41$:    mov kb_tail, kb_head
        rts pc
5$:     cmp r0, #201                    ; 129: INKEY
        bne 6$
        jmp b_inkey
6$:     cmp r0, #206                    ; 134: the cursor
        bne 7$
        clr r1
        bisb @#B6+B_CURX, r1
        clr r2
        bisb @#B6+B_CURY, r2
        rts pc
7$:     cmp r0, #207                    ; 135: the character at the cursor, mode 7
        bne 8$
        jsr pc, b_cell
        clr r1
        bisb (r5), r1
        mov #7, r2
        rts pc
8$:     cmp r0, #16                     ; 14 and 13: events on and off (4)
        bne 81$
        cmp r1, #4
        bne 9$
        mov #1, b_ev4
        rts pc
81$:    cmp r0, #15
        bne 9$
        cmp r1, #4
        bne 9$
        clr b_ev4
9$:     rts pc

; INKEY: Y = 255, X negative: X = Y = 255 if that key is down, else 0;
; otherwise X + 256 Y centiseconds for a key (X = it, Y = 0, C = 0; none:
; Y = 255, C = 1; Escape: Y = 27, C = 1)
b_inkey:
        cmp r2, #377
        bne 3$
        tst r1                          ; INKEY -256: the machine
        bne 1$
        mov #1, r1
        clr r2
        rts pc
1$:     mov r1, r5                      ; the internal key number: X EOR 255
        com r5
        bic #177600, r5
        tstb b_keys(r5)
        beq 2$
        mov #377, r1
        mov #377, r2
        rts pc
2$:     clr r1
        clr r2
        rts pc
3$:     mov r2, r5                      ; the time limit
        swab r5
        bisb r1, r5
        mov r5, -(sp)
        mov b_cs0, -(sp)                ; the start
4$:     tst kb_break
        bne 7$
        mov r0, -(sp)
        jsr pc, k_key
        bcs 5$
        bic #177400, r0
        movb b_key(r0), r1
        bic #177400, r1
        mov (sp)+, r0
        tst r1
        beq 4$
        clr r2
        clr r4
        br  8$
5$:     mov (sp)+, r0
        mov b_cs0, r5
        sub (sp), r5
        cmp r5, 2(sp)
        blo 4$
        mov #377, r2                    ; no key in time
        mov #1, r4
        br  8$
7$:     mov #33, r2                     ; Escape
        mov #1, r4
8$:     cmp (sp)+, (sp)+
        rts pc

; ---------------------------------------------------------------- OSWORD
; The block at X + 256 Y
sys_osword:
        mov r2, r5
        swab r5
        bisb r1, r5
        add #B6, r5
        tst r0
        bne 1$
        jmp b_rdline
1$:     cmp r0, #1                      ; 1: read the clock (5 bytes)
        bne 2$
        movb b_cs0, (r5)+
        movb b_cs0+1, (r5)+
        movb b_cs1, (r5)+
        movb b_cs1+1, (r5)+
        clrb (r5)
        rts pc
2$:     cmp r0, #2                      ; 2: write the clock
        bne 3$
        movb (r5)+, b_cs0
        movb (r5)+, b_cs0+1
        movb (r5)+, b_cs1
        movb (r5)+, b_cs1+1
        rts pc
3$:     cmp r0, #7
        bne 9$
        jmp b_sound
9$:     rts pc

; OSWORD 0: a line into the buffer of the block (address, maximum length);
; Y = its length, C = 0 (Escape: C = 1)
b_rdline:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r5, -(sp)
        clr r1                          ; the buffer
        bisb 1(r5), r1
        swab r1
        bisb (r5), r1
        add #B6, r1
        clr r2                          ; length
1$:     jsr pc, sys_osrdch
        tst r4
        bne 8$
        cmp r0, #15
        beq 5$
        cmp r0, #177
        bne 3$
        tst r2
        beq 1$
        dec r2
        jsr pc, sys_oswrch
        br  1$
3$:     mov (sp), r5
        cmpb r2, 2(r5)                  ; the maximum
        bhis 1$
        mov r1, r5
        add r2, r5
        movb r0, (r5)
        inc r2
        jsr pc, sys_oswrch
        br  1$
5$:     mov r1, r5
        add r2, r5
        movb r0, (r5)                   ; the CR at the end
        jsr pc, sys_osnewl
        clr r4
8$:     mov (sp)+, r5
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; OSWORD 7: SOUND channel, amplitude, pitch, duration
b_sound:
        mov r0, -(sp)
        movb 2(r5), r0                  ; amplitude: -15..0, or an envelope
        bmi 1$
        beq 2$
        mov #10., r0
        br  2$
1$:     neg r0
2$:     bitb #3, (r5)                   ; channel 0 (noise): not here
        beq 9$
        mov r0, @#SOUND_VOL
        clr r0
        bisb 4(r5), r0                  ; pitch
        asl r0
        mov b_frq(r0), @#SOUND_FRQ
        clr r0
        bisb 6(r5), r0                  ; duration, 20ths: 3 frames each
        cmp r0, #377
        beq 3$
        mov r0, b_sndf
        asl r0
        add r0, b_sndf
        tst b_sndf
        bne 9$
        clr @#SOUND_VOL
        br  9$
3$:     clr b_sndf                      ; 255: until the next one
9$:     mov (sp)+, r0
        rts pc

; OSCLI: commands are not run here
sys_oscli:
        rts pc

; ------------------------------------------------------------- hardware
; hwrd6: the byte at the 6502 address R5 -> R5
hwrd6:  cmp r5, #0xFE4D                 ; system VIA IFR
        bne 2$
        mov b_ifr, r5
        beq 1$
        bis #200, r5
1$:     rts pc
2$:     cmp r5, #0xFE4F                 ; system VIA port A: the keyboard
        beq 3$
        cmp r5, #0xFE41
        bne 4$
3$:     mov b_kn, r5
        tstb b_keys(r5)
        beq 1$
        bis #200, r5
        rts pc
4$:     mov #377, r5
        rts pc

; hwwr6: the byte hwv6 at the 6502 address R5
hwwr6:  cmp r5, #0xFE4D                 ; IFR: a 1 clears that flag
        bne 1$
        mov hwv6, r5
        bic #177600, r5
        bic r5, b_ifr
        rts pc
1$:     cmp r5, #0xFE4F
        beq 2$
        cmp r5, #0xFE41
        bne 9$
2$:     movb hwv6, b_kn
        bic #177600, b_kn
9$:     rts pc

; The cursor routines the keyboard driver refers to (not used here)
cur_blink:
cur_hide:
        rts pc

        .include "../../firmware/keyboard.s"
        .include "../../firmware/keymaps.s"

; ---------------------------------------------------------------- data
b_cs0:  .word 0                         ; centiseconds (32 bits)
b_cs1:  .word 0
b_cs3:  .word 0                         ; frames, 0-2
b_sndf: .word 0                         ; frames of SOUND left (0: no end)
b_ifr:  .word 0                         ; system VIA flags (bit 1: vertical sync)
b_kn:   .word 0                         ; the key number at the VIA
b_ev4:  .word 0                         ; the vertical sync event is on
b_vq:   .word 0                         ; bytes still owed to a VDU command
b_vi:   .word 0                         ; where the next one goes
b_vcmd: .word 0                         ; its routine
b_vpar: .blkb 10.                       ; its bytes
b_ftick: .word 0                        ; flash
b_fphase: .word 0
b_fnew: .word 0
b_force: .word 0                        ; draw the next row anyway
b_fg:   .word 0                         ; teletext: the state along a row
b_bg:   .word 0
b_gfx:  .word 0
b_hold: .word 0
b_held: .word 0
b_fl:   .word 0
b_conc: .word 0
b_cnt:  .word 0
b_aw:   .word 0
b_rflash: .blkb 25.                     ; the rows with flash
b_rdh:  .blkb 25.                       ; the rows with double height
        .even
b_keys: .blkb 128.                      ; key down, by internal key number
b_shadow: .blkb 1000.                   ; the screen as it was drawn

; Teletext colour -> Xyloni colour: black, red, green, yellow, blue, magenta,
; cyan, white (the bright ones)
b_tcol: .byte 0, 12., 10., 14., 9., 13., 11., 15.

; VDU: bytes that follow each code, and its routine
b_vnum: .byte 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0
        .byte 0, 1, 2, 5, 0, 0, 1, 9., 8., 5, 0, 0, 4, 4, 0, 2
b_vtab: .word b_none, b_none, b_none, b_none, b_none, b_none, b_none, b_bell
        .word b_left, b_right, b_down, b_up, b_cls, b_cr, b_none, b_none
        .word b_none, b_none, b_none, b_none, b_none, b_none, b_mode, b_none
        .word b_none, b_none, b_none, b_none, b_none, b_none, b_home, b_tab

; Teletext character (7 bits) -> Xyloni character: ASCII but for the SAA5050
; signs (pound, left arrow, half, right arrow, up arrow, hash, dash, quarter,
; double bar, three quarters, divide, block)
b_alpha:
        .rept 32.
        .byte 40
        .endr
        .ascii | !"#$%&'()*+,-./0123456789:;<=>?|
        .ascii |@ABCDEFGHIJKLMNOPQRSTUVWXYZ|
        .byte 3, '/, 4, 1, '#, 220
        .ascii |abcdefghijklmnopqrstuvwxyz|
        .byte '/, 234, '/, 16, 243

; Key of the console (keyboard.s) -> BBC character (0: none): caps lock on,
; the cursor keys 136-139, Backspace and Delete 127
b_key:  .byte 0, 213, 212, 210, 211, 0, 0, 0, 177, 11, 0, 177, 0, 15, 0, 0
        .rept 16.
        .byte 0
        .endr
        .ascii | !"#$%&'()*+,-./0123456789:;<=>?|
        .ascii |@abcdefghijklmnopqrstuvwxyz[\]^_|
        .ascii |`ABCDEFGHIJKLMNOPQRSTUVWXYZ{|
        .byte 174
        .ascii |}~|
        .byte 0
        .rept 128.
        .byte 0
        .endr

; PS/2 key code (by position) -> BBC internal key number (377: none);
; with E0: pairs code, number
b_kmap:
        .byte 377, 167, 377, 164, 163, 161, 162, 377, 377, 40, 166, 165
        .byte 24, 140, 107, 377, 377, 377, 0, 377, 1, 20, 60, 377
        .byte 377, 377, 141, 121, 101, 41, 61, 377, 377, 122, 102, 62
        .byte 42, 22, 21, 377, 377, 142, 143, 103, 43, 63, 23, 377
        .byte 377, 125, 144, 124, 123, 104, 64, 377, 377, 377, 145, 105
        .byte 65, 44, 25, 377, 377, 146, 106, 45, 66, 47, 46, 377
        .byte 377, 147, 150, 126, 127, 67, 27, 377, 377, 377, 110, 377
        .byte 70, 30, 377, 377, 100, 0, 111, 130, 377, 170, 377, 377
        .byte 377, 377, 377, 377, 377, 377, 131, 377, 377, 60, 377, 22
        .byte 44, 377, 377, 377, 47, 147, 61, 23, 64, 25, 160, 377
        .byte 377, 377, 21, 27, 377, 46, 377, 377, 377, 377, 377, 26
b_kext: .byte 0x14, 1, 0x4A, 150, 0x5A, 111, 0x69, 151, 0x6B, 31, 0x71, 131, 0x72, 51, 0x74, 171, 0x75, 71, 0
        .even

; SOUND pitch -> FRQ (25 MHz): 440 Hz at pitch 89
b_frq:
        .word 12838., 12654., 12472., 12294., 12117., 11944., 11772., 11604.
        .word 11437., 11273., 11112., 10952., 10795., 10640., 10488., 10337.
        .word 10189., 10043., 9899., 9757., 9617., 9479., 9343., 9210.
        .word 9077., 8947., 8819., 8693., 8568., 8445., 8324., 8205.
        .word 8087., 7971., 7857., 7744., 7633., 7524., 7416., 7309.
        .word 7205., 7101., 6999., 6899., 6800., 6703., 6607., 6512.
        .word 6418., 6326., 6236., 6146., 6058., 5971., 5886., 5801.
        .word 5718., 5636., 5555., 5476., 5397., 5320., 5243., 5168.
        .word 5094., 5021., 4949., 4878., 4808., 4739., 4671., 4604.
        .word 4538., 4473., 4409., 4346., 4283., 4222., 4161., 4102.
        .word 4043., 3985., 3928., 3872., 3816., 3761., 3707., 3654.
        .word 3602., 3550., 3499., 3449., 3400., 3351., 3303., 3255.
        .word 3209., 3163., 3117., 3073., 3029., 2985., 2942., 2900.
        .word 2859., 2818., 2777., 2737., 2698., 2659., 2621., 2584.
        .word 2547., 2510., 2474., 2439., 2404., 2369., 2335., 2302.
        .word 2269., 2236., 2204., 2172., 2141., 2111., 2080., 2050.
        .word 2021., 1992., 1963., 1935., 1908., 1880., 1853., 1827.
        .word 1800., 1775., 1749., 1724., 1699., 1675., 1651., 1627.
        .word 1604., 1581., 1558., 1536., 1514., 1492., 1471., 1450.
        .word 1429., 1408., 1388., 1368., 1349., 1329., 1310., 1291.
        .word 1273., 1255., 1237., 1219., 1201., 1184., 1167., 1150.
        .word 1134., 1118., 1102., 1086., 1070., 1055., 1040., 1025.
        .word 1010., 996., 981., 967., 953., 940., 926., 913.
        .word 900., 887., 874., 862., 849., 837., 825., 813.
        .word 801., 790., 779., 767., 756., 746., 735., 724.
        .word 714., 704., 694., 684., 674., 664., 655., 645.
        .word 636., 627., 618., 609., 600., 592., 583., 575.
        .word 566., 558., 550., 542., 535., 527., 519., 512.
        .word 504., 497., 490., 483., 476., 469., 463., 456.
        .word 449., 443., 437., 430., 424., 418., 412., 406.
        .word 400., 394., 389., 383., 378., 372., 367., 362.
        .word 356., 351., 346., 341., 336., 332., 327., 322.

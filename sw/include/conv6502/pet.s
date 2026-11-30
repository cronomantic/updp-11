; pet.s - Support for Commodore PET programs converted by tools/conv6502.py
;
; python tools/conv6502.py game.s --platform pet --support puts an .include of
; this file in the output (docs/conv6502.md §8). The converted program runs on
; its own on the Xyloni (no firmware): this file gives it
;   - the screen: the VBL interrupt copies the 1,000 bytes at $8000 (screen
;     codes) to 40 x 25 cells of the VGA from its third row, through a table of
;     the graphics (upper case) or text (lower case) set, reversed from $80 on;
;   - the jiffy clock TI ($8D-$8F, high byte first), 60 times a second;
;   - CHROUT ($FFD2) with the PET control codes (clear, home, cursor, reverse,
;     return, delete, the two character sets) and the cursor in $C6 (column)
;     and $D8 (row), and the reverse flag in $9F, as the PET keeps them;
;   - GETIN ($FFE4), CHRIN ($FFCF) and STOP ($FFE1, Esc), with the keyboard
;     driver of the firmware (sw/firmware/keyboard.s, Spanish layout);
;   - the hardware: the VIA PCR ($E84C) chooses the character set (12
;     graphics, 14 text), and VIA port B bit 5 ($E840, the retrace) changes at
;     every frame. Other registers read $FF and ignore writes.
; Uses B6 (the 6502 memory) and hwv6 from the converted program.

        .include "../../socs/xyloni/updp11_soc.mac"

P_SCR  = 0x8000                 ; the PET screen in the 6502 memory
P_TI   = 0x8D                   ; jiffy clock, 3 bytes, high first
P_COL  = 0xC6                   ; cursor column
P_ROW  = 0xD8                   ; cursor row
P_RVS  = 0x9F                   ; reverse on (not 0)
P_ROW0 = 2                      ; first VGA row of the PET screen
P_INK  = 0x0A                   ; light green on black; reversed, black on green

; ------------------------------------------------------------------ start
sup_init:
        mtps #340
        mov #sup_vbl, @#VEC_VGA
        mov #340, @#VEC_VGA+2
        mov #kb_isr, @#VEC_KBD
        mov #340, @#VEC_KBD+2
        clr kb_layout
        jsr pc, k_init
        mov #VGA_SCREEN, r5             ; the VGA screen, black
        mov #1200., r4
1$:     clr (r5)+
        sob r4, 1$
        mov #B6+P_SCR, r5               ; the PET screen, spaces
        mov #1000., r4
2$:     movb #40, (r5)+
        sob r4, 2$
        clrb @#B6+P_COL
        clrb @#B6+P_ROW
        clrb @#B6+P_RVS
        mov #pt_gfx, pset
        jsr pc, p_build
        mov #VGA_IE, @#VGA_CSR
        clr r4
        mtps #0
        rts pc

; The program went back to BASIC (its last RTS): the screen stays
sup_exit:
1$:     wait
        br  1$

; The table of the screen: a word (character and colours) per screen code, for
; the set at pset
p_build:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        clr r0
        mov #p_cells, r2
1$:     mov r0, r1
        bic #177600, r1
        add pset, r1
        clr -(sp)
        bisb (r1), (sp)                 ; the character
        bit #200, r0
        bne 2$
        bis #P_INK*400, (sp)            ; normal
        br  3$
2$:     bis #P_INK*20*400, (sp)         ; reversed: the ink as background
3$:     mov (sp)+, (r2)+
        inc r0
        cmp r0, #256.
        blo 1$
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; ------------------------------------------------------------------- VBL
sup_vbl:
        bic #VGA_VBL, @#VGA_CSR
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r4, -(sp)
        incb @#B6+P_TI+2                ; jiffy clock
        bne 1$
        incb @#B6+P_TI+1
        bne 1$
        incb @#B6+P_TI
1$:     mov #B6+P_SCR, r1               ; the screen: both are 40 wide
        mov #VGA_SCREEN+<P_ROW0*80.>, r2
        mov #1000., r0
2$:     clr r4
        bisb (r1)+, r4
        asl r4
        mov p_cells(r4), (r2)+
        sob r0, 2$
        mov (sp)+, r4
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rti

; ---------------------------------------------------------------- KERNAL
; CHROUT: the PETSCII character in A (R0); A, X and Y are kept
sys_chrout:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r5, -(sp)
        bic #177400, r0
        cmp r0, #15                     ; return: next line, reverse off
        bne 1$
        clrb @#B6+P_RVS
        jsr pc, p_newline
        jbr 9$
1$:     cmp r0, #223                    ; 147: clear the screen
        bne 2$
        mov #B6+P_SCR, r5
        mov #1000., r1
11$:    movb #40, (r5)+
        sob r1, 11$
        clrb @#B6+P_COL
        clrb @#B6+P_ROW
        jbr 9$
2$:     cmp r0, #23                     ; 19: home
        bne 3$
        clrb @#B6+P_COL
        clrb @#B6+P_ROW
        jbr 9$
3$:     cmp r0, #21                     ; 17: down
        bne 4$
        jsr pc, p_down
        jbr 9$
4$:     cmp r0, #221                    ; 145: up
        bne 5$
        tstb @#B6+P_ROW
        jeq 9$
        decb @#B6+P_ROW
        jbr 9$
5$:     cmp r0, #35                     ; 29: right
        bne 6$
        jsr pc, p_right
        jbr 9$
6$:     cmp r0, #235                    ; 157: left
        bne 7$
        tstb @#B6+P_COL
        jeq 9$
        decb @#B6+P_COL
        jbr 9$
7$:     cmp r0, #22                     ; 18: reverse on
        bne 71$
        movb #1, @#B6+P_RVS
        jbr 9$
71$:    cmp r0, #222                    ; 146: reverse off
        bne 72$
        clrb @#B6+P_RVS
        jbr 9$
72$:    cmp r0, #24                     ; 20: delete (left and a space)
        bne 73$
        tstb @#B6+P_COL
        jeq 9$
        decb @#B6+P_COL
        jsr pc, p_cell
        movb #40, (r5)
        jbr 9$
73$:    cmp r0, #16                     ; 14: text set (lower case)
        bne 74$
        mov #pt_txt, pset
        jsr pc, p_build
        jbr 9$
74$:    cmp r0, #216                    ; 142: graphics set (upper case)
        bne 75$
        mov #pt_gfx, pset
        jsr pc, p_build
        jbr 9$
75$:    movb p_tosc(r0), r0             ; PETSCII -> screen code
        cmp r0, #-1
        jeq 9$                          ; (a control code it does not know)
        tstb @#B6+P_RVS
        beq 76$
        bis #200, r0
76$:    jsr pc, p_cell
        movb r0, (r5)
        jsr pc, p_right
9$:     mov (sp)+, r5
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; R5 = the address of the cursor's cell in the 6502 memory
p_cell: mov r1, -(sp)
        clr r5
        bisb @#B6+P_ROW, r5
        asl r5                          ; row x 40 = row x 8 + row x 32
        asl r5
        asl r5
        mov r5, r1
        asl r5
        asl r5
        add r1, r5
        clr r1
        bisb @#B6+P_COL, r1
        add r1, r5
        add #B6+P_SCR, r5
        mov (sp)+, r1
        rts pc

p_right:
        incb @#B6+P_COL
        cmpb @#B6+P_COL, #40.
        blo p_rts
p_newline:
        clrb @#B6+P_COL
p_down: incb @#B6+P_ROW
        cmpb @#B6+P_ROW, #25.
        blo p_rts
        movb #24., @#B6+P_ROW           ; scroll up a row
        mov r1, -(sp)
        mov r2, -(sp)
        mov #B6+P_SCR, r1
        mov #B6+P_SCR+40., r2
        mov #960., -(sp)
2$:     movb (r2)+, (r1)+
        dec (sp)
        bne 2$
        mov #40., (sp)
3$:     movb #40, (r1)+
        dec (sp)
        bne 3$
        tst (sp)+
        mov (sp)+, r2
        mov (sp)+, r1
p_rts:  rts pc

; GETIN: the key pressed (PETSCII) in A, or 0; N and Z from it, C = 0
sys_getin:
        jsr pc, k_key                   ; (keeps R1)
        bcs 1$
        bic #177400, r0
        movb p_key(r0), r0
        bic #177400, r0
        br  2$
1$:     clr r0
2$:     movb r0, r3
        clr r4
        rts pc

; CHRIN: waits for a key and writes it (a simple line input)
sys_chrin:
1$:     jsr pc, sys_getin
        tst r0
        beq 1$
        jsr pc, sys_chrout
        movb r0, r3
        clr r4
        rts pc

; STOP: Z = 1 if Esc (or Ctrl+C) was pressed
sys_stop:
        mov #1, r3
        tst kb_break
        beq 1$
        clr kb_break
        clr r3
1$:     rts pc

; ------------------------------------------------------------- hardware
; hwrd6: the byte at the 6502 address R5 -> R5
hwrd6:  cmp r5, #0xE840                 ; VIA port B: bit 5, the retrace
        bne 1$
        mov @#VGA_FRM, r5
        bic #177776, r5
        asl r5
        asl r5
        asl r5
        asl r5
        asl r5
        bis #337, r5
        rts pc
1$:     mov #377, r5
        rts pc

; hwwr6: the byte hwv6 at the 6502 address R5
hwwr6:  cmp r5, #0xE84C                 ; VIA PCR: 12 graphics, 14 text set
        bne 9$
        mov #pt_gfx, pset
        cmpb hwv6, #16
        bne 1$
        mov #pt_txt, pset
1$:     jsr pc, p_build
9$:     rts pc

; The cursor routines the keyboard driver refers to (not used here)
cur_blink:
cur_hide:
        rts pc

        .include "../../firmware/keyboard.s"
        .include "../../firmware/keymaps.s"

; ---------------------------------------------------------------- tables
pset:   .word pt_gfx
p_cells: .blkw 256.                      ; screen code -> VGA word (p_build)

; Screen code (0-127) -> Xyloni character, graphics set and text set. 00-1F
; @ A-Z [ pound ] arrow-up arrow-left; 20-3F as ASCII; 40-7F the PET graphics,
; drawn with the nearest ones of the font (lines, corners, suits, circles,
; quadrants, halves and bars); in the text set 01-1A are a-z and 41-5A A-Z.
pt_gfx: .ascii /@ABCDEFGHIJKLMNOPQRSTUVWXYZ[#]/<1><3>
        .ascii | !"#$%&'()*+,-./0123456789:;<=>?|
        .byte 220, 5, 221, 220, 220, 257, 250, 260, 267, 223, 224, 225, 224, 236, 235, 222
        .byte 223, 11, 250, 6, 260, 222, 237, 12, 10, 267, 7, 232, 241, 221, 37, 273
        .byte 40, 246, 245, 257, 250, 260, 241, 267, 241, 272, 267, 226, 210, 224, 223, 251
        .byte 222, 231, 230, 227, 261, 262, 267, 257, 257, 252, 225, 204, 202, 225, 201, 211
pt_txt: .ascii /@abcdefghijklmnopqrstuvwxyz[#]/<1><3>
        .ascii | !"#$%&'()*+,-./0123456789:;<=>?|
        .ascii /-ABCDEFGHIJKLMNOPQRSTUVWXYZ/
        .byte 232, 241, 221, 241, 241
        .byte 40, 246, 245, 257, 250, 260, 241, 267, 241, 272, 267, 226, 210, 224, 223, 251
        .byte 222, 231, 230, 227, 261, 262, 267, 257, 257, 252, 225, 204, 202, 225, 201, 211

; PETSCII -> screen code (-1: a control code)
p_tosc:
        .rept 32.
        .byte -1
        .endr
        .irp n, <40, 41, 42, 43, 44, 45, 46, 47, 50, 51, 52, 53, 54, 55, 56, 57>
        .byte n
        .endr
        .irp n, <60, 61, 62, 63, 64, 65, 66, 67, 70, 71, 72, 73, 74, 75, 76, 77>
        .byte n
        .endr
        n = 0
        .rept 32.                       ; 40-5F -> 00-1F
        .byte n
        n = n+1
        .endr
        n = 100
        .rept 32.                       ; 60-7F -> 40-5F
        .byte n
        n = n+1
        .endr
        .rept 32.                       ; 80-9F: controls
        .byte -1
        .endr
        n = 140
        .rept 32.                       ; A0-BF -> 60-7F
        .byte n
        n = n+1
        .endr
        n = 100
        .rept 32.                       ; C0-DF -> 40-5F
        .byte n
        n = n+1
        .endr
        n = 140
        .rept 32.                       ; E0-FF -> 60-7F
        .byte n
        n = n+1
        .endr

; Key of the console (keyboard.s) -> PETSCII (0: none). Unshifted letters are
; upper case, shifted ones the graphics (as on the PET); the arrows, Home,
; Insert, Delete and Backspace are the PET cursor and editing codes.
p_key:  .byte 0, 221, 21, 235, 35, 23, 0, 0, 24, 0, 0, 24, 223, 15, 224, 0
        .rept 16.
        .byte 0
        .endr
        .ascii | !"#$%&'()*+,-./0123456789:;<=>?|
        .ascii /@/
        n = 301
        .rept 26.                       ; A-Z (shifted) -> C1-DA
        .byte n
        n = n+1
        .endr
        .ascii /[\]^_/
        .byte 0
        n = 101
        .rept 26.                       ; a-z -> 41-5A
        .byte n
        n = n+1
        .endr
        .rept 133.                      ; the rest: nothing
        .byte 0
        .endr
        .even

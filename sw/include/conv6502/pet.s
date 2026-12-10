; pet.s - Support for Commodore PET programs converted by tools/conv6502.py
;
; python tools/conv6502.py game.s --platform pet --support puts an .include of
; this file in the output (docs/conv6502.md §8). The converted program runs on
; its own on the Tang Nano 9K (no firmware): this file gives it
;   - the screen: the VBL interrupt copies the 1,000 bytes at $8000 (screen
;     codes) to 40 x 25 cells of the VGA from its third row, through a table of
;     the graphics (upper case) or text (lower case) set, reversed from $80 on;
;   - the jiffy clock TI ($8D-$8F, high byte first), 60 times a second, and
;     the program's interrupt routine if it sets CINV ($90), as the PET's IRQ
;     (A, X and Y pushed; back with RTI or JMP $E455/$E62E/$E685);
;   - CHROUT ($FFD2) with the PET control codes (clear, home, cursor, reverse,
;     return, delete, the two character sets) and the cursor in $C6 (column)
;     and $D8 (row), and the reverse flag in $9F, as the PET keeps them;
;   - GETIN ($FFE4), CHRIN ($FFCF) and STOP ($FFE1, Esc), with the keyboard
;     driver of the firmware (sw/libsys/keyboard.s, Spanish layout);
;   - the hardware: the keyboard matrix (PIA 1: the row written at $E810, its
;     keys read at $E812, 0 = pressed), from the PS/2 keys by position (the
;     cursor up and left are shift + down and right; Esc is STOP, Tab RVS);
;     the VIA PCR ($E84C) chooses the character set (12 graphics, 14 text),
;     and VIA port B bit 5 ($E840, the retrace) changes at every frame. The
;     sound, as the PET's CB2: with the VIA's shift register free running
;     under T2 (ACR $E84B = 16), its pattern ($E84A: 15, 51 or 85 for one, two
;     or four waves a byte) at T2's rate ($E848) is the note of the board's
;     voice (f = 1 MHz x waves / (16 (T2 + 2))); other ACR values, or a
;     pattern of 0 or 255, are silence. Other registers read $FF and ignore
;     writes.
; Uses B6 (the 6502 memory) and hwv6 from the converted program.

        .include "../../socs/tang9k/updp11_soc.mac"

P_SCR  = 0x8000                 ; the PET screen in the 6502 memory
P_TI   = 0x8D                   ; jiffy clock, 3 bytes, high first
P_COL  = 0xC6                   ; cursor column
P_ROW  = 0xD8                   ; cursor row
P_RVS  = 0x9F                   ; reverse on (not 0)
P_CINV = 0x90                   ; the IRQ vector, 2 bytes
P_IRQ  = 0xE455                 ; its value at the start: the PET's IRQ continuation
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
        mov #p_khook, kb_hook           ; the keys themselves, for the matrix
        mov #p_kmat, r5
        mov #10., r4
3$:     movb #377, (r5)+                ; no key pressed
        sob r4, 3$
        clr p_krow
        clr p_acr                       ; no sound
        clr p_sr
        clr p_t2
        clr @#SOUND_VOL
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
        movb #P_IRQ&377, @#B6+P_CINV
        movb #P_IRQ/400, @#B6+P_CINV+1
        mov #pt_gfx, pset
        jsr pc, p_build
        mov #VGA_IE, @#VGA_CSR
        jsr pc, pd_init                 ; the files (petdisk.s)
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
1$:     tst i6                          ; the program's routine (CINV), as the
        bne 4$                          ; PET's IRQ, unless I is set
        cmpb @#B6+P_CINV, #P_IRQ&377
        bne 2$
        cmpb @#B6+P_CINV+1, #P_IRQ/400
        beq 4$
2$:     mov r3, -(sp)
        mov r5, -(sp)
        mov #3$, r5                     ; where its RTI comes back
        jsr pc, pret6           ; (a return on the 6502 stack)
        jsr pc, php6                    ; P
        mov #4, i6                      ; I while it runs
        movb r0, @s6                    ; the PET pushes A, X and Y
        dec s6
        movb r1, @s6
        dec s6
        movb r2, @s6
        dec s6
        clr r5
        bisb @#B6+P_CINV+1, r5
        swab r5
        bisb @#B6+P_CINV, r5
        jmp jmpi6
3$:     mov (sp)+, r5
        mov (sp)+, r3
4$:     mov #B6+P_SCR, r1               ; the screen: both are 40 wide
        mov #VGA_SCREEN+<P_ROW0*80.>, r2
        mov #1000., r0
5$:     clr r4
        bisb (r1)+, r4
        asl r4
        mov p_cells(r4), (r2)+
        sob r0, 5$
        mov (sp)+, r4
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rti

; ---------------------------------------------------------------- KERNAL
; CHROUT to the screen (petdisk.s: sys_chrout): the PETSCII character in A
; (R0); A, X and Y are kept
p_scrout:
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

; GETIN from the keyboard (petdisk.s: sys_getin): the key pressed (PETSCII) in
; A, or 0; N and Z from it, C = 0
p_getin:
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

; CHRIN from the keyboard (petdisk.s: sys_chrin): waits for a key and writes
; it (a simple line input)
p_chrin:
1$:     jsr pc, p_getin
        tst r0
        beq 1$
        jsr pc, p_scrout
        movb r0, r3
        clr r4
        rts pc

; JMP $E455 (the PET's IRQ continuation; also $E62E and $E685): Y, X and A off
; the 6502 stack, and RTI
sys_e455:
sys_e62e:
sys_e685:
        tst (sp)+                       ; (the JSR of the translation)
p_irqret:
        inc s6
        clr r2
        bisb @s6, r2
        inc s6
        clr r1
        bisb @s6, r1
        inc s6
        clr r0
        bisb @s6, r0
        jmp rti6

; JMP (ind) to an address with no translated code (R5): the IRQ continuation
sup_jmpx:
        cmp r5, #0xE455
        beq p_irqret
        cmp r5, #0xE62E
        beq p_irqret
        cmp r5, #0xE685
        beq p_irqret
        halt                            ; *** a JMP to an address with no code (R5)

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
hwrd6:  cmp r5, #0xE812                 ; PIA 1 port B: the keys of the row
        bne 2$
        mov p_krow, r5
        cmp r5, #10.
        bhis 1$
        movb p_kmat(r5), r5
        bic #177400, r5
        rts pc
2$:     cmp r5, #0xE810                 ; PIA 1 port A: the row
        bne 3$
        mov p_krow, r5
        bis #360, r5
        rts pc
3$:     cmp r5, #0xE840                 ; VIA port B: bit 5, the retrace
        bne 4$
        mov @#VGA_FRM, r5
        bic #177776, r5
        asl r5
        asl r5
        asl r5
        asl r5
        asl r5
        bis #337, r5
        rts pc
4$:     cmp r5, #0xE84B                 ; VIA ACR, SR and T2 low: as written
        bne 5$
        mov p_acr, r5
        rts pc
5$:     cmp r5, #0xE84A
        bne 6$
        mov p_sr, r5
        rts pc
6$:     cmp r5, #0xE848
        bne 1$
        mov p_t2, r5
        rts pc
1$:     mov #377, r5
        rts pc

; hwwr6: the byte hwv6 at the 6502 address R5
hwwr6:  cmp r5, #0xE810                 ; PIA 1 port A: the keyboard row
        bne 2$
        movb hwv6, p_krow
        bic #177760, p_krow
        rts pc
2$:     cmp r5, #0xE84C                 ; VIA PCR: 12 graphics, 14 text set
        bne 3$
        mov #pt_gfx, pset
        cmpb hwv6, #16
        bne 1$
        mov #pt_txt, pset
1$:     jsr pc, p_build
9$:     rts pc
3$:     cmp r5, #0xE84B                 ; VIA ACR, SR, T2 low: the sound
        bne 4$
        mov #p_acr, r5
        br  7$
4$:     cmp r5, #0xE84A
        bne 5$
        mov #p_sr, r5
        br  7$
5$:     cmp r5, #0xE848
        bne 9$
        mov #p_t2, r5
7$:     clr (r5)
        bisb hwv6, (r5)

; The note of CB2: FRQ = 25 (T2 + 2) / waves - 1 (the board's clock is about 25
; MHz, the PET's 1 MHz); the waves are the runs of ones in the pattern
p_sound:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov p_acr, r0                   ; shift out, free running under T2
        bic #177743, r0
        cmp r0, #20
        bne 8$
        mov p_sr, r0                    ; the pattern turned left (circular)
        mov r0, r1
        asl r1
        bit #400, r1
        beq 1$
        bis #1, r1
1$:     bic #177400, r1
        bic r0, r1                      ; ones followed by a zero: the waves
        clr r2
2$:     tst r1
        beq 3$
        asr r1
        adc r2
        br  2$
3$:     tst r2
        beq 8$
        mov p_t2, r1
        add #2, r1
        mul #25., r1
        clr r0
        div r2, r0
        dec r0
        mov r0, @#SOUND_FRQ
        mov #12., @#SOUND_VOL
        br  9$
8$:     clr @#SOUND_VOL                 ; silence
9$:     mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Every key code from the keyboard driver (R0; kb_prefix: bit 0 E0, bit 1
; released): its place in the matrix, pressed (0) or released (1)
p_khook:
        mov r0, -(sp)
        mov r1, -(sp)
        bit #1, kb_prefix
        bne 1$
        movb p_kmap(r0), r1
        br  3$
1$:     mov #p_kext, r1                 ; with E0
2$:     tstb (r1)
        beq 9$
        cmpb r0, (r1)+
        beq 21$
        inc r1
        br  2$
21$:    movb (r1), r1
3$:     cmp r1, #-1
        beq 9$
        bit #200, r1                    ; up and left: with shift
        beq 4$
        mov r1, -(sp)
        mov #100, r1                    ; (left shift: row 8, bit 0)
        jsr pc, p_kset
        mov (sp)+, r1
        bic #177600, r1
4$:     jsr pc, p_kset
9$:     mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; The key at matrix place R1 (row x 8 + bit), pressed or released
p_kset: mov r1, -(sp)
        mov r2, -(sp)
        mov r1, r2
        bic #177770, r2
        movb p_bits(r2), r2
        asr r1
        asr r1
        asr r1
        bit #2, kb_prefix
        bne 1$
        bicb r2, p_kmat(r1)
        br  2$
1$:     bisb r2, p_kmat(r1)
2$:     mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; The cursor routines the keyboard driver refers to (not used here)
cur_blink:
cur_hide:
        rts pc

        .include "../../libsys/keyboard.s"
        .include "../../libsys/keymaps.s"
        .include "disk.s"
        .include "petdisk.s"

; ---------------------------------------------------------------- tables
pset:   .word pt_gfx
p_krow: .word 0                         ; the keyboard row (PIA 1 port A)
p_acr:  .word 0                         ; the VIA's ACR, SR and T2 low (the sound)
p_sr:   .word 0
p_t2:   .word 0
p_kmat: .blkb 10.                       ; the keyboard matrix, 0 = pressed
p_bits: .byte 1, 2, 4, 10, 20, 40, 100, 200

; PS/2 key code (by position) -> PET matrix place (row x 8 + bit; 200 + place:
; with shift; 377 none). The PET 2001 matrix (masswerk.at, "PET Keys"): the
; letters, the digits (row and keypad), space, RETURN, DEL (Backspace,
; Delete), STOP (Esc), RVS (Tab), the shifts, - = , . / ; ' [ ] \ and @ (`).
p_kmap:
        .byte 377, 377, 377, 377, 377, 377, 377, 377, 377, 377, 377, 377
        .byte 377, 110, 101, 377, 377, 377, 100, 377, 377, 20, 66, 377
        .byte 377, 377, 60, 50, 40, 30, 76, 377, 377, 61, 70, 41
        .byte 21, 46, 67, 377, 377, 112, 71, 51, 22, 31, 56, 377
        .byte 377, 72, 62, 52, 42, 32, 47, 377, 377, 377, 63, 43
        .byte 23, 26, 36, 377, 377, 73, 53, 33, 24, 106, 27, 377
        .byte 377, 116, 37, 44, 64, 34, 107, 377, 377, 377, 12, 377
        .byte 111, 117, 377, 377, 377, 105, 65, 102, 377, 13, 377, 377
        .byte 377, 377, 377, 377, 377, 377, 17, 377, 377, 66, 377, 46
        .byte 26, 377, 377, 377, 106, 116, 76, 56, 47, 36, 114, 377
        .byte 377, 77, 67, 107, 57, 27, 377, 377, 377, 377, 377, 377
p_kext: .byte 0x4A, 37, 0x5A, 65, 0x6B, 207, 0x6C, 6, 0x71, 17, 0x72, 16, 0x74, 7, 0x75, 216, 0                  ; with E0: code, place
        .even
p_cells: .blkw 256.                      ; screen code -> VGA word (p_build)

; Screen code (0-127) -> the board's character, graphics set and text set. 00-1F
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

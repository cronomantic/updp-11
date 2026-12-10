; screen.s - Text screen of the boards' console (40 x 30)
;
; Each cell is a word in VGA_SCREEN: bits 7-0 the character, 11-8 the ink and
; 15-12 the background. Rows are contiguous, so a logical line of two rows
; (as on the C64: when the cursor passes column 39 the next row becomes its
; continuation) is 80 consecutive cells. rowlink(r) = 1 if row r continues the
; previous one.
;
; p_putc writes the character in r0 (docs/firmware.md): 00-0F are commands,
; 10-FF are written as is; after 06 the next byte is the color, and after 0F
; the next one is written as is even if it is 00-0F. Preserves the registers.

        .include "libsys.mac"

COL_DEF = 037                   ; ink 15 (white) on background 1 (blue)
SPACE  = 40

; ------------------------------------------------------------ initialization
p_init: mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov #VGA_SCREEN, r0     ; table of row addresses
        mov #rows, r1
1$:     mov r0, (r1)+
        add #NCOL+NCOL, r0
        cmp r1, #rows+NROW+NROW
        blo 1$
        mov #COL_DEF, color
        clr escstate
        clr cur_on
        jsr pc, ctl_cls
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; r2 = address of the cursor's cell
cell:   mov crow, r2
        asl r2
        mov rows(r2), r2
        add ccol, r2
        add ccol, r2
        rts pc

; r1 = a blank cell with the current color
blank:  mov color, r1
        swab r1
        bis #SPACE, r1
        rts pc

; ------------------------------------------------------------- p_putc
p_putc: tst outhook              ; SAVE writes the listing to a file
        beq 1$
        jmp @outhook
1$:     mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        bic #177400, r0
        mov escstate, r1
        beq 3$
        clr escstate
        cmp r1, #1
        bne 2$
        mov r0, color           ; 06: the byte is the color
        br  9$
2$:     jsr pc, putchr          ; 0F: literal
        br  9$
3$:     cmp r0, #20
        bhis 4$
        asl r0
        jsr pc, @ctltab(r0)
        br  9$
4$:     jsr pc, putchr
9$:     mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

ctltab: .word ctl_none, ctl_up, ctl_down, ctl_left, ctl_right, ctl_home, ctl_color, ctl_bell
        .word ctl_bs, ctl_tab, ctl_nl, ctl_del, ctl_cls, ctl_cr, ctl_ins, ctl_lit

; Write the character r0 at the cursor and advance; when passing column 39, the
; next row (new, blank) continues the line, unless this row was already the
; continuation of another one
putchr:
        jsr pc, cell
        mov color, r1
        swab r1
        bisb r0, r1
        mov r1, (r2)
        inc ccol
        cmp ccol, #NCOL
        blo 9$
        clr ccol
        mov crow, r1
        tstb rowlink(r1)
        bne 2$
        jsr pc, new_row         ; the continuation
        mov crow, r1
        movb #1, rowlink(r1)
        rts pc
2$:     jsr pc, cdown
        mov crow, r1
        clrb rowlink(r1)
9$:     rts pc

; The cursor moves down one row; on the last one, the screen scrolls up
cdown:  cmp crow, #NROW-1
        bhis 1$
        inc crow
        rts pc
1$:     jsr pc, scroll
        rts pc

; The cursor moves to a blank row below: on the last one, the screen scrolls up;
; otherwise a row is inserted (the ones below move down and the last is lost)
new_row:
        cmp crow, #NROW-1
        bhis 1$
        inc crow
        mov crow, r0
        jsr pc, ins_row
        rts pc
1$:     jsr pc, scroll
        rts pc

; Scroll the screen up one row; the last one is left blank
scroll: mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov #VGA_SCREEN, r2
        mov #VGA_SCREEN+NCOL+NCOL, r3
        mov #NROW-1*NCOL, r0
1$:     mov (r3)+, (r2)+
        sob r0, 1$
        jsr pc, blank
        mov #NCOL, r0
2$:     mov r1, (r2)+
        sob r0, 2$
        mov #rowlink, r2        ; the links move up too
        mov #NROW-1, r0
3$:     movb 1(r2), (r2)+
        sob r0, 3$
        clrb (r2)
        clrb rowlink
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Insert a blank row at row r0 (0-29): the ones below move down
ins_row:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r0, r1              ; cells to move: (29 - r0) x 40
        neg r1
        add #NROW-1, r1
        beq 2$
        mul #NCOL, r1           ; r1 = cells (MUL with an odd register: 16 bits)
        mov #NROW*NCOL*2+VGA_SCREEN, r3   ; end of the screen
        mov r3, r2
        sub #NCOL+NCOL, r2
1$:     mov -(r2), -(r3)
        sob r1, 1$
        mov #rowlink+NROW-1, r2 ; the links from r0 on move down
        mov r0, r1
        neg r1
        add #NROW-1, r1
3$:     movb -1(r2), (r2)
        dec r2
        sob r1, 3$
2$:     mov r0, r2              ; row r0, blank and unlinked
        clrb rowlink(r2)
        asl r2
        mov rows(r2), r2
        jsr pc, blank
        mov #NCOL, r0
4$:     mov r1, (r2)+
        sob r0, 4$
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Start and end of the cursor's logical line: r2 = first cell, r3 = last
logical: mov r1, -(sp)
        mov crow, r1
        tstb rowlink(r1)
        beq 1$
        dec r1
1$:     mov r1, r2
        asl r2
        mov rows(r2), r2
        cmp r1, #NROW-1
        bhis 2$
        tstb rowlink+1(r1)
        beq 2$
        inc r1
2$:     asl r1
        mov rows(r1), r3
        add #NCOL+NCOL-2, r3
        mov (sp)+, r1
        rts pc

; ------------------------------------------------------------- commands
ctl_none: rts pc

ctl_up:
        tst crow
        beq 1$
        dec crow
1$:     rts pc

ctl_down:
        jsr pc, cdown
        rts pc

ctl_left:
        tst ccol
        beq 1$
        dec ccol
        rts pc
1$:     tst crow
        beq 2$
        dec crow
        mov #NCOL-1, ccol
2$:     rts pc

ctl_right:
        inc ccol
        cmp ccol, #NCOL
        blo 1$
        clr ccol
        jsr pc, cdown
1$:     rts pc

ctl_home:
        clr crow
        clr ccol
        rts pc

ctl_color:
        mov #1, escstate
        rts pc

ctl_lit:
        mov #2, escstate
        rts pc

; 07: a 1 kHz beep for 6 frames (0.1 s)
ctl_bell:
        mov #1561., @#SOUND_FRQ        ; 25 MHz / 16 / 1000 - 1
        mov #12., @#SOUND_VOL
        mov #6, r1
1$:     mov @#VGA_FRM, r2
2$:     cmp r2, @#VGA_FRM
        beq 2$
        sob r1, 1$
        clr @#SOUND_VOL
        rts pc

; 08: backspace: move left (without leaving the logical line) and delete
ctl_bs:
        tst ccol
        bne 1$
        mov crow, r1
        tstb rowlink(r1)
        beq 2$
1$:     jsr pc, ctl_left
        jsr pc, ctl_del
2$:     rts pc

; 09: tab: to the next column that is a multiple of 8
ctl_tab:
        bis #7, ccol
        jsr pc, ctl_right
        rts pc

; 0A: new line: column 0 of the next row, which starts a logical line
ctl_nl:
        clr ccol
        jsr pc, cdown
        mov crow, r1
        clrb rowlink(r1)
        rts pc

; 0B: delete the character at the cursor; the rest of the logical line moves in
ctl_del: jsr pc, cell
        mov r2, r0
        jsr pc, logical         ; r3 = last cell
1$:     cmp r0, r3
        bhis 2$
        mov 2(r0), (r0)+
        br  1$
2$:     jsr pc, blank
        mov r1, (r3)
        rts pc

; 0C: clear the screen and move the cursor to the top left corner
ctl_cls:
        jsr pc, blank
        mov #VGA_SCREEN, r2
        mov #NROW*NCOL, r0
1$:     mov r1, (r2)+
        sob r0, 1$
        mov #rowlink, r2
        mov #NROW, r0
2$:     clrb (r2)+
        sob r0, 2$
        clr crow
        clr ccol
        rts pc

; 0D: carriage return: column 0
ctl_cr:
        clr ccol
        rts pc

; 0E: insert a space at the cursor; the rest of the logical line moves out
; (the last character is lost)
ctl_ins:
        jsr pc, logical         ; r3 = last cell
        jsr pc, cell
1$:     cmp r3, r2
        blos 2$
        mov -2(r3), (r3)
        sub #2, r3
        br  1$
2$:     jsr pc, blank
        mov r1, (r2)
        rts pc

; ---------------------------------------------------------------- cursor
; Visible (ink and background swapped) only while waiting for a key, and
; blinks with bit 5 of the frame counter (~0.5 s).
cur_blink:
        mov r0, -(sp)
        clr r0
        bit #40, @#VGA_FRM
        bne 1$
        inc r0
1$:     cmp r0, cur_on
        beq 2$
        jsr pc, cur_toggle
2$:     mov (sp)+, r0
        rts pc

cur_hide:
        tst cur_on
        beq 1$
        jsr pc, cur_toggle
1$:     rts pc

; Swap ink and background of the cursor's cell
cur_toggle:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        jsr pc, cell
        mov (r2), r0
        mov r0, r1
        bic #170377, r0         ; ink, in 11-8
        ash #4, r0
        bic #7777, r1           ; background, in 15-12
        ash #-4, r1
        bic #170000, r1
        bis r1, r0
        bic #177400, (r2)
        bis r0, (r2)
        com cur_on
        bic #177776, cur_on
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; ---------------------------------------------------------------- data
crow:   .word 0                 ; cursor
ccol:   .word 0
color:  .word COL_DEF           ; background (7-4) and ink (3-0)
outhook: .word 0                ; if not 0, p_putc goes there (the BASIC's SAVE)
escstate: .word 0               ; 1: expecting the color; 2: expecting a literal
cur_on: .word 0                 ; 1: the cursor is visible
rows:   .blkw NROW              ; address of each row
rowlink: .blkb NROW             ; 1: the row continues the previous one
        .even

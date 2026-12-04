; bio.s - Xyloni BASIC: input and output, screen, sound and memory

; PRINT [e] [; | , | TAB(n) | SPC(n)]...
        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  assign_str, ccol, color, comma, crow, edline_from, end_stmt, etype
        .globl  expr, expr_int, expr_str, e_syntax, e_value, f_point, item_str
        .globl  kb_break, kb_layout, k_key, linbuf, lparen, pl_stop, pnum, puts
        .globl  p_putc, rowlink, rparen, skip_sp, s_beep, s_char, s_cls, s_color
        .globl  s_doke, s_get, s_input, s_keyb, s_locate, s_plot, s_poke, s_print
        .globl  s_sound, s_sys, s_unplot, tmp_free, tmp_new, unchar, val_num, var_make
        .globl  xa_wback, xm_wb, xm_ww
        .text

s_print:
        mov #1, r4              ; 1: new line at the end
1$:     jsr pc, skip_sp
        beq 8$
        cmp r0, #':
        beq 8$
        cmp r0, #T_ELSE
        beq 8$
        cmp r0, #';
        bne 2$
        inc r5
        clr r4
        br  1$
2$:     cmp r0, #',             ; to the next 10-column zone
        bne 3$
        inc r5
        clr r4
21$:    mov #40, r0
        jsr pc, p_putc
        tst ccol
        beq 1$
        mov ccol, r1
        clr r0
        div #10., r0
        tst r1
        bne 21$
        br  1$
3$:     cmp r0, #T_TAB
        bne 4$
        inc r5
        jsr pc, expr_int
        jsr pc, rparen
        clr r4
        cmp r0, #NCOL-1
        ble 31$
        mov #NCOL-1, r0
31$:    cmp ccol, r0
        bge 1$
        mov r0, -(sp)
        mov #40, r0
        jsr pc, p_putc
        mov (sp)+, r0
        br  31$
4$:     cmp r0, #T_SPC
        bne 5$
        inc r5
        jsr pc, expr_int
        jsr pc, rparen
        clr r4
        mov r0, r1
        ble 1$
41$:    mov #40, r0
        jsr pc, p_putc
        sob r1, 41$
        br  1$
5$:     jsr pc, expr
        mov #1, r4
        tst etype
        bne 6$
        jsr pc, pnum
        br  1$
6$:     jsr pc, p_str
        jsr pc, tmp_free
        br  1$
8$:     tst r4
        beq 9$
        mov #12, r0
        jsr pc, p_putc
9$:     jmp end_stmt

; Write the string of descriptor R0
p_str:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov (r0), r1
        beq 2$
        mov 2(r0), r2
1$:     movb (r2)+, r0
        jsr pc, p_putc
        sob r1, 1$
2$:     mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; INPUT ["text" ;|,] v [, w...]
s_input:
        mov r5, inp_start
1$:     mov inp_start, r5
        jsr pc, skip_sp
        cmp r0, #'"
        bne 3$
        jsr pc, expr_str        ; the text
        jsr pc, p_str
        jsr pc, tmp_free
        jsr pc, skip_sp
        cmp r0, #';
        beq 2$
        cmp r0, #',
        bne 8$
        inc r5                  ; ',': without "? "
        br  4$
2$:     inc r5
3$:     mov #m_quest, r0
        jsr pc, puts
4$:     mov r5, inp_prog        ; the variables
        mov ccol, r1            ; what is typed starts at the cursor
        mov crow, r0
        tstb rowlink(r0)
        beq 41$
        add #NCOL, r1
41$:    mov #linbuf, r0
        jsr pc, edline_from
        mov #linbuf, inp_dat
5$:     mov inp_prog, r5        ; the next variable
        jsr pc, var_make
        mov r0, r4
        mov etype, r3
        mov r5, inp_prog
        mov inp_dat, r5         ; its value
        tst r3
        bne 6$
        jsr pc, val_num
        bcs 7$
        mov r0, (r4)
        jsr pc, xa_wback
        br  61$
6$:     jsr pc, item_str
        mov r4, r2
        jsr pc, assign_str
61$:    jsr pc, skip_sp
        beq 62$
        cmp r0, #',
        bne 7$
        inc r5
62$:    mov r5, inp_dat
        mov inp_prog, r5        ; more variables?
        jsr pc, skip_sp
        cmp r0, #',
        bne 9$
        inc r5
        mov r5, inp_prog
        mov inp_dat, r0
        tstb (r0)
        bne 5$                  ; data left
7$:     mov #m_redo, r0         ; too few or too many data, or not a number
        jsr pc, puts
        br  1$
8$:     jmp e_syntax
9$:     jmp end_stmt

; GET v: the key pressed, without waiting (0 or "" if none)
s_get:  jsr pc, var_make
        mov r0, r2
        jsr pc, k_key
        bcc 1$
        clr r0
1$:     tst etype
        bne 2$
        mov r0, (r2)
        jsr pc, xa_wback
        jmp end_stmt
2$:     clr r1
        tst r0
        beq 3$
        movb r0, unchar
        inc r1
3$:     mov r2, -(sp)
        mov #unchar, r2
        jsr pc, tmp_new
        mov (sp)+, r2
        jsr pc, assign_str
        jmp end_stmt

; CLS
s_cls:  mov #14, r0
        jsr pc, p_putc
        jmp end_stmt

; BEEP
s_beep: mov #7, r0
        jsr pc, p_putc
        jmp end_stmt

; LOCATE row, column (from 0)
s_locate:
        jsr pc, expr_int
        mov r0, r2
        jsr pc, comma
        jsr pc, expr_int
        cmp r2, #NROW
        bhis 8$
        cmp r0, #NCOL
        bhis 8$
        mov r2, crow
        mov r0, ccol
        jmp end_stmt
8$:     jmp e_value

; COLOR ink [, background]
s_color:
        jsr pc, expr_int
        cmp r0, #15.
        bhi 8$
        mov color, r2
        bic #17, r2
        bis r0, r2
        jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        cmp r0, #15.
        bhi 8$
        ash #4, r0
        bic #360, r2
        bis r0, r2
1$:     mov r2, color
        jmp end_stmt
8$:     jmp e_value

; CHAR code, r1, ..., r8: user-defined character (192-255)
s_char: jsr pc, expr_int
        sub #192., r0
        cmp r0, #63.
        bhi 8$
        asl r0
        asl r0
        asl r0
        mov r0, @#VGA_UADR
        mov #8., r2
1$:     jsr pc, comma
        jsr pc, expr_int
        mov r0, @#VGA_UDAT
        sob r2, 1$
        bis #VGA_UCH, @#VGA_CSR ; codes C0-FF are user-defined (keeps IE)
        jmp end_stmt
8$:     jmp e_value

; PLOT x, y [, ink] / UNPLOT x, y / POINT(x, y): points of 80 x 90 on the
; sextant characters (C0-FF: bit 0 top left, 1 top right, 2 middle left,
; 3 middle right, 4 bottom left, 5 bottom right) of the 40 x 30 screen. PLOT
; gives the cell the colours of COLOR (or that ink); a cell with any other
; character counts as empty. With the user characters on (CHAR), C0-FF are
; theirs.
s_plot: jsr pc, pt_xy           ; R1 = cell, R2 = bit
        mov color, r3
        jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        jsr pc, expr_int
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        cmp r0, #15.
        bhi 8$
        bic #17, r3
        bis r0, r3
1$:     jsr pc, pt_cell
        bis r2, r0
        bis #300, r0
        movb r0, (r1)
        movb r3, 1(r1)
        jmp end_stmt
8$:     jmp e_value

s_unplot:
        jsr pc, pt_xy
        jsr pc, pt_cell
        bic r2, r0
        bis #300, r0
        movb r0, (r1)
        jmp end_stmt

f_point:
        inc r5
        jsr pc, lparen
        jsr pc, pt_xy
        jsr pc, rparen
        jsr pc, pt_cell
        bit r2, r0
        beq 1$
        mov #1, r0
        rts pc
1$:     clr r0
        rts pc

; x, y -> R1 = address of the cell on the screen, R2 = the bit of the point
pt_xy:  jsr pc, expr_int
        cmp r0, #80.
        bhis 8$
        mov r0, -(sp)
        jsr pc, comma
        jsr pc, expr_int
        cmp r0, #90.
        bhis 8$
        mov r0, r1              ; row = y / 3, third = y mod 3
        clr r0
        div #3, r0
        mov r1, r2              ; bit = 1 << (2 third + x mod 2)
        asl r2
        mov (sp), r1
        bic #177776, r1
        add r1, r2
        mov #1, r1
        ash r2, r1
        mov r1, r2
        mul #40., r0            ; cell = 160000 + 2 (40 row + x / 2)
        mov (sp)+, r0
        asr r0
        add r0, r1
        asl r1
        add #VGA_SCREEN, r1
        rts pc
8$:     jmp e_value

; R0 = the points of the cell at R1 (0 if it is not a sextant)
pt_cell:
        movb (r1), r0
        bic #177400, r0
        cmp r0, #300
        blo 1$
        bic #300, r0
        rts pc
1$:     clr r0
        rts pc

; SOUND frequency, volume [, frames]: f in Hz (48 or more; 0 silences), volume
; 0-15; with frames (1/60 s), waits and then silences
s_sound:
        jsr pc, expr_int
        mov r0, r2
        jsr pc, comma
        jsr pc, expr_int
        cmp r0, #15.
        bhi 8$
        mov r0, r3
        clr r4
        jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        tst r0
        bmi 8$
        mov r0, r4
1$:     jsr pc, pl_stop         ; the same voice as PLAY: the music stops
        tst r2
        beq 3$
        bmi 8$
        mov #27, r0             ; 25 MHz / 16 = 1562500 = 27:153604
        mov #153604, r1
        div r2, r0
        bvs 8$
        dec r0
        mov r0, @#SOUND_FRQ
        mov r3, @#SOUND_VOL
        tst r4
        beq 9$
2$:     mov @#VGA_FRM, r0       ; wait R4 frames (Esc cuts it short)
21$:    tst kb_break
        bne 3$
        cmp r0, @#VGA_FRM
        beq 21$
        sob r4, 2$
3$:     clr @#SOUND_VOL
9$:     jmp end_stmt
8$:     jmp e_value

; POKE address, byte
s_poke: jsr pc, expr_int
        mov r0, r2
        jsr pc, comma
        jsr pc, expr_int
        jsr pc, xm_wb           ; (in the BANK, if there is one)
        jmp end_stmt

; DOKE address, word
s_doke: jsr pc, expr_int
        mov r0, r2
        jsr pc, comma
        jsr pc, expr_int
        bit #1, r2
        bne 8$
        jsr pc, xm_ww
        jmp end_stmt
8$:     jmp e_value

; SYS address: JSR PC to it (returns with RTS PC)
s_sys:  jsr pc, expr_int
        mov r5, -(sp)
        jsr pc, (r0)
        mov (sp)+, r5
        jmp end_stmt

; KEYB "ES" | "US"
s_keyb: jsr pc, expr_str
        jsr pc, tmp_free
        cmp (r0), #2
        bne 8$
        mov 2(r0), r1
        movb (r1)+, r2
        swab r2
        bisb (r1), r2
        clr r1
        cmp r2, #'E*400+'S
        beq 1$
        inc r1
        cmp r2, #'U*400+'S
        bne 8$
1$:     mov r1, kb_layout
        jmp end_stmt
8$:     jmp e_value

; ---------------------------------------------------------------- data
inp_start: .word 0
inp_prog: .word 0
inp_dat: .word 0
m_quest: .asciz /? /
m_redo: .ascii /?REDO FROM START/
        .byte 12, 0
        .even

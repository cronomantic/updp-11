; basic.s - uPDP-11 BASIC: main loop, lines, errors and control flow
;
; Signed 16-bit integers, dynamic strings, long names (8 letters), English
; keywords (docs/basic.md). Registers: R5 points to the text being interpreted
; (always); the result of an expression goes in R0 with ETYPE = 0 (integer) or
; ETYPE = 1 (R0 = address of a string descriptor: length, address).
;
; Memory: the program from txtbeg (lines [link][number][tokenized text][0],
; word aligned; ends with a 0 link), then the simple variables (vartab), the
; arrays (arytab-aryend) and the free gap; strings grow down from STRTOP
; (frestr); the CPU stack (with the FOR and GOSUB frames), from STACK to STRTOP.


        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  t_bus, error
        .globl  aryend, arytab, assign_str, autoboot, basic, ccol, clear_vars
        .globl  comma, cont_line, crunch, data_str, detok, edline_from, end_stmt
        .globl  errjmp, etype, expect_c, expr_int, e_badfile, e_device, e_div0
        .globl  e_file, e_full, e_long, e_mem, e_name, e_ovfl, e_subscr, e_syntax
        .globl  e_type, e_unavail, e_value, find_arr, fresh_line, frestr, getname
        .globl  bg_init, g_reclip, run_file, indices, ins_line, is_digit, is_letter, kb_break
        .globl  linbuf, lparen, make_arr, outhook, snd_stop, pnum_u, puts, p_putc
        .globl  rd_top, ready, rparen, run_all, seed, skip_sp, sm_new, bs_stop
        .globl  s_bank, s_beep, s_blit, s_box, s_char, s_circle, s_clip, s_cls
        .globl  s_color, s_dir, s_doke, s_gcls, s_gcolor, s_get, s_gload, s_gsave
        .globl  s_input, s_keyb, s_kill, s_let, s_line, s_load, s_locate, s_page
        .globl  s_paint, s_palette, s_play, s_pload, s_plot, s_poke, s_print, s_psave
        .globl  s_pset, s_save, s_screen, s_serve, s_show, s_sload, s_sound, s_splay
        .globl  s_srate, s_sstop, s_svol, s_sys, s_tilemap, s_tput, s_unplot, s_vsync
        .globl  tmpsp, tokbuf, txtbeg, txtend, val_num, vartab, var_make, vname
        .globl  xa_wback, xdim, xm_off, xpend, xwcell
        .text

kwtab:  .asciz /END/
        .asciz /FOR/
        .asciz /NEXT/
        .asciz /DATA/
        .asciz /INPUT/
        .asciz /DIM/
        .asciz /READ/
        .asciz /LET/
        .asciz /GOTO/
        .asciz /RUN/
        .asciz /IF/
        .asciz /RESTORE/
        .asciz /GOSUB/
        .asciz /RETURN/
        .asciz /REM/
        .asciz /STOP/
        .asciz /ON/
        .asciz /PRINT/
        .asciz /LIST/
        .asciz /NEW/
        .asciz /CONT/
        .asciz /CLS/
        .asciz /LOCATE/
        .asciz /COLOR/
        .asciz /CHAR/
        .asciz /SOUND/
        .asciz /BEEP/
        .asciz /POKE/
        .asciz /DOKE/
        .asciz /SYS/
        .asciz /SAVE/
        .asciz /LOAD/
        .asciz /DIR/
        .asciz /KILL/
        .asciz /GET/
        .asciz /KEYB/
        .asciz /PLOT/
        .asciz /UNPLOT/
        .asciz /PLAY/
        .asciz /BANK/
        .asciz /SERVE/
        .asciz /SCREEN/
        .asciz /PAGE/
        .asciz /PALETTE/
        .asciz /GCOLOR/
        .asciz /GCLS/
        .asciz /PSET/
        .asciz /LINE/
        .asciz /BOX/
        .asciz /CIRCLE/
        .asciz /BLIT/
        .asciz /CLIP/
        .asciz /SHOW/
        .asciz /VSYNC/
        .asciz /GLOAD/
        .asciz /SLOAD/
        .asciz /SPLAY/
        .asciz /SSTOP/
        .asciz /SVOL/
        .asciz /SRATE/
        .asciz /PLOAD/
        .asciz /TILEMAP/
        .asciz /TPUT/
        .asciz /GSAVE/
        .asciz /PSAVE/
        .asciz /PAINT/
        .asciz /ELSE/
        .asciz /THEN/
        .asciz /TO/
        .asciz /STEP/
        .asciz /TAB(/
        .asciz /SPC(/
        .asciz /AND/
        .asciz /OR/
        .asciz /NOT/
        .asciz /XOR/
        .asciz /MOD/
        .asciz /ABS/
        .asciz /SGN/
        .asciz /RND/
        .asciz /PEEK/
        .asciz /DEEK/
        .asciz /LEN/
        .asciz /LEFT$/
        .asciz /MID$/
        .asciz /RIGHT$/
        .asciz /CHR$/
        .asciz /ASC/
        .asciz /STR$/
        .asciz /VAL/
        .asciz /HEX$/
        .asciz /OCT$/
        .asciz /FRE/
        .asciz /TIME/
        .asciz /POINT/
        .asciz /PIXEL/
        .asciz /EXITCODE/
        .byte 0
        .even

stmtab: .word s_end, s_for, s_next, s_data, s_input, s_dim, s_read, s_let
        .word s_goto, s_run, s_if, s_restore, s_gosub, s_return, s_rem, s_stop
        .word s_on, s_print, s_list, s_new, s_cont, s_cls, s_locate, s_color
        .word s_char, s_sound, s_beep, s_poke, s_doke, s_sys, s_save, s_load
        .word s_dir, s_kill, s_get, s_keyb, s_plot, s_unplot, s_play, s_bank, s_serve
        .word s_screen, s_page, s_palette, s_gcolor, s_gcls, s_pset, s_line, s_box
        .word s_circle, s_blit, s_clip, s_show, s_vsync, s_gload
        .word s_sload, s_splay, s_sstop, s_svol, s_srate, s_pload
        .word s_tilemap, s_tput, s_gsave, s_psave, s_paint
        .word s_else

; ------------------------------------------------------------- startup
basic:  mov #STACK, sp
        mov #4, r0              ; bus errors and illegal instructions
        mov #t_bus, (r0)+
        mov #340, (r0)+
        mov #t_illegal, @#10
        mov #340, @#12
        mov @#VGA_FRM, seed
        bis #1, seed
        clr @#txtbeg            ; empty program
        mov #txtbeg, txtend
        jsr pc, clear_vars
        mov #m_welcome, r0
        jsr pc, puts
        mov frestr, r0
        sub aryend, r0
        jsr pc, pnum_u
        mov #m_free, r0
        jsr pc, puts
        jsr pc, bg_init         ; the GPU's drawing state (bgfx.s)
        jsr pc, sm_new          ; no samples, the voices stopped (sample.s)
        jmp autoboot            ; BOOT program (storage.s), then READY.

; ------------------------------------------------------------- "READY."
ready:  mov #STACK, sp
        clr curlin
        clr tmpsp
        jsr pc, fresh_line
        mov #m_ready, r0
        jsr pc, puts
cmdloop: mov #STACK, sp
        clr curlin
        clr tmpsp
        mov #linbuf, r0
        clr r1
        jsr pc, edline_from
        clr kb_break            ; Esc while typing does not count
        jsr pc, crunch          ; r0 = line number, or -1
        cmp r0, #-1
        beq 2$
        jsr pc, ins_line
        br  cmdloop
2$:     tstb tokbuf
        beq cmdloop
        mov #tokbuf, r5         ; direct mode
        jmp next_stmt

; Move to a new line if the cursor is not in column 0
fresh_line:
        tst ccol
        beq 1$
        mov r0, -(sp)
        mov #12, r0
        jsr pc, p_putc
        mov (sp)+, r0
1$:     rts pc

; --------------------------------------------------------------- errors
e_syntax: mov #1, r0
        br  error
e_mem:  mov #2, r0
        br  error
e_undef: mov #3, r0
        br  error
e_ret:  mov #4, r0
        br  error
e_next: mov #5, r0
        br  error
e_data: mov #6, r0
        br  error
e_value: mov #7, r0
        br  error
e_ovfl: mov #8., r0
        br  error
e_div0: mov #9., r0
        br  error
e_type: mov #10., r0
        br  error
e_subscr: mov #11., r0
        br  error
e_dim:  mov #12., r0
        br  error
e_long: mov #13., r0
        br  error
e_cont: mov #14., r0
        br  error
e_unavail: mov #15., r0
        br  error
e_name: mov #16., r0
        br  error
e_file: mov #19., r0
        br  error
e_device: mov #20., r0
        br  error
e_full: mov #21., r0
        br  error
e_badfile: mov #22., r0
        br  error

t_bus:  mov #17., r0
        br  error
t_illegal: mov #18., r0

; Error r0: message (and the line, if a program is running) and "READY."
error:  mov #STACK, sp
        mtps #0
        clr outhook             ; SAVE stopped half way: back to the screen
        clr @#SPI0_CSR          ; and no SPI device left selected
        tst errjmp              ; an error that is expected (autoboot): quietly there
        beq 5$
        mov errjmp, r0
        clr errjmp
        jmp (r0)
5$:     jsr pc, xm_off          ; page 5 back on its frame (xmem.s)
        clr xdim
        clr xpend
        jsr pc, snd_stop         ; the music stops
        jsr pc, bs_stop         ; and the samples' voices
        mov r0, -(sp)           ; (the error's number)
        jsr pc, g_reclip        ; (GLOAD, SLOAD: the GPU's CLIP back)
        mov (sp)+, r0
        clr tmpsp
        clr cont_line
        mov r0, r1
        jsr pc, fresh_line
        mov #'?, r0
        jsr pc, p_putc
        mov #m_err, r0          ; message r1 (from 1 on)
1$:     dec r1
        beq 3$
2$:     tstb (r0)+
        bne 2$
        br  1$
3$:     jsr pc, puts
        jsr pc, in_line
        jmp ready

; " IN N" if a program line is being executed
in_line:
        tst curlin
        beq 1$
        mov #m_in, r0
        jsr pc, puts
        mov curlin, r0
        mov 2(r0), r0
        jsr pc, pnum_u
1$:     rts pc

; Esc during a program, or STOP: "BREAK IN N"; CONT resumes
stopped: mov curlin, cont_line
        mov r5, cont_txt
        clr kb_break
        jsr pc, snd_stop
        jsr pc, bs_stop
        jsr pc, fresh_line
        mov #m_break, r0
        jsr pc, puts
        jsr pc, in_line
        jmp ready

; ------------------------------------------------------------ execution
; next_stmt: execute the statement at R5; end_stmt: after a statement;
; end_line: the next program line (or "READY." in direct mode)
next_stmt:
        tst kb_break
        bne stopped
        clr tmpsp
        jsr pc, skip_sp
        beq end_line
        cmp r0, #':
        bne 1$
        inc r5
        br  next_stmt
1$:     cmp r0, #T_END
        blo 2$
        cmp r0, #T_ELSE
        bhi 3$
        inc r5
        sub #T_END, r0
        asl r0
        jmp @stmtab(r0)
2$:     jsr pc, is_letter       ; implicit LET
        bcs 3$
        jmp s_let
3$:     jmp e_syntax

end_stmt:
        jsr pc, skip_sp
        beq end_line
        cmp r0, #':
        bne 1$
        inc r5
        br  next_stmt
1$:     cmp r0, #T_ELSE         ; after the THEN part of an IF: skip the rest
        beq end_line
        jmp e_syntax

end_line:
        mov curlin, r0
        beq 2$                  ; direct mode
        mov (r0), r0            ; the next one
        tst (r0)
        beq 1$                  ; end of the program
        mov r0, curlin
        mov r0, r5
        add #4, r5
        br  next_stmt
1$:     clr cont_line
2$:     jmp ready

; ------------------------------------------------------ text: utilities
; Skip the spaces at R5; R0 = the byte (unsigned), Z = 1 at the end
skip_sp:
        cmpb (r5), #40
        bne 1$
        inc r5
        br  skip_sp
1$:     movb (r5), r0
        bic #177400, r0
        rts pc

; Expect the character R1 (after spaces) and skip it; otherwise error. Keeps R0
expect_c:
        mov r0, -(sp)
        jsr pc, skip_sp
        cmp r0, r1
        bne 1$
        inc r5
        mov (sp)+, r0
        rts pc
1$:     jmp e_syntax

comma:  mov r1, -(sp)
        mov #',, r1
        jsr pc, expect_c
        mov (sp)+, r1
        rts pc

lparen: mov r1, -(sp)
        mov #'(, r1
        jsr pc, expect_c
        mov (sp)+, r1
        rts pc

rparen: mov r1, -(sp)
        mov #'), r1
        jsr pc, expect_c
        mov (sp)+, r1
        rts pc

; C = 0 if R0 is a letter A-Z
is_letter:
        cmp r0, #'A
        blo 1$
        cmp r0, #'Z
        bhi 1$
        clc
        rts pc
1$:     sec
        rts pc

; C = 0 if R0 is a digit
is_digit:
        cmp r0, #'0
        blo 1$
        cmp r0, #'9
        bhi 1$
        clc
        rts pc
1$:     sec
        rts pc

; Line number at R5 (decimal, unsigned) -> R0; C = 1 if there is none
get_lnum:
        jsr pc, skip_sp
        jsr pc, is_digit
        bcs 9$
        mov r1, -(sp)
        clr r1
1$:     movb (r5), r0
        bic #177400, r0
        jsr pc, is_digit
        bcs 2$
        inc r5
        sub #'0, r0
        mul #10., r1            ; r1 = r1 x 10 (16 bits)
        bcs 3$
        add r0, r1
        bcs 3$
        br  1$
2$:     mov r1, r0
        mov (sp)+, r1
        clc
9$:     rts pc
3$:     jmp e_ovfl

; Find line R0 -> R0 = its address; error if it does not exist
find_line:
        jsr pc, find_pos
        tst (r1)
        beq 1$
        cmp 2(r1), r0
        bne 1$
        mov r1, r0
        rts pc
1$:     jmp e_undef

; R1 = the first line with number >= R0 (or the end of the program)
find_pos:
        mov #txtbeg, r1
1$:     tst (r1)
        beq 2$
        cmp 2(r1), r0
        bhis 2$
        mov (r1), r1
        br  1$
2$:     rts pc

; ------------------------------------------------------------- tokenize
; crunch: linbuf -> tokbuf. R0 = line number, or -1 if there is none
crunch: mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r5, -(sp)
        mov #linbuf, r5
        mov #-1, lnum
        jsr pc, skip_sp
        jsr pc, is_digit
        bcs 1$
        jsr pc, get_lnum
        mov r0, lnum
        jsr pc, skip_sp
1$:     mov #tokbuf, r2
2$:     movb (r5), r0
        bic #177400, r0
        beq 20$
        cmp r0, #'"
        bne 4$
        movb (r5)+, (r2)+       ; string: copied as is up to the closing quote
3$:     movb (r5), r0
        beq 2$
        movb (r5)+, (r2)+
        cmp r0, #'"
        bne 3$
        br  2$
4$:     cmp r0, #'?             ; ? = PRINT
        bne 5$
        inc r5
        movb #T_PRINT, (r2)+
        br  2$
5$:     cmp r0, #'a             ; lower case to upper case
        blo 6$
        cmp r0, #'z
        bhi 6$
        sub #40, r0
        movb r0, (r5)
6$:     jsr pc, is_letter
        bcc 7$
        movb (r5)+, (r2)+       ; other character: copied as is
        br  2$
7$:     jsr pc, getword         ; R3 = end of the word
        jsr pc, find_kw         ; R0 = token or 0
        tst r0
        bne 8$
11$:    movb (r5)+, (r2)+       ; not a keyword: copy it
        cmp r5, r3
        blo 11$
        br  2$
8$:     movb r0, (r2)+
        mov r3, r5
        cmp r0, #T_REM          ; REM: the rest, as is
        bne 9$
12$:    movb (r5)+, (r2)+
        bne 12$
        br  21$
9$:     cmp r0, #T_DATA         ; DATA: as is up to ':' outside quotes
        bne 2$
        clr r4
13$:    movb (r5), r0
        beq 2$
        cmp r0, #'"
        bne 14$
        com r4
14$:    tst r4
        bne 15$
        cmp r0, #':
        beq 2$
15$:    movb (r5)+, (r2)+
        br  13$
20$:    clrb (r2)+
21$:    mov lnum, r0
        mov (sp)+, r5
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; Word at R5: letters and digits (to upper case) and an optional $ -> R3 = its end
getword:
        mov r5, r3
1$:     movb (r3), r0
        bic #177400, r0
        cmp r0, #'a
        blo 2$
        cmp r0, #'z
        bhi 2$
        sub #40, r0
        movb r0, (r3)
2$:     jsr pc, is_letter
        bcc 3$
        jsr pc, is_digit
        bcs 4$
3$:     inc r3
        br  1$
4$:     cmp r0, #'$
        bne 5$
        inc r3
5$:     rts pc

; Is the word R5..R3 a keyword? R0 = token, or 0. Those ending in '(' (TAB(,
; SPC() require that character after the word (and R3 includes it)
find_kw:
        mov r1, -(sp)
        mov r4, -(sp)
        mov #kwtab, r1
        mov #T_END, r0
1$:     tstb (r1)
        beq 8$                  ; end of the table
        mov r5, r4
2$:     cmp r4, r3
        beq 4$                  ; whole word compared
        cmpb (r1)+, (r4)+
        beq 2$
3$:     tstb (r1)+              ; to the next one
        bne 3$
        inc r0
        br  1$
4$:     tstb (r1)
        beq 9$                  ; equal and of the same length
        cmpb (r1), #'(
        bne 3$
        tstb 1(r1)
        bne 3$
        cmpb (r3), #'(
        bne 3$
        inc r3                  ; TAB( and SPC(: with the parenthesis
        br  9$
8$:     clr r0
9$:     mov (sp)+, r4
        mov (sp)+, r1
        rts pc

; ------------------------------------------------------- lines: storing
; ins_line: line R0 with the text in tokbuf (empty: delete it)
ins_line:
        mov r0, r4              ; number
        clr cont_line
        jsr pc, find_pos        ; R1 = position
        tst (r1)
        beq 2$
        cmp 2(r1), r4
        bne 2$
        mov (r1), r2            ; already exists: delete it
        mov r1, r3
        mov txtend, r0
        add #2, r0              ; end of what is moved
1$:     mov (r2)+, (r3)+
        cmp r2, r0
        blo 1$
        jsr pc, relink
2$:     tstb tokbuf
        beq 9$                  ; only the number: delete
        mov #tokbuf, r2         ; length of the new line: 4 + text + 0, even
3$:     tstb (r2)+
        bne 3$
        sub #tokbuf, r2
        inc r2
        bic #1, r2
        add #4, r2
        mov txtend, r0          ; does it fit?
        add r2, r0
        cmp r0, #STRTOP-400
        bhis 8$
        mov txtend, r3          ; move [R1, txtend+2) up
        add #2, r3
        mov r3, r0
        add r2, r0
4$:     mov -(r3), -(r0)
        cmp r3, r1
        bhi 4$
        mov #1, (r1)+           ; provisional link (not 0)
        mov r4, (r1)+
        mov #tokbuf, r0
5$:     movb (r0)+, (r1)+
        bne 5$
        jsr pc, relink
9$:     jsr pc, clear_vars
        rts pc
8$:     jsr pc, relink
        jmp e_mem

; Rebuild the line links and txtend
relink:
        mov r0, -(sp)
        mov r1, -(sp)
        mov #txtbeg, r1
1$:     tst (r1)
        beq 3$
        mov r1, r0
        add #4, r0
2$:     tstb (r0)+
        bne 2$
        inc r0
        bic #1, r0
        mov r0, (r1)
        mov r0, r1
        br  1$
3$:     mov r1, txtend
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Clear the variables, arrays, strings and DATA pointer
clear_vars: mov txtend, r0
        add #2, r0
        mov r0, vartab
        mov r0, arytab
        mov r0, aryend
        mov #STRTOP, frestr
        mov #RD_BLKS, rd_top    ; the big arrays go (xmem.s)
        clr xpend
        clr tmpsp
        mov #txtbeg, datlin
        mov #txtbeg+4, datptr
        clr datmode
        rts pc

; ----------------------------------------------------------- statements
s_end:  clr cont_line
        jmp ready

s_stop: jmp stopped

s_rem:
s_else: jmp end_line

s_new:  clr @#txtbeg
        mov #txtbeg, txtend
        jsr pc, clear_vars
        jsr pc, sm_new
        clr cont_line
        jmp ready

s_cont: mov cont_line, r0
        beq 1$
        mov r0, curlin
        mov cont_txt, r5
        jmp next_stmt
1$:     jmp e_cont

; RUN [n], RUN "NAME" (a file: run_file, storage.s)
s_run:  jsr pc, skip_sp
        beq 1$
        cmp r0, #':
        beq 1$
        cmp r0, #T_ELSE
        beq 1$
        jsr pc, is_digit
        bcc 1$
        jmp run_file
1$:     jsr pc, clear_vars
        jsr pc, bs_stop
        clr cont_line
        mov #STACK, sp
        jsr pc, get_lnum
        bcs run_all
        jsr pc, find_line
        br  run_at
run_all: mov #txtbeg, r0        ; from the first line (also autoboot)
        tst (r0)
        bne run_at
        jmp ready
run_at: mov r0, curlin
        mov r0, r5
        add #4, r5
        jmp next_stmt

; GOTO n
s_goto: jsr pc, get_lnum
        bcc goto_line
        jmp e_syntax
goto_line: jsr pc, find_line
        mov r0, curlin
        mov r0, r5
        add #4, r5
        jmp next_stmt

; GOSUB n: frame [text after the statement][line][1]
s_gosub:
        jsr pc, get_lnum
        bcs 1$
        jsr pc, stack_ok
        mov r5, -(sp)
        mov curlin, -(sp)
        mov #1, -(sp)
        br  goto_line
1$:     jmp e_syntax

stack_ok:
        cmp sp, #STKMIN
        blos 1$
        rts pc
1$:     jmp e_mem

; RETURN: pop frames up to the GOSUB one
s_return:
1$:     cmp sp, #STACK
        bhis 3$
        cmp (sp), #1
        beq 2$
        add #12., sp            ; a FOR frame
        br  1$
2$:     tst (sp)+
        mov (sp)+, curlin
        mov (sp)+, r5
        jmp end_stmt
3$:     jmp e_ret

; FOR v = a TO b [STEP s]: frame [text][line][step][limit][variable][2]
s_for:  jsr pc, var_make        ; R0 = the variable
        tst etype
        bne 9$
        cmp r0, #xwcell         ; not an element of a big array
        beq 9$
        mov r0, r4
        mov #'=, r1
        jsr pc, expect_c
        jsr pc, expr_int
        mov r0, (r4)
        jsr pc, skip_sp
        cmp r0, #T_TO
        bne 8$
        inc r5
        jsr pc, expr_int
        mov r0, r2              ; limit
        mov #1, r3              ; step
        jsr pc, skip_sp
        cmp r0, #T_STEP
        bne 1$
        inc r5
        jsr pc, expr_int
        mov r0, r3
1$:     mov sp, r1              ; is there a FOR on the same variable? drop it
2$:     cmp r1, #STACK
        bhis 5$
        cmp (r1), #1
        beq 5$
        cmp 2(r1), r4
        beq 3$
        add #12., r1
        br  2$
3$:     add #12., r1
        mov r1, sp
5$:     jsr pc, stack_ok
        jsr pc, skip_sp         ; the frame points to the end of the statement
        mov r5, -(sp)
        mov curlin, -(sp)
        mov r3, -(sp)
        mov r2, -(sp)
        mov r4, -(sp)
        mov #2, -(sp)
        jmp end_stmt
8$:     jmp e_syntax
9$:     jmp e_type

; NEXT [v[,w...]]
s_next: clr r4                  ; variable (0: that of the last FOR)
        jsr pc, skip_sp
        jsr pc, is_letter
        bcs 1$
        jsr pc, var_make
        tst etype
        bne 9$
        cmp r0, #xwcell
        beq 9$
        mov r0, r4
1$:     cmp sp, #STACK           ; find the frame
        bhis 8$
        cmp (sp), #2
        bne 8$
        tst r4
        beq 2$
        cmp 2(sp), r4
        beq 2$
        add #12., sp            ; a FOR on another variable: close it
        br  1$
2$:     mov 2(sp), r0           ; the variable
        mov 6(sp), r1           ; step
        add r1, (r0)
        bvs 4$                  ; leaves the integer range: done
        mov (r0), r0
        tst r1
        bmi 3$
        cmp r0, 4(sp)
        bgt 4$
        br  5$
3$:     cmp r0, 4(sp)
        blt 4$
5$:     mov 10(sp), curlin      ; another iteration
        mov 12(sp), r5
        jmp end_stmt
4$:     add #12., sp            ; done
        jsr pc, skip_sp
        cmp r0, #',
        bne 6$
        inc r5
        jsr pc, skip_sp
        br  s_next
6$:     jmp end_stmt
8$:     jmp e_next
9$:     jmp e_type

; IF e THEN ... [ELSE ...]
s_if:   jsr pc, expr_int
        mov r0, r4
        jsr pc, skip_sp
        cmp r0, #T_THEN
        beq 1$
        cmp r0, #T_GOTO
        bne 8$
        tst r4                  ; IF e GOTO n
        beq 3$
        inc r5
        jmp s_goto
1$:     inc r5
        tst r4
        beq 3$
2$:     jsr pc, skip_sp         ; true: a number is GOTO; otherwise statements
        jsr pc, is_digit
        bcs 21$
        jmp s_goto
21$:    jmp next_stmt
3$:     movb (r5), r0           ; false: look for ELSE in the line
        bic #177400, r0
        beq 6$
        inc r5
        cmp r0, #'"
        bne 4$
41$:    movb (r5), r0
        beq 6$
        inc r5
        cmp r0, #'"
        bne 41$
        br  3$
4$:     cmp r0, #T_ELSE
        bne 3$
        br  2$
6$:     jmp end_line
8$:     jmp e_syntax

; ON e GOTO|GOSUB n1, n2...
s_on:   jsr pc, expr_int
        mov r0, r4
        jsr pc, skip_sp
        mov r0, r3              ; GOTO or GOSUB
        cmp r0, #T_GOTO
        beq 1$
        cmp r0, #T_GOSUB
        bne 8$
1$:     inc r5
        clr r2                  ; the chosen number (0: none)
2$:     jsr pc, get_lnum
        bcs 8$
        dec r4
        bne 3$
        mov r0, r2
3$:     jsr pc, skip_sp
        cmp r0, #',
        bne 4$
        inc r5
        br  2$
4$:     tst r2                  ; out of range: continue
        bne 5$
        jmp end_stmt
5$:     mov r2, r0
        cmp r3, #T_GOSUB
        bne 6$
        jsr pc, stack_ok
        mov r5, -(sp)
        mov curlin, -(sp)
        mov #1, -(sp)
6$:     jmp goto_line
8$:     jmp e_syntax

; LIST [a][-[b]]
s_list: clr r3                  ; from
        mov #-1, r4             ; to
        jsr pc, get_lnum
        bcs 1$
        mov r0, r3
        mov r0, r4
1$:     jsr pc, skip_sp
        cmp r0, #'-
        bne 3$
        inc r5
        mov #-1, r4
        jsr pc, get_lnum
        bcs 3$
        mov r0, r4
3$:     mov #txtbeg, r2
4$:     tst (r2)
        beq 9$
        tst kb_break
        bne 9$
        cmp 2(r2), r3
        blo 7$
        cmp 2(r2), r4
        bhi 9$
        mov 2(r2), r0
        jsr pc, pnum_u
        mov #40, r0
        jsr pc, p_putc
        mov r2, r1
        add #4, r1
        jsr pc, detok
        mov #12, r0
        jsr pc, p_putc
7$:     mov (r2), r2
        br  4$
9$:     clr kb_break
        jmp ready

; Print the tokenized text at R1 (up to the 0)
detok:  mov r2, -(sp)
        clr r2                  ; 1: inside quotes; 2: after REM
1$:     movb (r1)+, r0
        bic #177400, r0
        beq 9$
        tst r2
        bne 5$
        cmp r0, #T_END
        blo 5$
        cmp r0, #T_REM
        bne 2$
        mov #2, r2
2$:     mov r1, -(sp)           ; keyword
        mov #kwtab, r1
        sub #T_END, r0
3$:     dec r0
        bmi 4$
31$:    tstb (r1)+
        bne 31$
        br  3$
4$:     mov r1, r0
        jsr pc, puts
        mov (sp)+, r1
        br  1$
5$:     cmp r0, #'"
        bne 6$
        cmp r2, #2
        beq 6$
        com r2                  ; enter or leave the quotes
        bic #177776, r2
6$:     cmp r0, #20             ; 00-0F: literal
        bhis 7$
        mov r0, -(sp)
        mov #17, r0
        jsr pc, p_putc
        mov (sp)+, r0
7$:     jsr pc, p_putc
        br  1$
9$:     mov (sp)+, r2
        rts pc

; DATA: skip to the end of the statement
s_data: clr r1
1$:     movb (r5), r0
        beq 3$
        cmp r0, #'"
        bne 2$
        com r1
2$:     tst r1
        bne 21$
        cmp r0, #':
        beq 3$
21$:    inc r5
        br  1$
3$:     jmp end_stmt

; RESTORE [n]
s_restore:
        jsr pc, get_lnum
        bcs 1$
        jsr pc, find_line
        br  2$
1$:     mov #txtbeg, r0
2$:     mov r0, datlin
        add #4, r0
        mov r0, datptr
        clr datmode
        jmp end_stmt

; READ v[, w...]
s_read: jsr pc, var_make
        mov r0, r4              ; destination
        mov etype, r3
        mov r5, -(sp)           ; the program text, while the DATA item is read
        jsr pc, next_datum      ; R5 = the DATA item
        tst r3
        bne 2$
        jsr pc, val_num         ; integer (signed)
        bcs 7$
        mov r0, (r4)
        jsr pc, xa_wback
        br  3$
2$:     jsr pc, data_str        ; R0 = descriptor
        mov r4, r2
        jsr pc, assign_str
3$:     jsr pc, skip_sp         ; after the item: ',' continues; otherwise another DATA
        cmp r0, #',
        bne 4$
        inc r5
        mov r5, datptr
        mov #1, datmode
        br  5$
4$:     mov r5, datptr
        clr datmode
5$:     mov (sp)+, r5
        jsr pc, skip_sp
        cmp r0, #',
        bne 6$
        inc r5
        br  s_read
6$:     jmp end_stmt
7$:     mov datlin, curlin      ; the error, in the DATA line
        jmp e_syntax

; R5 = the next DATA item (searching for DATA if needed)
next_datum: mov datptr, r5
        tst datmode
        bne 9$
1$:     movb (r5), r0           ; look for a DATA
        bic #177400, r0
        bne 2$
        mov datlin, r0          ; end of line: the next one
        mov (r0), r0
        tst (r0)
        beq 8$
        mov r0, datlin
        mov r0, r5
        add #4, r5
        br  1$
2$:     inc r5
        cmp r0, #'"
        bne 3$
21$:    movb (r5), r0
        beq 1$
        inc r5
        cmp r0, #'"
        bne 21$
        br  1$
3$:     cmp r0, #T_REM          ; REM: the rest of the line does not count
        bne 4$
31$:    tstb (r5)+
        bne 31$
        dec r5
        br  1$
4$:     cmp r0, #T_DATA
        bne 1$
        mov #1, datmode
9$:     rts pc
8$:     jmp e_data

; DIM a(n[,m...])[, b$(...)...]
s_dim:  clr dimbk
        jsr pc, skip_sp
        cmp r0, #T_BANK         ; DIM BANK: in the extra memory (xmem.s)
        bne s_dim1
        inc r5
        mov #1, dimbk
s_dim1: jsr pc, skip_sp
        jsr pc, is_letter
        bcs 8$
        jsr pc, getname         ; vname
        jsr pc, skip_sp
        cmp r0, #'(
        bne 8$
        jsr pc, find_arr
        bcc 7$                  ; already exists
        mov vname, -(sp)        ; the sizes may use other variables
        mov vname+2, -(sp)
        mov vname+4, -(sp)
        mov vname+6, -(sp)
        mov etype, -(sp)
        jsr pc, indices         ; R1 = how many; the values, in idx
        mov (sp)+, etype
        mov (sp)+, vname+6
        mov (sp)+, vname+4
        mov (sp)+, vname+2
        mov (sp)+, vname
        mov #1, r2              ; DIM n: from 0 to n
        mov dimbk, xdim         ; (not while the subscripts were evaluated)
        jsr pc, make_arr
        clr xdim
        jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        br  s_dim1
1$:     jmp end_stmt
7$:     jmp e_dim
8$:     jmp e_syntax

; ----------------------------------------------------------------- data
txtend: .word 0                 ; the 0 link at the end of the program
vartab: .word 0
dimbk:  .word 0                 ; 1: DIM BANK
arytab: .word 0
aryend: .word 0
frestr: .word 0                 ; the lowest string
curlin: .word 0                 ; line being executed (0: direct mode)
cont_line: .word 0              ; for CONT (0: not possible)
cont_txt: .word 0
datlin: .word 0                 ; READ: line and position
datptr: .word 0
datmode: .word 0                ; 1: datptr is on an item
lnum:   .word 0
seed: .word 1                   ; RND

m_welcome: .byte 14, 6, 036
        .ascii /uPDP-11 BASIC/
        .byte 6, 037, 12, 0
m_free: .ascii / BYTES FREE/
        .byte 12, 0
m_ready: .ascii /READY./
        .byte 12, 0
m_in:   .asciz / IN /
m_break: .asciz /BREAK/
m_err:  .asciz /SYNTAX ERROR/
        .asciz /OUT OF MEMORY/
        .asciz /UNDEFINED LINE/
        .asciz /RETURN WITHOUT GOSUB/
        .asciz /NEXT WITHOUT FOR/
        .asciz /OUT OF DATA/
        .asciz /ILLEGAL QUANTITY/
        .asciz /OVERFLOW/
        .asciz /DIVISION BY ZERO/
        .asciz /TYPE MISMATCH/
        .asciz /BAD SUBSCRIPT/
        .asciz /REDIM'D ARRAY/
        .asciz /STRING TOO LONG/
        .asciz /CAN'T CONTINUE/
        .asciz /NOT AVAILABLE/
        .asciz /NAME TOO LONG/
        .asciz /BUS ERROR/
        .asciz /ILLEGAL INSTRUCTION/
        .asciz /FILE NOT FOUND/
        .asciz /DEVICE ERROR/
        .asciz /DISK FULL/
        .asciz /BAD FILE/
        .even

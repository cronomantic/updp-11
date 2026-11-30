; storage.s - BASIC programs on the flash, the microSD and the RAM: disk:
; SAVE, LOAD, DIR and KILL. The files themselves are stcore.s (shared with the
; support libraries of tools/conv6502.py); docs/basic.md section 7.

; The file name in the string at descriptor R0 -> st_dev and stname (st_sname)
st_name:
        mov r1, -(sp)
        mov r2, -(sp)
        mov (r0), r1            ; length
        mov 2(r0), r2           ; text
        jsr pc, tmp_free
        jsr pc, st_sname
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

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
        jsr pc, st_create       ; the same name, or a free slot
        clr st_wtype            ; a program
        clr st_aux1
        clr st_aux2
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
        tst st_ftype            ; data: not a program
        beq 1$
        jmp e_badfile
1$:     mov r1, st_slot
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
1$:     jsr pc, st_kill
        jmp end_stmt

; At power-up: if there is a program called BOOT (on the flash, otherwise on
; the card), it is loaded and run, unless Esc (or Ctrl+C) is pressed within
; half a second. A missing card is not an error here (errjmp)
autoboot:
        mov #stname, r0         ; the name: BOOT
        mov #"BO, (r0)+
        mov #"OT, (r0)+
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
        tst st_ftype            ; data
        beq 4$
        mov #m_data, r0
        jsr pc, puts
4$:     mov #12, r0
        jsr pc, p_putc
        mov (sp)+, r4
        rts pc

; ---------------------------------------------------------------- data
m_data: .asciz / DATA/
m_slots: .ascii / SLOTS FREE/
        .byte 12, 0
        .even
outhook: .word 0                ; if not 0, p_putc goes there (SAVE)
st_run: .word 0                 ; LOAD then RUN (autoboot)
errjmp: .word 0                 ; if not 0, an error jumps there quietly

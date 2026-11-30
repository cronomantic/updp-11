; petdisk.s - The PET's files (included by pet.s): disk drives 8 and 9 on the
; Xyloni's flash and microSD (sw/include/conv6502/disk.s)
;
; As the PET's ROM (BASIC 4): OPEN ($FFC0), CLOSE ($FFC3), LOAD ($FFD5) and
; SAVE ($FFD8) take their parameters from the text at TXTPTR ($77), as BASIC
; leaves it after the keyword: "NAME",8,1 for LOAD and SAVE, 2,8,2,"NAME,S,W"
; for OPEN and 2 for CLOSE (literal strings and numbers). They set LA ($D2),
; FA ($D4), SA ($D3), FNLEN ($D1), FNADR ($DA) and the status ST ($96), and
; keep the open files in LAT ($0251), FAT ($025B), SAT ($0265) and LDTND
; ($AE). CHKIN ($FFC6) and CHKOUT ($FFC9) take the file number in X and set
; DFLTN ($AF) and DFLTO ($B0); CLRCHN ($FFCC), CLALL ($FFE7); CHRIN ($FFCF),
; GETIN ($FFE4) and CHROUT ($FFD2) read and write the file of the channel.
;
; Device 8 is the flash ("SD:" or "RAM:" before the name choose the card or
; the RAM: disk), device 9 the card. "0:" or "1:" and "@" before the name are
; dropped; ",S" or ",P" and ",R" or ",W" after it give the type and the mode
; (secondary address 0 reads, 1 writes). The type goes into the file (aux1:
; S or P). Reading, ST gets $40 with the last byte; after it CHRIN gives a
; return (as the ROM, while ST is not 0). Channel 15 gives the drive status ("62,FILE NOT FOUND,00,00")
; and takes the commands S0:NAME (scratch) and I (initialize). "$" is the
; directory, as a BASIC program loaded at $0401 (the length in blocks of 254
; bytes, the name, PRG, SEQ or BAS (a BASIC program of the Xyloni), and the
; free slots). One data file is open at a time (70,NO CHANNEL otherwise).
; LOAD puts the file at the address in its first two bytes and leaves the end
; in EAL ($C9); SAVE writes from TXTTAB ($28) to VARTAB ($2A) (the BASIC
; program, as the PET; a machine language program sets them first).

P_ST    = 0x96                  ; status
P_VERCK = 0x9D                  ; LOAD (0) or VERIFY
P_LDTND = 0xAE                  ; number of open files
P_DFLTN = 0xAF                  ; input device
P_DFLTO = 0xB0                  ; output device
P_EAL   = 0xC9                  ; end of LOAD
P_FNLEN = 0xD1
P_LA    = 0xD2
P_SA    = 0xD3
P_FA    = 0xD4
P_FNADR = 0xDA
P_STAL  = 0xFB                  ; start of LOAD and SAVE
P_TXTTAB = 0x28
P_VARTAB = 0x2A
P_TXTPTR = 0x77
P_LAT   = 0x251                 ; the open files: logical number,
P_FAT   = 0x25B                 ; device and
P_SAT   = 0x265                 ; secondary address (| $60)

; ---------------------------------------------------------------- start
pd_init:
        jsr pc, dk_init
        clrb @#B6+P_LDTND
        clrb @#B6+P_ST
        clrb @#B6+P_DFLTN
        movb #3, @#B6+P_DFLTO
        clr pd_dla
        clr pd_cla
        clr pd_inla
        clr pd_outla
        mov #pd_ok, r0
        jsr pc, pd_status
        rts pc

; ---------------------------------------------------------- parameters
; R5 = the text at TXTPTR (PDP-11 address), after the spaces
pd_tp:  clr r5
        bisb @#B6+P_TXTPTR+1, r5
        swab r5
        bisb @#B6+P_TXTPTR, r5
        add #B6, r5
pd_sp:  cmpb (r5), #40
        bne 1$
        inc r5
        br  pd_sp
1$:     rts pc

; TXTPTR = R5
pd_tpset:
        mov r5, -(sp)
        sub #B6, r5
        movb r5, @#B6+P_TXTPTR
        swab r5
        movb r5, @#B6+P_TXTPTR+1
        mov (sp)+, r5
        rts pc

; Z = 1 at the end of the statement (0 or :)
pd_end: jsr pc, pd_sp
        tstb (r5)
        beq 1$
        cmpb (r5), #':
1$:     rts pc

; A comma, then a number (0-255) -> R0; C = 1 if there is none
pd_cnum:
        jsr pc, pd_sp
        cmpb (r5), #',
        bne pd_nonum
        inc r5
pd_num: jsr pc, pd_sp
        clr r0
        movb (r5), r1
        sub #'0, r1
        cmp r1, #9.
        bhi 8$
1$:     movb (r5), r1
        sub #'0, r1
        cmp r1, #9.
        bhi 2$
        inc r5
        asl r0                          ; R0 x 10 + the digit
        mov r0, -(sp)
        asl r0
        asl r0
        add (sp)+, r0
        add r1, r0
        br  1$
2$:     bic #177400, r0
        clc
        rts pc
8$:
pd_nonum:
        sec
        rts pc

; A string "..." -> FNADR, FNLEN; C = 1 if there is none
pd_str: jsr pc, pd_sp
        cmpb (r5), #'"
        bne 8$
        inc r5
        mov r5, r0
        sub #B6, r0
        movb r0, @#B6+P_FNADR
        swab r0
        movb r0, @#B6+P_FNADR+1
        clr r0
1$:     tstb (r5)
        beq 2$
        cmpb (r5), #'"
        beq 3$
        inc r5
        inc r0
        br  1$
3$:     inc r5
2$:     movb r0, @#B6+P_FNLEN
        clc
        rts pc
8$:     sec
        rts pc

; As PARS1 (LOAD, SAVE): ["name" [,device [,secondary]]]; C = 1 on a syntax
; error
pd_pars1:
        clrb @#B6+P_ST
        clrb @#B6+P_FNLEN
        clrb @#B6+P_SA
        movb #1, @#B6+P_FA
        jsr pc, pd_tp
        jsr pc, pd_end
        beq 9$
        jsr pc, pd_str
        bcs 8$
        jsr pc, pd_end
        beq 9$
        jsr pc, pd_cnum
        bcs 8$
        movb r0, @#B6+P_FA
        jsr pc, pd_end
        beq 9$
        jsr pc, pd_cnum
        bcs 8$
        movb r0, @#B6+P_SA
9$:     jsr pc, pd_tpset
        clc
        rts pc
8$:     jsr pc, pd_tpset
        sec
        rts pc

; As PARS2 (OPEN, CLOSE): number [,device [,secondary [,"name"]]]
pd_pars2:
        clrb @#B6+P_ST
        clrb @#B6+P_FNLEN
        clrb @#B6+P_SA
        movb #1, @#B6+P_FA
        jsr pc, pd_tp
        jsr pc, pd_num
        bcs 8$
        movb r0, @#B6+P_LA
        jsr pc, pd_end
        beq 9$
        jsr pc, pd_cnum
        bcs 8$
        movb r0, @#B6+P_FA
        cmp r0, #3                      ; (an IEEE device: the secondary $FF)
        blo 1$
        movb #377, @#B6+P_SA
1$:     jsr pc, pd_end
        beq 9$
        jsr pc, pd_cnum
        bcs 8$
        movb r0, @#B6+P_SA
        jsr pc, pd_end
        beq 9$
        jsr pc, pd_sp
        cmpb (r5), #',
        bne 8$
        inc r5
        jsr pc, pd_str
        bcs 8$
9$:     jsr pc, pd_tpset
        clc
        rts pc
8$:     jsr pc, pd_tpset
        sec
        rts pc

; ---------------------------------------------------------------- names
; The file name at FNADR (FNLEN bytes) for device FA -> stname and st_dev
; (dk_name), pd_mode ('R or 'W, from ",R"/",W" or the secondary address
; SA: 1 writes), pd_ftyp ('S or 'P); pd_dir = 1 for "$". C = 1, R0 = the
; status, on an error
pd_fname:
        clr pd_dir
        clr r1                          ; FNADR -> R2
        bisb @#B6+P_FNLEN, r1
        clr r2
        bisb @#B6+P_FNADR+1, r2
        swab r2
        bisb @#B6+P_FNADR, r2
        add #B6, r2
        movb #'R, pd_mode
        movb #'P, pd_ftyp
        cmpb @#B6+P_SA, #1
        bne 1$
        movb #'W, pd_mode
1$:     tst r1
        jeq 8$
        cmpb (r2), #'@                  ; @: replace (it always is)
        bne 2$
        inc r2
        dec r1
2$:     cmp r1, #2                      ; "0:" or "1:"
        blo 3$
        cmpb 1(r2), #':
        bne 3$
        cmpb (r2), #'0
        blo 3$
        cmpb (r2), #'9
        bhi 3$
        add #2, r2
        sub #2, r1
3$:     mov #pd_nbuf, r3                ; the name up to a comma
        clr r4
4$:     tst r1
        beq 6$
        cmpb (r2), #',
        beq 5$
        cmp r4, #24.
        bhis 41$
        movb (r2), pd_nbuf(r4)
        inc r4
41$:    inc r2
        dec r1
        br  4$
5$:     inc r2                          ; ,S ,P ,U ,L / ,R ,W ,A
        dec r1
        beq 6$
        movb (r2), r0
        cmp r0, #'R
        beq 51$
        cmp r0, #'W
        beq 51$
        cmp r0, #'A
        beq 52$
        cmp r0, #'S
        beq 53$
        cmp r0, #'P
        bne 54$
53$:    movb r0, pd_ftyp
        br  54$
52$:    mov #pd_e70, r0                 ; (append: not on these slots)
        sec
        rts pc
51$:    movb r0, pd_mode
54$:    inc r2                          ; to the next comma
        dec r1
        beq 6$
        cmpb (r2), #',
        bne 54$
        br  5$
6$:     tst r4
        beq 8$
        cmp r4, #1                      ; "$": the directory
        bne 7$
        cmpb pd_nbuf, #'$
        bne 7$
        inc pd_dir
        mov #pd_nbuf+1, r2              ; (its device: from "$SD:"... no: FA)
        clr r1
        jsr pc, dk_name0
        br  71$
7$:     mov r4, r1
        mov #pd_nbuf, r2
        jsr pc, dk_name
        bcs 8$
71$:    cmpb @#B6+P_FA, #9.             ; device 9: the card
        bne 9$
        tst st_dev
        bne 9$
        inc st_dev
9$:     clc
        rts pc
8$:     mov #pd_e33, r0
        sec
        rts pc

; The device of an empty name: the flash
dk_name0:
        clr st_dev
        rts pc

; ---------------------------------------------------------------- status
; The drive status from the message R0 ("62,FILE NOT FOUND,00,00"), read by
; channel 15 (with a return)
pd_status:
        mov r1, -(sp)
        mov #pd_stbuf, r1
1$:     movb (r0)+, (r1)+
        bne 1$
        movb #15, -1(r1)                ; a return at the end
        clrb (r1)
        clr pd_stpos
        mov (sp)+, r1
        rts pc

; The status of an error of disk.s (R0 = DKE_*)
pd_dkerr:
        asl r0
        mov pd_dkmsg-2(r0), r0
        jmp pd_status

; ------------------------------------------------------------ the table
; The index of the logical file R0 in LAT -> R1; C = 1 if it is not open
pd_find:
        clr r1
        bisb @#B6+P_LDTND, r1
1$:     dec r1
        bmi 8$
        cmpb B6+P_LAT(r1), r0
        bne 1$
        clc
        rts pc
8$:     sec
        rts pc

; LA, FA and SA from the table entry R1 (as JZ100)
pd_entry:
        movb B6+P_LAT(r1), @#B6+P_LA
        movb B6+P_FAT(r1), @#B6+P_FA
        movb B6+P_SAT(r1), @#B6+P_SA
        rts pc

; Is FA a disk drive (8 or 9)? Z = 1 if so
pd_isdisk:
        cmpb @#B6+P_FA, #8.
        beq 1$
        cmpb @#B6+P_FA, #9.
1$:     rts pc

; ----------------------------------------------------------------- OPEN
sys_open:
        jsr pc, pd_save
        jsr pc, pd_pars2
        jcs pd_synerr
        movb @#B6+P_LA, r0
        jeq pd_synerr
        jsr pc, pd_find
        jcc pd_fail                     ; (already open)
        clr r1
        bisb @#B6+P_LDTND, r1
        cmp r1, #10.
        jhis pd_fail                    ; (too many files)
        movb @#B6+P_LA, B6+P_LAT(r1)
        movb @#B6+P_FA, B6+P_FAT(r1)
        movb @#B6+P_SA, r0
        bis #140, r0
        movb r0, B6+P_SAT(r1)
        incb @#B6+P_LDTND
        jsr pc, pd_isdisk
        jne pd_done
        movb @#B6+P_SA, r0              ; channel 15: the commands
        bic #177760, r0
        cmp r0, #15.
        bne 2$
        clr pd_cla
        bisb @#B6+P_LA, pd_cla
        clr pd_cmdn
        tstb @#B6+P_FNLEN               ; a command with the OPEN
        jeq pd_done
        clr r1
        bisb @#B6+P_FNLEN, r1
        clr r2
        bisb @#B6+P_FNADR+1, r2
        swab r2
        bisb @#B6+P_FNADR, r2
        add #B6, r2
1$:     movb (r2)+, r0
        jsr pc, pd_cmdc
        sob r1, 1$
        jsr pc, pd_cmd
        jbr pd_done
2$:     tst pd_dla                      ; a file: one at a time
        beq 3$
        mov #pd_e70, r0
        jsr pc, pd_status
        jbr pd_done
3$:     jsr pc, pd_fname
        bcc 4$
        jsr pc, pd_status
        jbr pd_done
4$:     clr pd_dla
        bisb @#B6+P_LA, pd_dla
        tst pd_dir
        beq 5$
        jsr pc, pd_dopen                ; "$"
        bcs 7$
        br  6$
5$:     cmpb pd_mode, #'W
        beq 51$
        jsr pc, dk_ropen
        bcs 7$
        br  6$
51$:    mov pd_ftyp, dk_aux1
        bic #177400, dk_aux1
        clr dk_aux2
        jsr pc, dk_wopen
        bcs 7$
6$:     mov #pd_ok, r0
        jsr pc, pd_status
        jbr pd_done
7$:     clr pd_dla
        jsr pc, pd_dkerr
        jbr pd_done

; ---------------------------------------------------------------- CLOSE
sys_close:
        jsr pc, pd_save
        jsr pc, pd_pars2
        jcs pd_synerr
        movb @#B6+P_LA, r0
        jsr pc, pd_close
        jbr pd_done

; Close the logical file R0 (if it is open)
pd_close:
        bic #177400, r0
        jsr pc, pd_find
        bcs 9$
        cmp r0, pd_dla                  ; its disk file
        bne 1$
        clr pd_dla
        tst pd_dir
        bne 11$
        mov r1, -(sp)
        jsr pc, dk_close
        mov (sp)+, r1
        bcc 11$
        jsr pc, pd_dkerr
11$:    clr pd_dir
1$:     cmp r0, pd_cla                  ; the command channel: its command
        bne 2$
        clr pd_cla
        mov r1, -(sp)
        jsr pc, pd_cmd
        mov (sp)+, r1
2$:     decb @#B6+P_LDTND               ; out of the table: the last one
        clr r0                          ; goes into its place
        bisb @#B6+P_LDTND, r0
        movb B6+P_LAT(r0), B6+P_LAT(r1)
        movb B6+P_FAT(r0), B6+P_FAT(r1)
        movb B6+P_SAT(r0), B6+P_SAT(r1)
9$:     rts pc

; CLALL: every file closed, the default channels
sys_clall:
        jsr pc, pd_save
1$:     tstb @#B6+P_LDTND
        beq 2$
        clr r1
        bisb @#B6+P_LDTND, r1
        movb B6+P_LAT-1(r1), r0
        jsr pc, pd_close
        br  1$
2$:     jsr pc, pd_clrch
        jbr pd_done

; ------------------------------------------------------- CHKIN, CHKOUT
sys_chkin:
        jsr pc, pd_save
        mov r1, r0                      ; X: the file
        jsr pc, pd_find
        jcs pd_fail
        jsr pc, pd_entry
        movb @#B6+P_FA, @#B6+P_DFLTN
        clr pd_inla
        bisb @#B6+P_LA, pd_inla
        jbr pd_done

sys_chkout:
        jsr pc, pd_save
        mov r1, r0
        jsr pc, pd_find
        jcs pd_fail
        jsr pc, pd_entry
        tstb @#B6+P_FA                  ; (not the keyboard)
        jeq pd_fail
        movb @#B6+P_FA, @#B6+P_DFLTO
        clr pd_outla
        bisb @#B6+P_LA, pd_outla
        jbr pd_done

sys_clrchn:
        jsr pc, pd_save
        jsr pc, pd_clrch
        jbr pd_done

pd_clrch:
        clrb @#B6+P_DFLTN
        movb #3, @#B6+P_DFLTO
        rts pc

; ------------------------------------------------- CHRIN, GETIN, CHROUT
; CHRIN and GETIN: from the keyboard (device 0) or the screen (3), as before;
; from a disk file, its next byte (ST $40 with the last one; then, while ST
; is not 0, a return; nothing to read: ST $42)
sys_chrin:
        movb @#B6+P_DFLTN, r5
        cmpb r5, #3
        blos 1$
        jmp pd_in
1$:     jmp p_chrin

sys_getin:
        movb @#B6+P_DFLTN, r5
        cmpb r5, #3
        blos 1$
        jmp pd_in
1$:     jmp p_getin

pd_in:  mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r5, -(sp)
        tstb @#B6+P_ST                  ; (after the end: a return)
        bne 7$
        movb @#B6+P_DFLTN, r0           ; a drive?
        cmp r0, #8.
        beq 1$
        cmp r0, #9.
        bne 6$
1$:     mov pd_inla, r0
        cmp r0, pd_cla                  ; channel 15: the status
        bne 2$
        mov pd_stpos, r1
        movb pd_stbuf(r1), r0
        inc pd_stpos
        tstb pd_stbuf+1(r1)
        bne 8$
        bisb #100, @#B6+P_ST            ; (the return: EOI, and back to OK)
        mov r0, -(sp)
        mov #pd_ok, r0
        jsr pc, pd_status
        mov (sp)+, r0
        br  8$
2$:     cmp r0, pd_dla                  ; the disk file
        bne 6$
        jsr pc, pd_get
        bcs 6$
        cmp dk_mode, #1                 ; (the last one: EOI)
        bne 3$
        cmp st_pos, st_len
        blo 8$
        br  4$
3$:     tst pd_dir
        beq 8$
        cmp pd_dstage, #5.
        blo 8$
        cmp pd_dpos, pd_dlen
        blo 8$
4$:     bisb #100, @#B6+P_ST
        br  8$
6$:     bisb #102, @#B6+P_ST            ; nothing (more): EOI and time out
7$:     mov #15, r0
8$:     bic #177400, r0
        mov (sp)+, r5
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        movb r0, r3
        clr r4
        rts pc

; CHROUT: to the screen (3), as before; to a disk file or channel 15
sys_chrout:
        cmpb @#B6+P_DFLTO, #3
        bne 1$
        jmp p_scrout
1$:     mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r5, -(sp)
        movb @#B6+P_DFLTO, r1
        cmp r1, #8.
        beq 2$
        cmp r1, #9.
        bne 8$
2$:     mov pd_outla, r1
        cmp r1, pd_cla                  ; channel 15: a command, run at its return
        bne 3$
        cmpb r0, #15
        bne 21$
        jsr pc, pd_cmd
        br  9$
21$:    jsr pc, pd_cmdc
        br  9$
3$:     cmp r1, pd_dla
        bne 8$
        cmp dk_mode, #2
        bne 8$
        jsr pc, dk_put
        bcc 9$
        clr pd_dla
        jsr pc, pd_dkerr
8$:     bisb #200, @#B6+P_ST            ; (nobody listening)
9$:     mov (sp)+, r5
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; --------------------------------------------------------- channel 15
; A character of the command (R0)
pd_cmdc:
        cmp pd_cmdn, #40.
        bhis 1$
        mov r1, -(sp)
        mov pd_cmdn, r1
        movb r0, pd_cmdb(r1)
        inc pd_cmdn
        mov (sp)+, r1
1$:     rts pc

; Run the command (S0:NAME scratch, I initialize; others: 31,SYNTAX ERROR)
pd_cmd: mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r5, -(sp)
        mov pd_cmdn, r1
        beq 9$
        clr pd_cmdn
        mov #pd_cmdb, r2
        cmpb (r2), #'I                  ; I: nothing to do
        beq 7$
        cmpb (r2), #'S
        bne 6$
        inc r2                          ; S, then [drive] : name
        dec r1
1$:     tst r1
        beq 6$
        cmpb (r2)+, #':
        beq 2$
        dec r1
        br  1$
2$:     dec r1
        tst pd_dla                      ; (a file is open: one buffer)
        bne 5$
        mov r1, -(sp)
        mov r2, -(sp)
        jsr pc, dk_name
        mov (sp)+, r2
        mov (sp)+, r1
        bcs 6$
        cmpb @#B6+P_FA, #9.             ; (the device of the channel)
        bne 3$
        tst st_dev
        bne 3$
        inc st_dev
3$:     jsr pc, dk_delete
        bcc 4$
        cmp r0, #DKE_NFND
        beq 41$
        jsr pc, pd_dkerr
        br  9$
41$:    mov #pd_01n, r0                 ; "01,FILES SCRATCHED,00,00"
        jsr pc, pd_status
        br  9$
4$:     mov #pd_01, r0
        jsr pc, pd_status
        br  9$
5$:     mov #pd_e70, r0
        jsr pc, pd_status
        br  9$
6$:     mov #pd_e31, r0
        jsr pc, pd_status
        br  9$
7$:     mov #pd_ok, r0
        jsr pc, pd_status
9$:     mov (sp)+, r5
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; ------------------------------------------------------------ LOAD, SAVE
; LOAD: the file at the address in its first two bytes, the end in EAL
sys_load:
        jsr pc, pd_save
        clrb @#B6+P_VERCK
        jsr pc, pd_pars1
        jcs pd_synerr
        jsr pc, pd_isdisk
        jne pd_nodev
        tst pd_dla
        beq 1$
        mov #pd_e70, r0
        jsr pc, pd_status
        jbr pd_nfnd
1$:     clrb @#B6+P_SA                  ; (reading)
        jsr pc, pd_fname
        bcc 2$
        jsr pc, pd_status
        jbr pd_nfnd
2$:     mov #-1, pd_dla                 ; (the stream of the LOAD)
        tst pd_dir
        beq 3$
        jsr pc, pd_dopen
        bcs 8$
        br  4$
3$:     jsr pc, dk_ropen
        bcs 8$
4$:     jsr pc, pd_get                  ; the address
        bcs 7$
        movb r0, @#B6+P_STAL
        jsr pc, pd_get
        bcs 7$
        movb r0, @#B6+P_STAL+1
        clr r2
        bisb @#B6+P_STAL+1, r2
        swab r2
        bisb @#B6+P_STAL, r2
5$:     jsr pc, pd_get
        bcs 6$
        cmp r2, #M6                     ; (not beyond the 6502 memory)
        bhis 6$
        movb r0, B6(r2)
        inc r2
        br  5$
6$:     movb r2, @#B6+P_EAL
        swab r2
        movb r2, @#B6+P_EAL+1
        jsr pc, pd_lclose
        movb #100, @#B6+P_ST
        mov #pd_ok, r0
        jsr pc, pd_status
        jbr pd_done
7$:     jsr pc, pd_lclose
        jbr pd_nfnd
8$:     clr pd_dla
        jsr pc, pd_dkerr
        jbr pd_nfnd

pd_lclose:
        clr pd_dla
        tst pd_dir
        bne 1$
        jsr pc, dk_close
1$:     clr pd_dir
        rts pc

; SAVE: TXTTAB to VARTAB (the address first)
sys_save:
        jsr pc, pd_save
        jsr pc, pd_pars1
        jcs pd_synerr
        jsr pc, pd_isdisk
        jne pd_nodev
        tst pd_dla
        beq 1$
        mov #pd_e70, r0
        jsr pc, pd_status
        jbr pd_fail
1$:     movb #1, @#B6+P_SA              ; (writing)
        jsr pc, pd_fname
        bcc 2$
        jsr pc, pd_status
        jbr pd_fail
2$:     tst pd_dir
        jne pd_synerr
        mov #'P, dk_aux1
        clr dk_aux2
        jsr pc, dk_wopen
        bcs 8$
        clr r2                          ; from TXTTAB
        bisb @#B6+P_TXTTAB+1, r2
        swab r2
        bisb @#B6+P_TXTTAB, r2
        clr r3                          ; to VARTAB
        bisb @#B6+P_VARTAB+1, r3
        swab r3
        bisb @#B6+P_VARTAB, r3
        mov r2, r0
        jsr pc, dk_put
        bcs 8$
        mov r2, r0
        swab r0
        jsr pc, dk_put
        bcs 8$
3$:     cmp r2, r3
        bhis 4$
        cmp r2, #M6
        bhis 4$
        movb B6(r2), r0
        jsr pc, dk_put
        bcs 8$
        inc r2
        br  3$
4$:     jsr pc, dk_close
        bcs 8$
        mov #pd_ok, r0
        jsr pc, pd_status
        jbr pd_done
8$:     jsr pc, pd_dkerr
        jbr pd_fail

; The next byte of the open file or of the directory -> R0; C = 1 at the end
pd_get: tst pd_dir
        bne pd_dget
        jmp dk_get

; ------------------------------------------------------------ directory
; "$": a BASIC program at $0401, made line by line: the address, a heading,
; a line per file, the free slots, the end
pd_dopen:
        jsr pc, dk_cat0
        bcs 9$
        clr pd_dstage
        clr pd_dlen
        clr pd_dpos
        mov #0x401, pd_daddr
        clc
9$:     rts pc

pd_dget:
        cmp pd_dpos, pd_dlen
        blo 5$
        jsr pc, pd_dline                ; the next line
        bcs 9$
5$:     mov pd_dpos, r0
        inc pd_dpos
        movb pd_dbuf(r0), r0
        bic #177400, r0
        clc
9$:     rts pc

; The next part of the directory into pd_dbuf -> C = 1 at the end
pd_dline:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        clr pd_dpos
        mov #pd_dbuf+4, r2              ; (the text of a line goes from +4)
        mov pd_dstage, r0
        asl r0
        jmp @pd_dstg(r0)
pd_dstg: .word 10$, 20$, 30$, 40$, 50$, 60$

10$:    mov #0x401, pd_dbuf             ; the load address
        mov #2, pd_dlen
        inc pd_dstage
        jbr 90$
20$:    clr r1                          ; the heading: 0 "DEVICE"
        movb #22, (r2)+                 ; (reverse on)
        movb #'", (r2)+
        mov #pd_hfl, r0
        cmp st_dev, #1
        bne 21$
        mov #pd_hsd, r0
21$:    cmp st_dev, #2
        bne 22$
        mov #pd_hram, r0
22$:    movb (r0)+, (r2)+
        bne 22$
        dec r2
        movb #'", (r2)+
        mov #pd_h2, r0
23$:    movb (r0)+, (r2)+
        bne 23$
        dec r2
        inc pd_dstage
        jbr 80$
30$:    jsr pc, dk_cnext                ; a file
        bcc 31$
        inc pd_dstage
        jbr 40$
31$:    mov hdbuf+20., r1               ; blocks of 254 bytes
        add #253., r1
        clr r0
        div #254., r0
        mov r0, r1
        cmp r1, #100.                   ; (the name in the same column)
        bhis 32$
        movb #40, (r2)+
        cmp r1, #10.
        bhis 32$
        movb #40, (r2)+
32$:    movb #40, (r2)+
        movb #'", (r2)+
        mov #hdbuf+4, r0
        mov #16., r3
33$:    movb (r0)+, r4
        beq 34$
        movb r4, (r2)+
        sob r3, 33$
34$:    movb #'", (r2)+
35$:    movb #40, (r2)+                 ; to the type
        dec r3
        bpl 35$
        mov #pd_tbas, r0
        tst st_ftype
        beq 36$
        mov #pd_tprg, r0
        cmpb hdbuf+24., #'S
        bne 36$
        mov #pd_tseq, r0
36$:    movb (r0)+, (r2)+
        bne 36$
        dec r2
        jbr 80$
40$:    mov dk_nfree, r1                ; n SLOTS FREE.
        mov #pd_free, r0
41$:    movb (r0)+, (r2)+
        bne 41$
        dec r2
        inc pd_dstage
        jbr 80$
50$:    clr pd_dbuf                     ; the end of the program
        mov #2, pd_dlen
        inc pd_dstage
        jbr 90$
60$:    sec                             ; nothing more
        br  99$
80$:    clrb (r2)+                      ; a line: link, number, text, 0
        mov r1, pd_dbuf+2
        sub #pd_dbuf, r2
        mov r2, pd_dlen
        add pd_daddr, r2
        mov r2, pd_daddr
        mov r2, pd_dbuf
90$:    clc
99$:    mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; --------------------------------------------------------------- returns
; The 6502 registers are kept on the PDP-11 stack meanwhile (pd_save); the
; end: C = 0, or C = 1 with ST
pd_save:
        mov (sp)+, r5
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        jmp (r5)

pd_done:
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        clr r4
        rts pc

pd_synerr:
        mov #pd_e30, r0
        jsr pc, pd_status
pd_fail:
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        mov #1, r4
        rts pc

pd_nodev:
        bisb #200, @#B6+P_ST            ; DEVICE NOT PRESENT
        br  pd_fail

pd_nfnd:
        bisb #102, @#B6+P_ST            ; (as the drive: no byte)
        br  pd_fail

; ------------------------------------------------------------------ data
pd_dla: .word 0                 ; logical file of the disk file (-1: LOAD)
pd_cla: .word 0                 ; logical file of channel 15
pd_inla: .word 0                ; logical file of CHKIN
pd_outla: .word 0               ; logical file of CHKOUT
pd_dir: .word 0                 ; 1: the open file is "$"
pd_mode: .word 0                ; 'R or 'W
pd_ftyp: .word 0                ; 'P or 'S
pd_cmdn: .word 0                ; channel 15: the command
pd_cmdb: .blkb 40.
pd_stpos: .word 0               ; channel 15: the status, read up to here
pd_stbuf: .blkb 48.
pd_nbuf: .blkb 24.              ; the name
pd_dstage: .word 0              ; the directory: part, position, length,
pd_dpos: .word 0                ; address of its next line
pd_dlen: .word 0
pd_daddr: .word 0
pd_dbuf: .blkb 48.
pd_dkmsg: .word pd_e74, pd_e72, pd_e52, pd_e33, pd_e62, pd_e70
pd_ok:  .asciz /00, OK,00,00/
pd_01:  .asciz /01,FILES SCRATCHED,01,00/
pd_01n: .asciz /01,FILES SCRATCHED,00,00/
pd_e30: .asciz /30,SYNTAX ERROR,00,00/
pd_e31: .asciz /31,SYNTAX ERROR,00,00/
pd_e33: .asciz /33,SYNTAX ERROR,00,00/
pd_e52: .asciz /52,FILE TOO LARGE,00,00/
pd_e62: .asciz /62,FILE NOT FOUND,00,00/
pd_e70: .asciz /70,NO CHANNEL,00,00/
pd_e72: .asciz /72,DISK FULL,00,00/
pd_e74: .asciz /74,DRIVE NOT READY,00,00/
pd_hfl: .asciz /FLASH/
pd_hsd: .asciz /SD/
pd_hram: .asciz /RAM/
pd_h2:  .asciz / XY 2A/
pd_tprg: .asciz / PRG/
pd_tseq: .asciz / SEQ/
pd_tbas: .asciz / BAS/
pd_free: .asciz /SLOTS FREE./
        .even

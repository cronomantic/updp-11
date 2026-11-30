; bbcdisk.s - The BBC Micro's files (included by bbc.s), on the Xyloni's flash,
; microSD and RAM: disk (sw/include/conv6502/disk.s)
;
; As the MOS calls of a disc filing system:
;   - OSFILE ($FFDD), the block at X + 256 Y: A = 0 saves from the start
;     address to the end one, with the load and execution addresses; A = $FF
;     loads at the block's address (if the low byte of its execution address
;     is 0) or the file's own; A = 5 reads its information (A = 0 if it is not
;     there, 1 if it is); A = 6 deletes it; A = 1-4 (attributes) do nothing.
;     The load and execution addresses are 16 bits (the high ones read $FFFF);
;   - OSFIND ($FFCE): A = $40 opens for reading, $80 for writing (a new file:
;     one with the same name is replaced), $C0 as $40; X + 256 Y the name; the
;     handle comes back in A ($11), 0 if there is no such file; A = 0 closes
;     handle Y (0: every file);
;   - OSBGET ($FFD7), OSBPUT ($FFD4) with the handle in Y: OSBGET gives C = 1
;     and A = $FE at the end, an error ("EOF") after it;
;   - OSARGS ($FFDA): Y = 0: A = 0 gives the filing system (4, a disc); Y = the
;     handle: A = 0 reads PTR into the 4 bytes at X, A = 1 writes it (reading:
;     forward or back), A = 2 reads EXT, A = $FF does nothing;
;   - OSGBPB ($FFD1), the block at X + 256 Y: A = 1-4 write (1, 2) or read (3,
;     4) many bytes (1 and 3 at the block's PTR); C = 1 if not all were read;
;   - OSBYTE $7F: X = 0 if the file Y is not at its end;
;   - OSCLI: *LOAD name [address], *SAVE name start end (or +length) [exec
;     [reload]], *DELETE name, *CAT [SD: | RAM:] (or *.).
; Names: up to 16 characters; ":0." and "$." in front are dropped, "SD:" or
; "RAM:" choose the card or the RAM: disk (the flash otherwise). One file is
; open at a time. The errors are those of the MOS, through BRK at $0100
; (BRKV): File not found ($D6), Too many open files ($C0), Disc full ($C6),
; Can't extend ($BF), Bad name ($CC), Channel ($DE), EOF ($DF), Disc fault
; ($C7).

BD_H    = 0x11                  ; the handle of the open file

; ---------------------------------------------------------------- start
bd_init:
        jsr pc, dk_init
        clr bd_open
        clr bd_eof
        rts pc

; ---------------------------------------------------------------- errors
; An error of the MOS: number R0, message R1 (PDP-11 address), as a BRK at
; $0100 from the translated code that called (bd_sp)
bd_error:
        mov #B6+0x100, r5
        clrb (r5)+
        movb r0, (r5)+
1$:     movb (r1)+, (r5)+
        bne 1$
        mov bd_sp, sp
        mov #0x101, r5
        jmp sys_brk

; The error of disk.s (R0 = DKE_*)
bd_dkerr:
        clr bd_open
        clr -(sp)
        bisb bd_dknum-1(r0), (sp)       ; its number
        asl r0
        mov bd_dktab-2(r0), r1          ; its message
        mov (sp)+, r0
        br  bd_error

bd_chan:
        mov #0xDE, r0
        mov #bd_mchan, r1
        br  bd_error

; ------------------------------------------------------------- the 6502
; R5 = the PDP-11 address of X + 256 Y
bd_xy:  mov r2, r5
        swab r5
        bisb r1, r5
        add #B6, r5
        rts pc

; The word at the PDP-11 address R5 (6502 order, any address) -> R0; R5 + 2
bd_word:
        clr r0
        bisb 1(r5), r0
        swab r0
        bisb (r5), r0
        add #2, r5
        rts pc

; The word R0 at R5, in 6502 order; R5 + 2
bd_put2:
        movb r0, (r5)+
        swab r0
        movb r0, (r5)+
        swab r0
        rts pc

; The name at the 6502 address R0 (to a return, a space or a quote) ->
; stname, st_dev; an error (Bad name) if it is not one
bd_name:
        add #B6, r0
bd_namep:
        cmpb (r0), #40                  ; spaces and a quote in front
        beq 1$
        cmpb (r0), #'"
        bne 2$
1$:     inc r0
        br  bd_namep
2$:     cmpb (r0), #':                  ; :0.
        bne 3$
        cmpb 2(r0), #'.
        bne 3$
        add #3, r0
3$:     cmpb 1(r0), #'.                 ; $. (a directory)
        bne 4$
        cmpb (r0), #40
        blos 4$
        add #2, r0
4$:     mov r0, r2                      ; to the end
        clr r1
5$:     movb (r2), r0
        cmp r0, #40
        ble 6$
        cmp r0, #'"
        beq 6$
        inc r2
        inc r1
        br  5$
6$:     mov r2, bd_after
        sub r1, r2
        jsr pc, dk_name
        bcc 9$
        mov #0xCC, r0
        mov #bd_mname, r1
        jmp bd_error
9$:     rts pc

; ---------------------------------------------------------------- OSFILE
sys_osfile:
        mov sp, bd_sp
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        jsr pc, bd_xy
        mov r5, bd_blk
        mov r0, bd_a
        jsr pc, bd_word                 ; the name
        jsr pc, bd_name
        mov bd_a, r0
        bic #177400, r0
        tst r0
        jeq 20$
        cmp r0, #377
        jeq 30$
        cmp r0, #5
        jeq 50$
        cmp r0, #6
        jeq 60$
        mov #1, r0                      ; 1-4: attributes (nothing to do)
        jbr 90$
20$:    mov bd_blk, r5                  ; 0: save
        add #2, r5
        jsr pc, bd_word
        mov r0, dk_aux1                 ; load
        add #2, r5
        jsr pc, bd_word
        mov r0, dk_aux2                 ; execution
        add #2, r5
        jsr pc, bd_word
        mov r0, r3                      ; start
        add #2, r5
        jsr pc, bd_word
        mov r0, r4                      ; end
        tst bd_open
        jne bd_many
        jsr pc, dk_wopen
        jcs bd_dkerr
21$:    cmp r3, r4
        bhis 22$
        cmp r3, #M6
        bhis 22$
        movb B6(r3), r0
        jsr pc, dk_put
        jcs bd_dkerr
        inc r3
        br  21$
22$:    jsr pc, dk_close
        jcs bd_dkerr
        mov #1, r0
        jbr 90$
30$:    tst bd_open                     ; $FF: load
        jne bd_many
        jsr pc, dk_ropen
        bcc 31$
        cmp r0, #DKE_NFND
        jne bd_dkerr
        jbr bd_nfnd
31$:    mov bd_blk, r5                  ; at the block's address, or its own
        add #6, r5
        tstb (r5)
        beq 32$
        mov dk_aux1, r3
        br  33$
32$:    sub #4, r5
        jsr pc, bd_word
        mov r0, r3
33$:    jsr pc, dk_get
        bcs 34$
        cmp r3, #M6
        bhis 33$
        movb r0, B6(r3)
        inc r3
        br  33$
34$:    jsr pc, dk_close
        jsr pc, bd_info
        mov #1, r0
        jbr 90$
50$:    tst bd_open                     ; 5: the information
        jne bd_many
        jsr pc, dk_ropen
        bcc 51$
        cmp r0, #DKE_NFND
        jne bd_dkerr
        clr r0
        jbr 90$
51$:    jsr pc, dk_close
        jsr pc, bd_info
        mov #1, r0
        jbr 90$
60$:    tst bd_open                     ; 6: delete
        jne bd_many
        jsr pc, dk_ropen                ; (its information first)
        bcc 61$
        cmp r0, #DKE_NFND
        jne bd_dkerr
        clr r0
        jbr 90$
61$:    jsr pc, dk_close
        jsr pc, bd_info
        jsr pc, dk_delete
        jcs bd_dkerr
        mov #1, r0
90$:    mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        movb r0, r3
        rts pc

; The block gets the load and execution addresses, the length and 0 attributes
bd_info:
        mov bd_blk, r5
        add #2, r5
        mov dk_aux1, r0
        jsr pc, bd_put2
        mov #-1, r0
        jsr pc, bd_put2
        mov dk_aux2, r0
        jsr pc, bd_put2
        mov #-1, r0
        jsr pc, bd_put2
        mov dk_len, r0
        jsr pc, bd_put2
        clr r0
        jsr pc, bd_put2
        jsr pc, bd_put2
        jsr pc, bd_put2
        rts pc

bd_many:
        mov #0xC0, r0
        mov #bd_mmany, r1
        jmp bd_error

bd_nfnd:
        mov #0xD6, r0
        mov #bd_mnfnd, r1
        jmp bd_error

; ---------------------------------------------------------------- OSFIND
sys_osfind:
        mov sp, bd_sp
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        bic #177400, r0
        tst r0
        bne 10$
        tst r2                          ; close: Y (0: all)
        beq 1$
        cmp r2, #BD_H
        jne bd_chan
1$:     tst bd_open
        beq 9$
        clr bd_open
        jsr pc, dk_close
        jcs bd_dkerr
9$:     clr r0
        br  90$
10$:    mov r0, bd_a
        tst bd_open
        jne bd_many
        mov r2, r0                      ; the name at X + 256 Y
        swab r0
        bisb r1, r0
        jsr pc, bd_name
        clr bd_eof
        cmp bd_a, #200                  ; $80: writing
        bne 11$
        clr dk_aux1
        clr dk_aux2
        jsr pc, dk_wopen
        jcs bd_dkerr
        br  12$
11$:    jsr pc, dk_ropen                ; $40, $C0: reading
        bcc 12$
        cmp r0, #DKE_NFND
        jne bd_dkerr
        clr r0                          ; (not there: handle 0)
        br  90$
12$:    mov #BD_H, bd_open
        clr bd_pos
        mov #BD_H, r0
90$:    mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        movb r0, r3
        rts pc

; The open file must be Y
bd_chk: cmp r2, #BD_H
        bne 1$
        tst bd_open
        beq 1$
        rts pc
1$:     jmp bd_chan

; --------------------------------------------------------- OSBGET, OSBPUT
sys_osbget:
        mov sp, bd_sp
        jsr pc, bd_chk
        cmp dk_mode, #1
        jne bd_chan
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        jsr pc, dk_get
        bcc 2$
        tst bd_eof                      ; after the end: an error
        beq 1$
        mov #0xDF, r0
        mov #bd_meof, r1
        jmp bd_error
1$:     inc bd_eof
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov #376, r0
        mov #1, r4
        movb r0, r3
        rts pc
2$:     mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        clr r4
        movb r0, r3
        rts pc

sys_osbput:
        mov sp, bd_sp
        jsr pc, bd_chk
        cmp dk_mode, #2
        jne bd_chan
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        jsr pc, dk_put
        jcs bd_dkerr
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; ---------------------------------------------------------------- OSARGS
sys_osargs:
        mov sp, bd_sp
        bic #177400, r0
        tst r2
        bne 10$
        tst r0                          ; Y = 0, A = 0: a disc filing system
        bne 9$
        mov #4, r0
9$:     rts pc
10$:    jsr pc, bd_chk
        cmp r0, #377                    ; ensure: nothing
        beq 9$
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r1, r5                      ; the 4 bytes at X (zero page)
        bic #177400, r5
        add #B6, r5
        tst r0
        bne 20$
        mov st_pos, r0                  ; 0: PTR
        br  30$
20$:    cmp r0, #2                      ; 2: EXT
        bne 40$
        mov dk_len, r0
        cmp dk_mode, #2
        bne 30$
        mov st_pos, r0
30$:    jsr pc, bd_put2
        clr r0
        jsr pc, bd_put2
        br  90$
40$:    cmp r0, #1                      ; 1: PTR = the 4 bytes
        bne 90$
        jsr pc, bd_word
        jsr pc, bd_seek
90$:    mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; PTR = R0: reading, forward or (opened again) back; writing, only where it is
bd_seek:
        cmp dk_mode, #1
        beq 1$
        cmp r0, st_pos
        jne bd_chan
        rts pc
1$:     clr bd_eof
        cmp r0, st_len                  ; (not beyond the end)
        blos 2$
        mov st_len, r0
2$:     cmp r0, st_pos
        bhis 3$
        mov r0, -(sp)                   ; back: from the start again
        jsr pc, st_rclose
        jsr pc, st_ropen
        mov (sp)+, r0
3$:     mov r0, -(sp)
4$:     cmp st_pos, (sp)
        bhis 5$
        jsr pc, dk_get
        jcs bd_dkerr
        br  4$
5$:     tst (sp)+
        rts pc

; ---------------------------------------------------------------- OSGBPB
; A = 1, 2 write; 3, 4 read (1 and 3 at the block's PTR); the block: handle,
; address (4), count (4), PTR (4). C = 1 if the count could not be done
sys_osgbpb:
        mov sp, bd_sp
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        bic #177400, r0
        cmp r0, #1
        blo 7$
        cmp r0, #4
        bhi 7$
        mov r0, bd_a
        jsr pc, bd_xy
        mov r5, bd_blk
        clr r2                          ; the handle
        bisb (r5)+, r2
        jsr pc, bd_chk
        jsr pc, bd_word                 ; the address
        mov r0, r3
        add #2, r5
        jsr pc, bd_word                 ; the count
        mov r0, r2
        add #2, r5
        cmp bd_a, #1                    ; 1, 3: PTR first
        beq 1$
        cmp bd_a, #3
        bne 2$
1$:     jsr pc, bd_word
        jsr pc, bd_seek
2$:     clr r4                          ; (C)
3$:     tst r2
        beq 6$
        cmp bd_a, #2
        bhi 4$
        cmp dk_mode, #2                 ; write
        jne bd_chan
        movb B6(r3), r0
        jsr pc, dk_put
        jcs bd_dkerr
        br  5$
4$:     cmp dk_mode, #1                 ; read
        jne bd_chan
        jsr pc, dk_get
        bcc 41$
        mov #1, r4                      ; the end: C = 1
        br  6$
41$:    cmp r3, #M6
        bhis 5$
        movb r0, B6(r3)
5$:     inc r3
        dec r2
        br  3$
6$:     mov bd_blk, r5                  ; the block: address, count, PTR
        inc r5
        mov r3, r0
        jsr pc, bd_put2
        add #2, r5
        mov r2, r0
        jsr pc, bd_put2
        add #2, r5
        mov st_pos, r0
        jsr pc, bd_put2
        clr r0
        jsr pc, bd_put2
        br  8$
7$:     clr r4                          ; the others: nothing
8$:     mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; --------------------------------------------------------- OSBYTE $7F
; X = 0 if the file X is not at its end (called by sys_osbyte)
bd_eofq:
        mov sp, bd_sp
        mov r2, -(sp)
        mov r1, r2
        jsr pc, bd_chk
        mov (sp)+, r2
        clr r1
        cmp dk_mode, #1
        bne 9$
        cmp st_pos, st_len
        blo 9$
        mov #377, r1
9$:     rts pc

; ----------------------------------------------------------------- OSCLI
; *LOAD, *SAVE, *DELETE, *CAT with R5 at the command (after the * and the
; spaces): C = 1 if it is not one of them (sys_oscli goes on)
bd_cli: mov r5, r4
        mov #bd_cmds, r3
1$:     tst (r3)
        beq 8$
        mov (r3)+, r0                   ; the word
        mov r4, r5
2$:     movb (r0)+, r1
        beq 3$
        movb (r5)+, r2
        cmpb r2, #'a                    ; (letters in upper case)
        blo 21$
        cmpb r2, #'z
        bhi 21$
        bic #40, r2
21$:    cmpb r1, r2
        beq 2$
        tst (r3)+
        br  1$
3$:     movb (r5), r2                   ; (the word ends)
        bic #40, r2
        cmp r2, #'A
        blo 4$
        cmp r2, #'Z
        blos 5$
4$:     jmp @(r3)+
5$:     tst (r3)+
        br  1$
8$:     sec
        rts pc

; *LOAD name [address]
bd_cload:
        mov r5, r0
        sub #B6, r0
        jsr pc, bd_name
        mov bd_after, r5
        jsr pc, bd_hex                  ; the address (or the file's)
        mov r1, r3
        tst bd_open
        jne bd_many
        jsr pc, dk_ropen
        bcc 1$
        cmp r0, #DKE_NFND
        jne bd_dkerr
        jmp bd_nfnd
1$:     tst r3
        bne 2$
        mov dk_aux1, r3
2$:     jsr pc, dk_get
        bcs 3$
        cmp r3, #M6
        bhis 2$
        movb r0, B6(r3)
        inc r3
        br  2$
3$:     jsr pc, dk_close
        clc
        rts pc

; *SAVE name start end (or +length) [exec [reload]]
bd_csave:
        mov r5, r0
        sub #B6, r0
        jsr pc, bd_name
        mov bd_after, r5
        jsr pc, bd_hex
        mov r1, r3                      ; start
        jsr pc, bd_plus
        jsr pc, bd_hex
        mov r1, r4                      ; end
        tst bd_rel
        beq 1$
        add r3, r4
1$:     jsr pc, bd_hex                  ; exec (the start if none)
        mov r1, dk_aux2
        bne 2$
        mov r3, dk_aux2
2$:     jsr pc, bd_hex                  ; reload (the start if none)
        mov r1, dk_aux1
        bne 3$
        mov r3, dk_aux1
3$:     tst bd_open
        jne bd_many
        jsr pc, dk_wopen
        jcs bd_dkerr
4$:     cmp r3, r4
        bhis 5$
        cmp r3, #M6
        bhis 5$
        movb B6(r3), r0
        jsr pc, dk_put
        jcs bd_dkerr
        inc r3
        br  4$
5$:     jsr pc, dk_close
        jcs bd_dkerr
        clc
        rts pc

; A hexadecimal number at R5 (after spaces and a "&"; as the filing system
; reads its addresses) -> R1 (0 if there is none)
bd_hex: clr r1
1$:     cmpb (r5), #40
        bne 2$
        inc r5
        br  1$
2$:     cmpb (r5), #'&
        bne 3$
        inc r5
3$:     movb (r5), r0
        sub #'0, r0
        cmp r0, #9.
        blos 4$
        movb (r5), r0
        bic #40, r0
        sub #'A, r0
        cmp r0, #5
        bhi 9$
        add #10., r0
4$:     ash #4, r1
        add r0, r1
        inc r5
        br  3$
9$:     rts pc

; A + before the next number (spaces first): bd_rel = 1
bd_plus:
        clr bd_rel
1$:     cmpb (r5), #40
        bne 2$
        inc r5
        br  1$
2$:     cmpb (r5), #'+
        bne 3$
        inc r5
        inc bd_rel
3$:     rts pc

; *DELETE name
bd_cdel:
        mov r5, r0
        sub #B6, r0
        jsr pc, bd_name
        tst bd_open
        jne bd_many
        jsr pc, dk_delete
        bcc 1$
        cmp r0, #DKE_NFND
        jne bd_dkerr
        jmp bd_nfnd
1$:     clc
        rts pc

; *CAT [SD: | RAM:]: the files (name, length, load and execution addresses)
bd_ccat:
1$:     cmpb (r5), #40
        bne 2$
        inc r5
        br  1$
2$:     clr st_dev                      ; the device, from "SD:" or "RAM:"
        mov r5, r2
        clr r1
3$:     cmpb (r2), #40
        ble 4$
        inc r2
        inc r1
        br  3$
4$:     sub r1, r2
        tst r1
        beq 5$
        jsr pc, dk_name                 ; (an empty name after it is no error)
5$:     tst bd_open
        jne bd_many
        jsr pc, dk_cat0
        jcs bd_dkerr
6$:     jsr pc, dk_cnext
        bcc 7$
        tst r0
        jne bd_dkerr
        clc
        rts pc
7$:     mov #hdbuf+4, r1                ; the name, in 17 columns
        mov #16., r2
8$:     movb (r1)+, r0
        beq 9$
        jsr pc, sys_oswrch
        sob r2, 8$
9$:     inc r2
91$:    mov #40, r0
        jsr pc, sys_oswrch
        sob r2, 91$
        mov hdbuf+20., r0               ; the length
        jsr pc, bd_hex4
        tst st_ftype
        beq 10$
        mov hdbuf+24., r0               ; load and execution (data)
        jsr pc, bd_hex4
        mov hdbuf+26., r0
        jsr pc, bd_hex4
10$:    jsr pc, sys_osnewl
        br  6$

; A space and R0 in 4 hexadecimal digits
bd_hex4:
        mov r0, -(sp)
        mov #40, r0
        jsr pc, sys_oswrch
        mov #4, r1
1$:     mov (sp), r0
        ash #-12., r0
        bic #177760, r0
        add #'0, r0
        cmp r0, #'9
        blos 2$
        add #'A-'0-10., r0
2$:     jsr pc, sys_oswrch
        mov (sp), r0
        ash #4, r0
        mov r0, (sp)
        sob r1, 1$
        tst (sp)+
        rts pc

; ------------------------------------------------------------------ data
bd_cmds: .word bd_wload, bd_cload, bd_wsave, bd_csave, bd_wdel, bd_cdel
        .word bd_wcat, bd_ccat, bd_wdot, bd_ccat, 0
bd_open: .word 0                ; the handle of the open file (0: none)
bd_eof: .word 0                 ; 1: OSBGET already gave the end
bd_pos: .word 0
bd_sp:  .word 0                 ; the stack at the MOS call (errors: a BRK)
bd_a:   .word 0
bd_blk: .word 0                 ; the control block (PDP-11 address)
bd_after: .word 0               ; the text after the name
bd_rel: .word 0
bd_dktab: .word bd_mfault, bd_mfull, bd_mlong, bd_mname, bd_mnfnd, bd_mmany
bd_dknum: .byte 0xC7, 0xC6, 0xBF, 0xCC, 0xD6, 0xC0
bd_wload: .asciz /LOAD/
bd_wsave: .asciz /SAVE/
bd_wdel: .asciz /DELETE/
bd_wcat: .asciz /CAT/
bd_wdot: .asciz /./
bd_mnfnd: .asciz /File not found/
bd_mmany: .asciz /Too many open files/
bd_mfull: .asciz /Disc full/
bd_mlong: .asciz /Can't extend/
bd_mname: .asciz /Bad name/
bd_mchan: .asciz /Channel/
bd_meof: .asciz /EOF/
bd_mfault: .asciz /Disc fault/
        .even

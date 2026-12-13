; disk.s - Files for the support libraries of tools/conv6502.py (pet.s, bbc.s)
;
; The firmware's own file layer (sw/libsys/stcore.s): the configuration
; flash, the microSD ("SD:" before the name) and the RAM: disk ("RAM:"), in
; the slots of the BASIC. The converted programs write data files ("uPD1"; the
; BASIC's DIR shows them as DATA) and read data files or BASIC programs.
; One file is open at a time (stcore has one buffer).
;
; Every dk_ routine may change R0-R5 (the callers keep the 6502 registers).
; An error comes back from the dk_ routine with C = 1 and R0 = DKE_*; the file
; that was open is lost.

        .include "../../libsys/sys.s"
        .include "../../libsys/stcore.s"

DKE_DEV  = 1                     ; no card, or it does not answer
DKE_FULL = 2                     ; no free slot, or the RAM: disk is full
DKE_LONG = 3                     ; a file over 65024 bytes
DKE_NAME = 4                     ; a bad name
DKE_NFND = 5                     ; not found
DKE_BUSY = 6                     ; a file is already open

; ---------------------------------------------------------------- errors
; libsys's vector (sys_err, set by dk_init) comes here from inside a dk_ routine,
; with R0 = ER_*: back to that routine's caller with R0 = DKE_*
dk_err: cmp r0, #ER_DEVICE
        bne 1$
        mov #DKE_DEV, r0
        br  dk_fail
1$:     cmp r0, #ER_FULL
        bne 2$
        mov #DKE_FULL, r0
        br  dk_fail
2$:     cmp r0, #ER_LONG
        bne 3$
        mov #DKE_LONG, r0
        br  dk_fail
3$:     mov #DKE_NAME, r0
dk_fail:
        mov dk_sp, sp
        clr @#SPI0_CSR                  ; no device left selected
        clr dk_mode
        sec
        rts pc

; ---------------------------------------------------------------- start
; The mapping (the RAM: disk is reached through page 5) and the RAM: chain
dk_init:
        mov #dk_err, sys_err
        jsr pc, xm_map
        mov #RD_BLKS, rd_top
        jsr pc, rd_check
        clr dk_mode
        clr st_dev
        rts pc

; ---------------------------------------------------------------- names
; The name of R1 characters at R2 (PDP-11 address) -> st_dev, stname
dk_name:
        mov sp, dk_sp
        jsr pc, st_sname
        tst stname
        beq 8$
        clc
        rts pc
8$:     mov #DKE_NAME, r0
        sec
        rts pc

; ---------------------------------------------------------------- files
; Open the file stname for reading -> its length (dk_len), type (dk_type: 0
; a BASIC program, 1 data) and aux words (dk_aux1, dk_aux2)
dk_ropen:
        mov sp, dk_sp
        tst dk_mode
        bne dk_busy
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        mov #DKE_NFND, r0
        sec
        rts pc
1$:     mov r1, st_slot
        mov hdbuf+20., st_len           ; (16 bits: past 64 KB, 64 KB)
        clr st_lenh
        tst hdbuf+28.
        beq 11$
        mov #-1, st_len
11$:    mov st_len, dk_len
        mov st_ftype, dk_type
        mov hdbuf+24., dk_aux1
        mov hdbuf+26., dk_aux2
        tst dk_type                     ; (a program has no aux words)
        bne 2$
        clr dk_aux1
        clr dk_aux2
2$:     jsr pc, st_ropen
        mov #1, dk_mode
        clc
        rts pc

dk_busy:
        mov #DKE_BUSY, r0
        sec
        rts pc

; The next byte -> R0; C = 1 at the end (R0 = 0)
dk_get: mov sp, dk_sp
        cmp dk_mode, #1
        bne 8$
        jsr pc, st_getc
        bcs 8$
        rts pc
8$:     clr r0
        sec
        rts pc

; Open the file stname for writing (a data file with dk_aux1 and dk_aux2;
; one with the same name is replaced)
dk_wopen:
        mov sp, dk_sp
        tst dk_mode
        bne dk_busy
        jsr pc, st_ready
        jsr pc, st_create
        mov #1, st_wtype
        mov dk_aux1, st_aux1
        mov dk_aux2, st_aux2
        jsr pc, st_wopen
        mov #2, dk_mode
        clc
        rts pc

; Write R0
dk_put: mov sp, dk_sp
        cmp dk_mode, #2
        bne 9$
        jsr pc, st_putc
9$:     clc
        rts pc

; Close the open file (written: its header goes now)
dk_close:
        mov sp, dk_sp
        cmp dk_mode, #2
        bne 1$
        jsr pc, st_wclose
        br  2$
1$:     tst dk_mode
        beq 2$
        jsr pc, st_rclose
2$:     clr dk_mode
        clc
        rts pc

; Delete the file stname
dk_delete:
        mov sp, dk_sp
        tst dk_mode
        bne dk_busy
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        mov #DKE_NFND, r0
        sec
        rts pc
1$:     jsr pc, st_kill
        clc
        rts pc

; The catalogue of the device st_dev: dk_cat0, then dk_cnext gives each file
; in hdbuf (the name at hdbuf+4, the length at hdbuf+20, the type in st_ftype)
; until C = 1 with R0 = 0 (the end)
dk_cat0:
        mov sp, dk_sp
        tst dk_mode
        bne dk_busy
        jsr pc, st_ready
        clr dk_slot
        clr dk_nfree
        clc
        rts pc

dk_cnext:
        mov sp, dk_sp
1$:     mov dk_slot, r1
        cmp st_dev, #2
        beq 5$
        jsr pc, st_nslots
        cmp r1, r0
        bhis 8$
        jsr pc, st_hdr
        jsr pc, st_used
        mfps -(sp)                      ; (C: a free slot)
        jsr pc, st_next                 ; (past all the slots of a file)
        mov r1, dk_slot
        mtps (sp)+
        bcc 9$
        inc dk_nfree                    ; a free slot
        br  1$
5$:     cmp r1, rd_top                  ; RAM: the chain
        bhis 7$
        jsr pc, st_hdr
        jsr pc, st_used
        bcs 7$
        jsr pc, rd_next
        mov r1, dk_slot
9$:     clc
        rts pc
7$:     mov rd_top, r0                  ; RAM: the free KB
        sub r1, r0
        bpl 71$
        clr r0
71$:    asr r0
        mov r0, dk_nfree
8$:     clr r0
        sec
        rts pc

; ---------------------------------------------------------------- data
dk_sp:  .word 0                 ; the stack at the call of the dk_ routine
dk_mode: .word 0                ; 0 nothing open, 1 reading, 2 writing
dk_len: .word 0                 ; length, type and aux words of the file read
dk_type: .word 0
dk_aux1: .word 0                ; (and of the file to write)
dk_aux2: .word 0
dk_slot: .word 0                ; the catalogue: next slot or block
dk_nfree: .word 0               ; free slots (RAM: free KB) after the catalogue

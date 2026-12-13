; storage.s - BASIC programs on the flash, the microSD and the RAM: disk:
; SAVE, LOAD, DIR and KILL, and SERVE (the card for the PC). The files
; themselves are stcore.s (shared with the support libraries of
; tools/conv6502.py); docs/basic.md section 7.

; The file name in the string at descriptor R0 -> st_dev and stname (st_sname)
        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  autoboot, ccol, clear_vars, cont_line, crunch, detok, dir_entry
        .globl  end_stmt, errjmp, expr_str, e_badfile, e_file, e_value, fresh_line
        .globl  hdbuf, ins_line, kb_break, linbuf, outhook, pnum_u, puts, p_putc
        .globl  rd_dir, ready, run_all, sdbuf, sd_init, sd_read, sd_write, skip_sp
        .globl  stname, st_arg, st_aux1, st_aux2, st_create, st_dev, st_find, st_ftype
        .globl  st_getc, st_hdr, st_kill, st_len, st_nslots, st_putc, st_rclose
        .globl  st_ready, st_ropen, st_slot, st_sname, st_sum, st_used, st_wclose
        .globl  st_wopen, st_wtype, s_dir, s_kill, s_load, s_save, s_serve, tmp_free
        .globl  txtbeg, txtend, run_file, excode, exec, color, p_init, k_init
        .globl  snd_init, snd_stop, bs_stop, bg_reset, st_run, st_setlen, st_next
        .text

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

; RUN "[SD:|RAM:]NAME": an executable runs (exec, docs/loader.md) and the
; BASIC goes on after the RUN when it ends; a BASIC program is loaded and run,
; as LOAD and RUN
run_file:
        jsr pc, st_arg
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        jmp e_file
1$:     mov st_ftype, r0
        beq 3$
        cmp r0, #2
        beq 2$
        jmp e_badfile           ; data
2$:     jsr pc, x_run
        jmp end_stmt
3$:     jsr pc, bs_stop         ; (RUN: the samples' voices stop)
        mov #1, st_run
        jmp ld_found

; The executable named stname, and back: its exit code in excode, and the
; devices as the BASIC had them (the program may have changed any): the screen
; in text and cleared with the BASIC's colour, the keyboard, the sound and the
; samples, the GPU. The BASIC's memory and vectors are as it left them.
x_run:  mov color, -(sp)
        jsr pc, exec
        bcc 1$
        jmp e_file
1$:     mov r0, excode
        jsr pc, p_init
        mov (sp)+, color
        mov #14, r0             ; cleared with it
        jsr pc, p_putc
        jsr pc, k_init
        jsr pc, snd_init
        jsr pc, bs_stop
        jmp bg_reset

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
        jsr pc, st_setlen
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
5$:     jsr pc, st_next         ; (past all the slots of a file)
        cmp r1, r3
        blo 2$
6$:     clr kb_break
        mov r2, r0
        jsr pc, pnum_u
        mov #m_slots, r0
        jsr pc, puts
        jmp end_stmt

; SERVE: the microSD for the PC, block by block, over the serial line (the
; console's UART, 115200 8N1; tools/sdcard.py with a target serial:PORT), until
; ESC or the PC's QUIT. docs/basic.md section 7.5. A packet from the PC:
;   command, block (16 bits, low byte first), [512 bytes: WRITE], CRC
; and the answer:
;   status, [3 bytes: INFO; 512: READ], CRC
; The CRC: CRC-16/XMODEM (polynomial 1021, initial 0) of the bytes before it,
; low byte first. Commands: "I" INFO (initialises the card; "uP", version 2),
; "R" READ, "W" WRITE, "Q" QUIT, and (version 2) "B" SPEED: the line's speed
; in the block's place (0 115200, 1 460800, 2 921600: the DL11's XCSR bits
; 4-3); the answer goes at the old speed, then the line changes; at a faster
; speed, SV_TRY frames without a good packet take it back to 115200 (so does
; QUIT or ESC). Status: 0 good, 1 bad CRC (not executed), 2 the card does not answer,
; 3 unknown command (or a speed the board does not have). A packet with more
; than SV_TMO frames (60 Hz) between two bytes is dropped.
SV_TMO  = 15.
SV_TRY = 120.

s_serve:
        jsr pc, fresh_line
        mov #m_serve, r0
        jsr pc, puts
        jsr pc, sd_init         ; (if there is no card, INFO will try again)
        clr kb_break
        clr sv_prob
        tstb @#RCSR             ; what came before is not ours
        bpl sv_next
        tst @#RBUF
sv_next:
        clr sv_inpk
        jsr pc, sv_getc         ; the command
        jcs sv_esc
        mov r0, sv_cmd
        inc sv_inpk
        jsr pc, sv_getc         ; the block
        jcs sv_drop
        movb r0, sv_blk
        jsr pc, sv_getc
        jcs sv_drop
        movb r0, sv_blk+1
        cmp sv_cmd, #'W
        bne 2$
        mov #sdbuf, r4          ; the data of WRITE
        mov #512., r2
1$:     jsr pc, sv_getc
        jcs sv_drop
        movb r0, (r4)+
        sob r2, 1$
2$:     jsr pc, sv_getc         ; the CRC
        jcs sv_drop
        movb r0, sv_crc
        jsr pc, sv_getc
        jcs sv_drop
        movb r0, sv_crc+1
        clr r3                  ; is it right?
        mov sv_cmd, r0
        jsr pc, crc16
        movb sv_blk, r0
        jsr pc, crc16
        movb sv_blk+1, r0
        jsr pc, crc16
        cmp sv_cmd, #'W
        bne 4$
        mov #sdbuf, r4
        mov #512., r2
3$:     movb (r4)+, r0
        jsr pc, crc16
        sob r2, 3$
4$:     clr r2                  ; R2 = status
        cmp r3, sv_crc
        beq 5$
        mov #1, r2
        br  sv_ans
5$:     mov @#VGA_FRM, sv_t0    ; (a good packet: the time starts again)
        mov sv_blk, r3
        mov #sdbuf, r4
        cmp sv_cmd, #'I
        bne 6$
        jsr pc, sd_init
        br  sv_card
6$:     cmp sv_cmd, #'R
        bne 7$
        jsr pc, sd_read
        br  sv_card
7$:     cmp sv_cmd, #'W
        bne 8$
        jsr pc, sd_write
        br  sv_card
8$:     cmp sv_cmd, #'Q
        beq sv_ans
        cmp sv_cmd, #'B
        bne 9$
        cmp r3, #2              ; SPEED: one the board has?
        bhi 9$
        mov #1, r0
        ash r3, r0
        bit r0, #CON_SPD
        beq 9$
        mov r3, sv_new
        br  sv_ans
9$:     mov #3, r2              ; unknown
        br  sv_ans
sv_card:
        bcc sv_ans
        mov #2, r2
sv_ans: clr r3                  ; the answer
        mov r2, r0
        jsr pc, sv_putc
        tst r2
        bne 3$
        cmp sv_cmd, #'I
        bne 1$
        mov #'u, r0
        jsr pc, sv_putc
        mov #'P, r0
        jsr pc, sv_putc
        mov #2, r0              ; (version 2: SPEED)
        jsr pc, sv_putc
1$:     cmp sv_cmd, #'R
        bne 3$
        mov #sdbuf, r4
        mov #512., r2
2$:     movb (r4)+, r0
        jsr pc, sv_putc
        sob r2, 2$
        clr r2
3$:     mov r3, r4              ; the CRC
        movb r4, r0
        jsr pc, sv_putc
        swab r4
        movb r4, r0
        jsr pc, sv_putc
        tst r2
        jne sv_next
        cmp sv_cmd, #'Q         ; QUIT: done
        beq sv_end
        cmp sv_cmd, #'B         ; SPEED: now
        jne sv_next
        mov sv_new, r0
        jsr pc, sv_speed
        mov sv_new, sv_prob
        mov @#VGA_FRM, sv_t0
        jbr sv_next
sv_drop:
        tst kb_break            ; a packet cut short: drop it (or ESC)
        bne sv_esc
        jbr sv_next
sv_esc: clr kb_break
sv_end: clr r0                  ; back to the console's speed
        jsr pc, sv_speed
        mov #m_served, r0
        jsr pc, puts
        jmp end_stmt

; A byte from the serial line -> R0, C = 0; C = 1 on ESC or, inside a packet
; (sv_inpk), after SV_TMO frames without one
sv_getc:
        mov r1, -(sp)
        mov @#VGA_FRM, r1
1$:     tstb @#RCSR
        bmi 2$
        tst kb_break
        bne 8$
        tst sv_inpk
        bne 3$
        tst sv_prob             ; at a faster speed: back to 115200 after
        beq 1$                  ; SV_TRY frames without a good packet
        mov @#VGA_FRM, r0
        sub sv_t0, r0
        cmp r0, #SV_TRY
        blo 1$
        clr r0
        jsr pc, sv_speed
        clr sv_prob
        br  1$
3$:     mov @#VGA_FRM, r0
        sub r1, r0
        cmp r0, #SV_TMO
        blo 1$
8$:     mov (sp)+, r1
        sec
        rts pc
2$:     mov @#RBUF, r0
        bic #177400, r0
        mov (sp)+, r1
        clc
        rts pc

; The line's speed R0 (0-2), once the last byte is out (R0, R1 lost)
sv_speed:
1$:     tstb @#XCSR
        bpl 1$
        mov @#XCSR, r1
        bic #CON_SPDM, r1
        ash #3, r0
        bis r0, r1
        mov r1, @#XCSR
        rts pc

; Send the byte R0 over the serial line, adding it to the CRC in R3
sv_putc:
        tstb @#XCSR
        bpl sv_putc
        mov r0, @#XBUF
; CRC-16/XMODEM: R3 with the byte R0 (R0 is lost)
crc16:  mov r1, -(sp)
        swab r0
        bic #377, r0
        xor r0, r3
        mov #8., r1
1$:     asl r3
        bcc 2$
        mov #10041, r0          ; 1021 hex
        xor r0, r3
2$:     sob r1, 1$
        mov (sp)+, r1
        rts pc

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
        mov r1, -(sp)
        mov hdbuf+28., r0       ; the length: 32 bits
        mov hdbuf+20., r1
        jsr pc, pnum_l
        mov (sp)+, r1
        mov st_ftype, r0        ; data, an executable
        beq 4$
        asl r0
        mov m_kind-2(r0), r0
        jsr pc, puts
4$:     mov #12, r0
        jsr pc, p_putc
        mov (sp)+, r4
        rts pc

; R0:R1 (unsigned, below 327,680,000) in decimal
pnum_l: tst r0
        bne 1$
        mov r1, r0
        jmp pnum_u
1$:     mov r2, -(sp)
        div #10000., r0         ; R0 = the ten thousands, R1 the rest
        jsr pc, pnum_u
        mov r1, r2
        mov #1000., -(sp)       ; the rest in four digits
2$:     mov r2, r1
        clr r0
        div (sp), r0
        mov r1, r2
        add #'0, r0
        jsr pc, p_putc
        mov (sp), r1
        clr r0
        div #10., r0
        mov r0, (sp)
        bne 2$
        tst (sp)+
        mov (sp)+, r2
        rts pc

; ---------------------------------------------------------------- data
m_kind: .word m_data, m_prog
m_data: .asciz / DATA/
m_prog: .asciz / PROG/
m_serve: .ascii /SD SERVER (ESC ENDS)/
        .byte 12, 0
m_served: .ascii /SERVER DONE/
        .byte 12, 0
m_slots: .ascii / SLOTS FREE/
        .byte 12, 0
        .even
sv_cmd: .word 0                 ; SERVE: the command, the block, the CRC received
sv_blk: .word 0
sv_crc: .word 0
sv_inpk: .word 0                ; 1: inside a packet (time limit)
sv_new: .word 0                 ; SPEED: the speed asked for
sv_prob: .word 0                ; not 0: a faster speed
sv_t0:  .word 0                 ; the frame of the last good packet (or the change)
st_run: .word 0                 ; LOAD then RUN (autoboot)
excode: .word 0                 ; the last executable's exit code (EXITCODE)
errjmp: .word 0                 ; if not 0, an error jumps there quietly

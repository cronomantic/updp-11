; bsample.s - The BASIC's sound by samples (docs/audio.md, docs/basic.md section 9)
;
; libsys's samples.s plays them (docs/libsys.md); here are the statements'
; arguments. Only where the SoC has the audio device (AUDIO_CSR in
; updp11_soc.mac: the Tang Nano 20K); elsewhere each statement gives ?NOT
; AVAILABLE.
;
; The samples are files of signed bytes, loaded into the VRAM's strip of rows
; 960-1023; the program only uses their numbers. Loading a number again reuses
; its place if the new file fits in it (a program that loads its samples each
; RUN does not use the strip up); NEW empties the table. RUN, NEW, Esc and an
; error stop the voices; a program that ends normally leaves them playing (as
; PLAY's music).
;
;   SLOAD n, "name" [, hz]      the file as sample n (0-15), recorded at hz Hz
;                               (11025 if not given)
;   SPLAY v, n [, vol [, pan [, loop]]]   sample n on voice v (0-7): volume 0-15
;                               (15), pan -7 (left) to 7 (right) (0), loop 1 (0:
;                               once)
;   SSTOP [v]                   stops voice v, or all of them
;   SVOL v, vol [, pan]         a voice's volume and pan, at once
;   SRATE v, hz                 a voice's rate, at once (its pitch)
;   SPLAY(v)                    (function) 1 while voice v plays, 0 when not

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  arg_int, bs_stop, comma, end_stmt, etype, expr_int, e_file
        .globl  e_unavail, e_value, f_splayn, g_more, skip_sp, st_arg
        .globl  s_sload, s_splay, s_srate, s_sstop, s_svol
        .globl  sm_stop, sm_load, sm_play, sm_vol, sm_rate, sm_busy
        .text

; RUN, Esc, an error: every voice stops (keeps every register)
bs_stop:
        mov r0, -(sp)
        mov #-1, r0
        jsr pc, sm_stop
        mov (sp)+, r0
        rts pc

        .if df AUDIO_CSR

; An optional ", integer" -> R0 and C clear; none: C set
bs_opt: jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        clc
        rts pc
1$:     sec
        rts pc

; ------------------------------------------------------------- statements
; SLOAD n, "name" [, hz]
s_sload:
        jsr pc, expr_int
        mov r0, bs_a
        jsr pc, comma
        jsr pc, st_arg
        jsr pc, bs_opt
        bcc 1$
        mov #11025., r0         ; (none given)
1$:     mov r0, r1
        mov bs_a, r0
        jsr pc, sm_load
        bcs 2$
        jmp end_stmt
2$:     jmp e_file

; SPLAY v, n [, vol [, pan [, loop]]]
s_splay:
        jsr pc, expr_int
        mov r0, bs_a            ; v
        jsr pc, comma
        jsr pc, expr_int
        mov r0, bs_a+2          ; n
        mov #15., bs_a+4        ; the defaults
        clr bs_a+6
        clr bs_a+8.
        jsr pc, bs_opt
        bcs 1$
        mov r0, bs_a+4
        jsr pc, bs_opt
        bcs 1$
        mov r0, bs_a+6
        jsr pc, bs_opt
        bcs 1$
        mov r0, bs_a+8.
1$:     mov #bs_a, r0
        jsr pc, sm_play
        jmp end_stmt

; SSTOP [v]
s_sstop:
        jsr pc, g_more
        bne 1$
        mov #-1, r0             ; all of them
        br  2$
1$:     jsr pc, expr_int
        cmp r0, #7
        bhi 3$
2$:     jsr pc, sm_stop
        jmp end_stmt
3$:     jmp e_value

; SVOL v, vol [, pan]
s_svol: jsr pc, expr_int
        mov r0, bs_a
        jsr pc, comma
        jsr pc, expr_int
        mov r0, bs_a+2
        clr bs_a+4
        jsr pc, bs_opt
        bcs 1$
        mov r0, bs_a+4
1$:     mov bs_a, r0
        mov bs_a+2, r1
        mov bs_a+4, r2
        jsr pc, sm_vol
        jmp end_stmt

; SRATE v, hz
s_srate:
        jsr pc, expr_int
        mov r0, bs_a
        jsr pc, comma
        jsr pc, expr_int
        mov r0, r1
        mov bs_a, r0
        jsr pc, sm_rate
        jmp end_stmt

; SPLAY(v): 1 while voice v plays
f_splayn:
        jsr pc, arg_int
        jsr pc, sm_busy
        clr etype
        rts pc

bs_a:   .blkw 5                 ; the statement's integers (a libsys block)

        .iff

; Without the audio device: ?NOT AVAILABLE
s_sload:
s_splay:
s_sstop:
s_svol:
s_srate:
f_splayn:
        jmp e_unavail

        .endc

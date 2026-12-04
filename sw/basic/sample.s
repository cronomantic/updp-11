; sample.s - The BASIC's sound by samples (docs/audio.md, docs/basic.md section 9)
;
; Only where the SoC has the audio device (AUDIO_CSR in updp11_soc.mac: the Tang
; Nano 20K); elsewhere each statement gives ?NOT AVAILABLE.
;
; The samples are files of signed bytes, loaded into the VRAM's strip of rows
; 960-1023 (128 KB from byte 0x1E0000, docs/audio.md section 1), one after the
; other; a table keeps each one's place, length and rate, so the program only
; uses its number. Loading a number again reuses its place if the new file fits
; in it (a program that loads its samples each RUN does not use the strip up);
; NEW empties the table. RUN, NEW, Esc and an error stop the voices; a program
; that ends normally leaves them playing (as PLAY's music).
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
        .globl  arg_int, comma, end_stmt, etype, expr_int, e_badfile, e_file, e_mem
        .globl  e_unavail, e_value, f_splayn, g_clip, g_clipall, g_more, hdbuf
        .globl  skip_sp, sm_new, sm_stop, st_arg, st_find, st_getc, st_len, st_rclose
        .globl  st_ready, st_ropen, st_slot, st_sum, s_sload, s_splay, s_srate
        .globl  s_sstop, s_svol
        .text

        .if df AUDIO_CSR

SM_N = 16.                      ; samples
SM_Y0 = 960.                    ; the strip: VRAM rows 960-1023
SM_Y1 = 1024.

; NEW (and power-up): the table empty, the voices stopped
sm_new: mov #sm_len, r0
        mov #SM_N, r1
1$:     clr (r0)+
        sob r1, 1$
        mov #sm_cap, r0
        mov #SM_N, r1
2$:     clr (r0)+
        sob r1, 2$
        clr sm_ax
        mov #SM_Y0, sm_ay
sm_stop:
        clr @#AUDIO_ON
        rts pc

; hz (R0) -> RATE: 4096 x hz / 48000 = hz x 32 / 375, rounded (at least 1)
sm_rate:
        tst r0
        jle sm_bad
        mov r0, r1
        mul #32., r0            ; R0:R1 = hz x 32
        add #187., r1
        adc r0
        div #375., r0
        tst r0
        jeq sm_bad
        rts pc

; vol (R0, 0-15), pan (R1, -7 to 7) -> VOL (R0): 7-0 left, 15-8 right
sm_vol: cmp r0, #15.
        jhi sm_bad
        cmp r1, #-7.
        jlt sm_bad
        cmp r1, #7.
        jgt sm_bad
        mov r2, -(sp)
        mov r3, -(sp)
        mov r0, r3
        mul #17., r3            ; R3 = the full volume, 0-255
        mov r3, sm_l
        mov r3, sm_r
        tst r1
        beq 3$
        bgt 1$
        add #7., r1             ; left: the right one goes down
        mov r1, r2
        mul r3, r2
        div #7., r2
        mov r2, sm_r
        br  3$
1$:     neg r1                  ; right: the left one goes down
        add #7., r1
        mov r1, r2
        mul r3, r2
        div #7., r2
        mov r2, sm_l
3$:     mov sm_r, r0
        swab r0
        bis sm_l, r0
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc

; The voice (R0, 0-7) chosen: VSEL, and its bit in sm_bit
sm_voice:
        cmp r0, #7
        jhi sm_bad
        mov r0, @#AUDIO_VSEL
        mov #1, r1
        ash r0, r1
        mov r1, sm_bit
        rts pc

; An optional ", integer" -> R0 and C clear; none: C set
sm_opt: jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        clc
        rts pc
1$:     sec
        rts pc

sm_bad: jmp e_value

; ------------------------------------------------------------- statements
; SLOAD n, "name" [, hz]
s_sload:
        jsr pc, expr_int
        cmp r0, #SM_N-1
        jhi sm_bad
        asl r0
        mov r0, sm_i            ; the table's index (bytes)
        jsr pc, comma
        jsr pc, st_arg
        jsr pc, sm_opt
        bcc 11$
        mov #11025., r0         ; (none given)
11$:    jsr pc, sm_rate
        mov r0, sm_rt
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        jmp e_file
1$:     mov r1, st_slot
        mov hdbuf+20., st_len
        mov hdbuf+22., sm_sum
        mov st_len, r0
        jeq sm_bad              ; an empty file
        cmp r0, #-2
        jhis sm_bad
        mov sm_i, r1
        cmp r0, sm_cap(r1)      ; the place it had, if it fits there
        blos 3$
        inc r0                  ; a new place, at the end (even)
        bic #1, r0
        mov r0, sm_cnt            ; its size
        mov sm_ax, r2           ; where the strip's next free byte is
        mov sm_ay, r3
        mov r0, r1              ; rows: size / 2048 (unsigned), the rest to x
        swab r1
        bic #177400, r1
        asr r1
        asr r1
        asr r1
        bic #174000, r0
        add r0, r2
        cmp r2, #2048.
        blo 2$
        sub #2048., r2
        inc r1
2$:     add r1, r3
        cmp r3, #SM_Y1
        blo 21$
        bhi 22$
        tst r2
        beq 21$
22$:    jmp e_mem               ; the strip is full (NEW empties it)
21$:    mov sm_i, r1
        mov sm_ax, sm_x(r1)
        mov sm_ay, sm_y(r1)
        mov sm_cnt, sm_cap(r1)
        mov r2, sm_ax
        mov r3, sm_ay
3$:     clr sm_len(r1)          ; (not there while it loads)
        mov sm_x(r1), sm_px
        mov sm_y(r1), sm_py
        jsr pc, st_ropen
        jsr pc, g_clipall
        mov st_len, sm_cnt        ; bytes left
; each piece up to the end of a row: a WRITE of it
4$:     tst sm_cnt
        beq 7$
        mov #2048., r0
        sub sm_px, r0
        cmp sm_cnt, r0
        bhis 41$
        mov sm_cnt, r0
41$:    mov r0, sm_w
        sub r0, sm_cnt
        mov #GC_WRITE, @#GPU_CMD
        mov sm_px, @#GPU_CMD
        mov sm_py, @#GPU_CMD
        mov r0, @#GPU_CMD
        mov #1, @#GPU_CMD
5$:     jsr pc, st_getc         ; the low byte
        bcc 51$
        clr r0
51$:    bic #177400, r0
        mov r0, sm_wd
        dec sm_w
        beq 6$
        jsr pc, st_getc         ; the high byte
        bcc 52$
        clr r0
52$:    swab r0
        clrb r0
        bis r0, sm_wd
        mov sm_wd, @#GPU_CMD
        dec sm_w
        bne 5$
        br  61$
6$:     mov sm_wd, @#GPU_CMD
61$:    clr sm_px               ; the next piece: the next row
        inc sm_py
        br  4$
7$:     jsr pc, g_clip
        jsr pc, st_rclose
        cmp st_sum, sm_sum
        beq 8$
        jmp e_badfile
8$:     mov sm_i, r1
        mov st_len, sm_len(r1)
        mov sm_rt, sm_rtab(r1)
        jmp end_stmt

; SPLAY v, n [, vol [, pan [, loop]]]
s_splay:
        jsr pc, expr_int
        mov r0, sm_v
        jsr pc, comma
        jsr pc, expr_int
        cmp r0, #SM_N-1
        jhi sm_bad
        asl r0
        mov r0, sm_i
        tst sm_len(r0)
        jeq sm_bad              ; not loaded
        mov #15., sm_vl         ; the defaults
        clr sm_pn
        clr sm_lp
        jsr pc, sm_opt
        bcs 1$
        mov r0, sm_vl
        jsr pc, sm_opt
        bcs 1$
        mov r0, sm_pn
        jsr pc, sm_opt
        bcs 1$
        mov r0, sm_lp
1$:     mov sm_vl, r0
        mov sm_pn, r1
        jsr pc, sm_vol
        mov r0, sm_vw
        mov sm_v, r0
        jsr pc, sm_voice
        mov sm_i, r1
        mov sm_y(r1), r0        ; the address: y x 2048 + x
        mov r0, r2
        ash #11., r2
        bis sm_x(r1), r2
        mov r2, @#AUDIO_ADRL
        ash #-5, r0
        mov r0, @#AUDIO_ADRH
        mov sm_len(r1), @#AUDIO_LENL
        clr @#AUDIO_LENH
        mov sm_rtab(r1), @#AUDIO_RATE
        mov sm_vw, @#AUDIO_VOL
        mov #AUDIO_ONE, @#AUDIO_CTL
        tst sm_lp
        beq 2$
        clr @#AUDIO_CTL
2$:     bic sm_bit, @#AUDIO_ON  ; 0 -> 1: it starts (again)
        bis sm_bit, @#AUDIO_ON
        jmp end_stmt

; SSTOP [v]
s_sstop:
        jsr pc, g_more
        bne 1$
        clr @#AUDIO_ON
        jmp end_stmt
1$:     jsr pc, expr_int
        jsr pc, sm_voice
        bic sm_bit, @#AUDIO_ON
        jmp end_stmt

; SVOL v, vol [, pan]
s_svol: jsr pc, expr_int
        mov r0, sm_v
        jsr pc, comma
        jsr pc, expr_int
        mov r0, sm_vl
        clr sm_pn
        jsr pc, sm_opt
        bcs 1$
        mov r0, sm_pn
1$:     mov sm_vl, r0
        mov sm_pn, r1
        jsr pc, sm_vol
        mov r0, sm_vw
        mov sm_v, r0
        jsr pc, sm_voice
        mov sm_vw, @#AUDIO_VOL
        jmp end_stmt

; SRATE v, hz
s_srate:
        jsr pc, expr_int
        mov r0, sm_v
        jsr pc, comma
        jsr pc, expr_int
        jsr pc, sm_rate
        mov r0, sm_vw
        mov sm_v, r0
        jsr pc, sm_voice
        mov sm_vw, @#AUDIO_RATE
        jmp end_stmt

; SPLAY(v): 1 while voice v plays
f_splayn:
        jsr pc, arg_int
        jsr pc, sm_voice
        clr r0
        bit sm_bit, @#AUDIO_ON
        beq 1$
        inc r0
1$:     clr etype
        rts pc

; ------------------------------------------------------------------ data
sm_x:   .blkw SM_N              ; each sample: its place (VRAM x, y), length,
sm_y:   .blkw SM_N              ; the room it has (even) and its RATE
sm_len: .blkw SM_N
sm_cap: .blkw SM_N
sm_rtab: .blkw SM_N
sm_ax:  .word 0                 ; the strip's next free byte
sm_ay:  .word SM_Y0
sm_i:   .word 0
sm_rt:  .word 0
sm_sum: .word 0
sm_cnt:   .word 0
sm_w:   .word 0
sm_wd:  .word 0
sm_px:  .word 0
sm_py:  .word 0
sm_v:   .word 0
sm_vl:  .word 0
sm_pn:  .word 0
sm_lp:  .word 0
sm_vw:  .word 0
sm_bit: .word 0
sm_l:   .word 0
sm_r:   .word 0

        .iff

; Without the audio device: ?NOT AVAILABLE
sm_new:
sm_stop:
        rts pc
s_sload:
s_splay:
s_sstop:
s_svol:
s_srate:
f_splayn:
        jmp e_unavail

        .endc

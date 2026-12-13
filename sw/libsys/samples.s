; samples.s - Sound by samples on the audio device (libsys, docs/libsys.md, docs/audio.md)
;
; Only where the SoC has the audio device (AUDIO_CSR in updp11_soc.mac: the Tang
; Nano 20K); elsewhere only sm_new and sm_stop are here (they do nothing).
;
; The samples are files of signed bytes, loaded into the VRAM's strip of rows
; 960-1023 (128 KB from byte 0x1E0000, docs/audio.md section 1), one after the
; other; a table keeps each one's place, length and rate, so a program only
; uses its number (0-15). Loading a number again reuses its place if the new
; file fits in it (a program that loads its samples each run does not use the
; strip up); sm_new empties the table. Eight voices (0-7). ER_VALUE for an
; argument out of range.

        .include "libsys.mac"

        .if df AUDIO_CSR

SM_N = 16.                      ; samples
SM_Y0 = 960.                    ; the strip: VRAM rows 960-1023
SM_Y1 = 1024.

; The table empty, the voices stopped
sm_new: mov r0, -(sp)
        mov r1, -(sp)
        mov #sm_len, r0
        mov #SM_N, r1
1$:     clr (r0)+
        sob r1, 1$
        mov #sm_cap, r0
        mov #SM_N, r1
2$:     clr (r0)+
        sob r1, 2$
        clr sm_ax
        mov #SM_Y0, sm_ay
        clr @#AUDIO_ON
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Stops voice R0 (0-7; -1: all of them)
sm_stop:
        cmp r0, #-1
        bne 1$
        clr @#AUDIO_ON
        rts pc
1$:     jsr pc, sm_voice
        bic sm_bit, @#AUDIO_ON
        rts pc

; hz (R0) -> RATE (R0): 4096 x hz / 48000 = hz x 32 / 375, rounded (at least 1)
sm_hz:  tst r0
        jle sm_bad
        mov r1, -(sp)
        mov r0, r1
        mul #32., r0            ; R0:R1 = hz x 32
        add #187., r1
        adc r0
        div #375., r0
        mov (sp)+, r1
        tst r0
        jeq sm_bad
        rts pc

; vol (R0, 0-15), pan (R1, -7 to 7) -> VOL (R0): 7-0 left, 15-8 right
sm_vw:  cmp r0, #15.
        jhi sm_bad
        cmp r1, #-7.
        jlt sm_bad
        cmp r1, #7.
        jgt sm_bad
        mov r1, -(sp)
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
        mov (sp)+, r1
        rts pc

; The voice (R0, 0-7) chosen: VSEL, and its bit in sm_bit
sm_voice:
        cmp r0, #7
        jhi sm_bad
        mov r0, @#AUDIO_VSEL
        mov r1, -(sp)
        mov #1, r1
        ash r0, r1
        mov r1, sm_bit
        mov (sp)+, r1
        rts pc

sm_bad: mov #ER_VALUE, r0
        jmp @sys_err

; Sample R0 (0-15), recorded at R1 Hz, from the file named stname (st_sname):
; C = 1 if there is no such file. ER_MEM if the strip is full (sm_new empties
; it), ER_BADFILE if its sum does not match, ER_VALUE if it is empty.
sm_load:
        cmp r0, #SM_N-1
        jhi sm_bad
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        asl r0
        mov r0, sm_i            ; the table's index (bytes)
        mov r1, r0
        jsr pc, sm_hz
        mov r0, sm_rt
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        sec
        rts pc
1$:     mov r1, st_slot
        jsr pc, st_setlen
        mov hdbuf+22., sm_sum
        tst st_lenh             ; (more than 64 KB: too long)
        jne sm_bad
        mov st_len, r0
        jeq sm_bad              ; an empty file
        cmp r0, #-2
        jhis sm_bad
        mov sm_i, r1
        cmp r0, sm_cap(r1)      ; the place it had, if it fits there
        blos 3$
        inc r0                  ; a new place, at the end (even)
        bic #1, r0
        mov r0, sm_cnt          ; its size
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
22$:    mov #ER_MEM, r0         ; the strip is full
        jmp @sys_err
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
        mov st_len, sm_cnt      ; bytes left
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
7$:     jsr pc, g_reclip
        jsr pc, st_rclose
        cmp st_sum, sm_sum
        beq 8$
        mov #ER_BADFILE, r0
        jmp @sys_err
8$:     mov sm_i, r1
        mov st_len, sm_len(r1)
        mov sm_rt, sm_rtab(r1)
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        clc
        rts pc

; R0 -> {voice, sample, volume (0-15), pan (-7 left to 7 right), loop (0 once,
; 1 for ever)}: the sample on the voice, from its start. ER_VALUE also for a
; sample not loaded.
sm_play:
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r0, r3              ; the block
        mov 2(r3), r1           ; the sample
        cmp r1, #SM_N-1
        jhi sm_bad
        asl r1
        tst sm_len(r1)
        jeq sm_bad              ; not loaded
        mov 4(r3), r0
        mov r1, r2
        mov 6(r3), r1
        jsr pc, sm_vw
        mov r0, sm_vv
        mov r2, r1
        mov (r3), r0
        jsr pc, sm_voice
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
        mov sm_vv, @#AUDIO_VOL
        mov #AUDIO_ONE, @#AUDIO_CTL
        tst 8.(r3)
        beq 2$
        clr @#AUDIO_CTL
2$:     bic sm_bit, @#AUDIO_ON  ; 0 -> 1: it starts (again)
        bis sm_bit, @#AUDIO_ON
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Voice R0's volume R1 (0-15) and pan R2 (-7 to 7), at once
sm_vol: mov r0, -(sp)
        mov r1, -(sp)
        jsr pc, sm_voice
        mov r1, r0
        mov r2, r1
        jsr pc, sm_vw
        mov r0, @#AUDIO_VOL
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Voice R0's rate: R1 Hz, at once (its pitch)
sm_rate:
        mov r0, -(sp)
        jsr pc, sm_voice
        mov r1, r0
        jsr pc, sm_hz
        mov r0, @#AUDIO_RATE
        mov (sp)+, r0
        rts pc

; R0 = 1 while voice R0 plays, 0 when not
sm_busy:
        jsr pc, sm_voice
        clr r0
        bit sm_bit, @#AUDIO_ON
        beq 1$
        inc r0
1$:     rts pc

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
sm_cnt: .word 0
sm_w:   .word 0
sm_wd:  .word 0
sm_px:  .word 0
sm_py:  .word 0
sm_vv:  .word 0
sm_bit: .word 0
sm_l:   .word 0
sm_r:   .word 0

        .iff

; Without the audio device: nothing to stop
sm_new:
sm_stop:
        rts pc

        .endc

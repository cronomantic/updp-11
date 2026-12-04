; sound.s - The sound voice: tones and music in the background (libsys, docs/libsys.md)
;
; snd_tone sounds a note at once; snd_play turns an MML string (as in GW-BASIC)
; into notes and puts them in a queue that the VGA's frame interrupt (60 per
; second) plays while the program carries on: it only waits when the queue is
; full (or, with MF, until the music ends). snd_left gives how many queue
; entries (notes and the silences between them) are left, 0 when nothing
; sounds any more. snd_stop silences it all.
;
;   A-G [#|+|-] [n] [.]   note (sharp, flat), of length n (1-64; 4 = crotchet)
;   R [n] [.], P [n] [.]  rest
;   N n                   note number n (1-84 from the C of octave 0; 0 rest)
;   O n, <, >             octave (0-6; octave 3 starts at middle C)
;   L n                   default length (1-64)
;   T n                   tempo: crotchets per minute (32-255)
;   V n                   volume (0-15)
;   MN, ML, MS            normal (7/8 of the length sounds), legato, staccato (3/4)
;   MF, MB                foreground (snd_play waits until the end) or background
;
; Each dot adds half of the previous value. The state (octave, length, tempo,
; volume, articulation and mode) lasts from one snd_play to the next.

        .include "libsys.mac"

PL_N = 64.                      ; queue entries: [FRQ (0 silence)][vol << 12 | frames]
PL_MASK = 177400                ; offsets in the queue: 0-374 (PL_N x 4 bytes)

; Set up the queue and the frame interrupt (at power-up)
snd_init:
pl_init:
        mov #vbl_isr, @#VEC_VGA
        mov #340, @#VEC_VGA+2
        mov #4, pl_oct
        mov #4, pl_len
        mov #120., pl_tempo
        mov #8., pl_vol
        mov #7, pl_art
        clr pl_fg
        jsr pc, pl_stop
        bis #VGA_IE, @#VGA_CSR
        rts pc

; Empty the queue and silence the voice (keeps every register)
snd_stop:
pl_stop:
        mfps -(sp)
        mtps #340
        clr pl_left
        mov pl_tail, pl_head
        clr pl_acc
        clr @#SOUND_VOL
        mtps (sp)+
        rts pc

; VBL: the current entry lasts pl_left more frames; then the next one
vbl_isr:
        bic #VGA_VBL, @#VGA_CSR
        tst pl_left
        beq 1$                  ; nothing sounding: start if there is something
        dec pl_left
        bne 9$
        cmp pl_head, pl_tail
        bne 2$
        clr @#SOUND_VOL         ; the end of the music
        rti
1$:     cmp pl_head, pl_tail
        beq 9$
2$:     mov r0, -(sp)
        mov r1, -(sp)
        mov pl_head, r0
        mov pl_q+2(r0), r1
        mov r1, pl_left
        bic #170000, pl_left
        ash #-12., r1
        bic #177760, r1         ; volume
        tst pl_q(r0)
        beq 3$                  ; a silence
        mov pl_q(r0), @#SOUND_FRQ
        br  4$
3$:     clr r1
4$:     mov r1, @#SOUND_VOL
        add #4, r0
        bic #PL_MASK, r0
        mov r0, pl_head
        mov (sp)+, r1
        mov (sp)+, r0
9$:     rti

; R0 = the queue entries left (with the one sounding)
snd_left:
        mov pl_tail, r0
        sub pl_head, r0
        bic #PL_MASK, r0
        asr r0
        asr r0
        tst pl_left
        beq 1$
        inc r0
1$:     rts pc

; The MML string at R0, R1 characters: into the queue (an empty one silences).
; C = 1 if Esc was pressed while waiting (the music stops). R4 walks the
; string, R3 = characters left; ER_VALUE on bad MML.
snd_play:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r1, r3
        mov r0, r4
        tst r3
        bne 1$
        jsr pc, pl_stop         ; "": silence
        br  29$
1$:     tst r3
        jeq 20$
        movb (r4)+, r0
        dec r3
        bic #177400, r0
        cmp r0, #'a
        blo 2$
        cmp r0, #'z
        bhi 2$
        sub #40, r0             ; lower case
2$:     cmp r0, #40
        beq 1$
        cmp r0, #'A
        blo 3$
        cmp r0, #'G
        bhi 3$
        movb ntab-'A(r0), r2    ; note: semitone in the octave
        mov pl_oct, r1
        mul #12., r1
        add r1, r2
        tst r3                  ; sharp or flat
        beq 22$
        cmpb (r4), #'#
        beq 21$
        cmpb (r4), #'+
        beq 21$
        cmpb (r4), #'-
        bne 22$
        dec r2
        br  23$
21$:    inc r2
23$:    inc r4
        dec r3
22$:    tst r2                  ; C flat in octave 0
        bmi 8$
        jsr pc, pl_lnum         ; R1 = frames
        mov r2, r0
        br  30$
3$:     cmp r0, #'R
        beq 4$
        cmp r0, #'P
        bne 5$
4$:     jsr pc, pl_lnum
        mov #-1, r0
        br  30$
5$:     cmp r0, #'N
        bne 6$
        jsr pc, pl_num
        bcs 8$
        cmp r0, #84.
        bhi 8$
        dec r0                  ; N0: -1, a rest
        mov r0, -(sp)
        mov pl_len, r0
        jsr pc, pl_dur
        mov (sp)+, r0
        br  30$
6$:     jsr pc, pl_cmd
        br  1$
8$:     jmp snd_bad
30$:    jsr pc, pl_note         ; R0 = semitone (-1 rest), R1 = frames
        bcs 28$                 ; Esc while waiting: it ends here
        jmp 1$
20$:    tst pl_fg               ; MF: wait until the music ends
        beq 29$
25$:    tst kb_break
        bne 28$
        tst pl_left
        bne 25$
        cmp pl_head, pl_tail
        bne 25$
29$:    mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        clc
        rts pc
28$:    jsr pc, pl_stop
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        sec
        rts pc

; The other commands (R0 = the letter): O n, <, >, L n, T n, V n, Mx
pl_cmd: cmp r0, #'O
        bne 1$
        jsr pc, pl_num
        bcs 8$
        cmp r0, #6
        bhi 8$
        mov r0, pl_oct
        rts pc
1$:     cmp r0, #'<
        bne 2$
        tst pl_oct
        beq 9$
        dec pl_oct
        rts pc
2$:     cmp r0, #'>
        bne 3$
        cmp pl_oct, #6
        bhis 9$
        inc pl_oct
        rts pc
3$:     cmp r0, #'L
        bne 4$
        jsr pc, pl_num
        bcs 8$
        jsr pc, pl_chklen
        mov r0, pl_len
        rts pc
4$:     cmp r0, #'T
        bne 5$
        jsr pc, pl_num
        bcs 8$
        cmp r0, #32.
        blo 8$
        cmp r0, #255.
        bhi 8$
        mov r0, pl_tempo
        rts pc
5$:     cmp r0, #'V
        bne 6$
        jsr pc, pl_num
        bcs 8$
        cmp r0, #15.
        bhi 8$
        mov r0, pl_vol
        rts pc
6$:     cmp r0, #'M
        bne 8$
        tst r3
        beq 8$
        movb (r4)+, r0
        dec r3
        bic #40, r0             ; upper case
        mov #8., r1
        cmpb r0, #'L
        beq 7$
        mov #7, r1
        cmpb r0, #'N
        beq 7$
        mov #6, r1
        cmpb r0, #'S
        beq 7$
        clr r1
        cmpb r0, #'B
        beq 71$
        inc r1
        cmpb r0, #'F
        bne 8$
71$:    mov r1, pl_fg
        rts pc
7$:     mov r1, pl_art
9$:     rts pc
8$:     jmp snd_bad

; A tone of R0 Hz (48 or more; 0 silences) at volume R1 (0-15), on its own: the
; music stops. R2 frames (1/60 s): waits them and silences (C = 1 if Esc cut it
; short); 0: it keeps sounding. ER_VALUE out of range.
snd_tone:
        cmp r1, #15.
        bhi snd_bad
        tst r2
        bmi snd_bad
        tst r0
        bmi snd_bad
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        jsr pc, pl_stop         ; the same voice as the music
        mov r1, -(sp)           ; (the volume)
        mov r0, r2
        beq 3$
        mov #27, r0             ; 25 MHz / 16 = 1562500 = 27:153604
        mov #153604, r1
        div r2, r0
        bvs 8$
        dec r0
        mov r0, @#SOUND_FRQ
        mov (sp)+, @#SOUND_VOL
        mov (sp), r2            ; the frames
        beq 9$
2$:     mov @#VGA_FRM, r0       ; wait R2 frames (Esc cuts it short)
21$:    tst kb_break
        bne 7$
        cmp r0, @#VGA_FRM
        beq 21$
        sob r2, 2$
        clr @#SOUND_VOL
        br  9$
3$:     tst (sp)+
        clr @#SOUND_VOL
9$:     mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        clc
        rts pc
7$:     clr @#SOUND_VOL
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        sec
        rts pc
8$:     mov #ER_VALUE, r0
        jmp @sys_err

snd_bad: mov #ER_VALUE, r0
        jmp @sys_err

ntab:   .byte 9., 11., 0, 2, 4, 5, 7      ; A B C D E F G
        .even

; Decimal number at R4 (R3 characters left) -> R0; C = 1 if there is none
pl_num: mov r1, -(sp)
        mov r2, -(sp)
        clr r0
        clr r2                  ; digits read
1$:     tst r3
        beq 2$
        cmpb (r4), #'0
        blo 2$
        cmpb (r4), #'9
        bhi 2$
        cmp r0, #1000.
        bhis 8$
        mov r0, r1
        mul #10., r1            ; (into an odd register: the low word)
        movb (r4)+, r0
        sub #'0, r0
        add r1, r0
        dec r3
        inc r2
        br  1$
2$:     tst r2
        beq 3$
        mov (sp)+, r2
        mov (sp)+, r1
        clc
        rts pc
3$:     mov (sp)+, r2
        mov (sp)+, r1
        sec
        rts pc
8$:     jmp snd_bad

; Optional length and dots after a note or rest -> R1 = frames
pl_lnum:
        mov r2, -(sp)
        jsr pc, pl_num
        bcc 1$
        mov pl_len, r0
        br  2$
1$:     jsr pc, pl_chklen
2$:     jsr pc, pl_dur
        mov (sp)+, r2
        rts pc

pl_chklen:
        tst r0
        beq 8$
        cmp r0, #64.
        bhi 8$
        rts pc
8$:     jmp snd_bad

; Length R0 (and the dots that follow) -> R1 = frames. In sixteenths of a
; frame: 4 crotchets x 60 s x 60 frames x 16 / (tempo x length) = 230400 / (T n);
; what is left of a frame passes to the next note (pl_acc), so the beat
; does not drift.
pl_dur: mov r2, -(sp)
        mov r0, r1
        mul pl_tempo, r1        ; R1 = T n (up to 255 x 64)
        mov r1, r2
        mov #3, r0              ; 230400 = 3:102000
        mov #102000, r1
        div r2, r0              ; R0 = sixteenths
        mov r0, r1
        mov r0, r2
1$:     tst r3                  ; dots
        beq 2$
        cmpb (r4), #'.
        bne 2$
        inc r4
        dec r3
        asr r2
        add r2, r1
        br  1$
2$:     add pl_acc, r1
        mov r1, r0
        bic #177760, r0
        mov r0, pl_acc
        ash #-4, r1
        mov (sp)+, r2
        rts pc

; Queue the note R0 (semitone from the C of octave 0; -1 a rest) of R1 frames:
; the note sounds pl_art eighths and the rest is silence. C = 1 if Esc was
; pressed while waiting for room.
pl_note:
        tst r1
        beq 9$
        tst r0
        bpl 1$
        clr r0                  ; a rest
        jmp pl_put
1$:     cmp r0, #84.
        bhis 8$
        mov r1, -(sp)           ; frames
        mov r0, r1              ; FRQ + 1 = 1562500 / f: the octave 0 one,
        clr r0                  ; halved once per octave (rounded)
        div #12., r0            ; R0 = octave, R1 = semitone
        asl r1
        mov ftab0(r1), r1
        tst r0
        beq 4$
        dec r0
        beq 3$
2$:     clc
        ror r1
        sob r0, 2$
3$:     inc r1
        clc
        ror r1
4$:     dec r1
        mov r1, -(sp)           ; FRQ
        mov 2(sp), r1           ; sounding frames = (frames x art + 4) / 8
        mul pl_art, r1
        add #4, r1
        ash #-3, r1
        mov r1, -(sp)
        mov pl_vol, r0
        ash #12., r0
        bis r0, r1
        mov 2(sp), r0
        jsr pc, pl_put
        mov (sp)+, r0           ; sounding frames
        mov (sp)+, r1           ; FRQ (no longer needed)
        mov (sp)+, r1           ; frames
        bcs 9$
        sub r0, r1              ; the silence after it
        beq 9$
        clr r0
        jmp pl_put
8$:     jmp snd_bad
9$:     rts pc                  ; (C as it was: 0 except after pl_put)

; Put the entry R0 (FRQ), R1 (vol << 12 | frames) in the queue; wait while it
; is full. C = 1 if Esc was pressed while waiting.
pl_put: mov r2, -(sp)
1$:     mov pl_tail, r2
        add #4, r2
        bic #PL_MASK, r2
        cmp r2, pl_head
        bne 2$
        tst kb_break
        beq 1$
        mov (sp)+, r2
        sec
        rts pc
2$:     mov r2, -(sp)
        mov pl_tail, r2
        mov r0, pl_q(r2)
        mov r1, pl_q+2(r2)
        mov (sp)+, pl_tail
        mov (sp)+, r2
        clc
        rts pc

; FRQ + 1 for octave 0 (C at 32.70 Hz) at 25 MHz: 1562500 / f
ftab0:  .word 47778., 45097., 42566., 40177., 37922., 35793.
        .word 33784., 31888., 30098., 28409., 26815., 25310.

; ------------------------------------------------------------------- data
pl_q:   .blkw PL_N*2
pl_head: .word 0                ; offsets in pl_q
pl_tail: .word 0
pl_left: .word 0                ; frames left of the entry sounding (0: none)
pl_acc: .word 0                 ; sixteenths of a frame left over
pl_oct: .word 4
pl_len: .word 4
pl_tempo: .word 120.
pl_vol: .word 8.
pl_art: .word 7                 ; eighths of the length that sound
pl_fg:  .word 0                 ; 1: MF

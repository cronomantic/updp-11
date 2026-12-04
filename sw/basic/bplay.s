; bplay.s - PLAY and PLAY(n): the BASIC's music (libsys's sound.s plays it)
;
; PLAY s$ turns the string into notes at once (the errors come out on the line of
; the PLAY) and puts them in the queue, played in the background (docs/basic.md).
; PLAY(n) gives how many queue entries are left. Esc, an error, SOUND and
; PLAY "" stop the music.

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  arg_int, end_stmt, etype, expr_str, f_playn, s_play, tmp_free
        .globl  snd_play, snd_left
        .text

; PLAY string
s_play: jsr pc, expr_str
        jsr pc, tmp_free
        mov (r0), r1            ; (the descriptor: length, address)
        mov 2(r0), r0
        jsr pc, snd_play        ; (C = 1: Esc; the statement ends all the same)
        jmp end_stmt

; PLAY(n): the entries left (with the one sounding)
f_playn:
        jsr pc, arg_int
        jsr pc, snd_left
        clr etype
        rts pc

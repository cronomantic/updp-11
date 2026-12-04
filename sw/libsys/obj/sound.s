; sound.s - libsys: the object of sound (its code is ../sound.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  snd_init, snd_stop, snd_tone, snd_play, snd_left, sys_err, kb_break
        .text
        .include "../sound.s"

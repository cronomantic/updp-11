; keyboard.s - PS/2 keyboard of the boards' console
;
; The keyboard interrupt (VEC_KBD) translates set 2 scan codes into console
; characters with the tables in keymaps.s, according to the layout (kb_layout:
; 0 Spanish, 1 US), and leaves them in a 16-byte buffer. Shift, Caps Lock
; (letters only), Ctrl and AltGr; in the Spanish layout, dead acute accent and
; dead diaeresis (´ + vowel = á é í ó ú; ¨ + u = ü). Esc, or Ctrl+C, do not go
; to the buffer: they set kb_break.

        .include "libsys.mac"

KB_N   = 16.                    ; buffer size
MOD_SH = 1                      ; kb_mod: shift (either one)
MOD_SL = 2                      ;   left shift
MOD_SR = 4                      ;   right shift
MOD_CT = 10                     ;   Ctrl
MOD_AG = 20                     ;   AltGr
MOD_CL = 40                     ;   Caps Lock

k_init: clr kb_head
        clr kb_tail
        clr kb_mod
        clr kb_prefix
        clr kb_skip
        clr kb_dead
        clr kb_break
        tst @#KBD_BUF       ; discard whatever was there
        mov #100, @#KBD_CSR ; IE
        jsr pc, sys_blk     ; started by exec: the caller's layout (docs/loader.md)
        bcs 1$
        mov @#SA_BLK+SB_KBL, kb_layout
1$:     rts pc

; ------------------------------------------------------------- interrupt
kb_isr: mov r0, -(sp)
        mov r1, -(sp)
        mov @#KBD_BUF, r0
        bpl 1$
        clr kb_prefix           ; byte with an error: forget the prefix
        br  9$
1$:     bic #177400, r0
        tst kb_skip             ; rest of the Pause sequence
        beq 2$
        dec kb_skip
        br  9$
2$:     cmp r0, #0xE0
        bne 3$
        bis #1, kb_prefix
        br  9$
3$:     cmp r0, #0xF0
        bne 4$
        bis #2, kb_prefix
        br  9$
4$:     cmp r0, #0xE1           ; Pause: E1 and 7 more bytes
        bne 5$
        mov #7, kb_skip
        br  9$
5$:     cmp r0, #0x84           ; keyboard replies (AA, FA...): ignored
        bhis 8$
        tst kb_hook             ; a program that wants the keys themselves
        beq 51$
        jsr pc, @kb_hook        ; R0 = the code; kb_prefix: bit 0 E0, bit 1 released
51$:    bit #1, kb_prefix
        bne 6$
        jsr pc, kb_normal
        br  8$
6$:     jsr pc, kb_extend
8$:     clr kb_prefix
9$:     mov (sp)+, r1
        mov (sp)+, r0
        rti

; Key without an E0 prefix: r0 = code (< 84); kb_prefix bit 1 = released
kb_normal:
        mov #MOD_SL, r1         ; shift
        cmp r0, #0x12
        beq kb_modkey
        mov #MOD_SR, r1
        cmp r0, #0x59
        beq kb_modkey
        mov #MOD_CT, r1
        cmp r0, #0x14
        beq kb_modkey
        bit #2, kb_prefix       ; everything else, only on press
        bne 9$
        cmp r0, #0x58           ; Caps Lock
        bne 1$
        mov #MOD_CL, r1
        xor r1, kb_mod
        rts pc
1$:     cmp r0, #0x76           ; Esc
        beq kb_esc
        cmp r0, #0x80
        bhis 9$
        bit #MOD_CT, kb_mod     ; Ctrl+C
        beq 2$
        cmp r0, #0x21
        beq kb_esc
        rts pc                  ; Ctrl with another key: ignored
2$:     jsr pc, kb_xlate
        tst r0
        beq 9$
        jsr pc, kb_put
9$:     rts pc

kb_esc: mov #1, kb_break
        rts pc

; Shift, Ctrl or AltGr (r1): pressed or released
kb_modkey:
        bit #2, kb_prefix
        bne 1$
        bis r1, kb_mod
        br  2$
1$:     bic r1, kb_mod
2$:     bic #MOD_SH, kb_mod     ; MOD_SH = either of the two
        bit #MOD_SL+MOD_SR, kb_mod
        beq 3$
        bis #MOD_SH, kb_mod
3$:     rts pc

; Key with an E0 prefix: r0 = code
kb_extend:
        mov #MOD_AG, r1         ; right Alt: AltGr
        cmp r0, #0x11
        beq kb_modkey
        mov #MOD_CT, r1
        cmp r0, #0x14
        beq kb_modkey
        bit #2, kb_prefix
        bne 9$
        mov #kb_ext, r1         ; code, character pairs
1$:     tstb (r1)
        beq 9$
        cmpb r0, (r1)+
        beq 2$
        inc r1
        br  1$
2$:     movb (r1), r0
        bic #177400, r0
        cmp r0, #5              ; Shift + Home: clear the screen
        bne 3$
        bit #MOD_SH, kb_mod
        beq 3$
        mov #14, r0
3$:     jsr pc, kb_put
9$:     rts pc

kb_ext: .byte 0x75, 1, 0x72, 2, 0x6B, 3, 0x74, 4        ; arrows
        .byte 0x6C, 5, 0x70, 16, 0x71, 13               ; Home, Insert, Delete
        .byte 0x5A, 15, 0x4A, '/, 0                     ; keypad Enter and /
        .even

; Character of key r0 (< 80) -> r0 (0 = none), with the layout, the
; modifiers and the dead keys
kb_xlate:
        tst kb_layout
        bne 5$
        ; Spanish
        bit #MOD_AG, kb_mod
        beq 1$
        movb tk_esa(r0), r0
        br  2$
1$:     jsr pc, kb_caps         ; C = 1: upper case
        bcs 11$
        movb tk_esn(r0), r0
        br  2$
11$:    movb tk_ess(r0), r0
2$:     bic #177400, r0
        cmp r0, #0xFD           ; dead keys
        blo 3$
        mov r0, kb_dead
        clr r0
        rts pc
3$:     tst kb_dead
        beq 9$
        jsr pc, kb_compose
9$:     rts pc
5$:     ; US
        jsr pc, kb_caps
        bcs 6$
        movb tk_usn(r0), r0
        br  7$
6$:     movb tk_uss(r0), r0
7$:     bic #177400, r0
        rts pc

; C = 1 if key r0 is upper case: Shift, or Caps Lock on a letter
kb_caps:
        mov r1, -(sp)
        clr r1                  ; r1 = 1: Shift
        bit #MOD_SH, kb_mod
        beq 1$
        inc r1
1$:     bit #MOD_CL, kb_mod
        beq 2$
        jsr pc, kb_letter
        bcc 2$
        com r1                  ; Caps Lock inverts it on letters
        bic #177776, r1
2$:     ror r1                  ; C = r1
        mov (sp)+, r1           ; (MOV does not touch C)
        rts pc

; C = 1 if key r0 is a letter (a-z; plus ñ, ç in the Spanish layout)
kb_letter:
        cmpb tk_usn(r0), #'a
        blo 1$
        cmpb tk_usn(r0), #'z
        blos 2$
1$:     tst kb_layout
        bne 3$
        cmp r0, #0x4C           ; ñ
        beq 2$
        cmp r0, #0x5D           ; ç
        beq 2$
3$:     clc
        rts pc
2$:     sec
        rts pc

; Pending dead key (kb_dead) with the character r0 -> r0
kb_compose:
        mov r1, -(sp)
        mov #kb_acute, r1
        cmp kb_dead, #0xFE
        beq 1$
        mov #kb_umlaut, r1
1$:     clr kb_dead
2$:     tstb (r1)
        beq 9$                  ; no match: the character as is
        cmpb r0, (r1)+
        beq 3$
        inc r1
        br  2$
3$:     movb (r1), r0
        bic #177400, r0
9$:     mov (sp)+, r1
        rts pc

kb_acute:
        .byte 'a, 20, 'e, 21, 'i, 22, 'o, 23, 'u, 24, 40, 47, 0
kb_umlaut:
        .byte 'u, 27, 40, 42, 0
        .even

; Put r0 in the buffer (if there is room)
kb_put: mov r1, -(sp)
        mov kb_tail, r1
        movb r0, kb_buf(r1)
        inc r1
        bic #177760, r1         ; modulo 16
        cmp r1, kb_head
        beq 1$                  ; full: the key is lost
        mov r1, kb_tail
1$:     mov (sp)+, r1
        rts pc

; ---------------------------------------------------------------- reading
; k_key: r0 = the next key and C = 0; C = 1 if there is none
k_key:
        mov r1, -(sp)
        mov kb_head, r1
        cmp r1, kb_tail
        beq 1$
        movb kb_buf(r1), r0
        bic #177400, r0
        inc r1
        bic #177760, r1
        mov r1, kb_head
        mov (sp)+, r1
        clc
        rts pc
1$:     mov (sp)+, r1
        sec
        rts pc

; k_getc: wait for a key, with the cursor blinking -> r0
k_getc: jsr pc, k_key
        bcc 1$
        jsr pc, cur_blink
        br  k_getc
1$:     jsr pc, cur_hide
        rts pc

; ---------------------------------------------------------------- data
kb_buf: .blkb KB_N
kb_head: .word 0                ; read by the console
kb_tail: .word 0                ; written by the interrupt
kb_mod: .word 0                 ; MOD_*
kb_prefix: .word 0              ; bit 0: E0; bit 1: F0 (released)
kb_skip: .word 0                ; Pause bytes still to come
kb_dead: .word 0                ; FE acute, FD diaeresis, or 0
kb_break: .word 0               ; 1: Esc or Ctrl+C was pressed
kb_layout: .word 0                ; 0 Spanish, 1 US
kb_hook: .word 0                ; if not 0, called with every key code (keeps R0, R1)

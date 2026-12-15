; keys.s - Edit: the keys libsys does not give (docs/utils.md section 5)
;
; libsys's keyboard interrupt calls kb_hook, if there is one, with each key's
; code (set 2) in R0 and its prefixes in kb_prefix (bit 0 E0, bit 1 released).
; End, Page Up, Page Down and Ctrl with a key, which libsys ignores, and Esc
; (and Ctrl+C: its kb_break), go to a queue of 8, each with the end of
; libsys's buffer then: it comes after the characters typed before it, also
; if they wait while a file is read. down is the key that is down.

        .case
        .text
        .globl  _keys_on, _keys_extra, _keys_down
        .globl  KB_HEAD, KB_HOOK, KB_MOD, KB_PREFIX, KB_TAIL

_keys_on:                       ; void keys_on(void): from the start (after k_init)
        clr     qhead
        clr     qtail
        clr     down
        mov     #hook, KB_HOOK
        rts     pc

_keys_extra:                    ; int keys_extra(void): the key, if the characters
        mov     qhead, r1       ; before it have been read, or 0
        cmp     r1, qtail
        beq     1$
        cmp     qbuf(r1), KB_HEAD
        bne     1$
        mov     qkey(r1), r0
        add     #2, r1
        bic     #177760, r1
        mov     r1, qhead
        rts     pc
1$:     clr     r0
        rts     pc

_keys_down:                     ; int keys_down(void): not 0 if a key is down, or
        mov     KB_MOD, r0      ; Shift, Ctrl or AltGr
        bic     #177741, r0
        bis     down, r0
        rts     pc

hook:   bit     #2, KB_PREFIX   ; (R0 kept; R1 is the interrupt's)
        beq     1$
        cmp     r0, down        ; released
        bne     9$
        clr     down
        br      9$
1$:     mov     r0, down
        bit     #1, KB_PREFIX
        bne     2$
        mov     #404, r1        ; Esc, 404
        cmp     r0, #166
        beq     8$
        bit     #10, KB_MOD     ; Ctrl: 1000 + the key's code
        beq     9$
        cmp     r0, #41         ; (Ctrl+C: Esc)
        beq     8$
        mov     r0, r1
        bis     #1000, r1
        br      8$
2$:     mov     #401, r1        ; End 401, Page Up 402, Page Down 403
        cmp     r0, #151
        beq     8$
        inc     r1
        cmp     r0, #175
        beq     8$
        inc     r1
        cmp     r0, #172
        bne     9$
8$:     mov     r2, -(sp)
        mov     qtail, r2
        mov     r1, qkey(r2)
        mov     KB_TAIL, qbuf(r2)
        add     #2, r2
        bic     #177760, r2
        cmp     r2, qhead
        beq     10$             ; (full: the key is lost)
        mov     r2, qtail
10$:    mov     (sp)+, r2
9$:     rts     pc

        .data
qhead:  .word   0
qtail:  .word   0
qkey:   .blkw   8.
qbuf:   .blkw   8.
down:   .word   0

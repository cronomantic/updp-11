; keys.s - Edit: the keys libsys does not give (docs/utils.md section 5)
;
; libsys's keyboard interrupt calls kb_hook, if there is one, with each key's
; code (set 2) in R0 and its prefixes in kb_prefix (bit 0 E0, bit 1 released).
; End, Page Up, Page Down and Ctrl with a key are left in xkey, the last one
; only; libsys ignores them (but Ctrl+C, its Esc). down is the key that is down.

        .case
        .text
        .globl  _keys_on, _keys_extra, _keys_down, KB_HOOK, KB_MOD, KB_PREFIX

_keys_on:                       ; void keys_on(void)
        mov     #hook, KB_HOOK
        rts     pc

_keys_extra:                    ; int keys_extra(void): the key, or 0
        mov     xkey, r0
        beq     1$
        clr     xkey
1$:     rts     pc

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
        bit     #10, KB_MOD     ; Ctrl: 1000 + the key's code
        beq     9$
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
8$:     mov     r1, xkey
9$:     rts     pc

        .data
xkey:   .word   0
down:   .word   0

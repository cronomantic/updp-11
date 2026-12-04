; editor.s - The console's line editor and puts (libsys)

; ---------------------------------------------------------------- utilities
; Write the zero-terminated string at r0
        .include "libsys.mac"

puts:   mov r0, -(sp)
        mov r1, -(sp)
        mov r0, r1
1$:     movb (r1)+, r0
        beq 2$
        jsr pc, p_putc
        br  1$
2$:     mov (sp)+, r1
        mov (sp)+, r0
        clc
        rts pc

; ---------------------------------------------------------------- editor
; edline: like the C64, keys are written on the screen (the arrows move the
; cursor, Backspace and Delete erase...) until Enter, which returns the logical
; line under the cursor. r0 = buffer (81 bytes) -> r0 = length.
; edline_from: the same, without the first r1 characters of the logical line
; (INPUT: what was there before the cursor)
edline: mov r1, -(sp)
        clr r1
        jsr pc, edline_from
        mov (sp)+, r1
        rts pc

edline_from:
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r0, r4
1$:     jsr pc, k_getc
        cmp r0, #15             ; Enter
        beq 2$
        jsr pc, p_putc
        br  1$
2$:     jsr pc, logical         ; r2..r3: cells of the logical line
        mov 6(sp), r1           ; skip the first ones (r1 on entry)
        asl r1
        add r1, r2
        mov r4, r1
        cmp r2, r3
        bhi 4$
3$:     movb (r2)+, (r1)+       ; the character (low byte)
        inc r2
        cmp r2, r3
        blos 3$
4$:     cmp r1, r4              ; drop trailing spaces
        blos 5$
        cmpb -1(r1), #40
        bne 5$
        dec r1
        br  4$
5$:     clrb (r1)
        sub r4, r1              ; length
        mov r1, -(sp)
        mov crow, r1            ; the cursor, after the logical line
        cmp r1, #NROW-1
        bhis 6$
        tstb rowlink+1(r1)
        beq 6$
        inc crow
6$:     mov #12, r0
        jsr pc, p_putc
        mov (sp)+, r0
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        clc
        rts pc

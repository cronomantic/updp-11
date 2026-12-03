; firmware.s - Xyloni firmware: console on the screen and the keyboard
;
; Lives in the configuration flash (tools/flash.py program sw/firmware/firmware.s);
; the ROM copies it to 001000 and jumps to start. Stack below 001000.
;
; Services for programs through EMT n (docs/firmware.md, sw/include/firmware.mac);
; arguments and results in R0 and R1, C = 1 for "no" or error; the rest is preserved:
;   EMT 0  E_PUTC   write the character R0 (00-0F are commands)
;   EMT 1  E_GETC   wait for a key -> R0 (with the cursor)
;   EMT 2  E_KEY    R0 = key, or C = 1 if there is none (no wait)
;   EMT 3  E_LINE   edit on the screen until Enter; copy the cursor's logical
;                   line (without trailing spaces) to R0 (81 bytes), with a
;                   0 at the end -> R0 = length
;   EMT 4  E_PUTS   write the zero-terminated string at R0
;   EMT 5  E_BREAK  C = 1 if Esc or Ctrl+C was pressed since the last call
;   EMT 6  E_LAYOUT keyboard layout: R0 = 0 Spanish, 1 US
;   EMT 7  E_CURSOR move the cursor to row R0 (0-29), column R1 (0-39)
;   EMT 10 E_WHERE  R0 = row, R1 = column of the cursor
;
; After setting up the console, it starts BASIC (basic.s).

        .include "updp11_soc.mac"

        . = 1000
start: mtps #340
        mov #1000, sp
        mov #emt_isr, @#30      ; EMT, at priority 0: the keyboard is still served
        clr @#32
        mov #kb_isr, @#VEC_KBD
        mov #340, @#VEC_KBD+2
        jsr pc, p_init
        jsr pc, k_init
        jsr pc, pl_init
        jsr pc, xm_init
        mtps #0
        jmp basic

; ------------------------------------------------------------------ EMT
NEMT = 9.

emt_isr:
        mov r5, -(sp)
        mov 2(sp), r5           ; return PC
        mov -2(r5), r5          ; the EMT instruction
        bic #177400, r5
        cmp r5, #NEMT
        bhis 2$
        asl r5
        jsr pc, @emt_tab(r5)
        bcs 1$
        bic #1, 4(sp)           ; C of the saved PSW
        br  3$
1$:     bis #1, 4(sp)
        br  3$
2$:     bis #1, 4(sp)           ; unknown EMT: C = 1
3$:     mov (sp)+, r5
        rti

emt_tab: .word e_putc, k_getc, k_key, edline, puts, e_break, e_layout, e_cursor, e_where

e_putc: jsr pc, p_putc
        clc
        rts pc

e_break:
        tst kb_break
        beq 1$
        clr kb_break
        sec
        rts pc
1$:     clc
        rts pc

e_layout:
        mov r0, kb_layout
        bic #177776, kb_layout
        clc
        rts pc

e_cursor:
        cmp r0, #NROW
        bhis 1$
        cmp r1, #NCOL
        bhis 1$
        mov r0, crow
        mov r1, ccol
        clc
        rts pc
1$:     sec
        rts pc

e_where:
        mov crow, r0
        mov ccol, r1
        clc
        rts pc

; ---------------------------------------------------------------- utilities
; Write the zero-terminated string at r0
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

        .include "screen.s"
        .include "keyboard.s"
        .include "keymaps.s"
        .include "basic.s"
        .include "bexpr.s"
        .include "bvar.s"
        .include "bio.s"
        .include "play.s"
        .include "stcore.s"
        .include "storage.s"
        .include "xmem.s"
        .include "gfx.s"
        .include "sample.s"

linbuf: .blkb 82.
tokbuf: .blkb 84.
        .even
txtbeg:                         ; the BASIC program, from here on
        .word 0
fw_end:
        .end start

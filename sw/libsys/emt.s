; emt.s - The console's services through EMT n (libsys: compatibility)
;
; The BASIC links it (its start.s puts emt_isr on the EMT vector), so machine
; code called with SYS can use them. New programs call libsys directly.
;
; Services through EMT n (docs/firmware.md, sw/include/firmware.mac);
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

; ------------------------------------------------------------------ EMT
        .include "libsys.mac"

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

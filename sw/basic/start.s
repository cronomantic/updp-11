; start.s - The BASIC's start: the vectors, the console, then the interpreter
;
; The BASIC is an executable (basic.px: this and the rest of the BASIC with the
; modules of libsys it uses, linked by ld11 at 001000); the ROM copies its boot
; image (tools/firmware.py) and jumps here, without setting SP: the stack goes
; at STACK, as the executable says, and 000400-000777 stay free (the system
; area, docs/toolchain.md section 2).
;
; The ROMs before 2026-12-04 kept their stack at 020000 while copying, so their
; calls wrote over the image's words at 017772-017776. tools/firmware.py puts
; their true values in rom_fix when the image reaches there, and they are put
; back first thing: the image works with those ROMs too.

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  basic, emt_isr, kb_isr, k_init, snd_init, p_init, xm_init, rom_fix
        .globl  sys_err, error
        .text

start: mtps #340
        tst rom_fix
        beq 1$
        mov rom_fix+2, @#17772
        mov rom_fix+4, @#17774
        mov rom_fix+6, @#17776
1$:     mov #STACK, sp
        clr @#SA_BLK           ; the BASIC is the first program: no system block
        mov #error, sys_err     ; libsys's errors: the BASIC's messages (the same numbers)
        mov #emt_isr, @#30      ; EMT, at priority 0: the keyboard is still served
        clr @#32
        mov #kb_isr, @#VEC_KBD
        mov #340, @#VEC_KBD+2
        jsr pc, p_init
        jsr pc, k_init
        jsr pc, snd_init
        jsr pc, xm_init
        mtps #0
        jmp basic

rom_fix: .word 0, 0, 0, 0       ; (tools/firmware.py) 1, and the words of 017772-017776

        .end start

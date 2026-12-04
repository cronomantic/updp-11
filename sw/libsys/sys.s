; sys.s - libsys's error vector and the system block (docs/libsys.md, docs/loader.md)
;
; A libsys entry that fails does: mov #ER_x, r0 / jmp @sys_err (libsys.mac). The
; program puts its handler in sys_err before using libsys; the handler does not
; return to libsys: it resets SP, deselects the SPI and carries on on its own.
; With no handler, the CPU halts with the code in R0.

        .include "libsys.mac"

sys_err: .word sys_halt
sys_halt: halt
        br  sys_halt

; C = 0 if this program's system block is valid: it was started by exec (or by
; the emulator's --exec); docs/loader.md. The BASIC, started by the ROM, clears it.
sys_blk:
        cmp @#SA_BLK, sb_mag
        bne 1$
        cmp @#SA_BLK+2, sb_mag+2
        bne 1$
        clc
        rts pc
1$:     sec
        rts pc

sb_mag: .ascii /uPS1/

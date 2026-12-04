; sys.s - libsys's error vector (docs/libsys.md section 1)
;
; A libsys entry that fails does: mov #ER_x, r0 / jmp @sys_err (libsys.mac). The
; program puts its handler in sys_err before using libsys; the handler does not
; return to libsys: it resets SP, deselects the SPI and carries on on its own.
; With no handler, the CPU halts with the code in R0.

        .include "libsys.mac"

sys_err: .word sys_halt
sys_halt: halt
        br  sys_halt

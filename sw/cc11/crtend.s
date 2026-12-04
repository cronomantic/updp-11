; crtend.s - the end of a C program for cc11 (docs/cc11.md section 5)
;
; Linked last, its section is the last one of ld11's layout: __end is where
; the program ends, the start of malloc's heap (sbrk, up to the stack).
        .case
        .psect  zz_end, bss
        .globl  __end
__end:

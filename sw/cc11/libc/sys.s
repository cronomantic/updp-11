; sys.s - cc11's C library: libsys from C, its errors, setjmp and longjmp
; (docs/cc11.md section 5)
;
; __sysc: the stub of every libsys entry as a C function (tools/libsys_c.py
; writes them): jsr r1,__sysc and its descriptor:
;   .word  the entry (0: none, only the name)
;   .byte  flags, the C arguments; .byte their registers (0-3; 4: none); .even
; flags: bits 0-1 the result (0 R0, 1 C as 1 or 0, 2 R0 or -1 when C,
; 3 none: 0), 2 the first argument a file name (st_sname: R1 its length,
; R2 it), 3 R1 instead of R0, 4 R0 the address of the argument block, from the
; argument of bits 5-7. The call is inside a setjmp: an error of libsys comes
; to __syserr (sys_err), which goes back there: -1, and errno its code as
; picolibc names it (ertab: ER_FULL is ENOSPC...).
; R2-R5 kept, as cc11's functions.
        .include "updp11_soc.mac"
        .include "libsys.mac"
        .case
        .text
        .globl  __sysc, __syserr, __trap4, __trap10, _setjmp, _longjmp, __sysjb
        .globl  _errno, SYS_ERR, P_PUTC, EXIT
        .weak   ST_SNAME                ; (the stubs of a name refer to it: libsys's files
                                        ; only come with them)

; the frame of __sysc (below R5)
DESC    = -8.                           ; the descriptor
OLDJB   = -10.                          ; the catcher before this call
RV      = -18.                          ; R0-R3 for the entry (4 words)
JB      = -30.                          ; the jmp_buf (6 words)

__sysc: tst     (sp)+                   ; (R1's value: free)
        mov     r5,-(sp)
        mov     sp,r5                   ; 2(r5) the return, 4(r5) the arguments
        mov     r2,-(sp)
        mov     r3,-(sp)
        mov     r4,-(sp)
        mov     r1,-(sp)                ; DESC
        mov     __sysjb,-(sp)           ; OLDJB
        sub     #20.,sp                 ; RV and the jmp_buf
        mov     sp,-(sp)
        jsr     pc,_setjmp
        tst     (sp)+
        tst     r0
        jne     err
        mov     sp,__sysjb              ; (the jmp_buf, at SP)
        clr     RV(r5)
        clr     RV+2(r5)
        clr     RV+4(r5)
        clr     RV+6(r5)
        mov     DESC(r5),r1
        movb    2(r1),r2                ; the flags
        movb    3(r1),r3                ; the arguments
        add     #4,r1                   ; their registers
        mov     r5,r4
        add     #4,r4                   ; the first argument
        bit     #4,r2                   ; a name: st_sname first
        beq     3$
        mov     (r4),r0
1$:     tstb    (r0)+
        bne     1$
        sub     (r4),r0
        dec     r0
        mov     r2,-(sp)
        mov     r1,-(sp)
        mov     r0,r1                   ; its length
        mov     (r4),r2                 ; it
        jsr     pc,ST_SNAME
        mov     (sp)+,r1
        mov     (sp)+,r2
3$:     bit     #20,r2                  ; a block: its address in R0
        beq     4$
        mov     r2,r0
        ash     #-5,r0
        bic     #177770,r0
        asl     r0
        add     r4,r0
        mov     r0,RV(r5)
4$:     tst     r3                      ; each argument to its register
        beq     6$
5$:     movb    (r1)+,r0
        cmp     r0,#4
        bhis    51$
        asl     r0
        add     r5,r0
        mov     (r4),RV(r0)
51$:    add     #2,r4
        sob     r3,5$
6$:     mov     r2,-(sp)                ; (the flags)
        mov     DESC(r5),r4
        mov     (r4),-(sp)              ; the entry
        mov     RV(r5),r0
        mov     RV+2(r5),r1
        mov     RV+4(r5),r2
        mov     RV+6(r5),r3
        tst     (sp)
        beq     7$
        jsr     pc,@(sp)+
        br      8$
7$:     tst     (sp)+
        clc
8$:     mov     (sp)+,r4                ; the flags (MOV keeps C)
        bcs     cset
        mov     r4,r2
        bic     #177774,r2              ; the result
        cmp     r2,#1
        beq     zero
        cmp     r2,#3
        beq     zero
        bit     #10,r4
        beq     done
        mov     r1,r0
        br      done
zero:   clr     r0
        br      done
cset:   mov     r4,r2
        bic     #177774,r2
        cmp     r2,#1
        bne     9$
        mov     #1,r0                   ; "no": 1
        br      done
9$:     cmp     r2,#2
        bne     10$
        mov     #-1,r0                  ; "no": -1
        br      done
10$:    cmp     r2,#3
        beq     zero
        bit     #10,r4
        beq     done
        mov     r1,r0
done:   mov     OLDJB(r5),__sysjb
        mov     -6(r5),r4
        mov     -4(r5),r3
        mov     -2(r5),r2
        mov     r5,sp
        mov     (sp)+,r5
        rts     pc
err:    cmp     r0,#ERMAX               ; libsys's error: errno its C name, -1
        bhi     1$
        movb    ertab(r0),r0
        br      2$
1$:     mov     #5,r0                   ; (another: EIO)
2$:     mov     r0,_errno
        mov     #-1,r0
        br      done

; libsys's error codes (libsys.mac's ER_) as picolibc's errno (sys/errno.h)
ertab:  .byte   5, 5, 12., 5, 5, 5, 5, 22.      ; 2 ER_MEM ENOMEM, 7 ER_VALUE EINVAL
        .byte   5, 5, 5, 5, 5, 27., 5, 19.      ; 13 ER_LONG EFBIG, 15 ER_UNAVAIL ENODEV
        .byte   91., 14., 5, 5, 5, 28., 8.      ; 16 ER_NAME ENAMETOOLONG, 17 ER_BUS EFAULT,
ERMAX   = 22.                                   ; 20 ER_DEVICE EIO, 21 ER_FULL ENOSPC,
        .even                                   ; 22 ER_BADFILE ENOEXEC

; sys_err: libsys's error (R0 its code). Inside __sysc, back to its setjmp;
; else a message and the exit code 255
__syserr:
        clr     @#SPI0_CSR              ; (the SPI deselected, as libsys asks)
        tst     __sysjb
        beq     1$
        mov     r0,-(sp)
        mov     __sysjb,-(sp)
        jsr     pc,_longjmp
1$:     mov     r0,-(sp)
        mov     #msgerr,r1
        jsr     pc,pstr
        mov     (sp)+,r0
        jsr     pc,poct
        jbr     die

; traps: bus error (4) and reserved instruction (10): a message with the PC,
; the exit code 255
__trap4:
        mov     #msgbus,r1
        br      trap
__trap10:
        mov     #msgill,r1
trap:   jsr     pc,pstr
        mov     (sp),r0                 ; the PC after it
        jsr     pc,poct
die:    mov     #12,r0
        jsr     pc,P_PUTC
        mov     #255.,r0
        jmp     EXIT

; the string at R1 on the screen
pstr:   movb    (r1)+,r0
        beq     1$
        jsr     pc,P_PUTC
        br      pstr
1$:     rts     pc

; R0 in octal, six digits
poct:   mov     r0,r1
        mov     #6,r2
        clr     r0                      ; the first digit: one bit
        asl     r1
        rol     r0
1$:     add     #'0,r0
        jsr     pc,P_PUTC
        clr     r0
        asl     r1
        rol     r0
        asl     r1
        rol     r0
        asl     r1
        rol     r0
        dec     r2
        bne     1$
        rts     pc

; int setjmp(jmp_buf b): R2-R5, SP and the return in b (6 words) -> 0
_setjmp:
        mov     2(sp),r0
        mov     r2,(r0)+
        mov     r3,(r0)+
        mov     r4,(r0)+
        mov     r5,(r0)+
        mov     sp,(r0)+
        mov     (sp),(r0)
        clr     r0
        rts     pc

; void longjmp(jmp_buf b, int v): back to setjmp, which returns v (1 for 0)
_longjmp:
        mov     2(sp),r1
        mov     4(sp),r0
        bne     1$
        inc     r0
1$:     mov     (r1)+,r2
        mov     (r1)+,r3
        mov     (r1)+,r4
        mov     (r1)+,r5
        mov     (r1)+,sp
        mov     (r1),(sp)               ; (its return, which a call may have overwritten)
        rts     pc

        .data
__sysjb: .word  0                       ; the jmp_buf of the call in __sysc
msgerr: .asciz  "SYSTEM ERROR "
msgbus: .asciz  "BUS ERROR AT "
msgill: .asciz  "ILLEGAL INSTRUCTION AT "
        .even

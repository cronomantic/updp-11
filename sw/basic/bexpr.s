; bexpr.s - uPDP-11 BASIC: expressions, numbers and functions
;
; expr: the expression at R5 -> R0 and ETYPE (0 integer; 1 string: R0 = descriptor).
; Precedence, lowest to highest: OR XOR; AND; NOT; = <> < > <= >=; + -; * / MOD;
; unary -. Signed 16-bit integers: + - * give "Overflow" if the result does not fit.
; Intermediate strings are temporaries (tmpdesc; freed when used and at the end
; of each statement).

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  arg_int, aryend, collect, comma, copy_d, etype, expr, expr_int
        .globl  expr_str, e_div0, e_long, e_mem, e_ovfl, e_syntax, e_type, e_value
        .globl  excode, frestr, f_pixel, f_playn, f_point, f_splayn, is_digit, is_letter
        .globl  lparen, peek_c, pnum, pnum_u, puts, p_putc, rparen, seed, skip_sp
        .globl  str_alloc, tmpdesc, tmpsp, tmp_free, tmp_new, unchar, val_num
        .globl  var_get, xm_free, xm_peek, xm_deek
        .text

TMPN = 8.                       ; string temporaries

; Peek at the next byte at R5 (after spaces) -> R1, leaving R0 untouched
peek_c: cmpb (r5), #40
        bne 1$
        inc r5
        br  peek_c
1$:     movb (r5), r1
        bic #177400, r1
        rts pc

need_int: tst etype
        bne 1$
        rts pc
1$:     jmp e_type

need_str: tst etype
        beq 1$
        rts pc
1$:     jmp e_type

expr_int:
        jsr pc, expr
        br  need_int

expr_str:
        jsr pc, expr
        br  need_str

; ------------------------------------------------------------------- levels
; expr preserves R2-R4 (statements keep their already parsed arguments there)
expr:   mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        jsr pc, e_or
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc

e_or:   jsr pc, e_and
1$:     jsr pc, peek_c
        cmp r1, #T_OR
        beq 2$
        cmp r1, #T_XOR
        beq 3$
        rts pc
2$:     inc r5
        jsr pc, need_int
        mov r0, -(sp)
        jsr pc, e_and
        jsr pc, need_int
        bis (sp)+, r0
        br  1$
3$:     inc r5
        jsr pc, need_int
        mov r0, -(sp)
        jsr pc, e_and
        jsr pc, need_int
        mov (sp)+, r1
        xor r1, r0
        br  1$

e_and:  jsr pc, e_not
1$:     jsr pc, peek_c
        cmp r1, #T_AND
        beq 2$
        rts pc
2$:     inc r5
        jsr pc, need_int
        mov r0, -(sp)
        jsr pc, e_not
        jsr pc, need_int
        mov (sp)+, r1
        com r1
        bic r1, r0
        br  1$

e_not:  jsr pc, peek_c
        cmp r1, #T_NOT
        bne e_rel
        inc r5
        jsr pc, e_not
        jsr pc, need_int
        com r0
        rts pc

; Relation: -1 if true, 0 if false. Bits: 1 less, 2 equal, 4 greater
e_rel:  jsr pc, e_add
        clr r2
1$:     jsr pc, peek_c
        cmp r1, #'<
        bne 2$
        bis #1, r2
        br  4$
2$:     cmp r1, #'=
        bne 3$
        bis #2, r2
        br  4$
3$:     cmp r1, #'>
        bne 5$
        bis #4, r2
4$:     inc r5
        br  1$
5$:     tst r2
        bne 6$
        rts pc
6$:     mov etype, -(sp)
        mov r0, -(sp)
        mov r2, -(sp)
        jsr pc, e_add
        mov (sp)+, r2
        mov (sp)+, r3           ; left
        cmp (sp)+, etype
        bne 9$
        tst etype
        bne 7$
        mov #1, r1              ; integers
        cmp r3, r0
        blt 8$
        beq 71$
        mov #4, r1
        br  8$
71$:    mov #2, r1
        br  8$
7$:     jsr pc, cmp_str         ; strings
        mov r0, -(sp)
        jsr pc, tmp_free        ; the right one
        mov r3, r0
        jsr pc, tmp_free
        tst (sp)+
8$:     clr r0
        clr etype
        bit r1, r2
        beq 81$
        com r0
81$:    rts pc
9$:     jmp e_type

e_add:  jsr pc, e_mul
1$:     jsr pc, peek_c
        cmp r1, #'+
        beq 2$
        cmp r1, #'-
        beq 3$
        rts pc
2$:     inc r5
        tst etype
        bne 4$
        mov r0, -(sp)
        jsr pc, e_mul
        jsr pc, need_int
        add (sp)+, r0
        bvs 8$
        br  1$
4$:     mov r0, -(sp)           ; strings: concatenate
        jsr pc, e_mul
        jsr pc, need_str
        mov (sp)+, r1
        jsr pc, concat
        br  1$
3$:     inc r5
        jsr pc, need_int
        mov r0, -(sp)
        jsr pc, e_mul
        jsr pc, need_int
        mov (sp)+, r1
        sub r0, r1
        bvs 8$
        mov r1, r0
        br  1$
8$:     jmp e_ovfl

e_mul:  jsr pc, e_un
1$:     jsr pc, peek_c
        cmp r1, #'*
        beq 2$
        cmp r1, #'/
        beq 3$
        cmp r1, #T_MOD
        beq 3$
        rts pc
2$:     inc r5
        jsr pc, need_int
        mov r0, -(sp)
        jsr pc, e_un
        jsr pc, need_int
        mov (sp)+, r2
        mul r0, r2              ; R2:R3 = product; C = 1 if it does not fit in 16 bits
        bcs 8$
        mov r3, r0
        br  1$
3$:     inc r5                  ; / and MOD
        mov r1, -(sp)
        jsr pc, need_int
        mov r0, -(sp)
        jsr pc, e_un
        jsr pc, need_int
        tst r0
        beq 9$
        mov r0, r2
        mov (sp)+, r1           ; dividend, sign-extended into R0
        sxt r0
        div r2, r0              ; R0 = quotient, R1 = remainder
        bvs 8$
        cmp (sp)+, #T_MOD
        bne 1$
        mov r1, r0
        br  1$
8$:     jmp e_ovfl
9$:     jmp e_div0

e_un:   jsr pc, peek_c
        cmp r1, #'-
        bne 1$
        inc r5
        jsr pc, e_un
        jsr pc, need_int
        neg r0
        rts pc
1$:     cmp r1, #'+
        bne e_prim
        inc r5
        br  e_un

; Primary: number, string, (expression), variable or function
e_prim: jsr pc, peek_c
        cmp r1, #'(
        bne 1$
        inc r5
        cmp sp, #STKMIN
        blos 8$
        jsr pc, expr
        jmp rparen
1$:     cmp r1, #'"
        bne 3$
        inc r5                  ; string literal
        mov r5, r2
2$:     movb (r5), r0
        beq 21$
        inc r5
        cmp r0, #'"
        bne 2$
        mov r5, r1
        dec r1
        br  22$
21$:    mov r5, r1
22$:    sub r2, r1              ; length
        jmp tmp_new
3$:     cmp r1, #'&
        beq 4$
        mov r1, r0
        jsr pc, is_digit
        bcs 5$
4$:     jsr pc, num_const
        clr etype
        rts pc
5$:     jsr pc, is_letter       ; variable
        bcs 6$
        jsr pc, var_get         ; R0 = value (or descriptor)
        tst etype
        bne 51$
        mov (r0), r0
51$:    rts pc
6$:     cmp r1, #T_PLAY         ; PLAY(n)
        bne 60$
        jmp f_playn
60$:    cmp r1, #T_SPLAY        ; SPLAY(v)
        bne 61$
        jmp f_splayn
61$:    cmp r1, #T_ABS          ; function
        blo 7$
        cmp r1, #T_EXITCODE
        bhi 7$
        sub #T_ABS, r1
        asl r1
        jmp @ftab(r1)
7$:     jmp e_syntax
8$:     jmp e_mem

; ------------------------------------------------------------------ numbers
; Constant at R5: decimal (up to 65535), &H hexadecimal or &O octal -> R0
num_const:
        mov r1, -(sp)
        mov r2, -(sp)
        mov #10., r2            ; radix
        cmpb (r5), #'&
        bne 2$
        inc r5
        movb (r5)+, r0
        bic #40, r0             ; to upper case
        mov #16., r2
        cmp r0, #'H
        beq 1$
        mov #8., r2
        cmp r0, #'O
        beq 1$
        jmp e_syntax
1$:     jsr pc, digit_base      ; at least one digit
        bcs 7$
2$:     clr r1
3$:     jsr pc, digit_base      ; R0 = digit value, or C = 1
        bcs 5$
        inc r5
        mov r0, -(sp)
        mov r1, r0
        mov r2, r1
        jsr pc, mul_u           ; R0 = R0 x R1, C = 1 if it does not fit
        bcs 6$
        add (sp)+, r0
        bcs 8$
        mov r0, r1
        br  3$
5$:     mov r1, r0
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc
6$:     tst (sp)+
8$:     jmp e_ovfl
7$:     jmp e_syntax

; Digit in radix R2 at (R5) -> R0 = its value; C = 1 if it is not one
digit_base:
        movb (r5), r0
        bic #177400, r0
        cmp r0, #'a
        blo 1$
        sub #40, r0
1$:     sub #'0, r0
        cmp r0, #9.
        blos 2$
        sub #'A-'0-10., r0
        cmp r0, #10.
        blo 3$
2$:     cmp r0, r2
        bhis 3$
        clc
        rts pc
3$:     sec
        rts pc

; R0 = R0 x R1 unsigned (16 bits); C = 1 if it does not fit
mul_u:  mov r2, -(sp)
        mov r3, -(sp)
        mov r0, r3
        clr r0
        mov #16., r2
1$:     asl r0
        bcs 3$
        asl r3
        bcc 2$
        add r1, r0
        bcs 3$
2$:     sob r2, 1$
        clc
        br  4$
3$:     sec
4$:     mov (sp)+, r3
        mov (sp)+, r2
        rts pc

; Signed number at R5 (READ, INPUT, VAL) -> R0; C = 1 if there is no number
val_num:
        jsr pc, skip_sp
        clr -(sp)               ; sign
        cmp r0, #'-
        bne 1$
        inc (sp)
        inc r5
        br  2$
1$:     cmp r0, #'+
        bne 2$
        inc r5
2$:     jsr pc, skip_sp
        cmp r0, #'&
        beq 3$
        jsr pc, is_digit
        bcs 8$
3$:     jsr pc, num_const
        tst (sp)+
        beq 4$
        neg r0
4$:     clc
        rts pc
8$:     tst (sp)+
        sec
        rts pc

; Signed R0 -> numbuf ("-123" or " 123", no trailing space); R1 = numbuf, R0 = length
fmt_num:
        mov r2, -(sp)
        mov #40, r2
        tst r0
        bpl 1$
        neg r0
        mov #'-, r2
1$:     jsr pc, digits          ; R1 = first digit (in numbuf)
        movb r2, -(r1)
        br  fmt_end
; Unsigned R0 -> numbuf, no space
fmt_u:  mov r2, -(sp)
        jsr pc, digits
fmt_end:
        mov #numend, r0
        sub r1, r0
        mov (sp)+, r2
        rts pc

; Decimal digits of R0 (unsigned) ending at numend -> R1 = the first one
digits: mov r3, -(sp)
        mov #numend, r3
        clrb (r3)
1$:     mov r0, r1              ; R0:R1 = 0:value
        clr r0
        div #10., r0            ; R0 = quotient, R1 = remainder
        add #'0, r1
        movb r1, -(r3)
        tst r0
        bne 1$
        mov r3, r1
        mov (sp)+, r3
        rts pc

; Print signed R0 the way PRINT does: " 12 " or "-12 "
pnum:   mov r0, -(sp)
        mov r1, -(sp)
        jsr pc, fmt_num
        mov r1, r0
        jsr pc, puts
        mov #40, r0
        jsr pc, p_putc
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Print unsigned R0 without spaces
pnum_u: mov r0, -(sp)
        mov r1, -(sp)
        jsr pc, fmt_u
        mov r1, r0
        jsr pc, puts
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; -------------------------------------------------------------- temporaries
; tmp_new: string of R1 bytes at R2 -> R0 = its descriptor; ETYPE = 1
tmp_new:
        mov tmpsp, r0
        cmp r0, #TMPN
        bhis 1$
        inc tmpsp
        asl r0
        asl r0
        add #tmpdesc, r0
        mov r1, (r0)
        mov r2, 2(r0)
        mov #1, etype
        rts pc
1$:     jmp e_mem

; tmp_free: if R0 is the last temporary, free it
tmp_free:
        mov r1, -(sp)
        mov tmpsp, r1
        beq 1$
        dec r1
        asl r1
        asl r1
        add #tmpdesc, r1
        cmp r1, r0
        bne 1$
        dec tmpsp
1$:     mov (sp)+, r1
        rts pc

; Concatenate: R1 = left descriptor, R0 = right -> R0 = the new one
concat: mov r2, -(sp)
        mov r3, -(sp)
        mov r1, -(sp)           ; left
        mov r0, -(sp)           ; right
        mov (r1), r0
        add @(sp), r0
        cmp r0, #255.
        bhi 8$
        mov r0, -(sp)           ; length
        jsr pc, str_alloc       ; R1 = space (strings may move)
        mov r1, -(sp)
        mov r1, r3
        mov 6(sp), r0           ; left
        jsr pc, copy_d
        mov 4(sp), r0           ; right
        jsr pc, copy_d
        mov (sp)+, r2           ; space
        mov (sp)+, r1           ; length
        mov (sp)+, r0
        jsr pc, tmp_free
        mov (sp)+, r0
        jsr pc, tmp_free
        jsr pc, tmp_new
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc
8$:     jmp e_long

; Copy the string of descriptor R0 to R3 (R3 advances)
copy_d:
        mov r1, -(sp)
        mov r2, -(sp)
        mov (r0), r1
        beq 2$
        mov 2(r0), r2
1$:     movb (r2)+, (r3)+
        sob r1, 1$
2$:     mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; Compare strings R3 (left) and R0 (right) -> R1 = 1, 2 or 4
cmp_str:
        mov r0, -(sp)
        mov r2, -(sp)
        mov r4, -(sp)
        mov (r3), r1            ; lengths
        mov (r0), r4
        mov 2(r3), r2
        mov 2(r0), r0
1$:     tst r1
        beq 4$
        tst r4
        beq 5$                  ; the right one ends first: greater
        cmpb (r2)+, (r0)+
        bhi 5$
        blo 6$
        dec r1
        dec r4
        br  1$
4$:     tst r4
        bne 6$
        mov #2, r1              ; equal
        br  9$
5$:     mov #4, r1
        br  9$
6$:     mov #1, r1
9$:     mov (sp)+, r4
        mov (sp)+, r2
        mov (sp)+, r0
        rts pc

; New string temporary with the R1 bytes at R2 (copied to the heap) -> R0
str_new:
        mov r3, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r1, r0
        jsr pc, str_alloc       ; R1 = space
        mov r1, r3
        mov (sp)+, r2
        mov (sp), r0
        beq 2$
1$:     movb (r2)+, (r3)+
        sob r0, 1$
2$:     mov r1, r2
        mov (sp)+, r1
        jsr pc, tmp_new
        mov (sp)+, r3
        rts pc

; ---------------------------------------------------------------- functions
ftab:   .word f_abs, f_sgn, f_rnd, f_peek, f_deek, f_len, f_left, f_mid
        .word f_right, f_chr, f_asc, f_str, f_val, f_hex, f_oct, f_fre, f_time
        .word f_point, f_pixel, f_excode

; Integer argument in parentheses after the token
arg_int:
        inc r5
        jsr pc, lparen
        jsr pc, expr_int
        jmp rparen

arg_str:
        inc r5
        jsr pc, lparen
        jsr pc, expr_str
        jmp rparen

f_abs:  jsr pc, arg_int
        tst r0
        bpl 1$
        neg r0
1$:     rts pc

f_sgn:  jsr pc, arg_int
        tst r0
        beq 2$
        bmi 1$
        mov #1, r0
        rts pc
1$:     mov #-1, r0
2$:     rts pc

; RND(n): 0 to n-1 (n > 0); RND(0): the last one; RND(-n): seeds
f_rnd:  jsr pc, arg_int
        tst r0
        bgt 1$
        beq 3$
        neg r0
        bis #1, r0
        mov r0, seed
        clr r0
        rts pc
1$:     mov r0, -(sp)
        mov seed, r0            ; 16-bit xorshift
        mov r0, r1
        ash #7, r1
        xor r1, r0
        mov r0, r1
        clc
        ror r1
        ash #-8., r1
        bic #177600, r1
        xor r1, r0
        mov r0, r1
        swab r1
        clrb r1
        xor r1, r0
        mov r0, seed
        mov r0, r1              ; R0:R1 = 0:(15 bits): the quotient fits
        bic #100000, r1
        clr r0
        div (sp)+, r0           ; remainder in R1
        mov r1, r0
        rts pc
3$:     mov seed, r0
        bic #100000, r0
        rts pc

f_peek: jsr pc, arg_int
        jmp xm_peek             ; (in the BANK, if there is one)

f_deek: jsr pc, arg_int
        jmp xm_deek             ; (in the BANK, if there is one)

f_len:  jsr pc, arg_str
        jsr pc, tmp_free
        mov (r0), r0
        clr etype
        rts pc

; LEFT$(s$, n)
f_left: jsr pc, sub_args1       ; R3 = descriptor, R0 = n
        clr r2                  ; from the start
        br  sub_make
; RIGHT$(s$, n)
f_right:
        jsr pc, sub_args1
        mov (r3), r2
        sub r0, r2              ; from len - n
        bpl sub_make
        clr r2
        br  sub_make
; MID$(s$, i[, n])
f_mid:  inc r5
        jsr pc, lparen
        jsr pc, expr_str
        mov r0, r3
        jsr pc, comma
        jsr pc, expr_int
        dec r0                  ; counted from 1
        bmi 9$
        mov r0, r2
        mov #255., r0
        jsr pc, peek_c
        cmp r1, #',
        bne 1$
        inc r5
        mov r2, -(sp)
        mov r3, -(sp)
        jsr pc, expr_int
        mov (sp)+, r3
        mov (sp)+, r2
1$:     jsr pc, rparen
        tst r0
        bmi 9$
        br  sub_make
9$:     jmp e_value

; (s$, n) -> R3 = descriptor, R0 = n (>= 0)
sub_args1:
        inc r5
        jsr pc, lparen
        jsr pc, expr_str
        mov r0, -(sp)
        jsr pc, comma
        jsr pc, expr_int
        mov (sp)+, r3
        jsr pc, rparen
        tst r0
        bmi 1$
        rts pc
1$:     jmp e_value

; Substring of R3 from R2 (0...) of at most R0 bytes -> temporary
sub_make:
        mov (r3), r1            ; available from R2 on
        sub r2, r1
        bpl 1$
        clr r1
1$:     cmp r0, r1
        bhis 2$
        mov r0, r1              ; R1 = length
2$:     mov r3, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r1, r0
        jsr pc, str_alloc       ; R1 = space (the source may move)
        mov (sp)+, r2
        add 2(r3), r2           ; the source, at its current place
        mov r1, r0
        mov (sp), r1            ; length
        beq 4$
3$:     movb (r2)+, (r0)+
        sob r1, 3$
4$:     sub (sp), r0            ; the space
        mov r0, r2
        mov (sp)+, r1
        mov (sp)+, r0
        jsr pc, tmp_free        ; the source
        jmp tmp_new

f_chr:  jsr pc, arg_int
        cmp r0, #255.
        bhi 1$
        movb r0, unchar
        mov #1, r1
        mov #unchar, r2
        jmp str_new
1$:     jmp e_value

f_asc:  jsr pc, arg_str
        jsr pc, tmp_free
        tst (r0)
        beq 1$
        movb @2(r0), r0
        bic #177400, r0
        clr etype
        rts pc
1$:     jmp e_value

f_str:  jsr pc, arg_int
        jsr pc, fmt_num
        mov r0, -(sp)
        mov r1, r2
        mov (sp)+, r1
        jmp str_new

f_hex:  mov #4, -(sp)           ; bits per digit
        br  f_base
f_oct:  mov #3, -(sp)
f_base: jsr pc, arg_int
        mov (sp)+, r3
        mov #numend, r2
        clrb (r2)
1$:     mov r0, r1              ; the low digit
        bic #177760, r1
        cmp r3, #4
        beq 2$
        bic #10, r1
2$:     add #'0, r1
        cmp r1, #'9
        blos 3$
        add #'A-'9-1, r1
3$:     movb r1, -(r2)
        mov r3, r1              ; R0 >>= R3 (unsigned)
4$:     clc
        ror r0
        sob r1, 4$
        tst r0
        bne 1$
        mov #numend, r1
        sub r2, r1
        jmp str_new

f_val:  jsr pc, arg_str
        mov r0, -(sp)
        mov (r0), r1            ; to valbuf, with a 0
        mov 2(r0), r2
        mov #valbuf, r3
        tst r1
        beq 2$
1$:     movb (r2)+, (r3)+
        sob r1, 1$
2$:     clrb (r3)
        mov (sp)+, r0
        jsr pc, tmp_free
        mov r5, -(sp)
        mov #valbuf, r5
        jsr pc, val_num
        bcc 3$
        clr r0
3$:     mov (sp)+, r5
        clr etype
        rts pc

; FRE(x): free bytes (at most 32767); with a string, collects garbage first
f_fre:  inc r5
        jsr pc, lparen
        jsr pc, expr
        jsr pc, rparen
        tst etype
        bne 3$
        cmp r0, #-1
        bne 1$
        jsr pc, xm_free         ; FRE(-1): KB free in the extra memory
        asr r0
        br  2$
3$:     jsr pc, tmp_free
        jsr pc, collect
1$:     mov frestr, r0
        sub aryend, r0
        bpl 2$
        mov #32767., r0
2$:     clr etype
        rts pc

f_time: inc r5
        mov @#VGA_FRM, r0
        clr etype
        rts pc

; EXITCODE: the exit code of the last executable RUN "NAME" ran (storage.s)
f_excode:
        inc r5
        mov excode, r0
        clr etype
        rts pc

; --------------------------------------------------------------------- data
etype:  .word 0
tmpsp:  .word 0
tmpdesc: .blkw TMPN*2
unchar: .word 0
numbuf: .blkb 8.
numend: .byte 0
        .even
valbuf: .blkb 256.

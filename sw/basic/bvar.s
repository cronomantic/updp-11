; bvar.s - uPDP-11 BASIC: variables, arrays and strings
;
; Simple variable (12 bytes, from vartab to arytab): name (8 bytes, bit 7 of the
; first one set for a string variable) and value (integer; or string: length,
; address). Array (from arytab to aryend): name (8), total size (bytes), number
; of dimensions n, n sizes, and the elements (2 bytes; 4 for strings).
; Strings live in the heap, which grows down from STRTOP to frestr; when one
; does not fit, collect compacts the live ones (those of variables, arrays and
; temporaries).

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  aryend, arytab, assign_str, collect, copy_d, data_str, dims, end_stmt
        .globl  etype, expect_c, expr, expr_int, e_mem, e_name, e_subscr, e_syntax
        .globl  e_type, e_value, find_arr, frestr, getname, idx, indices, is_digit
        .globl  is_letter, item_str, make_arr, mkflag, peek_c, room, skip_sp, str_alloc
        .globl  s_let, tmpdesc, tmpsp, tmp_free, tmp_new, vartab, var_get, var_make
        .globl  vname, xa_make, xa_ref, xa_wback, xdim
        .text

MARGIN = 100                    ; bytes between arrays and strings

; Name at R5 (letters and digits, up to 8, and an optional $) -> vname and ETYPE
getname: mov r1, -(sp)
        mov r2, -(sp)
        clr vname
        clr vname+2
        clr vname+4
        clr vname+6
        mov #vname, r1
        clr r2
1$:     movb (r5), r0
        bic #177400, r0
        jsr pc, is_letter
        bcc 2$
        jsr pc, is_digit
        bcs 3$
2$:     cmp r2, #8.
        bhis 8$
        movb r0, (r1)+
        inc r2
        inc r5
        br  1$
3$:     clr etype
        cmp r0, #'$
        bne 4$
        inc r5
        mov #1, etype
        bisb #200, vname
4$:     mov (sp)+, r2
        mov (sp)+, r1
        rts pc
8$:     jmp e_name

; var_get: the variable at R5, for reading (if it does not exist it is 0 or ""
; and is not created); var_make: for writing (it is created). -> R0 = address of
; the value
var_get:
        clr mkflag
        br  var_ref
var_make:
        mov #1, mkflag
var_ref:
        jsr pc, skip_sp
        jsr pc, is_letter
        bcs 9$
        jsr pc, getname
        jsr pc, peek_c
        cmp r1, #'(
        beq arr_ref
        jsr pc, find_var
        bcs 2$
1$:     add #8., r0
        rts pc
2$:     tst mkflag
        bne 3$
        mov #zero, r0
        clr zero
        clr zero+2
        rts pc
3$:     jsr pc, make_var
        br  1$
9$:     jmp e_syntax

; Look up vname among the simple variables -> R0 = the entry, C = 0; C = 1 if
; not found
find_var:
        mov vartab, r0
1$:     cmp r0, arytab
        bhis 8$
        cmp (r0), vname
        bne 2$
        cmp 2(r0), vname+2
        bne 2$
        cmp 4(r0), vname+4
        bne 2$
        cmp 6(r0), vname+6
        bne 2$
        clc
        rts pc
2$:     add #12., r0
        br  1$
8$:     sec
        rts pc

; Create the simple variable vname (the arrays move up 12 bytes) -> R0 = the entry
make_var:
        mov r1, -(sp)
        mov r2, -(sp)
        mov #12., r0
        jsr pc, room
        mov aryend, r1
        mov r1, r2
        add #12., r2
1$:     cmp r1, arytab
        blos 2$
        mov -(r1), -(r2)
        br  1$
2$:     mov arytab, r0
        mov vname, (r0)
        mov vname+2, 2(r0)
        mov vname+4, 4(r0)
        mov vname+6, 6(r0)
        clr 8.(r0)
        clr 10.(r0)
        add #12., arytab
        add #12., aryend
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; Array element: vname( i [, j...] ) -> R0 = its address. If the array does not
; exist, it is created with 11 elements (0-10) per dimension
arr_ref:
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov vname, -(sp)        ; the subscripts may use other variables
        mov vname+2, -(sp)
        mov vname+4, -(sp)
        mov vname+6, -(sp)
        mov etype, -(sp)
        mov mkflag, -(sp)
        jsr pc, indices         ; R1 = how many, values in idx
        mov (sp)+, mkflag
        mov (sp)+, etype
        mov (sp)+, vname+6
        mov (sp)+, vname+4
        mov (sp)+, vname+2
        mov (sp)+, vname
        jsr pc, find_arr
        bcc 1$
        clr r2                  ; not found: 11 per dimension
        jsr pc, make_arr
1$:     mov r0, r4              ; the entry
        tst 10.(r4)
        bpl 11$
        mov 10.(r4), r0         ; a big array (DIM BANK, xmem.s)
        bic #100000, r0
        cmp r0, r1
        bne 8$
        jsr pc, xa_ref
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc
11$:    cmp 10.(r4), r1
        bne 8$
        mov r5, -(sp)           ; R5 is used as a pointer to the dimensions
        mov r4, r5
        add #12., r5
        mov #idx, r2
        clr r3                  ; offset (in elements)
2$:     mov (r2)+, r0           ; subscript k
        cmp r0, (r5)
        bhis 7$
        mul (r5)+, r3           ; offset x size of dimension k
        add r0, r3
        dec r1
        bne 2$
        mov (sp)+, r5
        tst etype
        beq 3$
        asl r3                  ; 4 bytes per string element
3$:     asl r3
        mov 10.(r4), r0         ; the elements start after the dimensions
        asl r0
        add #12., r0
        add r4, r0
        add r3, r0
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        rts pc
7$:     mov (sp)+, r5
8$:     jmp e_subscr

; Subscripts: ( e1 [, e2 ...] ) -> R1 = how many (1-4), the values in idx. While
; they are evaluated (there may be arrays inside), the values are kept on the
; stack, above the return address
indices:
        inc r5                  ; '('
        clr r2                  ; how many
1$:     mov r2, -(sp)
        jsr pc, expr_int
        mov (sp)+, r2
        mov r0, -(sp)
        inc r2
        cmp r2, #4
        bhi 8$
        jsr pc, peek_c
        cmp r1, #',
        bne 2$
        inc r5
        br  1$
2$:     cmp r1, #')
        bne 9$
        inc r5
        mov r2, r1
        asl r2
3$:     sub #2, r2
        mov (sp)+, idx(r2)
        tst r2
        bne 3$
        rts pc
8$:     jmp e_subscr
9$:     jmp e_syntax

; Look up the array vname -> R0 = the entry, C = 0; C = 1 if not found
find_arr:
        mov arytab, r0
1$:     cmp r0, aryend
        bhis 8$
        cmp (r0), vname
        bne 2$
        cmp 2(r0), vname+2
        bne 2$
        cmp 4(r0), vname+4
        bne 2$
        cmp 6(r0), vname+6
        bne 2$
        clc
        rts pc
2$:     add 8.(r0), r0
        br  1$
8$:     sec
        rts pc

; Create the array vname with R1 dimensions: R2 = 1, with sizes idx+1 (DIM);
; R2 = 0, of 11. -> R0 = the entry (at the end of the arrays)
make_arr:
        tst xdim                ; DIM BANK: in the extra memory (xmem.s)
        beq 0$
        jmp xa_make
0$:     mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov #1, r3              ; elements (R3, odd: 16-bit MUL)
        clr r4                  ; k (bytes)
        mov r1, -(sp)           ; dimensions left
1$:     mov #11., r0
        tst r2
        beq 2$
        mov idx(r4), r0
        inc r0
        ble 8$                  ; DIM of a negative number
2$:     mov r0, dims(r4)
        mul r0, r3
        bcs 9$
        tst r3
        bmi 9$
        add #2, r4
        dec (sp)
        bne 1$
        tst (sp)+
        tst etype
        beq 3$
        asl r3                  ; bytes of the elements
        bcs 9$
3$:     asl r3
        bcs 9$
        mov r1, r0              ; + header: 12 + 2 x dimensions
        asl r0
        add #12., r0
        add r0, r3
        bcs 9$
        mov r3, r0
        jsr pc, room
        mov aryend, r0
        mov vname, (r0)
        mov vname+2, 2(r0)
        mov vname+4, 4(r0)
        mov vname+6, 6(r0)
        mov r3, 8.(r0)
        mov r1, 10.(r0)
        mov r0, r2
        add #12., r2
        clr r4
4$:     mov dims(r4), (r2)+     ; sizes
        add #2, r4
        dec r1
        bne 4$
        mov r0, r1              ; elements set to 0
        add r3, r1
5$:     cmp r2, r1
        bhis 6$
        clr (r2)+
        br  5$
6$:     mov r1, aryend
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc
8$:     jmp e_value
9$:     jmp e_mem

; Make sure there are R0 free bytes above the arrays (collecting garbage if needed)
room:   mov r1, -(sp)
        mov aryend, r1
        add r0, r1
        bcs 8$
        add #MARGIN, r1
        bcs 8$
        cmp r1, frestr
        blos 1$
        jsr pc, collect
        cmp r1, frestr
        bhi 8$
1$:     mov (sp)+, r1
        rts pc
8$:     jmp e_mem

; Allocate R0 bytes in the heap -> R1 = their address
str_alloc:
        clr r1
        tst r0
        beq 2$
        mov r0, -(sp)
        jsr pc, room            ; may collect garbage
        mov frestr, r1
        sub (sp)+, r1
        mov r1, frestr
2$:     rts pc

; Garbage collection: move the live strings up to STRTOP, from the highest to
; the lowest, and update their descriptors
collect: mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov #STRTOP, r4         ; limit: everything above it is already in place
        mov #STRTOP, isnew
1$:     clr best
        clr bestp
        mov vartab, r0          ; simple variables
2$:     cmp r0, arytab
        bhis 3$
        tstb (r0)
        bpl 21$
        mov r0, r1
        add #8., r1
        jsr pc, candidate
21$:    add #12., r0
        br  2$
3$:     mov arytab, r0          ; arrays
4$:     cmp r0, aryend
        bhis 5$
        tstb (r0)
        bpl 42$
        mov 10.(r0), r1
        asl r1
        add #12., r1
        add r0, r1
        mov r0, r2
        add 8.(r0), r2
41$:    cmp r1, r2
        bhis 42$
        jsr pc, candidate
        add #4, r1
        br  41$
42$:    add 8.(r0), r0
        br  4$
5$:     mov tmpsp, r2           ; temporaries
        beq 6$
        mov #tmpdesc, r1
51$:    jsr pc, candidate
        add #4, r1
        sob r2, 51$
6$:     mov best, r1
        beq 9$
        mov (r1), r2            ; move it up, just below what is already placed
        mov 2(r1), r3
        mov r3, r4              ; new limit
        mov isnew, r0
        sub r2, r0
        mov r0, 2(r1)
        mov r0, isnew
        add r2, r0              ; copy from the end (moving up)
        add r2, r3
7$:     movb -(r3), -(r0)
        sob r2, 7$
        br  1$
9$:     mov isnew, frestr
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; Descriptor R1: is it the highest live string below the limit R4?
candidate:
        tst (r1)
        beq 1$
        cmp 2(r1), frestr
        blo 1$
        cmp 2(r1), r4
        bhis 1$
        cmp 2(r1), bestp
        blo 1$
        mov r1, best
        mov 2(r1), bestp
1$:     rts pc

; Assign the string of descriptor R0 to the variable with descriptor R2: if R0 is
; the last temporary and lives in the heap, the variable takes it over; if not,
; it is copied
assign_str:
        mov r1, -(sp)
        mov r3, -(sp)
        tst (r0)
        beq 4$
        mov tmpsp, r1
        beq 2$
        dec r1
        asl r1
        asl r1
        add #tmpdesc, r1
        cmp r1, r0
        bne 2$
        cmp 2(r0), frestr
        blo 2$
        mov (r0), (r2)          ; take it over
        mov 2(r0), 2(r2)
        dec tmpsp
        br  9$
2$:     mov r0, -(sp)
        mov r2, -(sp)
        mov (r0), r0
        jsr pc, str_alloc       ; R1 = space (the strings may move)
        mov (sp)+, r2
        mov (sp)+, r0
        mov r1, r3
        jsr pc, copy_d
        mov (r0), (r2)
        mov r1, 2(r2)
        jsr pc, tmp_free
        br  9$
4$:     clr (r2)                ; empty string
        clr 2(r2)
        jsr pc, tmp_free
9$:     mov (sp)+, r3
        mov (sp)+, r1
        rts pc

; DATA or INPUT string at R5: in quotes, or up to ',' ':' or the end (without
; the surrounding spaces) -> R0 = temporary descriptor (no copy)
item_str:
        mov r1, -(sp)
        mov r2, -(sp)
        jsr pc, skip_sp
        cmp r0, #'"
        bne 2$
        inc r5
        mov r5, r2
1$:     movb (r5), r0
        beq 11$
        inc r5
        cmp r0, #'"
        bne 1$
        mov r5, r1
        dec r1
        br  4$
11$:    mov r5, r1
        br  4$
2$:     mov r5, r2
3$:     movb (r5), r0
        beq 31$
        cmp r0, #',
        beq 31$
        cmp r0, #':
        beq 31$
        inc r5
        br  3$
31$:    mov r5, r1              ; without the trailing spaces
32$:    cmp r1, r2
        blos 4$
        cmpb -1(r1), #40
        bne 4$
        dec r1
        br  32$
4$:     sub r2, r1
        jsr pc, tmp_new
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

data_str = item_str

; LET v = e (also without LET)
s_let:  jsr pc, var_make
        mov r0, -(sp)
        mov etype, -(sp)
        mov #'=, r1
        jsr pc, expect_c
        jsr pc, expr
        cmp (sp)+, etype
        bne 8$
        mov (sp)+, r2
        tst etype
        bne 1$
        mov r0, (r2)
        jsr pc, xa_wback
        jmp end_stmt
1$:     jsr pc, assign_str
        jmp end_stmt
8$:     jmp e_type

; ---------------------------------------------------------------- data
vname:  .blkw 4
mkflag: .word 0
zero:   .word 0, 0
idx:    .blkw 4
dims:   .blkw 4
isnew:  .word 0
best:   .word 0
bestp:  .word 0

; exec.s - The loader: executables run, and come back (libsys, docs/loader.md)
;
; exec runs the executable (.px, toolchain/src/obj.h) named stname in seven
; frames of its own: the highest free ones of the RAM below rd_top and below
; 4 MB (so that no MAPX changes at the switch), above the RAM disk. Nothing of
; the caller moves: its frames, its big arrays and the RAM disk stay where they
; are. The new frame 0 gets the switch stub (000400) and the system block
; (000500: the caller's frames, SP and where it goes on, the program's rd_top,
; the keyboard layout, its name); then the stub, also at 000400 of the
; caller's page 0, maps the seven frames and jumps to the program's entry with
; its SP. exit goes back the same way, with the caller's frames, and exec comes
; back to its caller with the exit code.
;
; The stub of every program in a chain is the first one's (exec copies its own
; 000400 into the new frame, and only writes its 000400 when it is the first:
; no system block, or one with no parent, as the emulator's --exec leaves): both
; sides of a switch run the same instructions at the same addresses.

        .include "libsys.mac"

PX_GPU = 2                      ; the .px flags (obj.h)
PX_AUDIO = 4
PX_MAP23 = 10
EX_HAVE = 1                     ; what this machine has: EIS always (libsys uses it)
        .if df GPU_CMD
EX_HAVE = EX_HAVE ! PX_GPU
        .endc
        .if df AUDIO_CSR
EX_HAVE = EX_HAVE ! PX_AUDIO
        .endc
        .if df MAPX
EX_HAVE = EX_HAVE ! PX_MAP23
        .endc
EX_MAXSEG = 6                     ; the most segments (SA_BUF: 16 + 6 x 12 bytes)
EX_WIN = 120000                 ; page 5: the window into a frame
EX_TOP = 512.                   ; the frames below 4 MB

; Run the executable named stname (st_sname). It does not come back while the
; program runs; when it exits, C = 0 and R0 = its exit code (R1-R5 and the PSW
; kept). C = 1 if there is no such file. ER_BADFILE: not an executable, a bad
; header or sum, a segment out of 001000-157777; ER_UNAVAIL: it needs what this
; machine lacks; ER_MEM: no seven free frames.
exec:   mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov r5, -(sp)
        mfps -(sp)
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        mtps (sp)+
        mov (sp)+, r5
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        sec
        rts pc
1$:     cmp st_ftype, #2
        jne ex_bad
        mov r1, st_slot
        mov hdbuf+20., st_len
        mov hdbuf+22., ex_fsum
        jsr pc, ex_frames       ; (before the file is open: it reads the RAM disk)
        jsr pc, st_ropen
; the header and the segments' table
        mov #SA_BUF, r1
        mov #16., r2
        jsr pc, ex_read
        cmp @#SA_BUF, px_mag
        jne ex_bad
        cmp @#SA_BUF+2, px_mag+2
        jne ex_bad
        cmp @#SA_BUF+4, #1     ; version 1
        jne ex_bad
        mov @#SA_BUF+6, r0     ; what it needs
        bic #EX_HAVE, r0
        jne ex_unav
        mov @#SA_BUF+12., r3   ; the segments
        jeq ex_bad
        cmp r3, #EX_MAXSEG
        jhi ex_bad
        mov r3, ex_nseg
2$:     mov #12., r2            ; (R1 goes on)
        jsr pc, ex_read
        sob r3, 2$
        mov #SA_BUF+16., r4    ; each: resident, even, inside 001000-157777
        mov ex_nseg, r3
3$:     tst 6(r4)               ; bank
        jne ex_bad
        tst 10.(r4)             ; the offset's high word
        jne ex_bad
        mov (r4), r0            ; addr
        bit #1, r0
        jne ex_bad
        cmp r0, #1000
        jlo ex_bad
        cmp 2(r4), 4(r4)        ; fsize <= msize
        jhi ex_bad
        add 4(r4), r0           ; addr + msize <= 160000
        jcs ex_bad
        cmp r0, #160000
        jhi ex_bad
        add #12., r4
        sob r3, 3$
; the seven frames, zeroed
        mov ex_fr0, r3
        mov #7, r4
4$:     mov r3, r0
        jsr pc, ex_map
        mov #EX_WIN, r1
        mov #4096., r2
41$:    clr (r1)+
        sob r2, 41$
        inc r3
        sob r4, 4$
; the segments' data, each at its address of the program; R3 = their words' sum
        clr r3
        mov #SA_BUF+16., r4
        mov ex_nseg, ex_n
5$:     cmp st_pos, 8.(r4)      ; up to its data
        jhi ex_bad
        beq 51$
        jsr pc, ex_getc
        br  5$
51$:    mov (r4), r1            ; the address
        mov 2(r4), r2           ; bytes
        beq 7$
6$:     jsr pc, ex_getc         ; (the byte also in ex_byte)
        bit #1, r1              ; the sum, by words: an odd address is the high byte
        beq 61$
        swab r0
61$:    add r0, r3
        mov r1, r0              ; its frame into page 5
        ash #-13., r0
        bic #177770, r0
        add ex_fr0, r0
        jsr pc, ex_map
        mov r1, r0
        bic #160000, r0
        movb ex_byte, EX_WIN(r0)
        inc r1
        sob r2, 6$
7$:     add #12., r4
        dec ex_n
        bne 5$
8$:     jsr pc, st_getc         ; the rest of the file, for its sum
        bcc 8$
        jsr pc, xm_off
        jsr pc, st_rclose
        cmp st_sum, ex_fsum
        jne ex_bad
        cmp r3, @#SA_BUF+14.
        jne ex_bad
; the system block and the stub, into the new frame 0
        mov #KISAR0, r1         ; the caller's frames (page 5 on its own: xm_off)
        mov #ex_par, r2
        mov #7, r0
9$:     mov (r1)+, (r2)+
        sob r0, 9$
        .if df MAPX
        mov #MAPX0, r1
        mov #7, r0
91$:    mov (r1)+, (r2)+
        sob r0, 91$
        .iff
        mov #7, r0
91$:    clr (r2)+
        sob r0, 91$
        .endc
        jsr pc, sys_blk         ; the first program of a chain (no system block, or
        bcs 92$                 ; one with no parent): the stub at its 000400
        tst @#SA_BLK+SB_PC
        bne 10$
92$:    mov #ex_stub, r1
        mov #SA_STUB, r2
        mov #<ex_end-ex_stub>/2, r0
93$:    mov (r1)+, (r2)+
        sob r0, 93$
10$:    mov ex_fr0, r0
        jsr pc, ex_map
        mov #SA_STUB, r1       ; the stub
        mov #EX_WIN+SA_STUB, r2
        mov #32., r0
11$:    mov (r1)+, (r2)+
        sob r0, 11$
        mov #EX_WIN+SA_BLK, r2 ; the block
        mov sb_mag, (r2)+
        mov sb_mag+2, (r2)+
        mov #ex_par, r1
        mov #14., r0
12$:    mov (r1)+, (r2)+
        sob r0, 12$
        mov sp, (r2)+           ; where the caller goes on: ex_back, with this SP
        mov #ex_back, (r2)+
        clr (r2)+               ; the exit code
        mov ex_rdtop, (r2)+
        mov kb_layout, (r2)+
        mov #stname, r1
        mov #8., r0
13$:    mov (r1)+, (r2)+
        sob r0, 13$
        jsr pc, xm_off
; the stub's table: the program's frames, SP and entry
        mov #SA_TAB, r2
        mov ex_fr0, r1
        mov #7, r0
14$:    mov r1, -(sp)
        ash #7, r1
        mov r1, (r2)+
        mov (sp)+, r1
        inc r1
        sob r0, 14$
        mov #7, r0              ; MAPX0-6: 0 (below 4 MB)
15$:    clr (r2)+
        sob r0, 15$
        mov @#SA_BUF+10., (r2)+ ; SP
        mov @#SA_BUF+8., (r2)+ ; the entry
        mtps #340
        jsr pc, ex_quiet
        clr @#SPI0_CSR          ; (the SPI deselected)
        mov #SA_TAB, r1
        jmp @#SA_STUB

; Back from the program (the stub: the caller's frames and SP; R0 = the code)
ex_back:
        mtps (sp)+
        mov (sp)+, r5
        mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        clc
        rts pc

; Back to the caller with the exit code R0; with no caller (the program was
; started by the emulator's --exec), the ROM boots the BASIC again
exit:   mtps #340
        jsr pc, sys_blk
        bcs 1$
        tst @#SA_BLK+SB_PC
        beq 1$
        mov r0, @#SA_BLK+SB_CODE
        jsr pc, ex_quiet
        mov #SA_BLK+SB_FR, r1  ; (its frames, SP and PC: the stub's table)
        jmp @#SA_STUB
1$:     jmp @#ROM_BOOT

; The switch stub, run at 000400 with priority 7: R1 -> {KISAR0-6, MAPX0-6,
; SP, PC}. Pages 1-6 first (the table is in page 0), page 0 last: the next
; instruction comes from the other frame's 000400, the same stub. R0 is kept
; (the exit code on the way back).
ex_stub:
        mov 28.(r1), r3         ; SP
        mov 30.(r1), r4         ; PC
        mov (r1)+, r5           ; KISAR0, for the end
        mov #KISAR1, r2
1$:     mov (r1)+, (r2)+
        cmp r2, #KISAR7
        blo 1$
        .if df MAPX
        tst (r1)+               ; (MAPX0: 0 on both sides)
        mov #MAPX0+2, r2
2$:     mov (r1)+, (r2)+
        cmp r2, #MAPX0+14.
        blo 2$
        .endc
        mov r5, @#KISAR0
        mov r3, sp
        jmp (r4)
ex_end:

; The frames: the seven highest free ones below rd_top and below 4 MB, above
; the RAM disk's files -> ex_fr0 (the first), ex_rdtop; ER_MEM
ex_frames:
        mov st_dev, -(sp)
        mov #2, st_dev
        jsr pc, rd_end          ; R1 = the block after the RAM disk's files
        mov (sp)+, st_dev
        add #15., r1            ; the first free frame
        ash #-4, r1
        add #7, r1
        mov rd_top, r0          ; the top (frames 7 up are blocks 0 up, 16 each)
        ash #-4, r0
        add #7, r0
        cmp r0, #EX_TOP
        blos 1$
        mov #EX_TOP, r0
1$:     sub #7, r0
        cmp r0, r1
        blt 8$
        mov r0, ex_fr0
        sub #7, r0              ; the program's rd_top: its frames' first block
        ash #4, r0
        mov r0, ex_rdtop
        rts pc
8$:     mov #ER_MEM, r0
        jmp @sys_err

; The interrupts libsys turns on, off: the keyboard's and the frame's (the
; vectors of the other side are not set yet: its start, or its k_init and
; snd_init, turn them on again). A program that turns on others turns them off
; before it exits.
ex_quiet:
        bic #100, @#KBD_CSR
        bic #VGA_IE, @#VGA_CSR
        rts pc

; Frame R0 into page 5 (below 4 MB: MAPX5 stays 0)
ex_map: ash #7, r0
        mov r0, @#KISAR5
        rts pc

; R2 bytes of the file to R1 on (ER_BADFILE at its end)
ex_read:
        jsr pc, ex_getc
        movb r0, (r1)+
        sob r2, ex_read
        rts pc

; A byte of the file -> R0 and ex_byte (ER_BADFILE at its end); on the RAM
; disk st_getc maps page 5 itself: ex_map again after it
ex_getc:
        jsr pc, st_getc
        bcs ex_bad
        mov r0, ex_byte
        rts pc

ex_bad: jsr pc, xm_off
        mov #ER_BADFILE, r0
        jmp @sys_err
ex_unav: mov #ER_UNAVAIL, r0
        jmp @sys_err

px_mag: .ascii /uPX1/
ex_fsum: .word 0                ; the file's sum (its slot header)
ex_nseg: .word 0
ex_n:   .word 0
ex_byte: .word 0
ex_fr0: .word 0                 ; the program's first frame
ex_rdtop: .word 0               ; its rd_top
ex_par: .blkw 14.               ; the caller's KISAR0-6 and MAPX0-6

; exec.s - The loader: executables run, and come back (libsys, docs/loader.md)
;
; exec runs the executable (.px, toolchain/src/obj.h) named stname in seven
; frames of its own, and one more for each of its banks (ld11 --bank; frame
; 7 + n is bank n, its KISAR6 value at 000600 + 2(n-1) for the linker's bank
; calls): the highest free ones of the RAM below rd_top and below 4 MB (so that
; no MAPX changes at the switch, nor at a bank call), above the RAM disk. Nothing of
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
EX_MAXSEG = 50.                 ; the most segments (ex_tab)
EX_MAXBK = 48.                  ; the most banks (the table at 000600)
EX_BKTAB = 600                  ; bank n's KISAR6 value at 000600 + 2(n-1)
EX_WIN = 120000                 ; page 5: the window into a frame
EX_TOP = 512.                   ; the frames below 4 MB

; Run the executable named stname (st_sname). It does not come back while the
; program runs; when it exits, C = 0 and R0 = its exit code (R1-R5 and the PSW
; kept). C = 1 if there is no such file. ER_BADFILE: not an executable, a bad
; header or sum, a segment out of 001000-157777 (a bank: not the next one, or
; not at 140000-157777; with banks the resident part ends below 120000);
; ER_UNAVAIL: it needs what this machine lacks; ER_MEM: not enough free frames.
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
        jsr pc, ex_open
; the header and the segments' table -> ex_hdr, ex_tab (not into the system
; area: a caller with banks has its bank table there)
        mov #ex_hdr, r1
        mov #16., r2
        jsr pc, ex_read
        cmp ex_hdr, px_mag
        jne ex_bad
        cmp ex_hdr+2, px_mag+2
        jne ex_bad
        cmp ex_hdr+4, #1        ; version 1
        jne ex_bad
        mov ex_hdr+6, r0        ; what it needs
        bic #EX_HAVE, r0
        jne ex_unav
        mov ex_hdr+12., r3      ; the segments
        jeq ex_bad
        cmp r3, #EX_MAXSEG
        jhi ex_bad
        mov r3, ex_nseg
        clr ex_nbank
        clr ex_rend
        mov #ex_tab, r4
2$:     mov #ex_seg, r1         ; each: even, fsize <= msize
        mov #12., r2
        jsr pc, ex_read
        mov ex_seg, r0          ; addr
        bit #1, r0
        jne ex_bad
        cmp ex_seg+2, ex_seg+4
        jhi ex_bad
        mov ex_seg+6, r1        ; bank
        bne 21$
        cmp r0, #1000           ; resident: inside 001000-157777
        jlo ex_bad
        add ex_seg+4, r0
        jcs ex_bad
        cmp r0, #160000
        jhi ex_bad
        cmp r0, ex_rend
        blos 22$
        mov r0, ex_rend         ; (the resident part's end)
        br  22$
21$:    inc ex_nbank            ; bank n: the next one, at 140000, up to 8 KB
        cmp r1, ex_nbank
        jne ex_bad
        cmp r1, #EX_MAXBK
        jhi ex_bad
        cmp r0, #140000
        jne ex_bad
        cmp ex_seg+4, #8192.
        jhi ex_bad
22$:    mov ex_seg, (r4)+       ; ex_tab: addr, bytes, bank, offset (2 words)
        mov ex_seg+2, (r4)+
        mov r1, (r4)+
        mov ex_seg+8., (r4)+
        mov ex_seg+10., (r4)+
        dec r3
        jne 2$
        tst ex_nbank            ; with banks, the resident part below 120000
        beq 3$
        cmp ex_rend, #120000
        jhi ex_bad
3$:     jsr pc, st_rclose       ; the frames (they read the RAM disk), then the
        jsr pc, ex_frames       ; file again, from its start
        jsr pc, st_find
        jcs ex_bad
        jsr pc, ex_open
; the frames, zeroed: the program's seven and its banks'
        mov ex_fr0, r3
        mov ex_nbank, r4
        add #7, r4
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
        mov #ex_tab, r4
        mov ex_nseg, ex_n
5$:     cmp st_posh, 8.(r4)     ; up to its data
        jhi ex_bad
        blo 52$
        cmp st_pos, 6(r4)
        jhi ex_bad
        beq 51$
52$:    jsr pc, ex_getc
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
        add 4(r4), r0           ; (bank n: the frame 7 + n of the program's)
        jsr pc, ex_map
        mov r1, r0
        bic #160000, r0
        movb ex_byte, EX_WIN(r0)
        inc r1
        sob r2, 6$
7$:     add #10., r4
        dec ex_n
        bne 5$
8$:     jsr pc, st_getc         ; the rest of the file, for its sum
        bcc 8$
        jsr pc, xm_off
        jsr pc, st_rclose
        cmp st_sum, ex_fsum
        jne ex_bad
        cmp r3, ex_hdr+14.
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
        mov #EX_WIN+EX_BKTAB, r2 ; the banks' frames: KISAR6 values
        mov ex_fr0, r1
        add #7, r1
        mov ex_nbank, r0
        beq 132$
131$:   mov r1, -(sp)
        ash #7, r1
        mov r1, (r2)+
        mov (sp)+, r1
        inc r1
        sob r0, 131$
132$:   jsr pc, xm_off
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
        mov ex_hdr+10., (r2)+   ; SP
        mov ex_hdr+8., (r2)+    ; the entry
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

; The frames: the 7 + ex_nbank highest free ones below rd_top and below 4 MB,
; above the RAM disk's files -> ex_fr0 (the first), ex_rdtop; ER_MEM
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
        sub ex_nbank, r0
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

; Open the file st_find found (R1 its slot)
ex_open:
        mov r1, st_slot
        jsr pc, st_setlen
        mov hdbuf+22., ex_fsum
        jmp st_ropen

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
ex_nbank: .word 0               ; its banks
ex_rend: .word 0                ; the end of its resident part
ex_hdr: .blkw 8.                ; the .px header
ex_seg: .blkw 6                 ; a segment, as read
ex_tab: .blkw 5*EX_MAXSEG       ; the segments: addr, bytes, bank, offset (2 words)
ex_n:   .word 0
ex_byte: .word 0
ex_fr0: .word 0                 ; the program's first frame
ex_rdtop: .word 0               ; its rd_top
ex_par: .blkw 14.               ; the caller's KISAR0-6 and MAPX0-6

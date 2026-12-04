; gfx.s - Graphics on the 2D GPU (libsys, docs/libsys.md, docs/gpu.md)
;
; Only where the SoC has a GPU (GPU_CMD in updp11_soc.mac: the Tang Nano 20K);
; elsewhere only g_init and g_reclip are here (they do nothing). Each entry is a
; few words to the GPU's command FIFO (CMD; a full FIFO holds the CPU until there
; is room).
;
; Pages: four of 320 x 240 in the VRAM, page n at (0, n x 240). Drawing (g_pset,
; g_line, g_box, g_circle, g_cls, g_clip, g_blit's destination, g_pixel, g_paint)
; is relative to the drawing page (g_page), which also clips it; g_blit's source,
; g_load, g_save, g_tput and g_show are in VRAM coordinates (2048 x 1024).
; Colours 0-255. ER_VALUE for an argument out of range.

        .include "libsys.mac"

        .if df GPU_CMD

GC_CLIP = 1                     ; the GPU's commands
GC_FILL = 2
GC_BLIT = 3
GC_LINE = 4
GC_PSET = 5
GC_TILEMAP = 6
GC_DMAOUT = 11
GC_SHOW = 12
GC_WVBL = 13
GC_FENCE = 14

; Page 0 drawn and shown, the clip to it
g_init: clr g_dy
        jmp g_unclip

; ------------------------------------------------------------------ the page
; R0 = mode (0 text, 1 bitmap with the text over it, 2 bitmap), R1 = the text's
; background over the bitmap (0-15; -1: COLOR's, the console's)
g_screen:
        cmp r0, #2
        jhi g_bad
        mov r0, -(sp)
        mov r1, -(sp)
        cmp r1, #-1
        bne 1$
        mov color, r1
        ash #-4, r1
        bic #177760, r1
1$:     cmp r1, #15.
        jhi g_bad
        ash #4, r1              ; TCOL
        asl r0
        bis scrtab(r0), r1
        mov r1, @#GPU_DCTL
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc
scrtab: .word GPU_TXT, GPU_BMP!GPU_TXT!GPU_TRN, GPU_BMP

; R0 = the drawing page (0-3), R1 = the one shown (0-3; -1: as it is)
g_page: cmp r0, #3
        jhi g_bad
        cmp r1, #-1
        beq 1$
        cmp r1, #3
        jhi g_bad
1$:     mov r0, -(sp)
        mov r1, -(sp)
        mul #240., r0           ; (R1 = R0 x 240)
        mov r1, g_dy
        jsr pc, g_reclip
        mov (sp), r1
        cmp r1, #-1
        beq 2$
        mul #240., r1           ; (R1 x 240: into R1)
        mov #GC_SHOW, @#GPU_CMD
        clr @#GPU_CMD
        mov r1, @#GPU_CMD
2$:     mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; The clip: R0 x0, R1 y0, R2 x1, R3 y1 on the page; g_unclip: the whole page
g_clip: cmp r0, #319.
        jhi g_bad
        cmp r2, #319.
        jhi g_bad
        cmp r1, #239.
        jhi g_bad
        cmp r3, #239.
        jhi g_bad
        mov r0, g_cx0
        mov r1, g_cy0
        mov r2, g_cx1
        mov r3, g_cy1
        br  g_reclip
g_unclip:
        clr g_cx0
        clr g_cy0
        mov #319., g_cx1
        mov #239., g_cy1
; The clip to the GPU again (after g_clipall, or an error half way through a load)
g_reclip:
        mov r0, -(sp)
        mov #GC_CLIP, @#GPU_CMD
        mov g_cx0, @#GPU_CMD
        mov g_cy0, r0
        add g_dy, r0
        mov r0, @#GPU_CMD
        mov g_cx1, @#GPU_CMD
        mov g_cy1, r0
        add g_dy, r0
        mov r0, @#GPU_CMD
        mov (sp)+, r0
        rts pc

; The clip to the whole VRAM (WRITE is clipped too: loads write anywhere)
g_clipall:
        mov #GC_CLIP, @#GPU_CMD
        clr @#GPU_CMD
        clr @#GPU_CMD
        mov #2047., @#GPU_CMD
        mov #1023., @#GPU_CMD
        rts pc

; A FENCE and the wait for it: C = 1 if Esc got out first
g_fence:
        inc g_fen
        mov #GC_FENCE, @#GPU_CMD
        mov g_fen, @#GPU_CMD
1$:     cmp @#GPU_FENCE, g_fen
        beq 2$
        tst kb_break
        beq 1$
        sec
        rts pc
2$:     clc
        rts pc

g_bad:  mov #ER_VALUE, r0
        jmp @sys_err

; R0 = colour, R1 red, R2 green, R3 blue (0-255)
g_palette:
        cmp r0, #255.
        jhi g_bad
        cmp r1, #255.
        jhi g_bad
        cmp r2, #255.
        jhi g_bad
        cmp r3, #255.
        jhi g_bad
        mov r0, @#GPU_PALIDX
        mov r1, -(sp)
        mov r2, -(sp)
        ash #-3, r1             ; 5-5-5
        ash #5, r1
        ash #-3, r2
        bis r2, r1
        ash #5, r1
        mov r3, r2
        ash #-3, r2
        bis r2, r1
        mov r1, @#GPU_PALDAT
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc

; ------------------------------------------------------------------ drawing
; The page (inside the clip) in colour R0
g_cls:  cmp r0, #255.
        jhi g_bad
        mov #GC_FILL, @#GPU_CMD
        clr @#GPU_CMD
        mov g_dy, @#GPU_CMD
        mov #320., @#GPU_CMD
        mov #240., @#GPU_CMD
        mov r0, @#GPU_CMD
        rts pc

; A point: R0 x, R1 y, R2 colour
g_pset: cmp r2, #255.
        jhi g_bad
        mov #GC_PSET, @#GPU_CMD
        mov r0, @#GPU_CMD
        mov r1, -(sp)
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov (sp)+, r1
        mov r2, @#GPU_CMD
        rts pc

; R0 -> {x1, y1, x2, y2, colour}: a line
g_line: cmp 8.(r0), #255.
        jhi g_bad
        mov r1, -(sp)
        mov #GC_LINE, @#GPU_CMD
        mov (r0), @#GPU_CMD
        mov 2(r0), r1
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov 4(r0), @#GPU_CMD
        mov 6(r0), r1
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov 8.(r0), @#GPU_CMD
        mov (sp)+, r1
        rts pc

; R0 -> {x, y, w, h, colour}: a filled box
g_box:  cmp 8.(r0), #255.
        jhi g_bad
        mov r1, -(sp)
        mov #GC_FILL, @#GPU_CMD
        mov (r0), @#GPU_CMD
        mov 2(r0), r1
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov 4(r0), @#GPU_CMD
        mov 6(r0), @#GPU_CMD
        mov 8.(r0), @#GPU_CMD
        mov (sp)+, r1
        rts pc

; A circle: R0 x, R1 y, R2 r, R3 colour (the midpoint algorithm, eight points a
; step, each a PSET; Esc stops it)
g_circle:
        tst r2
        jlt g_bad
        cmp r3, #255.
        jhi g_bad
        mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r3, g_pc
        mov r0, g_x0
        mov r1, g_y0
        add g_dy, g_y0
        mov r2, r1              ; xx = r
        clr r2                  ; yy
        mov #1, r3              ; err = 1 - r
        sub r1, r3
1$:     cmp r1, r2
        blt 3$
        tst kb_break
        bne 3$
        mov r1, g_ca
        mov r2, g_cb
        jsr pc, c4
        mov r2, g_ca
        mov r1, g_cb
        jsr pc, c4
        inc r2
        tst r3
        bge 2$
        mov r2, r0              ; err += 2 yy + 1
        asl r0
        inc r0
        add r0, r3
        br  1$
2$:     dec r1                  ; err += 2 (yy - xx) + 1
        mov r2, r0
        sub r1, r0
        asl r0
        inc r0
        add r0, r3
        br  1$
3$:     mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc

; The four points (x0 +- ca, y0 +- cb)
c4:     mov g_x0, g_px
        add g_ca, g_px
        mov g_y0, g_py
        add g_cb, g_py
        jsr pc, c1
        mov g_y0, g_py
        sub g_cb, g_py
        jsr pc, c1
        mov g_x0, g_px
        sub g_ca, g_px
        jsr pc, c1
        mov g_y0, g_py
        add g_cb, g_py
c1:     mov #GC_PSET, @#GPU_CMD
        mov g_px, @#GPU_CMD
        mov g_py, @#GPU_CMD
        mov g_pc, @#GPU_CMD
        rts pc

; R0 -> {sx, sy, dx, dy, w, h, flags}: a block from the VRAM to the page; flags 1
; colour 0 transparent, 2 horizontal flip, 4 vertical flip
g_blit: cmp 12.(r0), #7
        jhi g_bad
        mov r1, -(sp)
        mov 12.(r0), r1
        swab r1
        bis #GC_BLIT, r1
        mov r1, @#GPU_CMD
        mov (r0), @#GPU_CMD
        mov 2(r0), @#GPU_CMD
        mov 4(r0), @#GPU_CMD
        mov 6(r0), r1
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov 8.(r0), @#GPU_CMD
        mov 10.(r0), @#GPU_CMD
        mov (sp)+, r1
        rts pc

; R0 -> {mx, my, sx, sy, dx, dy, w, h, ox, oy, t}: the GPU's TILEMAP: the map
; (16-bit entries) and the sheet in VRAM coordinates, the destination on the
; page, the fine scroll, tiles of t x t (8 or 16)
g_tilemap:
        mov r1, -(sp)
        mov r2, -(sp)
        mov #GC_TILEMAP, r1     ; (8 x 8)
        cmp 20.(r0), #8.
        beq 1$
        cmp 20.(r0), #16.
        bne 9$
        bis #400, r1            ; 16 x 16
1$:     mov r1, @#GPU_CMD
        mov r0, r1
        mov #4, r2
2$:     mov (r1)+, @#GPU_CMD    ; the map, the sheet
        sob r2, 2$
        mov (r1)+, @#GPU_CMD    ; the destination, on the page
        mov (r1)+, r2
        add g_dy, r2
        mov r2, @#GPU_CMD
        mov #4, r2
3$:     mov (r1)+, @#GPU_CMD    ; its size, the scroll
        sob r2, 3$
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc
9$:     jmp g_bad

; The map entry R2 (16 bits) at (R0, R1) of the VRAM: a WRITE of its two bytes
g_tput: cmp r0, #2046.
        jhi g_bad
        cmp r1, #1023.
        jhi g_bad
        jsr pc, g_clipall
        mov #GC_WRITE, @#GPU_CMD
        mov r0, @#GPU_CMD
        mov r1, @#GPU_CMD
        mov #2, @#GPU_CMD
        mov #1, @#GPU_CMD
        mov r2, @#GPU_CMD
        jmp g_reclip

; The screen from VRAM (R0, R1), from the next frame
g_show: mov #GC_SHOW, @#GPU_CMD
        mov r0, @#GPU_CMD
        mov r1, @#GPU_CMD
        rts pc

; Wait for the next frame's start, with all the drawing before it done: C = 1
; if Esc got out first
g_vsync:
        mov #GC_WVBL, @#GPU_CMD
        jmp g_fence

; R0 = the colour of the point (R0, R1) of the page (a DMAOUT of one byte)
g_pixel:
        cmp r0, #319.
        jhi g_bad
        cmp r1, #239.
        jhi g_bad
        mov r1, -(sp)
        mov #GC_DMAOUT, @#GPU_CMD
        mov #g_pixb, @#GPU_CMD  ; (low RAM: physical = virtual)
        clr @#GPU_CMD
        mov r0, @#GPU_CMD
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov #1, @#GPU_CMD
        mov #1, @#GPU_CMD
        jsr pc, g_fence
        movb g_pixb, r0
        bic #177400, r0
        mov (sp)+, r1
        rts pc

; ------------------------------------------------------------------ files
; R0 -> {x, y, w}: the bytes (pixels) of the file named stname (st_sname) to the
; VRAM at (x, y), rows of w (1-2048). C = 1 if there is no such file;
; ER_BADFILE if its sum does not match.
g_load: mov 4(r0), g_px         ; w
        jle 9$
        cmp g_px, #2048.
        bgt 9$
        mov r1, -(sp)
        mov r2, -(sp)
        mov r0, -(sp)
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        mov (sp)+, r0
        mov (sp)+, r2
        mov (sp)+, r1
        sec
        rts pc
1$:     mov r1, st_slot
        mov hdbuf+20., st_len
        mov hdbuf+22., g_sum
        jsr pc, st_ropen
        jsr pc, g_clipall
        mov (sp), r2            ; the block
        mov st_len, r1          ; rows: length / w (1024 at most)
        clr r0
        div 4(r2), r0
        bvs 2$
        cmp r0, #1024.
        blos 3$
2$:     mov #1024., r0
3$:     mov r0, g_n             ; rows left
        mov 2(r2), g_py         ; the row's y
4$:     tst g_n
        beq 7$
        mov #GC_WRITE, @#GPU_CMD
        mov (r2), @#GPU_CMD
        mov g_py, @#GPU_CMD
        mov 4(r2), @#GPU_CMD
        mov #1, @#GPU_CMD
        mov 4(r2), g_px         ; pixels left in the row
5$:     jsr pc, st_getc         ; the low byte
        bcc 51$
        clr r0
51$:    bic #177400, r0
        mov r0, g_ca
        dec g_px
        beq 6$
        jsr pc, st_getc         ; the high byte
        bcc 52$
        clr r0
52$:    swab r0
        clrb r0
        bis r0, g_ca
        dec g_px
        mov g_ca, @#GPU_CMD
        tst g_px
        bne 5$
        br  61$
6$:     mov g_ca, @#GPU_CMD
61$:    inc g_py
        dec g_n
        br  4$
7$:     jsr pc, g_reclip
        jsr pc, st_rclose
        mov (sp)+, r0
        mov (sp)+, r2
        mov (sp)+, r1
        cmp st_sum, g_sum
        bne 8$
        clc
        rts pc
8$:     mov #ER_BADFILE, r0
        jmp @sys_err
9$:     jmp g_bad

; The palette from the file named stname (tools/assets.py): its first colour (a
; byte), then red, green and blue of each one from it on (0-255). C = 1 if there
; is no such file; ER_BADFILE if it is empty or its sum does not match.
g_pload:
        mov r0, -(sp)
        mov r1, -(sp)
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        mov (sp)+, r1
        mov (sp)+, r0
        sec
        rts pc
1$:     mov r1, st_slot
        mov hdbuf+20., st_len
        mov hdbuf+22., g_sum
        jsr pc, st_ropen
        jsr pc, st_getc         ; the first colour
        bcs 7$
        bic #177400, r0
        mov r0, @#GPU_PALIDX
        mov r0, g_n             ; colours to go: up to 255
        neg g_n
        add #256., g_n
2$:     tst g_n
        beq 8$
        clr g_ca                ; 5-5-5
        mov #3, g_px
3$:     jsr pc, st_getc
        bcs 8$                  ; (the end of the file)
        bic #177400, r0
        ash #-3, r0
        mov g_ca, r1
        ash #5, r1
        bis r0, r1
        mov r1, g_ca
        dec g_px
        bne 3$
        mov g_ca, @#GPU_PALDAT  ; (PALIDX goes on by itself)
        dec g_n
        br  2$
8$:     jsr pc, st_rclose
        cmp st_sum, g_sum
        bne 9$
        mov (sp)+, r1
        mov (sp)+, r0
        clc
        rts pc
7$:     jsr pc, st_rclose       ; empty
9$:     mov #ER_BADFILE, r0
        jmp @sys_err

; A data file named stname, created (or replaced) and open to write (st_putc)
g_wfile:
        jsr pc, st_ready
        jsr pc, st_create
        mov #1, st_wtype        ; data
        clr st_aux1
        clr st_aux2
        jmp st_wopen

; R0 -> {x, y, w, h}: that rectangle of the VRAM, row by row (through g_buf: a
; DMAOUT), to a data file named stname, for g_load. ER_VALUE if it is not in the
; VRAM, ER_LONG if it is more than a file holds (both before the file is made)
g_save: mov r1, -(sp)
        mov r2, -(sp)
        mov r0, r2              ; the block
        mov 4(r2), r0           ; 1 <= w, x + w <= 2048
        ble 9$
        add (r2), r0
        cmp r0, #2048.
        bhi 9$
        mov 6(r2), r0           ; the same for h
        ble 9$
        add 2(r2), r0
        cmp r0, #1024.
        bhi 9$
        mov 4(r2), r0           ; w x h: one file
        mul 6(r2), r0           ; (R0:R1)
        tst r0
        bne 8$
        cmp r1, #TXT_MAX
        bhi 8$
        mov r2, -(sp)
        jsr pc, g_wfile
        mov (sp)+, r2
        mov 2(r2), g_py         ; the row
        mov 6(r2), g_n          ; rows left
1$:     clr g_px                ; the row's part done
2$:     mov 4(r2), r0           ; a piece of up to 256 pixels
        sub g_px, r0
        cmp r0, #256.
        blos 3$
        mov #256., r0
3$:     mov r0, g_pc
        mov #GC_DMAOUT, @#GPU_CMD
        mov #g_buf, @#GPU_CMD   ; (low RAM: physical = virtual)
        clr @#GPU_CMD
        mov (r2), r0
        add g_px, r0
        mov r0, @#GPU_CMD
        mov g_py, @#GPU_CMD
        mov g_pc, @#GPU_CMD
        mov #1, @#GPU_CMD
        jsr pc, g_fence
        mov r2, -(sp)
        mov #g_buf, r1
        mov g_pc, r2
4$:     movb (r1)+, r0
        jsr pc, st_putc
        sob r2, 4$
        mov (sp)+, r2
        add g_pc, g_px
        cmp g_px, 4(r2)
        blo 2$
        inc g_py
        dec g_n
        bne 1$
        jsr pc, st_wclose
        mov r2, r0
        mov (sp)+, r2
        mov (sp)+, r1
        rts pc
8$:     mov #ER_LONG, r0
        jmp @sys_err
9$:     jmp g_bad

; Colours R0 to R0 + R1 - 1 of the palette to a data file named stname: the
; first colour, then red, green and blue (0-255) of each, for g_pload
g_psave:
        cmp r0, #255.
        bhi 9$
        tst r1
        ble 9$
        mov r0, -(sp)
        add r1, r0
        cmp r0, #256.
        bhi 8$
        mov (sp), r0
        mov r1, -(sp)
        mov r2, -(sp)
        mov r1, g_n
        mov r0, g_cb
        jsr pc, g_wfile
        mov g_cb, r0
        jsr pc, st_putc
        mov g_cb, @#GPU_PALIDX
2$:     mov @#GPU_PALDAT, g_ca  ; (PALIDX goes on by itself)
        mov #3, g_px
3$:     mov g_ca, r0            ; red, green, blue: 5 bits to 8
        mov g_px, r1
        dec r1
        mul #5, r1
        neg r1
        ash r1, r0
        bic #177740, r0
        mov r0, r1
        ash #3, r0
        ash #-2, r1
        bis r1, r0
        jsr pc, st_putc
        dec g_px
        bne 3$
        dec g_n
        bne 2$
        jsr pc, st_wclose
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc
8$:     tst (sp)+
9$:     jmp g_bad

; ------------------------------------------------------------------ PAINT
; R0 -> {x, y, colour, border (-1: the area of the colour at (x, y))}, R1 = the
; scratch's start, R2 = its end (the seeds to look at, 4 bytes each): fills
; with the colour the area around (x, y), up to the border colour or the area
; of the seed's colour, inside the clip. A fill by runs: each row is read from
; the page (a DMAOUT of the clip's width to g_row, which keeps the last row read)
; and each run filled (FILL, and in g_row). The GPU does its commands in order,
; so a row read after a FILL sees it. ER_MEM if the scratch runs out; Esc
; stops it.
g_paint:
        cmp 4(r0), #255.
        jhi 98$
        clr pt_mode             ; 0: the area of the seed's colour
        cmp 6(r0), #-1
        beq 10$
        cmp 6(r0), #255.
        jhi 98$
        mov 6(r0), pt_b
        inc pt_mode             ; 1: up to the border colour
10$:    mov r0, -(sp)
        mov r1, -(sp)
        mov r2, -(sp)
        mov r3, -(sp)
        mov r4, -(sp)
        mov 4(r0), pt_c
        inc r1                  ; the seeds' stack
        bic #1, r1
        mov r1, pt_base
        mov r1, pt_sp
        mov r2, pt_lim
        mov (r0), r1            ; the seed, inside the clip (otherwise nothing)
        mov 2(r0), r3
        cmp r1, g_cx0
        jlt 9$
        cmp r1, g_cx1
        jgt 9$
        cmp r3, g_cy0
        jlt 9$
        cmp r3, g_cy1
        jgt 9$
        mov #-1, pt_y
        mov r3, r0
        jsr pc, pt_read
        movb g_row(r1), r0
        bic #177400, r0
        mov r0, pt_t            ; the seed's colour
        tst pt_mode
        bne 2$
        cmp r0, pt_c            ; already that colour: nothing to do
        beq 9$
2$:     mov r1, pt_x
        mov r3, pt_ny
        jsr pc, pt_push
; a seed: its run, filled; the runs above and below it, seeds
3$:     cmp pt_sp, pt_base
        beq 9$
        tst kb_break            ; (Esc: stop here)
        bne 9$
        sub #4, pt_sp
        mov pt_sp, r4
        mov (r4)+, r1           ; x
        mov (r4), r3            ; y
        mov r3, r0
        jsr pc, pt_read
        mov r1, r0
        jsr pc, pt_in
        bcc 3$                  ; filled since, or a border
        mov r1, r2              ; xl in R1, xr in R2
4$:     cmp r1, g_cx0
        beq 5$
        mov r1, r0
        dec r0
        jsr pc, pt_in
        bcc 5$
        dec r1
        br  4$
5$:     cmp r2, g_cx1
        beq 6$
        mov r2, r0
        inc r0
        jsr pc, pt_in
        bcc 6$
        inc r2
        br  5$
6$:     mov #GC_FILL, @#GPU_CMD
        mov r1, @#GPU_CMD
        mov r3, r0
        add g_dy, r0
        mov r0, @#GPU_CMD
        mov r2, r0
        sub r1, r0
        inc r0
        mov r0, @#GPU_CMD
        mov #1, @#GPU_CMD
        mov pt_c, @#GPU_CMD
        mov r1, r0              ; and in the row kept
7$:     movb pt_c, g_row(r0)
        cmp r0, r2
        beq 8$
        inc r0
        br  7$
8$:     mov r3, r0              ; the row above
        dec r0
        cmp r3, g_cy0
        beq 81$
        jsr pc, pt_scan
81$:    mov r3, r0              ; and the one below
        inc r0
        cmp r3, g_cy1
        beq 3$
        jsr pc, pt_scan
        br  3$
9$:     mov (sp)+, r4
        mov (sp)+, r3
        mov (sp)+, r2
        mov (sp)+, r1
        mov (sp)+, r0
        rts pc
98$:    jmp g_bad

; Row R0 into g_row (if it is not there): a DMAOUT of the clip's width (keeps R1-R4)
pt_read:
        cmp r0, pt_y
        beq 1$
        mov r0, pt_y
        mov #GC_DMAOUT, @#GPU_CMD
        mov #g_row, r0
        add g_cx0, r0
        mov r0, @#GPU_CMD
        clr @#GPU_CMD
        mov g_cx0, @#GPU_CMD
        mov pt_y, r0
        add g_dy, r0
        mov r0, @#GPU_CMD
        mov g_cx1, r0
        sub g_cx0, r0
        inc r0
        mov r0, @#GPU_CMD
        mov #1, @#GPU_CMD
        jsr pc, g_fence
1$:     rts pc

; C = 1 if the pixel R0 of g_row is to be filled (R0 lost)
pt_in:  movb g_row(r0), r0
        bic #177400, r0
        tst pt_mode
        bne 2$
        cmp r0, pt_t
        bne 3$
1$:     sec
        rts pc
2$:     cmp r0, pt_b
        beq 3$
        cmp r0, pt_c
        bne 1$
3$:     clc
        rts pc

; Row R0, from xl (R1) to xr (R2): a seed at the start of each run to fill
pt_scan:
        mov r0, pt_ny
        jsr pc, pt_read
        clr pt_prev
        mov r1, pt_x
1$:     mov pt_x, r0
        jsr pc, pt_in
        bcc 2$
        tst pt_prev
        bne 3$
        jsr pc, pt_push
        mov #1, pt_prev
        br  3$
2$:     clr pt_prev
3$:     cmp pt_x, r2
        beq 4$
        inc pt_x
        br  1$
4$:     rts pc

; A seed (pt_x, pt_ny) on the stack
pt_push:
        mov pt_sp, r4
        cmp r4, pt_lim
        bhis 1$
        mov pt_x, (r4)+
        mov pt_ny, (r4)+
        mov r4, pt_sp
        rts pc
1$:     mov #ER_MEM, r0
        jmp @sys_err

; ------------------------------------------------------------------ data
g_dy:   .word 0                 ; the drawing page's y in the VRAM
g_cx0:  .word 0                 ; the clip, on the page
g_cy0:  .word 0
g_cx1:  .word 319.
g_cy1:  .word 239.
g_fen:  .word 0                 ; the last FENCE's label
g_n:    .word 0
g_x0:   .word 0                 ; CIRCLE
g_y0:   .word 0
g_ca:   .word 0
g_cb:   .word 0
g_px:   .word 0
g_py:   .word 0
g_pc:   .word 0
g_sum:  .word 0                 ; a load: the file's sum
g_pixb: .word 0                 ; g_pixel: the byte
g_buf:  .blkb 256.              ; g_save: a piece of a row
g_row:  .blkb 320.              ; g_paint: the row read (by x)
pt_c:   .word 0                 ; g_paint: the colour
pt_b:   .word 0                 ; the border
pt_t:   .word 0                 ; the seed's colour
pt_mode: .word 0                ; 1: up to the border
pt_y:   .word 0                 ; the row in g_row
pt_x:   .word 0
pt_ny:  .word 0
pt_prev: .word 0
pt_base: .word 0                ; the seeds
pt_sp:  .word 0
pt_lim: .word 0

        .iff

; Without a GPU: nothing to set up
g_init:
g_reclip:
        rts pc

        .endc

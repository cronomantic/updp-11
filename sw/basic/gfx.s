; gfx.s - The BASIC's graphics on the 2D GPU (docs/gpu.md, docs/basic.md section 8)
;
; Only where the SoC has a GPU (GPU_CMD in updp11_soc.mac: the Tang Nano 20K);
; elsewhere each statement gives ?NOT AVAILABLE. The GPU draws: each statement
; is a few words to its command FIFO (CMD; a full FIFO holds the CPU until there
; is room).
;
; Pages: four of 320 x 240 in the VRAM, page n at (0, n x 240). Drawing (PSET,
; LINE, BOX, CIRCLE, GCLS, CLIP, BLIT's destination, PIXEL) is relative to the
; drawing page (PAGE), which also clips it; BLIT's source, GLOAD and SHOW are
; in VRAM coordinates (2048 x 1024): the sprite sheets, the scroll.
;
;   SCREEN m [, t]          0 text, 1 bitmap with the text over it (its background
;                           t, by default COLOR's, transparent), 2 bitmap only
;   PAGE d [, v]            drawing page d (0-3) and visible page v
;   PALETTE n, r, g, b      colour n (0-255), components 0-255
;   GCOLOR c                the colour when a statement gives none
;   GCLS [c]                fill the drawing page (inside CLIP) with c (0)
;   PSET x, y [, c]
;   LINE x1, y1, x2, y2 [, c]
;   BOX x, y, w, h [, c]    filled
;   CIRCLE x, y, r [, c]    (the points, worked out here: midpoint algorithm)
;   BLIT sx, sy, dx, dy, w, h [, f]   f: 1 colour 0 transparent, 2 horizontal
;                           flip, 4 vertical flip
;   CLIP [x0, y0, x1, y1]   inside the page (none: the whole page)
;   SHOW x, y               the screen from VRAM (x, y), from the next frame
;   VSYNC                   waits for the next frame start, with all the drawing
;                           before it done (Esc gets out)
;   GLOAD "name", x, y, w   a file's bytes (pixels) to the VRAM at (x, y), rows
;                           of w
;   PLOAD "name"            a palette file (tools/assets.py): its first colour,
;                           then red, green and blue of each one from it on
;   PSAVE "name" [, f, n]   colours f to f + n - 1 (all of them) to such a file
;   GSAVE "name", x, y, w, h   a rectangle of the VRAM to a file, for GLOAD
;   TILEMAP mx, my, sx, sy, dx, dy, w, h [, ox, oy [, t]]   the GPU's TILEMAP: the
;                           map (16-bit entries) and the sheet in VRAM coordinates,
;                           the destination on the page, the fine scroll, tiles of
;                           t x t (8 or 16)
;   TPUT x, y, n            the map entry n (16 bits) at (x, y) of the VRAM
;   PAINT x, y [, c [, b]]  fills with c (GCOLOR's) the area around (x, y): up to
;                           the border colour b, or (no b) the area of the colour
;                           at (x, y); inside CLIP
;   PIXEL(x, y)             the colour of a point of the drawing page

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .include "basic.mac"
        .globl  aryend, color, comma, end_stmt, expr_int, e_badfile, e_file, e_long
        .globl  e_mem, e_unavail, e_value, frestr, f_pixel, g_clip, g_clipall
        .globl  g_init, g_more, g_reclip, hdbuf, kb_break, lparen, rparen, skip_sp
        .globl  st_arg, st_aux1, st_aux2, st_create, st_find, st_getc, st_len
        .globl  st_putc, st_rclose, st_ready, st_ropen, st_slot, st_sum, st_wclose
        .globl  st_wopen, st_wtype, s_blit, s_box, s_circle, s_clip, s_gcls, s_gcolor
        .globl  s_gload, s_gsave, s_line, s_page, s_paint, s_palette, s_pload
        .globl  s_psave, s_pset, s_screen, s_show, s_tilemap, s_tput, s_vsync
        .text

        .if df GPU_CMD

GC_CLIP = 1                     ; the GPU's commands
GC_FILL = 2
GC_TILEMAP = 6
GC_BLIT = 3
GC_LINE = 4
GC_PSET = 5
GC_DMAOUT = 11
GC_SHOW = 12
GC_WVBL = 13
GC_FENCE = 14

; The drawing state at start: page 0 drawn and shown, its clip, colour 15
g_init: mov #15., g_pen
        clr g_dy
        clr g_cx0
        clr g_cy0
        mov #319., g_cx1
        mov #239., g_cy1
        jmp g_clip

; CLIP to the GPU: the statement's rectangle on the drawing page
g_clip: mov #GC_CLIP, @#GPU_CMD
        mov g_cx0, @#GPU_CMD
        mov g_cy0, r0
        add g_dy, r0
        mov r0, @#GPU_CMD
        mov g_cx1, @#GPU_CMD
        mov g_cy1, r0
        add g_dy, r0
        mov r0, @#GPU_CMD
        rts pc

; R1 integers separated by commas into g_a, g_a + 2... (the state in memory: the
; expressions may use any register)
gargs:  mov r1, g_n
        mov #g_a, g_p
1$:     jsr pc, expr_int
        mov r0, @g_p
        add #2, g_p
        dec g_n
        beq 2$
        jsr pc, comma
        br  1$
2$:     rts pc

; Z = 1 if nothing more follows in the statement
g_more: jsr pc, skip_sp
        beq 1$
        cmp r0, #':
        beq 1$
        cmp r0, #T_ELSE
1$:     rts pc

; An optional ", colour" -> R0 (GCOLOR's if there is none)
gcol:   jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        cmp r0, #255.
        jhi g_bad
        rts pc
1$:     mov g_pen, r0
        rts pc

g_bad:  jmp e_value

; An optional ", integer" -> R0 and C clear; none: C set
g_opt:  jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        clc
        rts pc
1$:     sec
        rts pc

; CLIP to the whole VRAM (WRITE is clipped too: GLOAD and SLOAD write anywhere);
; g_clip puts the statement's one back (g_reclip: after an error, which may
; have come half way through a load)
g_reclip:
        jmp g_clip
g_clipall:
        mov #GC_CLIP, @#GPU_CMD
        clr @#GPU_CMD
        clr @#GPU_CMD
        mov #2047., @#GPU_CMD
        mov #1023., @#GPU_CMD
        rts pc

; A FENCE and the wait for it (Esc gets out)
g_fence:
        inc g_fen
        mov #GC_FENCE, @#GPU_CMD
        mov g_fen, @#GPU_CMD
1$:     cmp @#GPU_FENCE, g_fen
        beq 2$
        tst kb_break
        beq 1$
2$:     rts pc

; ------------------------------------------------------------- statements
s_screen:
        jsr pc, expr_int
        cmp r0, #2
        jhi g_bad
        mov r0, g_n
        mov color, r1           ; t: the text's background, by default
        ash #-4, r1
        bic #177760, r1
        jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        cmp r0, #15.
        jhi g_bad
        mov r0, r1
1$:     ash #4, r1              ; TCOL
        mov g_n, r0
        asl r0
        bis scrtab(r0), r1
        mov r1, @#GPU_DCTL
        jmp end_stmt
scrtab: .word GPU_TXT, GPU_BMP!GPU_TXT!GPU_TRN, GPU_BMP

s_page: jsr pc, expr_int
        cmp r0, #3
        jhi g_bad
        mov r0, r1
        mul #240., r1
        mov r1, g_dy
        jsr pc, g_clip
        jsr pc, skip_sp
        cmp r0, #',
        bne 1$
        inc r5
        jsr pc, expr_int
        cmp r0, #3
        jhi g_bad
        mov r0, r1
        mul #240., r1
        mov #GC_SHOW, @#GPU_CMD
        clr @#GPU_CMD
        mov r1, @#GPU_CMD
1$:     jmp end_stmt

s_palette:
        mov #4, r1
        jsr pc, gargs
        cmp g_a, #255.
        jhi g_bad
        clr r1
        mov #g_a+2, r2
        mov #3, r3
1$:     mov (r2)+, r0
        cmp r0, #255.
        jhi g_bad
        ash #-3, r0
        ash #5, r1
        bis r0, r1
        sob r3, 1$
        mov g_a, @#GPU_PALIDX
        mov r1, @#GPU_PALDAT
        jmp end_stmt

s_gcolor:
        jsr pc, expr_int
        cmp r0, #255.
        jhi g_bad
        mov r0, g_pen
        jmp end_stmt

s_gcls: clr r1
        jsr pc, g_more
        beq 1$
        jsr pc, expr_int
        cmp r0, #255.
        jhi g_bad
        mov r0, r1
1$:     mov #GC_FILL, @#GPU_CMD
        clr @#GPU_CMD
        mov g_dy, @#GPU_CMD
        mov #320., @#GPU_CMD
        mov #240., @#GPU_CMD
        mov r1, @#GPU_CMD
        jmp end_stmt

s_pset: mov #2, r1
        jsr pc, gargs
        jsr pc, gcol
        mov #GC_PSET, @#GPU_CMD
        mov g_a, @#GPU_CMD
        mov g_a+2, r1
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov r0, @#GPU_CMD
        jmp end_stmt

s_line: mov #4, r1
        jsr pc, gargs
        jsr pc, gcol
        mov #GC_LINE, @#GPU_CMD
        mov g_a, @#GPU_CMD
        mov g_a+2, r1
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov g_a+4, @#GPU_CMD
        mov g_a+6, r1
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov r0, @#GPU_CMD
        jmp end_stmt

s_box:  mov #4, r1
        jsr pc, gargs
        jsr pc, gcol
        mov #GC_FILL, @#GPU_CMD
        mov g_a, @#GPU_CMD
        mov g_a+2, r1
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov g_a+4, @#GPU_CMD
        mov g_a+6, @#GPU_CMD
        mov r0, @#GPU_CMD
        jmp end_stmt

; CIRCLE: the midpoint algorithm, eight points a step, each a PSET
s_circle:
        mov #3, r1
        jsr pc, gargs
        jsr pc, gcol
        mov r0, g_pc
        mov g_a, g_x0
        mov g_a+2, g_y0
        add g_dy, g_y0
        mov g_a+4, r1           ; xx = r
        jlt g_bad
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
3$:     jmp end_stmt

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

s_blit: mov #6, r1
        jsr pc, gargs
        jsr pc, g_more          ; (it leaves the next character in R0)
        bne 2$
        clr r0                  ; no f
        br  1$
2$:     jsr pc, comma
        jsr pc, expr_int
        cmp r0, #7
        jhi g_bad
1$:     swab r0
        bis #GC_BLIT, r0
        mov r0, @#GPU_CMD
        mov g_a, @#GPU_CMD
        mov g_a+2, @#GPU_CMD
        mov g_a+4, @#GPU_CMD
        mov g_a+6, r1
        add g_dy, r1
        mov r1, @#GPU_CMD
        mov g_a+10, @#GPU_CMD
        mov g_a+12, @#GPU_CMD
        jmp end_stmt

s_clip: jsr pc, g_more
        bne 1$
        clr g_cx0               ; CLIP alone: the whole page
        clr g_cy0
        mov #319., g_cx1
        mov #239., g_cy1
        br  2$
1$:     mov #4, r1
        jsr pc, gargs
        cmp g_a, #319.
        jhi g_bad
        cmp g_a+4, #319.
        jhi g_bad
        cmp g_a+2, #239.
        jhi g_bad
        cmp g_a+6, #239.
        jhi g_bad
        mov g_a, g_cx0
        mov g_a+2, g_cy0
        mov g_a+4, g_cx1
        mov g_a+6, g_cy1
2$:     jsr pc, g_clip
        jmp end_stmt

s_show: mov #2, r1
        jsr pc, gargs
        mov #GC_SHOW, @#GPU_CMD
        mov g_a, @#GPU_CMD
        mov g_a+2, @#GPU_CMD
        jmp end_stmt

s_vsync:
        mov #GC_WVBL, @#GPU_CMD
        jsr pc, g_fence
        jmp end_stmt

; GLOAD "name", x, y, w: the file's bytes, rows of w, each a WRITE
s_gload:
        jsr pc, st_arg
        jsr pc, comma
        mov #3, r1
        jsr pc, gargs
        mov g_a+4, r0
        jle g_bad
        cmp r0, #2048.
        jgt g_bad
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        jmp e_file
1$:     mov r1, st_slot
        mov hdbuf+20., st_len
        mov hdbuf+22., g_sum
        jsr pc, st_ropen
        jsr pc, g_clipall
        mov st_len, r1          ; rows: length / w (1024 at most)
        clr r0
        div g_a+4, r0
        bvs 2$
        cmp r0, #1024.
        blos 3$
2$:     mov #1024., r0
3$:     mov r0, g_n             ; rows left
        mov g_a+2, g_py         ; the row's y
4$:     tst g_n
        beq 7$
        mov #GC_WRITE, @#GPU_CMD
        mov g_a, @#GPU_CMD
        mov g_py, @#GPU_CMD
        mov g_a+4, @#GPU_CMD
        mov #1, @#GPU_CMD
        mov g_a+4, g_px         ; pixels left in the row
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
7$:     jsr pc, g_clip
        jsr pc, st_rclose
        cmp st_sum, g_sum
        beq 8$
        jmp e_badfile
8$:     jmp end_stmt

; PLOAD "name": the first colour (a byte), then r, g, b of each (0-255)
s_pload:
        jsr pc, st_arg
        jsr pc, st_ready
        jsr pc, st_find
        bcc 1$
        jmp e_file
1$:     mov r1, st_slot
        mov hdbuf+20., st_len
        mov hdbuf+22., g_sum
        jsr pc, st_ropen
        jsr pc, st_getc         ; the first colour
        bcs 9$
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
        beq 10$
9$:     jmp e_badfile
10$:    jmp end_stmt

; TILEMAP mx, my, sx, sy, dx, dy, w, h [, ox, oy [, t]]
s_tilemap:
        mov #8., r1
        jsr pc, gargs
        clr g_a+16.             ; ox, oy
        clr g_a+18.
        mov #GC_TILEMAP, g_n    ; (the command word: 8 x 8)
        jsr pc, g_opt
        bcs 3$
        mov r0, g_a+16.
        jsr pc, g_opt
        bcs 3$
        mov r0, g_a+18.
        jsr pc, g_opt
        bcs 3$
        cmp r0, #8.
        beq 3$
        cmp r0, #16.
        jne g_bad
        bis #400, g_n           ; 16 x 16
3$:     mov g_n, @#GPU_CMD
        mov #g_a, r1
        mov #4, r2
4$:     mov (r1)+, @#GPU_CMD    ; the map, the sheet
        sob r2, 4$
        mov (r1)+, @#GPU_CMD    ; the destination, on the page
        mov (r1)+, r0
        add g_dy, r0
        mov r0, @#GPU_CMD
        mov #4, r2
5$:     mov (r1)+, @#GPU_CMD    ; its size, the scroll
        sob r2, 5$
        jmp end_stmt

; TPUT x, y, n: a WRITE of the entry's two bytes, anywhere in the VRAM
s_tput: mov #3, r1
        jsr pc, gargs
        cmp g_a, #2046.
        jhi g_bad
        cmp g_a+2, #1023.
        jhi g_bad
        jsr pc, g_clipall
        mov #GC_WRITE, @#GPU_CMD
        mov g_a, @#GPU_CMD
        mov g_a+2, @#GPU_CMD
        mov #2, @#GPU_CMD
        mov #1, @#GPU_CMD
        mov g_a+4, @#GPU_CMD
        jsr pc, g_clip
        jmp end_stmt

; A data file named as the statement's string, open to write (st_putc)
g_wfile:
        jsr pc, st_ready
        jsr pc, st_create
        mov #1, st_wtype        ; data
        clr st_aux1
        clr st_aux2
        jmp st_wopen

; GSAVE "name", x, y, w, h: the rectangle, row by row, through g_buf (DMAOUT)
s_gsave:
        jsr pc, st_arg
        jsr pc, comma
        mov #4, r1
        jsr pc, gargs
        mov g_a+4, r0           ; 1 <= w, x + w <= 2048
        jle g_bad
        add g_a, r0
        cmp r0, #2048.
        jhi g_bad
        mov g_a+6, r0           ; the same for h
        jle g_bad
        add g_a+2, r0
        cmp r0, #1024.
        jhi g_bad
        mov g_a+4, r0           ; w x h: one file
        mul g_a+6, r0           ; (R0:R1)
        tst r0
        jne g_toolong
        cmp r1, #TXT_MAX
        jhi g_toolong
        jsr pc, g_wfile
        mov g_a+2, g_py         ; the row
        mov g_a+6, g_n          ; rows left
1$:     clr g_px                ; the row's part done
2$:     mov g_a+4, r0           ; a piece of up to 256 pixels
        sub g_px, r0
        cmp r0, #256.
        blos 3$
        mov #256., r0
3$:     mov r0, g_pc
        mov #GC_DMAOUT, @#GPU_CMD
        mov #g_buf, @#GPU_CMD   ; (low RAM: physical = virtual)
        clr @#GPU_CMD
        mov g_a, r0
        add g_px, r0
        mov r0, @#GPU_CMD
        mov g_py, @#GPU_CMD
        mov g_pc, @#GPU_CMD
        mov #1, @#GPU_CMD
        jsr pc, g_fence
        mov #g_buf, r1
        mov g_pc, r2
4$:     movb (r1)+, r0
        jsr pc, st_putc
        sob r2, 4$
        add g_pc, g_px
        cmp g_px, g_a+4
        blo 2$
        inc g_py
        dec g_n
        bne 1$
        jsr pc, st_wclose
        jmp end_stmt
g_toolong:
        jmp e_long

; PSAVE "name" [, f, n]: the first colour, then r, g, b (0-255) of each
s_psave:
        jsr pc, st_arg
        clr g_a                 ; f
        mov #256., g_a+2        ; n
        jsr pc, g_opt
        bcs 1$
        mov r0, g_a
        jsr pc, comma
        jsr pc, expr_int
        mov r0, g_a+2
1$:     cmp g_a, #255.
        jhi g_bad
        mov g_a+2, r0
        jle g_bad
        add g_a, r0
        cmp r0, #256.
        jhi g_bad
        jsr pc, g_wfile
        mov g_a, r0
        jsr pc, st_putc
        mov g_a, @#GPU_PALIDX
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
        dec g_a+2
        bne 2$
        jsr pc, st_wclose
        jmp end_stmt

; PAINT x, y [, c [, b]]: a fill by runs. Each row is read from the page (a
; DMAOUT of the CLIP's width to g_row, which keeps the last row read) and each
; run filled (FILL, and in g_row); the seeds to look at, in the BASIC's free
; memory (from aryend up). The GPU does its commands in order, so a row read
; after a FILL sees it.
s_paint:
        mov #2, r1
        jsr pc, gargs
        jsr pc, gcol
        mov r0, pt_c
        clr pt_mode             ; 0: the area of the seed's colour
        jsr pc, g_opt
        bcs 1$
        cmp r0, #255.
        jhi g_bad
        mov r0, pt_b
        inc pt_mode             ; 1: up to the border colour
1$:     mov g_a, r1             ; the seed, inside CLIP (otherwise nothing)
        mov g_a+2, r3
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
2$:     mov aryend, r0          ; the seeds' stack
        inc r0
        bic #1, r0
        mov r0, pt_base
        mov r0, pt_sp
        mov frestr, r0
        sub #20., r0
        mov r0, pt_lim
        mov r1, pt_x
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
9$:     jmp end_stmt

; Row R0 into g_row (if it is not there): a DMAOUT of CLIP's width (keeps R1-R4)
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
1$:     jmp e_mem

; PIXEL(x, y): a DMAOUT of one byte to g_pixb (low RAM: physical = virtual)
f_pixel:
        inc r5
        jsr pc, lparen
        jsr pc, expr_int
        cmp r0, #319.
        jhi g_bad
        mov r0, -(sp)
        jsr pc, comma
        jsr pc, expr_int
        cmp r0, #239.
        jhi g_bad
        add g_dy, r0
        mov r0, -(sp)
        jsr pc, rparen
        mov #GC_DMAOUT, @#GPU_CMD
        mov #g_pixb, @#GPU_CMD
        clr @#GPU_CMD
        mov 2(sp), @#GPU_CMD
        mov (sp), @#GPU_CMD
        mov #1, @#GPU_CMD
        mov #1, @#GPU_CMD
        cmp (sp)+, (sp)+
        jsr pc, g_fence
        movb g_pixb, r0
        bic #177400, r0
        rts pc

; ------------------------------------------------------------------ data
g_pen:  .word 15.
g_dy:   .word 0                 ; the drawing page's y in the VRAM
g_cx0:  .word 0                 ; CLIP, on the page
g_cy0:  .word 0
g_cx1:  .word 319.
g_cy1:  .word 239.
g_fen:  .word 0                 ; the last FENCE's label
g_n:    .word 0
g_p:    .word 0
g_a:    .blkw 10.               ; the statement's integers
g_x0:   .word 0                 ; CIRCLE
g_y0:   .word 0
g_ca:   .word 0
g_cb:   .word 0
g_px:   .word 0
g_py:   .word 0
g_pc:   .word 0
g_sum:  .word 0                 ; GLOAD: the file's sum
g_pixb: .word 0                 ; PIXEL: the byte
g_buf:  .blkb 256.              ; GSAVE: a piece of a row
g_row:  .blkb 320.              ; PAINT: the row read (by x)
pt_c:   .word 0                 ; PAINT: the colour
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

; Without a GPU: ?NOT AVAILABLE
g_init:
g_reclip:
        rts pc
s_screen:
s_page:
s_palette:
s_gcolor:
s_gcls:
s_pset:
s_line:
s_box:
s_circle:
s_blit:
s_clip:
s_show:
s_vsync:
s_gload:
s_pload:
s_tilemap:
s_tput:
s_gsave:
s_psave:
s_paint:
f_pixel:
        jmp e_unavail

        .endc

; bgfx.s - The BASIC's graphics statements (docs/basic.md section 8)
;
; libsys's gfx.s draws (docs/libsys.md); here are the statements' arguments.
; Only where the SoC has a GPU (GPU_CMD in updp11_soc.mac: the Tang Nano 20K);
; elsewhere each statement gives ?NOT AVAILABLE.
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
;   CIRCLE x, y, r [, c]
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
        .globl  aryend, bg_init, bg_reset, comma, end_stmt, expr_int, e_file, e_unavail, e_value
        .globl  frestr, f_pixel, g_more, lparen, rparen, skip_sp, st_arg
        .globl  s_blit, s_box, s_circle, s_clip, s_gcls, s_gcolor, s_gload, s_gsave
        .globl  s_line, s_page, s_paint, s_palette, s_pload, s_psave, s_pset
        .globl  s_screen, s_show, s_tilemap, s_tput, s_vsync
        .globl  g_init, g_screen, g_page, g_clip, g_unclip, g_palette, g_cls, g_pset
        .globl  g_line, g_box, g_circle, g_blit, g_tilemap, g_tput, g_show, g_vsync
        .globl  g_pixel, g_load, g_pload, g_save, g_psave, g_paint
        .text

; Z = 1 if nothing more follows in the statement
g_more: jsr pc, skip_sp
        beq 1$
        cmp r0, #':
        beq 1$
        cmp r0, #T_ELSE
1$:     rts pc

        .if df GPU_CMD

; The drawing state at start: libsys's (page 0, its clip), colour 15
bg_init:
        mov #15., g_pen
        jmp g_init

; Back from an executable (storage.s): text only, page 0 and its clip (GCOLOR kept)
bg_reset:
        jsr pc, g_init
        clr r0
        mov #-1, r1
        jmp g_screen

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

; An optional ", colour" -> R0 (GCOLOR's if there is none)
gcol:   jsr pc, g_opt
        bcc 1$
        mov g_pen, r0
1$:     rts pc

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

; An optional ", integer" -> R1 (-1 if there is none); R0 kept
g_opt1: mov r0, -(sp)
        jsr pc, g_opt
        bcc 1$
        mov #-1, r0
1$:     mov r0, r1
        mov (sp)+, r0
        rts pc

; ------------------------------------------------------------- statements
s_screen:
        jsr pc, expr_int
        jsr pc, g_opt1          ; t (-1: COLOR's)
        jsr pc, g_screen
        jmp end_stmt

s_page: jsr pc, expr_int
        jsr pc, g_opt1          ; v (-1: as it is)
        jsr pc, g_page
        jmp end_stmt

s_palette:
        mov #4, r1
        jsr pc, gargs
        mov g_a, r0
        mov g_a+2, r1
        mov g_a+4, r2
        mov g_a+6, r3
        jsr pc, g_palette
        jmp end_stmt

s_gcolor:
        jsr pc, expr_int
        cmp r0, #255.
        bhi 1$
        mov r0, g_pen
        jmp end_stmt
1$:     jmp e_value

s_gcls: jsr pc, g_more
        bne 1$
        clr r0
        br  2$
1$:     jsr pc, expr_int
2$:     jsr pc, g_cls
        jmp end_stmt

s_pset: mov #2, r1
        jsr pc, gargs
        jsr pc, gcol
        mov r0, r2
        mov g_a, r0
        mov g_a+2, r1
        jsr pc, g_pset
        jmp end_stmt

s_line: mov #4, r1
        jsr pc, gargs
        jsr pc, gcol
        mov r0, g_a+8.
        mov #g_a, r0
        jsr pc, g_line
        jmp end_stmt

s_box:  mov #4, r1
        jsr pc, gargs
        jsr pc, gcol
        mov r0, g_a+8.
        mov #g_a, r0
        jsr pc, g_box
        jmp end_stmt

s_circle:
        mov #3, r1
        jsr pc, gargs
        jsr pc, gcol
        mov r0, r3
        mov g_a, r0
        mov g_a+2, r1
        mov g_a+4, r2
        jsr pc, g_circle
        jmp end_stmt

s_blit: mov #6, r1
        jsr pc, gargs
        jsr pc, g_more          ; (it leaves the next character in R0)
        bne 2$
        clr r0                  ; no f
        br  1$
2$:     jsr pc, comma
        jsr pc, expr_int
1$:     mov r0, g_a+12.
        mov #g_a, r0
        jsr pc, g_blit
        jmp end_stmt

s_clip: jsr pc, g_more
        bne 1$
        jsr pc, g_unclip        ; CLIP alone: the whole page
        br  2$
1$:     mov #4, r1
        jsr pc, gargs
        mov g_a, r0
        mov g_a+2, r1
        mov g_a+4, r2
        mov g_a+6, r3
        jsr pc, g_clip
2$:     jmp end_stmt

s_show: mov #2, r1
        jsr pc, gargs
        mov g_a, r0
        mov g_a+2, r1
        jsr pc, g_show
        jmp end_stmt

s_vsync:
        jsr pc, g_vsync         ; (C = 1: Esc; the statement ends all the same)
        jmp end_stmt

; GLOAD "name", x, y, w
s_gload:
        jsr pc, st_arg
        jsr pc, comma
        mov #3, r1
        jsr pc, gargs
        mov #g_a, r0
        jsr pc, g_load
        bcs g_nofile
        jmp end_stmt
g_nofile:
        jmp e_file

; PLOAD "name"
s_pload:
        jsr pc, st_arg
        jsr pc, g_pload
        bcs g_nofile
        jmp end_stmt

; TILEMAP mx, my, sx, sy, dx, dy, w, h [, ox, oy [, t]]
s_tilemap:
        mov #8., r1
        jsr pc, gargs
        clr g_a+16.             ; ox, oy
        clr g_a+18.
        mov #8., g_a+20.        ; t
        jsr pc, g_opt
        bcs 3$
        mov r0, g_a+16.
        jsr pc, g_opt
        bcs 3$
        mov r0, g_a+18.
        jsr pc, g_opt
        bcs 3$
        mov r0, g_a+20.
3$:     mov #g_a, r0
        jsr pc, g_tilemap
        jmp end_stmt

; TPUT x, y, n
s_tput: mov #3, r1
        jsr pc, gargs
        mov g_a, r0
        mov g_a+2, r1
        mov g_a+4, r2
        jsr pc, g_tput
        jmp end_stmt

; GSAVE "name", x, y, w, h
s_gsave:
        jsr pc, st_arg
        jsr pc, comma
        mov #4, r1
        jsr pc, gargs
        mov #g_a, r0
        jsr pc, g_save
        jmp end_stmt

; PSAVE "name" [, f, n]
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
1$:     mov g_a, r0
        mov g_a+2, r1
        jsr pc, g_psave
        jmp end_stmt

; PAINT x, y [, c [, b]]: the seeds go in the BASIC's free memory (from aryend up)
s_paint:
        mov #2, r1
        jsr pc, gargs
        jsr pc, gcol
        mov r0, g_a+4
        mov #-1, g_a+6          ; no b: the area of the colour at (x, y)
        jsr pc, g_opt
        bcs 1$
        mov r0, g_a+6
1$:     mov #g_a, r0
        mov aryend, r1
        mov frestr, r2
        sub #20., r2
        jsr pc, g_paint
        jmp end_stmt

; PIXEL(x, y)
f_pixel:
        inc r5
        jsr pc, lparen
        jsr pc, expr_int
        mov r0, -(sp)
        jsr pc, comma
        jsr pc, expr_int
        mov r0, -(sp)
        jsr pc, rparen
        mov (sp)+, r1
        mov (sp)+, r0
        jmp g_pixel

; ------------------------------------------------------------------ data
g_pen:  .word 15.               ; GCOLOR
g_n:    .word 0
g_p:    .word 0
g_a:    .blkw 11.               ; the statement's integers (a libsys block)

        .iff

; Without a GPU: ?NOT AVAILABLE
bg_init:
bg_reset:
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

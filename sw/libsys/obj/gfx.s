; gfx.s - libsys: the object of gfx (its code is ../gfx.s, which absolute
; programs can also .include as text); the .globl are its interface

        .include "updp11_soc.mac"
        .include "libsys.mac"
        .globl  g_init, g_screen, g_page, g_clip, g_unclip, g_reclip, g_clipall
        .globl  g_fence, g_palette, g_cls, g_pset, g_line, g_box, g_circle, g_blit
        .globl  g_tilemap, g_tput, g_show, g_vsync, g_pixel, g_load, g_pload
        .globl  g_save, g_psave, g_paint
        .globl  sys_err, color, kb_break, hdbuf, st_aux1, st_aux2, st_create
        .globl  st_find, st_getc, st_len, st_lenh, st_setlen, st_putc, st_rclose, st_ready, st_ropen
        .globl  st_slot, st_sum, st_wclose, st_wopen, st_wtype
        .text
        .include "../gfx.s"

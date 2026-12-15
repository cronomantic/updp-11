# uPDP-11 — libsys: the system library

*[Español](es/libsys.md)*

*Step 4b of the toolchain ([toolchain.md](toolchain.md) §7, §8). The reference of the
entries of [sw/libsys/](../sw/libsys/): their registers and their errors.*

libsys is the firmware's code as a library: the drivers of the micro (console, keyboard,
files, extra memory, sound, graphics, samples), which any program links (only the modules it
uses) and which the BASIC itself uses: a single copy of each driver. Step 4a split the
firmware along its files; in step 4b the drivers that were still inside the BASIC's
statements (`play.s`, `xmem.s`, `gfx.s`, `sample.s`) came out to libsys, and no libsys
module jumps into the BASIC any more: the BASIC's side of them is `bplay.s`, `bxmem.s`,
`bgfx.s` and `bsample.s`, which only read the statements' arguments.

## 1. Conventions

**Registers.** Arguments in `R0`–`R3`, results in `R0` (and `R1`); every other register is
kept, and so are the argument registers that do not carry a result unless the entry says
otherwise. An entry with more than four arguments takes in `R0` the address of an
**argument block** (consecutive words, in the order given). `R5` is never touched (the
BASIC keeps its text pointer there). C = 1 means "no" where the entry says so (not found,
end of file, Esc pressed while waiting); it is never an error.

**Errors: a vector.** A libsys entry that fails does not return: it jumps through the
vector `sys_err` (a word) with the error's code in `R0` (before step 4b, the firmware's
drivers jumped to the BASIC's errors). The program puts its handler there before using libsys; the
handler must not return to libsys: it resets SP, deselects the SPI (`clr SPI0_CSR`) and
carries on in a place of its own.

- The BASIC: `sys_err` = its `error`, as it is: the codes are the numbers of its messages.
- The 6502 converter's support: its own handler (`dk_err` in `disk.s`).
- C (cc11, step 6d): libsys's entries are C functions (`<libsys.h>`) that call them inside a
  `setjmp`; the handler (`__syserr`, `sw/cc11/libc/sys.s`) does `longjmp` there, and the
  function returns −1 with `errno` the code ([cc11.md](cc11.md) §5).

| Code | `ER_` name | BASIC message | Raised by |
|---|---|---|---|
| 2 | `ER_MEM` | OUT OF MEMORY | no room: the samples' strip, PAINT's scratch, the RAM disk under the big arrays |
| 7 | `ER_VALUE` | ILLEGAL QUANTITY | an argument out of range (a note, a voice, a rectangle...) |
| 13 | `ER_LONG` | STRING TOO LONG | (no longer raised by the files: a file goes on into the next slots) |
| 16 | `ER_NAME` | NAME TOO LONG | a bad file name (before step 4b, ILLEGAL QUANTITY) |
| 17 | `ER_BUS` | BUS ERROR | DEEK of an odd address in a bank |
| 20 | `ER_DEVICE` | DEVICE ERROR | no card, or it does not answer |
| 21 | `ER_FULL` | DISK FULL | no free slot or block |
| 15 | `ER_UNAVAIL` | NOT AVAILABLE | an executable that needs what the machine lacks (`exec`) |
| 22 | `ER_BADFILE` | BAD FILE | a file whose sum does not match (GLOAD, PLOAD, SLOAD, `exec`), or not an executable |

They go in `libsys.mac`. "File not found" is not an error of libsys: `st_find` (and
`g_load`, `g_pload`, `sm_load`) return C = 1 and the caller decides.

**Interrupts.** libsys owns the vectors of the devices it drives: the keyboard (`kb_isr`)
and the VGA's frame interrupt (the music queue). Its `..._init` entries put them; the EMT
vector is the program's (the BASIC puts `emt_isr`).

## 2. The modules

Names in `code` are entries (`jsr pc, name`); "→" is what comes back.

### console (`screen.s`, `editor.s`) — as today

| Entry | In | Out |
|---|---|---|
| `p_init` | | the screen cleared, the cursor at the top |
| `p_putc` | R0 character (00–0F commands, docs/firmware.md) | |
| `puts` | R0 zero-terminated string | |
| `edline` | R0 buffer (81 bytes) | edits until Enter → R0 length |
| `crow`, `ccol`, `color`, `outhook` | (variables) the cursor, the colour, an output hook | |

### keyboard (`keyboard.s`, `keymaps.s`) — as today

| Entry | In | Out |
|---|---|---|
| `k_init` | | the buffer empty; the program puts `kb_isr` on the keyboard's vector |
| `k_getc` | | waits for a key → R0 (with the cursor) |
| `k_key` | | → R0 a key, or C = 1 if there is none |
| `kb_break`, `kb_layout` | (variables) Esc/Ctrl+C seen; 0 Spanish, 1 US | |
| `kb_hook` | (variable) a routine called by the interrupt with each key, or 0: R0 its code (set 2), to be kept, as R2–R5; `kb_prefix` bit 0 E0, bit 1 released; `kb_mod` Shift, Ctrl, AltGr | |
| `kb_head`, `kb_tail` | (variables) the buffer's next character to read, and to write | |

### files (`stcore.s`) — as today, the errors through `sys_err`

The flash, the SD card and the RAM disk, in the slots of docs/basic.md §7: `st_ready`,
`st_find` (C = 1 not found; R1 the slot), `st_create`, `st_kill` (R1 the slot `st_find`
gave), `st_setlen` (`st_len` and `st_lenh`, the length's two words, from the header in
`hdbuf`: before `st_ropen`), `st_ropen`, `st_getc` (C = 1 end; the position in `st_pos` and
`st_posh`),
`st_rclose`, `st_wopen`, `st_putc` (also an output hook: keeps every register),
`st_wclose`, `st_sname`, `st_used`, `st_span` (R0 the slots of the file whose header is in
`hdbuf`), `st_next` (R1 the slot after slot R1: past all of a file's slots; for walking the
slots), the RAM disk's `rd_*`. A file longer than a slot goes on into the next ones
(docs/basic.md §7): a writer that reaches a used slot, or the device's end, gets `ER_FULL`.
Where they jumped to `e_device`, `e_full`, `e_value` before, they raise `ER_DEVICE`,
`ER_FULL`, `ER_NAME`.

### extra memory (`xmem.s`; from xmem.s and stcore.s)

| Entry | In | Out |
|---|---|---|
| `xm_init` | | the mapping on (pages 0–6 on their frames; a program that `exec` started keeps the frames it was given), no bank, the RAM disk checked; page 5's frame kept for `xm_off` |
| `xm_bank` | R0 bank (−1: none, the CPU's own memory) | `ER_VALUE` past the last one |
| `xm_peek`, `xm_deek` | R0 address | → R0 byte / word of the bank (`ER_BUS` odd address) |
| `xm_poke`, `xm_doke` | R0 address, R1 value | |
| `xm_win`, `xm_off` | R0 frame / | that frame on page 5; page 5 back on its own frame (the one `xm_init` saw) |
| `xm_free` | | → R0 the free 512-byte blocks under the big arrays |
| `bank`, `rd_top` | (variables) the bank chosen; the first block above the RAM disk | |

The banks go from 0 to `XM_LAST` (`libsys.mac`: 127 with the 23-bit mapping of the
Tang Nano 9K, 95 on the 20K).

DIM BANK (the arrays in the extra memory) stays in the BASIC: arrays are its own; it uses
`xm_win`, `xm_free` and the RAM disk's top.

### sound (`sound.s`; from play.s and SOUND)

| Entry | In | Out |
|---|---|---|
| `snd_init` | | the music queue empty; the frame interrupt on |
| `snd_stop` | | silence, the queue empty |
| `snd_tone` | R0 frequency in Hz (0: off), R1 volume 0–15, R2 frames (1/60 s; 0: it keeps sounding) | waits the frames and silences → C = 1 if Esc cut it short; the music stops; `ER_VALUE` out of range |
| `snd_play` | R0 MML string, R1 its length | queued (MML of PLAY, docs/basic.md); waits if the queue is full, and with MF until the end → C = 1 if Esc was pressed; `ER_VALUE` on bad MML |
| `snd_left` | | → R0 queue entries left (0: nothing sounds) |

The MML interpreter goes to libsys (a C program gets PLAY too); its state (octave, length,
tempo, volume, articulation, mode) lasts from one call to the next, as in the BASIC.

### graphics (`gfx.s`; from gfx.s) — only where there is a GPU

The state: the drawing page (its rows offset), the clip rectangle on it. Colours 0–255;
`ER_VALUE` for any argument out of range. Where there is no GPU, only `g_init` and
`g_reclip` are there (they do nothing).

| Entry | In | Out |
|---|---|---|
| `g_init` | | page 0 drawn, clip to it |
| `g_screen` | R0 mode 0–2, R1 text background 0–15 (−1: COLOR's) | |
| `g_page` | R0 drawing page 0–3, R1 visible page (−1: as it is) | |
| `g_clip` | R0 x0, R1 y0, R2 x1, R3 y1 (on the page) | `g_unclip`: the whole page |
| `g_reclip`, `g_clipall` | | the clip to the GPU again (after an error half way through a load); the clip to the whole VRAM |
| `g_palette` | R0 colour, R1 red, R2 green, R3 blue (0–255) | |
| `g_cls` | R0 colour | the page (inside the clip) |
| `g_pset` | R0 x, R1 y, R2 colour | |
| `g_line` | R0 → {x1, y1, x2, y2, colour} | |
| `g_box` | R0 → {x, y, w, h, colour} | filled |
| `g_circle` | R0 x, R1 y, R2 r, R3 colour | Esc stops it |
| `g_blit` | R0 → {sx, sy, dx, dy, w, h, flags} | |
| `g_tilemap` | R0 → {mx, my, sx, sy, dx, dy, w, h, ox, oy, t} | t 8 or 16 |
| `g_tput` | R0 x, R1 y (VRAM), R2 entry | |
| `g_paint` | R0 → {x, y, colour, border (−1: the area's colour)}, R1 scratch start, R2 scratch end | `ER_MEM` if the scratch runs out; Esc stops it |
| `g_pixel` | R0 x, R1 y | → R0 the colour |
| `g_show` | R0 x, R1 y (VRAM) | |
| `g_vsync` | | waits for the next frame with the drawing done → C = 1 if Esc |
| `g_fence` | | waits for the drawing done → C = 1 if Esc |
| `g_load` | R0 → {x, y, w}; the file named `stname` | its bytes to the VRAM in rows of w → C = 1 if there is no such file; `ER_BADFILE` |
| `g_save` | R0 → {x, y, w, h} (VRAM); the file named `stname` | a data file with that rectangle (longer than a slot: the next ones too) |
| `g_pload` | the file named `stname` | the palette from it → C = 1 if there is no such file; `ER_BADFILE` |
| `g_psave` | R0 first colour, R1 how many; the file named `stname` | a data file with them |

The BASIC keeps GCOLOR (the colour when a statement gives none) and the parsing; PAINT's
scratch is its free memory, as before. The files of GLOAD/GSAVE/PLOAD/PSAVE: the caller names
them (`st_sname`, or the BASIC's `st_arg`), and libsys finds or creates them itself, so that
`g_save` and `g_psave` check their arguments before the file is touched (`st_create` already
deletes the old file on the RAM disk, `st_wopen` erases it on the flash).

### samples (`samples.s`; from sample.s) — only where there is the audio device

Eight voices (0–7), sixteen samples (0–15); `ER_VALUE` for any argument out of range. Where
there is no audio device, only `sm_new` and `sm_stop` are there (they do nothing).

| Entry | In | Out |
|---|---|---|
| `sm_new` | | the table empty, the voices stopped |
| `sm_load` | R0 sample, R1 rate in Hz; the file named `stname` | into the VRAM's strip (reusing its place if it fits) → C = 1 if there is no such file; `ER_MEM`, `ER_BADFILE` |
| `sm_play` | R0 → {voice, sample, volume 0–15, pan −7–7, loop} | also `ER_VALUE` for a sample not loaded |
| `sm_stop` | R0 voice (−1: all) | |
| `sm_vol` | R0 voice, R1 volume 0–15, R2 pan −7–7 | |
| `sm_rate` | R0 voice, R1 Hz | |
| `sm_busy` | R0 voice | → R0 1 while it plays |

### programs (`exec.s`, `sys.s`) — the loader, [loader.md](loader.md)

| Entry | In | Out |
|---|---|---|
| `exec` | the executable named `stname` | runs it in seven frames of its own; when it exits → C = 0, R0 its exit code; C = 1 if there is no such file; `ER_BADFILE`, `ER_UNAVAIL`, `ER_MEM` |
| `exit` | R0 the exit code | back to the program that ran this one (without one, the ROM boots the BASIC) |
| `sys_blk` | | → C = 0 if this program's system block (000500) is valid: it was started by `exec` |

`xm_init` and `k_init` read the system block: a program started by `exec` keeps the mapping
it was given, its `rd_top` is the bottom of its frames, and the keyboard layout is its
caller's.

### EMT services (`emt.s`) — as today

The console through `EMT n` (docs/firmware.md §5), for machine code called with SYS.

## 3. What stays in the BASIC

The parsing of every statement and function, its error messages, its variables and arrays
(DIM BANK), GCOLOR, the MML state's reset on NEW... The statements become: evaluate the
arguments, check what is the BASIC's own (types, a file not found), call libsys.

## 4. Decisions

1. The names: kept as they are for what exists (`p_putc`, `k_getc`, `st_*`, `rd_*`); the
   new modules with a prefix each (`xm_`, `snd_`, `g_`, `sm_`).
2. `ER_NAME` for a bad file name: the BASIC says NAME TOO LONG (before, ILLEGAL QUANTITY).
3. Argument blocks where an entry takes more than four arguments (`g_line`, `g_box`,
   `g_blit`, `g_tilemap`, `g_paint`, `sm_play`).
4. Esc while waiting (the queue full, VSYNC, a FENCE, a tone): C = 1 back to the caller.

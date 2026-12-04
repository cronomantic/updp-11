# uPDP-11 — Xyloni firmware

*[Español](es/firmware.md)*

The Xyloni micro (phase 9, [plan.md](plan.md)) boots on its own: the ROM copies the firmware
from the configuration flash to RAM and runs it ([soc.md](soc.md) §8.9). The firmware is
the **BASIC** ([basic.md](basic.md)) linked with the modules of **libsys** it uses: the
**console** on the screen and keyboard, the files, the extra memory, the sound, the graphics,
the samples and the EMT services ([libsys.md](libsys.md)). All in assembler:

| | |
|---|---|
| [sw/libsys/](../sw/libsys/) | the error vector (`sys.s`), the console (`screen.s`, `editor.s`), the keyboard (`keyboard.s`, `keymaps.s`), the files of the flash, the SD card and the RAM disk (`stcore.s`), the extra memory (`xmem.s`), the sound and the MML of PLAY (`sound.s`), the GPU's graphics (`gfx.s`), the samples (`samples.s`), the loader of executables (`exec.s`, [loader.md](loader.md)), the EMT services (`emt.s`); each module's object is `obj/<module>.s` (its `.globl` are its interface), and the code itself can also be `.include`d by an absolute program, as the 6502 converter's support does |
| [sw/basic/](../sw/basic/) | the BASIC: its start (`start.s`, which puts its `error` on libsys's vector `sys_err`), the interpreter (`basic.s`, `bexpr.s`, `bvar.s`, `bio.s`), its statements of files, sound, extra memory, graphics and samples (`storage.s`, `bplay.s`, `bxmem.s`, `bgfx.s`, `bsample.s`: their arguments; libsys does the work), and its buffers, last (`tail.s`) |

The BASIC is an **executable** ([toolchain.md](toolchain.md) §5):
[tools/firmware.py](../tools/firmware.py) assembles each source into an object (`as11 -o`)
with the board's symbols, libsys into `libsys.a` (`ar11`), and links them all at `001000`
into `basic.px` (`ld11`); the objects, listings, map and `basic.px` go to
`build/<board>/basic/`. The **boot image** is that executable in the ROM's format
(`px_words`: its resident segment, with the bss as zeros, and its sum checked). The ROM does
not set SP: `start.s` puts it at `160000`, as the executable says. To put it on the board:

```
python tools/flash.py program --boot
```

On boot it enters BASIC.

**The ROMs before 2026-12-04** kept their stack at `020000` while copying the image, so their
calls wrote over its words at `017772`–`017776` (with the BASIC of then, the middle of
`CONCAT`: `A$+B$` gave `?ILLEGAL INSTRUCTION`). The ROM now boots with its stack below
`001000`; and the image puts those three words back first thing (`rom_fix` in `start.s`,
filled by `tools/firmware.py`), so it works on a board with the old ROM too.

## 1. Memory

| Addresses | Use |
|---|---|
| `000000`–`000377` | vectors (EMT at 30; bus errors and illegal instructions, to BASIC messages) |
| `000400`–`000777` | free: the system area of the executables ([toolchain.md](toolchain.md) §2) |
| `001000`– | the firmware: console (about 3 KB), BASIC (about 8 KB), files on the flash and the SD card (about 3 KB, [basic.md](basic.md) §7), PLAY (about 1.5 KB) and the extra memory: BANK, the RAM disk and the big arrays (about 1.5 KB) |
| after the firmware – `157777` | the BASIC program, its variables and strings, and the stack ([basic.md](basic.md) §6) |
| `160000`–`167777` | the screen (VGA, [soc.md](soc.md) §8.6) |

## 2. Characters

The character set is the font's ([soc.md](soc.md) §8.6): ASCII in `20`–`7E`, the Spanish
letters in `10`–`1F` (á é í ó ú ñ Ñ ü ¿ ¡ ª º ç Ç € π), `7F` block and semigraphics in
`80`–`FF`. When writing, **`00`–`0F` are commands**; the glyphs of those codes (arrows, card
suits) are written with the `0F` literal. Accented capitals are not available: they are
written without the accent.

| Code | Command | Key |
|---|---|---|
| `00` | nothing | |
| `01` | cursor up | ↑ |
| `02` | cursor down (on the last row, the screen scrolls up) | ↓ |
| `03` | cursor left (at the start of a row, to the end of the previous one) | ← |
| `04` | cursor right | → |
| `05` | cursor to the top left | Home |
| `06` | color: the next byte is background (bits 7–4) and ink (3–0) | |
| `07` | beep (1 kHz, 0.1 s, through the sound) | |
| `08` | backspace: deletes to the left (within the logical line) | Backspace |
| `09` | tab: 8-column stops | Tab |
| `0A` | new line: column 0 of the next row | |
| `0B` | delete at the cursor; the rest of the logical line moves closer | Delete |
| `0C` | clear the screen | Shift + Home |
| `0D` | carriage return: column 0 | Enter (in the editor, submits the line) |
| `0E` | insert a space at the cursor (the last character is lost) | Insert |
| `0F` | literal: the next byte is written as is | |

Colors: the 16 of the palette ([soc.md](soc.md) §8.6); on boot, white (15) on blue (1),
`06 1F`.

**Logical lines**, as on the C64: when writing past column 39, the next row becomes the
continuation of the line (a blank one is inserted, or the screen scrolls up if it is the
last one). A logical line has one or two rows (80 characters); a third row starts another
line.

## 3. Keyboard

PS/2 by interrupt, set 2, with two layouts: **Spanish** (on boot) and US (`EMT E_LAYOUT`).
Shift, Caps Lock (only on letters: a–z, plus ñ and ç in the Spanish one), Ctrl and AltGr;
the numeric keypad gives digits. In the Spanish layout, AltGr gives `\ | @ # ~ € [ ] { }`
(and `€` with E), and the acute accent and the diaeresis are dead keys: ´ followed by a
vowel gives á é í ó ú (followed by a capital, the letter without the accent), ¨ followed by
u gives ü, and followed by a space they give ' and ". Esc or Ctrl+C are not read as a key:
they set a flag (`EMT E_BREAK`). The tables come from [tools/keyboard.py](../tools/keyboard.py)
(`sw/libsys/keymaps.s`).

Listen-only: it does not turn on the keyboard LEDs (not even Caps Lock's). If `kb_hook` is not 0,
the interrupt calls it with every key code (R0, before it is translated; `kb_prefix` bit 0 for
an E0 code, bit 1 for a release): the PET support library of the 6502 converter builds the
keyboard matrix with it ([conv6502.md](conv6502.md) §8).

## 4. Editor

Full-screen, like the PET or the C64: keys are written on the screen, the arrows take the
cursor anywhere and Backspace, Delete and Insert edit; **Enter submits the logical line the
cursor is on** (without the trailing spaces), whether it is the one just typed or another
one already on the screen. The cursor, the cell with ink and background swapped, is only
visible while waiting for a key, and blinks every half second.

## 5. Services: EMT

Programs call the firmware with `EMT n` ([sw/include/firmware.mac](../sw/include/firmware.mac)).
Arguments and results in R0 and R1; C = 1 for "no" or error; the other registers are
preserved. Vector 30 is set by the firmware on boot, with priority 0 (the keyboard keeps
working while waiting). It also takes the VGA retrace interrupt (vector 314, IE on from
boot) to play the music of BASIC's PLAY ([basic.md](basic.md) §3). On boot it turns the
mapping registers on, each page on its own frame (page 7 on the I/O page), and it puts a frame
of the extra 192 KB on page 5 for a moment when it needs it (BANK, RAM: and DIM BANK, [basic.md](basic.md) §6).

| EMT | Name | Does |
|---|---|---|
| 0 | `E_PUTC` | writes the character R0 |
| 1 | `E_GETC` | waits for a key → R0 (with the cursor) |
| 2 | `E_KEY` | R0 = key, or C = 1 if there is none (does not wait) |
| 3 | `E_LINE` | edits until Enter and copies the line to R0 (81 bytes, with a 0 at the end) → R0 = length |
| 4 | `E_PUTS` | writes the zero-terminated string at R0 |
| 5 | `E_BREAK` | C = 1 if Esc or Ctrl+C was pressed since the last time |
| 6 | `E_LAYOUT` | keyboard: R0 = 0 Spanish, 1 US |
| 7 | `E_CURSOR` | cursor to row R0 (0–29), column R1 (0–39); C = 1 if out of range |
| 10 | `E_WHERE` | R0 = row, R1 = column of the cursor |

An unknown EMT returns with C = 1.

## 6. Tests

Test `firmware` ([sim/tb/tb_firmware.v](../sim/tb/tb_firmware.v),
[sim/firmware_check.py](../sim/firmware_check.py)): the board SoC boots the firmware from
the flash model; a modelled PS/2 keyboard types (with the Spanish layout) PRINT commands
and the screen is compared, row by row, with the expected one: ñ and é (dead accent), ! and
@ (Shift and AltGr), editing with the arrows and Delete, a 45-character line (two linked
rows), Shift and Caps Lock, and the colors. The `basic` test ([basic.md](basic.md) §7) tests
BASIC on a Python model, much faster.

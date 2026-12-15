# uPDP-11 — The native utilities: Files, Memory, System, Edit and Asm

*[Español](es/utils.md)*

*Five programs in C that run on the machine itself, from the BASIC: [sw/utils](../sw/utils).
They do what the BASIC cannot (copy or rename a file, look at the whole memory, test it, write a
text, assemble a program) and need no PC. One executable of each for each board, as the flash's slots and the RAM's frames
are the board's.*

| Program | Does |
|---|---|
| **FILES** | the files of the flash, the SD card and the RAM disk: listed, shown as text or in hexadecimal, copied from any device to any other, renamed, deleted |
| **MEMORY** | the physical memory in banks of 64 KB, or the program's own view with the I/O page: words in octal, bytes in hexadecimal, instructions; any word or byte changed |
| **SYSTEM** | the board, its memory and how it is used, its devices; a test of the free memory |
| **EDIT** | a text editor for BASIC programs and texts, of up to 64 KB |
| **ASM** | the same editor with an assembler: it builds and runs the program being written, with libsys if it wants |

## 1. Building and running

```
python sw/utils/build.py                    (all five, for the three boards)
python sw/utils/build.py files --board tang9k
```

builds `build/utils/<board>/FILES.px`, `MEMORY.px`, `SYSTEM.px` and `EDIT.px` (14–24 KB each),
`ASM.px` (50 KB, in banks) and its library `LIBSYS.A`,
with cc11 (`--board`), all sharing [sw/utils/common/ui.c](../sw/utils/common/ui.c) (the screen,
the keys, a line editor, the numbers, the window on the physical memory), and FILES, EDIT and ASM
[disk.c](../sw/utils/common/disk.c) (the files and the extra memory). Put them on the card
(`python tools/sdcard.py IMAGE put build/utils/tang9k/FILES.px FILES`, or through `SERVE`), or
on the flash (`tools/flash.py basic put`), and from the BASIC:

```
RUN "SD:FILES"
```

Esc goes back to the BASIC, with its program and variables as they were
([loader.md](loader.md)). In the emulator: `python tools/emu.py tang9k --exec
build/utils/tang9k/MEMORY.px`.

They use the text screen and the keyboard only, in the BASIC's white on blue. Esc (or
Ctrl+C) never reaches a program as a key (it sets libsys's `kb_break`): `ui_key` turns it
into one.

## 2. FILES

```
 FILES         FLASH   SD      RAM
 NAME              KIND    BYTES
 FILES             PROG    15618
 NOTES             DATA      831
 HELLO             BASIC      28

 3 FILES, 125 OF 128 SLOTS FREE
```

| Key | |
|---|---|
| ↑ ↓, Home | the file |
| Tab, ← → | the device: the flash, the card, the RAM disk |
| Enter, V | shows the file: as text (a BASIC program; data that is mostly text) or in hexadecimal (a program; other data), H changes; ↑ ↓ a row, Space and B a page, Home the start, Esc the list |
| C | copies it: F, S or R for the device, then its name there (the same by default); if there is one of that name, Y replaces it |
| R | renames it (on the same device) |
| D, Delete | deletes it, after Y |
| Esc | back to the BASIC |

The kinds are the slots' ([basic.md](basic.md) §7): BASIC (`uPB1`), DATA (`uPD1`), PROG, an
executable (`uPX1`). A copy keeps the kind, and data its two words (the BBC addresses of the
converted programs). A file longer than 64 KB (one over several slots) shows its length in
KB and can be deleted, but not shown, copied nor renamed (FILE TOO LONG: the copy goes
through a scratch of 64 KB).

**How a copy works.** libsys reads or writes one file at a time (one stream, `stcore`), and
the program has no room for a file of 64 KB: the copy goes through the extra memory. The file
is read into the 64 KB just below the program's own frames (which the RAM disk only reaches
when it is almost full), its sum checked, and written from there to its new place. The viewer
reads it there too. A rename is a copy with the new name and the old file deleted, as the
flash could not change a header without erasing its sector; so it needs a free slot (or room
on the RAM disk) for a moment.

The list comes from libsys's slots directly: `st_hdr` and `st_used` for each slot of the
flash and the card (`st_nslots`), and the RAM disk's chain with `rd_next`. Those four are C
functions of `<libsys.h>` now, and `st_dev` a variable ([cc11.md](cc11.md) §5).

## 3. MEMORY

```
 MEMORY  BANK 0                    CODE
001000 106427 MTPS #340
001004 005767 TST 1130
001010 001411 BEQ 1034
001012 016737 MOV 1132,@#17772
...
00001000  106427 8D17 36119
```

The banks are the BASIC's (`BANK n`, [basic.md](basic.md) §6): bank n is the physical memory
from n × 64 KB, so bank 0 holds the BASIC itself (its pages 0–6) and its program, the RAM disk
starts at frame 7 (bank 0 from 160000), and the title says which bank holds MEMORY's own
frames. A frame past the RAM (the last of the Tang Nano 9K's 1024) shows as dashes. **C**
changes to the CPU's view: the program's own 64 KB, where 160000–167777 is the screen and
170000–177777 the I/O page; a read there that finds nothing (a bus error) shows as dashes
too, and reading a register may have its effect (the keyboard's `KBD_BUF` takes the byte).

| Key | |
|---|---|
| arrows | the cursor: a word (octal, instructions) or a byte (hexadecimal) |
| Space, − | a page ahead, back |
| M | the way of showing it: OCTAL (four words a row), HEX (eight bytes and their characters), CODE (an instruction a row) |
| Enter | a new value for the word (in octal) or the byte (in hexadecimal) under the cursor |
| G | to an address: physical, in octal (up to 8 digits: 1000000 is bank 4); in the CPU's view, 6 |
| N, P | the next, the previous bank |
| C | the CPU's view, and back to the banks |
| Esc | back to the BASIC |

The bottom row: the cursor's physical address (octal), and its value in octal, hexadecimal and
decimal. A change is made at once: the BASIC's frames, the RAM disk's and MEMORY's own are as
writable as any other.

The instructions are the uPDP-11's ([isa.md](isa.md), with EIS), as MACRO-11 writes them, in
octal: a relative operand and a branch's target as the address they mean, an index below 0
as `-n(Rn)`, the flags set or cleared together as `CLC!CLV`. ↓ goes to the next instruction,
↑ a word back (the instruction before cannot be known). The disassembler is
[sw/utils/memory/disasm.c](../sw/utils/memory/disasm.c), checked against the emulator's.

## 4. SYSTEM

```
 SYSTEM

 BOARD      TANG NANO 9K
 CLOCK      25.2 MHZ
 CPU        PDP-11, EIS (MUL, DIV, ASH)

 MEMORY     8184 KB, 1023 FRAMES OF 8 KB
  BASIC     FRAMES 0-6
  RAM DISK  0 FILES, 0 KB
  PROGRAM   FRAMES 505-511 (THIS ONE)
  FREE      3984 KB, FRAMES 7-504

 SCREEN     TEXT 40 X 30, 16 COLOURS
 GRAPHICS   NONE (TEXT ONLY)
 SOUND      SQUARE WAVE
 SD CARD    3 FILES, 125 SLOTS FREE
 FLASH      0 FILES, 60 SLOTS FREE
 KEYBOARD   PS/2, SPANISH LAYOUT
```

The program's frames are the ones the loader gave it, the highest free ones below the BASIC's
big arrays and below 4 MB ([loader.md](loader.md) §2); the free memory, what lies between the
RAM disk's last file and them.

**T tests the free memory**: those frames, which nothing uses, in four passes, each writing
every frame (through page 5) and then reading them all back: each word its address (and its
frame), the same inverted, the patterns 5555 and AAAA, and bytes (`MOVB`). A bar and a
percentage for each pass, then GOOD or ERRORS; each error (up to 8) with its physical address
in octal, the value written and the one read. Esc stops it. The 3984 KB of the Tang Nano 9K
take about 36 s a pass at 25.2 MHz.

`-D FRAMES=n` tests only the first n frames, and `-D FAULT=n` changes a bit of the n-th frame
between the first pass's writing and reading, for the test below.

## 5. EDIT

```
 EDIT  SD:NOTES            *  L12 C8
Shopping
  - bread
  - milk
...
 ESC MENU     DATA          831 BYTES
```

A text editor for BASIC programs and texts (data), of the flash, the card or the RAM disk, of
up to 65,024 characters (a slot). It begins with the files of a device: Enter opens one, Tab
and ← → change the device, N begins a new one, Esc goes back. Row 0 says the file, `*` if it
has changes not saved, and the cursor's line and column. A line longer than the screen goes on
to the right, its last cell in another colour; the text goes sideways with the cursor.

| Key | |
|---|---|
| arrows | the cursor |
| Home, End | the line's start, its end; pressed there, the text's |
| Page Up, Page Down | a page |
| Enter, Tab, Backspace, Delete | as usual; Backspace and Delete erase what is marked |
| Esc | the menu: a letter, or Esc back to the text |

Every order of the menu is also its letter with Ctrl, but for Copy, as Ctrl+C is libsys's Esc:
it opens the menu, and then C.

| Letter | |
|---|---|
| S, A | saves it; saves it as another, or on another device |
| O, N, Q | opens another, a new one, quits to the BASIC; they ask first if there are changes |
| F, G | finds a text (capitals or not), from the cursor and then from the start; finds it again |
| R | replaces a text with another, from the cursor on: Y this one, N skip it, A all of them, Esc stop |
| L | goes to a line |
| M | marks: from here to wherever the cursor goes; M again, nothing |
| C, X, V | copies, cuts, pastes; with nothing marked, the cursor's line. What is copied stays when another file is opened |
| U (and Ctrl+Z) | undoes, as many times as wanted: a word typed, a cut, a whole replacement |

**Saving** keeps the file's kind. A new one is a text, unless all its lines begin with a
number: then it asks if it is a BASIC program. A program is checked first against what `LOAD`
does ([basic.md](basic.md) §7): it refuses a file with a line of over 80 characters, and
forgets a line without a number without a word; Edit goes to that line and asks. It also sees
first that the text fits, and the text stays in the editor if it could not be saved; but libsys
deletes the old file before it writes the new one, so a power cut then loses both.

**How it works.** The text is in the extra memory, in the same 64 KB as the files that FILES
copies ([common/disk.c](../sw/utils/common/disk.c)), with a gap where it is edited
([text.c](../sw/utils/edit/text.c)): typing there moves nothing. The 64 KB below are the
changes, in groups ([undo.c](../sw/utils/edit/undo.c); when they do not fit, the oldest are
forgotten), and the next 64 KB what is copied. libsys's keyboard ignores End, Page Up, Page
Down and Ctrl with a key: Edit takes them from its hook (`kb_hook`,
[keys.s](../sw/utils/edit/keys.s)) and keeps them in order with the characters.

**From the PC**, for a board without a keyboard: `python tools/typein.py --keys '\es'` types Esc
and S into it through the debugger.

## 6. ASM

Edit with an assembler inside: the text on the screen is assembled, its errors shown where
they are, and the program written as an executable or run, without leaving the editor and
without a PC. It is the editor of §5, with two more orders:

| Letter | |
|---|---|
| B | assembles the text, saved or not; then F, S or R for the device, and its name there: an executable, which the BASIC runs with `RUN "SD:NAME"` |
| E | assembles it and runs it; at its end, its screen with the exit code until a key, and the text again as it was. If there are changes it asks first whether to save, since a program that hangs takes them with it |

One error puts the cursor on its line; several are listed first (the first 20), and Enter goes
to the one chosen. An error in an included file or in a macro gives that file and its line, and
the cursor goes to the line of the text that uses it.

**The language** is `as11`'s ([programming.md](programming.md) §4), with the same bytes: the
instructions and the long jumps, the local labels, `.include`, `.if`, macros and repetitions,
`.text`, `.data`, `.bss` and `.globl`. There is no `.psect`, `.weak` nor `.case` (cc11's), no
listing, and no banks. Its limits: lines of 160 characters, names of 31, 8 files included, 64
`.if` and 50 expansions one inside another, 61 KB of macros, 4096 `jbr`, `jne`... and `jsob`; it says so when
one is passed. The text, the files included and the symbols have 64 KB each.

**`.include "name"`** looks for the file on the text's device, then on the card, the flash and
the RAM disk: a directory in the name is left out, and the name is cut to 16 characters. The
registers of the board are in `updp11_soc.mac`, libsys's constants in `libsys.mac`:

```
python tools/sdcard.py IMAGE put build/utils/tang9k/ASM.px ASM
python tools/sdcard.py IMAGE put --data build/utils/tang9k/LIBSYS.A LIBSYS.A
python tools/sdcard.py IMAGE put --data sw/socs/tang9k/updp11_soc.mac UPDP11_SOC.MAC
python tools/sdcard.py IMAGE put --data sw/examples/greet.s GREET.S
```

**With libsys.** A program with sections starts at 001000 and is linked with the modules of
`LIBSYS.A` that it uses: its screen, keyboard, files, sound ([libsys.md](libsys.md)).
[greet.s](../sw/examples/greet.s) is a whole one. `LIBSYS.A` is the board's `libsys.a` with
only what a link needs (`ar11 s`, [toolchain.md](toolchain.md) §4; 16 KB on the Tang Nano 9K, 23
on the 20K); it is looked for as the included files are, read once, and is not the same for
two boards. A name that is nowhere is an error on the line that uses it.

**Without it** the program is absolute, at the address its `. =` says (between 001000 and
157777), and does everything itself. It returns to who ran it, the editor or the BASIC, with its
exit code in R0:

```
        mtps    #340            ; no more interrupts
        mov     #504, r1        ; who ran it
        mov     #0, r0          ; the exit code
        jmp     @#400           ; (the system area: loader.md section 3)
```

**How it works.** It is written again, not `as11` compiled, which keeps the whole program and
an image of 128 KB in memory. The symbols, the code, the files included, the macros and the
library are in five more regions of 64 KB of the extra memory, below the editor's three, so it
does not start if the RAM disk reaches them (NO ROOM IN THE EXTRA MEMORY). It reads the text
several times until the sizes of the jumps settle, and once more to write the code. There are
no objects: by then it knows which externals are used, takes their modules, gives everything
its place, and that last pass writes the final addresses. The code goes in four banks
([toolchain.md](toolchain.md) §4): the editor, the instructions and the orders, the macros, the
linker. Running a program writes it on the RAM disk as `ASM$RUN`, deleted at the end.

| On the emulator | Tang Nano 9K | Tang Nano 20K |
|---|---|---|
| 1080 lines, 3228 bytes | 6.8 s | 3.4 s |
| 200 lines | 0.9 s | 0.4 s |
| a short program with libsys | 1.8 s | 1.1 s |

## 7. Tests

Test `utils` ([sim/utils_check.py](../sim/utils_check.py), `python sim/run.py utils`):

- the five built for the three boards;
- the disassembler against the emulator's ([emu/src/dis.c](../emu/src/dis.c)) on the PC,
  word 000000 to 177777, with the extension words 1234 and 177670: all alike, but the flags
  set or cleared together (the emulator's `.WORD`);
- FILES on the emulator's Tang Nano 9K and 20K (their flashes keep their slots in different
  places), from the BASIC and its card: the list with the kinds and lengths, a text shown, a
  program in hexadecimal (its first bytes the `.px`'s), a copy to the RAM disk renamed there,
  a BASIC program copied to the flash, a file deleted from the card; back in the BASIC, `DIR`
  of the three devices and `LOAD` of the copy (which checks its sum) and `LIST`;
- MEMORY on the Tang Nano 9K: the BASIC's first instruction in bank 0, a word and an
  instruction written in bank 4 and shown as such, the BASIC's `BANK 4: PRINT DEEK(0)` reading
  that word, and the console's registers in the CPU's view, with dashes past them;
- SYSTEM on the Tang Nano 9K and 20K: the board, the memory, the GPU (on the 20K), the card;
  the memory test on 16 frames good, and with `FAULT=3` that error reported with its address
  and both values;
- EDIT: its text, its undo and its search against plain arrays on the PC
  ([sim/edit_model.c](../sim/edit_model.c): some 9,000 groups of changes, a third of them
  undone, the whole text compared each time); on the Tang Nano 9K and 20K, files of the card
  edited in every way and saved, then compared byte by byte (one of 57 KB changed at both
  ends), a BASIC program written, saved on the flash, and loaded and run by the BASIC, a
  program with a line that `LOAD` would forget, and a full card, with the text still there.
  It found that End, Esc and the Ctrl keys went before the characters typed while a file was
  read: hence the queue of `keys.s`;
- ASM on the Tang Nano 9K and 20K: [greet.s](../sw/examples/greet.s), with libsys, and a
  program with macros and included files, assembled from the card, their executables compared
  byte by byte with those of `as11` and `ld11`; run from the editor, with their exit
  code, and one from the BASIC; assembled again on the way back; the list of errors, and the cursor on
  the one chosen; and on the 9K with the RAM disk nearly full (the BASIC's big arrays lower its
  top): its file intact, and ASM refusing to start when there is no room.

**The assembler itself**, test `asm_native` ([sim/asm_native_check.py](../sim/asm_native_check.py)):
its sources built for the PC ([sim/asm_native.c](../sim/asm_native.c)) against `as11`: programs
at random with every instruction and operand, macros, conditionals and included files, the same
ones spoiled at random, the limits, and 22 sources of the repository; the same code, entry and
errors, on the same lines. And against `as11` + `ld11`, programs with sections and externals with
libraries made at random and with the boards' `libsys.a`. Some 3,500 programs a run; its
cases were checked by putting errors in the assembler on purpose.

On the way they found a bug of cc11: a `long` parameter passed on to another call (`long
f(long n) { return g(n, 1); }`) pushed its second word from the wrong place, as SP had moved
with the first. Fixed in `push_args` (the words taken again after each push), with its case in
the test `cc11` ([toolchain/src/cc11/test/longmath.c](../toolchain/src/cc11/test/longmath.c)).

**On the Tang Nano 9K** (2026-12-12, from the card): FILES listed the card, showed a BASIC
program, copied it to the RAM disk, renamed and deleted the copy; MEMORY showed bank 0 in its
three ways, wrote a byte in bank 4 and showed the mapping registers in the CPU's view; SYSTEM
gave the board and its memory, and its test of the 3984 KB free found them good. The board had
no keyboard: the keys went into each program's own keyboard buffer (`KB_BUF` of its libsys,
from `ld11 --sym`) through the debugger, and the CPU halted and run again to end the `WAIT` of
`ui_key`, which no keyboard interrupt would end.

**EDIT and ASM on the Tang Nano 9K** (2026-12-15, from the card, the keys typed by
`tools/typein.py`): EDIT changed a text with every order of its menu but Save as and Find
again, and one of 57 KB at both ends (saved in under 3 s), both compared byte by byte on the
PC, and wrote a BASIC program on the flash, which the BASIC loaded and ran. ASM built
`greet.s` with libsys in 2.3 s, a program with macros in 1.3 s and one of 1080 lines in 7.0
s (6.8 on the emulator; the times are a little long, as the debugger stopped the CPU to look
at the screen), the same bytes as `as11` and `ld11`; it ran the first two and came back to
the text, and showed the errors of a wrong one. End, Page Up, Page Down and the Ctrl keys
were not tried there: they need a keyboard.

**On the Tang Nano 20K** (2026-12-15, the same way), EDIT passed the same tests, and ASM
built `greet.s` in 1.1 s (0.8 s the next times), the program with macros in 0.6 s and the
one of 1080 lines in 2.7 s, with the debugger away. That one came out with a wrong bit: the
board's cache, which failed now and then ([tang20k.md](tang20k.md) §3). With the cache
corrected, the same bytes as `as11`, five times out of five.

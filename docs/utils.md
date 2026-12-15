# uPDP-11 — The native utilities: Files, Memory, System and Edit

*[Español](es/utils.md)*

*Four programs in C that run on the machine itself, from the BASIC: [sw/utils](../sw/utils).
They do what the BASIC cannot (copy or rename a file, look at the whole memory, test it, write a
text) and need no PC. One executable of each for each board, as the flash's slots and the RAM's frames
are the board's.*

| Program | Does |
|---|---|
| **FILES** | the files of the flash, the SD card and the RAM disk: listed, shown as text or in hexadecimal, copied from any device to any other, renamed, deleted |
| **MEMORY** | the physical memory in banks of 64 KB, or the program's own view with the I/O page: words in octal, bytes in hexadecimal, instructions; any word or byte changed |
| **SYSTEM** | the board, its memory and how it is used, its devices; a test of the free memory |
| **EDIT** | a text editor for BASIC programs and texts, of up to 64 KB |

## 1. Building and running

```
python sw/utils/build.py                    (all four, for the three boards)
python sw/utils/build.py files --board tang9k
```

builds `build/utils/<board>/FILES.px`, `MEMORY.px`, `SYSTEM.px` and `EDIT.px` (14–24 KB each)
with cc11 (`--board`), all sharing [sw/utils/common/ui.c](../sw/utils/common/ui.c) (the screen,
the keys, a line editor, the numbers, the window on the physical memory), and FILES and EDIT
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

## 6. Tests

Test `utils` ([sim/utils_check.py](../sim/utils_check.py), `python sim/run.py utils`):

- the four built for the three boards;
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
  read: hence the queue of `keys.s`.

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

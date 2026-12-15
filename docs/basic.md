# uPDP-11 — The BASIC

*[Español](es/basic.md)*

The uPDP-11 microcomputer boots into its own BASIC, in the flash firmware
([firmware.md](firmware.md)), written in assembler ([sw/basic/](../sw/basic/):
`basic.s`, `bexpr.s`, `bvar.s`, `bio.s`, with the modules of [sw/libsys/](../sw/libsys/)). It resembles those of the 80s micros (the PET, the
C64): numbered lines, English keywords and messages, and full-screen editing.

```
uPDP-11 BASIC
38596 BYTES FREE
READY.
10 FOR I=1 TO 10
20 PRINT I;I*I
30 NEXT I
RUN
```

## 1. Usage

- A line **with a number** is stored in the program (if it already existed, it is
  replaced; a number alone deletes it). **Without a number** it is executed right away
  (direct mode).
- Several statements on one line, separated by `:`. `?` is PRINT.
- Keywords are written in upper or lower case (they are stored in upper case) and are
  **separated** from names: `FOR I=1 TO 10` is valid; `FORI=1TO10` is not (it would be a
  variable `FORI`). Inside quotes the text is kept as it is.
- **Esc** (or Ctrl+C) stops a program or a LIST: "BREAK IN N"; CONT resumes.
- Editing the program clears the variables.
- Errors: `?SYNTAX ERROR IN 20`. After an error, CONT cannot resume.

## 2. Data

- **Numbers**: signed 16-bit integers, from −32768 to 32767. Constants can be decimal (up to
  65535, which gives a negative number: handy for addresses), hexadecimal `&H1F` or octal
  `&O17`. + − and * give "?OVERFLOW" if the result does not fit; / truncates towards 0 and
  MOD gives the remainder with the sign of the dividend.
- **Strings**: in quotes, up to 255 characters, without declaring them; they are kept in a
  heap that is compacted only when it fills up (garbage collection).
- **Variables**: names of one letter followed by letters or digits, up to 8 (all of them
  count: `COUNTERS` and `COUNTER` are different); with `$` at the end, string. Reading one
  that does not exist gives 0 or "".
- **Arrays**: `DIM A(10)` goes from 0 to 10; up to 4 dimensions (`DIM M(3,4)`), also of
  strings (`DIM N$(20)`). Using one without DIM creates it from 0 to 10 per dimension.
- **Truth**: comparisons give −1 (true) or 0 (false); IF takes anything that is not 0 as
  true. AND, OR, XOR and NOT work bitwise.

Precedence, from highest to lowest: unary −; `*` `/` `MOD`; `+` `−`; `=` `<>` `<` `>` `<=`
`>=`; NOT; AND; OR and XOR. Strings are joined with `+` and compared by character code
order.

## 3. Statements

| Statement | |
|---|---|
| `RUN [n]` | clears the variables and runs from the beginning (or from line n) |
| `RUN "NAME"` | runs an executable file (§7): the program owns the machine, and the BASIC goes on after the RUN when it ends, with its program and variables; a BASIC program file is loaded and run (LOAD, then RUN) |
| `LIST [a][-[b]]` | lists the program: all of it, line a, from a, up to b, or from a to b |
| `NEW` | deletes the program and the variables |
| `CONT` | resumes after STOP or Esc |
| `END`, `STOP` | ends; STOP says "BREAK IN N" and allows CONT |
| `REM text` | comment |
| `LET v = e` | assignment (LET can be omitted) |
| `GOTO n`, `GOSUB n`, `RETURN` | jumps and subroutines (about 150 nested GOSUBs) |
| `IF e THEN ... [ELSE ...]` | after THEN or ELSE, statements or a line number; also `IF e GOTO n` |
| `FOR v = a TO b [STEP s]` ... `NEXT [v[,w]]` | loop (runs at least once); a FOR on the same variable replaces the previous one |
| `ON e GOTO n1, n2...`, `ON e GOSUB ...` | jumps to the e-th one (out of range, carries on) |
| `DIM a(n[,m...])` | creates arrays |
| `DIM BANK a(n[,m...])` | creates integer arrays in the extra memory (§6); BANK applies to every array of that DIM |
| `DATA ...`, `READ v...`, `RESTORE [n]` | data in the program (numbers and strings, quoted or not) |
| `PRINT ...` | `;` joins, `,` moves to the next 10-column zone, `TAB(n)` to column n, `SPC(n)` n spaces; a `;` or `,` at the end does not start a new line. Numbers are printed with a space in front (or the sign) and another one after |
| `INPUT ["text";] v[,w...]` | asks for data separated by commas (with `"text",` no `? ` is written); if they are not valid, "?REDO FROM START" |
| `GET v` | the key pressed, without waiting (0 or "" if there is none) |
| `CLS` | clears the screen |
| `LOCATE r, c` | cursor to row r (0–29) and column c (0–39) |
| `COLOR i [, b]` | ink i and background b (0–15, the palette in [soc.md](soc.md) §8.6) |
| `CHAR c, r1, ..., r8` | defines user character c (192–255) with 8 rows of 8 dots and turns them on |
| `PLOT x, y [, i]`, `UNPLOT x, y` | turns on or off point x (0–79), y (0–89) of the 80 × 90 grid of sextant characters (192–255, three rows of two blocks per cell); PLOT gives the cell the COLOR colours, or ink i. Any other character in the cell counts as empty; with CHAR on, the user characters replace the sextants |
| `PLAY s$` | plays the music in s$ in the background (below); `PLAY ""` stops it |
| `SOUND f, v [, d]` | note of f Hz (48 or more; 0 silences) at volume v (0–15); with d, it lasts d sixtieths of a second |
| `BEEP` | beep |
| `POKE a, b`, `DOKE a, w` | writes a byte or a word (DOKE, at an even address) |
| `BANK n`, `BANK` | PEEK, POKE, DEEK and DOKE go to the physical memory n × 64 KB + address (n 0–3; 0–127 on the Tang Nano 9K, 0–95 on the 20K, §6); BANK alone, back to the normal view |
| `SYS a` | calls machine code at address a (it returns with `RTS PC`) |
| `KEYB "ES"`, `KEYB "US"` | keyboard layout |
| `SAVE "name"`, `LOAD "name"`, `DIR`, `KILL "name"` | programs on the flash, the microSD or the RAM disk (§7) |
| `SERVE` | the microSD for the PC, over the serial line, until Esc (§7) |

**PLAY** takes a music string as in GW-BASIC. The notes are turned into a queue at once (a
mistake gives `?ILLEGAL QUANTITY` on the line of the PLAY) and the screen retrace interrupt
plays them, 60 times a second, while the program carries on; PLAY only waits when the queue
(64 entries: each note and the silence after it) is full. Esc, an error, SOUND and
`PLAY ""` stop the music; when a program ends normally, the music goes on. Spaces are
ignored and lower case is allowed.

| Command | |
|---|---|
| `A`–`G` [`#` `+` `-`] [n] [`.`] | note, sharp or flat, of length n (otherwise L's); each dot adds half of the previous value |
| `R` [n] [`.`], `P` [n] [`.`] | rest |
| `N n` | note number n: 1–84 from the C of octave 0 (0 is a rest), of length L |
| `O n`, `<`, `>` | octave 0–6 (octave 3 starts at middle C; A in octave 3 is 440 Hz); one down, one up |
| `L n` | default length: 1 semibreve, 4 crotchet... up to 64 |
| `T n` | tempo, crotchets per minute (32–255) |
| `V n` | volume (0–15) |
| `MN`, `ML`, `MS` | normal (7/8 of the length sounds), legato (all of it), staccato (3/4) |
| `MB`, `MF` | background, or foreground: PLAY waits until the music ends |

On power-up, `O4 L4 T120 V8 MN MB`; the values last from one PLAY to the next. The lengths
are rounded to whole frames (1/60 s) without the beat drifting.

## 4. Functions

| Function | |
|---|---|
| `ABS(x)`, `SGN(x)` | absolute value; sign (−1, 0, 1) |
| `RND(n)` | random integer from 0 to n−1; `RND(0)`, the last one; `RND(−n)` seeds |
| `PEEK(a)`, `DEEK(a)` | byte or word at address a |
| `LEN(s$)` | length |
| `LEFT$(s$,n)`, `RIGHT$(s$,n)`, `MID$(s$,i[,n])` | substrings (MID$ from position i, counting from 1) |
| `CHR$(n)`, `ASC(s$)` | character with code n; code of the first one |
| `STR$(n)`, `VAL(s$)` | number to string (as PRINT, without the trailing space); string to number (0 if it is not one) |
| `HEX$(n)`, `OCT$(n)` | in hexadecimal and in octal (unsigned) |
| `FRE(x)` | free bytes (at most 32767); with a string, it compacts the strings first; `FRE(-1)`, the KB free in the extra memory (§6) |
| `TIME` | screen frames since power-up (60 per second; wraps around) |
| `POINT(x, y)` | 1 if the point x, y (as PLOT) is on, 0 if not |
| `PLAY(n)` | entries of the PLAY queue still to play (n is ignored); 0 when the music has ended |
| `EXITCODE` | the exit code of the last executable `RUN "NAME"` ran (0 at first) |

## 5. Errors

`SYNTAX ERROR`, `OUT OF MEMORY`, `UNDEFINED LINE`, `RETURN WITHOUT GOSUB`,
`NEXT WITHOUT FOR`, `OUT OF DATA`, `ILLEGAL QUANTITY`, `OVERFLOW`, `DIVISION BY ZERO`,
`TYPE MISMATCH`, `BAD SUBSCRIPT`, `REDIM'D ARRAY`, `STRING TOO LONG`, `CAN'T CONTINUE`,
`NAME TOO LONG`, `BUS ERROR` (odd or nonexistent address), `ILLEGAL INSTRUCTION` (in code
called with SYS), and for files `FILE NOT FOUND`, `DEVICE ERROR`, `DISK FULL` and `BAD FILE` (§7).

## 6. Memory

| Addresses | |
|---|---|
| `001000`– | firmware (about 13 KB) |
| after the firmware | the program, the variables and the arrays, growing up |
| – `155777` | the strings, growing down from `156000` |
| `156000`–`157777` | the stack (FOR and GOSUB frames) |
| `160000`–`167777` | the screen: `row × 80 + column × 2`, a word with the character (bits 7–0), the ink (11–8) and the background (15–12) |

With `POKE` and `PEEK` on the screen: `DOKE 57344, &H1F41` puts a white A on blue at the top
left (57344 = `160000` octal).

**The other 192 KB.** The board has 248 KB of RAM; the BASIC uses the first 56 KB and the
rest (physical `160000`–`757777`) holds the RAM disk (§7), from the bottom, and the big
arrays, from the top. `BANK n` makes PEEK, POKE, DEEK and DOKE work on the physical address
n × 64 KB + address (DEF SEG style): bank 0 is the first 64 KB (its last 8 KB, frame 7, are
not the screen but the start of the RAM disk) and bank 3 ends with the I/O page; `BANK` alone
goes back to the normal view. BANK lasts until it is changed (also after an error). The
firmware reaches that memory by putting a frame on page 5 (`120000`–`137777`) for a moment,
with the mapping registers ([soc.md](soc.md) §4.2). On the Tang Nano 9K ([tang9k.md](tang9k.md))
the extra memory is 8128 KB (physical `160000`–`37757777`, both PSRAM dies) and the banks go
from 0 to 127; on the Tang Nano 20K ([tang20k.md](tang20k.md)), 6088 KB (`160000`–`27777777`,
the 6 MB of the SDRAM the CPU has) and 0 to 95; everything else is the same.

**Big arrays.** `DIM BANK A(300,300)` puts the elements of the array in the extra memory, up to
the whole 192 KB less what the RAM disk holds: the 90,601 integers of the example take 177 KB.
They are used like any other array; only the name and the sizes stay in the BASIC's memory.
They are integer arrays only (a string one gives `?TYPE MISMATCH`), an element of theirs
cannot be the variable of a FOR (`?TYPE MISMATCH`), and they are somewhat slower than the
normal ones. RUN, NEW and LOAD free them; `?OUT OF MEMORY` if they do not fit, and a SAVE to
`RAM:` gives `?DISK FULL` when it reaches them. `FRE(-1)` gives the KB still free between the
two, the same as `DIR "RAM:"`.

## 7. Files

Programs are saved as text, as LIST prints them (one line per LF), on the
**configuration flash** of the board, on the **microSD card** or on the **RAM disk**:

| Statement | |
|---|---|
| `SAVE "NAME"` | saves the program (replacing a file with the same name) |
| `LOAD "NAME"` | `NEW` and loads it, line by line, as if it were typed |
| `DIR` | lists the files (name and bytes; `DATA` after a data file, `PROG` after an executable) and the free slots |
| `KILL "NAME"` | deletes it |

- `SD:` in front of the name works on the card: `SAVE "SD:GAME"`, `DIR "SD:"`; `RAM:`, on
  the RAM disk. Without them, the flash.
- Names of 1 to 16 characters, without spaces; upper and lower case are the same.
- Each device is divided into **64 KB slots**, one per file: 208 on the flash (from
  `0x300000`, after the bitstream, the factory data and the firmware) and 128 on the card (the
  first 8 MB; **the card is used as a whole, with this format**: whatever it had before, such
  as a FAT, is lost when saving). A file longer than a slot (65,024 bytes) goes on into the
  next slots, which have no header and must be free: SAVE (and any program that writes a
  file) takes the file's own slot or the first free one, and if a used slot comes before the
  file ends, `?DISK FULL`, even with free slots elsewhere (`tools/sdcard.py put` puts a file
  where it fits). DIR, KILL and the free slots count all of a file's slots.
- A slot starts with a 512-byte header: `uPB1`, the name (16 bytes), the text length (32
  bits: its high word at +28) and the sum of its bytes (LOAD checks it: `?BAD FILE`); the
  text follows. **Data files**, which the
  converted 6502 programs write ([conv6502.md](conv6502.md) §9) and `sdcard.py put --data`
  puts, have `uPD1` and two more words (the BBC load and execution addresses); DIR shows them
  as `DATA`, LOAD refuses them (`?BAD FILE`), SAVE with their name replaces them and KILL deletes
  them. **Executables** (`uPX1`: the `.px` of `ld11`, which `sdcard.py put` recognizes) run
  with `RUN "NAME"` ([loader.md](loader.md)); DIR shows them as `PROG`. A slot with none of
  these is free.
- Errors: `?FILE NOT FOUND`, `?DISK FULL` (no free slot), `?DEVICE ERROR` (no card, or it does
  not answer), `?BAD FILE` (wrong sum or line too long), `?NAME TOO LONG` (a bad name). `RUN "NAME"` also: `?BAD FILE` (a data file,
  or an executable with a bad sum), `?NOT AVAILABLE` (it needs what the board lacks: a GPU...),
  `?OUT OF MEMORY` (no 56 KB free for it in the extra memory).

**The RAM disk** (`RAM:`) is the 192 KB above the BASIC's memory, in 512-byte blocks, with
the same header as the card. The files are packed one after the other with no slots: there
can be as many as fit, of any size. SAVE puts the file at the end
(replacing one with the same name), KILL moves the files behind it down, and `DIR "RAM:"`
gives the KB free. It is fast and it survives the reset button (at power-up the chain of
files is checked: if it does not look right, the disk starts empty), but not a power cut.
`?DISK FULL` when the file does not fit.

The code is [sw/libsys/stcore.s](../sw/libsys/stcore.s): the drivers of the flash (CS1
of the SPI) and of the card (CS0, SD in SPI mode: SDHC/SDXC and SDSC), the RAM disk, the
slots and a byte stream to read or write a file (the support libraries of the 6502 converter
use it too), and [sw/basic/storage.s](../sw/basic/storage.s): the statements. SAVE writes the listing through an output hook of the console (`p_putc`), so it
needs no buffer; LOAD feeds every line through the same path as a typed one.

**BOOT.** At power-up, if there is a program called `BOOT` (on the flash, otherwise on the
card), the BASIC loads and runs it, unless Esc (or Ctrl+C) is pressed within half a second.
Without a BOOT program, nothing is waited for.

**From the PC, through the debugger** (the USB cable, no card needed):

```
python tools/flash.py basic dir                     the programs on the flash
python tools/flash.py basic put game.bas            a text file as a program
python tools/flash.py basic get GAME game.bas       and back
python tools/flash.py basic del GAME
python tools/typein.py game.bas --new --run         typed into the running BASIC
```

`flash.py basic` uses the same slots as SAVE and LOAD; it halts the CPU and puts its writer
in the RAM, so the BASIC that was running is lost, and the board boots again when it is done
(`--noboot`: it stays halted). [tools/typein.py](../tools/typein.py) instead types the
program into the running BASIC, putting the characters into the keyboard buffer through the
debugger, as if typed: slower, but the program in memory and the variables stay. The keys
go to whatever runs, also to an executable started from the BASIC, which has a buffer of its
own: the tool looks for it at each key, through the keyboard vector. A blank line of the file
is an Enter alone, and `--keys TEXT` types single keys instead, Esc among them (`\e`).

**On the PC**, [tools/sdcard.py](../tools/sdcard.py) reads and writes the programs of a card
in this format, of an image of one (as the emulator's `emu/build/tang9k/sd.img`) or, with
`--flash`, of an image of the flash (`emu/build/tang9k/flash.img`). The programs are text
files in UTF-8 (the Spanish letters become the console's codes):

```
python tools/sdcard.py devices                      the removable disks: which one is the card
python tools/sdcard.py \\.\PhysicalDrive2 dir        (Windows, administrator console)
python tools/sdcard.py \\.\PhysicalDrive2 put game.bas
python tools/sdcard.py \\.\PhysicalDrive2 get GAME game.bas
python tools/sdcard.py \\.\PhysicalDrive2 put --data level1.bin LEVEL1   a data file
python tools/sdcard.py \\.\PhysicalDrive2 get LEVEL1 level1.bin         (as it is)
python tools/sdcard.py \\.\PhysicalDrive2 del GAME
python tools/sdcard.py \\.\PhysicalDrive2 format --yes      every slot free (the card becomes ours)
python tools/sdcard.py create card.img                      a new card image (32 MB)
```

**The card in the board, through `SERVE`.** `SERVE` turns the BASIC into a server of the card
for the PC, over the serial line (the console's UART, the USB cable: 115200 bits/s), so the
card need not leave the board; it says `SD SERVER (ESC ENDS)` and waits, and Esc (or the PC)
ends it. On the PC, the target `serial:PORT` of `sdcard.py` (it needs pyserial), with the same
commands, and `quit` to end SERVE from there:

```
python tools/sdcard.py serial:COM5 dir              (Linux: serial:/dev/ttyUSB1)
python tools/sdcard.py serial:COM5 put game.bas
python tools/sdcard.py serial:COM5 get GAME game.bas
python tools/sdcard.py serial:COM5 quit
```

The emulator can do the same ([emu.md](emu.md)): `python tools/emu.py tang9k --tcp 5555`
puts its console on TCP port 5555, and after `SERVE` on the emulated machine,
`python tools/sdcard.py serial:socket://localhost:5555 dir` works on its card.

It goes block by block (512 bytes, about 45 ms each at 115200): a 64 KB slot takes about 6
s, and `dir` reads the 128 headers, another 6 s. On the Tang boards `sdcard.py` first moves
the line to 921600 bits/s (SERVE version 2, `SPEED` below; `--baud` to stay slower): a block
then takes about 34 ms on the Tang Nano 20K (measured; reading the card and the CRC on the
board are the limit, the same at 460800), a slot about 4.4 s. The protocol, for another program: the PC sends a
packet (the command, the block number, 16 bits, low byte first, 512 bytes of data for a
write, and a CRC), the board answers (a status, the data, a CRC):

| Command | Packet | Answer |
|---|---|---|
| `I` (`49`) info | `I`, 0, 0, CRC | status, `uP` and the version (2), CRC; it initialises the card |
| `R` (`52`) read | `R`, block, CRC | status, the 512 bytes, CRC |
| `W` (`57`) write | `W`, block, the 512 bytes, CRC | status, CRC |
| `B` (`42`) speed (version 2) | `B`, the speed (0 115200, 1 460800, 2 921600), CRC | status, CRC, at the old speed; then the line changes |
| `Q` (`51`) quit | `Q`, 0, 0, CRC | status, CRC; SERVE ends (and the line goes back to 115200) |

The CRC is CRC-16/XMODEM (polynomial `1021`, initial 0) of all the bytes before it, low byte
first. Status: 0 done, 1 the packet arrived damaged (nothing done: send it again), 2 the card
does not answer, 3 unknown command (or a speed the board does not have); the data only come
with status 0. A packet with more than a quarter of a second between two of its bytes is
dropped, so after a failure the PC waits that long and sends it again. The blocks are the
card's own, from 0 (the first 32 MB can be reached): the slots of §7 are 128 blocks each.
Bytes that arrive while SERVE is not running are ignored. The hardware debugger shares the
line but only wakes on a BREAK and its signature ([soc.md](soc.md) §7), which these packets
never send.

**The speed** (version 2). After `B` the PC changes its port too and sends `I` at the new
speed; if that does not come back (a USB serial bridge that does not reach it), it goes back to
115200 and waits two seconds: at a faster speed the board goes back to 115200 by itself when
two seconds pass without a good packet. So a PC that ends without `Q` (or `B` 0) does not leave
the board somewhere the next one cannot reach. `Q` and Esc go back at once. The speed is the
DL11's XCSR bits 4–3 ([soc.md](soc.md) §5).

It only opens a disk the system calls removable (and not the boot or the system disk), and
it writes nothing on a card that does not look like ours (a program in some slot, or every
slot header empty) unless it is formatted first or with `--force`. A card the firmware has
saved to without formatting counts as ours: the slots without a program keep what the card
had before, and the firmware and the tool take them as free. If Windows keeps a volume of the card
mounted (a FAT from the factory), clear it first with `diskpart` (`select disk N`, `clean`).
On Linux the card is `/dev/sdX`.

## 8. Graphics (the Tang Nano 20K)

With the 2D GPU of the Tang Nano 20K ([gpu.md](gpu.md)), a bitmap of 320 × 240 at 256 colours
under the text. On the other boards these statements give `?NOT AVAILABLE` (PLOT, UNPLOT and
POINT, on the text screen, are everywhere). The GPU draws: each statement is a few words to
its command queue, so even from the interpreter a line or a filled box costs about the same
as a point.

**Pages.** The VRAM holds four screens of 320 × 240, pages 0–3. Drawing goes to the drawing
page and the screen shows the visible page (`PAGE`): drawing on one while the other is shown,
then swapping them at `VSYNC`, makes animation without flicker. Drawing coordinates (PSET,
LINE, BOX, CIRCLE, GCLS, CLIP, BLIT's destination, PIXEL) are those of the drawing page, x
0–319 and y 0–239 (outside it, clipped: a figure may stick out); BLIT's source, GLOAD and
SHOW are in the VRAM's own coordinates, 2048 × 1024 (the pages are its strip x 0–319, y
0–959; the rest holds graphics: sprite sheets, tiles, fonts). Colours: 0–255, through the
palette.

| Statement | |
|---|---|
| `SCREEN m [, t]` | 0: the text only; 1: the bitmap with the text over it, the text's background t (by default COLOR's) transparent; 2: the bitmap only |
| `PAGE d [, v]` | drawing page d (0–3) and visible page v, from the next frame |
| `PALETTE n, r, g, b` | colour n with red, green and blue 0–255 (the GPU keeps 5 bits of each). At start, 0–15 are the text's colours, 16–231 a 6 × 6 × 6 cube and 232–255 greys |
| `GCOLOR c` | the colour of the statements below when they give none (15 at start) |
| `GCLS [c]` | fills the drawing page (inside CLIP) with c (0) |
| `PSET x, y [, c]` | a point |
| `LINE x1, y1, x2, y2 [, c]` | a line |
| `BOX x, y, w, h [, c]` | a filled rectangle w × h |
| `CIRCLE x, y, r [, c]` | a circle of radius r |
| `BLIT sx, sy, dx, dy, w, h [, f]` | copies the w × h rectangle at (sx, sy) of the VRAM to (dx, dy) of the drawing page; f adds: 1 colour 0 transparent, 2 horizontal flip, 4 vertical flip. Sprites: a sheet of them in the VRAM, a BLIT each |
| `CLIP [x0, y0, x1, y1]` | drawing only inside that rectangle of the page; alone, the whole page |
| `SHOW x, y` | the screen shows the VRAM from (x, y), from the next frame: scrolling over a picture bigger than the screen |
| `VSYNC` | waits for the next frame, with everything drawn before it done (Esc gets out) |
| `GLOAD "name", x, y, w` | the bytes of a file (`sdcard.py ... put --data`: one byte a pixel) to the VRAM at (x, y), rows of w pixels |
| `PLOAD "name"` | a palette file: its first colour (a byte), then red, green and blue (0–255) of each colour from it on |
| `GSAVE "name", x, y, w, h` | the w × h rectangle of the VRAM at (x, y) to a file, one byte a pixel, as GLOAD reads it (longer than a slot: the next ones too) |
| `PSAVE "name" [, f, n]` | the colours f to f + n − 1 (all 256 if not given) to a file, as PLOAD reads it |
| `TILEMAP mx, my, sx, sy, dx, dy, w, h [, ox, oy [, t]]` | draws a map of tiles ([gpu.md](gpu.md) §5): the map at (mx, my) and the tile sheet at (sx, sy) of the VRAM, into the w × h rectangle at (dx, dy) of the drawing page, from the map's pixel (ox, oy) (0, 0: the fine scroll); tiles of t × t, 8 or 16 (8) |
| `TPUT x, y, n` | the map entry n (16 bits: the tile 0–1023, + 1024 horizontal flip, + 2048 vertical flip, + 4096 colour 0 transparent) at (x, y) of the VRAM; a map's entry (column c, row r) is at (mx + 2c, my + r) |
| `PAINT x, y [, c [, b]]` | fills with c (GCOLOR's) the area around (x, y): with b, up to the border of colour b; without it, the area of the colour that is at (x, y); inside CLIP (Esc stops it) |
| `PIXEL(x, y)` | (function) the colour of a point of the drawing page |

```
10 SCREEN 1:P=0:PAGE 0,1:X=0
20 GCLS 0:CIRCLE X,120,30,12:BOX X-10,110,20,20,14
30 PAGE 1-P,P:P=1-P:VSYNC
40 X=(X+2) MOD 320:GOTO 20
```

(Draws on the hidden page and shows it at the frame start, flipping two pages.)

**Tiles.** A sheet of tiles, 32 to a row, drawn or loaded anywhere in the VRAM, and a map of
16-bit entries, one row of the map on each line of the VRAM, built with TPUT (or loaded with
GLOAD: two bytes an entry, the low one first). TILEMAP draws it with the GPU in one command;
changing ox and oy scrolls it a pixel at a time:

```
10 SCREEN 1:PAGE 1,0:BOX 0,0,8,8,5:BOX 8,0,8,8,9:PAGE 0,0
20 FOR R=0 TO 29:FOR C=0 TO 40:TPUT 2*C,960+R,(C+R) AND 1:NEXT:NEXT
30 FOR X=0 TO 7:TILEMAP 0,960,0,240,0,0,320,240,X,0:VSYNC:NEXT:GOTO 30
```

(Two tiles drawn on page 1, a chequered map of 41 × 30 below the pages, scrolled left again
and again.)

**Pictures from the PC.** `tools/assets.py png` turns a picture (PNG, GIF, BMP...: what
Pillow reads) into the files of GLOAD and PLOAD, and puts them on the card (an image of it,
the card itself, or `serial:PORT` while the board runs SERVE) or on the flash (`--flash`): its
colours cut down to 240 from colour 16 (the text's 16 stay; `--first`, `--colors`), the
transparent pixels as colour 0 (the one BLIT leaves out with flag 1), and the rows in as many
files as needed (a file holds 65024 bytes: a 320 × 240 picture is two). It writes the BASIC
that loads it at (X, Y):

```
python tools/assets.py png title.png TITLE emu/build/tang20k/sd.img
PLOAD "TITLE.PAL":GLOAD "TITLE",X,Y,320:GLOAD "TITLE.2",X,Y+203,320
```

## 9. Sound by samples (the Tang Nano 20K)

With the Tang Nano 20K's eight voices ([audio.md](audio.md)): samples of 8 bits with sign,
each played at its own rate, volume and pan, mixed with SOUND and PLAY's square wave. On the
other boards these statements give `?NOT AVAILABLE`.

A sample is a file of signed bytes, put as data (`sdcard.py ... put --data`, as for GLOAD).
SLOAD copies it into a strip of the VRAM kept for the samples (rows 960–1023, 128 KB, below the
four pages), after the ones loaded before, and keeps its place, length and rate in a table: the
program only uses its number, 0–15. Loading a number again reuses its place if the new file
fits there, so a program that loads its samples on each RUN does not use the strip up; NEW
empties it (`?OUT OF MEMORY` when it is full). A sample has up to 64 KB (a file).

| Statement | |
|---|---|
| `SLOAD n, "name" [, hz]` | the file as sample n (0–15), recorded at hz Hz (11025 if not given) |
| `SPLAY v, n [, vol [, pan [, loop]]]` | sample n on voice v (0–7), from the start: volume 0–15 (15), pan −7 (all left) to 7 (all right) (0, the middle), loop 1 to play it again and again (0: once) |
| `SSTOP [v]` | stops voice v, or all of them |
| `SVOL v, vol [, pan]` | a voice's volume and pan, at once (also while it plays) |
| `SRATE v, hz` | a voice's rate, at once: its pitch (twice the sample's rate, an octave up) |
| `SPLAY(v)` | (function) 1 while voice v plays, 0 when it does not |

`tools/assets.py wav` makes the sample from a WAV (8 to 32 bits, mono or stereo): the
channels mixed, at its own rate if it is 32767 Hz or less (otherwise halved until it is;
`--rate` another), `--normalize` to bring the loudest sample to 127; it says the SLOAD:

```
python tools/assets.py wav kick.wav KICK emu/build/tang20k/sd.img --normalize
SLOAD n,"KICK",22050
```

The voices play by themselves while the program carries on. RUN, NEW, Esc and an error stop
them; a program that ends normally leaves them playing (as PLAY's music). The rate goes up to
32767 Hz (the voice plays up to almost 16 times the 48 kHz of the output).

```
10 SLOAD 0,"SD:KICK",22050:SLOAD 1,"SD:LOOP",11025
20 SPLAY 7,1,8,0,1
30 FOR I=1 TO 8:SPLAY 0,0,15,-3:FOR J=1 TO 300:NEXT:NEXT
40 SSTOP
```

(A loop on voice 7 at half volume, in the middle, and a kick on voice 0 a bit to the left,
eight times.)

## 10. Tests

Test `basic` ([sim/basic_check.py](../sim/basic_check.py)): the firmware on a Python model
of the Tang Nano 9K ([sim/tang9k_model.py](../sim/tang9k_model.py): screen, PS/2 keyboard with
interrupts, sound, SPI, flash and SD card), which types and compares the screen: arithmetic, PRINT,
control flow (GOSUB, IF/ELSE, ON, nested FORs with negative STEP), strings and functions,
arrays, DATA, INPUT, line editing and LIST, errors, garbage collection (with strings that
survive several of them), Esc and CONT, screen, PLOT, sound, PLAY and memory, and files (SAVE, LOAD, DIR
and KILL on the flash and the card; RAM: with KILL compacting, a reboot, a full disk and a
broken chain; BANK; DIM BANK; a long program compared byte by byte, a reboot keeping
the media, a corrupted file and a missing card). The `firmware` test
boots it on the Verilog SoC and types over PS/2. Test `emu_sample`
([sim/emu_sample_check.py](../sim/emu_sample_check.py)): the sound by samples on the emulator's
Tang Nano 20K, with a sample on the card: SLOAD, SPLAY at 24000 Hz to the left (the WAV it
records compared sample by sample with the hardware's interpolation), SPLAY(v), a loop with
SVOL, SRATE and SSTOP, the errors, and GLOAD below the pages. Test `emu_gfx`
([sim/emu_gfx_check.py](../sim/emu_gfx_check.py)): TILEMAP of a map built with TPUT (also
scrolled), PAINT in its two forms (up to a border, the area of a colour within a CLIP), GSAVE
and GLOAD, PSAVE and PLOAD, read back with PIXEL and the GPU's palette. Test `assets`
([sim/assets_check.py](../sim/assets_check.py)): `tools/assets.py` (a picture with known colours
and a transparent pixel, a 320 × 240 one in two files, WAVs mixed and halved) and, on the
emulator, PLOAD and GLOAD read back with PIXEL and the GPU's palette, SLOAD and SPLAY.

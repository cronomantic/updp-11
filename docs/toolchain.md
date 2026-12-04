# uPDP-11 — The toolchain and the executables (design, draft)

*[Español](es/toolchain.md)*

*Draft, approved for now: nothing here is built yet. Decisions marked **(to confirm)** are
open; until then they stand as written.*

The micro runs programs that own the whole machine, built by a toolchain of our own: a C
compiler, an assembler, a linker and a librarian, all in C, in this repository. The BASIC
becomes one more program. GCC (pdp11-aout) stays only as an oracle for the compiler's tests.

```
 prog.c --cc11--> prog.s --as11--> prog.o --+
 lib.s  --as11--> lib.o  --ar11--> lib.a  --+--ld11--> prog.px  (executable)
                                                          |
                               emulator (--exec)  <-------+-------> the board (flash, SD, RAM disk)
```

## 1. The parts

| Tool | | Source |
|---|---|---|
| `cc11` | C99 (most of C11) to assembler | ours, starting from the code of chibicc (MIT, its notice kept); its x86-64 code generator replaced by one for the PDP-11 |
| `as11` | assembler: the syntax of `asm11` (docs/programming.md §4), objects or absolute images | ours; replaces `tools/asm11.py` |
| `ld11` | links objects and libraries into an executable; banks | ours |
| `ar11` | libraries (archives of objects) | ours |

All in C11, built with the PC's C compiler as the emulator is (the same requirement), on
Windows and Linux, in [toolchain/](../toolchain) (`src/`, and `build/` for the
executables). The names end in 11 so as not to clash with the system's `as`, `ld`, `ar`
and `cc`. The scripts that build GCC (pdp11-aout) are in [tools/gcc/](../tools/gcc).

**The assembler's switch-over.** `as11` assembles with the same syntax and gives the same
output as `asm11`. Before `asm11` goes, every source of the project (ROM, firmware, tests,
diagnostics, examples) must give byte-identical images and the same symbols with both.
Then `tools/asm11.py` becomes a thin wrapper that runs `as11` with the same interface
(`Assembler(...).run()`), so the 25 Python users of it do not change, and the Python
assembler is deleted.

**`as11` today** (absolute sources; step 2 of §8):

```
as11 [-I dir]... [-o image.bin [--base ADDR --size N]] [-l listing] [--sym file] source.s
```

`-o` writes the image in binary, from the lowest address written to the highest (whole
words, the gaps 0), or the range of `--base` and `--size` (a byte outside it is an error);
`-l` the listing, as `asm11`'s; `--sym` the symbols, `NAME octal` by value. The `.include`
files are looked up next to the file that includes them and then in the `-I` directories
(`sw/include` is not implicit, as it is in `asm11`). [tools/as11.py](../tools/as11.py)
builds it and gives it `asm11`'s interface in Python; `python sim/run.py as11`
([sim/as11_check.py](../sim/as11_check.py)) compares the two on every source of the
project, on the cases of the `asm` test and on random programs: the bytes, the symbols and
their order, the entry address, the listing and the error messages.

## 2. Memory: the program owns the machine

- **Pages 0–6** (000000–157777, 56 KB) are the program's; **page 7** stays on the I/O page
  (devices, screen, ROM), as now.
- `000000`–`000377`: the vectors, set by the program (its start-up code, from `libsys`).
- `000400`–`000777`: the **system area**, the same in every program: the switch stub of the
  loader (§6) and the system block's address. The linker reserves it.
- The program is linked from `001000` by default; the stack starts at `160000` and goes down.
- **Banks**: a program bigger than 56 KB puts some code or data in banks: segments of up to
  8 KB that share a **window page** (the program chooses which, by default page 6). Calls to
  a function in a bank go through a stub the linker makes: it saves the window's frame, maps
  the bank, calls, and puts the frame back. Data in banks are reached through `libsys` calls
  that map them.
- **Physical memory** (248 KB on the Xyloni, 8 MB on the Tang boards): the loader gives each
  program's pages free frames. Some frames are the system's and survive from one program to
  the next: the **system block** (version, keyboard layout, the RAM disk's place, the BASIC
  program kept across a run of another program **(to confirm)**) and the RAM disk.

## 3. Calling convention (C, `libsys` and assembler)

**(to confirm)** Arguments on the stack, the last pushed first (so the first one is at
`2(sp)` on entry); the caller removes them. Results: `r0` (16 bits), `r0:r1` (32 bits, high
word in `r0`), `r0`–`r3` (64 bits); structures through a hidden pointer. `r0` and `r1` are
free for the called function; `r2`–`r5` are kept (`r5` as the frame pointer only where
needed). No `csv`/`cret`: each function saves what it uses. The stack: arguments on it
make variable argument lists and calls from assembler simple; registers for arguments may
come later as an optimization of calls between C functions only.

## 4. Objects: `.o`

Little endian words. A header, the sections, the symbols, the relocations, the names.

```
header   'uP' 'O1', version, number of sections, of symbols, of relocations,
         size of the name table
section  name, size, alignment, flags (code, data, zero-filled; bank n)
symbol   name, section (or absolute, or undefined), value, flags (global, local)
reloc    section, offset, kind, symbol, addend
```

Relocation kinds:

| Kind | The word at the offset becomes |
|---|---|
| `ABS16` | S + A (an address: `.word x`, `#x`, `@#x`, `jmp x`) |
| `PCREL16` | S + A − (P + 2) (the relative modes 67 and 77: `x`, `@x`) |

Branches and `SOB` (8 and 6 bits) are resolved by the assembler inside a section; to
another section or an undefined symbol, `jbr`/`jXX` become `jmp`/the opposite branch over a
`jmp` (as `asm11` does past their reach).

Assembler syntax added to `asm11`'s: `.text`, `.data`, `.bss`, `.psect name` (sections),
`.globl a, b` (global, or external if not defined), `.bank n` (the section goes to bank n).
Without any of them the source is absolute, as today (`.=`, `.end`), and `as11` gives an image.

## 5. Executables: `.px`

```
header   'uP' 'X1', version, flags, entry, stack top, number of segments, sum of the words
segment  virtual address, size in the file, size in memory (the rest zero-filled),
         bank (0: resident; n: bank n), offset in the file
```

Flags: what it needs (EIS, the GPU, the audio device, 23-bit mapping): the loader refuses
a program the machine cannot run. Resident segments go to pages 0–6; banked ones are loaded
into frames of their own and mapped into the window page when used. On the flash, the SD
card and the RAM disk an executable is a file of a new kind (`uPX1` in the slot header,
shown as `PROG` by DIR).

## 6. Loading and switching programs

- **Power-up**: the ROM is not touched (964 of its 1024 bytes are used). It still copies an
  image from the flash and runs it, as now; that image is the BASIC's executable turned into
  the ROM's format by a tool.
- **`exec(name)`** in `libsys` (the BASIC's `RUN "name"` on a program file, and any program):
  it reads the executable into free frames through a spare page, checks its sum and its
  flags, writes into the new page 0 frame the switch stub of the system area, and jumps to
  that stub, which loads the seven KISARs at once and jumps to the entry. The stub is at the
  same address in both programs, so it keeps running across the switch.
- **`exit(code)`**: back to the BASIC (its executable, from the flash), which finds its
  program where it left it in the system block **(to confirm)**.
- **The emulator**: `--exec prog.px` loads an executable the same way (and the GUI, from a
  menu), with the same checks.

## 7. `libsys`: the firmware as a library

The firmware's parts become modules any program links (only those it uses): the console
(screen and the full-screen editor), the keyboard, the files (flash, SD card, RAM disk),
the extra memory, the sound (SOUND, PLAY), the GPU's graphics, the samples, and `exec` /
`exit`. Each one has an entry for C (the convention of §3) and is the one the BASIC uses: a
single copy of each driver. The EMT services go away with the resident firmware **(to
confirm: or kept as a compatibility module)**.

## 8. The order of the work

1. The formats (this document, then their exact layout in a header shared by the tools).
2. `as11`: the `asm11` syntax and absolute images, byte for byte as `asm11` (**done**); then
   the switch-over.
3. Objects, `ld11` and `ar11`; the sections, globals and relocations in `as11`.
4. `libsys` out of the firmware; the BASIC as an executable; the boot image from it.
5. The loader: `exec`/`exit` in `libsys`, the system area and block, the emulator's `--exec`.
6. `cc11`: chibicc's front end at 16 bits (`int` 16, `long` 32, `long long` 64, pointers 16),
   the PDP-11 code generator (registers, autoincrement, `SOB`, EIS), the C library on
   `libsys`, then the optimizer.

Tests at each step: the assembler against `asm11` on every source; the linker on programs
split into objects against the same program in one piece; the compiler against GCC
(random programs compiled by both, run on the ISA model, the same results) and on its own
test programs; the loader on the emulator and in the SoC simulation.

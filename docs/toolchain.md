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

**The assembler's switch-over (done).** `as11` assembles with the same syntax and gives the
same output as the Python assembler `asm11` did: every source of the project (ROM, firmware,
tests, diagnostics, examples), the cases of the `asm` test and 15,000 random programs gave
the same bytes, symbols and their order, entry address, listing and error messages with
both. Then `tools/asm11.py` became a thin wrapper that builds `as11` and runs it with the
same interface (`Assembler(...).run()`), so its Python users did not change, and the Python
assembler was deleted. The test `asm` now tests `as11`.

**`as11` today** (absolute sources; step 2 of §8):

```
as11 [-I dir]... [-o image.bin [--base ADDR --size N]] [-l listing] [--sym file] source.s
```

`-o` writes the image in binary, from the lowest address written to the highest (whole
words, the gaps 0), or the range of `--base` and `--size` (a byte outside it is an error);
`-l` the listing, as `asm11`'s; `--sym` the symbols, `NAME octal` by value. The `.include`
files are looked up next to the file that includes them and then in the `-I` directories
(`sw/include` is not implicit; [tools/asm11.py](../tools/asm11.py) adds it).

## 2. Memory: the program owns the machine

- **Pages 0–6** (000000–157777, 56 KB) are the program's; **page 7** stays on the I/O page
  (devices, screen, ROM), as now.
- `000000`–`000377`: the vectors, set by the program (its start-up code, from `libsys`).
- `000400`–`000777`: the **system area**, the same in every program: the switch stub of the
  loader (§6) and the system block's address. The linker reserves it.
- The program is linked from `001000` by default; the stack starts at `160000` and goes down
  (`120000` with banks).
- **Banks** (**done**): a program bigger than 56 KB puts some of its code in banks, segments
  of up to 8 KB that share **page 6, the window** (140000–157777): the code of the objects
  after `ld11 --bank n` goes to bank n (§4). A call to a function of a bank from outside it,
  or its address taken, goes through a stub the linker makes: it saves the window's frame,
  maps the bank, calls, and puts the frame back. The data and the libraries stay resident. With
  banks the stack starts at `120000` and the resident part ends below it: page 5 is libsys's
  window into the extra memory (the RAM disk, `BANK`, the loader), so neither the stack nor
  anything an interrupt touches can be there. Without banks too, libsys and `crt0` must end
  below `120000`, as they run or are touched while page 5 is on another frame (the linker
  refuses it otherwise): the program's own code and data may go on into pages 5 and 6, but a
  program with more than about 40 KB of code puts some of it in banks.
- **Physical memory** (8 MB on the boards): the loader gives each
  program's pages free frames. Some frames are the system's and survive from one program to
  the next: the **system block** (version, keyboard layout, the RAM disk's place, the BASIC
  program kept across a run of another program **(to confirm)**) and the RAM disk.

## 3. Calling convention (C, `libsys` and assembler)

**(confirmed: [cc11.md](cc11.md) §3)** Arguments on the stack, the last pushed first (so the first one is at
`2(sp)` on entry); the caller removes them. Results: `r0` (16 bits), `r0:r1` (32 bits, high
word in `r0`), `r0`–`r3` (64 bits); structures through a hidden pointer. `r0` and `r1` are
free for the called function; `r2`–`r5` are kept (`r5` as the frame pointer only where
needed). No `csv`/`cret`: each function saves what it uses. The stack: arguments on it
make variable argument lists and calls from assembler simple; registers for arguments may
come later as an optimization of calls between C functions only.

## 4. Objects: `.o`

The exact layout of the three formats is in [toolchain/src/obj.h](../toolchain/src/obj.h),
shared by the tools. Little endian, as the PDP-11 keeps them; the names go in a string table.

```
header       32 bytes: "uPO1", version 1, flags, the number of sections, symbols and
             relocations, the entry (.end: its section and offset), the strings' size
sections     16 bytes each: name, size, alignment (2), flags (code, data, bss), where its
             data is in the file (none for bss)
symbols      12 bytes each: name, section (or absolute, or undefined: external), value
             (its offset in the section), flags (global, weak)
relocations  8 bytes each: section, offset, kind, target (a symbol, a section, or none)
strings, then the data of each section
```

The relocations (decided: symbol ± constant only; another kind is added when a real case
needs it, e.g. the low or high byte of an address). The constant (the addend) is kept in the
word itself:

| Kind | The word at the offset becomes |
|---|---|
| `ABS16` | S + word (an address: `.word x`, `#x`, `@#x`, `x(R)`) |
| `PCREL16` | S + word − (P + 2) (the PC-relative modes 67 and 77: `x`, `@x`, and the `jmp` of a long jump; P is the word's address) |

S is the final address of the target: an external symbol, a section of the same object (the
word holds the offset in it plus the constant), or none (an absolute address reached
PC-relative from a relocatable section).

**The assembler with objects.** A source that uses `.text`, `.data`, `.bss`, `.psect`,
`.globl` or `.weak` anywhere is an object one (`as11 -o file.o`); without them it is
absolute, as before, and `as11` gives an image.

| | |
|---|---|
| `.text`, `.data`, `.bss` | the sections of code, data and zero-filled data (it starts in `.text`); each has its own location counter |
| `.psect name [, code \| data \| bss]` | a section of another name (code by default) |
| `.globl a, b` | these names are global: defined here, the other objects see them; not defined here, they are external |
| `.weak a` | global and weak: defined here, a definition that gives way to one that is not weak; not defined here, a reference that pulls nothing from a library and is 0 if nothing defines it |
| `.case` | from here on the symbols keep their case (`Foo` and `foo` are two); before it, and in a source without it, they go to upper case. cc11 writes it at the top of every file (C names) |
| `a = b` | an alias in the object: `a` is `b` (with `.globl a`, the others see it) |
| `x`, `x+4`, `x-2` | a symbol of another section or external, plus or minus a constant: a relocation |
| `y-x` | two symbols of the same section: a number |
| `jsob r, label` | `sob` if the target is within reach (behind, up to 63 words), else `dec r` and `jne label` (cc11 writes it) |
| `br`, `bne`..., `sob` | only inside their section (an error otherwise); `jbr`, `jne`... to another section or an external take the long form (the `jmp` goes PC-relative) |
| `.byte`, `.blkw`, `.rept`, `.if`, `mark`, `emt`... | they take numbers: an address there is an error |
| `.bss` | only `.blkw`, `.blkb`, `. = .+n` and labels |
| `. = .+n` | in a section, `.` moves within it |
| `.end x` | the entry, in this object |

The listing marks the relocated words with `'` and gives the section of each symbol, the
externals and the sizes of the sections. The banks are the linker's (`--bank`, below): the
assembler knows nothing of them.

**The linker**, [ld11](../toolchain/src/ld11.c):

```
ld11 [-o prog.px] [--base ADDR] [--stack ADDR] [--entry NAME] [-M map] [--sym file]
     [--defsym NAME=VALUE]... file.o... lib.a... [--bank N file.o...]...
ld11 --bin -o image.bin [--base ADDR] [--size N] file.o...
```

The sections of the same name are put together (each object's piece on a word) in the order
they first appear: code first, then data, then bss, one block from `--base` (001000 by
default). The members of the libraries are taken if they define something still undefined,
again until nothing more is needed. A `.px` must end below 160000. `--bin` writes the image
as it goes in memory (without the bss), padded to `--size` if given: a ROM or a firmware
from objects. `-M` the map (where each piece went, the globals by address), `--sym` every
symbol for the debugger. `--defsym NAME=VALUE` defines a global when linking: `VALUE` a
number, or another global (an alias, as picolibc chooses its `printf`: what refers to NAME
gets the other, taken from a library if something wants NAME). A weak definition gives way
to one that is not weak (two weak ones: the first stays), and a weak reference pulls
nothing. Errors: a symbol undefined or defined twice, two entries, a program that does not
fit.

**Banks** (`--bank N`, 1–48; `--bank 0`: resident again). The code sections of the objects
after `--bank N` go to bank N, from 140000 up to 157777 (8 KB at most); their data and BSS
stay resident, and so do the libraries (a library after `--bank N` is an error). The banks go
1, 2, 3... without a gap, and each is a segment of the `.px` (§5). The resident part (its
code, the bank calls, every object's data, the bank calls' stack, the BSS) must end below
120000, where the stack starts (`--stack`: 120000 at most). A call to a function of a bank
from outside the bank, and any absolute address of one (a pointer: `#f`, `.word f`), go to a
**stub** of 8 bytes in the resident part, `jsr r0,@#__bkcall; .word f, 2 × bank`; a call
inside a bank is direct. `__bkcall` puts the return address and the window's frame (KISAR6)
on a stack of its own (64 calls inside each other; past that a `bpt`), maps the bank (its
KISAR6 value from the loader's table at 000600, [loader.md](loader.md) §3) and goes to the
function with every register and the stack as a direct call leaves them; on the way back
`__bkret` puts the window's frame back, keeping the C flag (only `mov`: an assembler routine
that answers in C still works through a stub; N, Z and V do not come back). So a pointer to
a function of a bank works from anywhere (qsort's comparison, a callback). A function is a
named symbol: a global, or a local one such as a C `static` function; cc11's labels (`L.N`)
and the assembler's local ones (`n$`) are not, and an address of one stays the label's (a
computed `goto`'s table works inside its bank). Errors: a jump or a reference to a bank from
outside it that is not a call of one of its functions (`jsr pc, f+2`), the entry in a bank,
a bank over 8 KB, a gap in the banks, `--bin` with banks; with banks or without them, a piece
of libsys (a member of a `libsys.a`) or of `crt0.o` past `117777` (§2). Not allowed: an interrupt routine
in a bank (an `rti` through `__bkret` would spoil the PSW), and a `longjmp` out of a call
through a stub (its entry stays on the bank calls' stack). The map lists the stubs and what
each bank holds.

**The librarian**, [ar11](../toolchain/src/ar11.c): `ar11 c lib.a a.o b.o` (create),
`ar11 t lib.a` (the members and their globals), `ar11 x lib.a [member...]` (extract). The
library keeps whole objects and an index of the globals they define (a weak one may be in
two members, the other names only in one). `ar11 s out.a lib.a` copies a library with only
the symbols a link needs, the globals and the externals used: `libsys.a` is a third of the
size, since every module of it carries the SoC's constants. It is the `LIBSYS.A` that the
machine's own assembler links with (`sw/utils/asm`); `ld11` gives the same program with it,
but `--sym` does not know the local symbols.

`tools/asm11.py` builds the three (`asm11.tool("ld11")`); the test `ld`
([sim/ld_check.py](../sim/ld_check.py)) links random programs split into 2 to 4 modules and
compares them with the same program in one piece, byte for byte, runs calls and long
jumps between modules on the ISA model, and checks `.case`, `.weak` and `--defsym`, and the
banks: their segments, the stubs and the direct calls, and their errors (they run in the
tests `exec`, `cc11px` and `bigfile`).

## 5. Executables: `.px`

```
header    16 bytes: "uPX1", version 1, flags (what it needs), entry, initial SP, the number
          of segments, the sum of the words of their data
segments  12 bytes each: virtual address, size in the file, size in memory (the rest
          zero-filled), bank (0: resident), where its data is in the file
```

`ld11` writes one resident segment (the bss is the part of it not in the file), then one for
each bank, in order: at 140000, bank n.

Flags: what it needs (EIS, the GPU, the audio device, 23-bit mapping; `ld11 --needs`, none
by default): the loader refuses a program the machine cannot run. Resident segments go to
pages 0–6; the banks into frames of their own, which the stubs map into page 6
([loader.md](loader.md) §2). On the flash, the SD card and the RAM disk an executable is a
file of its own kind (`uPX1` in the slot header, shown as `PROG` by DIR); one longer than a
slot goes on into the next ones ([basic.md](basic.md) §7).

## 6. Loading and switching programs

- **Power-up**: the ROM is not touched (964 of its 1024 bytes are used). It still copies an
  image from the flash and runs it, as now; that image is the BASIC's executable turned into
  the ROM's format by [tools/firmware.py](../tools/firmware.py) (`px_words`: resident segments
  only, the bss as zeros; the ROM does not set SP, so the program's start does).
  **(done)**
- **`exec`** in `libsys` (the BASIC's `RUN "NAME"` on an executable, and any program): it
  reads the executable into seven free frames through page 5, checks its sums and its flags,
  writes into the new page 0 frame the switch stub and the system block, and jumps to that
  stub, which maps the seven frames and jumps to the entry. The stub is at the same address
  in both programs, so it keeps running across the switch. **(done)**
- **`exit`**: back to the caller, whose frames were not touched: the BASIC goes on after its
  `RUN "NAME"` with its program and variables. **(done)**
- **The emulator**: `--exec prog.px` loads an executable the same way (and the GUI, *File >
  Run executable…*), with the same checks. **(done)**

The reference: [loader.md](loader.md).

## 7. `libsys`: the firmware as a library

The firmware's parts become modules any program links (only those it uses): the console
(screen and the full-screen editor), the keyboard, the files (flash, SD card, RAM disk),
the extra memory, the sound (SOUND, PLAY), the GPU's graphics, the samples, and `exec` /
`exit`. Each one is the one the BASIC uses: a single copy of each driver.

Decided (2026-12-04): the entries keep the register convention of today (arguments and
results in `r0`/`r1`), the one the BASIC uses, and report their errors with a code through a
vector, `sys_err`, which the program sets ([libsys.md](libsys.md) §1); the entries for C (§3)
come as thin wrappers with `cc11` (step 6). The EMT services stay as a compatibility module,
`emt.s`, which the BASIC links: machine code called with `SYS` can still use them.

**Step 4a.** The firmware is split along its files, in [sw/libsys/](../sw/libsys/) and
[sw/basic/](../sw/basic/). Linked in the old order, the image was byte-identical to the old
firmware on the three boards; the boot image is now the BASIC's objects with `libsys.a`
([firmware.md](firmware.md)). A libsys module keeps its code in `<module>.s`, which absolute
programs can still `.include` (the 6502 converter's support does), and its object in
`obj/<module>.s`, whose `.globl` are its interface.

**Step 4b.** The drivers that were inside the BASIC's statements of sound, extra memory,
graphics and samples are libsys's `sound.s`, `xmem.s`, `gfx.s` and `samples.s`; the BASIC's
`bplay.s`, `bxmem.s`, `bgfx.s` and `bsample.s` only read the statements' arguments.
`stcore.s` and the new modules report their errors through `sys_err` instead of jumping to the
BASIC's (`e_device`...); no libsys module refers to the BASIC any more. The entries, their
registers and their errors: [libsys.md](libsys.md).

## 8. The order of the work

1. The formats (this document, then their exact layout in a header shared by the tools).
2. `as11`: the `asm11` syntax and absolute images, byte for byte as `asm11`, and the
   switch-over (**done**).
3. Objects, `ld11` and `ar11`; the sections, globals and relocations in `as11` (**done**;
   the banks too, §4).
4. `libsys` out of the firmware; the BASIC as an executable; the boot image from it
   (**done**: 4a the split along the files; 4b the drivers of the mixed files to libsys, §7;
   the BASIC linked into `basic.px` and the boot image made from it, §6).
5. The loader: `exec`/`exit` in `libsys`, the system area and block, the emulator's `--exec`
   (**done**, with the banks: [loader.md](loader.md)).
6. `cc11`: chibicc's front end at 16 bits (`int` 16, `long` 32, `long long` 64, pointers 16),
   the PDP-11 code generator (registers, autoincrement, `SOB`, EIS), the C library on
   `libsys` and C programs as executables (a small library of our own, **done** to 6d), then
   the optimizer (6e, **done**), then picolibc (6f, **done**): [cc11.md](cc11.md).

Tests at each step: the assembler against `asm11` on every source; the linker on programs
split into objects against the same program in one piece; the compiler against GCC
(random programs compiled by both, run on the ISA model, the same results) and on its own
test programs; the loader on the emulator and in the SoC simulation.

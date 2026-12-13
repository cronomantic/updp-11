# uPDP-11 — The loader: running executables

*[Español](es/loader.md)*

*Step 5 of the toolchain ([toolchain.md](toolchain.md) §2, §5, §6, §8): the reference of the
loader, [sw/libsys/exec.s](../sw/libsys/exec.s).*

An executable (`.px`, linked by `ld11`) runs from the BASIC, `RUN "NAME"`, owning the whole
machine, and comes back to the BASIC when it ends, with the BASIC's program and variables as
they were. The emulator runs one straight away, `--exec prog.px`. For that there is a file
kind for executables, the loader (`exec`, in libsys), the way back (`exit`), the system area
and the system block that the two programs share, and the tools to put an executable on the
card, the flash or the RAM disk.

## 1. Executables as files

An executable is a file of a third kind: the slot header's magic is `uPX1` (the BASIC's
programs are `uPB1`, data `uPD1`, docs/basic.md §7), and its bytes are the `.px` as `ld11`
wrote it. A file longer than a slot goes on into the next ones ([basic.md](basic.md) §7): a
program with banks may be longer than 64 KB. `DIR` shows it as `PROG`. On the PC, `tools/sdcard.py put` (and
`tools/flash.py basic put`) recognizes a `.px` by its first bytes and writes it as `uPX1` (on
the card, a card image or a flash image), and `get` takes it out as it is. The BASIC does
not make executables: it runs them and deletes them (`KILL`).

`ld11 --needs eis,gpu,audio,map23` puts in the `.px` what the program needs (none by
default: it runs anywhere); the loader refuses it on a machine without it.

## 2. Memory while a program runs

```
physical frames (8 KB):
  0-6        the BASIC (its pages 0-6, untouched while the program runs)
  7 up       the RAM disk (from the bottom), then free frames
  ...        the program's 7 frames: the highest free ones below rd_top and below 4 MB
  rd_top up  the BASIC's big arrays (DIM BANK), untouched
```

The program gets **7 frames of its own** (its pages 0–6), the highest free ones between the
RAM disk and `rd_top`, and below 4 MB (frame 512: so no MAPX register changes at the switch,
on the boards with 23-bit mapping). Nothing of the BASIC is moved or saved: its frames 0–6,
its big arrays and the RAM disk stay where they are, so going back costs nothing. The price:
56 KB of free memory, which the boards have plenty of. `ER_MEM` if there is no room.

A program with **banks** (`ld11 --bank`, [toolchain.md](toolchain.md) §4) gets one more frame
for each, right above its seven, all of them together: bank n is frame 7 + n of its own (the
first is frame 0). The loader writes their KISAR6 values into the bank table at 000600 (§3),
where the linker's bank calls take them; page 6 starts on the program's own frame 6.

The program's own view is the one of [toolchain.md](toolchain.md) §2: pages 0–6 its own,
page 7 the I/O page, the system area at 000400–000777. Its RAM disk calls (libsys's `rd_*`)
see the same RAM disk, and its `rd_top` is the bottom of its own frames (its `xm_init` takes
it from the system block, and keeps the mapping it was given), so the files it writes never
reach its frames or the BASIC's arrays. A program may run another one the same way: its
child gets the highest free frames below the program's own.

## 3. The system area and the system block

The 512 bytes at 000400–000777 of each program's page 0. The linker already leaves them out
(`--base` 001000); the program must not write there.

| Address | Size | |
|---|---|---|
| 000400 | 64 bytes | the **switch stub**: maps the 7 frames of a table and jumps to an entry with a given SP |
| 000500 | 64 bytes | the **system block**, below |
| 000600 | 96 bytes | the **bank table**: bank n's KISAR6 value at 000600 + 2(n−1), 48 banks at most (the linker's bank calls) |
| 000740 | 32 bytes | the loader's: the stub's table |

The system block (written by the loader into the program's frame 0; `SA_*` and `SB_*` in
`libsys.mac`):

| Offset | | |
|---|---|---|
| +0 | `uPS1` | it is valid (`sys_blk`: C = 0) |
| +4 | the parent's frames: KISAR0–6, then MAPX0–6 (0 without 23-bit mapping) | where to go back |
| +32 | the parent's SP and where it goes on (0: no parent) | |
| +36 | the exit code | written by `exit` |
| +38 | `rd_top` for this program (0: all the RAM disk's) | the bottom of its frames, in RAM disk blocks |
| +40 | the keyboard layout (`kb_layout`, which `k_init` takes) | the BASIC's choice survives |
| +42 | the name of the program (16 bytes) | for its own use |

No parent (the program started by the emulator's `--exec`): +34 is 0, and `exit` goes to the
ROM. The BASIC is the first program (the ROM starts it): its start clears the block.

## 4. `exec` and `exit` (libsys, `exec.s`)

| Entry | In | Out |
|---|---|---|
| `exec` | the file named `stname` (`st_sname`) | when the program exits: C = 0, R0 its exit code (R1–R5 and the PSW kept); C = 1 if there is no such file; `ER_BADFILE` (not an executable, a bad header or sum, a segment out of 001000–157777; a bank not the next one, or not at 140000–157777; with banks, a resident part that does not end below 120000), `ER_UNAVAIL` (it needs what this machine lacks), `ER_MEM` (no 7 free frames, and one for each bank) |
| `exit` | R0 the exit code | to the parent; without one, to the ROM (the BASIC boots again from the flash) |

`exec`:

1. Finds the file; reads the `.px` header and its segment table (into its own data, not the
   system area: a caller with banks has its bank table there) and checks the flags against
   the machine (`GPU_CMD`, `AUDIO_CSR`, `MAPX` in `updp11_soc.mac`; EIS always); closes it,
   takes the frames (7 and the banks') and opens it again.
2. Zeroes the frames and reads each segment into them through page 5 (a bank into its
   frame), adding its sum as it goes; the `.px` sum and the file's must match.
3. Writes the switch stub, the system block (the caller's frames, SP and the address to go
   back to, `rd_top`, the layout, the name) and the bank table into the new frame 0.
4. With priority 7, turns off the interrupts libsys turns on (the keyboard's and the VGA's
   frame interrupt: the program's vectors are not set yet) and jumps to the stub at its own
   000400. The stub loads KISAR1–6 (and MAPX1–6) from the table, then KISAR0 (the next
   instruction comes from the same stub, at 000400 of the program's frame 0), sets SP from
   the `.px` header and jumps to its entry, still at priority 7.

The stub of every program in a chain is the first one's: `exec` writes its own 000400 only
when it is the first program (no system block, or one with no parent), and copies its
000400 into the new frame. Both sides of a switch run the same instructions.

`exit`: with a parent, writes the exit code in its own system block, turns off the same
interrupts and runs the stub with the parent's frames, SP and return address (they are the
stub's table, in the block); `exec` comes back to its caller with the code in R0. A program
that turns on other interrupts turns them off before it exits.

The program's start (its first instructions, as `start.s` of the BASIC): its vectors, the
devices it uses (`p_init`, `k_init`, `snd_init`...), `xm_init` if it uses the extra memory.
At step 6 this is the C start-up (`crt0`), with `exit(main())`.

## 5. The BASIC

- `RUN "NAME"`: a `uPX1` file runs (`exec`); a `uPB1` one is loaded and run (as LOAD, then
  RUN); a data file gives BAD FILE.
- When the program ends, the BASIC goes on after its `RUN "NAME"`, as after any statement:
  the next statement or line of its program, or READY in direct mode. It puts back what the
  program may have changed in the devices: the screen in text mode, cleared with the
  BASIC's colour, the keyboard, the sound and the samples stopped, the GPU's page and clip.
  Its memory and its vectors are as it left them.
- `EXITCODE`: the exit code of the last executable it ran (0 at first).

## 6. The emulator

`--exec prog.px`: after the reset, instead of letting the ROM boot the BASIC, the emulator
puts the `.px` into frames 0–6 (zeroed first), the mapping on with every page on its own
frame, a system block with no parent, SP and PC from the header, priority 7. `exit` then goes
to the ROM, which boots the BASIC from the emulated flash. The same checks as `exec` (magic,
sum, flags against the machine), with an error message and exit status 2. The GUI: *File >
Run executable…* does the same (a reset first).

## 7. Not done

- An executable from the flash at power-up instead of the BASIC.
- Esc to kill a program: the keyboard is the program's (its `kb_isr`); only the reset button
  stops one that hangs (and the BASIC boots again, its program lost).
- Passing arguments to a program (a command line in the system block).

## 8. Tests

`exec` ([sim/exec_check.py](../sim/exec_check.py)), on the emulator's Tang Nano 9K and Tang
Nano 20K (23 bits): a small program in assembler linked with libsys, put on
the emulated card; a BASIC program with variables does `RUN "SD:PROG"`; the program prints,
writes a file on the RAM disk and exits with code 3; back in the BASIC, its program and
variables are there, `EXITCODE` is 3, the file is on the RAM disk. A program that runs
another one (`EXITCODE` 13). A program with two banks: a function of bank 1 calls one of
bank 2, it runs PROG, then calls bank 2 again (its bank table untouched; `EXITCODE` 28). The
errors: a bad sum, a flag the board lacks, no room
(`ER_MEM`), a data file, no file. `--exec` of the same program: its `exit` boots the BASIC;
`--exec` of one the machine cannot run: status 2.

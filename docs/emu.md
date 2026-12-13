# uPDP-11 — Emulator

*[Español](es/emu.md)*

[emu/](../emu) is a PC emulator of the uPDP-11 SoCs, written in C with SDL3. It runs the
same machine that [tools/socgen.py](../tools/socgen.py) generates in Verilog: the machine
comes from the same TOML description, so the emulated Tang Nano 9K boots the same ROM, the same
firmware from its flash and the same BASIC.

```
emu/build/gui/updp11gui                 # the desktop application (§7): the profile of the last time
emu/build/updp11emu tang20k             # the command line one, on the Tang Nano 20K profile
emu/build/updp11emu pdp11_classic       # the classic profile: console in the terminal
python tools/emu.py --gui               # (development) build everything, then the application
python tools/emu.py --program game.bas  # (development) the Tang Nano 9K, typed into the BASIC and run
```

The machine is a **profile** (§2): the hardware of a SoC description and its compiled images
(the ROM, the font, the firmware), which the emulator only reads; it assembles nothing. The
**desktop application** (§7, Qt 6) is the one for people: the profile chosen from a menu, the
screen with menus, the SD card and the flash chosen from the menus or dropped on the window,
BASIC programs loaded and run, the serial console in its own window and the debugger in
panes. The command line emulator (§2–§4) is the same core, for the tests and the scripts.

## 1. How it is built

| Part | File | |
|---|---|---|
| CPU | [cpu.c](../emu/src/cpu.c) | functional, a translation of [model/pdp11_isa.py](../model/pdp11_isa.py) (with EIS) |
| Machine | [machine.c](../emu/src/machine.c) | bus, mapping registers (18 bits), ROM, RAM, interrupt controller, cycle scheduler |
| Devices | [devices.c](../emu/src/devices.c), [periph.c](../emu/src/periph.c), [serial.c](../emu/src/serial.c) | DL11, KW11-L, SWR, GPIO, timer, VGA, PS/2, sound, SPI, I²C, each after its RTL; the 2D GPU and its blitter ([gpu.md](gpu.md) §7); the sound by samples ([audio.md](audio.md) §7) |
| Media | [storage.c](../emu/src/storage.c) | configuration flash (W25Q128JV) and SD card in SPI mode, on image files |
| Board | [board.c](../emu/src/board.c) | what the board connects (the `[emulator]` section), and the peripherals test bench |
| Window | [frontend.c](../emu/src/frontend.c) | SDL3: screen, keyboard, sound, LEDs |
| Debugger | [debug.c](../emu/src/debug.c), [dis.c](../emu/src/dis.c) | console, disassembler, profiler |
| Profiles | [profile.c](../emu/src/profile.c) | a profile by name, its images and its data directory (§2) |
| Images | [tools/images.py](../tools/images.py) | builds the compiled images of the profiles (`build/<profile>/`) |
| Launcher | [tools/emu.py](../tools/emu.py) | for development: builds the emulator and the images, and starts it |
| Cycle model | [cc_fetch.c](../emu/src/cc_fetch.c), [cc_decode.c](../emu/src/cc_decode.c), [cc_core.c](../emu/src/cc_core.c), [cc_mem.c](../emu/src/cc_mem.c), [machine_exact.c](../emu/src/machine_exact.c) | exact mode: the RTL of the core, the cache and the serial SRAM translated to C |

**The machine file.** socgen writes, next to the Verilog, a `.emu` file with everything
resolved (addresses, vectors, priorities, interrupt order) plus what the board connects,
from the `[emulator]` section of the description ([socgen.md](socgen.md) §2):

```
spi spi0 base=0176020 vector=0310 priority=4 irq=5 cs=2 attach=sd,flash
```

and the paths of the profile's compiled images, relative to the file (§2). The ones of the
repository are in [emu/socs/](../emu/socs). `--set name.key=value` changes one value when
starting (`--set soc.clock_hz=31250000`).

**Timing: two modes.** By default (fast mode, about 100 MHz of emulated clock, four times the
board) the CPU is the functional one and each instruction costs what the exact mode measured
for its shape: its class and phase vector in the decoder (which fix its micro-ops), whether a
branch was taken, the data-dependent time of the EIS unit, and the memory: a model of the
cache tags charges each miss (clean or with a dirty victim) and each uncached access. The
costs come from [tools/ccalib.py](../tools/ccalib.py), which runs real workloads (the BASIC of
the Tang Nano 9K, the classic monitor, the diagnostics and the random programs) in exact mode with
`--calibrate` and writes [emu/src/ct_table.c](../emu/src/ct_table.c): one table for machines
with the cache and the serial SRAM and one for block RAM (a slow uncached access drags the
pipeline, so the cost of a shape depends on the memory system), plus a correction for the
fetch ahead of the real core that the functional CPU does not see. The error in cycles per
instruction against the exact mode is under 0.4 %, also on programs that were not used to
calibrate (`python tools/ccalib.py --check`). The devices count real cycles. With
`--exact` the machine runs on the **cycle model**: the RTL of the core
(`updp11_core_unified`: prefetch queue, PD/SQ decoder, RR/EX/MEM/WB, forwarding, branch
prediction, EIS, arbiter), the mapping registers, the cache and the serial SRAM controller,
translated to C register by register; the devices see every access on the cycle the
hardware does it. It takes the same number of cycles as the RTL (the `cc` test, §5), at
about 4–5 MHz of emulated clock.

## 2. Profiles and images

A **profile** is a SoC description, `socs/<profile>.toml` (`tang9k`, `tang20k`,
`primer20k`, `pdp11_classic`). Its machine file, `emu/socs/<profile>.emu`, says which
hardware the emulator puts together and names the profile's **compiled images**, the same
ones the board uses:

```
soc updp11_soc_tang20k clock_hz=50400000 profile=tang20k toml=socs/tang20k.toml
rom rom base=0174000 kb=1 file=monitor image=../../build/tang20k/rom.bin sym=../../build/tang20k/rom.sym
firmware fw image=../../build/tang20k/firmware.img sym=../../build/tang20k/fw.sym address=0x200000 flash_size=0x800000
vga vga ... font_image=../../build/tang20k/font.bin
```

[tools/images.py](../tools/images.py) builds them in `build/<profile>/` (all the profiles,
or the ones named; again only when a source is newer):

```
python tools/images.py            # every profile
python tools/images.py tang20k
```

| File | |
|---|---|
| `rom.bin` | the ROM, assembled from the source of the `[emulator]` section with the SoC's symbols |
| `font.bin` | the VGA font ([sw/font/font8x8.txt](../sw/font/font8x8.txt)), 2,048 bytes |
| `firmware.img` | the firmware with its header ([tools/firmware.py](../tools/firmware.py)), as it goes on the board's flash |
| `rom.sym`, `fw.sym` | their symbols, for the debugger; `rom.lst`, `fw.lst`, the listings |
| `cc11/` | cc11's run-time for the board's C programs ([tools/cc11lib.py](../tools/cc11lib.py), [cc11.md](cc11.md) §5); not the emulator's |

The emulator only reads them; a missing one is an error that says how to build it. What
changes while it runs lives in the profile's **data directory**, `emu/build/<profile>/`:

- the configuration flash, `flash.img` (16 MB, kept between runs): the firmware image is
  written into it at every start, at the address of the description (`0x200000`; its 256 KB
  erased first), as [tools/flash.py](../tools/flash.py) does on the board; the BASIC
  programs saved there stay;
- the SD card, `sd.img` (32 MB, created the first time).

**The command line**: `updp11emu [options] profile` (or a `.emu` path). The options change
the profile's images: `--rom FILE`, `--font FILE`; `--flash FILE` uses that flash as it is
(no firmware written into it); `--sd FILE` another card, `--nosd` the slot empty.

**The launcher** [tools/emu.py](../tools/emu.py) is a shortcut for development:
`tools/emu.py [profile] [options]` (`tang9k` by default) builds the emulator in `emu/build/`
with the host C compiler (MSYS2 ucrt64 gcc on Windows; with SDL3 if it is there, otherwise
without a window) and the profile's images, then starts it with the options; it also turns
`--keys` and `--program` into PS/2 bytes.

| Option | |
|---|---|
| `--headless` | no window |
| `--scale N` | window of N × 640 × 480 (2) |
| `--fast` | do not hold back to real time |
| `--seconds S` | end after S seconds of emulated time |
| `--input FILE`, `--type TEXT` | type on the console (DL11); `\n` is Enter |
| `--serial-in FILE`, `--serial-out FILE` | the file on the console as it is (binary: a program talking to the machine, as `sdcard.py` to SERVE), and what the machine sends on it, to a file |
| `--tcp PORT` | the console also on TCP port PORT of this machine (127.0.0.1 only), as through a serial cable: a program that connects types as it is and gets what the machine sends; one at a time. With `sdcard.py serial:socket://localhost:PORT`, the files of the emulated card through SERVE ([basic.md](basic.md) §7) |
| `--ps2 BYTES` | bytes for the PS/2 keyboard, in hexadecimal (`P`: a 300 ms wait) |
| `--keys TEXT` | (launcher) type on the PS/2 keyboard (Spanish layout, the firmware's); waits 0.9 s for the boot |
| `--rom FILE`, `--font FILE` | instead of the profile's images |
| `--flash FILE`, `--sd FILE`, `--sdsc`, `--nosd` | other images; an SDSC card; no card |
| `--swr N` | switch register |
| `--screen`, `--shot FILE.bmp`, `--wav FILE` | at the end, the screen as text or as a picture (with a GPU, its bitmap under the text); record the sound (in stereo with an `audio` device: its mix) |
| `--exec FILE.px` | run an executable instead of booting: loaded as libsys's `exec` does it ([loader.md](loader.md) §6; its banks into the highest frames below 4 MB); its exit boots the BASIC from the flash. Status 2 if the machine cannot run it |
| `--load FILE@ADDR`, `--dump FILE@ADDR:LEN`, `--vram FILE` | a file into the RAM at a physical address (octal with a leading 0, hex with 0x) after the reset; at the end, part of the RAM or the GPU's VRAM (2 MB) to a file |
| `--exact`, `--cctrace FILE` | exact mode (§1); the cycle of every retired instruction |
| `--program FILE.bas` | (launcher) a BASIC program typed on the PS/2 keyboard (NEW, its lines, RUN) |
| `--debug`, `--sym FILE`, `--prof [N]` | the debugger (§4) |
| `--set W.K=V` | change the machine file |
| `--stats` | cycles, instructions, interrupts and speed at the end |

## 3. The window

- The screen, at every vertical retrace.
- The PC keyboard is the PS/2 keyboard, by key position (scan code set 2); the firmware
  translates it with its layout (Spanish by default).
- The sound at 48 kHz.
- The LEDs in the title (`LED [*--*]`: `*` lit); **F12** is the board button (BTN2).
- **F11** stops the machine and opens the debugger in the terminal.

The console of the DL11 is the terminal the emulator runs in. Speed: about 100 MHz of
emulated clock on a current PC, against the 25 MHz of the board.

## 4. The debugger

It is entered with **Ctrl-E** in the terminal or **F11** in the window, and when the machine
stops on HALT, a breakpoint or a watchpoint (`--debug`: from the start). Without an
interactive terminal and without `--debug`, HALT ends the emulation. With `--debug` and stdin
not a terminal, it reads its commands from there (scripts).

The words are those of the board debugger ([tools/updp11dbg.py](../tools/updp11dbg.py)),
extended. Numbers in octal (`0x` hexadecimal, `10.` decimal); registers, symbols and `+ -`
are allowed (`bp p_putc+4`, `mem sp 8`).

| Command | |
|---|---|
| `regs` (`r`) | registers, PSW with its flags, cycles and time |
| `step [N]` (`s`) | N instructions, showing them |
| `run` (`c`), `go ADDR`, `until ADDR` | continue; from ADDR; up to ADDR |
| `mem [ADDR [N]]` (`m`), `dep ADDR V...` | examine and deposit words, as the CPU sees them (mapping and devices included) |
| `set R V` | register (`r0`–`r7`, `sp`, `pc`, `psw`) |
| `dis [ADDR [N]]` (`u`) | disassemble, with the symbols |
| `bp [ADDR]`, `bp del ADDR`, `bp clear` | breakpoints |
| `wp ADDR [r\|w\|rw]`, `wp del ADDR`, `wp clear` | watchpoints on data reads or writes |
| `trace on [FILE]`, `trace off` | a line per instruction: address, instruction and registers |
| `prof on\|off\|clear\|show [N]` | profiler |
| `sym NAME`, `sym ADDR` | look a symbol up |
| `sw [V]`, `disp` | switch and display registers |
| `screen`, `stats`, `reset`, `quit` (`q`) | |

The disassembler writes asm11 syntax: what it prints assembles back to the same words
(the `emu` test checks it with all 65,536 opcodes).

**Profiler.** It counts the cycles and instructions of each address and adds them up by
routine (the symbol at or below each address). `--prof N` profiles the whole run and shows
the N heaviest at the end. In fast mode it says where the instructions go; the cycles per
address, with the real timing, are still to come in exact mode.

## 5. Tests

The `emu` test (`python sim/run.py emu`, skipped without a host C compiler) checks:

- the CPU in lockstep with the ISA model, step by step: directed tests, diagnostics, the
  random programs of `core_check` and 400 fuzz programs with and without EIS (1.6 million
  steps);
- the machine files of every description, read by the C loader;
- the disassembler, assembled back with asm11;
- a debugger script (breakpoint, deposit, watchpoint, HALT, trace, profiler);
- the classic monitor with the conversation of `soc_check`, and `mapping.s`;
- [sim/tests_soc/peripherals.s](../sim/tests_soc/peripherals.s) with `--bench perif`, the
  world of `tb_soc_perif.v` (loopback GPIO and SPI, toggling button, I²C EEPROM, a key);
- the Tang Nano 9K: the ROM boots the firmware from the emulated flash, and BASIC with SAVE, LOAD,
  DIR and KILL on the flash and the SD card, also after restarting.

The `cc` test ([sim/cc_check.py](../sim/cc_check.py)) simulates the RTL with Icarus
Verilog and runs the same programs on the cycle model: the directed programs and the 300
random ones of `core_check` on the core (every retired instruction with its registers, PSW
and **cycle**, every interrupt and the final memory), and `mapping.s` on the SoC with the
serial SRAM, the 4 KB cache and the mapping registers (the cycle of every instruction,
through misses, write-backs and uncached I/O). Everything must be identical. With
`CC_DIAG=1` it also compares the seven diagnostics groups (about a million instructions; the
RTL simulation takes long). It also checks the calibrated fast mode: a BASIC program that was
not used to calibrate takes the same cycles per instruction in both modes, within 1 %.
After changing the core or the firmware, `python tools/ccalib.py` calibrates again (a few
minutes).

The `gui` test ([sim/gui_check.py](../sim/gui_check.py), skipped without CMake, Qt 6 or
SDL3) builds the desktop application and checks, with no windows, its emulation layer on the
Tang Nano 9K (emu/gui/test_emulator.cpp): typing into the BASIC, a breakpoint and its stop, a step,
run to an address, step over a JSR, pause and continue, a new SD card with a program saved on
it, the ROM's monitor on the serial console (what it writes and what it is typed), and the PC
keys as PS/2 codes; then the application itself, offscreen, types and runs a program given
with `--program`.

## 6. Limits

- The fast mode is exact on average (under 0.4 % of error), not cycle by cycle: for code
  whose every cycle counts (raster effects), the exact mode, which is slow (about 5 MHz, not
  real time) and in which the debugger does not stop on breakpoints yet.
- The flash and SD models are byte level and come from the Python model of the Tang Nano 9K; the
  real card on the board is still to be tried.
- On Windows the AltGr key comes with a false left Ctrl; the SDL window passes it on (the
  firmware may see Ctrl held with AltGr); the desktop application drops it.

## 7. The desktop application

```
updp11gui [profile] [--program FILE.bas] [--sd FILE | --nosd] [--fast] [--debug]
python tools/emu.py --gui [profile] [options]     (development: builds it and the images first)
```

[emu/gui](../emu/gui) is a Qt 6 application (C++) around the same core (emu/src, C); the
sound goes through SDL3. The launcher builds it with CMake (in `emu/build/gui`, again when a
source changes; on Windows with MSYS2 ucrt64, and the DLLs it needs, Qt's, SDL3's and the
compiler's, are put next to it, so it also starts by itself). It finds the profiles (§2) in
`emu/socs/` next to it: with no profile it opens the one of the last time (`tang20k` the
first time), and *Machine > Profile* changes it (the application starts again with that
hardware and its images). It does not assemble anything: it reads the profile's compiled
images, and programs are BASIC text or disk images. If an image is missing, it says which
and how to build it, and offers to choose another.

**The window**: the machine's screen (4:3, scaled with no smoothing; *Whole pixels* keeps
it to multiples of 640 × 480), and below the status bar: running or paused (and why: HALT,
a breakpoint), the speed in MHz and in % of the board's, the card in the slot and the
board's LEDs. A machine with no screen (`pdp11_classic`) shows its serial console instead.

**The keyboard**: the PC keys are the PS/2 keyboard, by position (Windows, Linux; macOS by
key, as a US keyboard), with their repeats; the firmware gives them its layout. The **right
Ctrl** is the emulator's: held, a key is a command (the menus show them). **F11** shows the
debugger, **F12** is the board's button.

| Right Ctrl + | |
|---|---|
| P | pause / continue |
| R | reset |
| F | full screen |
| C | serial console |
| O | open a card image or a BASIC program |
| I | insert an SD card image |
| L | load a BASIC program and run it |
| S, N | step, step over (paused) |

**The menus**:

- *File*: open (a `.img` goes into the SD slot, a `.bas` is typed and run), insert an SD card
  image, a new one (its size), the recent ones, eject it; the flash image (the ROM reads the
  firmware from it at a reset); load a BASIC program and run it, or only type it; run an
  executable (a `.px`, as `--exec`, after a reset); a screenshot (PNG); record the sound (WAV) until it is stopped. A card image or a BASIC
  program can also be dropped on the window.
- *Machine*: the profile; the images (the ROM, the font and the firmware of this profile:
  the profile's own or other files, kept in its settings; they are loaded when it starts
  again); pause, reset, the button, the switches (the switch register, bit by bit or in
  octal, and the display register), the speed (25 % to 400 % of the board, or as fast as
  possible), stop typing.
- *View*: the size (1× to 4×), whole pixels, full screen, the serial console, the debugger,
  the status bar.
- *Debug*: continue, step, step over, run to the cursor, remove the breakpoints.

**BASIC programs** are typed into the firmware's keyboard buffer (its symbols
`KB_BUF`, `KB_HEAD`, `KB_TAIL`), as fast as the BASIC takes them: `NEW`, the lines, `RUN`
(or only the lines). The text is UTF-8; the Spanish letters become the console's codes.

**The serial console** (the DL11) has a window of its own, which opens by itself the first
time the machine writes on it: a terminal as a printer (CR, LF, backspace, tab, bell; ANSI
sequences are dropped); the keys go to the machine (Enter is CR, the arrows ANSI
sequences); Ctrl+Shift+C copies and Ctrl+Shift+V pastes.

**The debugger**: dockable panes (they can be moved, stacked or floated, and stay where
they were left) and a toolbar: continue, pause, step, step over (a JSR, EMT, TRAP, IOT or
BPT whole) and run to the line chosen in the disassembly.

- *Registers*: R0–R7 (with the symbol they point at), the PSW (N Z V C, the priority),
  the cycles and instructions; a double click changes one while paused.
- *Disassembly*: the code around the PC, which it follows when the machine stops, or from
  an address or symbol; the labels of the ROM and the firmware; a double click sets or
  clears a breakpoint; its menu: run to here, the PC here.
- *Memory*: words from an address, in octal, and their characters; a double click changes
  one (while paused). The I/O page is not read (its registers have side effects).
- *Stack*: the words from SP with their symbols. *Breakpoints*: the list.

Addresses are typed in octal, `0x` hexadecimal, with a final point decimal, as a register
(`pc`, `sp`, `r0`...) or as a symbol; they are shown in octal with their hexadecimal.

**The settings** of each profile are kept in its data directory, `emu/build/<profile>/gui.ini`
(text): the window and the panes, the size, the speed, the card in the slot and the recent
ones, the console, the images chosen (`images/rom`, `images/font`, `images/firmware`). The
command line wins over them (`--sd`, `--nosd`). The flash is `flash.img` there, with the
firmware image written into it at every start (§2); *File > Flash image* puts another one in
for this session.

Other options: `--rom`, `--font`, `--firmware` (other images, this time only), `--flash` (as
it is), `--sym`, `--default-sd`, `--sdsc`, `--set`, `--dir` (another data directory); and,
for the tests, `--grab S FILE` (a picture of the window after S seconds, then it quits) and
`--screen FILE` (the screen as text at the end).

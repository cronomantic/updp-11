# uPDP-11 — Emulator

*[Español](es/emu.md)*

[emu/](../emu) is a PC emulator of the uPDP-11 SoCs, written in C with SDL3. It runs the
same machine that [tools/socgen.py](../tools/socgen.py) generates in Verilog: the machine
comes from the same TOML description, so the emulated Xyloni boots the same ROM, the same
firmware from its flash and the same BASIC.

```
python tools/emu.py                     # the Xyloni: window, keyboard, sound, flash and SD
python tools/emu.py pdp11_classic       # the classic profile: console in the terminal
```

## 1. How it is built

| Part | File | |
|---|---|---|
| CPU | [cpu.c](../emu/src/cpu.c) | functional, a translation of [model/pdp11_isa.py](../model/pdp11_isa.py) (with EIS) |
| Machine | [machine.c](../emu/src/machine.c) | bus, mapping registers (18 bits), ROM, RAM, interrupt controller, cycle scheduler |
| Devices | [devices.c](../emu/src/devices.c), [periph.c](../emu/src/periph.c), [serial.c](../emu/src/serial.c) | DL11, KW11-L, SWR, GPIO, timer, VGA, PS/2, sound, SPI, I²C, each after its RTL |
| Media | [storage.c](../emu/src/storage.c) | configuration flash (W25Q128JV) and SD card in SPI mode, on image files |
| Board | [board.c](../emu/src/board.c) | what the board connects (the `[emulator]` section), and the peripherals test bench |
| Window | [frontend.c](../emu/src/frontend.c) | SDL3: screen, keyboard, sound, LEDs |
| Debugger | [debug.c](../emu/src/debug.c), [dis.c](../emu/src/dis.c) | console, disassembler, profiler |
| Launcher | [tools/emu.py](../tools/emu.py) | builds it, prepares the images and starts it |
| Cycle model | [cc_fetch.c](../emu/src/cc_fetch.c), [cc_decode.c](../emu/src/cc_decode.c), [cc_core.c](../emu/src/cc_core.c), [cc_mem.c](../emu/src/cc_mem.c), [machine_exact.c](../emu/src/machine_exact.c) | exact mode: the RTL of the core, the cache and the serial SRAM translated to C |

**The machine file.** socgen writes, next to the Verilog, a `.emu` file with everything
resolved (addresses, vectors, priorities, interrupt order) plus what the board connects,
from the `[emulator]` section of the description ([socgen.md](socgen.md) §2):

```
spi spi0 base=0176020 vector=0310 priority=4 irq=5 cs=2 attach=sd,flash
```

The ones of the repository are in [emu/socs/](../emu/socs). `--set name.key=value` changes
one value when starting (`--set soc.clock_hz=31250000`).

**Timing: two modes.** By default (fast mode, about 100 MHz of emulated clock, four times the
board) the CPU is the functional one and each instruction costs what the exact mode measured
for its shape: its class and phase vector in the decoder (which fix its micro-ops), whether a
branch was taken, the data-dependent time of the EIS unit, and the memory: a model of the
cache tags charges each miss (clean or with a dirty victim) and each uncached access. The
costs come from [tools/ccalib.py](../tools/ccalib.py), which runs real workloads (the Xyloni
BASIC, the classic monitor, the diagnostics and the random programs) in exact mode with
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

## 2. The launcher

`tools/emu.py [machine] [options]`: the machine is a `.emu` file or the name of one in
`emu/socs/` (`xyloni` by default). It builds the emulator in `emu/build/` with the host C
compiler (MSYS2 ucrt64 gcc on Windows; with SDL3 if it is there, otherwise without a window)
and prepares:

- the ROM, assembled from its source with the SoC's symbols;
- the VGA font ([sw/font/font8x8.txt](../sw/font/font8x8.txt));
- the configuration flash, `emu/build/<machine>/flash.img` (16 MB, kept between runs),
  with the firmware assembled again every time at `0x200000`; the BASIC programs saved there
  stay;
- the SD card, `emu/build/<machine>/sd.img` (32 MB, created the first time); `--nosd`
  leaves the slot empty, `--sd FILE` uses another image;
- the symbols of the ROM and the firmware, for the debugger.

| Option | |
|---|---|
| `--headless` | no window |
| `--scale N` | window of N × 640 × 480 (2) |
| `--fast` | do not hold back to real time |
| `--seconds S` | end after S seconds of emulated time |
| `--input FILE`, `--type TEXT` | type on the console (DL11); `\n` is Enter |
| `--keys TEXT` | type on the PS/2 keyboard (Spanish layout, the firmware's); waits 0.9 s for the boot |
| `--flash FILE`, `--sd FILE`, `--sdsc`, `--nosd` | other images; an SDSC card; no card |
| `--swr N` | switch register |
| `--screen`, `--shot FILE.bmp`, `--wav FILE` | at the end, the screen as text or as a picture; record the sound |
| `--exact`, `--cctrace FILE` | exact mode (§1); the cycle of every retired instruction |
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
- the Xyloni: the ROM boots the firmware from the emulated flash, and BASIC with SAVE, LOAD,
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

## 6. Limits

- The fast mode is exact on average (under 0.4 % of error), not cycle by cycle: for code
  whose every cycle counts (raster effects), the exact mode, which is slow (about 5 MHz, not
  real time) and in which the debugger does not stop on breakpoints yet.
- The flash and SD models are byte level and come from the Python model of the Xyloni; the
  real card on the board is still to be tried.
- On Windows the AltGr key comes with a false left Ctrl; the Spanish layout of the firmware
  may see Ctrl held with AltGr (not tried yet).

# uPDP-11 — Plan and verification

*[Español](es/plan.md)*

## Goals

- A compatible **PDP-11 core** and a **generic core + SoC** (Wishbone, parameterizable)
  to use as the base of FPGA projects.
- A **1980s microcomputer** in the style of the PET or the VIC-20: a text screen, a PS/2
  keyboard, simple sound and the RAM with mapping registers. It was born on the Efinix
  **Xyloni** (phases 3–10, whose support has since been removed) and lives on the **Tang**
  boards (Gowin), made bigger: more memory, HDMI, and on the Tang Nano 20K 2D graphics and
  sound by samples (phases 11 and up). (A console that never
  existed, in another project, was planned first and dropped for this.)
- **Our own modern tooling**: assembler, loader, debugger, panel, diagnostics, SoC
  generator and compiler, without depending on old DEC software or on software with
  doubtful rights.

The goal is not to emulate a complete DEC PDP-11 or to boot its operating systems (RT-11,
Unix V6): there are already many projects that do that.

## Phases

| Phase | Contents | "Done" criterion |
|---|---|---|
| 1 | Core: ALU, register file, Wishbone arbiter | Testbenches against reference models — **done** |
| 2 | Core: full pipeline, base instruction set without EIS, traps | Random and directed programs in lockstep with the ISA model — **done** |
| 3 | Minimal SoC: decoder, RAM, ROM, UART, timer, intc; synthesis on the Xyloni | "Hello" on the console at ≥ 33 MHz — **done on the board at 33.33 MHz** (maximum 34.80): monitor, loader program and "Hello, world" |
| 4 | Core: EIS, debug interface. SoC: front panel | Instruction diagnostics pass — **EIS done and tested on the board** (`sw/examples/squares.s`); **debugging and front panel done and tested on the board**; instruction diagnostics pass on the model, on the core and **on the board** — **done** |
| 5 | SoC: serial SRAM on a Pmod (23AA02M, SQI) + 8 KB write-back cache | `memtest` on the board — **done**: 56 KB of RAM ([soc.md](soc.md) §6) |
| 6 | Our own diagnostics: self-checking programs generated with the ISA model (instructions, modes, condition codes, traps, interrupts), in simulation and on the board | Our own suite on the model, the RTL and the board, without depending on third-party diagnostics — **done** ([diag.md](diag.md)): 7 groups with 2,909 cases plus 10 interrupt tests, on the model, on the RTL in lockstep and **on the board** |
| 7 | Modern toolchain: GCC and binutils `pdp11-aout` with startup code, linking and a minimal library for the SoC | C programs compiled, loaded and debugged on the board — **done** ([c.md](c.md)): GCC 16.2 with our own fixes (three; another three came out in phase 8), minimal libc, `tools/cc.py`; tested on the model, on the core in lockstep and **on the board**, with and without EIS (software floating point, untested). C is **optional**: nothing else depends on GCC |
| 8 | Generic SoC: library of Wishbone peripherals (GPIO, timer, SPI, I²C, our own block SD) and SoC templates; slimmed-down board debugger (today ~900 LEs, target ~400) and cache size as a parameter | An example SoC built only from library parts — **done**: debugger from ~900 down to ~460 LEs with the same protocol; cache from 1 to 32 KB; GPIO, timer, SPI and I²C with DEC-style registers ([soc.md](soc.md) §8); SoC generator from TOML (Verilog, headers for C, asm11 and GNU as, documentation: [socgen.md](socgen.md)); SD in software over the SPI in the libc ([c.md](c.md) §4.1); example SoC `socs/xyloni.toml` (GPIO to the LEDs and BTN2, timer, SPI to the microSD) **tested on the board** |
| 9 | Microcomputer on the Xyloni, PET/VIC-20 style. Hardware: mapping registers for the 248 KB of the SRAM, VGA text screen, PS/2 keyboard and sound. Firmware in assembler (asm11), in the configuration flash: the console on the screen and the keyboard, a PET/VIC-20 style BASIC, and saving and loading programs in the flash and on the microSD (our own format) | The Xyloni boots by itself on the screen, is used with the keyboard and saves and loads programs in the flash and on the microSD. **Hardware done and tested on the board**: mapping registers compatible with the KT11 KISARs (8 KB pages; [soc.md](soc.md) §4.2), the monitor ROM moves to `174000`; a 40×30 character screen at 640×480 and 60 Hz with 16 colors, our own font with semigraphics and 64 user characters (§8.6); PS/2 keyboard (§8.7); one-voice sound with volume (§8.8). For the VGA the system moved to 25 MHz. **Boot from the flash done and tested on the board** (§8.9): the configuration flash on CS1 of the SPI, the ROM wakes it up, copies the firmware from `0x200000` to RAM and runs it (or enters the monitor without firmware or with BTN2); `tools/flash.py` writes it with the debugger. **Console done and tested on the board** ([firmware.md](firmware.md)): screen with control commands, PS/2 keyboard with Spanish and US layouts, full-screen editor like the C64's and services through EMT. **BASIC done** ([basic.md](basic.md)): 16-bit integers, dynamic strings with garbage collection, long names, arrays, screen, sound and memory commands; tested on a Python model of the Xyloni, and on the board. **Files done** ([basic.md](basic.md) §7): SAVE, LOAD, DIR and KILL on the flash and on the microSD, as text in 64 KB slots with our own format. **Finishing touches done**: a `BOOT` program runs at power-up; programs go from the PC through the debugger (`tools/flash.py basic`, `tools/typein.py`) and on the card (`tools/sdcard.py`). **BASIC extension done**: PLOT, UNPLOT and POINT on 80×90 sextant points; PLAY, MML music in the background from the screen retrace interrupt; a RAM disk and `BANK` on the extra 192 KB; big integer arrays there (`DIM BANK`). Everything since the files is tested on the Python model, on the emulator, on the Verilog SoC **and on the board** |
| 10 | PC emulator, fast (not Python), with the ISA model as reference: rich debugging (conditional breakpoints, memory viewers, profiling) and the SoC peripherals (also the screen, the keyboard and the sound) | Runs the same programs as the board in real time, with the same results — **done** ([emu.md](emu.md)): in C with SDL3 (`tools/emu.py`), in lockstep with the ISA model; the machine comes from the SoC generator; screen, keyboard, sound, flash and microSD with images that persist; debugger (breakpoints, watchpoints, trace, disassembler) and profiler. An exact mode translated from the RTL, identical to it cycle by cycle (~4–5 MHz), and a fast mode calibrated against it (error under 0.4 %, ~98 MHz). The Xyloni BASIC runs on it as on the board |
| 11 | The micro on the **Tang Nano 9K** ([tang9k.md](tang9k.md)): picture and sound over HDMI (our own transmitter), the GW1NR-9's 8 MB of PSRAM (our own controller at 63 MHz, calibrated at start-up) with 23-bit mapping (`MAPX`) and a 32 KB cache, the microSD served to the PC over the serial line (`SERVE`) | The micro boots and runs on the board with its 8 MB — **done and tested on the board** (the PSRAM, `BANK`, `SERVE`) |
| 12 | The micro on the **Tang Nano 20K** ([tang20k.md](tang20k.md)): the CPU at 50.4 MHz, the SDRAM split 6 + 2 MB, the **2D GPU** ([gpu.md](gpu.md): a 320 × 240 bitmap at 256 colours under the text, a 5-5-5 palette, a blitter by commands, DMA) with graphics in the BASIC, the **sound by samples** ([audio.md](audio.md): 8 voices from the VRAM, stereo), HDMI and the board's amplifier (I2S) | The micro boots on the board with its graphics and its sound — **done**; **tested on the board**: the CPU, the 6 MB of the SDRAM, the GPU and the BASIC's graphics, the HDMI picture and, on 2026-12-04, its sound (on the 9K too: the transmitter had a bug of the synthesis, [tang9k.md](tang9k.md) §4); the board's amplifier (I2S) not heard yet. The BASIC plays the samples (`SLOAD`, `SPLAY`...) and `tools/assets.py` brings pictures and sounds from the PC (`PLOAD`, `GLOAD`) |
| 13 | The micro on the **Tang Primer 20K** with its Dock ([primer20k.md](primer20k.md)), in four steps: the RAM in block RAM; our own DDR3 controller; the GPU and the sound by samples; a USB keyboard | The micro of the Tang Nano 20K on this board — step 1 **done and tested on the board** (HDMI, the RAM, the flash and the microSD, the sound through the headphone jack); step 2: a new, generic DDR3 controller ([rtl/ddr3](../rtl/ddr3/README.md)) **done and tested on the board** on its own (`boards/primer20k_ddr3test`: calibration with margin, 128 MB, no errors in long random passes), with an adapter to the micro's four memory clients, and **in the micro**: the RAM in the DDR3 behind a 32 KB cache, with 23-bit mapping (on the board: 8 MB read and written by the CPU with no error, 18 loads of 19 calibrated; the firmware and the BASIC on it, 4.5 MB arrays); step 3 **done and tested on the board**: the 2D GPU and the sound by samples as on the Tang Nano 20K, their 2 MB of VRAM in the DDR3 above the CPU's 6 MB (the BASIC's graphics, and Stardrift, the Tang Nano 20K's executable as it is, seen on HDMI and heard over HDMI and the headphone jack); 86% of the logic. Step 4, the USB keyboard (a host through the Dock's USB3317 ULPI PHY, run by a small micro-coded engine, that the micro sees as its PS/2 keyboard), is **parked** in the branch `primer20k-usbkbd`: it passes in simulation and talks to the USB3317 on the board, but the bus reset never drives SE0, so the keyboard never answers; and at 90% of the logic the DDR3 has no timing margin left (see `rtl/usb/README.md` in that branch). Its notes: [primer20k.md](primer20k.md) |
| 14 | Our own **toolchain** in C ([toolchain.md](toolchain.md)): assembler (in place of `asm11`, byte for byte the same), linker and librarian with our own object and executable formats (segments, banks over the mapping registers), the firmware's drivers as a library (`libsys`) and the BASIC as one more program, a loader on the board and in the emulator, and a C99 compiler of our own (starting from chibicc) | Programs in C and assembler, split in files and libraries, that own the machine and run the same on the board and in the emulator — **done**: `as11` (byte for byte `asm11`), `ld11` and `ar11` with objects, sections and libraries; `libsys`, the BASIC as an executable and the loader (`RUN "NAME"`, the emulator's `--exec`); `cc11` ([cc11.md](cc11.md)) with `long`, `long long`, `float` and `double` (IEEE in software), an optimizer (code 1.11 to 1.21 times the size of GCC's `-Os`, with an `-Os` of its own; the games give the same screens with and without it, test `games_opt`) and picolibc as its C library. The banks over the mapping registers — **done** (December 2026): `ld11 --bank N` puts the code of the objects after it in one of 48 banks of 8 KB, all mapped in turn at page 6 and called through stubs of the linker's ([toolchain.md](toolchain.md) §2 and §4); alongside them, files run on past their 64 KB slot into the next ones ([basic.md](basic.md) §7). Both **tried on the Tang Nano 9K and 20K**: an executable of 65 KB in four banks run from the card and from the flash, and files of 140,000 bytes written and read back on the card, the flash and the RAM disk |
| 15 | **Games**: real programs in C that use the machine, each playing a demonstration by itself with an autopilot (the boards have no keyboard): Stardrift for the Tang Nano 20K with its GPU and its sound by samples, and four for the text screen every board has, one executable for the three: Gemfall, Crosstide, Salvo (in the ROM's sextants) and Deepkeep; their art and sounds written as text (`tools/pixart.py`) and a common base (`sw/games/common`) | Each game with its test on the emulator and tried on the board — **done** ([stardrift.md](stardrift.md), [gemfall.md](gemfall.md), [crosstide.md](crosstide.md), [salvo.md](salvo.md), [deepkeep.md](deepkeep.md)): Stardrift **on the Tang Nano 20K**, the four text-screen games **on the Tang Nano 9K and 20K**, and on the emulator the same picture on the Xyloni, the 9K and the 20K. On the way they found a bug of the blitter (a WRITE 2048 wide), of the emulator (the text's colours 2, 3 and 6) and of the boards (the PS/2 pins floating), and a lesson of the 16-bit `int`. More in December 2026: Coil and Rebound for the text screen, on the Tang Nano 9K and 20K and the Tang Primer 20K ([coil.md](coil.md), [rebound.md](rebound.md)), **tried on the Tang Nano 9K** (2026-12-12, with the utilities of [utils.md](utils.md)), Orewander for the GPU, its world's map of 512 KB in the extra memory and drawn from there by DMA ([orewander.md](orewander.md)), and Reel, a film in the extra memory past 4 MB played by the GPU's DMA, with its checks ([reel.md](reel.md)), both **tried on the Tang Nano 20K** (2026-12-12: Reel left the GPU's CLIP as the BASIC had it, fixed); on the Tang Primer 20K Coil, Rebound and Orewander tried too, and Reel's DMA fails (the DDR3, [primer20k.md](primer20k.md)) |
| 16 | **Programming on the machine itself**: an editor and an assembler that run on it ([utils.md](utils.md)) | A program written, assembled, linked with libsys and run without a PC — **done on the emulator** (December 2026): Edit, and Asm, the same editor with an assembler in banks that gives the bytes of `as11` and `ld11` (tests `utils` and `asm_native`); still to be tried on a board |

**Pending**, in this order:

1. C programs with picolibc on the board: **done** (on the Tang Nano 9K, which found two
   bugs of libsys, [cc11.md](cc11.md) §8; cc11 against GCC on random programs, the test
   `cc11_diff`).
2. A gamepad connector and WS2812 LEDs: **parked** until there is a base board with their
   connectors (the boards are bare).
3. Hearing the Tang Nano 20K's amplifier (I2S): **parked** until there is a speaker for it.
   The HDMI sound is heard on both Tang Nanos, and both boot by themselves from their flash.
4. The Tang Primer 20K: **parked** (2026-12-12), as it takes more effort than it gives
   back. Its DDR3 now and then reads a burst one beat pair off, which Reel's DMA check
   catches ([primer20k.md](primer20k.md)); its USB keyboard (step 4 of row 13) stays in the
   branch `primer20k-usbkbd`. Left: another way to reset the bus, the enumeration on the
   board, and pipelining the DDR3 calibration paths before merging it.

**The Xyloni was full**, and its support was removed: with the micro and the flash it took
7,286 of 7,384 LEs (99 %) and all 24 RAM blocks of its Trion T8, at 25 MHz. Its board top
level, its SoC, its Efinity scripts and its netlist tests are gone; its ROM is the boards'
(`sw/monitor/boot.s`), its Python model became the Tang Nano 9K's (`sim/tang9k_model.py`)
and the boot from the flash is tested on a test SoC with its configuration
(`sim/socs/flashboot.toml`).

Out of the plan: a DEC-compatible disk (an RK11 on the SD was built to boot RT-11; it was
removed because it is not a goal and it did not fit in the Xyloni's T8 with everything else) and the
full KT11 MMU (modes, protection, trap 250): the mapping registers give what the micro needs
and can be extended without changing what the software sees.

## Verification

- **Reference models in Python** (`model/`): first the ALU, then a complete ISA simulator
  that serves as the *golden model*.
- Self-checking testbenches in Icarus (`sim/`); Verilator for lint.
- Each testbench is validated with mutations (a bug is introduced and must be detected).
- **Decoder, semantic verification** (`sim/decode_check.py`): random instructions
  with random state; the micro-ops emitted by the RTL are run with `model/uop_interp.py` and
  the result is compared with `model/pdp11_isa.py` (registers, PC, PSW, memory, HALT/WAIT).
  It does not depend on how each instruction is split up, only on the effect being right.
  It includes directed cases with an immediate source and PC as destination (`MOV #n,PC`,
  `ADD #n,PC`...), which the random generator almost never produced and which uncovered a bug.
- **Full core in lockstep** (`sim/core_check.py`): 300 random "straight" programs
  (forward branches, traps that return with RTI). Whatever the model cannot compare without
  ambiguity (odd address in a data access, write to the low area, PC outside the program)
  is replaced by HALT. The testbench uses a Wishbone memory with random waits and latencies
  (`core`) or with no wait states (`core_fast`), and compares the PC, R0–R6 and the PSW
  instruction by instruction, and the whole memory at the end.
- **Directed tests** (`sim/directed_check.py`, programs in `sim/tests/*.s` assembled
  with `tools/asm11.py`): backward loops, subroutines, recursion, MARK; interrupts with
  priority masking, WAIT and latency (at most 5 instructions from the moment the request
  becomes acceptable); odd address, non-existent memory and fetch faults; self-modifying
  code; mapped PSW; EMT/TRAP/BPT/IOT and RESET. Same lockstep with the model, plus
  expected results written in each program (`; EXPECT`), which also protect against an error
  shared by the core and the model. The testbench adds an interrupt generator at
  `177400 (FF00)` and non-existent memory at `177000–177377 (FE00–FEFF)`.
- The core tests (random and directed) also run with `updp11_core_unified`.
- **Our own diagnostics** ([diag.md](diag.md); tests `diag` and `diag_irq`): a self-checking
  suite generated with the model, on the core in lockstep, in the SoC and on the board.
- **Local tests**: `sim/run.py` adds the ones defined in `private/tests.py` if it exists
  (a folder outside the public repository).
- **Debugging**: `core_dbg` (core port: halt, registers, PC and PSW, step, breakpoints and
  continuing from one, HALT and continuing, a step that enters an interrupt) and `soc_dbg` (the
  protocol over the UART in the SoC with the monitor running: BREAK + signature, memory and I/O
  through the bus, bus error, bad CRC, unknown command, resynchronization, return to the
  console; the commands are encoded with `tools/updp11dbg.py`).
- **EIS unit** (`sim/eis_check.py`, `tb_updp11_eis.v`, tests `eis_*`): about 35,000
  vectors from `eis_calc` (random and edge cases: zero, -1, 100000, DIV overflows,
  counts 0, 15, 16, 31, 32, 33, 63), with operations aborted halfway, in three
  parameter combinations. EIS is also part of the decoder verification, of the random core
  programs and of `t07_eis.s`; `decode_noeis` checks `HAS_EIS = 0`.
- **Address decoder** (`tb_updp11_wb_dec.v`, tests `wb_dec_*`): a random pipelined
  master against two fixed-latency slaves, one variable-latency slave (with random
  `stall` and latency from 1 to 4) and an area with no slave; it checks the order, slave and
  data of each response. Also with the slow slave declared as fixed and with all of them
  declared variable.
- DEC's diagnostics are not used in the public repository (only privately, as a local
  test); our own suite replaces them.
- **Loader program** (`sim/load_check.py`, test `load`): the monitor binary runs
  on the ISA model with an emulated DL11; `tools/load.py` loads, verifies and runs
  `sw/examples/hello.s`, loads a program with several segments and detects a transmission error.
- **SoC** (`sim/soc_check.py`, `tb_soc_pdp11.v`): a simulated serial terminal types commands
  to the ROM monitor, loads two programs with `D` and runs them: one writes by polling and the
  other uses the interrupts of the line clock (with WAIT) and of the console transmitter. The
  transcript is checked.
- **Netlists**: while the Xyloni was supported, Efinity's netlists were also simulated
  (decoder, ALU, fetch, the cache and the whole board), which found an Efinity synthesis bug
  (core.md §4.10).
- **Library peripherals** (tests `gpio_*`, `timer`, `spi_*`, `i2c*`): each one against
  its testbench, with separately modelled slaves (SPI in the four modes, an I²C EEPROM that
  stretches the clock), also checking the interrupt rules; validated with mutations.
- **SoC generator** (test `socgen`): the generated output is up to date with its descriptions,
  and a SoC with all the peripherals runs a test program with its generated map.
- **Mapping registers** (test `mapping`): a program in the ROM of a SoC with the SRAM
  walks the frames from 56 to 248 KB; the cache, also with 18-bit addresses (`cache_18`).
- **VGA screen** (test `vga`): the image is rebuilt from the syncs and compared
  pixel by pixel with the one the font, the user characters and the written screen should
  give, with the CPU reading the screen at the same time. **Keyboard** (`ps2`): against a
  modelled keyboard, with framing errors, lost data and bounces.
- **SD in software** (tests `sd_hc`, `sd_sc`): the libc in a generated SoC against the card
  model, SDHC and SDSC.
- **C** (test `gcc`): random 8-, 16- and 32-bit operations, shifts by a constant
  count, single-bit tests and `long` through a pointer, compared with the model; that is how
  the bugs in GCC's PDP-11 target came out ([c.md](c.md) §5).
- **Firmware** (tests `basic` and `firmware_*`): the BASIC on a Python model of the
  Tang Nano 9K (`sim/tang9k_model.py`: screen, keyboard, sound, SPI with the flash and the
  card, mapping registers with MAPX and the 8 MB), which types and compares the screen; and
  the firmware on each board's Verilog SoC, typed over PS/2.
- **Emulator** (tests `emu` and `cc`): the CPU in C in lockstep with the ISA model (directed
  programs, our diagnostics, random programs and fuzzing, with and without EIS); the exact mode
  against the RTL, cycle by cycle (directed, 300 random programs and `mapping.s` in the SoC),
  and the fast mode within 1 % of it.
- **Resources** and timing: `python tools/gowin_build.py [board]` (the Gowin IDE), which
  reports both.

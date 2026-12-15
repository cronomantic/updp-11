# uPDP-11

*[Español](README.es.md)*

A CPU compatible with Digital's **PDP-11**, written in Verilog, with a micro-operation
pipeline, meant as a **general-purpose core** for SoCs: from a "classic" PDP-11 to a
home microcomputer, with its own tools.

Platforms: the micro runs on the **Sipeed Tang Nano 9K** (Gowin GW1NR-9), with its PSRAM
and HDMI ([docs/tang9k.md](docs/tang9k.md)), on the **Sipeed Tang Nano 20K** (Gowin
GW2AR-18), with its SDRAM ([docs/tang20k.md](docs/tang20k.md)): the base for its fuller
version, and on the **Sipeed Tang Primer 20K** with its Dock (Gowin GW2A-18), with its DDR3
([docs/primer20k.md](docs/primer20k.md)). (It started on the Efinix Xyloni, whose support
has been removed.)

The documentation is also available in Spanish: [README.es.md](README.es.md) and
[docs/es/](docs/es/).

Documentation:

- [docs/core.md](docs/core.md) — the `updp11` core: interfaces, pipeline, ALU.
- [docs/soc.md](docs/soc.md) — the SoC: Wishbone bus, Harvard/unified configurations, memory map, peripherals.
- [docs/socgen.md](docs/socgen.md) — SoC generator: from a TOML description, the Verilog, the headers for C and assembler, and the documentation.
- [docs/plan.md](docs/plan.md) — phases and verification.
- [docs/isa.md](docs/isa.md) — architecture and instruction set (the programmer's view).
- [docs/programming.md](docs/programming.md) — programming the system: memory map, peripherals, monitor, assembler, loading and examples.
- [docs/diag.md](docs/diag.md) — our own diagnostics: a self-checking suite for the model, the RTL and the board.
- [docs/c.md](docs/c.md) — programming in C: GCC `pdp11-aout` (with our own fixes), minimal libc, loading and running.
- [docs/firmware.md](docs/firmware.md) — the firmware of the micro: console on the screen and the keyboard, editor and services (EMT).
- [docs/cc11.md](docs/cc11.md) — cc11, the C compiler (from chibicc) and its C library (picolibc): the design and the order of the work.
- [docs/loader.md](docs/loader.md) — the loader: executables (`.px`) run from the BASIC with `RUN "NAME"` and come back to it; the emulator's `--exec`.
- [docs/libsys.md](docs/libsys.md) — libsys, the system library the firmware is built on: the entries of each driver (console, keyboard, files, extra memory, sound, graphics, samples), their registers and their errors.
- [docs/basic.md](docs/basic.md) — the uPDP-11 BASIC: commands, functions, data and memory.
- [docs/emu.md](docs/emu.md) — the PC emulator (C, with a Qt 6 desktop application): the machine from the same description, menus, SD card and BASIC programs, serial console, debugger and profiler.
- [docs/conv6502.md](docs/conv6502.md) — the 6502 to PDP-11 source converter (ca65, DASM and beebasm sources, for PET and BBC Micro programs).
- [docs/tang9k.md](docs/tang9k.md) — the micro on the Tang Nano 9K: the PSRAM controller, picture and sound over HDMI, building with the Gowin IDE.
- [docs/tang20k.md](docs/tang20k.md) — the micro on the Tang Nano 20K: the SDRAM controller, the sound to the speaker (I2S), what the bigger FPGA gives.
- [docs/primer20k.md](docs/primer20k.md) — the micro on the Tang Primer 20K with its Dock: the RAM in the DDR3 (our own controller), the 2D GPU and the sound by samples; the USB keyboard to come.
- [docs/gpu.md](docs/gpu.md) — the 2D GPU of the Tang Nano 20K: the VRAM, the bitmap with the text over it, the palette, the blitter's commands.
- [docs/audio.md](docs/audio.md) — the sound by samples of the Tang Nano 20K: 8 voices from the VRAM, stereo, buffers as the Amiga's Paula.
- [docs/stardrift.md](docs/stardrift.md) — Stardrift, a side-scrolling shooter in C for the Tang Nano 20K that plays itself; `tools/pixart.py`, pixel art and sounds as text to C tables.
- [docs/gemfall.md](docs/gemfall.md) — Gemfall, a cave of falling rocks on the text screen: one executable for the Tang Nano 9K and 20K that plays itself; the common base of the text-screen games.
- [docs/crosstide.md](docs/crosstide.md) — Crosstide, across a road and a river: lanes moving dot by dot in user-defined characters, a hiker and its autopilot; one executable for every board.
- [docs/salvo.md](docs/salvo.md) — Salvo, an artillery duel drawn in the ROM's sextants (80 x 84 dots): ground that the shells dig away and that falls, two gunners that correct their aim; one executable for every board.
- [docs/deepkeep.md](docs/deepkeep.md) — Deepkeep, down a keep floor by floor: generated floors in the dark, monsters, things and levels, a hero and his autopilot; one executable for every board.
- [docs/coil.md](docs/coil.md) — Coil, a snake after its meals: arenas with walls, a pilot whose search knows the body moves on; one executable for the Tang boards.
- [docs/rebound.md](docs/rebound.md) — Rebound, a wall of bricks in the ROM's sextants (80 x 84 dots): a bat that aims the ball at the bricks left; one executable for the Tang boards.
- [docs/orewander.md](docs/orewander.md) — Orewander, a rover on a world of 512 x 512 tiles whose map (512 KB) lives in the extra memory: read and written by the CPU through the mapping registers, drawn by the GPU by DMA and TILEMAP; for the Tang Nano 20K and the Tang Primer 20K.
- [docs/reel.md](docs/reel.md) — Reel, a film of 1200 KB in the extra memory: written through the mapping registers (past 4 MB, with MAPX), checked, and played by the GPU's DMA; for the Tang Nano 20K and the Tang Primer 20K.
- [docs/utils.md](docs/utils.md) — The native utilities, programs that run on the machine from the BASIC: Files (the flash, the card and the RAM disk: list, view, copy, rename, delete), Memory (the physical memory in octal, hexadecimal or instructions, and changed), System (the board, its memory and devices, a test of the free memory), Edit, a text editor for BASIC programs and texts, and Asm, the editor with an assembler that builds programs and runs them on the machine itself.

## Structure

| Directory | Contents |
|---|---|
| `rtl/core/` | The `updp11` core (no peripherals), with its optional bus arbiter |
| `rtl/soc/` | Wishbone interconnect (decoder), memories, cache, interrupt controller, debugger and the generated SoCs (classic profile and the boards) |
| `rtl/periph/` | UART, DL11 console, KW11-L line clock, switches, serial SRAM (SQI), HyperBus PSRAM, SDR SDRAM, HDMI and I2S outputs, 2D GPU; peripheral library: GPIO, timer, SPI, I²C |
| `socs/` | SoC descriptions for the generator (`tools/socgen.py`) |
| `boards/tang9k/` | Tang Nano 9K: board top level, pins and clocks (built with `tools/gowin_build.py`) |
| `boards/tang20k/` | Tang Nano 20K: the same (`tools/gowin_build.py tang20k`) |
| `boards/primer20k/` | Tang Primer 20K with its Dock: the same (`tools/gowin_build.py primer20k`) |
| `model/` | Reference models in Python (golden model) |
| `sim/` | Testbenches, models (SRAM, SD card, I²C EEPROM) and test runner |
| `sw/` | PDP-11 software: ROM monitor, the BASIC (`sw/basic`) and the system library (`sw/libsys`) that make the micro's firmware, examples, diagnostics, libc (`sw/c`) and SoC maps |
| `tools/` | Assembler, SoC generator, debugger and panel, diagnostics, C, synthesis |

## Simulation

Requires Python 3 and Icarus Verilog (`iverilog`, `vvp`) in the `PATH`.

```
python sim/run.py           # all the tests
python sim/run.py alu       # only one (or by prefix: fetch, wb, core...)
python sim/run.py -j 1      # one at a time (by default, as many at a time as cores)
```

By default the tests run in parallel, one per core, each in its own build directory
(`sim/build/j/<test>`); what they share (`build/`, the emulator) is built by one at a time
([tools/buildlock.py](tools/buildlock.py)). `-j N` sets how many at a time.
At the end each test is listed as `OK`, `FAIL` or `SKIP`.

GitHub Actions (`.github/workflows/tests.yml`) runs them all on every push to `main` and
every pull request, on Ubuntu with `iverilog`, and clang and `lli` as cc11's oracle. Every
night (and by hand, *Run workflow*) it runs cc11's fuzzers (`cc11_diff`, `cc11_abi`,
`cc11_csmith`) on new seeds and GCC's torture tests (`cc11_torture`); a program that differs
is kept as the run's artifact.

C is **optional**: the tests that need it (`gcc`, `sd_hc`, `sd_sc`) are skipped if the
toolchain is not installed ([docs/c.md](docs/c.md) §2). Nothing else in the project depends on it.

| Test | What it checks |
|---|---|
| `alu` | ALU against the reference model (SIMH semantics) |
| `regfile` | Register file |
| `wb_arb2_*` | Wishbone arbiter with waits, aborts and throughput |
| `wb_dec_*` | Address decoder with fixed- and variable-latency slaves (`stall`, random latency) |
| `fetch_*` | Fetch stage with redirections, stalls and throughput |
| `decode` | Decoder: the micro-ops it emits do the same as the ISA model |
| `decode_noeis` | The same with `HAS_EIS = 0` (MUL, DIV, ASH, ASHC reserved) |
| `eis_*` | EIS unit (MUL, DIV, ASH, ASHC) with vectors from the model, in three configurations |
| `core`, `core_fast` | Full core with random programs, in lockstep with the ISA model |
| `directed`, `directed_fast` | Directed programs (`sim/tests/*.s`): interrupts, WAIT, faults, loops, self-modifying code, mapped PSW, EIS |
| `unified_*` | The same core tests with `updp11_core_unified` (a single bus port) |
| `soc` | PDP-11 profile SoC: ROM monitor, console, line clock and interrupts |
| `soc_sram`, `soc_dbg_sram`, `soc_sram_1k` | The same with the RAM in the serial SRAM (23AA02M model) and the cache (the last one, 1 KB) |
| `psram`, `psram_slow`, `psram_lat4`, `psram_doff3`, `psram_2die`, `psram_dead` | HyperBus PSRAM controller and its DDR pins, at 63 MHz on its own clock, against a W955D8MBYA model that checks the bus timing: the start-up calibration (read delay and phase, write latency), line writes and reads; with two dies, each calibrated by itself ([docs/tang9k.md](docs/tang9k.md) §3) |
| `sqi_*`, `cache_*` | SQI controller of the SRAM and write-back cache (8 KB; 1, 2 and 32 KB in `cache_1k`, `cache_2k`, `cache_32k`; 18-bit addresses in `cache_18`), against the 23AA02M model |
| `mapping` | Mapping registers (KISAR0-7, SR0) with the SRAM: all 248 KB, in a generated SoC |
| `mapping22` | The same with 22-bit mapping and the PSRAM model: all 4088 KB |
| `mapping23` | The same with 23-bit mapping (MAPX) and the two PSRAM dies: all 8184 KB |
| `sdspi_*` | SD card SPI controller (SDHC and SDSC) against a card model |
| `gpio_8`, `gpio_16`, `timer`, `spi_1`, `spi_4`, `i2c`, `i2c_div0`, `i2c_stretch`, `ps2`, `sound`, `sound_pre` | GPIO, timer, SPI, I²C, PS/2 keyboard and sound from the peripheral library (docs/soc.md §8); `sound_pre`, the sound at twice the clock, in steps of two cycles |
| `gpu` | The GPU's picture: the bitmap from the VRAM (SDRAM model) through the palette, with the text over it (transparency), three frames compared pixel by pixel ([docs/gpu.md](docs/gpu.md)) |
| `blit`, `blit2` | The GPU's blitter: a random VRAM and 300 random commands (fills, blits with transparency and flips, lines, tilemaps, writes, clips...) written to its FIFO; the whole VRAM compared with the reference (sim/gpu_ref.py) ([docs/gpu.md](docs/gpu.md) §5) |
| `blit_dma`, `gpu_dma` | The GPU's DMA: in the random streams, on a model of the CPU's RAM; and in the whole SoC, coherent with the cache (a program on the CPU) ([docs/gpu.md](docs/gpu.md) §6) |
| `audio`, `audio2` | The sound by samples: 8 voices against the reference (sim/audio_ref.py), a random script over 700 output samples, saturation at the end ([docs/audio.md](docs/audio.md) §8) |
| `audio_soc`, `emu_audio` | The sound by samples in the whole SoC (samples written by the GPU, played with interrupts; not the old words after new samples) and the same in the emulator |
| `emu_gpu` | The emulator's GPU: random command streams (with DMA) through its CMD, the VRAM and the RAM compared with the reference ([docs/gpu.md](docs/gpu.md) §7) |
| `emu_gfx` | The BASIC's TILEMAP, TPUT, PAINT, GSAVE and PSAVE on the emulator's Tang Nano 20K |
| `cc11` | The C compiler ([docs/cc11.md](docs/cc11.md)) on chibicc's tests adapted to 16 bits: each compiled by cc11, assembled by as11, linked by ld11 and run on the ISA model; and the small C library of `sw/c` built by cc11, with its test and generated arithmetic |
| `cc11_o0` | The same as `cc11` with `cc11 -O0` (the optimizer off): both code generators kept right |
| `cc11_diff` | cc11 against GCC pdp11 on 12 random C programs ([sim/cc11_diff.py](sim/cc11_diff.py)): GCC at `-O0` and `-Os`, cc11 with and without its optimizer, run on the ISA model, the same output; without GCC, against clang for the MSP430 run by `lli` ([sim/oracle16.py](sim/oracle16.py)) |
| `cc11_abi` | The same with 24 random programs of calls ([sim/cc11_abi.py](sim/cc11_abi.py)): parameters of every type passed on, structures by value and returned, pointers to functions, variadic and recursive functions |
| `cc11_csmith` | The same with 12 programs of csmith, fetched and built ([sim/cc11_csmith.py](sim/cc11_csmith.py)) |
| `cc11_suites` | c-testsuite and TinyCC's tests, fetched, on the ISA model ([sim/cc11_suites.py](sim/cc11_suites.py)): the known results, with their reasons, in [sim/cc11_suites.txt](sim/cc11_suites.txt); `cc11_torture`, on request, GCC's torture tests ([docs/cc11.md](docs/cc11.md) §8) |
| `cc11px` | C programs as executables (cc11's driver, run-time and C library, [docs/cc11.md](docs/cc11.md)) in the emulator, on the Tang Nano 9K and 20K: the C library checks itself (memory, files, libsys from C, floating point), exit codes, a trap and data in page 5 from the BASIC's `RUN`, the examples of `sw/cc11/examples` |
| `picolibc` | picolibc built by cc11 ([docs/cc11.md](docs/cc11.md) §5): 18 of its own tests and the evaluation's common test on the ISA model, each exiting with 0 as with GCC |
| `stardrift` | The game of [docs/stardrift.md](docs/stardrift.md) on the emulator's Tang Nano 20K, playing its demonstration: the title, a game at 40 s (the scoreboard, no frame dropped, the ship, the rock and the stars in the picture, the effects on both sides of the sound), and with one ship a game played to its end |
| `gemfall` | The game of [docs/gemfall.md](docs/gemfall.md), one executable: the title, the same game on the emulator's Tang Nano 9K and 20K (held at its frame 1800: the same screen on both, the scoreboard, rock, dirt and gems), the sound of the tune and the effects, and with one life a game played to its end |
| `crosstide` | The game of [docs/crosstide.md](docs/crosstide.md), one executable: the title, the same game on both emulated boards (held at its frame 1800: the same screen, the scoreboard, logs, water and cars), the sound, the autopilot past the first level, and with one hiker a game played to its end |
| `salvo` | The game of [docs/salvo.md](docs/salvo.md), one executable: the title, the same game on both emulated boards (held at its frame 1800: the same screen and picture, shots, the ground and both tanks), the sound, and a one-round match played to its end with the damage done by the enemy |
| `deepkeep` | The game of [docs/deepkeep.md](docs/deepkeep.md), one executable: the title, the same game on both emulated boards (held at its frame 1800: the same screen and picture, walls and the hero, the autopilot gone down or fought), the sound, and from floor 9 a game played to its end |
| `coil` | The game of [docs/coil.md](docs/coil.md), one executable: the title, the same game on the emulator's Tang Nano 9K and 20K and Tang Primer 20K (held at its frame 1800: the same screen and picture, the walls, the snake and its meal), the sound, and with one life a game played to its end |
| `rebound` | The game of [docs/rebound.md](docs/rebound.md), one executable: the title, the same game on the three Tang boards of the emulator (held at its frame 1800: the same screen and picture, bricks broken, the wall and the bat), the sound, and with one ball a game played to its end |
| `orewander` | The game of [docs/orewander.md](docs/orewander.md) on the emulator's Tang Nano 20K and Tang Primer 20K: the title over the world, its map past 4 MB, the same game on both boards (held at its frame 1800: the same screen and picture, ore picked up, the tracks and the rover), the sound, and with a short tank games played to their end |
| `reel` | The demonstration of [docs/reel.md](docs/reel.md) on the emulator's Tang Nano 20K and Tang Primer 20K: 64 frames made in the extra memory past 4 MB, its checks of the memory (the mapping, libsys's banks) and of the DMA passed, the film played by DMAIN, the same on both boards |
| `utils` | The native utilities of [docs/utils.md](docs/utils.md), run from the BASIC on the emulator: Files on the Tang Nano 9K and 20K (the list, a text and a program shown, copies to the RAM disk and the flash, a rename, a deletion, then `DIR` and `LOAD` in the BASIC), Memory (bank 0, a word and an instruction written in bank 4 that `DEEK` reads, the I/O page), System (the board and memory, the memory test good and with an error made on purpose), Edit (its text and undo against a model on the PC; files edited and saved on both boards, compared byte by byte; a program written, loaded and run), Asm (programs with libsys, macros and included files, the executables as `as11`'s and `ld11`'s byte by byte; run from the editor and back; its errors; the RAM disk nearly full), and the disassembler against the emulator's on every word |
| `asm_native` | The native assembler ([docs/utils.md](docs/utils.md) §6), built for the PC, against `as11` and `ld11`: the same code and the same errors on random programs, whole, spoiled and at the limits, with macros, included files, sections and libraries, and on the repository's sources |
| `softfp` | `float` and `double` in software (`sw/cc11/libcc11/fp.s`, [docs/cc11.md](docs/cc11.md)): its model in C against the PC's FPU, bit for bit, and `fp.s` on the ISA model against the PC |
| `exec` | The loader on the emulator's Tang Nano 9K and 20K ([docs/loader.md](docs/loader.md)): a program in assembler linked with libsys, run from a BASIC program with `RUN "SD:PROG"` and back (its variables, `EXITCODE`, a file it wrote on the RAM disk), one that runs another, the errors, and `--exec` |
| `emu_sample`, `assets` | The BASIC's sound by samples on the emulator's Tang Nano 20K (SLOAD, SPLAY, the recorded sound compared sample by sample), and `tools/assets.py` with PLOAD and GLOAD (pictures and WAVs from the PC; needs Pillow and numpy) |
| `vga`, `vga_2clk` | 40×30 text screen: the image rebuilt from the syncs, pixel by pixel, with the CPU reading the screen at the same time; `vga_2clk`, on a pixel clock of its own (25.2 MHz) with the CPU at 50.4 |
| `flash` | Boot from the flash, on a test SoC with the boards' peripherals (sim/socs/flashboot.toml): the boards' ROM with valid firmware, without firmware, with a bad checksum and with the button; and the flash writer (JEDEC ID, erase, program and verify), against an SPI flash model |
| `firmware_tang9k` | The firmware ([docs/firmware.md](docs/firmware.md)) on the Tang Nano 9K SoC, booted from the flash (at 0): the RAM in the PSRAM models (both dies), a modelled PS/2 keyboard types BASIC commands and the screen is compared (Spanish letters, editing, two-row lines, colors) |
| `sdram`, `sdram_50`, `sdram_ref` | SDR SDRAM controller (the GW2AR-18's) on the system clock, against a model that checks the commands and the timing: line writes and reads over the 8 MB, at 25.2 and 50.4 MHz, and with requests meeting refreshes ([docs/tang20k.md](docs/tang20k.md) §3) |
| `sdram_mp` | The SDRAM controller with its four clients at once (the cache, the video, the sound, the blitter with byte masks), every word read checked against a mirror |
| `uart_spd` | The console line's three speeds (the UART's divisors, the DL11's XCSR bits 4–3, back to 0 with RESET) |
| `i2s`, `i2s_mono`, `i2s_lj` | The I2S output to the MAX98357A amplifier, against a modelled receiver: both channels, or `(L + R) / 2` in both ([docs/tang20k.md](docs/tang20k.md) §4); left-justified, for the PT8211 of the Tang Primer 20K's Dock |
| `firmware_primer20k` | The firmware on the Tang Primer 20K SoC: the RAM in the DDR3 (a model of its controller's user side), the firmware at 0x200000 in the flash, the GPU's drawing read back ([docs/primer20k.md](docs/primer20k.md)) |
| `mapping_sdram` | The 23-bit mapping on the SDRAM model, split as on the Tang Nano 20K: its 6144 KB, and a bus error past them |
| `firmware_tang20k` | The firmware on the Tang Nano 20K SoC: the RAM in the SDRAM model, the firmware at 0x200000 in the flash |
| `hdmi` | The HDMI output: our own transmitter; the TMDS stream decoded as a sink: every pixel of three frames, the packets and their ECC, the audio samples of both channels and their parity ([docs/tang9k.md](docs/tang9k.md) §4) |
| `basic` | The BASIC ([docs/basic.md](docs/basic.md)) on a Python model of the Tang Nano 9K: 22 tests that type and compare the screen (files on the flash and the SD card included) |
| `sd_hc`, `sd_sc` | SD card in software (libc) through the SPI of a generated SoC, against an SDHC and an SDSC card model (needs the toolchain) |
| `emu` | The emulator ([docs/emu.md](docs/emu.md)): the CPU in lockstep with the ISA model (1.6 million steps), the disassembler, the debugger, the monitor, the peripherals test program and the BASIC of the Tang Nano 9K with its files, also `sdcard.py` through SERVE, from a file and over `--tcp` (needs a host C compiler) |
| `gui` | The emulator's desktop application ([docs/emu.md](docs/emu.md) §7): its emulation layer with no windows (BASIC typed, breakpoints, steps, SD card, serial console, keys) and the application running a program offscreen (needs CMake, Qt 6 and SDL3) |
| `cc` | The emulator's cycle model (exact mode) against the RTL with Icarus Verilog, cycle by cycle: the directed and 300 random programs on the core, and `mapping.s` on the SoC with the serial SRAM and the cache (needs a host C compiler) |
| `socgen` | SoC generator: the generated output is up to date and a SoC with all the peripherals passes its test program ([docs/socgen.md](docs/socgen.md)) |
| `diag` | Our own diagnostics ([docs/diag.md](docs/diag.md)): 7 groups, about 2,900 cases, on the core and in lockstep with the model |
| `diag_irq` | Interrupt diagnostic in the SoC simulation |
| `gcc` | C programs (random 8-, 16- and 32-bit arithmetic, `long` through a pointer, libc), with and without EIS, on the model and on the core in lockstep (needs the toolchain: [docs/c.md](docs/c.md)) |
| `load` | `tools/load.py` against the real monitor running on the ISA model |
| `asm` | The assembler's features: long jumps (run on the model), macros, `.rept`/`.irp`, conditionals, expressions, every error at once and the listing |
| `ld` | Objects, the linker and the librarian (`as11 -o`, `ld11`, `ar11`; [docs/toolchain.md](docs/toolchain.md)): random programs split into modules give the same bytes as in one piece; calls and long jumps between modules on the model; libraries; the errors; the `.px`; `.case`, `.weak` and `--defsym` |
| `m6502`, `conv6502` | Our 6502 emulator (163 cases), and the 6502 to PDP-11 converter against it: hand-written and 100 random programs, memory, registers and flags compared ([docs/conv6502.md](docs/conv6502.md)) |
| `core_dbg` | Core debug port: halt, registers, step, breakpoints, HALT, interrupts |
| `soc_dbg` | Debug interface through the UART in the SoC, with the `tools/updp11dbg.py` protocol |

The `_fast` variants use memory with no wait states; the others, random waits and latencies.
The test programs are assembled with `tools/asm11.py`, a minimal MACRO-11 style assembler
(numbers in octal; hexadecimal with `0x`).

## Synthesis

The Gowin IDE, 1.9.12.04 or later (looked for in `GOWIN_HOME` or in `C:\Gowin`):
`python tools/gowin_build.py [tang9k | tang20k | primer20k]` ([docs/tang9k.md](docs/tang9k.md),
[docs/tang20k.md](docs/tang20k.md), [docs/primer20k.md](docs/primer20k.md)).

## On the board

Each board carries its SoC ([socs/tang9k.toml](socs/tang9k.toml),
[socs/tang20k.toml](socs/tang20k.toml), [socs/primer20k.toml](socs/primer20k.toml)): the
classic profile with the mapping registers and the RAM outside the FPGA, GPIO (LEDs and a
button), timer, SPI to the microSD and the flash, a 40×30 text screen over HDMI, a PS/2
keyboard and sound ([docs/soc.md](docs/soc.md) §5.2). The steps for the Tang Nano 9K (the
others, in their documents):

1. Build: `python tools/gowin_build.py`.
2. Load it with [openFPGALoader](https://github.com/trabucayre/openFPGALoader):
   `openFPGALoader -b tangnano9k boards/tang9k/impl/pnr/updp11_tang9k.fs` (add `-f` to
   write it into the flash).
3. Open the second serial port of the board's USB debugger at 115200 8N1 and press S1
   (reset). Without firmware in the flash the monitor appears: `E 174000 4`, `D 1000 ...`,
   `G 1000`.

### Loading programs

```
python tools/load.py sw/examples/hello.s
```

It assembles the program, deposits it with the monitor's `D` commands, reads it back with `E`
to verify it, runs it at the address of `.end start` and stays as a terminal
(Ctrl+] to quit). It finds the board's UART by itself; otherwise, `-p COMn`. Options:
`--no-verify`, `--no-run`, `--no-terminal`, `--entry ADDR`. The program must not
use the ROM or the `017400`–`017777` area (monitor stack and buffer).

Faster, through the debugger: `python tools/diag.py board` (diagnostics) and
`python tools/cc.py board prog.c` (C; with the board peripherals,
`--soc sw/socs/tang9k`; for example `sw/c/examples/board.c`).

For the board to boot a program by itself, it is written as firmware into the flash:
`python tools/flash.py program prog.s --boot` (`--board` for another board than the Tang
Nano 9K). The ROM copies it to RAM and runs it on every boot; with the button S2 held down
at boot (on the Tang Nano 9K, built with `--s2`), or after `python tools/flash.py
erase`, it enters the monitor ([docs/soc.md](docs/soc.md) §8.9). The micro's firmware, with the
console on the screen and the keyboard and the BASIC (built from `sw/basic` and `sw/libsys`):
`python tools/flash.py program` ([docs/firmware.md](docs/firmware.md), [docs/basic.md](docs/basic.md)).

## Licence

The uPDP-11 (the RTL, the software, the tools and the documentation) is under the **MIT
licence**: [LICENSE](LICENSE). What comes from elsewhere keeps its own:

- `toolchain/src/cc11`: cc11 starts from chibicc by Rui Ueyama, MIT
  ([LICENSE](toolchain/src/cc11/LICENSE), [NOTICE.md](toolchain/src/cc11/NOTICE.md)).
- `sw/cc11/picolibc`: picolibc, under BSD-like and MIT-like licences
  ([COPYING.picolibc](sw/cc11/picolibc/COPYING.picolibc), [NOTICE.md](sw/cc11/picolibc/NOTICE.md)).
  This software includes code developed at Cygnus Support, Inc., by the University of
  California, Berkeley and its contributors, by Sun Microsystems, Inc., and by the other
  authors named in COPYING.picolibc.
- `tools/gcc/patches`: the patches to GCC (optional) are under GCC's licence, GPL-3.0 or
  later ([NOTICE.md](tools/gcc/patches/NOTICE.md)).

# uPDP-11 — The SoC

*[Español](es/soc.md)*

Living document of the **SoC**: everything around the `updp11` core ([core.md](core.md)).
The SoC is generic: memories, Wishbone interconnect, memory map and peripherals are
configured by parameters, and each concrete system (a "classic PDP-11", a console…)
is a **profile** that fixes that configuration.

**Notation:** addresses in octal, as in DEC's documentation, with the hexadecimal in
parentheses.

---

## 1. Initial platform: Xyloni (Trion T8F81C2)

| Resource | Available | Consequence |
|---|---|---|
| Logic | ~7,384 LEs (LUT4 + FF) | The core must stay below ~4,500 LEs to leave room for the SoC |
| Internal RAM | 24 blocks of 5 Kbit (~120 Kbit) | ~12 KB usable at 16 bits; true dual-port blocks |
| Clock | 33.33 MHz oscillator + PLL (only one; divides by powers of 2) | Today 25 MHz: also the VGA pixel clock (§5.2) |
| Storage | 128 Mbit SPI flash, microSD | Boot ROM, cartridges, disk images |
| I/O | FT4232H (UART + JTAG), Pmod, LEDs, buttons | Serial console, expansion through Pmod |
| External RAM | **None** | Later: QSPI PSRAM on a Pmod |

---

## 2. Bus: Wishbone B4 *pipelined*

The whole SoC uses **Wishbone B4 in pipelined mode**, 16 data bits with byte granularity
(`sel[1:0]`), word addresses `adr[PAW-1:1]`. The rules are those of [core.md](core.md)
§3.1: acceptance on `cyc && stb && !stall`, one response (`ack` or `err`) per request and in
order. A block RAM achieves 1 access per cycle.

Additional rules for the SoC slaves:

- If `cyc` drops, the slave discards pending responses (Wishbone abort).
- A classic slave (without `stall`) is connected through a trivial adapter that asserts
  `stall` while a transaction is in progress.

---

## 3. Memory configurations: Harvard and unified

The core comes out as Harvard (`ibus` + `dbus`) or, with its optional arbiter, with a single
port (see [core.md](core.md) §3.1–3.2). The SoC adapts to whatever comes out:

```
 Unified (von Neumann)                      Harvard
 +-------------------+                      +---------+
 | updp11            |                      | updp11  |
 | ibus dbus         |                      | ibus dbus
 |  +v----v+ optional|                      +--+----+-+
 |  +--+---+ arbiter |                         |    |
 +-----|-------------+                         |    +--> decoder --> data RAM,
       |     other masters (video, DMA)        |                     I/O...
 +-----v-----+  |                              +--> instruction memory
 | SoC       |<-+  (same block, reused)             (or port A of a dual-port RAM
 | arbiter   |                                       whose port B goes to dbus)
 +-----+-----+
       |
 decoder --> RAM, ROM, I/O...
```

- **Unified**: a single address space; the core comes out with a single port and the SoC
  adds, if needed, other masters (video, DMA) with the same arbiter chained. It is what
  normal PDP-11 software needs (it reads constants from the code, self-modifying code).
- **Harvard**: each port to its own interconnect. Two variants:
  - *same memory, two ports*: `ibus` to port A and `dbus` to port B of a dual-port RAM.
    Same contents, no contention between fetch and data.
  - *separate spaces*: different memories for instructions and data (like the I/D split of
    the PDP-11/45/70, or a read-only cartridge in a console).

### 3.1 More masters

The SoC reuses the core's arbiter (`updp11_wb_arb2`, described in [core.md](core.md) §3.2)
by chaining it: for example `arb(video, unified core)`. The priority of each level is a
matter for the profile (video usually needs the highest).

---

## 4. Memory map

### 4.1 Principles

- **Neither the core nor the peripherals fix addresses.** Each peripheral decodes only an
  offset within its window; where that window is, the SoC decides.
- **The decoder receives a parameter table**: for each slave, `BASE` and `MASK` on the
  physical address. Each profile has **a single file** with its map.
- Responses have to arrive in order even though each slave has its own latency. The
  decoder distinguishes two classes of slave with the `VAR_LAT` parameter (one bit per
  slave):
  - **Fixed latency** (bit at 0): always responds on the next cycle and never asserts
    `stall` (block RAM and ROM, registers of internal peripherals). Accepts one request per
    cycle.
  - **Variable latency** (bit at 1): any latency and may assert `stall` (external memory,
    SD, bridges to other buses). It is sent one request at a time: while it is pending, the
    decoder stalls everything.
  This way the `stall` towards the master comes from a register ("there is a variable
  transaction pending") and not from comparing the new address with what is pending, which
  on the unified bus is the critical path. The only thing that goes through the address
  decoding is the own `stall` of a variable slave; since it never receives a second request
  while one is pending, it is recommended that it does not use it (that it stores the
  request and responds when it can). By default all slaves are variable (the safe choice);
  the profile declares which are fixed, and in simulation it is checked that they really do
  respond on the next cycle without `stall`.
- An address that does not fall in any slave ends with `err` (trap to `004 (04)` in the core).

### 4.2 Mapping registers (`updp11_map`)

[rtl/soc/updp11_map.v](../rtl/soc/updp11_map.v). They translate the core's 16-bit addresses
into 18-bit physical addresses (256 KB: the whole serial SRAM, §6), 22-bit ones (4 MB) as
on the 22-bit PDP-11s, or 23-bit ones (8 MB: the two PSRAM dies of the Tang Nano 9K,
[tang9k.md](tang9k.md)), with one register of ours on top. They sit between the arbiter and
the cache (or the decoder); the generator adds them with `mapping = true`, and
`phys_bits = 22` or `23` for more than 18 bits ([socgen.md](socgen.md)).

```
 masters --> arbiter --> mapping registers --> cache --> decoder --> slaves
              16 bits                     18, 22 or 23 bits
```

They are compatible with the page registers of the **KT11 kernel mode**, without modes or
protection and with aligned 8 KB pages:

| Address | Register | |
|---|---|---|
| `172340`–`172356` (`F4E0`–`F4EE`) | KISAR0–7 | page n (`n × 020000`) goes to the 8 KB frame in bits 11–7, or 15–7 with 22 bits (physical address = register × 64, as in the KT11; bits 6–0 are ignored and read as 0) |
| `177572` (`FF7A`) | SR0 | bit 0: enable mapping; the others, 0 |
| `172360`–`172376` (`F4F0`–`F4FE`) | MAPX0–7 | only with 23 bits (not DEC): MAPXn holds the physical address bits from 22 up of page n, above its KISAR (bit 0 with 23 bits; the others read as 0) |

- **Not enabled** (after reset): pages 0–6 map to themselves and page 7 to the I/O page,
  the last 8 KB of the physical space (`760000`–`777777`, or `17760000`–`17777777` with 22
  bits), as in a PDP-11 with the MMU off. 56 KB of RAM are visible.
- **Enabled**: each page goes to its frame: with 18 bits, 0–30 are the 248 KB of RAM and 31
  (`7600`, `MAP_IO`) the I/O page; with 22, 0–510 are 4088 KB of RAM and 511 (`177600`)
  the I/O page; with 23, 0–1022 are 8184 KB of RAM and 1023 the I/O page. **Page 7 with
  KISAR7 `177600` and MAPX7 at 0 is the I/O page**, as on a KT11 (on pages 0–6 that is the
  RAM frame just below 4 MB, as any other); with MAPX7 at 1 it is frame 1023, the I/O page
  too. Page 7 has to stay on the I/O page to see the I/O and the ROM; two pages may go to the
  same frame. `MAP_NFR` is the number of RAM frames (31, 511 or 1023).
- **The RAM may stop short of the I/O page** (`sram_top` in the description, the parameter
  `NFR` of `updp11_map`): frames from `MAP_NFR` up to the I/O frame are then a gap where the
  CPU finds nothing, and an access there ends with a bus error (trap to 4), as missing memory
  on a PDP-11. The Tang Nano 20K leaves its top 2 MB so, for the GPU ([tang20k.md](tang20k.md)):
  `MAP_NFR` = 768, 6144 KB of RAM.
- **Physical requests.** A request may come with its physical address already (`phys`,
  `ppa`: the GPU's DMA, [gpu.md](gpu.md) §6): it goes through untranslated, and past the RAM
  it is not RAM either (a bus error).
- With 22 bits there is no MMR3 to turn them on, as on a real PDP-11: the SoC always works
  with 22.
- **MAPX0–7** (23 bits) sit at the addresses of KDSAR0–7, the data-space registers of a KT11
  with I and D space, which this SoC does not have. A KT11 program that does not know them
  leaves them at 0 and sees the first 4 MB, with page 7 on the I/O page, as on a KT11. One
  register a page leaves room for more memory (up to 6 bits each: 28-bit addresses, 256 MB)
  without changing what software sees.
- The RESET instruction clears the enable; the KISARs (and MAPX0–7) are kept. After a system
  reset, all are 0: **before enabling, all eight must be loaded**.
- The debugger goes through the same registers: with mapping enabled it sees the same as
  the CPU.
- To keep the critical path short, the mapper hands the cache, already computed per page,
  whether an access goes to the I/O page or the gap (uncached, to the decoder); the cache
  does not compare the physical address.
- It is not the KT11 MMU: no user mode, page lengths, protection or trap 250. If it is ever
  needed, it can be extended without changing what software already sees.

Test `mapping`: the program [sim/tests_soc/mapping.s](../sim/tests_soc/mapping.s), on a SoC
with the SRAM and mapping ([sim/socs/mapping.toml](../sim/socs/mapping.toml)), tests the
registers, walks the frames from 56 to 248 KB, two pages in the same frame and the return
without mapping, and that RESET turns it off. Test `mapping22`: the same program with 22 bits
and the PSRAM model ([sim/socs/mapping22.toml](../sim/socs/mapping22.toml)), walking the
frames up to 4088 KB; test `mapping23`, with 23 bits and two models, one per die
([sim/socs/mapping23.toml](../sim/socs/mapping23.toml)): MAPX0–7 too, and the frames up to 8184
KB (a frame above 4 MB that went to the first die would overwrite the one 4 MB below); page 7
on KISAR `177600` with MAPX7 at 0 or 1 is the I/O page, and page 1 there with MAPX at 0 is
RAM. Test
`mapping_sdram`, with 23 bits and the SDRAM split as on the Tang Nano 20K
([sim/socs/mapping_sdram.toml](../sim/socs/mapping_sdram.toml)): the frames up to 6144 KB,
and the first and the last frame of the gap give a bus error, reading and writing. On the
board,
[sw/c/examples/mapping.c](../sw/c/examples/mapping.c) writes and checks the 192 KB of frames
7–30 through page 5.

### 4.3 Profile examples

Only as an illustration of what each profile would fix. The real profiles come from a
generator description ([socgen.md](socgen.md)): the implemented classic one (§5) puts the
ROM at `174000` and also carries the switches at `177570`.

*"Classic PDP-11" profile* (compatible with DEC software):

| Range, octal (hex) | Use |
|---|---|
| `000000`–… (`0000`–…) | RAM (the vectors `000`–`776`, `00`–`1FE`, fall here) |
| `160000`–`177777` (`E000`–`FFFF`) | I/O page |
| `173000`–`173777` (`F600`–`F7FF`) | Boot ROM / monitor (`RESET_PC = 173000`) |
| `177546` (`FF66`) | KW11-L style line clock (vector `100`, `40`) |
| `177560`–`177567` (`FF70`–`FF77`) | DL11 style console (vectors `060`/`064`, `30`/`34`) |
| `177776` (`FFFE`) | PSW (`PSW_ADDR`, inside the core) |

---

## 5. "Classic PDP-11" profile (implemented)

[rtl/soc/updp11_soc_pdp11.v](../rtl/soc/updp11_soc_pdp11.v): `updp11_core_unified`, decoder
`updp11_wb_dec` (`VAR_LAT = 0`: today all slaves are fixed latency) and these slaves.
That file is **generated** by [tools/socgen.py](../tools/socgen.py) from
[socs/pdp11_classic.toml](../socs/pdp11_classic.toml) ([socgen.md](socgen.md)); the
generated map is in [socs/updp11_soc_pdp11.md](socs/updp11_soc_pdp11.md).

| Range, octal (hex) | Slave | Detail |
|---|---|---|
| `000000`–`017777` (`0000`–`1FFF`) | RAM, 8 KB (`updp11_wb_ram`), with `HAS_SRAM = 0` | 16 blocks; `017400`–`017777` are used by the monitor |
| `000000`–`157777` (`0000`–`DFFF`) | RAM, 56 KB in the serial SRAM, with `HAS_SRAM = 1` | `CACHE_KB` cache (4 KB on the Xyloni) in front (§6) |
| `174000`–`175777` (`F800`–`FBFF`) | Monitor ROM, 1 KB | 2 blocks; boot at `174000` (formerly at `172000`: the mapping registers go there) |
| `177546` (`FF66`) | KW11-L line clock (`updp11_kw11l`) | 50 Hz; vector `100` (`40`), BR6 |
| `177570` (`FF78`) | Switches / display (`updp11_swr`) | Tied to the virtual panel (§7) |
| `177560`–`177567` (`FF70`–`FF77`) | DL11 console (`updp11_dl11`) | 115200 8N1; vectors `060`/`064` (`30`/`34`), BR4; XCSR bits 4–3 (not DEC): the line's speed, 0 that one, 1 460800, 2 921600 (with `fast`, [socgen.md](socgen.md); for SERVE), 0 after a reset and RESET |
| `177776` (`FFFE`) | PSW | inside the core |
| rest | — | `err` → trap to `004` |

- **Interrupt controller** (`updp11_intc`): N sources with priority and vector set by
  parameters; it hands the core the highest-priority one and returns the ack to it.
  Peripherals request interrupts as in DEC: when the condition (flag and IE) becomes true.
- **RESET instruction**: the core's `bus_init_o` resets the peripherals (not the CPU).

### 5.1 ROM monitor

[sw/monitor/monitor.s](../sw/monitor/monitor.s), assembled with `tools/asm11.py`. Polled
console. Numbers in octal; with a `0x` prefix, hexadecimal. Each word is shown in both
bases: `001000: 012700 15C0`.

| Command | Effect |
|---|---|
| `E addr [n]` | Examine n words (1 by default) |
| `D addr v1 v2 ...` | Deposit consecutive words |
| `G addr` | Run at `addr` with SP = `017400` |

Entry points: `174000` (boot, with a banner) and `174002` (return to the monitor: a program
can end with `JMP @#174002`).

The monitor is in [sw/monitor/core.s](../sw/monitor/core.s); `monitor.s` (the classic
profile) only sets the entry points. The Xyloni ROM, [sw/monitor/xyloni.s](../sw/monitor/xyloni.s),
carries the same core and, on a cold boot, first looks for the firmware in the
configuration flash (§8.9); it takes 964 of the 1,024 bytes.

`tools/load.py` loads programs through the monitor: it assembles, deposits with `D` (lines
of up to 60 characters), verifies with `E`, runs with `G` at the `.end` address and acts as
a terminal. At 115200 baud the monitor keeps up with a whole line without losing
characters; the tool waits for the prompt between lines.

### 5.2 Xyloni board

[boards/xyloni/](../boards/xyloni/): top `updp11_xyloni.v`, interface `updp11_xyloni.isf`
(PLL and pins), constraints `updp11_xyloni.sdc` and Efinity project `updp11_xyloni.xml`.
`python tools/efx_build.py` assembles the ROM (`sw/monitor/xyloni.s`), generates the
`peri.xml` and runs the full flow.

The board carries the **example SoC** [socs/xyloni.toml](../socs/xyloni.toml) (generated into
`rtl/soc/updp11_soc_xyloni.v`; map in [socs/updp11_soc_xyloni.md](socs/updp11_soc_xyloni.md)):
this classic profile plus the mapping registers (§4.2: the 248 KB of RAM in the SRAM), a
5-bit GPIO at `176000 (FC00)`, the timer at `176010 (FC08)`, the SPI at `176020 (FC10)`,
the VGA at `176030 (FC18)` with its screen at `160000 (E000)`, the keyboard at
`176040 (FC20)` and the sound at `176050 (FC28)` (§8); the SPI has the microSD on CS0 and
the configuration flash on CS1 (§8.9). The headers to program it are in
[sw/socs/xyloni/](../sw/socs/xyloni/) (`cc.py --soc sw/socs/xyloni`). Pins:

| Signal | Pin | Use |
|---|---|---|
| `clk33` | `GPIOL_20` (C3) | 33.33 MHz oscillator → PLL → 25 MHz (M=24, DIV=32) |
| `btn1_n` | `GPIOR_02` (C5) | BTN1: reset |
| `uart_rx` / `uart_tx` | `GPIOL_10` (H2) / `GPIOL_11` (F3) | FT4232H, interface 2 (third COM port) |
| `led[0..3]` | `GPIOL_21`, `GPIOR_37`, `GPIOR_16`, `GPIOR_17` | heartbeat, HALT, WAIT, serial activity; or GPIO bits 3–0 if the program sets them as outputs (DIR) |
| `btn2_n` | `GPIOR_15` (C9) | BTN2: GPIO bit 4 (1 = pressed) |
| `sram_*` | Pmod J3 | 23AA02M serial SRAM (§6.3) |
| `snd` | `GPIOL_12` (G1), J3 pin 3 (IO0) | sound (§8.8) |
| `tim_out` | `GPIOL_13` (F1), J3 pin 4 (IO1) | timer waveform |
| `sd_*` | `GPIOL_00` (G5) CS, `GPIOL_03` (G4) DI, `GPIOL_09` (J2) SCLK, `GPIOL_05` (J3) DO | microSD SD1 through the SPI (CS0) |
| `fl_*` | `GPIOL_01_SS_N` (J4) CS, `GPIOL_02_CCK` (H4) CLK, `GPIOL_04_CDI0` (F4) DI, `GPIOL_06_CDI1` (H3) DO | configuration flash through the SPI (CS1, §8.9) |
| `vga_*`, `kbd_*` | J2 | Parallax VGA-PS/2 adapter (#28075), below |

**VGA-PS/2 adapter** (Parallax #28075, 14-pin header) on J2:

| Adapter | Signal | J2 | Ball |
|---|---|---|---|
| 1 | GND | 1 | — |
| 2 | 5 V | 20 (VBUS) | — |
| 3 | keyboard CLK | 8, with 15 kΩ to GND | B9 (`GPIOR_14`) |
| 4 | keyboard DATA | 9, with 15 kΩ to GND | D6 (`GPIOR_13`) |
| 5, 6 | mouse | not connected | — |
| 7, 8 | R1, R0 | 12, 13 | A9, A8 |
| 9, 10 | G1, G0 | 14, 15 | C7, C6 |
| 11, 12 | B1, B0 | 16, 17 | B6, A6 |
| 13, 14 | H, V | 18, 19 | B5, A5 |

The adapter pulls the PS/2 lines up to 5 V with 10 kΩ (it has no divider) and the Trion's
I/Os are not 5 V tolerant: the two 15 kΩ resistors to GND leave the high level at about
3 V. The mouse lines are also pulled up to 5 V: they are not connected. The VGA is 2 bits
per color (470 and 240 Ω) and works at 3.3 V.

**Today, at 25 MHz** (the VGA, §8.6, needs that pixel clock and the PLL, which only divides
by powers of 2, cannot also provide the previous 31.25 MHz), with the mapping registers,
the example peripherals, the VGA (with user-defined characters), the keyboard, the sound
and the 4 KB cache, with the configuration flash on CS1 of the SPI (§8.9): 7,286 of 7,384
LEs (99 %; 5,883 LUT4 and 2,535 FF), all 24 RAM blocks (15 plus 9 dual-port), maximum
26.51 MHz (meets timing). Without the flash it was 7,055 LEs (5,663 LUT4): the SPI with two
CS does not explain those 220 LUTs, which look like synthesis variation; with the board so
full, any small change moves a few hundred. Before, at 31.25 MHz: with mapping, 6,796 LEs
and 31.37 MHz; without it, 6,596 LEs and 31.93 MHz. The figures below are from before.
With block RAM (`HAS_SRAM = 0` in the top) and the same peripherals: 5,841 LEs (79 %),
18 blocks, and in the last build it **does not meet timing** by a small margin (maximum
30.84 MHz); it is not the board configuration. **Tested on the board**:
[sw/c/examples/xyloni.c](../sw/c/examples/xyloni.c) (LED sweep with timer interrupts, BTN2
with interrupt on change, and an SDHC microSD: initialization, block 0, and writing,
reading and restoring a block), [sw/c/examples/screen.c](../sw/c/examples/screen.c) (the
screen and the keyboard), booting from the flash (§8.9),
[sw/c/examples/mapping.c](../sw/c/examples/mapping.c) (the 248 KB of RAM through the mapping
registers), the diagnostics and `clock.c`. The figures below are from before the example
peripherals.

With block RAM (`HAS_SRAM = 0`), with EIS (FPGA multiplier, DIV at 1 bit/cycle, shifts at
1 bit/cycle) and the debug interface (§7): 5,692 of 7,384 LEs (77 %), 18 RAM blocks,
1 multiplier, **31.25 MHz** (PLL M=30, DIV=32; maximum 31.91 MHz). Debugging adds an arbiter
in front of the decoder and the SoC no longer reached 33.33 MHz (maximum 31.85); lowering
the clock was chosen over making the CPU wait between data accesses (from 0 to +19 % of
cycles). Without debugging: 33.33 MHz (maximum 33.56 with EIS, 34.80 without EIS); see
[core.md](core.md) §4.11 and §4.12.
With the serial SRAM and the cache (§6, `HAS_SRAM = 1`, the current value): between 6,138
and 6,237 LEs (83–84 %, depending on the build), 19 RAM blocks (16 for data and 1 for the
cache tags, 2 for the ROM), maximum between 31.40 and 32.92 MHz depending on each build's
placement (meets 31.25 MHz; the critical path is still in the arbiter, not in the cache).
**Tested on the board**: `memtest` and the diagnostics ([diag.md](diag.md)) with the RAM in
the SRAM.
**Tested on the board** (with block RAM): monitor, loader, "Hello, world" and EIS
(`sw/examples/squares.s`, with MUL and DIV). For 50 MHz EX would also have to be split.

## 6. RAM in a serial SRAM, with a cache

With `HAS_SRAM = 1` (the Xyloni board's value) all the RAM, `000000`–`157777`
(`0000`–`DFFF`, 56 KB), is in a Microchip **23AA02M** serial SRAM (256 KB, SPI and SQI,
1.7–3.6 V) on a Pmod, and a cache (`CACHE_KB`: 4 KB on the Xyloni) in block RAM makes it
almost as fast as internal RAM. With the mapping registers (§4.2, the Xyloni) 248 of the
256 KB are used: the cache works with 18-bit physical addresses and the 56 KB visible at a
time are chosen in 8 KB pages. With `HAS_SRAM = 0` it goes back to the 8 KB block RAM and
the pins are left unused.

```
CPU ──┐
      ├─ arbiter ─ cache ──┬─ decoder ─ ROM, I/O            (from 160000)
dbg ──┘            │       │
                   │       └─ (nothing: the RAM does not reach the decoder)
                   └─ updp11_sqi ─ pins ─ 23AA02M          (up to 157777)
```

### 6.1 Cache (`updp11_cache`)

[rtl/soc/updp11_cache.v](../rtl/soc/updp11_cache.v). It sits **in front of the decoder**:
that way a hit does not also pay for the trip through the decoder. Addresses from `TOP`
(`160000`) up bypass the cache to the decoder, one at a time and in order.

- **Size** `CACHE_KB` (the cache's `KB` parameter): 1, 2, 4, 8, 16 or 32 KB; 4 on the
  Xyloni. **Direct-mapped**, 16-byte lines (`KB` × 64 lines), **write-back**. With 8 KB,
  address: tag = bits 15–13, index = bits 12–4, word = bits 3–1 (with another size the
  boundary between tag and index shifts). Each line keeps {valid, dirty, tag} in a separate
  block.
- **Hit**: the request is accepted (stage A: tag and data are read) and on the next cycle it
  is compared (stage B) and answered. One request per cycle is accepted, like the block RAM;
  the response arrives one cycle later than with it. A read right after a write to the same
  word sees the new data (forwarding of the last two writes).
- **Miss**: if the next request has already been accepted, it is held; the bus stalls
  (stall, always from a register). If the victim is dirty it is written to the SRAM, the new
  line is fetched (a write that missed is merged when fetching it), the response is given
  and the held request is replayed. With SCK at half the clock a miss costs about 100
  cycles (about 190 if the victim is dirty).
- **Uncached** (ROM, I/O): about 4 cycles per access. The ROM monitor runs slower, but it is
  only the console.
- **Startup**: walks the lines marking them invalid (one cycle per line: 512 with 8 KB). The
  contents of the SRAM at power-up are undefined, like those of any RAM. The RESET
  instruction does not flush the cache.
- There is no coherence with other masters writing the SRAM directly: there are none.
  Debugging goes through the cache like the CPU.

Resources of the cache alone by size (`python tools/efx_synth.py cache_1k cache_2k
cache_4k cache cache_16k`; the LUTs vary with how Efinity distributes the blocks):

| `CACHE_KB` | RAM blocks | LUT | FF |
|---|---|---|---|
| 1 | 3 | 293 | 278 |
| 2 | 5 | 318 | 281 |
| 4 | 9 | 316 | 284 |
| 8 | 17 | 409 | 287 |
| 16 | 33 (does not fit in the T8, which has 24) | 356 | 291 |

With less cache, blocks are left free for other things (on the Xyloni, 2 KB leaves 12 more
blocks), at the cost of more misses: a program that does not fit in it runs at the pace of
the SRAM.

### 6.2 SQI controller (`updp11_sqi`)

[rtl/periph/updp11_sqi.v](../rtl/periph/updp11_sqi.v). One-line bursts (8 words) in
sequential mode:

| Operation | Sequence | SCK periods | Cycles (`HALF = 1`) |
|---|---|---|---|
| Read | `03h`, 24-bit address, 1 dummy byte, 16 bytes | 2 + 6 + 2 + 32 | 86 |
| Write | `02h`, 24-bit address, 16 bytes | 2 + 6 + 32 | 83 |

- Mode 0: SCK idles at 0; the FPGA changes its outputs on the falling edge of SCK and the
  SRAM samples on the rising edge; the SRAM drives its data after the falling edge
  (tV ≤ 8 ns) and the FPGA captures them on the rising edge, half a period later (40 ns
  with `HALF = 1`).
- `HALF`: cycles per half period; SCK = clock / (2 `HALF`). At 25 MHz, `HALF = 1` gives
  12.5 MHz (the `03h` read allows up to 40 MHz). `SQI_HALF` in the SoC.
- **Startup**: waits `SQI_INIT` cycles (200 µs), sends **RSTIO** (`FFh` with all four
  lines at 1: returns the SRAM to SPI from any mode, in case only the FPGA was
  reconfigured), **EQIO** (`38h` in SPI, with HOLD at 1) to switch to SQI and **WRSR**
  (`01h` in SQI) with the `STATUS` parameter, `4002h`: sequential mode and SRAM outputs
  with the slowest slew rate (SR = `00`, 1.44 V/ns) and 35 % drive strength
  (DRV = `010`). With the breadboard wires, the fastest slew rate (SR = `11`, 6 V/ns) gave
  wrong reads (§6.5). Until then cache misses wait.
- Words are little-endian: the word at `A` is the bytes `A` (low) and `A+1` (high); the
  SRAM sends each byte as nibbles, the high one first.

### 6.3 Connection on the Xyloni

J3 is a 2×7 connector (bank 1A/1B, 3.3 V). The Xyloni guide numbers it by columns: odd on
one row and even on the other; the VBUS and `GPIOL_7` column is not populated. Seen from
the front, with VCC on the left (the top row is the VBUS one, 5 V):

```
          VCC   GND   IO6   IO4   IO2   IO0   (VBUS)
  top:    (13)  (11)  (9)   (7)   (5)   (3)   (1)
  bottom: (14)  (12)  (10)  (8)   (6)   (4)   (2)
          VCC   GND   IO7   IO5   IO3   IO1   (GPIOL_7)
```

The SRAM in DIP-8, on a breadboard:

| J3 | FPGA pin | Signal | 23AA02M |
|---|---|---|---|
| 13, VCC (top) | — | VCC | 8 |
| 12, GND (bottom) | — | VSS | 4 |
| 9, IO6 (top) | `GPIOL_19` (D3) | SIO3 / HOLD | 7 |
| 7, IO4 (top) | `GPIOL_16` (C2) | SCK, with 47 Ω in series on the breadboard | 6 |
| 5, IO2 (top) | `GPIOL_14` (E2) | SIO0 / SI | 5 |
| 10, IO7 (bottom) | `GPIOL_18` (E3) | CS, with 10 kΩ to VCC | 1 |
| 8, IO5 (bottom) | `GPIOL_17` (D2) | SIO1 / SO | 2 |
| 6, IO3 (bottom) | `GPIOL_15` (E1) | SIO2 | 3 |

**Watch out:** Efinix's `PMOD_A_IOn` numbers are not those of a standard Pmod drawing (one
row IO0–IO3 and the other IO4–IO7). A first assignment made with that drawing left SCK on
an unused pin (with a *pull-up*: 3.3 V was measured at idle) and the SRAM did not answer.

- 100 nF between pins 8 and 4, next to the SRAM. Wires as short as possible.
- The SCK resistor damps the edge ringing on the wire; the data lines are direct. The four
  SIOs have a weak *pull-up* in the FPGA (HOLD at 1 while the FPGA is not configured); CS,
  the 10 kΩ one.
- Unused: IO0 (3) and IO1 (4), and VBUS (5 V) and `GPIOL_7`: do **not** connect the SRAM
  to VBUS.

### 6.4 Tests

- `sqi_h1`, `sqi_h2`: the controller against a model of the 23AA02M
  ([sim/tb/sram_23aa02m.v](../sim/tb/sram_23aa02m.v): SPI/SQI, RSTIO, EQIO, READ, WRITE,
  tV, minimum SCK period, bus conflicts).
- `cache_h1`, `cache_h2`: cache + controller + model with a random master (byte and word
  writes, back-to-back requests, conflicts on a few indexes with dirty victims, uncached
  accesses to a slave with random stall and latency) against a mirror.
- `soc_sram`, `soc_dbg_sram`: the SoC console and debug tests with the SRAM.
- On the board: `python tools/load.py sw/examples/memtest.s` writes and checks the 56 KB
  (minus the program and the monitor area) in five passes; since it takes 48 KB more than
  the cache, every line goes out dirty to the SRAM and is read back from it. **Passes on
  the board** (0.9 s per run).

### 6.5 Standalone SRAM test (`boards/xyloni_sramtest`)

A bitstream without a CPU to bring up the SRAM or check the wiring:
`python tools/efx_build.py xyloni_sramtest` (2,209 LEs). It uses the same pins and writes
through the console UART (115200 8N1), one round per second:

```
V0014 PINS idle=F L0=E L1=D L2=B L3=7
  RDSR SPI=4013 (4014)  SQI=5014 (5014)
  DRV=4 SR=2 errors=0000/0100 OK
```

- **PINS**: the SIO lines at idle (`F`, with the *pull-ups*) and with each one driven to 0
  separately (CS at 1): any other value indicates crossed or shorted lines.
- **RDSR in SPI** (status register through SO, without switching to SQI): if it answers,
  CS, SCK, SI, SO and the power supply are fine. It shows the value left by the previous
  round (at power-up, `4014h`).
- **WRSR and RDSR in SQI**: each round tries a drive strength (DRV, 0–7) and a slew rate
  (SR, 0–3) for the SRAM outputs; PROT (bits 12–11) at `10` confirms the switch to SQI.
- **256 writes and reads** of 8 bytes in SQI with SCK ≈ 1 MHz (`clk`/32), counting the
  errors and showing the first one.
- LEDs: LED1 heartbeat, LED2 RDSR in SPI OK, LED3 switch to SQI OK, LED4 no errors.

Simulation: `sim/tb/tb_sramtest.v` with the SRAM model. On the board, with the wiring of
§6.3, all combinations give 0 errors except SR = `11` (between 15 and 51 out of 256, in the
last byte): hence the controller's `STATUS`.

## 7. Debug interface and front panel

[rtl/soc/updp11_dbg.v](../rtl/soc/updp11_dbg.v) shares the console UART (the Xyloni has only
one UART channel) and uses the core's debug port ([core.md](core.md) §3.5). It is also a
second bus master (arbiter `updp11_wb_arb2`, with priority), so it reads and writes memory
and I/O with the CPU running.

```
 UART --+-- updp11_dbg --+-- DL11 (console)
        |                +-- core debug port
        |                +-- Wishbone master (memory and I/O)
```

- **Console mode** (normal): bytes pass through unchanged.
- **Entering debug mode**: a BREAK (the line at 0 for at least 12 bits) followed, after
  12 bits with the line at 1 and within about 50 ms, by the signature `A5 5A C3 3C`. An
  accidental BREAK or a stray byte do nothing.
- **In debug mode** the CPU keeps running unless told to stop. If it writes to the console,
  it waits (XCSR not ready, nothing is lost); what arrives on the line does not reach it.
  It returns to the console with the `EXIT` command or after about 3 s without valid
  commands.
- **Commands** of 6 bytes: `cmd`, `a` (16 bits, low byte first), `b`, CRC-8 (polynomial
  07, initial 0). **Response** of 5: status, value (16 bits), info (bit 0 CPU halted,
  bits 2–1 cause), CRC-8. A partial command is discarded if about 4 ms pass without bytes.

| `cmd` | Command | Effect |
|---|---|---|
| `01` | PING | value `5501` (identification and protocol version) |
| `02` | STATUS | value = PC if the CPU is halted |
| `03` / `04` / `05` | HALT / RUN / STEP | halt, continue, one instruction |
| `06` | RREG a | register a (0–7 R0–R7, 8 PSW); CPU halted |
| `07` | WREG a, b | register a = b; CPU halted |
| `08` | RMEM a | word at a (through the bus) |
| `09` / `0A` | WMEM a, b / WMEMB a, b | write word / byte |
| `0B` | SETBP a, b | breakpoint `b[0]` at a, active if `b[8]` |
| `0C` | EXIT | return to the console |
| `0D` | SETSW a | console switches (what the CPU reads at `177570`) = a |
| `0E` | GETDISP | value = display register (what the CPU writes at `177570`) |

Status: 0 OK, 1 bad CRC (not executed), 2 unknown command, 3 bus error, 4 the CPU is not
halted.

**Size**: about 410 LUTs and 200 FFs (synthesis of the block alone,
`python tools/efx_synth.py dbg`); on the Xyloni, about 460 LEs. To get there, timeouts are
counted in bit times with a common divider (small counters), the response is sent byte by
byte computing the CRC on the fly, and register, address and data come straight from the
received command, which does not change while it executes (bytes arriving meanwhile are
ignored).

**On the PC**: [tools/updp11dbg.py](../tools/updp11dbg.py) is the library and a command line
(`regs`, `halt`, `run`, `step`, `mem`, `dep`, `set`, `bp`, `load`), and
[tools/panel.py](../tools/panel.py) the front panel (Tkinter) with an integrated console;
see [programming.md](programming.md). On the board, LED1 blinks faster in debug mode.

## 8. Peripheral library

Generic peripherals for building SoCs (phase 8). They follow DEC's conventions: a CSR with
bit 7 as "done" or "ready", cleared by writing 0, and bit 6 IE; one vector per source;
setting IE with bit 7 already at 1 requests the interrupt. The request is held until the
CPU's ack, and is withdrawn when IE is cleared or bit 7 is cleared; a new event in the same
cycle as the ack requests again. 8-byte window each, no wait states.

**Addresses and vectors**: there is no applicable DEC standard (the KW11-P would go at
`172540`, inside the monitor ROM). The new peripherals go in their own block of the I/O
page and with floating vectors from `300 (C0)`, like DEC's optional ones; the SoC generator
assigns them.

### 8.1 GPIO (`updp11_gpio`)

[rtl/periph/updp11_gpio.v](../rtl/periph/updp11_gpio.v). `W` bits (1 to 16), each one an
input or an output.

| Offset | Register | |
|---|---|---|
| `+0` | CSR | bit 7 CHG: some input has changed; bit 6 IE |
| `+2` | DIR | 1 = output |
| `+4` | OUT | value of the outputs |
| `+6` | IN | pins, synchronized (read only; outputs read as they are on the pin) |

Only input bits count for CHG; with IE, each change requests an interrupt. Bits above `W`
read as 0. Outputs to the outside: `gpio_o` and `gpio_oe` (for a bidirectional pin, or only
`gpio_o` if the pin is an output). Synthesis with 8 bits: 56 LUTs, 52 FFs. Tests: `gpio_8`,
`gpio_16`.

### 8.2 Timer (`updp11_timer`)

[rtl/periph/updp11_timer.v](../rtl/periph/updp11_timer.v). A simplified KW11-P: 16-bit
down counter with a prescaler and a square-wave output (simple sound, one-bit PWM).

| Offset | Register | |
|---|---|---|
| `+0` | CSR | bit 0 RUN, bit 1 REP, bits 3–2 prescaler, bit 5 OUT, bit 6 IE, bit 7 DONE, bit 15 OVF |
| `+2` | CSB | reload value; writing it also loads the count |
| `+4` | CTR | current count (read only) |
| `+6` | — | reads 0 |

- **RUN**: setting it loads the count from CSB and the prescaler starts over.
- **Prescaler**: one step every 1, 8, 64 or 1024 cycles. **Period**: CSB steps (0 = 65536).
- **End of count** (from 1 to 0): DONE to 1 and OUT toggles. With **REP** it reloads from
  CSB and continues; without REP it stops (RUN to 0, count to 0).
- **OVF**: end of count with DONE still at 1 (a lost interrupt); cleared by writing 0 to
  bit 15.
- **OUT** comes out on `tout`; it can be written to set the level. A wave of `f` Hz: REP,
  `CSB = CLK_HZ / (2 · f · prescaler)`.
- It is a timer, not a sound generator: that is what the sound peripheral is for (§8.8).
  On the Xyloni the wave comes out on J3 pin 4 (IO1).

Watch out: `MOV #RUN,CSR` also clears DONE and sets OUT to 0; to keep them, use
`BIS`/`BIC`. Synthesis: 109 LUTs, 26 ADDs, 68 FFs. Test: `timer`.

### 8.3 SPI (`updp11_spi`)

[rtl/periph/updp11_spi.v](../rtl/periph/updp11_spi.v). 8-bit master, all four modes, no
FIFO; `NCS` select lines (1 to 4) driven by the program.

| Offset | Register | |
|---|---|---|
| `+0` | CSR | bit 0 CPHA, bit 1 CPOL, bit 2 LSB (low bit first), bit 6 IE, bit 7 DONE (ready, read only), bits 11–8 CS (1 = CSn at 0) |
| `+2` | DATA | writing starts the transfer of the low byte (ignored with DONE at 0); reading gives the last byte received |
| `+4` | DIV | SCK = clock / (2 (DIV + 1)), 8 bits; 255 after reset |
| `+6` | — | reads 0 |

- **CPHA = 0**: MISO is sampled on the first edge of each bit (the one leaving idle) and the
  next bit goes out on the second; **CPHA = 1**, the other way round. CPOL is the idle level
  of SCK.
- **DONE** is "ready", like XCSR in the console: 0 during a transfer (16 SCK half periods),
  1 when it ends. With IE it requests an interrupt when it ends.
- At 25 MHz, with DIV = 0 SCK runs at 12.5 MHz; to initialize an SD card (100–400 kHz),
  DIV = 62 (198 kHz). `sd_init` computes it from `UPDP11_CLK_HZ`.

Synthesis with 1 CS line: 69 LUTs, 9 ADDs, 47 FFs. Tests `spi_1`, `spi_4`: against a
separately modelled slave, all four modes with the high or the low bit first and three DIVs.

### 8.4 I²C (`updp11_i2c`)

[rtl/periph/updp11_i2c.v](../rtl/periph/updp11_i2c.v). Byte-level master, single master on
the bus; supports the slave stretching the clock (*clock stretching*). Open-collector pins:
`scl_oe`/`sda_oe` at 1 pull the line to 0; the pull-ups are external.

| Offset | Register | |
|---|---|---|
| `+0` | CSR | commands: bit 0 START, bit 1 STOP, bit 2 WRITE, bit 3 READ, bit 4 NAK; status: bit 5 RXNAK, bit 6 IE, bit 7 DONE |
| `+2` | DATA | byte to send / last byte received (not written with DONE at 0) |
| `+4` | DIV | quarter of an SCL period = DIV + 1 cycles (SCL = clock / (4 (DIV + 1))); 255 after reset |
| `+6` | — | reads 0 |

- Writing the CSR with some command bit (0–3) and DONE at 1 starts the command; the bits
  are executed in the order START, WRITE or READ, STOP, and read as 0. START with the bus
  already taken is a repeated START.
- **WRITE** sends DATA and sets **RXNAK** if the slave did not answer ACK. **READ** receives
  a byte into DATA and answers ACK, or NACK with **NAK** (the last byte of a read).
- A read of a register of an EEPROM at address `120 (50)`: DATA = `240 (A0)` and
  START+WRITE, DATA = register and WRITE, DATA = `241 (A1)` and START+WRITE, READ (…) and
  READ+NAK+STOP.
- While the slave holds SCL at 0 the clock stops. At 25 MHz: 99 kHz with DIV = 62, 391 kHz
  with DIV = 15.

Synthesis: 93 LUTs, 9 ADDs, 55 FFs. Tests `i2c`, `i2c_div0`, `i2c_stretch`: against a
separately modelled EEPROM-like slave (multi-byte write, read with repeated START, NACK of
an address that does not exist, the slave stretching the clock).

### 8.5 SD card

In software, over the SPI (§8.3): `sd_init`, `sd_read` and `sd_write` in the libc
([c.md](c.md) §4.1), with no hardware of its own. On the Xyloni, the SD1 socket goes to
`GPIOL_00` (G5, CS), `GPIOL_03` (G4, DI), `GPIOL_09` (J2, SCLK) and `GPIOL_05` (J3, DO).

The earlier hardware controller, [rtl/periph/updp11_sdspi.v](../rtl/periph/updp11_sdspi.v)
(initialization and 512-byte blocks; tests `sdspi_hc` and `sdspi_sc`), remains as a
reference, outside the SoC: it takes about 740 LUTs, against the SPI's 69.

### 8.6 VGA text screen (`updp11_vga`)

[rtl/periph/updp11_vga.v](../rtl/periph/updp11_vga.v). **40×30 characters** in 640×480 at
60 Hz (square pixels), with 8×8-dot characters drawn doubled (16×16 pixels) and 2-bit color
per component. The timing and the picture run on the pixel clock, which has to run at
25 MHz (25.175 nominal; monitors accept 25.0): the system clock itself, or one of its own
(`OWN_PCLK`; in a generated SoC, `pixel_hz`: the Tang Nano 20K, [tang20k.md](tang20k.md) §6),
the CPU's side of the RAMs on the system clock and the other on the pixel one, VBL brought
over by a toggle and UCH by two flip-flops.

| Window | Register | |
|---|---|---|
| `160000`–`167777` (4 KB) | screen | one word per character, `row × 40 + column` (1,200 used): bits 7–0 code, 11–8 ink, 15–12 background |
| `+0` (peripheral block) | CSR | bit 7 VBL: vertical retrace has started (60 per second; writing 0 clears it); bit 6 IE; bit 0 UCH: codes `C0`–`FF` come from the user-defined characters |
| `+2` | FRM | frames since reset (read only) |
| `+4` | UADR | address in the user-defined characters: (code − `C0`) × 8 + row (9 bits); advances by itself with each access to UDAT |
| `+6` | UDAT | row at UADR (8 bits; the leftmost dot is bit 7): read or written, and UADR advances |

- **Colors**: 16, fixed CGA-like palette (0 black, 1 blue, 2 green, 3 cyan, 4 red,
  5 magenta, 6 brown, 7 light gray, 8 dark gray, 9–14 the light versions, 15 white).
- **Font** of its own, [sw/font/font8x8.txt](../sw/font/font8x8.txt): editable text (each
  character, 8 rows of `#` and `.`), which [tools/font.py](../tools/font.py) turns into the
  2 KB ROM (`font.hex`; `efx_build.py` generates it) and a PNG sample. `00` empty;
  `01`–`0F` arrows, card suits and symbols; `10`–`1F` á é í ó ú ñ Ñ ü ¿ ¡ ª º ç Ç € π;
  `20`–`7E` ASCII; `7F` block; `80`–`8F` 2×2 quadrants; `90`–`9F` box-drawing lines;
  `A0`–`AF` shades, halves and horizontal bars; `B0`–`BF` vertical bars, triangles and
  squares; `C0`–`FF` 2×3 sextants.
- **User-defined characters**, as on the VIC-20 or the C64: the ROM font is left untouched;
  64 characters in RAM (at power-up, 0) replace codes `C0`–`FF` while UCH is 1. They are
  defined by writing UADR and then the rows one after another to UDAT; turning UCH off
  brings back the original font.
- **Memory**: the screen and the user-defined characters, in true dual-port blocks
  (`EFX_DPRAM_5K`): the CPU reads and writes on one side and the VGA reads on the other.
  8 blocks for the screen, 1 for the user-defined characters and 4 for the font.
- **VGA**: 640×480 at 60 Hz, 800-pixel line (640 + 16 + 96 + 48) and 525-line frame
  (480 + 10 + 2 + 33); both syncs active low. The timing restarts only with the board's
  reset (`rst_t`), not with the bus INIT (`rst`, the RESET instruction): the picture is
  not cut, and an HDMI output that follows it stays in step (the Tang Nano 9K,
  [tang9k.md](tang9k.md) §4).
- On a write, the CPU's side of the screen RAM does not read (what a write returns is not
  used): the "normal" mode of the dual-port block RAMs, which the Gowin GW1N-9 has (it
  does not have read-before-write).

Synthesis: 98 LUTs, 55 ADDs and 91 FFs; 4 RAM blocks (the font) and 9 dual-port ones (the
screen and the user-defined characters). Test `vga`: writes a full screen and the 64
user-defined characters (and reads them back), checks the registers and the interrupt, and
with UCH at 1 dumps two frames of the signal with the CPU reading the screen at the same
time, and [sim/vga_check.py](../sim/vga_check.py) rebuilds the image from the syncs and
compares it pixel by pixel (it leaves a capture in `sim/build/vga.png`).

### 8.7 PS/2 keyboard (`updp11_ps2`)

[rtl/periph/updp11_ps2.v](../rtl/periph/updp11_ps2.v). Receiver: the bytes sent by the
keyboard (scan codes, normally from set 2), untranslated. Listen-only: it sends no commands
to the keyboard (nor turns on its LEDs).

| Offset | Register | |
|---|---|---|
| `+0` | CSR | bit 7 DONE (there is a byte; reading BUF clears it), bit 6 IE |
| `+2` | BUF | bits 7–0 the byte; 15 ERROR (14 or 13), 14 OVERRUN (arrived with DONE at 1), 13 FRAMING (bad start, odd parity or stop) |

Like the DL11 console receiver. The lines are synchronized, the clock is filtered (stable
for 8 cycles) and a partial frame is discarded after 200 µs without edges (`CLK_HZ`).
Synthesis: 48 LUTs, 12 ADDs and 63 FFs. Test `ps2`: against a modelled keyboard, with good
bytes, parity and stop errors, lost data, a cut frame and bounces on the clock.

### 8.8 Sound (`updp11_sound`)

[rtl/periph/updp11_sound.v](../rtl/periph/updp11_sound.v). One square-wave voice with
volume, without interrupts (durations, with the line clock or the timer).

| Offset | Register | |
|---|---|---|
| `+0` | FRQ | note: f = step / (16 × (FRQ + 1)), with steps of about 25 MHz on every board (below); from 24 Hz (65535) to several kHz; the 440 Hz A is 3550 |
| `+2` | VOL | bits 3–0: volume, from 0 (silence) to 15 |

- **Steps**: a step is `PRE` clock cycles (1 at 25 MHz, 2 at 50.4 MHz; a generated SoC
  works it out from `CLK_HZ`, the clock / 25 MHz rounded), so that FRQ means the same
  whatever the clock and the same firmware plays the same notes.
- **One-bit output, by PWM**: while the wave is at 1, the pin is on VOL out of every 16
  steps (at the step / 16: about 1.56 MHz); while it is at 0, off. A resistor and a
  capacitor (for example 1 kΩ and 10 nF to GND) remove the PWM and leave the wave with its
  volume, for an amplifier or a small speaker (with a transistor).
- Changing FRQ does not cut the wave: it takes effect from the next half period.
- On the Xyloni it comes out on J3 pin 3 (IO0).
- The wave and the volume are outputs too (`wave`, `vol`; in a generated SoC, with
  `level = true`), for a digital audio output: on the Tang Nano 9K, the HDMI audio
  ([tang9k.md](tang9k.md) §4).

Synthesis: 51 LUTs, 17 ADDs and 59 FFs. Test `sound`: from the pin it measures the period
of the wave and the on-time ratio (½ × VOL/16) with several FRQ and VOL. Example:
[sw/c/examples/sound.c](../sw/c/examples/sound.c).

### 8.9 Configuration flash (Xyloni)

The Xyloni keeps the bitstream in a 128 Mbit SPI flash (U5, a W25Q128JV: JEDEC ID
`EF 70 18`, read on the board). After configuration, its pins are normal FPGA I/Os, and the
SoC uses it as the **second select of the SPI** (§8.3), with no hardware of its own: CS1.
The board top routes SCK and MOSI to the microSD and to the flash, and takes MISO from
whichever has its CS active.

| Flash (U5) | Ball | Trion pin |
|---|---|---|
| /CS (1) | J4 | `GPIOL_01_SS_N` |
| CLK (6) | H4 | `GPIOL_02_CCK` |
| DI (5) | F4 | `GPIOL_04_CDI0` |
| DO (2) | H3 | `GPIOL_06_CDI1` |

According to the board layout (v1.06), the FT4232H reaches the flash through a bus switch
(Q6) that only opens when programming it (`FT_SPI_ENA`), with `CRESET` at 0 and the FPGA in
high impedance; otherwise the FPGA owns the bus. The flash ground goes through a MOSFET
(Q3) whose gate is driven by pin 52 of the FT4232H (`DDBUS1`, from channel D, which we do
not use): the FT4232H pins start as inputs with pull-up, and the flash stays powered. `/CS`
and `HOLD` have pull-ups (R9, R42).

**After configuration, the flash is left in *deep power-down*** (it does not answer:
everything reads `FF`). It has to be woken with `ABh` and tRES1 (3 µs) waited before
another command; the ROM and the writer do so at the start.

**Map.** From the factory, the board's flash holds a bitstream at `0x000000`–`0x02FFFF`
(Efinity 2024.2 header) and RISC-V code at `0x0E0000`–`0x13FFFF` (the demo application);
from `0x140000` onwards it is free (sampled every 64 KB). So as not to touch it, the
**firmware** goes at `0x200000` (2 MB), and the BASIC programs from `0x300000` to the end,
in 64 KB slots ([basic.md](basic.md) §7). The firmware has a six-word header (low byte first;
[tools/firmware.py](../tools/firmware.py)):

| Offset | Contents |
|---|---|
| `+0` | `050165` (`0x5075`: "uP", low byte first) |
| `+2` | load address |
| `+4` | number of words |
| `+6` | entry point |
| `+10` (`+8`) | sum of the words, modulo 2¹⁶ |
| `+12` (`+10`) | the words |

**Boot.** The board ROM, [sw/monitor/xyloni.s](../sw/monitor/xyloni.s) (the monitor of §5.1
plus the loader), on a cold boot executes RESET, wakes the flash, reads the header with the
`03h` command at SCK = clock / 2, copies the words, checks the sum and jumps to the entry
point with SP = `017400`. If there is no firmware, the sum does not match or it boots with
BTN2 held, it says so on the UART and enters the monitor. Copying 8 KB takes about 20 ms.

**Programming.** [tools/flash.py](../tools/flash.py), with the debugger (§7): it halts the
CPU, loads [sw/flash/writer.s](../sw/flash/writer.s) and the data (up to 52 KB per batch, at
`010000`) into RAM, and lets it run until its HALT. The writer erases in 4 KB sectors
(`20h`), programs in 256-byte pages (`02h`, each after `06h`, waiting for BUSY to clear with
`05h`) and verifies by reading. The tool does not write below `0x200000`, so as not to touch
the bitstream or what the board comes with.

```
python tools/flash.py id                        JEDEC ID
python tools/flash.py program prog.s --boot     firmware: program, verify and boot
python tools/flash.py erase                     no firmware: the ROM enters the monitor
python tools/flash.py read 200000 64            dump
python tools/flash.py write 210000 data.bin     raw data (4 KB aligned)
python tools/flash.py cmd 9F 0 0 0              raw command, with what it answers
```

Test `flash` ([sim/tb/tb_soc_flash.v](../sim/tb/tb_soc_flash.v)): the board SoC with the
`xyloni.s` ROM and a flash model ([sim/tb/spi_flash_model.v](../sim/tb/spi_flash_model.v):
`9F`, `05`, `06`, `04`, `03`, `02`, `20`, `D8`, `B9`, `AB`, with BUSY time and usage errors;
it starts asleep, as on the board). Six boots: valid firmware (it runs it), erased flash,
bad sum and BTN2 (the monitor, with its message), and the writer as firmware reading the
JEDEC ID and programming 600 bytes (erases, programs by pages and verifies without touching
the next sector).

### 8.10 Planned

- Bridge to Wishbone classic for third-party IP.

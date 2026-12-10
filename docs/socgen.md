# uPDP-11 — SoC generator

*[Español](es/socgen.md)*

[tools/socgen.py](../tools/socgen.py) builds a SoC from a TOML description.
A description produces:

| Output | What for |
|---|---|
| SoC Verilog | the whole module: CPU, debugger, memory, decoder, peripherals and interrupts |
| `updp11_soc.h` | registers, vectors and bits for C (included by `updp11.h`) |
| `updp11_soc.mac` | the same symbols for asm11 (`.include "updp11_soc.mac"`) |
| `updp11_soc.inc` | the same for GNU as (`.include "updp11_soc.inc"`) |
| Markdown page | memory map, interrupts, registers and pins |
| `.emu` file | the machine for the emulator ([emu/](../emu)): everything resolved, plus what the board connects |

The top level of each board (PLL, reset, pins, LEDs) is still written by hand: it
instantiates the generated module and connects its ports.

**Notation:** addresses in octal, with the hexadecimal in parentheses.

## 1. Usage

```
python tools/socgen.py socs/pdp11_classic.toml              # generates all the outputs
python tools/socgen.py socs/pdp11_classic.toml --check      # fails if the generated output is not up to date
python tools/socgen.py socs/pdp11_classic.toml --sources    # RTL files the SoC needs
```

The generated output is kept in the repository, so that simulation and the Gowin IDE do not depend
on running the generator; the `socgen` test checks that it is up to date. It is not edited by
hand: the description is changed and the output generated again.

The boards' SoCs are [socs/tang9k.toml](../socs/tang9k.toml),
[socs/tang20k.toml](../socs/tang20k.toml) and [socs/primer20k.toml](../socs/primer20k.toml):
the classic profile with mapping registers, GPIO, timer, SPI, VGA, keyboard and sound, plus
each board's memory and extras ([soc.md](soc.md) §5.2). The classic
profile ([socs/pdp11_classic.toml](../socs/pdp11_classic.toml)), the one used by the SoC
simulations, generates [rtl/soc/updp11_soc_pdp11.v](../rtl/soc/updp11_soc_pdp11.v), the headers in
[sw/c/include](../sw/c/include/) and [sw/include/updp11_soc.mac](../sw/include/updp11_soc.mac),
and [docs/socs/updp11_soc_pdp11.md](socs/updp11_soc_pdp11.md).

## 2. The description

```toml
[soc]
module      = "my_soc"          # name of the Verilog module
description = "My SoC"
clock_hz    = 31250000          # default CLK_HZ
io_block    = 0o176000          # from here on, the peripherals without a fixed address
free_vector = 0o300             # from here on, their vectors

[cpu]
eis      = true                 # MUL, DIV, ASH, ASHC
reset_pc = 0o174000             # inside the ROM

[memory]
sram       = true               # HAS_SRAM: RAM in the serial SRAM with cache
sram_type  = "sqi"              # "sqi": a 23AA02M (updp11_sqi); "psram": a HyperBus PSRAM (updp11_psram); "sdram": a 32-bit SDR SDRAM (updp11_sdram); "ddr3": a DDR3 (rtl/ddr3)
ram_kb     = 8                  # block RAM (without SRAM): up to 32 KB; with mapping, 64 KB or more (the whole RAM, from physical 0)
cache_kb   = 8                  # SRAM cache: 1 to 32 KB
sram_top   = 0o160000           # end of the RAM with SRAM (the rest, I/O and ROM)
sqi_half   = 1
mapping    = false              # mapping registers: 18-bit physical addresses
phys_bits  = 18                 # with mapping: 18 (256 KB), 22 (4 MB) or 23 (8 MB); 22 and 23 need sram_type = "psram", "sdram" or "ddr3"

[rom]
base    = 0o174000
kb      = 1
file    = "monitor"             # monitor_lo.hex, monitor_hi.hex (tools/mkrom.py)

[flash]                         # optional: the flash on CS1 of the SPI (the ROM, the firmware, the tools)
size_mb  = 16
firmware = 0x200000             # where the ROM finds the firmware (64 KB aligned)
slots    = 0x300000             # the firmware's files: 64 KB slots from here...
nslots   = 208                  # ...this many (by default, to the end)

[console]
baud      = 115200
debugger  = true                # updp11_dbg and the arbiter; without it, the UART goes straight to the DL11
fast      = true                # optional: the faster speeds 460800 and 921600 (XCSR bits 4-3, for
                                # SERVE; symbols CON_SPD, CON_SPDM); false keeps one speed (less logic)

[[device]]                      # one per peripheral, in this order
type = "gpio"
name = "buttons"                # optional: prefix of the symbols and the ports
bits = 2
priority = 5                    # optional: BR1 to BR7
# base = 0o176100, vector = 0o340   # optional

[emulator]                      # optional: only for the emulator
rom   = "sw/monitor/boot.s"   # ROM source (assembled with this SoC's asm11 symbols)
firmware = "sw/basic"                # optional: the boot image (the BASIC), into the flash at [flash] firmware
spi0  = ["sd", "flash"]         # per chip select: sd, flash or none
gpio0 = ["led", "led", "button"]   # per bit: led, button or none

[output]                        # optional: paths from the repository root
verilog = "rtl/soc/my_soc.v"    # if missing, next to the description
c       = "..."
gnu     = "..."
asm11   = "..."
doc     = "..."
emu     = "..."
```

Numbers are written in octal with a leading `0o` (TOML syntax). A key the generator does not
know is an error, so that a typo does not go unnoticed.

**With `mapping = true`** the mapping registers ([soc.md](soc.md) §4.2) go between the arbiter
and the cache: the decoder and the cache work with 18-bit physical addresses, the I/O page
sits at `760000`–`777777` and the SRAM gives 248 KB (`sram_top` is then `0o760000`, and
cannot be changed). With `phys_bits = 22`, 22-bit physical addresses: the I/O page at
`17760000`–`17777777` and 4088 KB of RAM (`MAP_IO` = `177600`, `MAP_NFR` = 511). With
`phys_bits = 23`, the registers MAPX0–7 too (`172360`–`172376`) and two PSRAM dies: the I/O
page at `37760000`–`37777777` and 8184 KB of RAM (`MAP_NFR` = 1023). With
mapping, `sram_top` may end the RAM earlier (a multiple of 8 KB, 56 KB at least): from there
to the I/O page the CPU gets a bus error ([soc.md](soc.md) §4.2); the Tang Nano 20K has
`sram_top = 0x600000`, 6 MB, leaving the top 2 MB of its SDRAM to the GPU. The addresses in
the description are the 16-bit ones.

**The `[emulator]` section** says what the Verilog does not need to know: the source of the
ROM and what the board connects to each SPI chip select and to each GPIO bit. It goes, with
everything resolved (addresses, vectors, priorities, interrupt order), into the `.emu`
file: one line per item, `<type> <name> key=value...`, numbers with a leading `0` in
octal. For example, from [socs/tang9k.toml](../socs/tang9k.toml):

```
spi spi0 base=0176020 vector=0310 priority=4 irq=5 cs=2 attach=sd,flash
```

The `.emu` file does not name the sources: it names the profile's compiled images, which
[tools/images.py](../tools/images.py) builds from them in `build/<profile>/` (the ROM, the
font, the firmware and their symbols; [emu.md](emu.md) §2).

**Always present** are the CPU (`updp11_core_unified`), the RAM, the ROM and the DL11 console
at `177560 (FF70)`, with vectors `060 (30)` and `064 (34)`, BR4. With the debugger, it shares
the console UART and is a second bus master. The SRAM pins are always in the interface; with
`HAS_SRAM = 0` they stay inactive.

**With `sram_type = "psram"`** the external RAM is a HyperBus PSRAM (the one inside the
GW1NR-9 of the Tang Nano 9K, [tang9k.md](tang9k.md)): the controller `updp11_psram`, with the
same interface to the cache. Its bus runs on its own clock, the input `psram_clk` (63 MHz),
and the ports that go to `updp11_psram_phy` in the board (the FPGA's DDR I/O cells, with
`psram_clk` 90° later for CK) are on it: `psram_reset_n`, `psram_ck_en`, `psram_cs_n`,
`psram_dq_a[7:0]`, `psram_dq_b[7:0]`, `psram_dq_oe`, `psram_rwds_oe`, `psram_q_r[7:0]`,
`psram_q_f[7:0]`, `psram_rwds_r`, `psram_rwds_f`, `psram_dly_set`, `psram_dly_up`,
`psram_dly_tick`; `psram_cal[31:0]` gives the start-up calibration (two words, B and A,
[tang9k.md](tang9k.md) §3), which the generator also puts on the bus as a read-only device
of its own, `ps` (`PS_D0A`...: 8 bytes in the `io_block`, after the declared devices). With `phys_bits = 23` there are two dies, each with its
own `updp11_psram_phy`: `psram_ck_en`, `psram_cs_n`, `psram_dq_oe`, `psram_rwds_oe`,
`psram_rwds_r`, `psram_rwds_f`, `psram_dly_set` and `psram_dly_tick` have one bit per die,
`psram_q_r` and `psram_q_f` one byte (die 0 in the low bits) and `psram_cal` 64 bits; the
rest go to both. The parameter `PSRAM_INIT` (10000 cycles of
`psram_clk`, 159 µs at 63 MHz) replaces `SQI_HALF` and `SQI_INIT`.

**With `sram_type = "sdram"`** the external RAM is a 32-bit SDR SDRAM (the one inside the
GW2AR-18 of the Tang Nano 20K, [tang20k.md](tang20k.md)): the controller `updp11_sdram`, with
the same interface to the cache, on the system clock. Its ports: `sdram_cke`, `sdram_cs_n`,
`sdram_ras_n`, `sdram_cas_n`, `sdram_we_n`, `sdram_dqm[3:0]`, `sdram_addr[10:0]`,
`sdram_ba[1:0]`, `sdram_dq_o[31:0]`, `sdram_dq_oe` and `sdram_dq_i[31:0]`; the board gives
the SDRAM `clk` inverted as its clock and puts the DQ buffers. The parameters `SDRAM_INIT`
(the start-up wait, 204 µs) and `SDRAM_REF` (cycles between refreshes, 15.2 µs) come from
`CLK_HZ`; a test bench that changes `CLK_HZ` (as for the UART) sets them.

**With `sram_type = "ddr3"`** the external RAM is a DDR3 (the Tang Primer 20K's,
[primer20k.md](primer20k.md)), through the controller of [rtl/ddr3](../rtl/ddr3/README.md):
the SoC has its adapter `ddr3_updp11` (the same four clients as `updp11_sdram`) and gives the
controller's user side to the board, which has `ddr3_gw2a` with the DDR3's pins and clocks.
Its ports, on the system clock: `ddr_ready` (calibrated: until then the cache waits),
`ddr_cmd_valid`, `ddr_cmd_ready`, `ddr_cmd_we`, `ddr_cmd_addr[27:0]`, `ddr_cmd_len[7:0]`,
`ddr_wr_valid`, `ddr_wr_ready`, `ddr_wr_data[31:0]`, `ddr_wr_mask[3:0]`, `ddr_rd_valid` and
`ddr_rd_data[31:0]`: those of `ddr3_gw2a` with `UW` 32 and `LEN_W` 8.

**The `[flash]` section** gives the symbols `FLASH_FW` and `FLASH_SLOTS` (address bits
23–16: 64 KB units) and `FLASH_NSLOTS`, which the ROM ([sw/monitor/boot.s](../sw/monitor/boot.s))
and the firmware's file layer ([sw/libsys/stcore.s](../sw/libsys/stcore.s)) use; the
tools (`tools/flash.py --board`, `tools/sdcard.py --flash --board`, the emulator) read it
from the description too.

## 3. Devices

| `type` | What it is | Address | Vector, priority | Parameters | Ports (`n` = name) |
|---|---|---|---|---|---|
| `kw11l` | KW11-L line clock | `177546 (FF66)` | `100 (40)`, BR6 | `hz` (50) | — |
| `swr` | switches / display (those of the virtual panel) | `177570 (FF78)` | — | — | — |
| `gpio` | GPIO (soc.md §8.1) | block | floating, BR4 | `bits` (1–16, 8) | `n_i`, `n_o`, `n_oe` |
| `timer` | timer (§8.2) | block | floating, BR6 | — | `n_out` |
| `spi` | SPI (§8.3) | block | floating, BR4 | `cs` (1–4, 1) | `n_sck`, `n_mosi`, `n_miso`, `n_cs_n` |
| `i2c` | I²C (§8.4) | block | floating, BR4 | — | `n_scl_i`, `n_scl_oe`, `n_sda_i`, `n_sda_oe` |
| `vga` | 40×30 text screen (§8.6), on a 25 MHz pixel clock (25.2 for HDMI): the system clock, or with `pixel_hz` one of its own (`n_pclk`, with its reset `n_prst` on that clock); its timing restarts only with the board's reset (`rst`, or `n_prst`), not with the bus INIT | registers in the block; screen at `screen` (`160000`, 4 KB) | floating, BR4 | `screen`, `font` (`"font.hex"`), `pixel_hz` (none: the system clock) | `n_r`, `n_g`, `n_b` (2 bits), `n_hs`, `n_vs`; with `pixel_hz`, the inputs `n_pclk`, `n_prst` |
| `ps2` | PS/2 keyboard (§8.7) | block | floating, BR4 | — | `n_clk`, `n_dat` |
| `sound` | one square-wave voice with volume (§8.8), in steps of about 25 MHz whatever the clock (`PRE` from `CLK_HZ`) | block | — | `level` (`false`): the wave and the volume as ports too, for a digital audio output | `n_out`; with `level`, `n_wave`, `n_vol` (4 bits) |
| `audio` | the sound by samples ([audio.md](audio.md)): 8 voices from the GPU's VRAM, mixed in stereo at 48 kHz with the square wave of a `sound` with `level` (if there is one); needs the `gpu` | block (32 bytes) | floating, BR4 | — | `n_l`, `n_r` (16 bits, signed): the mix, a new pair every `CLK_HZ / 48000` cycles, with `n_t` toggling |
| `gpu` | the 2D GPU ([gpu.md](gpu.md)): the bitmap from the VRAM, the top 2 MB of the SDRAM from `sram_top` (6 MB at most), with the text of a `vga` (with `pixel_hz`) over it; needs `sram_type = "sdram"` or `"ddr3"` and 23 bits | block (16 bytes) | floating, BR4 | — | `n_r`, `n_g`, `n_b` (8 bits), `n_hs`, `n_vs`: the picture, on the vga's pixel clock |

- **Addresses**: the DEC ones go at their own address; ours, in the block from `io_block`,
  8 bytes each and in the order of the description. `base` can be set.
- **Vectors**: ours, from `free_vector`, in steps of 4, skipping the ones in use. `vector`
  can be set.
- **Default names**: `gpio0`, `gpio1`…, `tim0`…, `spi0`…, `i2c0`…; the KW11-L is
  `lclk`, the switch register `swr`, the screen `vga`, the keyboard `kbd` and the sound
  `sound`.
- **Several windows**: the VGA has two (its registers and the screen); the generator puts
  them one after the other in the decoder.
- **Interrupts**: at equal priority the earlier one wins (the console first, then the
  devices in order).
- The generator checks that the windows do not overlap (with each other, with the ROM, the
  RAM and the PSW at `177776`), that the addresses are aligned, that no vector is repeated
  and that `reset_pc` is in the ROM.

## 4. Symbols

The DEC ones keep their names (`RCSR`, `RBUF`, `XCSR`, `XBUF`, `LKS`, `SWR`, `DISP`,
`VEC_RX`, `VEC_TX`, `VEC_CLOCK`). Ours, the device name in upper case:
`GPIO0_CSR`, `GPIO0_DIR`, `GPIO0_OUT`, `GPIO0_IN`, `VEC_GPIO0`; `TIM0_CSR`, `TIM0_CSB`,
`TIM0_CTR`; `SPI0_CSR`, `SPI0_DATA`, `SPI0_DIV`; `I2C0_CSR`, `I2C0_DATA`, `I2C0_DIV`. The
bits, by type: `GPIO_CHG`, `GPIO_IE`; `TIM_RUN`, `TIM_REP`, `TIM_PS1`…`TIM_PS1024`,
`TIM_OUT`, `TIM_IE`, `TIM_DONE`, `TIM_OVF`; `SPI_CPHA`, `SPI_CPOL`, `SPI_LSB`, `SPI_IE`,
`SPI_DONE`, `SPI_CS0`…`SPI_CS3`; `I2C_START`, `I2C_STOP`, `I2C_WRITE`, `I2C_READ`,
`I2C_NAK`, `I2C_RXNAK`, `I2C_IE`, `I2C_DONE`; `VGA_CSR`, `VGA_FRM`, `VGA_UADR`, `VGA_UDAT`,
`VGA_SCREEN`, `VGA_VBL`, `VGA_IE`, `VGA_UCH`, `VGA_USER`, `VGA_COLS`, `VGA_ROWS`, `COLOR_BLACK`…`COLOR_WHITE`; `KBD_CSR`,
`KBD_BUF`, `PS2_DONE`, `PS2_IE`, `PS2_ERROR`, `PS2_OVERRUN`, `PS2_FRAMING`;
`SOUND_FRQ`, `SOUND_VOL`. With mapping: `KISAR0`…`KISAR7`, `SR0`, `MAP_EN`
`MAP_IO` and `MAP_NFR` (the RAM frames). With `[flash]`: `FLASH_FW`, `FLASH_SLOTS`, `FLASH_NSLOTS`.

In C they are macros (`GPIO0_OUT = 5;`); `UPDP11_CLK_HZ` is the clock of the description.

```c
#include <updp11.h>                     /* includes updp11_soc.h */

GPIO0_DIR = 017;
GPIO0_OUT = 5;
TIM0_CSB = UPDP11_CLK_HZ / 1024 / 10;   /* 10 Hz */
TIM0_CSR = TIM_RUN | TIM_REP | TIM_PS1024;
```

With another SoC, `tools/cc.py --soc DIR` puts the directory of its `updp11_soc.h` ahead of
the classic profile's one. The libc only uses the console, which is the same in all of them.

In asm11, `.include "updp11_soc.mac"` is looked for next to the source file, in the
directories given (`Assembler(include_dirs)`, `mkrom.build(..., include_dirs)`) and in
`sw/include` (the classic profile's one).

## 5. Tests

`python sim/run.py socgen` ([sim/socgen_check.py](../sim/socgen_check.py)):

- the output generated from each description in `socs/` is up to date;
- [sim/socs/full.toml](../sim/socs/full.toml): a SoC with all the peripherals
  (two GPIOs, one of them 2 bits wide at BR5, timer, SPI with 2 CS, I²C, VGA, PS/2 keyboard
  and sound). The program [sim/tests_soc/peripherals.s](../sim/tests_soc/peripherals.s), in
  its ROM and with its generated map, tests the GPIO (and its interrupt on change), the timer
  (interrupts, repeat and stop), the SPI echoed in two modes, an I²C EEPROM
  ([sim/tb/i2c_eeprom.v](../sim/tb/i2c_eeprom.v)), the VGA screen, the keyboard and the
  sound, and that there were no unexpected interrupts;
- [sim/socs/nodbg.toml](../sim/socs/nodbg.toml): the same without the debugger has to compile.

The usual SoC tests (`soc`, `soc_sram`, `soc_dbg`, `diag_irq`, `gcc`…) use the SoC
generated from the classic profile.

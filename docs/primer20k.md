# The micro on the Tang Primer 20K

*[Español](es/primer20k.md)*

The micro of the Tang Nano 20K ([tang20k.md](tang20k.md)) on a **Sipeed Tang Primer 20K**
(Gowin GW2A-LV18PG256C8/I7, the same family as the Tang Nano 20K's) in its **Dock**: the same
peripherals at the same addresses, the same ROM and the same firmware, assembled with this
SoC's symbols, the CPU at 50.4 MHz and the picture at 25.2. The board has no SDRAM: its memory
is a **DDR3** on the core board. The port goes in steps (phase 13 of the [plan](plan.md)):

1. **The board without the DDR3** (this one): the RAM in 64 KB of the FPGA's block RAM, HDMI,
   the microSD, the flash, the console on the BL702's UART, the Dock's LEDs and keys, the
   sound to the Dock's DAC. **Tested on the board**: the BASIC on HDMI, the RAM (a 28 KB
   array, `BANK 0`, the RAM disk), the files on the flash and on the microSD, the status
   LEDs, the sound through the headphone jack (not yet over HDMI: a monitor without
   speakers; nor key S2).
2. Our own DDR3 controller, with the same four clients as the SDRAM one (the cache, the
   video, the sound, the blitter): the RAM goes to the DDR3, behind a 32 KB cache.
3. The 2D GPU ([gpu.md](gpu.md)) and the sound by samples ([audio.md](audio.md)), as on the
   Tang Nano 20K.
4. A USB keyboard, through the Dock's USB3317 (the Dock has no PS/2).

| | Tang Nano 20K | Tang Primer 20K (step 1) |
|---|---|---|
| FPGA | GW2AR-18 (QN88) | GW2A-18 (PG256): the same logic, more pins |
| RAM | the SDRAM in the package (8 MB, 32 bits) | **64 KB of block RAM** (the DDR3 on the core board: step 2) |
| BASIC memory | 6144 KB, 32 KB cache; `BANK` 0–95 | 56 KB, and 8 KB more for the RAM disk; `BANK` 0 |
| Graphics, sound | the 2D GPU; samples (8 voices) and the square wave; HDMI and the amplifier (I2S) | the text screen; the square wave; HDMI and the Dock's DAC (PT8211, the headphone jack) |
| Keyboard | PS/2 | none yet (USB: step 4); the keys go in through the debugger |
| Flash | 8 MB: firmware at 0x200000, 80 slots from 0x300000 | 4 MB: firmware at 0x200000, 16 slots from 0x300000 |
| Console, debugger | the BL616's UART | the BL702's UART |

The SoC: [socs/primer20k.toml](../socs/primer20k.toml) → [rtl/soc/updp11_soc_primer20k.v](../rtl/soc/updp11_soc_primer20k.v)
([its map](socs/updp11_soc_primer20k.md)); the board:
[boards/primer20k/updp11_primer20k.v](../boards/primer20k/updp11_primer20k.v), with its pins
(`updp11_primer20k.cst`) and clocks (`updp11_primer20k.sdc`).

## 1. Building and loading

```
python tools/gowin_build.py primer20k      # boards/primer20k/impl/pnr/updp11_primer20k.fs
```

As for the other Tang boards (Gowin 1.9.12.04 or later). The flash is on the MSPI pins: the
script makes them regular IO. The design takes **31% of the logic** (about 6,300 LUTs) and 37
of the 46 block RAMs (32 of them the RAM). The 50.4 MHz system clock meets its timing **only
just** (the maximum, 50.5 MHz): with the RAM inside, the bus goes from the CPU through the
mapping and the decoder to the peripherals in one cycle; the cache of step 2 cuts that path,
as on the Tang Nano 20K (61 MHz there).

To load it into the FPGA's SRAM with Gowin's programmer (the Dock's USB-C next to the
BL702), or into the flash:

```
programmer_cli --device GW2A-18C --run 2 --fsFile boards/primer20k/impl/pnr/updp11_primer20k.fs
openFPGALoader -b tangprimer20k -f boards/primer20k/impl/pnr/updp11_primer20k.fs   # into the flash
```

On a Dock older than V3714, switch 1 of the DIP switch has to be down for the debugger to
reach the core board (Sipeed's notes). Then the firmware, through the debugger on the UART
(the BL702's serial port):

```
python tools/flash.py --board primer20k -p COMn program sw/firmware/firmware.s --boot
```

Without a keyboard, the BASIC is typed through the debugger: `python tools/typein.py -p COMn
prog.bas --run` puts the keys in the firmware's keyboard buffer, as if typed.

## 2. Connections

From the schematics of the core board (3690) and of the Dock (3713, 3714).

| What | Pins | |
|---|---|---|
| Clock | H11 | the core board's 27 MHz oscillator |
| S1 | T10 | key 0 of the Dock (and the core board's reset chip): reset |
| S2 | T3 | key 1 (a 1.5 V bank): `gpio0[4]`; held at reset, the ROM stays in the monitor |
| LEDs 2–5 | N16, N14, L16, L14 | active low: status, or `gpio0[3:0]` (as on the other boards). LEDs 0 and 1 are on the DONE and READY pins: not used |
| UART | FPGA TX M11, RX T13 | the BL702's serial port (USB-C), 115200 8N1 |
| HDMI | clock G16/H15, data 0 H14/H16, 1 J15/K16, 2 K14/K15 | the Dock's HDMI: the screen and the sound |
| DAC | BCK N15, WS P16, DIN P15; enable R16 | PT8211 and the LPA4809 headphone amplifier: the 3.5 mm jack |
| microSD | CLK N10, CMD R14, D0 M8, D3 N11 | on the core board, in SPI mode (CS0 of `spi0`) |
| Flash | CS M9, CLK L10, DI R10, DO P10 | 32 Mbit, the one the FPGA boots from (CS1 of `spi0`) |

The **sound** goes over HDMI (as on the other boards) and to the Dock's **PT8211** DAC, which
takes its 16 bits **left-justified**: the MSB in the first bit clock of its channel, not one
later as in I2S (`updp11_i2s_out` with `LJ`); WS low is the left channel. BCK = 25.2 MHz / 16,
49.2 kHz a frame.

## 3. Memory

The RAM is 64 KB of block RAM at physical 0 (`ram_kb = 64` with `mapping`, [socgen.md](socgen.md)):
the BASIC's 56 KB, and frame 7 (8 KB) reached through the mapping registers: the RAM disk
(`RAM:`, 16 blocks) and `BANK 0`. Past it, a bus error. Everything the firmware does with the
mapping works the same, only smaller (`MAP_NFR` = 8).

## 4. Simulation and emulator

| Test | What it checks |
|---|---|
| `firmware_primer20k` | the firmware booted from the flash at 0x200000 on the whole SoC, the RAM in block RAM, at 50.4 MHz with the picture at 25.2: the BASIC typed on a modelled keyboard, the screen compared |
| `i2s_lj` | the DAC's output, left-justified, against a modelled receiver |

The emulator has the machine as `primer20k` (`python tools/emu.py primer20k`).

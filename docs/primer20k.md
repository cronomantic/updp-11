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

## 5. The DDR3 on its own (step 2's first test)

Before the SoC uses it, the DDR3 is tried with a design of its own, as the Xyloni's serial
SRAM was: [boards/primer20k_ddr3test/ddr3test.v](../boards/primer20k_ddr3test/ddr3test.v), the
controller ([rtl/periph/updp11_ddr3.v](../rtl/periph/updp11_ddr3.v)) and its PHY
([rtl/periph/updp11_ddr3_phy.v](../rtl/periph/updp11_ddr3_phy.v)) as the SoC will have them,
with a tester in the place of the clients and no CPU.

```
python tools/gowin_build.py primer20k_ddr3test   # boards/primer20k_ddr3test/impl/pnr/ddr3test.fs
programmer_cli --device GW2A-18C --run 2 --fsFile boards/primer20k_ddr3test/impl/pnr/ddr3test.fs
```

The clocks: the rPLL makes 405 MHz (the DDR3's: tCK 2.469 ns, CL 7, CWL 6) and, straight
from its CLKOUTD, 101.25 MHz (the controller's engine, a quarter of the memory clock: the IO
logic needs it from the PLL itself; through a CLKDIV its DQS FIFOs read wrong); a CLKDIV
halves that into 50.625 MHz (the front end, the CPU's clock in the SoC), a few ns apart, so
the controller takes the two as unrelated (Gray pointers through two registers). Then, on the
console (the BL702's UART, 115200 8N1):

```
ddr3test: Tang Primer 20K, DDR3 at 405 MHz
CAL L0 aaaa bbbb cccc L1 aaaa bbbb cccc DLL ss
P 0000 CW xxxxxxxx CR xxxxxxxx CE 00000000 BW xxxxxxxx BR xxxxxxxx BE 00000000
P 0001 ...
```

- `CAL`: each lane's calibration (three words, the header of `updp11_ddr3.v`): A has bit 15 set
  and 7 in bits 14–12 when it went well, then the read gate's position and the length of its
  good run; B the WSTEP, LAT and OFF; C where WSTEP's good run starts, its length and WR (the
  beat the burst starts at: 8 when DQ and DQS leave together). `DLL`: the DLL's step.
- `P`: a pass. First the cache's port: every 16-byte line of the 256 MB written, then read
  back and compared (each 16-bit word holds its own address, mixed with the pass: a line that
  lands on another is seen); then the blitter's port, the first 8 MB in runs of 256 words
  with a byte mask that changes from word to word, read back in runs by the video's and the
  sound's ports in turn. `CW`, `CR`, `BW`, `BR`: the cycles of each (hex, at 50.625 MHz);
  `CE`, `BE`: the errors. After a pass with errors, the first of each: the address, what was
  read and what was expected.
- LEDs 2–5: heartbeat, calibrated, the last pass good, an error seen (until reset). S1: reset,
  and a new calibration.

In simulation, `python sim/run.py ddr3_test` (16 KB, two passes; with Gowin's models of the
PHY's primitives, so it needs the Gowin IDE installed) and `ddr3_ctl` (the controller with its
four clients at once); both take minutes, and run only when named.

### Status: parked (December 2026)

On the board the test calibrates, but not well enough to go on, so the Primer 20K is parked
here (branch `primer20k-ddr3`); the micro stays on the Tang Nano 20K. What was found:

- With `DUMP` (on by default) the test prints every word the calibration's tries read
  (`p tt w` and the eight beats of each lane), which is how the rest was found.
- The PHY must get pclk straight from the PLL (above). nand2mario's controller
  (github.com/nand2mario/ddr3-tang-primer-20k), the reference that works on this board, also
  fails with pclk from a CLKDIV. Built with the Gowin IDE 1.9.12.04 it did not work once and
  with 1.9.11.03 it did; this design calibrates with both.
- On the board RCLKSEL 0 and 1 come a clock earlier than in Gowin's models (`Q_HW`); a new
  RCLKSEL or WSTEP on the fly upsets the lane (each try applies it in reset, `TRY_RST`), so
  WSTEP stays 0 (`WS_N` 1). DQ need `VREF=INTERNAL`; the DDR3 drives at 40 ohm; HOLD for two
  cycles with each READ.
- Left: the read gate's good run is a single position (a rebuild that only moved logic no
  longer calibrated); the passes fail on every bit (some 9/16 of the words over 256 MB: the
  memory may be 128 MB, as Sipeed says, rather than the 256 MB of the part number read in the
  schematic). More margin would need a slower DDR3 clock, which below 400 MHz needs CWL 5
  (the write DQS a clock earlier). The Gowin-model tests (`ddr3_ctl`, `ddr3_test`) have not
  been run with the board's settings (they need `Q_HW` 0, `TRY_RST` 1 and the WSTEP sweep).

# The micro on the Tang Primer 20K

*[Español](es/primer20k.md)*

The micro of the Tang Nano 20K ([tang20k.md](tang20k.md)) on a **Sipeed Tang Primer 20K**
(Gowin GW2A-LV18PG256C8/I7, the same family as the Tang Nano 20K's) in its **Dock**: the same
peripherals at the same addresses, the same ROM and the same firmware, assembled with this
SoC's symbols, the CPU at 50.4 MHz and the picture at 25.2. The board has no SDRAM: its memory
is a **DDR3** on the core board. The port goes in steps (phase 13 of the [plan](plan.md)):

1. **The board without the DDR3**: the RAM in 64 KB of the FPGA's block RAM, HDMI, the
   microSD, the flash, the console on the BL702's UART, the Dock's LEDs and keys, the sound
   to the Dock's DAC. **Tested on the board**: the BASIC on HDMI, the RAM (a 28 KB array,
   `BANK 0`, the RAM disk), the files on the flash and on the microSD, the status LEDs, the
   sound through the headphone jack (not yet over HDMI: a monitor without speakers; nor key
   S2).
2. **The DDR3**: our own controller ([rtl/ddr3](../rtl/ddr3/README.md)), with the
   same four clients as the SDRAM one (the cache, the video, the sound, the blitter): the
   RAM goes to the DDR3, behind a 32 KB cache, with 23-bit mapping (8 MB). **Tested on the
   board**: 8 MB written and read back through the cache (43 passes, no errors); the
   firmware from the flash and the BASIC on it (36198 bytes free; a `DIM BANK` array of
   1501 × 1501, 4.5 MB, written and read back; `BANK 127`); 18 loads of 19 calibrated (the
   one that did not, the first, is unexplained: watch it).
3. **The 2D GPU** ([gpu.md](gpu.md)) **and the sound by samples** ([audio.md](audio.md))
   (this one), as on the Tang Nano 20K: the GPU's 2 MB of VRAM in the DDR3 above the CPU's
   6 MB, the picture and the samples to HDMI and to the Dock's DAC. **Tested on the board**:
   the BASIC's graphics (a `BOX` and a `CIRCLE` read back with `PIXEL`), and Stardrift
   ([stardrift.md](stardrift.md)), the Tang Nano 20K's executable as it is, on HDMI with its
   samples heard over HDMI and through the headphone jack.
4. A USB keyboard, through the Dock's USB3317 (the Dock has no PS/2).

**Parked** (2026-12-12): the board takes more effort than it gives back. Coil, Rebound and
Orewander run on it as on the Tang Nano 9K and 20K, but Reel's DMA check fails
([reel.md](reel.md)): the DDR3's read capture now and then takes a burst one beat pair
off, mostly the second of two bursts read back to back (the GPU's DMA and the video; the
CPU's cache reads one burst at a time and its memory test passes). A cycle without READ
after each READ and a placement with less negative slack made it rarer (a DMA test of
~85 KB a pass: from 54-120 bytes wrong a pass to none in 9 passes), but Reel, 1200 KB,
still failed 3 times out of 4 with the same calibration, which points at a read delay
chosen near the edge of its window; at 86 % of the logic, the calibration's paths miss
timing by 0.1-2.4 ns depending on the placement. Neither change was kept. Left for whoever
takes it up again: reading the calibration's results (the controller's `diag`, unconnected
in the board's top level) to see that window, and the USB keyboard of step 4.

| | Tang Nano 20K | Tang Primer 20K (step 3) |
|---|---|---|
| FPGA | GW2AR-18 (QN88) | GW2A-18 (PG256): the same logic, more pins |
| RAM | the SDRAM in the package (8 MB, 32 bits) | the **DDR3** on the core board (128 MB, 16 bits; the CPU sees the first 8 MB) |
| BASIC memory | 6144 KB, 32 KB cache; `BANK` 0–95 | the same (the 2 MB above them are the GPU's) |
| Graphics, sound | the 2D GPU; samples (8 voices) and the square wave; HDMI and the amplifier (I2S) | the same; HDMI and the Dock's DAC (PT8211, the headphone jack) |
| Keyboard | PS/2 | none yet (USB: step 4, parked in the branch `primer20k-usbkbd`); the keys go in through the debugger |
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
script makes them regular IO. The design takes **86% of the logic** (17,648 of 20,736; about
a quarter of the GW2A-18 is the DDR3's controller, another quarter the GPU and the sound),
96% of the logic sections (CLS), 30 of the 46 block RAMs and all 8 global clocks. The system
clock reaches 54 MHz (50.4 needed); the DDR3's engine, 101.2 MHz (99.56 needed): little room
left, so whatever comes next (the USB keyboard) may need some made. The DDR3 has a
rPLL of its own (398.25 MHz, and a quarter of it from CLKOUTD), placed on `PLL_L[0]` by the
`.cst`.

To load it into the FPGA's SRAM with Gowin's programmer (the Dock's USB-C next to the
BL702), or into the flash:

```
programmer_cli --device GW2A-18C --run 2 --fsFile boards/primer20k/impl/pnr/updp11_primer20k.fs
programmer_cli --device GW2A-18C --run 37 --fsFile boards/primer20k/impl/pnr/updp11_primer20k.fs   # into the flash
openFPGALoader -b tangprimer20k -f boards/primer20k/impl/pnr/updp11_primer20k.fs   # the same, not tried here
```

Into the flash, Gowin's programmer has to go **through its GAO bridge** (`--run 37`: erase,
program and verify through the GAO bridge; 36 without verifying): straight to the external
flash (`--run 9`) it reads a wrong flash ID, and what it writes does not boot. The
bitstream takes the flash up to 0x0DD000; the firmware at 0x200000 stays.

On a Dock older than V3714, switch 1 of the DIP switch has to be down for the debugger to
reach the core board (Sipeed's notes). Then the firmware, through the debugger on the UART
(the BL702's serial port):

```
python tools/flash.py --board primer20k -p COMn program --boot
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

The RAM is the DDR3 (`sram_type = "ddr3"`, [socgen.md](socgen.md)): the SoC has the adapter
`ddr3_updp11` (the four clients' interface, as `updp11_sdram`) and its `ddr_*` ports; the
board's top level puts the controller `ddr3_gw2a` on them, its user's side on the system
clock. After reset the controller calibrates (a few milliseconds): until then the cache
waits. As on the Tang Nano 20K, the CPU has the first 6 MB through 23-bit mapping (MAPX,
`sram_top = 0x600000`): `MAP_NFR` = 768 frames, 6144 KB, and a bus error past them; the next
2 MB are the GPU's VRAM (its picture, the blitter's pages and the samples). The rest of the
128 MB is not reached. The DDR3's pins are
in the `.cst` (from the core board's schematic, as in Sipeed's examples), SSTL15 with DQS
and CK as differential pairs.

The calibration's results are in the controller's diag words (`diag_sel`, `diag`:
[rtl/ddr3/README.md](../rtl/ddr3/README.md)); the top level does not show them.

## 4. Simulation and emulator

| Test | What it checks |
|---|---|
| `firmware_primer20k` | the firmware booted from the flash at 0x200000 on the whole SoC, at 50.4 MHz with the picture at 25.2, the DDR3 as a model of the controller's user side (`sim/tb/ddr3_user_model.v`): the BASIC typed on a modelled keyboard, a `BOX` and a `CIRCLE` read back with `PIXEL` (the blitter, then a DMAOUT through the cache), the screen compared |
| `ddr3`, `ddr3_updp11` | the DDR3 controller itself on Gowin's models of its primitives ([rtl/ddr3/README.md](../rtl/ddr3/README.md)); slow, only when named |
| `i2s_lj` | the DAC's output, left-justified, against a modelled receiver |

The emulator has the machine as `primer20k` (`python tools/emu.py primer20k`), GPU and
sound by samples included. The Tang Nano 20K's executables (`--board tang20k`, such as
Stardrift) run on it and on the board as they are: the same addresses, the same VRAM.

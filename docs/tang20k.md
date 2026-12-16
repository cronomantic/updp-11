# The micro on the Tang Nano 20K

*[Español](es/tang20k.md)*

The micro of the Tang Nano 9K ([tang9k.md](tang9k.md)) on a **Sipeed Tang
Nano 20K** (Gowin GW2AR-LV18QN88C8/I7): the same peripherals at the same addresses, the same
ROM and the same firmware, assembled with this SoC's symbols, **with the CPU at 50.4 MHz**,
twice as fast, and the picture on a pixel clock of its own (§6). These are the first two
phases of the plan for this board (the micro as it is, then the CPU's clock apart from the
pixel one); the third, the graphics, is under way: a 2D GPU with a picture of 320 × 240 at
256 colours from its own 2 MB of the SDRAM, with the text over it ([gpu.md](gpu.md)). What
changes from the Tang Nano 9K:

| | Tang Nano 9K | Tang Nano 20K |
|---|---|---|
| FPGA | GW1NR-9: 8,640 LUTs, 26 block RAMs | GW2AR-18: 20,736 LUTs, 46 block RAMs, 48 multipliers |
| CPU clock | 25.2 MHz, the pixel clock too | **50.4 MHz**; the picture on its own 25.2 MHz (§6) |
| RAM | the two PSRAM dies (HyperBus, 8 bits, 63 MHz, start-up calibration) | the **SDRAM** inside the GW2AR-18 (64 Mbit, **32 bits**), on the system clock, no calibration |
| BASIC memory | 8184 KB with 23-bit mapping, 32 KB cache; `BANK` 0–127 | 6144 KB (the top 2 MB of the SDRAM are the GPU's), 32 KB cache; `BANK` 0–95 |
| Sound | HDMI | HDMI and the board's amplifier and speaker (MAX98357A, I2S) |
| Flash | 4 MB, all ours: firmware at 0, 60 slots from 0x040000 | 8 MB, the one the FPGA boots from: firmware at 0x200000, 80 slots from 0x300000 |
| Button S2 | only with `--s2` (it is JTAGSEL_N) | always `gpio0[4]` |

The SoC: [socs/tang20k.toml](../socs/tang20k.toml) → [rtl/soc/updp11_soc_tang20k.v](../rtl/soc/updp11_soc_tang20k.v)
([its map](socs/updp11_soc_tang20k.md)); the board:
[boards/tang20k/updp11_tang20k.v](../boards/tang20k/updp11_tang20k.v), with its pins
(`updp11_tang20k.cst`) and clocks (`updp11_tang20k.sdc`).

## 1. Building and loading

```
python tools/gowin_build.py tang20k      # boards/tang20k/impl/pnr/updp11_tang20k.fs
```

As for the Tang Nano 9K ([tang9k.md](tang9k.md) §1; Gowin 1.9.12.04 or later). The buttons
are on the configuration pins MODE0/MODE1 and the amplifier on the SSPI ones: the script
makes them regular IO. On the GW2AR-18 the design takes **34% of the logic** (about 6,900
LUTs: some 13,800 are free) and 23 of the 46 block RAMs; the 50.4 MHz system clock reaches
**61 to 66 MHz**, as the placement falls (on the GW1NR-9, 32–35), and the 25.2 MHz pixel
clock, 150 to 165. The bitstream takes
about 0.9 MB of the flash, below the firmware's 0x200000.

To load it, with [openFPGALoader](https://github.com/trabucayre/openFPGALoader) or Gowin's
programmer:

```
openFPGALoader -b tangnano20k boards/tang20k/impl/pnr/updp11_tang20k.fs      # into the FPGA's SRAM
openFPGALoader -b tangnano20k -f boards/tang20k/impl/pnr/updp11_tang20k.fs   # into the flash
```

Then the firmware, through the debugger on the UART (the BL616's serial port):

```
python tools/flash.py --board tang20k -p COMn program --boot
```

`flash.py --board tang20k basic ...` and `sdcard.py --flash --board tang20k` handle the BASIC
files, as on the other boards. Without firmware the ROM enters the monitor on the UART.

## 2. Connections

| What | Pins | |
|---|---|---|
| Clock | 4 | 27 MHz oscillator |
| S1 | 88 | reset (high when pressed) |
| S2 | 87 | `gpio0[4]` (high when pressed): held at reset, the monitor |
| UART | FPGA TX 69, RX 70 | the BL616's serial port: console and debugger |
| LEDs 0–3 | 15–18 | status, or GPIO outputs: heartbeat, CPU stopped, WAIT, serial activity |
| LED 4 | 19 | timer output (`tim0_out`) |
| LED 5 | 20 | sound (its PWM) |
| HDMI | clock 33/34, data 0 35/36, 1 37/38, 2 39/40 | (shared with the LCD connector): the GPU's picture, 8 bits a component ([gpu.md](gpu.md)) |
| Amplifier | BCLK 56, LRCLK 55, DIN 54, enable 51 | MAX98357A, I2S |
| microSD | SCLK 83, MOSI (CMD) 82, CS (D3) 81, MISO (D0) 84 | `spi0` CS0 (pull-ups on the board) |
| Flash | CLK 59, CS 60, DI 61, DO 62 | `spi0` CS1 (the MSPI pins, as regular IO) |
| PS/2 keyboard | clock 25, data 26 | on the side header (lines of the LCD connector) |

Everything is at 3.3 V: a 5 V PS/2 keyboard needs the same dividers as on the
Tang Nano 9K ([tang9k.md](tang9k.md) §2), whose weak pull-ups this board has on too.

## 3. RAM: the SDRAM

The GW2AR-18 carries a 64 Mbit SDR SDRAM of 32 bits in the package (4 banks × 2048 rows × 256
columns, up to 166 MHz) on its own pins (`O_sdram_*`, `IO_sdram_dq`: no constraints; the
pin report shows them as `pN`, inside the package). It is split: the **first 6 MB are the
CPU's**, behind the 32 KB cache, with the 23-bit mapping of the Tang Nano 9K (`sram_top =
0x600000`: `MAP_NFR` = 768 frames, 6144 KB; the RAM disk and `DIM BANK` have 6088 KB and `BANK`
goes from 0 to 95), and the **top 2 MB are the GPU's** (the 2D graphics, [gpu.md](gpu.md), and the sound's samples, [audio.md](audio.md)), where the
CPU gets a bus error ([soc.md](soc.md) §4.2).

The controller ([rtl/periph/updp11_sdram.v](../rtl/periph/updp11_sdram.v)) has the same
interface towards the cache as the other two and **runs on the system clock**: the SDRAM's
clock is that clock inverted (an ODDR in the board), so it takes the commands, the addresses
and the write data half a cycle after they leave. Its read data (CAS latency 2) would be
there at the second rising edge after the READ, but on the board they come a cycle later:
the SDRAM's clock going out and the data coming back add 5 to 24 ns to the 5.4 ns of the
SDRAM itself (measured: with 2 the first word read was the empty bus and the others came one
word late). So the controller takes them **at the third edge** (`RD_LAT` = 3), with no
calibration; at 25.2 MHz the same delay needs 2. The model of the SDRAM in the simulations
has that delay (`TBRD`, 10 ns) and fails as the board did with 2.

**One word a cycle.** Bursts of 1 (CAS latency 2): a READ or a WRITE command every cycle while
the rows are open, so a run of words goes at 4 bytes a cycle, 200 MB/s at 50.4 MHz. Rows stay
open until another row of the same bank or a refresh needs the bank (PRECHARGE and ACTIVE:
two cycles). Byte address → column bits 9–2, bank 11–10, row 22–12: 1 KB of a row, then the
next bank. A cache line is 4 words of 32 bits: reading it takes about 15 cycles and writing it
about 19, counting the words the cache gives (0.3 and 0.4 µs; the PSRAM of the Tang Nano 9K:
23 and 22 cycles of 25.2 MHz, 0.9 µs; the serial SRAM, about 84). At start-up it waits 200
µs, precharges, does two refreshes and loads the mode register; then one AUTO REFRESH every 15
µs, between runs.

**Four clients**: the cache, the video (runs of words to read: the lines of the screen), the
sound (runs of two words to read: the samples, [audio.md](audio.md)) and the blitter (runs to
read or to write, with byte masks: DQM, for the transparent pixels). The video goes first,
then the cache, then the sound, then the blitter; a client keeps the SDRAM until its run ends
or, for the video, the sound and the blitter, until the end of a group of 8 words when
another one is waiting, and a cache line is never cut. Measured against the
model: 1000 words written in 1016 cycles and read in 1023; with the video reading a 320-word
run meanwhile, the 1000 words take 1338 cycles (the 320 of the video in between).
A cache request is kept from the moment it comes until it can begin: the cache asks two
cycles after it saw the controller free, and a refresh may have started in between (the
first version lost that request, which the 8 MB walk of `mapping_sdram` showed).

Checked against a model of the SDRAM ([sim/tb/sdram_gw2ar.v](../sim/tb/sdram_gw2ar.v)): the
commands, the banks and their rows, auto precharge, bursts and byte masks, read data valid
5.4 ns after the clock edge (X before), and it reports with "FAIL" what a controller must not
do: a command before the power-up wait, READ or WRITE without an open row, ACTIVE to an open
bank, tRCD, tRP, tRC, tRAS, tRFC, tWR, too long without a refresh, set-up and hold of 1.5 and
0.8 ns, contention on DQ. `sdram_mp` has the four clients at once over a mirror of the
memory: cache lines over the first 6 MB, video runs, sound runs and blitter runs (writes
with random masks over a stretch written before, reads), every word read checked, plus single words to
other rows of one bank (tRAS, tRP) and reads followed by writes (the data bus turning round).
It catches each of these faults put in on purpose: a WRITE a cycle early after a READ, a
PRECHARGE before tRAS, a command before tRFC, the masks ignored, the blitter's write data
taken on its reads; and of the sound's port: its words given to another client, its runs
never served, its busy without the reads in flight, its address not moving on.

**The cache's blocks of 1 bit.** The cache ([soc.md](soc.md) §6) is in block RAMs, and as one
memory of 16384 × 8 for each byte Gowin makes it of blocks **1 bit wide**. On the board those
blocks failed now and then: when a word was written a few cycles after a line had come in,
one block also wrote its bit of the line's last word into the new row, so one bit of another
word of the cache changed. It took a program of 1080 lines in ASM ([utils.md](utils.md) §6)
to see it: one wrong byte of 3228, always the same one. It was not the placement (others
failed the same, in other bits), nor the writes' timing (Gowin's report had 17 ns of set-up
and 0.5 of hold to spare; changing them in the middle of the cycle left some errors), nor the
blocks' enable (always on, the same). **As banks of 2048 × 8, blocks 8 bits wide, it does not
fail**, with as many blocks and a faster clock. Why the 1-bit ones do is not known; they were
the only ones of the design, and the simulations cannot show it. The Tang Nano 9K had its
cache in blocks of 4 bits; it has them of 8 now too.
[sw/examples/cachetest.s](../sw/examples/cachetest.s) is the test for a board: 78 errors in a
run with the old cache, none in four with the new one. The Tang Nano 9K gives none with
either.

## 4. Sound: HDMI and the speaker

The sound is the mix of the sound by samples ([audio.md](audio.md): eight voices from the
VRAM, stereo) with the square wave of the `sound` device as one more voice. It goes in the
HDMI audio, in stereo ([tang9k.md](tang9k.md) §4), and to the board's MAX98357A amplifier
(the speaker connector), by I2S: [rtl/periph/updp11_i2s_out.v](../rtl/periph/updp11_i2s_out.v).
The amplifier plays one channel (the left word, its SD_MODE being high), so both words carry
`(L + R) / 2` (`MONO`); BCLK = 25.2 MHz / 16 = 1.575 MHz (on the pixel clock, §6), 32 bits a
frame: 49.2 kHz, inside the 30.4–50.4 kHz the MAX98357A takes for 48 kHz. Every
edge comes from an exact division: the amplifier tolerates little slow jitter (0.5 ns), so a
fractional divider for exactly 48 kHz would not do.

## 5. Simulation and emulator

| Test | What it checks |
|---|---|
| `sdram`, `sdram_50`, `sdram_ref` | the controller against the SDRAM model, at 25.2 and 50.4 MHz, and with a refresh every 23 cycles (requests meeting refreshes): line writes and reads over the 8 MB against a mirror, a quiet stretch, the cycles of a line (§3) |
| `i2s`, `i2s_mono` | the I2S output against a modelled receiver: the frame, its rate, the samples of each channel, and `(L + R) / 2` in both (§4) |
| `audio`, `audio2`, `audio_soc`, `emu_audio` | the sound by samples, alone against its reference, in the whole SoC and in the emulator ([audio.md](audio.md) §8) |
| `vga_2clk`, `sound_pre` | the screen on a pixel clock of its own (25.2 MHz, out of phase with the 50.4 MHz of the CPU), compared pixel by pixel; the sound in steps of two cycles (§6) |
| `mapping_sdram` | the 23-bit mapping on the SDRAM, split as here: every frame up to 6144 KB, and a bus error past them ([soc.md](soc.md) §4.2) |
| `firmware_tang20k` | the firmware booted from the flash at 0x200000 on the whole SoC, with the SDRAM model, at 50.4 MHz with the picture at 25.2: the BASIC typed on a modelled keyboard, the screen compared |

The emulator has the machine too ([emu.md](emu.md)): `python tools/emu.py tang20k`.

The board itself has not been tried yet.

## 6. The clocks: the CPU at 50.4 MHz

The rPLL makes 252 MHz from the 27 MHz oscillator (VCO 1008 MHz) and, divided by 2, 126 MHz;
two CLKDIV divide each by 5:

| Clock | | What runs on it |
|---|---|---|
| `clk` | 252 / 5 = **50.4 MHz** | the CPU, the bus, the cache, the SDRAM (its clock, `clk` inverted), every peripheral |
| `pclk` | 126 / 5 = **25.2 MHz** | the VGA timing and picture, HDMI, I2S |
| `clk_x5` | 126 MHz | the HDMI serializers (5 × `pclk`, in phase) |

`clk` and `pclk` are separate domains (`set_clock_groups -asynchronous` in the `.sdc`), and
what goes from one to the other crosses through synchronizers:

- The screen (the VGA's RAMs: characters, colours, user characters) has the CPU's side on
  `clk` and the picture's on `pclk`: the block RAMs take two clocks.
- VBL, which starts on `pclk`, reaches the CSR on `clk` as a toggle through two flip-flops; UCH
  goes the other way through two flip-flops (`updp11_vga` with `OWN_PCLK`; in the SoC's
  description, `pixel_hz` in the `vga` device: [socgen.md](socgen.md)).
- The sound (the stereo mix of `audio`, a new pair every 1050 cycles) crosses with a toggle
  through three flip-flops, and the pair is taken when the toggle has crossed: it has been
  steady for a while by then.
- The VGA timing and HDMI start together from the same reset on `pclk` (the board's, brought
  over by two flip-flops).

The peripherals that count time take it from `CLK_HZ` (the UART, the line clock, the
keyboard's timeouts, the SDRAM's start-up and refresh), and the sound counts in steps of
about 25 MHz whatever the clock (`PRE`, [soc.md](soc.md) §8.8): the same firmware plays the
same notes. What changes for software: the timer's prescaler counts cycles of 50.4 MHz, the
SPI's DIV gives twice the SCK (the 77 of the start-up gives 390 kHz, still under the 400 kHz
of an SD card's identification), and loops that wait by counting take half the time.

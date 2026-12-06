# The Xyloni micro on the Tang Nano 9K

*[Español](es/tang9k.md)*

The same machine as on the Xyloni ([soc.md](soc.md) §5.2, [firmware.md](firmware.md),
[basic.md](basic.md)) on a **Sipeed Tang Nano 9K** (Gowin GW1NR-LV9QN88PC6/I5): the same
peripherals at the same addresses, the same ROM and the same firmware, assembled with this
SoC's symbols. What changes:

| | Xyloni | Tang Nano 9K |
|---|---|---|
| Clock | 25 MHz | 25.2 MHz (the exact 640×480 at 60 Hz) |
| RAM | 23AA02M serial SRAM on a Pmod (248 KB), 4 KB cache | the PSRAM inside the GW1NR-9 (W955D8MBYA, both dies: 8184 KB with 23-bit mapping) at 63 MHz, 32 KB cache |
| BASIC memory | RAM disk and `DIM BANK` in 192 KB, `BANK` 0–3 | in 8128 KB, `BANK` 0–127 |
| Picture and sound | VGA (2 bits per component) and a PWM pin | **HDMI**: the same picture, and the sound as 48 kHz audio |
| Flash | W25Q128 (configuration): firmware at 0x200000, 208 file slots from 0x300000 | P25Q32U (4 MB, all ours: the FPGA boots from its own flash): firmware at 0, 60 slots from 0x040000 |
| Button for the monitor | BTN2 | S2, only with `--s2` (see §5) |

The SoC: [socs/tang9k.toml](../socs/tang9k.toml) → [rtl/soc/updp11_soc_tang9k.v](../rtl/soc/updp11_soc_tang9k.v)
([its map](socs/updp11_soc_tang9k.md)); the board:
[boards/tang9k/updp11_tang9k.v](../boards/tang9k/updp11_tang9k.v), with its pins
(`updp11_tang9k.cst`) and clocks (`updp11_tang9k.sdc`).

## 1. Building and loading

```
python tools/gowin_build.py              # boards/tang9k/impl/pnr/updp11_tang9k.fs
python tools/gowin_build.py --s2         # with button S2 (§5)
```

`tools/gowin_build.py` assembles the ROM and the font, writes `boards/tang9k/build/`
(the macro `GOWIN`, the pins, the gw_sh script) and runs the Gowin IDE
(`gw_sh`, looked for in `GOWIN_HOME` or in `C:\Gowin`): synthesis, place and route and the
bitstream, then the resources and whether timing is met on every clock; it takes the most
recent version in `C:\Gowin`. **Use Gowin 1.9.12.04 or later**: with this design the
synthesis of 1.9.12.01 and 1.9.11.03 now and then hangs in its inference step (3 runs out of
6, and 1 of 3, the same sources building other times), and 1.9.12.04 has not in 9 (each
synthesis, 42 s). Just in case, if the log stops growing for 5 minutes the script stops it
and starts again from an empty `impl/`, up to 3 times. (The warning that `updp11_intc` is
"swept" is harmless: its logic, a priority encoder, is kept, spread into the core's.) On the
GW1NR-9 the design takes about 87% of the logic and 23 of the 26 block RAMs (most of them, the
32 KB cache); the 25.2 MHz clock reaches about 32 MHz and the PSRAM's 63 MHz about 67 (with
one die it reached 77; it depends on the placement: the script uses
the router's `route_option 1`, which leaves more room on a device this full).

To load it, with [openFPGALoader](https://github.com/trabucayre/openFPGALoader):

```
openFPGALoader -b tangnano9k boards/tang9k/impl/pnr/updp11_tang9k.fs      # into the FPGA's SRAM
openFPGALoader -b tangnano9k -f boards/tang9k/impl/pnr/updp11_tang9k.fs   # into its flash
```

Then the firmware, into the P25Q32U, through the debugger on the UART (the BL702's
second serial port):

```
python tools/flash.py --board tang9k -p COMn program --boot
```

`flash.py --board tang9k basic ...` handles the BASIC files on the flash, and
`sdcard.py --flash --board tang9k` an image of it, as on the Xyloni. Without firmware the
ROM enters the monitor on the UART (115200 8N1).

## 2. Connections

| What | Pins | |
|---|---|---|
| Clock | 52 | 27 MHz oscillator |
| S1 | 3 | reset |
| S2 | 4 | `gpio0[4]` with `--s2` (§5) |
| UART | TX 17, RX 18 | the BL702's serial port: console and debugger |
| LEDs 1–4 | 10, 11, 13, 14 | status, or GPIO outputs (as on the Xyloni): heartbeat, CPU stopped, WAIT, serial activity |
| LED 5 | 15 | timer output (`tim0_out`) |
| LED 6 | 16 | sound (its PWM); on steadily if the PSRAM calibration of either die failed |
| HDMI | clock 69/68, data 0 71/70, 1 73/72, 2 75/74 | |
| microSD | SCLK 36, MOSI 37, CS 38, MISO 39 | `spi0` CS0 |
| Flash | MCLK 59, CS 60, MOSI 61, MISO 62 | `spi0` CS1 (the MSPI pins, as regular IO) |
| PS/2 keyboard | clock 25, data 26 | |

The LEDs and the buttons are in bank 3, at 1.8 V; the rest, at 3.3 V. **The PS/2 keyboard
works at 5 V**: its lines must not reach the pins at 5 V. As on the Xyloni ([soc.md](soc.md)
§5.2), with the keyboard's (or an adapter's) pull-ups to 5 V, a 15 kΩ resistor from each
line to ground divides them down to about 3 V; or pull-ups to 3.3 V if nothing pulls them
up to 5 V (PS/2 lines are open collector). The two pins have the FPGA's own weak pull-ups
to 3.3 V on (`PULL_MODE=UP`): with no keyboard the lines do not float, where noise could
make a key nobody typed (two once came out after `SERVE`, and could not be made again);
with the dividers the line rests a little over its 3 V.

## 3. RAM: the PSRAM

The GW1NR-9 carries two 32 Mbit HyperBus PSRAM dies (W955D8MBYA, x8 DDR) on its own
pins (`O_psram_*`, `IO_psram_*`: no constraints), each with its own CK, CS#, DQ and RWDS.
The SoC uses both, 8 MB, behind a 32 KB cache, with **23-bit mapping registers**
(`phys_bits = 23`, [soc.md](soc.md) §4.2: the KT11's KISARs and our MAPX0–7 for bit 22): 8184
KB of RAM, the I/O page at `37760000`. Physical bit 22 picks the die: the first 4 MB are
die 0, the rest die 1. The firmware takes its sizes from the SoC's symbols (`MAP_IO`,
`MAP_NFR`, and MAPX0–7 if they are there), so the RAM disk and `DIM BANK` have 8128 KB and `BANK`
goes from 0 to 127.

- **Its own clock**: the second rPLL of the GW1NR-9 gives 63 MHz and the same 90° later
  (`clkp`, `clkp90`). CK runs at 63 MHz and comes from `clkp90`, so its edges fall in the
  middle of the bytes that leave on `clkp` (centre aligned, as the PSRAM wants commands,
  addresses and write data): one 16-bit word per CK cycle, 126 MB/s at most. The
  latency count of 3 holds up to 83 MHz.
- **Controller** ([rtl/periph/updp11_psram.v](../rtl/periph/updp11_psram.v)): on the
  system side the same interface as the serial SRAM's (`updp11_sqi`), bursts of a 16-byte
  cache line; the bus side runs on `clkp`, and the two meet through a request and an
  answer that cross with toggles (the address, the direction and the words wait in
  registers). The CA asks for linear bursts, but the dies wrap every burst at CR0's
  length anyway (seen on the board: a 16-word burst with 16-byte wraps never came back
  right), so CR0 sets 32-byte wraps, enough for the aligned bursts of the cache (16 bytes)
  and of the calibration (32). A cache line takes about 23 cycles of the system clock to
  read and 22 to write (the serial SRAM, about 84; the PSRAM at half the system clock,
  45 and 49).
- **Pins** ([rtl/periph/updp11_psram_phy.v](../rtl/periph/updp11_psram_phy.v)), one set
  per die: ODDR for the outputs, and for the inputs (DQ and RWDS) an IODELAY (128 steps of
  25 ps) and an IDDR. CK and CK# come from an ODDR each (CK# inverted): as a differential
  pair (ELVDS_OBUF) the placer put die 0's on package pins 85/86 instead of the PSRAM's
  own, and die 1's the wrong way round. One controller drives both dies (`DIES = 2`): the data out goes to both, and
  the die of each transaction gets CS#, CK and the output enables, and its inputs are
  the ones looked at.
- **Calibration at start-up**, because the PSRAM gives each read byte between 1 and 5.5 ns
  after its CK edge (its tCKD, which depends on the chip, the voltage and the
  temperature), and at 63 MHz that is most of a half cycle. The controller tries every
  input delay with both ways of pairing the samples (byte A at the rising or at the
  falling edge of `clkp`), keeps the middle of the longest good run, then finds the
  write latency (it writes a pattern with each candidate and reads it back), and repeats
  the first step comparing the pattern. **Each die is calibrated by itself**, one after
  the other, and keeps its own setting (the delay is in its own IODELAYs; the phase and
  the latency, in the controller), as the two may not have the same delays. It uses the
  last 32 bytes of die 1 (inside the I/O page, never RAM) and the first 32 of die 0 (the
  low vectors, which the ROM writes at every boot), and takes about 2 ms. The result is in
  the port `psram_cal` of the SoC and in four words the software can read (below); **LED 6
  stays on if either failed**.

**The calibration, for the software.** With the PSRAM the SoC has four read-only words at
`176060`–`176067` (`FC30`–`FC37`, the symbols `PS_D0A`, `PS_D0B`, `PS_D1A`, `PS_D1B`), two
per die (with one die, die 1's read 0), from the BASIC (`DEEK`), a program or the debugger:

| Word | Bits |
|---|---|
| A (`PS_D0A`, `PS_D1A`) | 15 good (`PS_GOOD`), 14 phase, 13–7 delay (× 25 ps), 6–2 write latency, 1 RWDS was seen high (`PS_RWDS`: the PSRAM answers), 0 DQ brought some 1 (`PS_DQ`) |
| B (`PS_D0B`, `PS_D1B`) | 15–14 where it ended: 0 the RWDS sweep found nothing, 1 no write latency worked, 2 the final sweep failed, 3 every step worked (`PS_DONE`); 13 0; 12–8 the most words a calibration read got (0–16); 7–0 the longest good run of the last sweep |

So a die that does not answer at all (pins, clock) reads A with bits 1 and 0 at 0 and B
with 0 words; one that answers but whose bytes are not caught gets fewer than 16 words; one
that fails at the latency, a write problem. The emulator answers as a board where both
calibrated well. Tests `psram_dead` (a die that never answers: its words say so, and the
start-up still ends) and `mapping22`/`mapping23` (the words read through the bus).

Checked against a model of the W955D8MBYA ([sim/tb/hyperram_w955.v](../sim/tb/hyperram_w955.v))
with the datasheet's timing: a read byte valid from tCKD after its CK edge until shortly
after the next one, RWDS ±0.4 ns from DQ, the outputs scheduled (it follows CK at any
speed); and it reports what a controller must not do (an access before tVCS, CS# low
longer than 4 µs, CS# less than 2 ns before CK, commands, addresses or write data
changing less than 0.9 ns before or after a CK edge, CK too fast, contention on DQ or
RWDS…). Tests `psram` (tCKD 3 ns), `psram_slow` (5.5 ns), `psram_lat4` (another latency),
`psram_doff3` (the other way of counting the latency) and `psram_2die` (two dies, two
models, with tCKD 3 and 5 ns: each gets its own delay); by hand, the calibration also
finds a good setting with tCKD from 1 to 7 ns (5.5 plus 1.5 of board), RWDS ±0.4 ns, and
at 50.4 and 75.6 MHz. What only the board can tell: whether the real delays fall inside
what the IODELAY reaches, as the model says.

## 4. Picture and sound: HDMI

[rtl/periph/updp11_hdmi_out.v](../rtl/periph/updp11_hdmi_out.v), our own small HDMI
transmitter (HDMI 1.4 §5), takes the VGA's colour and the sound's wave and volume to the
three TMDS channels (OSER10 serializers at 126 MHz). It does what this machine needs and
nothing else, in about 820 logic cells (the general `hdmi` module it replaced took about
970):

- **Picture**: 640×480 at 60 Hz (CEA-861 code 1), the 40×30 text screen as on the
  Xyloni; each 2-bit component becomes 8 (0, 85, 170, 255) and goes through the TMDS
  8b/10b code. The module makes its own syncs (the vertical one moving with the leading
  edge of the horizontal one, as CEA-861 has it); its counters start three pixels behind
  the VGA's, from the same reset, so the colour arrives just when it is wanted. That is
  why the VGA timing only restarts with the board's reset, not with the RESET instruction
  (which the ROM executes at every boot).
- **Data islands**: one in every line's blanking, with four packets. Per slot, in this
  order: Audio Clock Regeneration (every millisecond), four audio samples when they are
  ready, the Audio, AVI and SPD InfoFrames (once a frame), a null packet.
- **The packets that never change** are constants: the clock regeneration (N = 6144 and
  CTS = 25200 are exact, as the audio clock is the pixel clock / 525), the InfoFrames and
  the null packet. Every packet is loaded into shift registers when it starts and sent
  from them, its ECC worked out as it goes. (An earlier version picked each character's
  bits from the constants with variable part-selects: GowinSynthesis got those wrong,
  and the sink got CTS = 0, bad InfoFrame checksums and bad sample ECCs. The picture was
  right and the sound was silent; the simulation of the RTL could not see it.)
- **Sound**: L-PCM, 16 bits, 48 kHz, four samples per packet, the same on both channels:
  + or − the volume × 2048 as the square wave is high or low, taken at 48 kHz (a level,
  not a stream).

The test `hdmi` (Icarus, [sim/tb/tb_updp11_hdmi.v](../sim/tb/tb_updp11_hdmi.v)) decodes
the TMDS characters as a sink: every pixel of three frames against the screen written
through the bus, the syncs (also inside the data islands), and the packets: their ECC,
the InfoFrames' checksums, the clock regeneration with N = 6144 and CTS = 25200, 800
samples a frame with the right values.

## 5. Button S2 and JTAG

S2 is on pin 4, JTAGSEL_N. To read it as a regular input the JTAG pins must be regular IO
too (`use_jtag_as_gpio`): then JTAG, and so loading with openFPGALoader, only works if
**S2 is held while the board is powered up**. That is why `gowin_build.py` leaves it out
by default: `gpio0[4]` reads 0, and the ROM only enters the monitor when there is no
valid firmware. With `--s2`, S2 is `gpio0[4]` as BTN2 on the Xyloni (held at reset: the
monitor).

## 6. Simulation and emulator

| Test | What it checks |
|---|---|
| `psram`, `psram_slow`, `psram_lat4`, `psram_doff3`, `psram_2die`, `psram_dead` | §3 |
| `mapping23` | the 23-bit mapping (MAPX) on the two dies: every frame up to 8184 KB ([soc.md](soc.md) §4.2) |
| `hdmi` | §4 |
| `firmware_tang9k` | the firmware booted from the flash at 0 on the whole SoC, with a PSRAM model per die: the BASIC typed on a modelled keyboard, the screen compared |

The emulator has the machine too ([docs/emu.md](emu.md)): `python tools/emu.py tang9k`
(or `--gui tang9k`), from the same description: the firmware at 0 in a 4 MB flash.

The board itself has not been tried yet.

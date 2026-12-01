# The Xyloni micro on the Tang Nano 9K

*[Español](es/tang9k.md)*

The same machine as on the Xyloni ([soc.md](soc.md) §5.2, [firmware.md](firmware.md),
[basic.md](basic.md)) on a **Sipeed Tang Nano 9K** (Gowin GW1NR-LV9QN88PC6/I5): the same
peripherals at the same addresses, the same ROM and the same firmware, assembled with this
SoC's symbols. What changes:

| | Xyloni | Tang Nano 9K |
|---|---|---|
| Clock | 25 MHz | 25.2 MHz (the exact 640×480 at 60 Hz) |
| RAM | 23AA02M serial SRAM on a Pmod (248 KB), 4 KB cache | the PSRAM inside the GW1NR-9 (W955D8MBYA, first die: 4088 KB with 22-bit mapping), 8 KB cache |
| BASIC memory | RAM disk and `DIM BANK` in 192 KB, `BANK` 0–3 | in 4032 KB, `BANK` 0–63 |
| Picture and sound | VGA (2 bits per component) and a PWM pin | **HDMI**: the same picture, and the sound as 48 kHz audio |
| Flash | W25Q128 (configuration): firmware at 0x200000, 208 file slots from 0x300000 | P25Q32U (4 MB, all ours: the FPGA boots from its own flash): firmware at 0, 60 slots from 0x040000 |
| Button for the monitor | BTN2 | S2, only with `--s2` (see §5) |

The SoC: [socs/tang9k.toml](../socs/tang9k.toml) → [rtl/soc/updp11_soc_tang9k.v](../rtl/soc/updp11_soc_tang9k.v)
([its map](socs/updp11_soc_tang9k.md)); the board:
[boards/tang9k/updp11_tang9k.v](../boards/tang9k/updp11_tang9k.v), with its pins
(`updp11_tang9k.cst`) and clocks (`updp11_tang9k.sdc`).

## 1. Building and loading

The HDMI module is a git submodule ([third_party/hdmi](https://github.com/cronomantic/hdmi)):

```
git submodule update --init
python tools/gowin_build.py              # boards/tang9k/impl/pnr/updp11_tang9k.fs
python tools/gowin_build.py --s2         # with button S2 (§5)
```

`tools/gowin_build.py` assembles the ROM and the font, writes `boards/tang9k/build/`
(the macros `GOWIN` and `GW_IDE`, the pins, the gw_sh script) and runs the Gowin IDE
(`gw_sh`, looked for in `GOWIN_HOME` or in `C:\Gowin`): synthesis, place and route and the
bitstream, then the resources and whether timing is met on every clock. On the GW1NR-9 the
design takes about 85% of the logic and 10 of the 26 block RAMs, and the 25.2 MHz clock
reaches 28–30 MHz (it depends on the placement).

To load it, with [openFPGALoader](https://github.com/trabucayre/openFPGALoader):

```
openFPGALoader -b tangnano9k boards/tang9k/impl/pnr/updp11_tang9k.fs      # into the FPGA's SRAM
openFPGALoader -b tangnano9k -f boards/tang9k/impl/pnr/updp11_tang9k.fs   # into its flash
```

Then the firmware, into the P25Q32U, through the debugger on the UART (the BL702's
second serial port):

```
python tools/flash.py --board tang9k -p COMn program sw/firmware/firmware.s --boot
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
| LED 6 | 16 | sound (its PWM) |
| HDMI | clock 69/68, data 0 71/70, 1 73/72, 2 75/74 | |
| microSD | SCLK 36, MOSI 37, CS 38, MISO 39 | `spi0` CS0 |
| Flash | MCLK 59, CS 60, MOSI 61, MISO 62 | `spi0` CS1 (the MSPI pins, as regular IO) |
| PS/2 keyboard | clock 25, data 26 | |

The LEDs and the buttons are in bank 3, at 1.8 V; the rest, at 3.3 V. **The PS/2 keyboard
works at 5 V**: its lines must not reach the pins at 5 V. As on the Xyloni ([soc.md](soc.md)
§5.2), with the keyboard's (or an adapter's) pull-ups to 5 V, a 15 kΩ resistor from each
line to ground divides them down to about 3 V; or pull-ups to 3.3 V if nothing pulls them
up to 5 V (PS/2 lines are open collector).

## 3. RAM: the PSRAM

The GW1NR-9 carries two 32 Mbit HyperBus PSRAM dies (W955D8MBYA, x8 DDR) on its own
pins (`O_psram_*`, `IO_psram_*`: no constraints). The SoC uses the whole first die, behind
the cache, with **22-bit mapping registers** (`phys_bits = 22`, [soc.md](soc.md) §4.2): 4088
KB of RAM, the I/O page at `17760000`. The firmware takes its sizes from the SoC's symbols
(`MAP_IO`, `MAP_NFR`), so the RAM disk and `DIM BANK` have 4032 KB and `BANK` goes from 0
to 63. The second die stays deselected: it is kept for the video.

- **Controller** ([rtl/periph/updp11_psram.v](../rtl/periph/updp11_psram.v)): the same
  interface as the serial SRAM's (`updp11_sqi`), bursts of a 16-byte cache line. At
  start-up, RESET#, the 150 µs wait and CR0 (latency 3, fixed, wrapped 16-byte bursts).
- **Pins** ([rtl/periph/updp11_psram_phy.v](../rtl/periph/updp11_psram_phy.v)): the
  ODDR and IDDR cells of the I/O, with one clock: CK runs at half the system clock
  (12.6 MHz) and the data change on its falling edges, so the CK edges fall in the middle
  of each byte, with no second clock shifted 90° (the PLL gives the HDMI's 126 MHz and
  CLKDIV the 25.2 from it). CK and CK# leave as a pair (ELVDS_OBUF), as in Gowin's own
  controller.
- **Latency**: not assumed but measured: at start-up a read finds the CK cycle of the
  first data word by its RWDS strobe, and writes use the same one.
- A cache line takes about 36 cycles (the serial SRAM, about 84).

Checked against a model of the W955D8MBYA ([sim/tb/hyperram_w955.v](../sim/tb/hyperram_w955.v)),
which reports what a controller must not do (an access before tVCS, CS# low longer than
4 µs, CK too fast, contention on DQ or RWDS…), in four variants: tests `psram`,
`psram_slow` (5.5 ns from CK to data), `psram_lat4` (another latency) and `psram_doff3`
(the other way of counting the latency).

## 4. Picture and sound: HDMI

[rtl/periph/updp11_hdmi_out.sv](../rtl/periph/updp11_hdmi_out.sv) takes the VGA's colour
and the sound's wave and volume to the `hdmi` module of
[third_party/hdmi](https://github.com/cronomantic/hdmi) (SystemVerilog; OSER10 serializers
at 126 MHz):

- **Picture**: 640×480 at 60 Hz (CEA-861 code 1), the 40×30 text screen as on the
  Xyloni; each 2-bit component becomes 8 (0, 85, 170, 255). The hdmi module makes its own
  syncs; its counters start two pixels behind the VGA's, from the same reset, so the
  colour arrives just when it is wanted. That is why the VGA timing only restarts with the
  board's reset, not with the RESET instruction (which the ROM executes at every boot).
- **Sound**: L-PCM, 16 bits, 48 kHz (the audio clock, 25.2 MHz / 525), both channels the
  same: + or − the volume × 2048 as the square wave is high or low.

The test `hdmi` ([sim/hdmi_check.py](../sim/hdmi_check.py), Verilator: Icarus does not
take the module) decodes the TMDS characters as a sink: every pixel of three frames
against the screen written through the bus, the syncs, and the audio packets (the clock
regeneration with N = 6144 and CTS = 25200, 800 samples a frame with the right values,
the InfoFrames).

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
| `psram`, `psram_slow`, `psram_lat4`, `psram_doff3` | §3 |
| `hdmi` | §4 (needs Verilator; on Windows, MSYS2 ucrt64) |
| `firmware_tang9k` | the firmware booted from the flash at 0 on the whole SoC, with the PSRAM model: the BASIC typed on a modelled keyboard, the screen compared |

The emulator has the machine too ([docs/emu.md](emu.md)): `python tools/emu.py tang9k`
(or `--gui tang9k`), from the same description: the firmware at 0 in a 4 MB flash.

The board itself has not been tried yet.

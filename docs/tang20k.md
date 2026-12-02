# The micro on the Tang Nano 20K

*[Español](es/tang20k.md)*

The micro of the Xyloni and the Tang Nano 9K ([tang9k.md](tang9k.md)) on a **Sipeed Tang
Nano 20K** (Gowin GW2AR-LV18QN88C8/I7): the same peripherals at the same addresses, the same
ROM and the same firmware, assembled with this SoC's symbols. This is phase 1 of the plan for
this board: the micro as it is, to see what the bigger FPGA gives (the clock it reaches, the
logic left) before deciding the graphics and the sound. What changes from the Tang Nano 9K:

| | Tang Nano 9K | Tang Nano 20K |
|---|---|---|
| FPGA | GW1NR-9: 8,640 LUTs, 26 block RAMs | GW2AR-18: 20,736 LUTs, 46 block RAMs, 48 multipliers |
| RAM | the two PSRAM dies (HyperBus, 8 bits, 63 MHz, start-up calibration) | the **SDRAM** inside the GW2AR-18 (64 Mbit, **32 bits**), on the system clock, no calibration |
| BASIC memory | 8184 KB with 23-bit mapping, 32 KB cache | the same |
| Sound | HDMI | HDMI and the board's amplifier and speaker (MAX98357A, I2S) |
| Flash | 4 MB, all ours: firmware at 0, 60 slots from 0x040000 | 8 MB, the one the FPGA boots from: firmware at 0x200000, 80 slots from 0x300000 (as on the Xyloni) |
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
makes them regular IO. On the GW2AR-18 the design takes **34% of the logic** (about 7,000
LUTs: some 13,700 are free) and 23 of the 46 block RAMs; the 25.2 MHz system clock reaches
**53 to 63 MHz**, as the placement falls (on the GW1NR-9, 32–35). The bitstream takes about 0.9 MB of the flash, below
the firmware's 0x200000.

To load it, with [openFPGALoader](https://github.com/trabucayre/openFPGALoader) or Gowin's
programmer:

```
openFPGALoader -b tangnano20k boards/tang20k/impl/pnr/updp11_tang20k.fs      # into the FPGA's SRAM
openFPGALoader -b tangnano20k -f boards/tang20k/impl/pnr/updp11_tang20k.fs   # into the flash
```

Then the firmware, through the debugger on the UART (the BL616's serial port):

```
python tools/flash.py --board tang20k -p COMn program sw/firmware/firmware.s --boot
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
| LEDs 0–3 | 15–18 | status, or GPIO outputs (as on the Xyloni): heartbeat, CPU stopped, WAIT, serial activity |
| LED 4 | 19 | timer output (`tim0_out`) |
| LED 5 | 20 | sound (its PWM) |
| HDMI | clock 33/34, data 0 35/36, 1 37/38, 2 39/40 | (shared with the LCD connector) |
| Amplifier | BCLK 56, LRCLK 55, DIN 54, enable 51 | MAX98357A, I2S |
| microSD | SCLK 83, MOSI (CMD) 82, CS (D3) 81, MISO (D0) 84 | `spi0` CS0 (pull-ups on the board) |
| Flash | CLK 59, CS 60, DI 61, DO 62 | `spi0` CS1 (the MSPI pins, as regular IO) |
| PS/2 keyboard | clock 25, data 26 | on the side header (lines of the LCD connector) |

Everything is at 3.3 V: a 5 V PS/2 keyboard needs the same dividers as on the Xyloni and the
Tang Nano 9K ([tang9k.md](tang9k.md) §2).

## 3. RAM: the SDRAM

The GW2AR-18 carries a 64 Mbit SDR SDRAM of 32 bits in the package (4 banks × 2048 rows × 256
columns, up to 166 MHz) on its own pins (`O_sdram_*`, `IO_sdram_dq`: no constraints; the
pin report shows them as `pN`, inside the package). The SoC uses it whole, 8 MB, behind the
32 KB cache, with the 23-bit mapping of the Tang Nano 9K ([soc.md](soc.md) §4.2).

The controller ([rtl/periph/updp11_sdram.v](../rtl/periph/updp11_sdram.v)) has the same
interface towards the cache as the other two and **runs on the system clock**: the SDRAM's
clock is that clock inverted (an ODDR in the board), so it takes the commands, the addresses
and the write data half a cycle after they leave, and its read data are taken at the next
rising edge. At 25 MHz that leaves wide margins and needs no calibration. A cache line is 4
words of 32 bits: ACTIVE, then READ or WRITE with auto precharge and a burst of 4 (CAS
latency 2). A line read takes about 15 cycles and a write about 20 (the PSRAM of the Tang
Nano 9K: 23 and 22; the serial SRAM, about 84). At start-up it waits 200 µs, precharges, does
two refreshes and loads the mode register; then one AUTO REFRESH every 15 µs.

A request is kept from the moment it comes until it can begin: the cache asks two cycles after
it saw the controller free, and a refresh may have started in between (the first version
lost that request, which the 8 MB walk of `mapping_sdram` showed).

Checked against a model of the SDRAM ([sim/tb/sdram_gw2ar.v](../sim/tb/sdram_gw2ar.v)): the
commands, the banks and their rows, auto precharge, bursts and byte masks, read data valid
5.4 ns after the clock edge (X before), and it reports with "FAIL" what a controller must not
do: a command before the power-up wait, READ or WRITE without an open row, ACTIVE to an open
bank, tRCD, tRP, tRC, tRAS, tRFC, tWR, too long without a refresh, set-up and hold of 1.5 and
0.8 ns, contention on DQ.

## 4. Sound: HDMI and the speaker

The sound goes, as on the Tang Nano 9K, in the HDMI audio ([tang9k.md](tang9k.md) §4), and
also to the board's MAX98357A amplifier (the speaker connector), by I2S:
[rtl/periph/updp11_i2s_out.v](../rtl/periph/updp11_i2s_out.v). The same sample as on HDMI
(+ or − the volume × 2048, 16 bits, the same on both channels); BCLK = 25.2 MHz / 16 = 1.575
MHz, 32 bits a frame: 49.2 kHz, inside the 30.4–50.4 kHz the MAX98357A takes for 48 kHz. Every
edge comes from an exact division: the amplifier tolerates little slow jitter (0.5 ns), so a
fractional divider for exactly 48 kHz would not do.

## 5. Simulation and emulator

| Test | What it checks |
|---|---|
| `sdram`, `sdram_50`, `sdram_ref` | the controller against the SDRAM model, at 25.2 and 50.4 MHz, and with a refresh every 23 cycles (requests meeting refreshes): line writes and reads over the 8 MB against a mirror, a quiet stretch, the cycles of a line (§3) |
| `i2s` | the I2S output against a modelled receiver: the frame, its rate, the samples (§4) |
| `mapping_sdram` | the 23-bit mapping on the SDRAM: every frame up to 8184 KB ([soc.md](soc.md) §4.2) |
| `firmware_tang20k` | the firmware booted from the flash at 0x200000 on the whole SoC, with the SDRAM model: the BASIC typed on a modelled keyboard, the screen compared |

The emulator has the machine too ([emu.md](emu.md)): `python tools/emu.py tang20k`.

The board itself has not been tried yet.

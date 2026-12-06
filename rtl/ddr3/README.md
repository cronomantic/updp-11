# A DDR3 controller for Gowin GW2A FPGAs

*(Spanish: [docs/es/ddr3.md](../../docs/es/ddr3.md))*

A DDR3 SDRAM controller for Gowin's GW2A FPGAs (GW2A-18, GW2AR-18, GW2A-55), built
from their memory IO primitives at a 1:4 clock ratio, with its own calibration. It does not
depend on the rest of this repository: the five files of this directory are all it needs
(and, for its optional adapter to uPDP-11's memory clients, nothing else either).

| File | What it is |
|---|---|
| `ddr3_gw2a.v` | The top: the user's interface (on the user's clock), the queues across to the engine's clock, the engine and the PHY |
| `ddr3_ctrl.v` | The engine, on pclk: power-up, calibration, refresh, the commands |
| `ddr3_gw2a_phy.v` | The pins: Gowin's DLL, DQS, OSER8, OSER8_MEM, IDES8_MEM, IODELAY and buffers |
| `ddr3_afifo.v` | A small FIFO between unrelated clocks (Gray pointers through two registers) |
| `ddr3_updp11.v` | Optional: uPDP-11's four memory clients (cache, video, sound, blitter) on the user's interface |

It was written for the Tang Primer 20K (GW2A-LV18PG256C8/I7 and a x16 DDR3), where it is
tested at 398.25 MHz (DDR3-800, CL 6, CWL 5): see "On the board" below.

## 1. Clocks

Two clocks from one rPLL, in phase: **fclk**, the memory clock (CK), from CLKOUT, and
**pclk**, a quarter of it, from CLKOUTD (DYN_SDIV_SEL 4), both on the PLL's outputs (an
earlier attempt, with pclk from a CLKDIV, read wrong on the board). The engine runs on
pclk; each pclk cycle carries four memory clocks and eight beats of data.

The **user's clock** (`clk`) can be any other: the controller takes it as unrelated to pclk.
Everything that crosses goes through `ddr3_afifo` (each side sees the other's pointer in Gray
code through two registers) or is static (the calibration's results, read once `ready` is
high). In the timing constraints, the paths between clk and pclk and between fclk and the
rest are false paths (as in `boards/primer20k_ddr3test/ddr3test.sdc`):

```
set_false_path -from [get_clocks {fclk}] -to [get_clocks {pclk clk}]
set_false_path -from [get_clocks {pclk clk}] -to [get_clocks {fclk}]
set_false_path -from [get_clocks {clk}] -to [get_clocks {pclk}]
set_false_path -from [get_clocks {pclk}] -to [get_clocks {clk}]
```

## 2. The user's interface

All on `clk`, `UW` bits a word (16, 32, 64 or 128; the memory's bursts are 8 x DW bits,
16 bytes for a x16 DDR3):

| Signal | Dir | |
|---|---|---|
| `rst` | in | Reset (and a new calibration) |
| `ready`, `cal_ok` | out | The calibration is over; it went well |
| `cmd_valid`, `cmd_ready` | in, out | A command is taken in a cycle with both high |
| `cmd_we` | in | 1 write, 0 read |
| `cmd_addr` | in | Byte address (`ADDR_W` bits; below a word: ignored) |
| `cmd_len` | in | Words, 1 or more (`LEN_W` bits) |
| `wr_valid`, `wr_ready` | in, out | A write's words, one taken in each cycle with both high |
| `wr_data`, `wr_mask` | in | The word, and a bit per byte (1: write it) |
| `rd_valid`, `rd_data` | out | A read's words, in order, one a cycle at most (no way to hold them) |
| `diag_sel`, `diag` | in, out | A 32-bit word of the calibration's results |

A write takes its `cmd_len` words after the command (`wr_ready` only rises then). Commands
are done in their order: a read after a write sees what it wrote. A command is cut into
bursts (the first and the last may be partial: the bytes left out are masked). The byte
address is, from the bottom: the byte in the burst, the column above the burst's three bits,
the bank, the row (so consecutive bursts walk a row of one bank, then the next bank).

## 3. Parameters

The memory: `DW` (16), `AW` (address pins), `ROW_W`, `COL_W`, `BANK_W`; `TCK_PS` (the
memory clock's period), `CL`, `CWL`; the times in ps (`T_RCD`, `T_RP`, `T_RAS`, `T_RC`,
`T_RRD`, `T_FAW`, `T_WR`, `T_WTR`, `T_RTP`, `T_RFC`, `T_REFI`, `T_XPR`, `T_MOD`, and the
power-up's `T_RESET` and `T_CKE`), turned into pclk cycles when the design is elaborated;
`DRIVE`, `RTT_NOM`, `RTT_WR` (the mode registers' fields) and `ODT_ON`.

The PHY: `CMD_DLY` (IODELAY taps on CK and the commands, 40 as in Gowin's PHY), `DQ_DLY`
(on DQ in, 6, as in Gowin's PHY: with none, about one burst in twelve came in with a bit
wrong on the board), `DLL_CODE` (the DLL's phase: "101", 68 degrees, as in Gowin's PHY; at
90 degrees nothing read right). The calibration: `WS_MAX`, `S0`, `KN`, `RT_LO`, `NG`,
`CAL_RD`, `RS`. The user's side: `UW`, `LEN_W`, `RQ_AB` (read bursts in flight, 2^RQ_AB).

The size, with `UW` 32: some 5300 of a GW2A-18's 20736 logic cells (4440 LUTs, 400 ALUs,
76 RAM16 for the queues; 25%) and 3500 registers, the engine 4550 of them; it meets 99.56 MHz
on pclk with little to spare.

## 4. How it works

**Commands.** Every pclk cycle four slots: READ and WRITE go in slot 2, any other command
in slot 0, one command a cycle at most. Bursts are done in order, BL8 (MR0); rows stay open
until another row of the bank or a refresh needs the bank; each bank's waits are counters,
and tRRD, tFAW, tWTR, the bus turning round and tRFC are kept too. A refresh every tREFI,
between bursts. The commands leave a cycle after they are decided, so that the write data,
which starts from the decision, can lead them.

**Writes.** The data of a WRITE become a stream of half clocks (DQS's preamble, the eight
beats, its postamble; DQS rises in the middle of each clock, as in Gowin's PHY), and each
lane's DQ/DM and its DQS leave that stream delayed by their own number of whole clocks
(`sd`, `sq`), chosen by the calibration; WSTEP (the DQS block's delay line) sets the fine
timing of DQS, DQ and DM together.

**Reads.** Each lane's read gate (the DQS block's READ, one bit per memory clock, and
RCLKSEL, a phase within the clock) opens at the calibrated position after each READ; the
burst comes out of the IDES8_MEMs over two words, `LAT` cycles after the READ and `OFF`
beats into the first (even: their FIFO moves beat pairs). The lanes wait for the later one
(a cycle at most).

**Calibration**, at start-up, after the DDR3's own power-up sequence:

1. *Write leveling* (MR1 A7): every lane at once, WSTEP swept up from 0, each step applied
   with the lane's IO logic in reset (a new WSTEP moves the clocks its counters run on), and
   DQS pulsed; the DDR3 answers on DQ with CK as DQS's rising edge saw it. The lane's WSTEP is
   the first step that reads 1 after two that read 0, if the next two read 1 too.
2. *Write and read timing*, with a ramp: a WRITE with DQS as always but DQ driven over three
   cycles (24 beats, beat b holding {lane, 1, b}), so that the eight beats the DDR3 keeps say
   where DQ stood against DQS. For each DQS position (`KN` whole clocks around the nominal
   one) the ramp is written, then every read gate position (one of 8 clocks from `RT_LO`
   clocks after the READ, and one of the 4 RCLKSELs; each applied with the lane in reset)
   reads it back, two READs back to back, `CAL_RD` times: a position is good when the same
   eight beats in a row came in every time, and the second burst right after the first.
   RCLKSEL moves the gate within the clock, but in what order depends on WSTEP (the DQS
   block's read clock is one of its write clocks: on the board, which of them come first
   changed with it), so no order is assumed: per RCLKSEL its longest run of good clocks; the
   clock most RCLKSELs take (the middle one of a tie); there, the RCLKSEL whose run is most
   centred on it. Per lane the DQS position with the most good gate positions is kept (the
   nearer to the nominal one on a tie); a last try there gives `LAT`, `OFF` and the ramp's
   first beat, which moves the lane's DQ and DM.
3. *The read delay*: DQSR90's delay (the DQS block's: the DLL's step to start with) moved
   from -`RS` to +`RS` steps (RLOADN, RMOVE), each offset read as in 2. Per lane, the middle
   of the longest run of offsets that read the ramp whole with the same `LAT`, `OFF` and
   first beat. At one end of the run the DQ eye closes; at the other, the DQS block's FIFO
   starts reading a clock earlier or later. Without this step, on the board the DLL's own
   step was 8 steps from that end, and about one random read in a thousand million came
   in with a beat pair repeated.
4. *A check*: four bursts written back to back and read back to back through the paths the
   user's bursts take. If it fails, the whole calibration again (three times in all; then
   `ready` rises with `cal_ok` low).

**diag** (`diag_sel`): 0 is `{cal_ok, ready, 0, 0, tries, 0, the DLL's step, the engine's
state}`; then five words per lane (1-5 for lane 0, 6-10 for lane 1):

| Word | Bits |
|---|---|
| +0 | 31-24 WSTEP, 23 leveled, 22-20 the DQS position chosen, 17-15 sq, 12-10 sd (clocks), 5-0 the gate position {clock, RCLKSEL} |
| +1 | 31-28 LAT, 26-24 OFF |
| +2 | the good gate positions at the chosen DQS position (bit 4 clock + RCLKSEL) |
| +3 | how many gate positions were good at each DQS position (6 bits each, the first in 5-0) |
| +4 | 31-24 the read delay's offset (signed), 22-16 where its run starts (+ RS), 14-8 its length |

## 5. On the board

`boards/primer20k_ddr3test` is the controller on the Tang Primer 20K on its own, with a
tester reporting on the console UART (115200 8N1):

```
python tools/gowin_build.py primer20k_ddr3test
programmer_cli --device GW2A-18C --run 2 --fsFile boards/primer20k_ddr3test/impl/pnr/ddr3test.fs
```

(Its header says what each line means.) What it found:

- The Primer 20K's DDR3 holds **128 MB**: address bit 27 does not reach it (a burst written
  at 128 MB lands on the one at 0), as Sipeed says, whatever the part number read in the
  schematic suggests (Gowin's own DDR3 IP, tried the same way, shows it too). The tester
  finds this by itself and tests what is there.
- The calibration, the same at every start: WSTEP 0x16 (lane 0) and 0x18 (lane 1), with the
  DLL's step at 0x15 (Gowin's own IP finds 0x16 and 0x18 too); a single DQS position works
  (the ones next to it read nothing: the sweep is no formality), a clock or two before the
  models' nominal one depending on the build (where the IO logic's counters start after a
  reset is a race of the routing; the calibration finds it every time); the read gate open
  at all four RCLKSELs of one clock, or (in other builds) at two RCLKSELs of one clock and
  the other two of the next, at clock 3 or 4 from `RT_LO`; a read delay run
  of 24 to 28 steps (about a quarter of a clock), its middle 4 or 5 steps below the DLL's.
- Passes: every 16-byte burst of the 128 MB written and read back in commands of 1 KB, then
  written again with byte masks and read back, a burst per command, all over the memory in
  a scrambled order. No error in 884 passes (30 minutes: some 7400 million random masked
  writes and as many random reads, 30000 million bursts in all).
- Speed (the tester's side at 49.78 MHz, 128-bit words): some 395 MB/s in long commands
  (the user's side takes a burst every other cycle), 200 MB/s a burst at a time to random
  addresses (each one another row: PRECHARGE, ACTIVE).
- In uPDP-11's SoC for the board (`python tools/gowin_build.py primer20k`,
  [docs/primer20k.md](../../docs/primer20k.md)), its user's side on the system clock (50.4
  MHz, unrelated to the controller's): 8 MB written and read back through the cache by the
  CPU, 43 passes with no error; 18 loads of 19 calibrated (the first did not, cause
  unknown).

## 6. Simulation

`python sim/run.py ddr3` and `python sim/run.py ddr3_updp11` (minutes each; they run only when
named) simulate the controller with Gowin's models of its primitives, taken from the installed
Gowin IDE (`sim/gowin_sim.py`; skipped without it), against `sim/tb/ddr3_model.v`, a model of
a x16 DDR3 that complains of what a controller must not do (the power-up sequence, the
timings, tDQSS, DQ's setup and hold around its DQS...). `ddr3` gives random reads and writes
of random lengths, addresses and masks on the user's side; `ddr3_updp11` the four clients of
uPDP-11 at once through `ddr3_updp11`.

Gowin's models and the board differ, which the calibration finds by itself: on the board
RCLKSEL's bit 1 hardly moves the gate and its order depends on WSTEP, and DQS lands a
clock or two before where the models put it. In the models the DQ eye is ideal. The DDR3
model loses a burst whose first DQS edge is half a clock or more from where it should be, as
the board's DDR3 does.

GowinSynthesis does not always build what the RTL says: the gate choice once read its
candidates from a two-dimensional array with a variable index (`gr[l][gsi[2:1]]`), and the
netlist chose a gate the RTL would not (the board then failed to calibrate in some builds;
simulating GowinSynthesis's netlist, `.vg`, with the same test bench and Gowin's models showed
it). The code now indexes such arrays with constants only. When a build behaves unlike the
simulation, simulating its netlist is the quickest way to tell.

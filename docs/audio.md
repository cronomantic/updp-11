# uPDP-11 — Sound by samples (the Tang Nano 20K)

*[Español](es/audio.md)*

Eight voices play 8-bit samples from the GPU's memory, each at its own rate and with its own
left and right volume, mixed by the hardware into stereo at 48 kHz together with the square
wave of the `sound` device (the one of `SOUND`, `PLAY` and `BEEP`). The mix goes out over HDMI
and to the board's amplifier (I2S). The voices take their buffers as the Amiga's Paula does:
while one plays, the program prepares the next one, and an interrupt says when it was taken.
The RTL is [rtl/periph/updp11_audio.v](../rtl/periph/updp11_audio.v); `socgen` adds it as the
`audio` device ([socgen.md](socgen.md) §3). The BASIC plays them with SLOAD and SPLAY
([basic.md](basic.md) §9).

## 1. The samples

The samples are bytes of the **VRAM**, the GPU's 2 MB of the SDRAM ([gpu.md](gpu.md) §1), seen
as a run of bytes: byte `y × 2048 + x` is the pixel (x, y). A sample is a **signed** byte
(−128 to 127). They are put there as the graphics are: with `WRITE` through the command queue,
with `DMAIN` from the CPU's RAM, or with the BASIC's `GLOAD` from a file ([gpu.md](gpu.md) §5,
§6). A strip of the VRAM away from the pages and the graphics is a good place: rows 960–1023
(x 0–2047), 128 KB, start at byte `1966080` (`0x1E0000`).

## 2. The registers

32 bytes at `176100` (`FC40`) on the Tang Nano 20K, vector `330` (`D8`), BR4. Four are common;
the others are those of the voice chosen with `VSEL`.

| Address | Name | |
|---|---|---|
| `176100` (`FC40`) | `CSR` | bits 7–0: the flag of each voice (set when it takes a buffer; a 1 written clears it) |
| `176102` (`FC42`) | `ON` | bits 7–0: the voice plays. A 0 → 1 written starts it (with its `ADR` and `LEN` of that moment), a 0 stops it; a voice with `ONE` clears its own bit at the end |
| `176104` (`FC44`) | `IE` | bits 7–0: the flags that interrupt (one request for all) |
| `176106` (`FC46`) | `VSEL` | bits 2–0: the voice of the registers below |
| `176110` (`FC48`) | `ADRL` | its next buffer: byte address in the VRAM, bits 15–0 |
| `176112` (`FC4A`) | `ADRH` | bits 4–0: address bits 20–16 |
| `176114` (`FC4C`) | `LENL` | its next buffer: length in samples (1 or more), bits 15–0 |
| `176116` (`FC4E`) | `LENH` | bits 4–0: length bits 20–16 (up to the 2 MB) |
| `176120` (`FC50`) | `RATE` | samples per output sample, fixed point 4.12: `10000` (`0x1000`) plays the sample at 48 kHz; at once |
| `176122` (`FC52`) | `VOL` | bits 7–0 left, 15–8 right, 0–255; at once |
| `176124` (`FC54`) | `CTL` | bit 0 `ONE`: at the end of the buffer, stop instead of taking it again |
| `176126` (`FC56`) | `POS` | (read only) bits 15–0 of the sample being played in the current buffer |

Symbols ([socgen.md](socgen.md) §4): `AUDIO_CSR` … `AUDIO_POS`, `VEC_AUDIO`, and
`AUDIO_ONE` (1, for `CTL`) and `AUDIO_R48` (`10000`, `RATE` at 48 kHz). After the reset every
voice is stopped, with `RATE` at `AUDIO_R48`, `VOL` 0 and `LEN` 1.

**RATE** is the sample's own rate over 48 kHz, times 4096: `RATE = 4096 × f / 48000`. A sample
recorded at 8363 Hz (the C of the MOD trackers) takes `714` (`0x2CA`), one at 22050 Hz `1882`
(`0x75A`); an octave up doubles it. The step goes up to almost 16 (a sample of 48 kHz played
four octaves up).

## 3. The buffers

Each voice has two sets: the **next buffer** (`ADR`, `LEN`: what the CPU writes) and the
**current** one, which it plays. It takes the next one into the current one, and raises its
flag in `CSR`:

- **when it starts** (`ON` bit 0 → 1), at the next output sample, from position 0;
- **at the end of the current one**: the position goes past `LEN`, and what is left of the
  step carries on into the new one.

If the CPU did not write anything in between, the next buffer is the same one again: **a
loop**. If it wrote another address and length, the voice goes on there without a gap:
**the pieces are chained**. So, to play an introduction and then a loop: `ADR`/`LEN` of the
introduction, `ON`; at the first flag (the start), `ADR`/`LEN` of the loop; at the end of the
introduction the voice goes into the loop and stays there. A stream (music made by the CPU)
is two buffers in turn: at each flag the voice has just taken one, and the CPU writes the
other one's address (refilled) as the next.
With `ONE` the voice stops at the end instead (its `ON` bit back to 0, its flag raised).

The **interrupt** (vector `330`) is requested when a flag with its `IE` bit is raised (or when
`IE` is set with the flag already there), and withdrawn when the CPU takes it or when no
enabled flag is left: the handler clears the flags it has seen (`CSR` with those bits at 1).

## 4. The mix

Every 1050 cycles (48 kHz at 50.4 MHz), for each voice that plays:

- the two samples around its position: `s0` at the position and `s1` the next byte of the
  VRAM (at the end of a buffer, the byte after it, not the first of the next buffer: a loop's
  seam may click if they differ);
- linear interpolation with the 12 bits of fraction: `y = s0 + (s1 − s0) × frac / 4096`;
- `y × VOLL` to the left sum, `y × VOLR` to the right one; then the position goes on by
  `RATE`.

The square wave of `sound` goes in as one more voice: + or − its volume × 2048. Each sum is
divided by 8 to 16 bits: eight voices at full scale and full volume reach the top exactly; the
square wave on top of that saturates (it does not wrap round). The pair goes out over **HDMI**
(L-PCM stereo, 48 kHz) and to the **amplifier**, which plays one channel only: it gets
`(L + R) / 2` ([tang20k.md](tang20k.md) §4).

## 5. The hardware

`updp11_audio` reads the samples through a port of its own in the SDRAM controller, the
**sound port** ([tang20k.md](tang20k.md) §3): runs of two 32-bit words, in turn after the
video and the cache, before the blitter. Each voice keeps the two words it read last (eight
bytes around its position), so one that plays at 48 kHz or less asks for them every four
output samples at most: about 0.8 MB/s with the eight voices, against the SDRAM's 200. A voice
forgets the words it kept each time it takes a buffer (the CPU may have put new samples there).
The mix goes one voice after the other with a single multiplier (two DSP blocks of the GW2AR:
the interpolation and the volumes), in some 50 cycles plus the reads. The SoC takes about
1700 LUTs and 850 flip-flops more with it (the Tang Nano 20K at 59 % of its logic).

The board brings the pair to the pixel clock (HDMI and I2S are on it) with a toggle: a new
pair every 1050 cycles, taken once it has been steady for a while.

## 6. Example

A sample of 1000 bytes at `0x1E0000`, recorded at 11025 Hz, played once on voice 0, in the
middle (both volumes 200):

```
        clr @#AUDIO_VSEL
        clr @#AUDIO_ADRL                ; 0x1E0000
        mov #36, @#AUDIO_ADRH
        mov #1000., @#AUDIO_LENL
        clr @#AUDIO_LENH
        mov #941., @#AUDIO_RATE         ; 4096 x 11025 / 48000
        mov #144310, @#AUDIO_VOL        ; 200 right, 200 left (0xC8C8)
        mov #AUDIO_ONE, @#AUDIO_CTL
        bis #1, @#AUDIO_ON              ; (the voices already on stay as they are)
```

`AUDIO_ON` bit 0 goes back to 0 when it is over.

## 7. In the emulator

The emulator has the same voices ([emu.md](emu.md)): the mix every 1050 cycles, from the
GPU's VRAM, with the square wave. With an `audio` device the window plays its stereo mix
instead of the `sound` alone, and `--wav` records it in stereo.

## 8. Tests

| Test | What it checks |
|---|---|
| `audio`, `audio2` | `updp11_audio` against its reference ([sim/audio_ref.py](../sim/audio_ref.py)): a memory of 256 KB behind a port with random waits, and a random script of writes before each of 700 output samples (buffers, rates from 1/4096 to almost 16, volumes, some by one byte, starts and stops, `ONE`, flags, `IE`, `irq_ack`, the square wave), ending with the eight voices at full scale (saturation). Every output sample, `CSR`, `ON`, `irq` and `POS` compared; it catches 14 faults put in on purpose |
| `audio_soc` | In the whole SoC ([sim/tests_soc/audio_soc.s](../sim/tests_soc/audio_soc.s)): 16 samples written to the VRAM by the GPU's `WRITE`, played on a voice with `ONE` and its interrupts; then new samples at the same place, played from the word the voice kept (it must not play the old ones) at 3/4 of the rate (interpolated). The output samples compared with what they must be |
| `emu_audio` | The same program in the emulator: its WAV, the same samples |
| `sdram_mp` | The SDRAM controller with its four clients at once, the sound's runs among them |
| `i2s_mono`, `hdmi` | The amplifier's `(L + R) / 2`; HDMI's two channels and their parity |

# The 2D GPU

*[Español](es/gpu.md)*

The graphics of the micro on the Tang Nano 20K ([tang20k.md](tang20k.md)): a picture of 320 × 240
at 256 colours from a memory of its own, with the 40 × 30 text of the VGA ([soc.md](soc.md)
§8.6) over it, and a blitter that draws into it by commands, so that the CPU
directs and does not paint pixel by pixel. The model is that of the PlayStation and the Amiga:
a video memory apart, a picture that is a window into it, a drawing engine fed with commands.
[rtl/periph/updp11_gpu.v](../rtl/periph/updp11_gpu.v); in a SoC description, the device
`gpu` ([socgen.md](socgen.md)).

Done: the picture (§1–§4), the blitter (§5) and the DMA between the CPU's RAM and the VRAM
(§6), the GPU in the emulator (§7) and the BASIC's graphics
([basic.md](basic.md) §8). The RTL
is [updp11_gpu.v](../rtl/periph/updp11_gpu.v) and [updp11_blit.v](../rtl/periph/updp11_blit.v).

## 1. The VRAM

The top 2 MB of the SDRAM (from `sram_top`, 6 MB: the CPU gets a bus error there, [soc.md](soc.md)
§4.2), read and written by the GPU only (and read by the sound by samples: its samples are
bytes of it, [audio.md](audio.md)). It is a **two-dimensional space of 2048 × 1024 bytes**,
one byte a pixel: pixel (x, y) is byte y × 2048 + x. The screens, the graphics, the fonts are
rectangles in it, given by their (x, y); each fits a 16-bit word (x in 11 bits, y in 10).

The SDRAM controller ([tang20k.md](tang20k.md) §3) has a port for the video and one for the
blitter besides the cache (and one for the sound): a run of words a cycle, 4 bytes a cycle.

## 2. The picture

The screen shows 320 × 240 pixels of the VRAM, from (`DISPX`, `DISPY`), each pixel doubled
both ways in the 640 × 480 at 60 Hz of the VGA timing. `DISPX` and `DISPY` are taken at the
vertical retrace: what is written during a frame shows from the next one, so two screens in
the VRAM and a write of `DISPY` make double buffering, and moving them, scrolling. `DISPX`
need not be a multiple of 4.

Each byte goes through the **palette**: 256 colours of 15 bits, 5-5-5 (red in bits 14–10,
green 9–5, blue 4–0; bit 15 unused), each component becoming 8 bits for HDMI by repeating its
top bits (31 is 255, 0 is 0). After power-up it holds the 16 colours of the text (0–15), a
6 × 6 × 6 cube (16–231) and 24 greys (232–255).

**The text over the picture.** The VGA's text is a layer: `DCTL` says whether the bitmap shows
(BMP), whether the text shows (TXT), and whether the text cells whose background is the colour
`TCOL` are transparent (TRN), letting the bitmap show through; the ink is always drawn. After a
reset: text, transparent on background 0 (black), no bitmap: the screen as without a GPU.
With `TCOL` another colour, black can stay opaque (boxes of text over the picture).

The output is 8 bits a component, to HDMI ([tang20k.md](tang20k.md) §2), in step with the VGA's
syncs.

## 3. Registers

16 bytes at `176060` (`FC30`) on the Tang Nano 20K, vector `324` (`D4`), BR4:

| Offset | Register | |
|---|---|---|
| `+0` | CSR | bit 15 BUSY: the blitter works or has commands waiting; bit 14 EMPTY: the command FIFO is empty; bit 7 FDONE: a FENCE command was reached (writing 0 clears it); bit 6 IE: interrupt with FDONE (also if FDONE is already set when IE is) |
| `+2` | CMD | write: a word to the blitter's command FIFO (1024 words; when it is full the write waits for room: the bus is held, nothing is lost); read: the words free |
| `+4` | DCTL | bit 0 BMP, bit 1 TXT, bit 2 TRN, bits 7–4 TCOL; after a reset `6` |
| `+6` | DISPX | x of the screen in the VRAM (0–2047), from the next retrace |
| `+10` | DISPY | y (0–1023), from the next retrace |
| `+12` | PALIDX | palette entry (0–255); goes on by one after each PALDAT access |
| `+14` | PALDAT | the entry, 5-5-5 |
| `+16` | FENCE | the label of the last FENCE command |

The symbols (`GPU_CSR`, `GPU_DCTL`, `GPU_BMP`, `GPU_TCOL`...) are in the SoC's headers. Loading
the whole palette:

```
        clr @#GPU_PALIDX
        mov #pal, r0
        mov #256., r1
1$:     mov (r0)+, @#GPU_PALDAT
        sob r1, 1$
```

## 4. How it works

- The VGA's timing (on the 25.2 MHz pixel clock) gives the GPU its pixel counters and, in step
  with its own output, each pixel's text colour, whether it is ink and whether it is visible.
- Two output lines per bitmap line. While lines 2n and 2n + 1 show bitmap line n from one half
  of a line buffer (two halves of 128 words, one block RAM), line n + 1 is read into the
  other half through the SDRAM's video port: 81 words (324 bytes: the start inside a word),
  asked for at the start of line 2n, 3200 cycles of 50.4 MHz before they are needed (the read
  takes about 100). Line 0 at the start of the frame's last line, with the frame's `DISPX`
  and `DISPY`. The request crosses to the system clock by a toggle.
- Three stages on the pixel clock: the word from the line buffer, the palette, a register to
  stay in step with the VGA's output; then the mix, which the HDMI output registers.
- The bitmap reads 75 KB a frame: 2.3% of the SDRAM's time.

Test `gpu` ([sim/tb/tb_updp11_gpu.v](../sim/tb/tb_updp11_gpu.v),
[sim/gpu_check.py](../sim/gpu_check.py)): the SDRAM controller and model, the VGA and the GPU
at 50.4 and 25.2 MHz out of phase; a pattern in the VRAM, the whole palette, a text screen
with transparent, opaque and other backgrounds; three frames rebuilt from the syncs and
compared pixel by pixel: the first two with (`DISPX`, `DISPY`) = (3, 5), written again in the
middle of the second (which must not change it), the third with (8, 2) and `TCOL` 8.

## 5. The blitter

Commands written to the FIFO (`CMD`): a header word (bits 7–0 the code, 15–8 options) and its
parameters. Destination x and y are signed 16-bit numbers (a sprite may stick out on any
side) and everything drawn is clipped to the CLIP rectangle; source x and y are 11 and 10
bits, and a source row goes on linearly in the VRAM (past x 2047, on the next line). Widths
up to 2048, heights up to 1024.

| Code | Command | Words | Parameters |
|---|---|---|---|
| 00 | NOP | 1 | |
| 01 | CLIP | 5 | x0, y0, x1, y1: the rectangle drawing goes into (inclusive; after a reset, the whole VRAM) |
| 02 | FILL | 6 | x, y, width, height, colour |
| 03 | BLIT | 7 | source x, y; destination x, y; width, height. Options: bit 8 T, colour 0 transparent; 9 horizontal flip; 10 vertical flip |
| 04 | LINE | 6 | x0, y0, x1, y1, colour (Bresenham, both ends) |
| 05 | PSET | 4 | x, y, colour |
| 06 | TILEMAP | 11 | the map (x, y), the tile sheet (x, y), the destination (x, y, width, height), the fine scroll (x, y). Option: bit 8, tiles of 16 × 16 (else 8 × 8) |
| 07 | WRITE | 5 + data | x, y, width, height, then the pixels: two a word (low byte first), each row starting on a word |
| 08 | DMAIN | 7 | a physical address of the CPU's RAM (2 words: bits 15–0, then 22–16), x, y, width, height: width × height bytes of the RAM, one row after the other, to the VRAM at (x, y), as WRITE (§6) |
| 09 | DMAOUT | 7 | the same, the other way: the VRAM's rectangle (x, y as a BLIT's source) to the RAM; not clipped |
| 0A | SHOW | 3 | x, y: as a write of DISPX and DISPY (the screen shown from the next retrace) |
| 0B | WAITVBL | 1 | waits for the next frame start (when DISPX and DISPY are taken) |
| 0C | FENCE | 2 | label: copied to FENCE when reached, FDONE set, an interrupt with IE |
| other | | 1 | as NOP |

**TILEMAP**: the map is a rectangle of 16-bit entries (low byte first) from (x, y) of the
VRAM, a row of the map per VRAM line; an entry: bits 9–0 the tile, 10 horizontal flip, 11
vertical flip, 12 colour 0 transparent. Tile n is at (sx + (n mod 32) × size, sy + (n / 32) ×
size) of the sheet: rows of 32 tiles. The destination rectangle shows the map from the pixel
(ox, oy); what falls outside it (or outside CLIP) is not drawn. It is a BLIT of each tile in
view.

**How it works.** For FILL, BLIT, WRITE and each tile of a TILEMAP, row by row: the source row
(a run read from the VRAM, or the FIFO's words for WRITE) goes into a row buffer of four byte
lanes (four block RAMs); then a generator makes the destination's words over the clipped
span, word-aligned in the VRAM, each byte taken from the buffer (shifted, flipped) or the fill
colour, its byte mask set where the byte falls outside the span or is transparent, into a
queue of four words the SDRAM controller empties at one word a cycle. Transparency costs no
reads: the SDRAM's byte masks leave those pixels as they were. LINE and PSET write one byte
a word. Each row is read whole before it is written (a BLIT within one area: rows top to
bottom).

**Reference and test.** [sim/gpu_ref.py](../sim/gpu_ref.py) is the reference, word for word:
the same commands on a 2 MB VRAM in Python. Tests `blit` and `blit2`
([sim/tb/tb_updp11_blit.v](../sim/tb/tb_updp11_blit.v), [sim/blit_check.py](../sim/blit_check.py)):
a random VRAM, 300 random commands (fills, blits with every option and coordinates past the
edges, lines, pixels, tilemaps of 8 and 16, writes, clips, SHOW, FENCE, unknown codes) written
to CMD as the CPU would (the FIFO fills up and the writes wait); then the whole VRAM is
compared with the reference's, and FENCE, DISPX and DISPY; and WAITVBL holds a FENCE until the
next frame start, which requests the interrupt. Faults put in on purpose (a flip, the
transparency, the clip, a step of the line, a tile's flip, the vertical flip, WRITE's odd
words) each make it fail. Test `blit_dma`: the same with DMAIN and DMAOUT in the stream, on a
model of 1 MB of the CPU's RAM with random waits and latencies, which is compared too.

## 6. The DMA

DMAIN and DMAOUT move rectangles between the VRAM and the CPU's RAM: the graphics loaded from
the SD card into the RAM go to the VRAM in one command, and a screen can come back for a
screenshot. In the RAM a rectangle is width × height bytes one row after the other, from a
physical address (any byte: odd addresses and widths are fine).

The GPU is a master of the CPU's bus (Wishbone, 16-bit words), and its requests go **through
the cache**: what it reads is what the CPU wrote even if it is still only in the cache
(write-back), and what it writes the CPU sees, even where its cache held the old data. How the
SoC does it (socgen, with a `gpu`):

- A second arbiter takes the debugger and the DMA; its output goes into the priority side of
  the arbiter the CPU was already on, so the CPU's path gains no stage.
- The bus address has a bit 23 more: a physical address, the DMA's. The mapping registers
  ([soc.md](soc.md) §4.2) let it through untranslated; a frame past the RAM (the GPU's 2 MB,
  the I/O page) is "not RAM", and the access ends with a bus error for the DMA, never in the
  VRAM through the cache.
- The DMA asks for one word at a time, with a free cycle between two, so that the CPU gets
  the bus in between.

Rows: DMAIN reads a row's words into the blitter's row buffer, then writes it as WRITE does
(clipped, every option of the row engine); DMAOUT reads the VRAM row, then writes the RAM's
words with their byte selects at the ends.

Test `gpu_dma` ([sim/tests_soc/gpu_dma.s](../sim/tests_soc/gpu_dma.s), on
[sim/socs/gpu_dma.toml](../sim/socs/gpu_dma.toml)): the CPU, with pages mapped elsewhere (the
DMA's physical addresses are not the CPU's), leaves a pattern dirty in its cache and old data
cached where DMAOUT will write; DMAIN to the VRAM, DMAOUT back, and the CPU must read the
pattern; odd addresses and widths with the bytes around untouched; a DMA into the GPU's 2 MB
does not hang. With the mapping ignoring the physical bit, the DMA outside the cache, the
byte selects swapped or the odd start ignored, it fails.

## 7. In the emulator

The emulator ([emu.md](emu.md)) has the GPU ([emu/src/periph.c](../emu/src/periph.c)): its
registers, the palette, the VRAM, DISPX and DISPY taken at the frame start, and every
command, after the reference. Its window, the Qt GUI and `--shot` show the bitmap with the
text over it, as the hardware mixes them. What it leaves out: the blitter's time (a command
runs at once when its last word arrives; the FIFO only holds what waits behind a WAITVBL, and
a CMD write with 1024 words waiting holds the CPU until the frame start, as the hardware
holds the bus), and in exact mode the DMA works on the RAM behind the cache model.

Test `emu_gpu` ([sim/emu_gpu_check.py](../sim/emu_gpu_check.py)): a random RAM and two random
command streams (with DMA) go into the emulator's Tang Nano 20K machine with `--load`, a
ROM ([sim/tests_soc/gpu_feed.s](../sim/tests_soc/gpu_feed.s)) writes them to CMD, and the
VRAM (`--vram`) and the RAM (`--dump`) are compared with the reference's.

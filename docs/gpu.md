# The 2D GPU

*[Español](es/gpu.md)*

The graphics of the micro on the Tang Nano 20K ([tang20k.md](tang20k.md)): a picture of 320 × 240
at 256 colours from a memory of its own, with the 40 × 30 text of the VGA ([soc.md](soc.md)
§8.6) over it, and (to come) a blitter that draws into it by commands, so that the CPU
directs and does not paint pixel by pixel. The model is that of the PlayStation and the Amiga:
a video memory apart, a picture that is a window into it, a drawing engine fed with commands.
[rtl/periph/updp11_gpu.v](../rtl/periph/updp11_gpu.v); in a SoC description, the device
`gpu` ([socgen.md](socgen.md)).

Done: the picture (this page, §1–§4). To come: the blitter and its commands (§5), the DMA
between the CPU's RAM and the VRAM, the GPU in the emulator, BASIC commands.

## 1. The VRAM

The top 2 MB of the SDRAM (from `sram_top`, 6 MB: the CPU gets a bus error there, [soc.md](soc.md)
§4.2), read and written by the GPU only. It is a **two-dimensional space of 2048 × 1024 bytes**,
one byte a pixel: pixel (x, y) is byte y × 2048 + x. The screens, the graphics, the fonts are
rectangles in it, given by their (x, y); each fits a 16-bit word (x in 11 bits, y in 10).

The SDRAM controller ([tang20k.md](tang20k.md) §3) has a port for the video and one for the
blitter besides the cache: a run of words a cycle, 4 bytes a cycle.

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
| `+0` | CSR | bit 15 BUSY: the blitter works; bit 14 EMPTY: the command FIFO is empty; bit 7 FDONE: a FENCE command was reached (writing 0 clears it); bit 6 IE: interrupt with FDONE (to come with the blitter) |
| `+2` | CMD | the blitter's command FIFO (to come; writes are ignored, reads 0) |
| `+4` | DCTL | bit 0 BMP, bit 1 TXT, bit 2 TRN, bits 7–4 TCOL; after a reset `6` |
| `+6` | DISPX | x of the screen in the VRAM (0–2047), from the next retrace |
| `+10` | DISPY | y (0–1023), from the next retrace |
| `+12` | PALIDX | palette entry (0–255); goes on by one after each PALDAT access |
| `+14` | PALDAT | the entry, 5-5-5 |
| `+16` | FENCE | the label of the last FENCE command (to come; reads 0) |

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

## 5. To come: the blitter

Agreed, not yet built: commands written to the FIFO (`CMD`), a header word (bits 7–0 the code,
15–8 options) and its parameters, everything clipped to the CLIP rectangle:

| Code | Command | Words | Parameters |
|---|---|---|---|
| 00 | NOP | 1 | |
| 01 | CLIP | 5 | x0, y0, x1, y1 |
| 02 | FILL | 6 | x, y, width, height, colour |
| 03 | BLIT | 7 | source x, y; destination x, y; width, height. Options: colour 0 transparent, horizontal and vertical flip |
| 04 | LINE | 6 | x0, y0, x1, y1, colour |
| 05 | PSET | 4 | x, y, colour |
| 06 | TILEMAP | 11 | the map (x, y in the VRAM; 16-bit entries: tile 9–0, flips 10–11, transparent 12), the tile sheet (x, y), the destination (x, y, width, height), the fine scroll (x, y). Option: tiles of 8 × 8 or 16 × 16 |
| 07 | WRITE | 5 + data | x, y, width, height, then the pixels, two a word: from the CPU to the VRAM |
| 08 | DMAIN | 7 | a physical address of the CPU's RAM (2 words), x, y, width, height |
| 09 | DMAOUT | 7 | the other way |
| 0A | SHOW | 3 | x, y: the screen shown from the next retrace |
| 0B | WAITVBL | 1 | waits for the next retrace |
| 0C | FENCE | 2 | label: copied to FENCE when reached, with an interrupt if IE |

Transparency costs no reads: the SDRAM's byte masks leave the transparent pixels as they were.
Measured beforehand against the SDRAM model (with an ideal scheduler): a whole screen of tiles
costs 2–7% of a frame and a 16 × 16 sprite about 3 µs.

# uPDP-11 — Reel, a film in the extra memory

*[Español](es/reel.md)*

*A demonstration and a test in C for the boards with a GPU (the Tang Nano 20K and the Tang
Primer 20K): [sw/demos/reel](../sw/demos/reel). It works the mapping registers
([soc.md](soc.md) §4.2) over megabytes of memory and the GPU's DMA ([gpu.md](gpu.md) §6).*

The program makes a film of 64 frames of 160 × 120 pixels, 1200 KB, in the free memory above
the RAM disk, far past the 56 KB a program sees; it checks it; and plays it round and round,
each frame going from the RAM to the screen by one DMA command of the GPU. On the screen: the
film in its frame, a strip with a slot for each frame (the one shown lit), the frames and
where they are (physical addresses), the checks, and the frame shown with its address.
Esc goes back to the BASIC, with the failures as the exit code (0 when all went well).

## 1. Building and running

```
python sw/demos/reel/build.py
```

builds `build/demos/reel/reel.px` (14 KB) with the Tang Nano 20K's libraries and `--needs
gpu`: the loader refuses it on a board without a GPU. `-D` passes a macro:

| Macro | |
|---|---|
| `DEBUG` | the line of the frame shown also has the frames shown (S) and the screen's frames dropped (F) |
| `SHOWN=n` | the film stops after its n-th frame shown and holds until Esc |
| `REEL=n` | the frames wanted (64); fewer if the memory has no room |

In the emulator: `python tools/emu.py tang20k --exec build/demos/reel/reel.px` (or
`primer20k`). On a board, from the microSD card or the flash as the games
([gemfall.md](gemfall.md) §1), and `RUN "SD:REEL"`.

On the Tang Nano 20K (2026-12-12, from the card) the film plays and both checks are OK,
with the film from `2C0000` to `3EBFFF`: run from the BASIC, it lies below 4 MB. The first
time, the picture was rubbish and the DMA FAILED: the BASIC leaves the GPU's CLIP on its
drawing page (320 × 240), and Reel drew its second page and its DMA's check past it without
setting its own; the emulator's `--exec`, with no BASIC, left CLIP as INIT does, the whole
VRAM. Reel now sets CLIP to the whole VRAM first, as Stardrift does, and its test runs it from
the BASIC too.

On the Tang Primer 20K (2026-12-12) the film plays and MEMORY is OK, but the DMA FAILS most
times: the DDR3's read capture, now and then, takes a burst one beat pair off (a 16-byte
burst's words come in shifted by one, mostly in the second of two bursts read back to back,
as the GPU's DMA and the video read them; the CPU's cache, one burst at a time, is not hit).
The Tang Primer 20K is parked with it ([primer20k.md](primer20k.md)).

## 2. How it works

**The room.** The free blocks of 512 bytes under `rd_top` (libsys's `xm_free`, counted from
frame 7, [libsys.md](libsys.md)): the film goes at their top, from an 8 KB frame, with one more
frame's room after it for the DMA's check. With `--exec` (no BASIC under it) that is the top
of the 6 MB of RAM: the film lies from `4CE000` to `5F9FFF`, past 4 MB, where the frame
numbers need MAPX5 as well as KISAR5. Run from the BASIC it lies under the program's own
frames.

**The mapping.** Page 5 (`120000`–`137777`) is the window: to write a run of bytes at a
physical address the program puts the 8 KB frame it falls in on page 5 (KISAR5 the frame's
bits 15–7, MAPX5 its bits from 22 up), writes up to the frame's end, and goes on with the
next; then it puts page 5 back on its own frame. So the program, its data and its stack must
lie under `120000` (it takes about 20 KB), and so must anything an interrupt touches.

**The film.** A pattern of 64 × 64 (rings in a lattice of squares, 64 colours) turned and
zoomed (a rotozoom): frame f turned f/64 of a turn, the zoom going in and out twice in the
reel, so that it loops. Each row is made in a buffer, added to the frame's sum and written
through the window; as each frame is done the GPU shows it (DMAIN) and the strip lights its
slot. The film's 64 colours go round in the palette while it plays.

**The checks.**
- *The memory*: every frame's sum read back through the window, after all of them are
  written: frames that overlapped (a frame number with bits lost, MAPX5 not set) would have
  changed the earlier ones. And words of each frame, every 4002 bytes, read through libsys's
  banks (`xm_bank`, `xm_deek`: its own way of mapping) against the same bytes by the window.
- *The DMA*: a frame of each quarter to the VRAM (DMAIN) and back to the spare room (DMAOUT),
  its sum read through the window. The GPU's DMA uses physical addresses and goes through the
  cache ([gpu.md](gpu.md) §6), so this also checks that the CPU's writes through the window
  reached it.

Either shows `OK` or `FAILED`. With MAPX5 left at 0 both fail.

**The film played.** Two pages in the VRAM, at (0, 0) and (320, 0). Every second screen frame
(30 a second) the next film frame goes by one DMAIN to the page not shown, the strip is drawn
on it, and a SHOW makes it the one shown from the next retrace: the CPU only tells the GPU
where the frame is.

## 3. The test

Test `reel` ([sim/reel_check.py](../sim/reel_check.py)): built with `DEBUG` and `SHOWN=240`,
on the emulator's Tang Nano 20K and Tang Primer 20K at 30 s: 64 frames made, past 4 MB, the
memory and the DMA OK, 240 frames shown, the film in the picture in many colours, and the
same screen and picture on both boards; and run from the BASIC of the Tang Nano 20K
(`RUN "SD:REEL"`, the film below 4 MB, CLIP as the BASIC leaves it): both checks OK.

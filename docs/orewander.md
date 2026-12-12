# uPDP-11 — Orewander, a rover on a world in the extra memory

*[Español](es/orewander.md)*

*A game in C for the boards with a GPU (the Tang Nano 20K and the Tang Primer 20K):
[sw/games/orewander](../sw/games/orewander). Its world's map, 512 KB, lives in the extra
memory, reached by the CPU through the mapping registers ([soc.md](soc.md) §4.2) and by the
GPU through its DMA ([gpu.md](gpu.md) §6), which draws it with TILEMAP. It shares the base of
[Gemfall](gemfall.md) (the frame, the text, the square-wave voice) and the GPU's commands of
[Stardrift](stardrift.md).*

A rover lands in the middle of a world of 512 × 512 tiles of sand, dunes and fields of rock,
and drives after the ore that lies about, on the fuel it finds in cans: each tile driven
burns a unit, each can gives less than the one before. Out of fuel, the game ends and the
rover lands on a new world. The program plays it by itself: from the title, where the camera
wanders over the world, to a game, to its end and to the title again. Esc goes back to the
BASIC.

## 1. Building and running

```
python sw/games/orewander/build.py
```

builds `build/games/orewander/orewander.px` (20 KB): the tiles, the rover and the sounds into C
tables (`tools/pixart.py`), then the program with cc11, with the Tang Nano 20K's libraries and
`--needs gpu`. `-D` passes a macro:

| Macro | |
|---|---|
| `DEBUG` | the bottom line shows the games, the ore and cans of the game, the tiles driven and the frames dropped |
| `FRAMES=n` | the game stops at frame n and holds its screen until Esc |
| `FUEL=n` | the fuel at the start (400) |
| `REFILL=n` | a can's fuel (100), 4 less for each can before it, down to a third |
| `LAPSE=n` | the autopilot lapses (cans + 2) times in n tiles (600) |

In the emulator: `python tools/emu.py tang20k --exec build/games/orewander/orewander.px` (or
`primer20k`). On a board, from the microSD card or the flash as the other games
([gemfall.md](gemfall.md) §1), and `RUN "SD:OREWANDER"`. Tried so on the Tang Nano 20K and the Tang
Primer 20K (2026-12-12): the picture and the sound through HDMI as on the emulator.

## 2. The game

- **The title** (8 s): the camera drifts over the world; the name, where the map is in the
  physical memory, ore and fuel, the high score while the program runs; a tune.
- **A game**: on row 0 the score, the ore, the fuel (red under 40) and where the rover is. The
  rover moves a tile in 8 frames and leaves its tracks on the sand. Ore is worth 25 points; a
  can, 5 and its fuel. Out of fuel, OUT OF FUEL for 5 s; then a new world is made (a second or
  two) and the title comes back.

## 3. How it is made

| File | |
|---|---|
| `orewander.c` | the main loop, the scoreboard, the title, the rover's moves, the frame drawn |
| `world.c` | the world in the extra memory: where it goes, its making, an entry read and written through page 5, the view drawn by DMA and TILEMAP |
| `pilot.c` | the autopilot |
| `art.txt` | the tiles (sand, dunes, rock, ore, fuel, tracks, the edge), the rover each way, the sounds |

**The world.** 512 × 512 entries of 16 bits (the tile's number, as TILEMAP takes them), row
after row: 512 KB, 64 frames of 8 KB. It goes at the top of the free memory above the RAM disk
(as [Reel](reel.md)): with `--exec` from `57E000`, past 4 MB. The program reaches an entry by
putting the 8 KB frame it falls in on page 5 (KISAR5 the frame's bits 15–7, MAPX5 its bits from
22 up), and puts page 5 back at once; a run in a row never crosses a frame (rows of 1 KB). So
the program and its data must lie under `120000`: it checks it (it takes about 33 KB). It is
made from a seed: a lattice of random values every 16 tiles, eased between them, makes fields
of rock where it is high and dunes below that; ore lies on the sand (1 tile in 70) and more often
on the dunes (1 in 14), cans on the sand (1 in 260); an edge of rock all round, the landing
clear, and every 32nd row and column without rock (old roads), so that no field of rock shuts
the rover in.

**The view.** Each frame, on the page not shown (two pages at (0, 0) and (320, 0) of the VRAM):
the 30 rows of 41 entries in view go by 30 DMAIN commands from their physical addresses to a
small map in the VRAM (`1024, 600`), and one TILEMAP draws it with the fine scroll of the
camera; then the rover (a BLIT with transparency), SHOW, WAITVBL and a FENCE, as in Stardrift.
The CPU never copies the world: it only says where its rows are. What the CPU changes in the
map (the tracks, the ore and cans taken) shows from the next frame, through the cache, which
the DMA goes through.

**The autopilot.** On each tile it reads the 40 × 40 tiles around the rover from the extra
memory, a row at a time, and searches them breadth first from the rover: the nearest ore and
the nearest can, and their distances. It goes for the can when the fuel left is not much more
than the way to it (14 to spare), else for the nearest ore; with neither in sight, on the way it
goes. Now and then it lapses, more as the game goes on: for 4 to 11 tiles it drives without
looking. Its games end because the cans give less and less, and those nearby have been taken.

**The sound.** The voice of [gemfall.md](gemfall.md) §3: a chirp for ore, an arpeggio for a
can, a low beep under 40 of fuel, a bump against a rock, a fall when the fuel runs out, the tune
of the title.

## 4. The test

Test `orewander` ([sim/orewander_check.py](../sim/orewander_check.py)), on the emulator:
- the title on the Tang Nano 20K: its texts, the map past 4 MB, the world's sand, rock and ore
  in the picture;
- the game built with `DEBUG` and held at its frame 1800, on the Tang Nano 20K and the Tang
  Primer 20K: the same screen and picture on both (but the frames dropped), ore picked up,
  tiles driven, the sand, the tracks and the rover in the picture; the sound of the tune and of
  the game;
- with `FUEL=60` and `REFILL=24`, on the Tang Nano 20K: games played to their end in 100 s, and
  new worlds made.

# uPDP-11 — Stardrift, a side-scrolling shooter

*[Español](es/stardrift.md)*

*A game in C for the Tang Nano 20K: [sw/games/stardrift](../sw/games/stardrift). A real
program for cc11 and picolibc ([cc11.md](cc11.md)), the 2D GPU ([gpu.md](gpu.md)) and the
sound by samples ([audio.md](audio.md)).*

A ship flies through an endless cave over two layers of stars, against waves of enemies
that come faster each round. The program plays it by itself: a demonstration that goes round
from the title to a game played by its autopilot, to the game's end and to the title again.
Esc goes back to the BASIC.

It needs the GPU and the audio device (`--needs gpu,audio`): the loader refuses it on the
Xyloni and the Tang Nano 9K.

## 1. Building and running

```
python sw/games/stardrift/build.py
```

builds `build/games/stardrift/stardrift.px` (47.8 KB): first the art (§4) into C tables, then
the program with cc11. `-o FILE.px` names another executable; `-D` passes a macro:

| Macro | |
|---|---|
| `DEBUG` | the line above the bottom shows the games played, the deaths by cause (rock, enemy, bullet), the level and the frames dropped |
| `FRAMES=n` | the game ends after n frames |
| `LIVES=n` | ships a game (3) |
| `LAPSE=n` | the autopilot lapses (level + 2) times in n frames (2048) |

In the emulator: `python tools/emu.py tang20k --exec build/games/stardrift/stardrift.px`, or
the desktop application's *File > Run executable…* On the board, put it on the flash and run
it from the BASIC ([loader.md](loader.md)):

```
python tools/flash.py --board tang20k -p PORT basic put build/games/stardrift/stardrift.px STARDRIFT
RUN "STARDRIFT"
```

Tried so on the board: 60 frames a second, the picture and the sound through HDMI. It was
the first program to write VRAM rows 2048 wide (its samples), and it found the blitter
taking none of their words (fixed: [gpu.md](gpu.md)'s widths up to 2048 hold now).

## 2. The game

- **The title** (7 s): the logo, the high score, the cave scrolling behind.
- **A game**: the scoreboard on the top row (the score, the high score, the ships left) and
  DEMO blinking at the bottom. The ship has 3 lives: one goes when it touches the rock, an
  enemy or a bullet; it explodes, comes back 1.5 s later in the middle of the cave and
  blinks for 2 s, with nothing hurting it.
- **The end** (5 s): GAME OVER and a jingle; the high score kept until the program ends.

| Enemy | Moves | Hits | Points |
|---|---|---|---|
| dart | straight on, fast, in lines | 1 | 100 |
| waver | up and down along a sine; it fires from level 1 | 1 | 150 |
| swooper | turns towards the ship | 2 | 200 |
| turret | on a flat stretch of the ground or the ceiling, with the rock; it fires at the ship | 3 | 250 |

They come in waves from a script of eight that goes round; each round is a level: darts and
swoopers faster, turrets firing more often.

## 3. How it is made

| File | |
|---|---|
| `stardrift.c` | the main loop, the stars, the title, the scoreboard, the demonstration's states |
| `terrain.c` | the cave: its columns, the map in the VRAM, where the rock is |
| `player.c` | the ship and its shots |
| `enemy.c` | the enemies, their bullets, the explosions, the waves, what hits what |
| `pilot.c` | the autopilot |
| `sfx.c` | the effects and the tune |
| `gpu.c`, `gpu.h` | the GPU's commands, written straight to its queue; the text layer |
| `art.txt` | the pictures and the sounds (§4) |

**The VRAM** (2048 × 1024): pages 0 and 1 at (0, 0) and (0, 240); the far stars at (320, 0),
640 × 240, the same 320 columns twice; the sheet of tiles and sprites at (1024, 0); the
cave's map at (1280, 0); the samples in rows 960–1023.

**A frame.** The logic first (stars, cave, autopilot, ship, enemies, collisions); then,
once the GPU has reached the last frame's FENCE, the drawing on the page not shown: a BLIT
of 320 columns of the far stars (which is also the clearing), the near stars point by point,
the cave in two TILEMAPs, the enemies, the explosions, the bullets and the ship by BLITs with
colour 0 transparent; and SHOW, WAITVBL and a FENCE with the frame's number. The queue holds
the next frame's drawing until the old page is off the screen. 60 frames a second, none
dropped. The scoreboard and the titles are the text layer, over the picture (its background
colour 0 transparent).

**The cave.** Each column of 8 pixels has a ceiling and a ground 1 to 7 tiles high, a random
walk made as the column comes in; a column higher than a neighbour gets a slope or a peak
(the same tiles flipped, for the ceiling and for a slope down). The map holds 64 columns
twice over (column c at c and at c + 64), so that the 41 on the screen are side by side in it
from any column of the ring; 44 are kept ahead of the left edge, so that a turret finds its
flat place before it comes in.

**The autopilot.** Each frame it tries the nine moves (each way, or still), following the
ship and the bullets and enemies near it for 24 frames (the waver along its sine, the
swooper towards the ship): it takes the move that keeps the ship whole the longest, and
among those, the one nearest to where it wants to be (in line with the nearest enemy, not
too near the rock). It fires when an enemy is in line. A pilot by rules came first and died 4
or 5 times a minute (cornered at the left edge, swinging between dodging and aiming); this
one does not die by itself, so it lapses now and then (keeps its last move without looking
for 16 to 40 frames), more often as the levels go up: a game lasts about 4 minutes.

**The sound.** Six effects by samples, each on a voice of its own (the explosions take turns
on three), through the audio device's registers, the volume split between left and right
by where it happens; the tune on the square wave, MML through libsys's `snd_play`, quieter
than the effects.

## 4. The art: tools/pixart.py

[tools/pixart.py](../tools/pixart.py) turns pixel art and sounds written as text into C
tables for the GPU and the sound by samples; its description is at its top. In short:

```
colour R 5c3a78           ; a character and its colour (and a name: COL_NAME)
tile ROCK                 ; 8 x 8: as TILEMAP wants them
RrRRRmRR
...
sprite SHIP               ; any size, up to a blank line
.......cc...............
...
sound LASER 11025 0.10    ; rate, seconds; then how it is made
wave square
freq 1600 420
```

It gives `art.c` and `art.h`: the palette (5-5-5), a sheet 256 pixels wide (the tiles 32 to a
row, the sprites packed in rows), the samples, all as words for the GPU's WRITE; and each
tile's number, each sprite's place in the VRAM and each sound's number. `--png` draws the
sheet and `--wav` writes the sounds, to look at and listen to them on the PC.

## 5. The test

Test `stardrift` ([sim/stardrift_check.py](../sim/stardrift_check.py)), on the emulator's
Tang Nano 20K, the game built with `DEBUG`: the title (its texts; the logo's colours where it
is drawn), a game at 40 s (the scoreboard with points and ships, no frame dropped, the ship,
the rock and the stars in the picture, the effects on both sides of the sound), and with one
ship and a careless pilot, a game played to its end. Without the sheet, without the effects
or without the game's end, it fails.

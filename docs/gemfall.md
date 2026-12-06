# uPDP-11 — Gemfall, a cave of falling rocks

*[Español](es/gemfall.md)*

*A game in C for every board: [sw/games/gemfall](../sw/games/gemfall). It uses only what the
Xyloni, the Tang Nano 9K and the Tang Nano 20K all have, at the same addresses: the text
screen with its user-defined characters ([soc.md](soc.md) §8.6) and the square-wave voice
(§8.8). One executable runs on all three.*

A miner digs through caves for gems. Rocks and gems fall when nothing holds them, roll
off one another, and crush whatever they fall on. Enemies follow the walls. Once enough
gems are collected the exit opens. The program plays the game by itself: a demonstration
that goes from the title to a game played by its autopilot, to the game's end and to the
title again. Esc goes back to the BASIC.

## 1. Building and running

```
python sw/games/gemfall/build.py
```

builds `build/games/gemfall/gemfall.px` (19 KB): first the characters and the sounds
(§4) into C tables, then the program with cc11, built with the Xyloni's libraries and no
`--needs`, so the loader takes it on every board. `-o FILE.px` names another executable;
`-D` passes a macro:

| Macro | |
|---|---|
| `DEBUG` | the bottom line shows the games played, the deaths by cause (rock, enemy, time), the cave, the turns and the frames dropped |
| `FRAMES=n` | the game stops at frame n and holds its screen until Esc |
| `LIVES=n` | lives per game (3) |
| `LAPSE=n` | the autopilot lapses (level + 2) times in n turns (1024) |

In the emulator: `python tools/emu.py tang9k --exec build/games/gemfall/gemfall.px` (or
`xyloni`, `tang20k`), or *File > Run executable…* in the desktop application. On a board,
put it on the microSD card without taking the card out: type `SERVE` in the BASIC
([basic.md](basic.md) §7), then on the PC

```
python tools/sdcard.py serial:PORT put build/games/gemfall/gemfall.px GEMFALL
python tools/sdcard.py serial:PORT quit
```

and `RUN "SD:GEMFALL"` ([loader.md](loader.md)). It can also go on the flash:
`python tools/flash.py --board BOARD -p PORT basic put build/games/gemfall/gemfall.px GEMFALL`,
then `RUN "GEMFALL"`.

Tried so on the Tang Nano 9K, through the card and SERVE, and on the 20K from its flash (it has
no card): the picture and the sound through
HDMI as on the emulator.

## 2. The game

- **The title** (7 s): GEMFALL in letters of gems, what is what, the high score, and a tune.
- **A game**: the scoreboard on the top row (the gems still needed, the cave, the score,
  the time, the lives) and DEMO blinking at the bottom. Three lives: a life goes when
  something falls on the miner, when he touches an enemy, or when the time runs out; the
  cave then starts again. Through the exit, the time left goes to the score and the next
  cave begins.
- **The end** (5 s): GAME OVER and a jingle; the high score is kept until the program ends.

| Cell | |
|---|---|
| dirt | the miner digs it; it holds up what is on it |
| rock | falls, rolls off rocks, gems and walls; pushed sideways into an empty cell (after two turns of trying) |
| gem | falls and rolls like a rock; 10 points, 20 once there are enough |
| wall, steel | do not move; rocks roll off a wall; nothing breaks the steel |
| beetle | keeps the wall on its left (turns left when it can, else goes on, else turns right) |
| wisp | keeps the wall on its right; it explodes into gems |
| exit | in the right wall: steel until it opens |

An enemy beside the miner explodes, and he with it; a rock or a gem falling on an enemy
kills it the same way. An explosion takes the 3 × 3 cells round it, except steel, and
burns out in three turns. Each cave is made from its number (the same number, the same
cave): more rocks and enemies, more gems needed, less time as they go.

## 3. How it is made

| File | |
|---|---|
| `gemfall.c` | the main loop, the scoreboard, the title, the states of the demonstration, the sound of each turn |
| `cave.c` | a cave from its number; its cells on the screen |
| `physics.c` | the cave's turn: rocks and gems, the enemies, the explosions |
| `miner.c` | the miner: digging, gems, pushing, the exit |
| `pilot.c` | the autopilot |
| `art.txt` | the characters and the sounds (§4) |
| `sw/games/common/textgame.c` | what the text-screen games share: the characters, the frame, text and numbers, the random numbers, the sound driver; `gamebuild.py` builds them |

**The screen.** The cave is 40 × 28 cells on rows 1–28 of the text screen; row 0 is the
scoreboard and row 29 the bottom line. Each kind of cell is a user-defined character (22 of
the 64, codes `C0`–`D5`) with its ink and paper. Each turn only the cells that changed are
written. The gems shine by having their character's rows rewritten every 8 frames: every
gem on the screen changes at once.

**The turns.** The cave moves in turns of 7 frames (about 8.6 a second), scanned from the
top: a rock or a gem with an empty cell below falls; resting on a rock, a gem or a wall
with the side and the cell below it empty, it rolls; landing, it stops. A bit of each
cell keeps the parity of the turn it last moved in, so that a thing moved down or right is
not moved again in the same scan. The main loop runs an update for every frame that went
by, even one missed, so a slow frame does not lose a turn: the game is the same on every
board, however fast.

**The autopilot.** A breadth-first search back from every target (the gems, or the exit
once it is open) gives each cell its distance; enemies and the cells beside them are shut,
and with no target in reach the search goes again with the rocks as ways through (moving
into one pushes it). Each turn it tries the moves on the cave itself, best first: three
turns of the physics in a box round the miner (9 × 8 cells), then the box and the game's
counts put back. A move is safe if some second move, or staying, keeps him whole; it takes
the first safe one. It does not die by itself, so it lapses now and then (keeps its last
move without looking for 3 to 8 turns), more often as the caves go on: a game lasts about 3
minutes. Stuck with no progress for 40 turns, it wanders a while.

**The sound.** The voice plays two tracks, a tune and the effects: an effect covers the
tune, which goes on under it, and cuts short one of the same or lower priority. The physics
and the miner say what happened in each turn (a gem collected, a rock or a gem landing, an
explosion, the exit opening), and the loudest is played. The tune plays on the title and at
the game's end only: with one voice it would cover the effects.

**On the boards.** No frame is dropped on the Tang Nano 9K and 20K, except one or two while
a cave is made. On the Xyloni, with its serial RAM, a turn with the autopilot's trials now
and then takes more than a frame; the game catches up, and plays the same.

## 4. The characters and the sounds: tools/pixart.py

[tools/pixart.py](../tools/pixart.py) (see also [stardrift.md](stardrift.md) §4) takes two
more kinds of entry for the text screen and the square-wave voice:

```
char ROCK 7 0             ; a character: its ink and paper (0-15), then 8 rows
..####..
.##.###.
...

tone GEM                  ; a sound for the square-wave voice
note 1319 2 11            ;   Hz, frames, volume
note 1976 5 11

tone BOOM
noise 45 320 40 15 0      ;   a random frequency each frame, the volume from 15 to 0

tone TITLE
mml T150 O4 L8 V10 EBGB EBGB ...   ; PLAY's notes
```

The characters take the codes `C0`–`FF` in their order: `art_chars[]` as the screen takes
them, `CH_NAME` (the code) and `CELL_NAME` (the screen's word: the code with its colours).
The tones are steps of FRQ, volume and frames (`art_tones[]`, `TONE_NAME`), for
`tg_music` and `tg_sound` of the common base. The steps can also be `sweep F0 F1 FRAMES`
(a slide) and `rest FRAMES`.

## 5. The test

Test `gemfall` ([sim/gemfall_check.py](../sim/gemfall_check.py)), on the emulator:
- the title on the Tang Nano 9K: its texts and the logo's gems;
- the game built with `DEBUG` and held at its frame 1800 (30 s), on the Xyloni, the Tang
  Nano 9K and the Tang Nano 20K: the same screen and picture on the three (but the frames
  dropped), the
  scoreboard with points, rock, dirt and gems in the picture;
- the sound of that run on the 9K: loud in the title's tune and in the game's effects;
- with one life and a careless pilot, a game played to its end on the Tang Nano 20K.

Without the characters, without the sound, with a missed frame losing its turn (the screens
part between the boards) or without the game's end, it fails.

# uPDP-11 — Coil, a snake after its meals

*[Español](es/coil.md)*

*A game in C for the text screen: [sw/games/coil](../sw/games/coil). Its characters are
user-defined ([soc.md](soc.md) §8.6) and it shares the base of [Gemfall](gemfall.md) (the
frame, the text, the sound driver). One executable runs on the Tang Nano 9K and 20K and the
Tang Primer 20K.*

A snake goes round an arena after its meals. Each meal makes it three cells longer; ten
meals clear the level, and the next one has walls inside and a faster snake. A wall, or its
own body, kills it. The program plays it by itself: a demonstration that goes from the title
to a game, to GAME OVER and to the title again. Esc goes back to the BASIC.

## 1. Building and running

```
python sw/games/coil/build.py
```

builds `build/games/coil/coil.px` (15 KB): first the characters and sounds into C tables
([gemfall.md](gemfall.md) §4), then the program with cc11, with no `--needs`. `-o FILE.px`
names another executable; `-D` passes a macro:

| Macro | |
|---|---|
| `DEBUG` | the bottom line shows the games, the deaths, the level, the level's turns, the longest snake and the frames dropped |
| `FRAMES=n` | the game stops at frame n and holds its screen until Esc |
| `LIVES=n` | lives per game (3) |
| `LAPSE=n` | the autopilot lapses (level + 2) times in n turns (1024) |

In the emulator: `python tools/emu.py tang9k --exec build/games/coil/coil.px` (or `tang20k`,
`primer20k`), or *File > Run executable…* in the desktop application. On a board, as the other
games ([gemfall.md](gemfall.md) §1): on the microSD card through SERVE and `RUN "SD:COIL"`.
Tried so on the Tang Nano 9K and the Tang Primer 20K (2026-12-12): the picture and the sound
through HDMI as on the emulator.

## 2. The game

- **The title** (7 s): COIL in letters of snake, the meal and the wall, the high score while
  the program runs; a tune.
- **A game**: on row 0 the score, the level, the meals of the level and the lives. The snake
  moves a cell a turn: 6 frames a turn on the first two levels, one less every two levels,
  down to 3. A meal is worth 10 points a level and a bonus of up to 40 that falls by one each
  turn it waits. Ten meals clear the level: the snake goes in, 5 points a cell, and the next
  level begins with it short again. Six arenas (an open one, bars, posts, a cross, corners,
  a box), round again faster.
- **The end** (5 s): GAME OVER and a falling phrase; then the title.

## 3. How it is made

| File | |
|---|---|
| `coil.c` | the main loop, the scoreboard, the title, levels and lives, the sound of each moment |
| `arena.c` | the arena: its walls by level, the snake as a ring of cells, its move, the meals; the drawing |
| `pilot.c` | the autopilot |
| `art.txt` | the characters (the wall, the body in two patterns, the head each way, the dead head, the meal) and the sounds |

**The arena.** 40 × 28 cells on the screen's rows 1–28, its edge a wall; each cell's kind
(empty, wall, body, meal) in a byte. The snake is a ring of 1024 cell indexes, the tail
first. A move writes only the cells that change: the new head, the old head now body, the
tail left behind. The body is drawn in stripes two cells wide by each cell's place in the
ring, so the stripes travel with the snake.

**The autopilot.** The body moves on as the snake goes: the body cell k moves from the tail
is free after k + 1 moves (more while the snake grows). The pilot's breadth-first search
from the head knows it: a body cell can be entered if it will be free by the time the head
gets there. Each turn it takes the shortest way to the meal if the room left after its first
move (the cells the same search reaches from there) holds the snake grown, with some to
spare; else the move with the most room, which makes it follow its own tail until the meal
is safe to take; and long without a meal (400 turns), the meal's way whatever the room. On
its own it does not die (tried for 400 s, 26 levels); what ends its games are its lapses:
now and then it keeps its way for 2 to 5 turns without looking.

**The sound.** The voice of [gemfall.md](gemfall.md) §3: a rising chirp for a meal, noise for
a crash, a phrase for a level begun and one for a level cleared, a tick for each cell counted,
the tune of the title.

## 4. The test

Test `coil` ([sim/coil_check.py](../sim/coil_check.py)), on the emulator:
- the title on the Tang Nano 9K: its texts and the logo;
- the game built with `DEBUG` and held at its frame 1800, on the Tang Nano 9K and 20K and the
  Tang Primer 20K: the same screen and the same picture on the three (but the frames
  dropped), points on the scoreboard, the snake longer than at its start, the walls, the snake
  and the meal in the picture; the sound of that run on the 9K, loud in the tune and in the
  effects;
- with `LIVES=1` and `LAPSE=48`, on the Tang Nano 20K: a game played to its end in 90 s.

Test `games_opt` ([cc11.md](cc11.md) §8) builds it too with `-O0`, `-O` and `-Os`: the same
screens.

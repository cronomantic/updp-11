# uPDP-11 — Rebound, a wall of bricks in sextants

*[Español](es/rebound.md)*

*A game in C for the text screen: [sw/games/rebound](../sw/games/rebound). It draws with the
ROM's 2 × 3 sextants ([soc.md](soc.md) §8.6), as [Salvo](salvo.md), and shares the base of
[Gemfall](gemfall.md). One executable runs on the Tang Nano 9K and 20K and the Tang Primer
20K.*

A bat at the bottom of the field sends a ball against a wall of bricks: each brick the ball
touches breaks, a hard one after two hits. A ball that gets past the bat is lost; a wall
broken down gives way to the next, with the ball faster. The program plays it by itself:
from the title to a game, to GAME OVER and to the title again. Esc goes back to the BASIC.

## 1. Building and running

```
python sw/games/rebound/build.py
```

builds `build/games/rebound/rebound.px` (16 KB), with no `--needs`. `-D` passes a macro:

| Macro | |
|---|---|
| `DEBUG` | the bottom line shows the games, the wall, the balls lost, the bricks broken and the frames dropped |
| `FRAMES=n` | the game stops at frame n and holds its screen until Esc |
| `BALLS=n` | balls per game (3) |
| `LAPSE=n` | each second the bat looks away with a chance of (level + 2) in n (128) |

In the emulator: `python tools/emu.py tang9k --exec build/games/rebound/rebound.px`; on a
board, `RUN "SD:REBOUND"` as the other games. Tried so on the Tang Nano 9K and the Tang Primer 20K
(2026-12-12): the picture and the sound through HDMI as on the emulator.

## 2. The game

- **The title** (7 s): REBOUND in letters of bricks, the high score; a tune.
- **A game**: on row 0 the score, the wall, the bricks left and the balls. The ball waits a
  second on the bat, then goes up to one side. A brick is worth 15 points in the lowest row and 5
  more for each row above it; a hard one (grey) takes two hits (5 points for the first). The
  bat sends the ball by where it hits it: from the middle steep, from the edges flat. A wall
  broken down gives 50 points for each ball left; four walls (a block, a lattice under a hard
  row, a diamond, towers), round again with the ball faster (by 24/256 each, up to 1.75
  times).
- **The end** (5 s): GAME OVER; then the title.

## 3. How it is made

| File | |
|---|---|
| `rebound.c` | the main loop, the scoreboard, the title, serves, walls and balls, the sound |
| `field.c` | the field in sextants: the bricks, the bat, the ball; its flight and bounces |
| `pilot.c` | the autopilot |
| `art.txt` | the sounds |

**The field.** The screen's rows 1–28 in sextants: 80 × 84 dots. Row 0 and columns 0 and 39
are the wall. A brick is two cells of a row, drawn as the sextants of their top two rows of
dots, the right one without its right column: a dot's gap at the right and the foot of each.
A cell is drawn from what is in it (the wall, a brick, or the dots of the ball and the bat,
in the bat's colour if it is there); only the cells the ball left and entered, and the bat's
row when it moves, are written.

**The ball.** In 1/256 of a dot. Each frame it moves in steps of at most a dot, first across,
then up or down: a step into a wall or a brick turns that half of its speed round (and breaks
the brick). Off the bat its speed comes from a table by the dot it hit, ten of them; the
vertical speed is 1.5 times the horizontal one for the same angle, as a sextant's dot is 1.5
times as wide as high.

**The autopilot.** With the ball coming down, it works out where the ball will reach the
bat's row, bouncing off the side walls (the bricks are above), and puts the bat there; not
with its middle but with the part that sends the ball towards the column with the most
bricks. It moves at most 1.6 dots a frame and misjudges by up to a dot, a new error each time
the ball comes off it. Each second, with a chance of (level + 2) in `LAPSE`, it looks away for
a third of a second to a second: that is what loses balls (one in 400 s at the start).

## 4. The test

Test `rebound` ([sim/rebound_check.py](../sim/rebound_check.py)), on the emulator:
- the title on the Tang Nano 9K: its texts and the logo's bricks;
- the game built with `DEBUG` and held at its frame 1800, on the Tang Nano 9K and 20K and the
  Tang Primer 20K: the same screen and picture on the three (but the frames dropped), bricks
  broken and points, the bricks, the wall and the bat in the picture; the sound on the 9K;
- with `BALLS=1` and `LAPSE=8`, on the Tang Nano 20K: a game played to its end in 100 s.

`games_opt` builds it with `-O0`, `-O` and `-Os` too.

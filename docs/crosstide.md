# uPDP-11 — Crosstide, across the road and the river

*[Español](es/crosstide.md)*

*A game in C for every board: [sw/games/crosstide](../sw/games/crosstide). Like
[Gemfall](gemfall.md), it uses only what the Xyloni, the Tang Nano 9K and the Tang Nano 20K
all have: the text screen with its user-defined characters ([soc.md](soc.md) §8.6) and the
square-wave voice (§8.8). One executable runs on all three.*

A hiker crosses a road, where cars and lorries go by, and a river, where it rides on logs
and turtles, to five bays at the top. The lanes move dot by dot, built of characters
redefined as they go. The program plays the game by itself: a demonstration that goes from
the title to a game played by its autopilot, to the game's end and to the title again. Esc
goes back to the BASIC.

## 1. Building and running

```
python sw/games/crosstide/build.py
```

builds `build/games/crosstide/crosstide.px` (21 KB): first the art and the sounds into C
tables ([gemfall.md](gemfall.md) §4; and `bits`, §4 below), then the program with cc11, with
the Xyloni's libraries and no `--needs`. `-o FILE.px` names another executable; `-D` passes a
macro:

| Macro | |
|---|---|
| `DEBUG` | the bottom line shows the games played, the deaths by cause (road, water, edge, hedge, time), the level and the frames dropped |
| `FRAMES=n` | the game stops at frame n and holds its screen until Esc |
| `LIVES=n` | hikers per game (3) |
| `LAPSE=n` | each second the autopilot lapses with a chance of (level + 2) in n (128) |

In the emulator: `python tools/emu.py tang9k --exec build/games/crosstide/crosstide.px` (or
`xyloni`, `tang20k`), or *File > Run executable…* in the desktop application. On a board,
on the microSD card through SERVE as Gemfall ([gemfall.md](gemfall.md) §1):

```
python tools/sdcard.py serial:PORT put build/games/crosstide/crosstide.px CROSSTIDE
python tools/sdcard.py serial:PORT quit
```

and `RUN "SD:CROSSTIDE"`. Tried so on the Tang Nano 9K, and on the 20K from its flash (`flash.py basic put`: it has
no card): the picture and the sound through HDMI
as on the emulator.

## 2. The game

- **The title** (7 s): the lanes going by, CROSSTIDE in blocks on the grass, the high score
  and a tune.
- **A game**: the scoreboard on the top row (the score, the level, the hikers left), the time
  bar under it (30 s a crossing), DEMO blinking on the grass. The hiker hops a lane up or
  down, or a cell sideways, eight frames apart. Three hikers: one goes when a car or a lorry
  runs it over, when it falls in the water (or its turtles go under), when the current
  carries it off the screen, when it lands on the hedge or in a full bay, or when the time
  runs out. 10 points for each new lane of a crossing, 50 and the seconds left for each bay,
  1000 for the fifth; then the next level, its lanes faster.
- **The end** (5 s): GAME OVER on the bank and a jingle; the high score is kept until the
  program ends.

| Lane | Things | Way |
|---|---|---|
| river 1 (top) | long logs | right |
| river 2 | turtles that go under now and then | left |
| river 3 | short logs | right |
| river 4 | turtles | left |
| road 1 | lorries | left |
| road 2–4 | three kinds of car, faster down the road | right, left, right |

## 3. How it is made

| File | |
|---|---|
| `crosstide.c` | the main loop, the scoreboard, the title, the states of the demonstration, the sound of each frame |
| `lanes.c` | the lanes: their levels, their characters, where they are at any frame, what is at a dot |
| `hiker.c` | the hiker: its hops, riding, its deaths, the bays; its drawing |
| `pilot.c` | the autopilot |
| `art.txt` | the scenery's characters, the lanes' things and the hiker as bitmaps, the sounds |

**The screen.** Row 0 is the scoreboard and row 1 the time bar; then the hedge with five
bays (rows 2–3), four lanes of river two rows each (4–11), the bank (12–13), four lanes of
road (14–21), the pavement (22–23) and the grass.

**The lanes.** Everything in a lane moves together, so a lane needs few characters: its
thing cut into cells at the dot it has reached in a cell (0–7), redefined when that changes;
its two rows are rewritten only when it moves a whole cell. A thing w bytes wide covers w +
1 cells when shifted, two rows: 2 (w + 1) characters. A log is longer, but the rows of its
middle are all ink or all paper, the same however shifted, and its ends differ from the
middle only in their outer dot: so it needs only three characters a row (its left end, its
middle, its right end) whatever its length. 50 characters for the eight lanes, 55 with the
scenery's, 4 more for the hiker. Where a lane is, is a sum of the level's frame (its start
and its speed, in 1/256 of a dot): the pilot can ask about any frame.

**The hiker.** It is drawn into four characters of its own (two columns, two rows): its
bitmap shifted to its dot, in yellow, on the paper of the cell under it (on the river, the
colour of what it rides: a cell has one ink). The cells it covers are put back before the
lanes are drawn, and taken again after. On the river it moves with what it rides, dot by dot.

**A frame.** The drawing comes first, early in the frame (the state of the last one), then
the work: the main loop runs an update for every frame that went by, even one missed, so
the game is the same on every board, however fast.

**The autopilot.** Each decision lays out where the lanes will be for the next 28 frames
(sums of their speeds), then tries the moves in the order it likes best: a move is safe if,
after its hop (nine frames: the hop and the wait), some two more hops keep the hiker whole
frame by frame (no car on it, something under it on the river, not off the edge), and on
the river the last leaves it 24 dots from the edges (the current is faster than its hops
sideways). The order uses the current: it aims at the nearest empty bay, and when it is far
from it, it prefers the lane that carries it there: up if the lane above does, else riding
its own, else sideways or down to a lane that does; in the top lane it hops up only in
line with the bay. It does not die by itself (level 7 in three minutes, one hiker lost), so
it lapses: each second, a chance of hopping up without looking, more often on higher levels.
A game lasts about 3 minutes.

**The sound.** The voice of [gemfall.md](gemfall.md) §3: a blip for a hop, noise for being
run over, a falling sweep for the water, an arpeggio for a bay, a fanfare for the fifth,
ticks in the last five seconds; a tune in G major on the title and a jingle at the end.

**On the boards.** No frame is dropped on the Tang Nano 9K and 20K; on the Xyloni, about
ten a minute, which the game catches up.

## 4. Bitmaps: tools/pixart.py

`bits NAME`, then rows of `#` and `.` up to a blank line, as wide as a multiple of 8: a
bitmap for the program to shift into characters itself. `art_bits[]` has each row's bytes in
turn (the leftmost dot in bit 7); `BITS_NAME` is the bitmap, `BITS_NAME_W` its bytes a row and
`BITS_NAME_H` its rows. Crosstide's things are 16 rows high, a lane's two rows of characters.

## 5. The test

Test `crosstide` ([sim/crosstide_check.py](../sim/crosstide_check.py)), on the emulator:
- the title on the Tang Nano 9K: its texts and the logo;
- the game built with `DEBUG` and held at its frame 1800, on the Xyloni, the Tang Nano 9K
  and the Tang Nano 20K: the same screen and the same picture on the three (but the frames
  dropped: the lanes are user-defined characters, which the text does not show), the
  scoreboard with points, logs, water and cars in the picture; the sound of that run on the
  9K, loud in the title's tune and in the effects;
- with almost no lapses, on the Tang Nano 20K: past the first level by frame 4200;
- with one hiker and a careless pilot, a game played to its end.

Without the lanes' characters, without the sound, with a pilot that hops up without
looking, or without the game's end, it fails. (A missed frame does not change the game here:
it counts its updates, not the board's frames.)

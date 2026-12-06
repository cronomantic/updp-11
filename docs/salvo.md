# uPDP-11 — Salvo, an artillery duel in sextants

*[Español](es/salvo.md)*

*A game in C for every board: [sw/games/salvo](../sw/games/salvo). It draws with the ROM's
2 × 3 sextants ([soc.md](soc.md) §8.6, codes `C0`–`FF`), so it has no user-defined
characters; it shares the base of [Gemfall](gemfall.md) (the frame, the text, the sound
driver). One executable runs on the Xyloni and the Tang Nano 9K and 20K.*

Two tanks shell each other over hills that the shells dig away. The ground falls where it
hangs, and a tank with nothing under it falls too. The program plays it by itself: a
demonstration that goes from the title to a match between its two gunners, to the winner
and to the title again. Esc goes back to the BASIC.

## 1. Building and running

```
python sw/games/salvo/build.py
```

builds `build/games/salvo/salvo.px` (22 KB): first the sounds into C tables
([gemfall.md](gemfall.md) §4), then the program with cc11, with the Xyloni's libraries and no
`--needs`. `-o FILE.px` names another executable; `-D` passes a macro:

| Macro | |
|---|---|
| `DEBUG` | the bottom line shows the matches, the rounds, the frames dropped, the shots, and the damage done by the enemy's shells, a tank's own, falls and wrecks |
| `FRAMES=n` | the game stops at frame n and holds its screen until Esc |
| `WINS=n` | rounds to win a match (3) |

In the emulator: `python tools/emu.py tang9k --exec build/games/salvo/salvo.px` (or `xyloni`,
`tang20k`), or *File > Run executable…* in the desktop application. On a board, on the
microSD card through SERVE as Gemfall ([gemfall.md](gemfall.md) §1):

```
python tools/sdcard.py serial:PORT put build/games/salvo/salvo.px SALVO
python tools/sdcard.py serial:PORT quit
```

and `RUN "SD:SALVO"`. Tried so on the Tang Nano 9K, and on the 20K from its flash (`flash.py basic put`: it has
no card): the picture and the sound through HDMI as on
the emulator.

## 2. The game

- **The title** (7 s): SALVO in letters of ground, which a shell from the left bites into;
  the matches each side has won while the program runs; a march.
- **A match**: on row 0 the scoreboard: each tank's health (green, yellow, red) and rounds
  won, the angle and power of the tank about to fire (in its colour), the wind in arrows.
  The tanks fire in turn. A blast takes up to 35 points from a tank near it (less with the
  distance) and 25 more for a direct hit; a fall takes 2 points a dot past the second. A
  tank at 0 goes up, in a bigger blast that may finish the other; the one left wins the
  round, and the first to three rounds the match. Each round on a new field; the wind
  changes each turn.
- **The end** (5 s): the winner and a fanfare; then the title.

## 3. How it is made

| File | |
|---|---|
| `salvo.c` | the main loop, the scoreboard, the title, the turns, rounds and matches, the sound of each moment |
| `field.c` | the field in sextants: the ground, what is drawn over it, the stars, the drawing |
| `terrain.c` | a field from a seed, with a flat place for each tank |
| `tanks.c` | the tanks: their barrels, their damage, their fall; the sines |
| `shell.c` | the shell's flight; the blast, its crater, its damage; the ground falling |
| `gunner.c` | the gunners |
| `art.txt` | the sounds |

**The field.** The screen's rows 1–28 in sextants: 80 × 84 dots (row 0 the scoreboard, row 29
the bottom line). The ground is kept as each cell's six dots, which is the sextant's code
(`C0` + the dots): drawing a cell is writing that code with its colours. A cell has one ink:
the ground's top cells (some sky in them, or above them) are green, the full ones under them
brown. A second layer of dots with an ink of its own, for the tanks, the shell and its trail
and the blasts, wins its cell's colour; it is drawn again each frame, and only the rows that
changed are written. A sextant's dot is 4 pixels wide and about 2.7 high, so a crater is 1.5
times as many dots high as wide, round on the screen.

**The terrain.** Heights every 8 columns from the seed, eased between them, and for each tank
a flat place three cells wide, its top on a cell's edge, so that the tank's cells hold no
ground.

**The shell.** In 1/256 of a dot: gravity, and the wind of the turn, every frame; it moves a
dot at most a step, so that it does not pass through a thin hill. After a blast the ground
that hangs falls a dot a frame, column by column, until it settles, and so do the tanks; a
fall's damage comes when the tank stands.

**The gunners.** As a person at the screen would aim: the first shot of a round at a lob angle
(45–60°), with a power worked out in the head by halving: the flight with the wind as the
gunner judges it, down to the enemy's height, not the hills between; then an error of its
skill. After each shot the aim point moves by where it fell against the enemy, and a shot
stopped by a hill on the way raises the angle. Red is careful (it corrects 7/8 of the miss,
sees 7/8 of the wind, errs 10 %), cyan hasty (4/8, 4/8, 18 %). A match lasts about three
minutes.

**The sound.** The voice of [gemfall.md](gemfall.md) §3: a thump for a shot, a whistle falling
while the shell flies (cut by the blast), noise for the blast and a longer, deeper one for a
tank, a ditty for a round, a fanfare for the match, a march on the title.

**16 bits.** An `int` is 16 bits on the PDP-11. The shell's speed, power × 768, went past
32767 from a power of 43: the shells flew at absurd speeds, and the gunners, correcting by
them, shelled their own feet. It is in `long` now; the test checks that the damage is the
enemy's.

## 4. The test

Test `salvo` ([sim/salvo_check.py](../sim/salvo_check.py)), on the emulator:
- the title on the Tang Nano 9K: its texts and the logo's ground;
- the game built with `DEBUG` and held at its frame 1800, on the Xyloni, the Tang Nano 9K
  and the Tang Nano 20K: the same screen and the same picture on the three (but the frames
  dropped), shots fired, the ground and both tanks in the picture; the sound of that run on
  the 9K, loud in the march and in the effects;
- with `WINS=1`, on the Tang Nano 20K: a match played to its end in 100 s, and the enemy's
  shells doing at least three times the damage of a tank's own.

Without the field drawn, without the sound, with power × 768 in 16 bits, or without a
match's end, it fails.

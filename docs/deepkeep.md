# uPDP-11 — Deepkeep, down a keep floor by floor

*[Español](es/deepkeep.md)*

*A game in C for every board: [sw/games/deepkeep](../sw/games/deepkeep). Like
[Gemfall](gemfall.md), it uses the text screen with its user-defined characters ([soc.md](soc.md)
§8.6) and the square-wave voice (§8.8), and the same base. One executable runs on the Xyloni
and the Tang Nano 9K and 20K.*

A hero goes down a keep, floor by floor: rooms and corridors in the dark, monsters that wake
when they see him, potions, gold, swords and armour. He has one life. The program plays it
by itself: a demonstration that goes from the title to a game played by its autopilot, to
the hero's end and to the title again. Esc goes back to the BASIC.

## 1. Building and running

```
python sw/games/deepkeep/build.py
```

builds `build/games/deepkeep/deepkeep.px` (23 KB): first the characters and the sounds into
C tables ([gemfall.md](gemfall.md) §4), then the program with cc11, with the Xyloni's
libraries and no `--needs`. `-o FILE.px` names another executable; `-D` passes a macro:

| Macro | |
|---|---|
| `DEBUG` | the row above the bottom sums the floors the games ended on, and shows the deepest reached and the games played; the bottom right, the frames dropped |
| `FRAMES=n` | the game stops at frame n and holds its screen until Esc |
| `START=n` | the floor a game begins on (1) |

In the emulator: `python tools/emu.py tang9k --exec build/games/deepkeep/deepkeep.px` (or
`xyloni`, `tang20k`), or *File > Run executable…* in the desktop application. On a board,
on the microSD card through SERVE as Gemfall ([gemfall.md](gemfall.md) §1):

```
python tools/sdcard.py serial:PORT put build/games/deepkeep/deepkeep.px DEEPKEEP
python tools/sdcard.py serial:PORT quit
```

and `RUN "SD:DEEPKEEP"`. Tried so on the Tang Nano 9K, and on the 20K from its flash (`flash.py basic put`: it has
no card): the picture and the sound through HDMI
as on the emulator.

## 2. The game

- **The title** (7 s): DEEPKEEP in wall between two torches, the monsters, the deepest floor
  and the best score while the program runs, a tune.
- **A game**: on row 0 the status: `FL01 HP012/012 L01 X000 A02 D01 !0 $0000` (the floor, the
  health and its most, the level, the experience, attack, defence, potions, gold); rows
  1–27 the floor; rows 28–29 the last two messages. A turn every 8 frames: the hero moves a
  cell, or strikes (walking into a monster), or drinks; then the monsters. He heals a point
  every 12 turns. The stairs take him down.
- **The end**: when he falls, a box over the map: the floor, what killed him and the score
  (the gold, 100 a floor, the experience); after 5 s the title.

| Monster | Health | Attack | Defence | Experience | From floor | |
|---|---|---|---|---|---|---|
| rat | 3 | 1 | 0 | 1 | 1 | |
| bat | 4 | 2 | 0 | 2 | 1 | flies half at random |
| goblin | 7 | 3 | 1 | 4 | 2 | |
| skeleton | 12 | 4 | 2 | 7 | 4 | |
| slime | 16 | 6 | 1 | 9 | 5 | moves every other turn |
| ogre | 26 | 8 | 3 | 15 | 7 | |

They grow with the depth: a sixth more health a floor, their attack every fourth, their
defence every fourth. 3 and the depth of them a floor (14 at most), never in the first room;
they wake when the hero sees them and come for him. A blow: the attack and a little luck less
the defence, one in five missing. Experience makes levels (10, 40, 90, 160…): 3 more health
and 1 more attack each, defence every third. Things, three to five a floor: potions (8 and 2
a floor of health), gold, swords and armour (+1), a scroll with the floor's map.

## 3. How it is made

| File | |
|---|---|
| `deepkeep.c` | the main loop, the status and messages, the title, the end, the states of the demonstration, the sound of each turn |
| `floor.c` | a floor from its depth; what the hero sees; the map drawn |
| `hero.c` | the hero: his moves, potions, the stairs |
| `monsters.c` | the monsters and things of a floor, the fights, experience and levels |
| `pilot.c` | the autopilot |
| `art.txt` | the characters and the sounds |

**A floor.** A 3 × 3 grid of sectors: a room in four in five (five at least), each joined
to the next in a snake through the sectors and two more, by corridors in L from middle to
middle, of the two Ls the one that crosses fewer walls (along a wall it would leave a row of
doors); a door where a corridor crosses a wall. The stairs go in the room furthest from the
start on foot. The depth and the game make the seed: each game its own floors.

**What the hero sees.** All of a room he is in, and the cells round him: those are lit, in
their colours, with the monsters and things on them; what he has seen is remembered in dark
grey, without them; the rest is black. Only the cells that change are drawn.

**The autopilot.** It knows only what the hero has seen. A monster beside him: he weighs the
fight (his blows to kill it against its blows to kill him, with the depth, the defences and
the misses); losing, he drinks a potion under half his health, or flees: to the stairs if he
knows their way and it does not take him nearer, else the step that takes him furthest;
cornered, or having fled ten turns from the same monster, he fights it out. Else: a potion
under a third of his health; with nothing awake in sight and under 7/10 of his health, he
rests; then to the nearest thing he sees, else exploring (breadth first over seen cells to
the nearest one with something unknown beside it), else the stairs; after 600 turns on a
floor, straight to the stairs. A way through a monster fights it. A game lasts about three
minutes and ends round floor 7 (the deepest of five games, 10).

**The sound.** The voice of [gemfall.md](gemfall.md) §3: blows, misses, wounds, a monster
dying, a thing, a potion, the stairs, a level, the hero's death; a tune in A minor on the
title.

## 4. The test

Test `deepkeep` ([sim/deepkeep_check.py](../sim/deepkeep_check.py)), on the emulator:
- the title on the Tang Nano 9K: its texts and the logo's wall;
- the game built with `DEBUG` and held at its frame 1800, on the Xyloni, the Tang Nano 9K
  and the Tang Nano 20K: the same screen and the same picture on the three (but the frames
  dropped), walls and the hero in the picture, the hero gone down or gained experience; the
  sound of that run on the 9K, loud in the tune and in the effects;
- with `START=9`, on the Tang Nano 20K: a game played to its end in 90 s.

With no light, without the sound, with a pilot that stands still, or without the game's
end, it fails.

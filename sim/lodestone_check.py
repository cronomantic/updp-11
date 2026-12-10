"""Lodestone (test "lodestone"): the game of sw/games/lodestone, its world in
the extra memory and drawn by the GPU from it by DMA, run with --exec on the
emulator's Tang Nano 20K and Tang Primer 20K, playing by itself.

  - the title, on the Tang Nano 20K at 5 s: its texts, the world's map past
    4 MB (MAPX5), the world in the picture (sand, rock, ore);
  - built with -D DEBUG and FRAMES=1800 (held at its frame 1800, 30 s with
    the title's 8): the same screen and picture on both boards (but the
    frames dropped), ore picked up and tiles driven, the rover, its tracks
    and the ground in the picture; the sound loud in the title's tune and in
    the game;
  - built with FUEL=60 and REFILL=24 (a short tank, small cans), on the Tang Nano 20K at 100 s: a
    game played to its end, and the next world made.

  python sim/lodestone_check.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
GAME = os.path.join(ROOT, "sw", "games", "lodestone")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

from gemfall_check import emulate, game_build, read_bmp  # noqa: E402
from coil_check import sound_peaks  # noqa: E402

BOARDS = ("tang20k", "primer20k")
HOLD = 1800


def rgb(hexcolour):
    """A colour of art.txt as the GPU shows it (5 bits a component, widened)"""
    c = [int(hexcolour[i:i + 2], 16) >> 3 for i in (0, 2, 4)]
    return tuple(v << 3 | v >> 2 for v in c)


COLOURS = {"sand": "9a6e3c", "rock": "76768a", "ore": "2ac8b8", "track": "4a3420",
           "rover": "3c64c8"}


def count(rows, colour, y0=16, y1=29 * 16):
    want = rgb(COLOURS[colour])
    return sum(1 for y in range(y0, y1) for px in rows[y] if px == want)


def debug_line(lines):
    """The counts of -D DEBUG: games, ore, cans, tiles driven, frames dropped"""
    for x in lines:
        m = re.match(r"G(\d+) O(\d+) C(\d+) T(\d+) F(\d+)", x)
        if m:
            return dict(zip("GOCTF", map(int, m.groups())))
    return None


def check(d):
    import asm11
    import images
    build = game_build(GAME)
    os.makedirs(d, exist_ok=True)
    asm11.tool("cc11")
    images.build("tang20k")                     # (with cc11's run-time)
    out = os.path.join(d, "art")
    px = build.build(os.path.join(d, "lodestone.px"), [], quiet=True, out=out)
    held = build.build(os.path.join(d, "held.px"), ["DEBUG", f"FRAMES={HOLD}"], quiet=True,
                       out=out)
    short = build.build(os.path.join(d, "short.px"), ["DEBUG", "FUEL=60", "REFILL=24"], quiet=True, out=out)
    bad, info = [], []

    # the title
    shot = os.path.join(d, "title.bmp")
    lines = emulate(d, "tang20k", px, 5, shot=shot)
    for want in ("A ROVER ON A WORLD OF 512 X 512", "HIGH SCORE 000000", "ESC: BACK TO THE BASIC"):
        if not any(want in x for x in lines):
            bad.append(f"title: no {want!r}")
    m = re.search(r"EXTRA MEMORY FROM ([0-9A-F]{6})", "\n".join(lines))
    if not m or int(m.group(1), 16) < 0x400000:
        bad.append(f"title: the map is at {m.group(1) if m else None} (not past 4 MB)")
    else:
        info.append(f"the map at {m.group(1)}")
    rows = read_bmp(shot)
    for what, n0 in (("sand", 5000), ("rock", 500), ("ore", 100)):
        n = count(rows, what, 0, 480)
        if n < n0:
            bad.append(f"title: the world's {what} has {n} pixels")

    # the same game on both boards
    screens = {}
    for board in BOARDS:
        shot = os.path.join(d, f"game_{board}.bmp")
        wav = os.path.join(d, "game.wav") if board == BOARDS[0] else None
        screens[board] = emulate(d, board, held, 45, shot=shot, wav=wav)
    a = [re.sub(r"F\d+", "F", x) for x in screens[BOARDS[0]]]
    b = [re.sub(r"F\d+", "F", x) for x in screens[BOARDS[1]]]
    if a != b:
        bad.append(f"game: {BOARDS[1]}'s screen is not the {BOARDS[0]}'s")
    pics = [read_bmp(os.path.join(d, f"game_{board}.bmp"))[:29 * 16] for board in BOARDS]
    if pics[0] != pics[1]:
        y = next(i for i, (p, q) in enumerate(zip(*pics)) if p != q)
        bad.append(f"game: {BOARDS[1]}'s picture is not the {BOARDS[0]}'s (from its row {y})")
    lines = screens[BOARDS[0]]
    m = re.match(r"SCORE (\d{6})\s+ORE (\d{3})\s+FUEL (\d{3})", lines[0] if lines else "")
    if not m or int(m.group(2)) == 0:
        bad.append(f"game: the scoreboard is {lines[0] if lines else None!r}")
    else:
        info.append(f"score {int(m.group(1))}, ore {int(m.group(2))}, fuel {int(m.group(3))}")
    dbg = debug_line(lines)
    if not dbg or dbg["T"] < 100:
        bad.append(f"game: the counts are {dbg}")
    rows = pics[0]
    for what, n0 in (("sand", 20000), ("track", 200), ("rover", 20)):
        n = count(rows, what)
        if n < n0:
            bad.append(f"game: the {what} has {n} pixels")
        info.append(f"{what} {n}")
    tune, play = sound_peaks(os.path.join(d, "game.wav"), 10, 30)
    for what, p in (("the title's tune", tune), ("the game", play)):
        if p < 1500:                    # (the Tang Nano 20K's square wave: 2560 at 10)
            bad.append(f"sound: {what} peaks at {p}")

    # a game to its end, and a new world
    lines = emulate(d, "tang20k", short, 100)
    dbg = debug_line(lines)
    if not dbg or dbg["G"] < 1:
        bad.append(f"short games: the counts are {dbg}")
    else:
        info.append(f"short games {dbg['G']}")

    for b in bad:
        print("  " + b)
    print("FAIL" if bad else
          f"PASS: Lodestone (the title, its world past 4 MB, the same game on {len(BOARDS)} "
          f"boards, its end): {', '.join(info)}")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "lodestone")) else 1)

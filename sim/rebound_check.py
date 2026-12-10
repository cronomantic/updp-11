"""Rebound (test "rebound"): the game of sw/games/rebound, one executable for
every board, run with --exec on the emulator, playing its demonstration by
itself.

  - the title, on the Tang Nano 9K at 4 s: its texts, the logo's bricks;
  - built with -D DEBUG and FRAMES=1800 (held at its frame 1800, 30 s with
    the title's 7): the same screen and picture on the Tang Nano 9K and 20K
    and the Tang Primer 20K (but the frames dropped), bricks broken and
    points, the bricks, the wall and the bat in the picture; the sound (on
    the 9K) loud in the title's tune and in the game's effects;
  - built with BALLS=1 and LAPSE=8 (one ball, a careless bat), on the Tang
    Nano 20K at 100 s: at least one game played to its end.

  python sim/rebound_check.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
GAME = os.path.join(ROOT, "sw", "games", "rebound")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

from gemfall_check import count, emulate, game_build, read_bmp  # noqa: E402
from coil_check import BOARDS, same_game, sound_peaks  # noqa: E402

HOLD = 1800


def debug_line(lines):
    """The counts of -D DEBUG: games, wall, balls lost, bricks broken, frames
    dropped"""
    for x in lines:
        m = re.match(r"G(\d+) L(\d+) M(\d+) B(\d+) F(\d+)", x)
        if m:
            return dict(zip("GLMBF", map(int, m.groups())))
    return None


def check(d):
    import asm11
    import images
    build = game_build(GAME)
    os.makedirs(d, exist_ok=True)
    asm11.tool("cc11")
    images.build("tang9k")                      # (the run-time the games link with)
    out = os.path.join(d, "art")
    px = build.build(os.path.join(d, "rebound.px"), [], quiet=True, out=out)
    held = build.build(os.path.join(d, "held.px"), ["DEBUG", f"FRAMES={HOLD}"], quiet=True,
                       out=out)
    short = build.build(os.path.join(d, "short.px"), ["DEBUG", "BALLS=1", "LAPSE=8"],
                        quiet=True, out=out)
    bad, info = [], []

    # the title
    shot = os.path.join(d, "title.bmp")
    lines = emulate(d, "tang9k", px, 4, shot=shot)
    for want in ("BREAK THE WALL, KEEP THE BALL", "HIGH SCORE 000000", "ESC: BACK TO THE BASIC"):
        if not any(want in x for x in lines):
            bad.append(f"title: no {want!r}")
    rows = read_bmp(shot)
    n = sum(count(rows, c, 4 * 16, 9 * 16) for c in (12, 13, 14, 10, 11))
    if n < 3000:
        bad.append(f"title: the logo has {n} pixels of the bricks' colours")
    info.append(f"logo {n}")

    # the same game on every board
    screens = {}
    for board in BOARDS:
        shot = os.path.join(d, f"game_{board}.bmp")
        wav = os.path.join(d, "game.wav") if board == "tang9k" else None
        screens[board] = emulate(d, board, held, 45, shot=shot, wav=wav)
    same_game(d, screens, bad)
    lines = screens["tang9k"]
    m = re.match(r"SCORE (\d{6})\s+WALL (\d\d)\s+BRICKS (\d{3})", lines[0] if lines else "")
    if not m or int(m.group(1)) == 0:
        bad.append(f"game: the scoreboard is {lines[0] if lines else None!r}")
    else:
        info.append(f"score {int(m.group(1))}, bricks left {int(m.group(3))}")
    dbg = debug_line(lines)
    if not dbg or dbg["B"] < 5:
        bad.append(f"game: the counts are {dbg}")
    rows = read_bmp(os.path.join(d, "game_tang9k.bmp"))
    for what, colours, n0 in (("bricks", (12, 13, 14, 10, 11, 9), 10000), ("wall", (8,), 10000),
                              ("bat", (14,), 100)):
        n = sum(count(rows, c, 16, 29 * 16) for c in colours)
        if n < n0:
            bad.append(f"game: the {what} has {n} pixels")
        info.append(f"{what} {n}")
    tune, play = sound_peaks(os.path.join(d, "game.wav"), 9, 30)
    for what, p in (("the title's tune", tune), ("the game", play)):
        if p < 3000:
            bad.append(f"sound: {what} peaks at {p}")
    info.append(f"tune {tune}, effects {play}")

    # a game to its end
    dbg = debug_line(emulate(d, "tang20k", short, 100))
    if not dbg or dbg["G"] < 1:
        bad.append(f"short games: the counts are {dbg}")
    else:
        info.append(f"short games {dbg['G']}, bricks {dbg['B']}")

    for b in bad:
        print("  " + b)
    print("FAIL" if bad else
          f"PASS: Rebound (the title, the same game on {len(BOARDS)} boards, its end): "
          f"{', '.join(info)}")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "rebound")) else 1)

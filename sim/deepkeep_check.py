"""Deepkeep (test "deepkeep"): the game of sw/games/deepkeep, one executable
for every board, run with --exec on the emulator, playing its demonstration
by itself.

  - the title, on the Tang Nano 9K at 4 s: its texts, the logo's wall;
  - built with -D DEBUG and FRAMES=1800 (held at its frame 1800, 30 s with
    the title's 7): the same screen and picture on the Xyloni and the Tang
    Nano 9K and 20K (but the frames dropped, on the bottom row), walls and
    the hero in the picture, the autopilot gone a floor down or gained
    experience; the sound (on the 9K) loud in the title's tune and in the
    game's effects;
  - built with START=9 (the games begin on floor 9, among strong monsters),
    on the Tang Nano 20K at 90 s: at least one game played to its end.

  python sim/deepkeep_check.py
"""
import os
import re
import struct
import sys
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
GAME = os.path.join(ROOT, "sw", "games", "deepkeep")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

from gemfall_check import (BOARDS, count, emulate, game_build, peak, read_bmp,  # noqa: E402
                           same_pictures)

HOLD = 1800


def status(lines):
    """The status row: floor, health, its most, level, experience"""
    m = re.match(r"FL(\d\d) HP(\d{3})/(\d{3}) L(\d\d) X(\d{3})", lines[0] if lines else "")
    return tuple(map(int, m.groups())) if m else None


def debug_line(lines):
    """The counts of -D DEBUG: the floors the games ended on (summed), the
    deepest reached, the games played"""
    for x in lines:
        m = re.search(r"S(\d+)\s+B(\d+) G(\d+)", x)
        if m:
            return dict(zip("SBG", map(int, m.groups())))
    return None


def check(d):
    import asm11
    import images
    build = game_build(GAME)
    os.makedirs(d, exist_ok=True)
    asm11.tool("cc11")
    images.build("xyloni")                      # (with cc11's run-time)
    out = os.path.join(d, "art")
    px = build.build(os.path.join(d, "deepkeep.px"), [], quiet=True, out=out)
    held = build.build(os.path.join(d, "held.px"), ["DEBUG", f"FRAMES={HOLD}"], quiet=True,
                       out=out)
    deep = build.build(os.path.join(d, "deep.px"), ["DEBUG", "START=9"], quiet=True, out=out)
    bad, info = [], []

    # the title
    shot = os.path.join(d, "title.bmp")
    lines = emulate(d, "tang9k", px, 4, shot=shot)
    for want in ("HOW DEEP CAN A HERO GO?", "THE HERO PLAYS ALONE", "ESC: BACK TO THE BASIC"):
        if not any(want in x for x in lines):
            bad.append(f"title: no {want!r}")
    n = count(read_bmp(shot), 7, 3 * 16, 8 * 16)         # (the logo, rows 3-7)
    if n < 5000:
        bad.append(f"title: the logo has {n} pixels of the wall's colour")
    info.append(f"logo {n}")

    # the same game on every board
    screens = {}
    for board in BOARDS:
        shot = os.path.join(d, f"game_{board}.bmp")
        wav = os.path.join(d, "game.wav") if board == "tang9k" else None
        screens[board] = emulate(d, board, held, 45, shot=shot, wav=wav)
    for board in BOARDS[1:]:
        a = [re.sub(r"F\d+", "F", x) for x in screens[BOARDS[0]]]
        b = [re.sub(r"F\d+", "F", x) for x in screens[board]]
        if a != b:
            k = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
            bad.append(f"game: {board}'s screen is not the {BOARDS[0]}'s (line {k})")
    same_pictures(d, "game", bad)
    st = status(screens["tang9k"])
    if not st or (st[0] < 2 and st[4] == 0):
        bad.append(f"game: the status is {screens['tang9k'][:1]} (no floor down, no experience)")
    else:
        info.append(f"floor {st[0]}, experience {st[4]}")
    rows = read_bmp(os.path.join(d, "game_tang9k.bmp"))
    for what, colour, n0 in (("walls", 7, 1500), ("hero", 15, 20)):
        n = count(rows, colour, 16, 28 * 16)
        if n < n0:
            bad.append(f"game: the {what} have {n} pixels")
        info.append(f"{what} {n}")
    with wave.open(os.path.join(d, "game.wav")) as w:
        rate, ch = w.getframerate(), w.getnchannels()
        vals = struct.unpack(f"<{w.getnframes() * ch}h", w.readframes(w.getnframes()))[::ch]
    t0 = next((i for i, v in enumerate(vals) if v), len(vals))     # (the sound's start)
    tune = peak(vals[t0:t0 + 5 * rate])
    play = peak(vals[t0 + 8 * rate:t0 + 30 * rate])
    for what, p in (("the title's tune", tune), ("the game", play)):
        if p < 3000:
            bad.append(f"sound: {what} peaks at {p}")
    info.append(f"tune {tune}, effects {play}")

    # a game to its end, deep down
    lines = emulate(d, "tang20k", deep, 90)
    dbg = debug_line(lines)
    if not dbg or dbg["G"] < 1:
        bad.append(f"deep games: the counts are {dbg}")
    else:
        info.append(f"deep games {dbg['G']}")

    for b in bad:
        print("  " + b)
    print("FAIL" if bad else
          f"PASS: Deepkeep (the title, the same game on {len(BOARDS)} boards, the autopilot, "
          f"the end): {', '.join(info)}")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "deepkeep")) else 1)

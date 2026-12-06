"""Salvo (test "salvo"): the game of sw/games/salvo, one executable for every
board, run with --exec on the emulator, playing its demonstration by itself.

  - the title, on the Tang Nano 9K at 4 s: its texts, the logo's ground;
  - built with -D DEBUG and FRAMES=1800 (held at its frame 1800, 30 s with
    the title's 7): the same screen and picture on the Xyloni and the Tang
    Nano 9K and 20K (but the frames dropped), shots fired, the ground and
    both tanks in the picture; the sound (on the 9K) loud in the title's
    march and in the match's effects;
  - built with WINS=1 (a match of one round), on the Tang Nano 20K at 100 s:
    a match played to its end, and the enemy's shells doing far more damage
    than a tank's own (the gunners aim at each other).

  python sim/salvo_check.py
"""
import os
import re
import struct
import sys
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
GAME = os.path.join(ROOT, "sw", "games", "salvo")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

from gemfall_check import (BOARDS, count, emulate, game_build, peak, read_bmp,  # noqa: E402
                           same_pictures)

HOLD = 1800


def debug_line(lines):
    """The counts of -D DEBUG: matches, rounds, frames dropped, shots, damage
    by the enemy, by a tank's own shells, by falls, by wrecks"""
    for x in lines:
        m = re.match(r"M(\d+) R(\d+) F(\d+) S(\d+) E(\d+)O(\d+)P(\d+)W(\d+)", x)
        if m:
            return dict(zip("MRFSEOPW", map(int, m.groups())))
    return None


def check(d):
    import asm11
    import images
    build = game_build(GAME)
    os.makedirs(d, exist_ok=True)
    asm11.tool("cc11")
    images.build("xyloni")                      # (with cc11's run-time)
    out = os.path.join(d, "art")
    px = build.build(os.path.join(d, "salvo.px"), [], quiet=True, out=out)
    held = build.build(os.path.join(d, "held.px"), ["DEBUG", f"FRAMES={HOLD}"], quiet=True,
                       out=out)
    short = build.build(os.path.join(d, "short.px"), ["DEBUG", "WINS=1"], quiet=True, out=out)
    bad, info = [], []

    # the title
    shot = os.path.join(d, "title.bmp")
    lines = emulate(d, "tang9k", px, 4, shot=shot)
    for want in ("TWO TANKS, ONE FIELD, NO MERCY", "THE GUNNERS FIRE BY THEMSELVES",
                 "ESC: BACK TO THE BASIC"):
        if not any(want in x for x in lines):
            bad.append(f"title: no {want!r}")
    n = count(read_bmp(shot), 2, 6 * 16, 12 * 16)        # (the logo, rows 6-11)
    if n < 3000:
        bad.append(f"title: the logo has {n} pixels of the ground's colour")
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
    dbg = debug_line(screens["tang9k"])
    if not dbg or dbg["S"] < 3:
        bad.append(f"game: the counts are {dbg}")
    else:
        info.append(f"shots {dbg['S']}")
    rows = read_bmp(os.path.join(d, "game_tang9k.bmp"))
    for what, colour, n0 in (("grass", 2, 3000), ("earth", 6, 20000), ("red tank", 12, 40),
                             ("cyan tank", 11, 40)):
        n = count(rows, colour, 16, 29 * 16)
        if n < n0:
            bad.append(f"game: the {what} has {n} pixels")
        info.append(f"{what} {n}")
    with wave.open(os.path.join(d, "game.wav")) as w:
        rate, ch = w.getframerate(), w.getnchannels()
        vals = struct.unpack(f"<{w.getnframes() * ch}h", w.readframes(w.getnframes()))[::ch]
    t0 = next((i for i, v in enumerate(vals) if v), len(vals))     # (the sound's start)
    tune = peak(vals[t0:t0 + 5 * rate])
    play = peak(vals[t0 + 8 * rate:t0 + 30 * rate])
    for what, p in (("the title's march", tune), ("the match", play)):
        if p < 3000:
            bad.append(f"sound: {what} peaks at {p}")
    info.append(f"march {tune}, effects {play}")

    # a match to its end, the gunners aiming at each other
    lines = emulate(d, "tang20k", short, 100)
    dbg = debug_line(lines)
    if not dbg or dbg["M"] < 1:
        bad.append(f"short matches: the counts are {dbg}")
    elif dbg["E"] < 3 * dbg["O"] or dbg["E"] < 100:
        bad.append(f"the gunners: damage by the enemy {dbg['E']}, by their own {dbg['O']}")
    else:
        info.append(f"short matches {dbg['M']}, damage by the enemy {dbg['E']}, own {dbg['O']}")

    for b in bad:
        print("  " + b)
    print("FAIL" if bad else
          f"PASS: Salvo (the title, the same game on {len(BOARDS)} boards, the gunners, the "
          f"end): {', '.join(info)}")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "salvo")) else 1)

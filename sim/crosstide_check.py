"""Crosstide (test "crosstide"): the game of sw/games/crosstide, one executable
for every board, run with --exec on the emulator, playing its demonstration
by itself.

  - the title, on the Tang Nano 9K at 4 s: its texts, the logo's blocks;
  - built with -D DEBUG and FRAMES=1800 (held at its frame 1800, 30 s with
    the title's 7): the same screen and picture on the Xyloni and the Tang
    Nano 9K and 20K (but the frames dropped), the scoreboard with points, logs, water and
    cars in the picture; the sound (on the 9K) loud in the title's tune and
    in the game's effects;
  - with almost no lapses (LAPSE=30000), held at frame 4200 on the Tang
    Nano 20K: past the first level (all five bays filled);
  - built with LIVES=1 and LAPSE=16 (one life, a careless pilot), on the
    Tang Nano 20K at 70 s: at least one game played to its end.

  python sim/crosstide_check.py
"""
import os
import re
import struct
import sys
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
GAME = os.path.join(ROOT, "sw", "games", "crosstide")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

from gemfall_check import (BOARDS, count, emulate, game_build, peak, read_bmp,  # noqa: E402
                           same_pictures)

HOLD = 1800


def debug_line(lines):
    """The counts of -D DEBUG: {"G": games, "R", "W", "E", "H", "T": deaths, "L": level, "F"}"""
    for x in lines:
        m = re.match(r"G(\d+)[ .]R(\d+)[ .]W(\d+)[ .]E(\d+)[ .]H(\d+)[ .]T(\d+)[ .]L(\d+)[ .]F(\d+)",
                     x)                 # (on the grass, the emulator shows its spaces as dots)
        if m:
            return dict(zip("GRWEHTLF", map(int, m.groups())))
    return None


def scoreboard(lines):
    m = re.match(r"SCORE (\d{6})\s+LEVEL (\d\d)\s+HIKERS (\d)", lines[0] if lines else "")
    return tuple(map(int, m.groups())) if m else None


def check(d):
    import asm11
    import images
    build = game_build(GAME)
    os.makedirs(d, exist_ok=True)
    asm11.tool("cc11")
    images.build("xyloni")                      # (with cc11's run-time)
    out = os.path.join(d, "art")
    px = build.build(os.path.join(d, "crosstide.px"), [], quiet=True, out=out)
    held = build.build(os.path.join(d, "held.px"), ["DEBUG", f"FRAMES={HOLD}"], quiet=True,
                       out=out)
    sure = build.build(os.path.join(d, "sure.px"), ["DEBUG", "LAPSE=30000", "FRAMES=4200"],
                       quiet=True, out=out)
    short = build.build(os.path.join(d, "short.px"), ["DEBUG", "LIVES=1", "LAPSE=16"],
                        quiet=True, out=out)
    bad, info = [], []

    # the title
    shot = os.path.join(d, "title.bmp")
    lines = emulate(d, "tang9k", px, 4, shot=shot)
    for want in ("CROSS THE ROAD AND THE RIVER", "HI 000000", "ESC: BACK TO THE BASIC",
                 "THE HIKER CROSSES BY ITSELF"):
        if not any(want in x for x in lines):
            bad.append(f"title: no {want!r}")
    n = count(read_bmp(shot), 14, 24 * 16, 29 * 16)      # (the logo's rows 24-28)
    if n < 10000:
        bad.append(f"title: the logo has {n} pixels of its colour")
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
    sb = scoreboard(screens["tang9k"])
    if not sb or sb[0] == 0:
        bad.append(f"game: the scoreboard is {screens['tang9k'][:1]}")
    else:
        info.append(f"score {sb[0]}")
    rows = read_bmp(os.path.join(d, "game_tang9k.bmp"))
    for what, colour, y0, y1, n0 in (("logs", 6, 4, 12, 3000), ("water", 1, 4, 12, 30000),
                                     ("red cars", 12, 14, 22, 300)):
        n = count(rows, colour, y0 * 16, y1 * 16)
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

    # the pilot, past the first level
    lines = emulate(d, "tang20k", sure, 80)
    sb = scoreboard(lines)
    if not sb or sb[1] < 2:
        bad.append(f"pilot: the scoreboard is {lines[:1]}")
    else:
        info.append(f"level {sb[1]}")

    # a game to its end
    lines = emulate(d, "tang20k", short, 70)
    dbg = debug_line(lines)
    if not dbg or dbg["G"] < 1:
        bad.append(f"short games: the counts are {dbg}")
    else:
        info.append(f"short games {dbg['G']}")

    for b in bad:
        print("  " + b)
    print("FAIL" if bad else
          f"PASS: Crosstide (the title, the same game on {len(BOARDS)} boards, the pilot, the "
          f"end): {', '.join(info)}")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "crosstide")) else 1)

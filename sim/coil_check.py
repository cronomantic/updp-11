"""Coil (test "coil"): the game of sw/games/coil, one executable for every
board, run with --exec on the emulator, playing its demonstration by itself.

  - the title, on the Tang Nano 9K at 4 s: its texts, the logo's snake;
  - built with -D DEBUG and FRAMES=1800 (held at its frame 1800, 30 s with
    the title's 7): the same screen and picture on the Tang Nano 9K and 20K
    and the Tang Primer 20K (but the frames dropped), points on the
    scoreboard, the walls, the snake and its meal in the picture; the sound
    (on the 9K) loud in the title's tune and in the game's effects;
  - built with LIVES=1 and LAPSE=48 (one life, a careless pilot), on the
    Tang Nano 20K at 90 s: at least one game played to its end.

  python sim/coil_check.py
"""
import os
import re
import struct
import sys
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
GAME = os.path.join(ROOT, "sw", "games", "coil")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

from gemfall_check import count, emulate, game_build, peak, read_bmp  # noqa: E402

BOARDS = ("tang9k", "tang20k", "primer20k")
HOLD = 1800


def debug_line(lines):
    """The counts of -D DEBUG: games, deaths, level, turns, the longest snake,
    frames dropped"""
    for x in lines:
        m = re.match(r"G(\d+) D(\d+) L(\d+) N(\d+) S(\d+) F(\d+)", x)
        if m:
            return dict(zip("GDLNSF", map(int, m.groups())))
    return None


def same_game(d, screens, bad):
    """The boards' screens (but the frames dropped) and pictures (but the
    bottom line) the same as the first's"""
    first = [re.sub(r"F\d+", "F", x) for x in screens[BOARDS[0]]]
    pic = read_bmp(os.path.join(d, f"game_{BOARDS[0]}.bmp"))[:29 * 16]
    for board in BOARDS[1:]:
        other = [re.sub(r"F\d+", "F", x) for x in screens[board]]
        if other != first:
            k = next((i for i, (x, y) in enumerate(zip(first, other)) if x != y),
                     min(len(first), len(other)))
            bad.append(f"game: {board}'s screen is not the {BOARDS[0]}'s (line {k})")
        rows = read_bmp(os.path.join(d, f"game_{board}.bmp"))[:29 * 16]
        if rows != pic:
            y = next(i for i, (a, b) in enumerate(zip(pic, rows)) if a != b)
            bad.append(f"game: {board}'s picture is not the {BOARDS[0]}'s (from its row {y})")


def sound_peaks(path, start, end):
    """The peaks of the title's tune (its first 5 s) and of the game (start-end s
    after the sound began)"""
    with wave.open(path) as w:
        rate, ch = w.getframerate(), w.getnchannels()
        vals = struct.unpack(f"<{w.getnframes() * ch}h", w.readframes(w.getnframes()))[::ch]
    t0 = next((i for i, v in enumerate(vals) if v), len(vals))
    return peak(vals[t0:t0 + 5 * rate]), peak(vals[t0 + start * rate:t0 + end * rate])


def check(d):
    import asm11
    import images
    build = game_build(GAME)
    os.makedirs(d, exist_ok=True)
    asm11.tool("cc11")
    images.build("tang9k")                      # (the run-time the games link with)
    out = os.path.join(d, "art")
    px = build.build(os.path.join(d, "coil.px"), [], quiet=True, out=out)
    held = build.build(os.path.join(d, "held.px"), ["DEBUG", f"FRAMES={HOLD}"], quiet=True,
                       out=out)
    short = build.build(os.path.join(d, "short.px"), ["DEBUG", "LIVES=1", "LAPSE=48"],
                        quiet=True, out=out)
    bad, info = [], []

    # the title
    shot = os.path.join(d, "title.bmp")
    lines = emulate(d, "tang9k", px, 4, shot=shot)
    for want in ("A SNAKE AFTER ITS MEALS", "HIGH SCORE 000000", "ESC: BACK TO THE BASIC"):
        if not any(want in x for x in lines):
            bad.append(f"title: no {want!r}")
    rows = read_bmp(shot)
    n = count(rows, 10, 4 * 16, 9 * 16) + count(rows, 2, 4 * 16, 9 * 16)  # (the logo, rows 4-8)
    if n < 1500:
        bad.append(f"title: the logo has {n} pixels of the snake's colours")
    info.append(f"logo {n}")

    # the same game on every board
    screens = {}
    for board in BOARDS:
        shot = os.path.join(d, f"game_{board}.bmp")
        wav = os.path.join(d, "game.wav") if board == "tang9k" else None
        screens[board] = emulate(d, board, held, 45, shot=shot, wav=wav)
    same_game(d, screens, bad)
    lines = screens["tang9k"]
    m = re.match(r"SCORE (\d{6})\s+LEVEL (\d\d)", lines[0] if lines else "")
    if not m or int(m.group(1)) == 0:
        bad.append(f"game: the scoreboard is {lines[0] if lines else None!r}")
    else:
        info.append(f"level {int(m.group(2))}, score {int(m.group(1))}")
    dbg = debug_line(lines)
    if not dbg or dbg["N"] == 0 or dbg["S"] <= 4:
        bad.append(f"game: the counts are {dbg}")
    rows = read_bmp(os.path.join(d, "game_tang9k.bmp"))
    for what, colours, n0 in (("snake", (10, 2), 600), ("walls", (9, 5, 3), 8000),
                              ("meal", (12,), 40)):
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
    dbg = debug_line(emulate(d, "tang20k", short, 90))
    if not dbg or dbg["G"] < 1:
        bad.append(f"short games: the counts are {dbg}")
    else:
        info.append(f"short games {dbg['G']}")

    for b in bad:
        print("  " + b)
    print("FAIL" if bad else
          f"PASS: Coil (the title, the same game on {len(BOARDS)} boards, its end): "
          f"{', '.join(info)}")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "coil")) else 1)

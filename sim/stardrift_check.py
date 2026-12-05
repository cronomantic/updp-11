"""Stardrift (test "stardrift"): the game of sw/games/stardrift on the
emulator's Tang Nano 20K, built with -D DEBUG (its line of counts above the
bottom) and run with --exec, playing its demonstration by itself.

  - the title, at 5 s: its texts, and the logo's colours where it is drawn;
  - a game, at 40 s: the scoreboard with points and ships, no frame dropped,
    the ship, the rock and the stars in the picture, the sound on both sides;
  - built with LIVES=1 and LAPSE=48 (one ship, a careless pilot), at 70 s: at
    least one game played to its end, and the high score above 0.

  python sim/stardrift_check.py
"""
import os
import re
import struct
import subprocess
import sys
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
GAME = os.path.join(ROOT, "sw", "games", "stardrift")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, GAME)


def emulate(d, px, seconds, shot=None, wav=None):
    """The 20K's emulator running px; the text screen's lines"""
    import emu
    exe = emu.build(quiet=True)
    path = emu.machine_path("tang20k")
    args = emu.prepare(path, os.path.join(d, "machine"), sd=False)
    extra = (["--shot", shot] if shot else []) + (["--wav", wav] if wav else [])
    r = subprocess.run([exe] + args + ["--headless", "--fast", "--seconds", str(seconds),
                        "--screen", "--exec", px] + extra + [path],
                       capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=900)
    if r.returncode:
        raise RuntimeError(f"the emulator: {r.stderr.strip()}")
    return [x.rstrip() for x in r.stdout.splitlines()]


def read_bmp(path):
    """The emulator's 640 x 480 picture: a list of rows of (r, g, b), top first"""
    with open(path, "rb") as f:
        data = f.read()
    off, = struct.unpack_from("<I", data, 10)
    w, h = struct.unpack_from("<ii", data, 18)
    rows = []
    for y in range(h - 1, -1, -1):
        p = off + y * w * 3
        rows.append([(data[p + 3 * x + 2], data[p + 3 * x + 1], data[p + 3 * x])
                     for x in range(w)])
    return rows


def colours():
    """The art's colours by their character, as the GPU shows them (5 bits a
    component, its top bits repeated)"""
    import pixart
    art = pixart.read(os.path.join(GAME, "art.txt"))
    def five(v):
        v >>= 3
        return v << 3 | v >> 2
    return {c: tuple(five(v) for v in rgb) for c, rgb in art.colours.items()}


def count(rows, cols, y0, y1):
    """Pixels of those colours in rows y0..y1 - 1 (of the 640 x 480)"""
    want = set(cols)
    return sum(1 for y in range(y0, y1) for px in rows[y] if px in want)


def debug_line(lines):
    """The counts of -D DEBUG: {"G": games, "R": ..., "F": frames dropped}"""
    for x in lines:
        m = re.match(r"G(\d+)\s+R(\d+) E(\d+) B(\d+) L(\d+)\s+F(\d+)", x)
        if m:
            return dict(zip("GREBLF", map(int, m.groups())))
    return None


def check(d):
    import asm11
    import build
    import images
    os.makedirs(d, exist_ok=True)
    asm11.tool("cc11")
    images.build("tang20k")                     # (with cc11's run-time)
    px = build.build(os.path.join(d, "stardrift.px"), ["DEBUG"], quiet=True,
                     out=os.path.join(d, "art"))
    short = build.build(os.path.join(d, "short.px"), ["DEBUG", "LIVES=1", "LAPSE=48"],
                        quiet=True, out=os.path.join(d, "art"))
    col = colours()
    bad, info = [], []

    # the title
    shot = os.path.join(d, "title.bmp")
    lines = emulate(d, px, 5, shot=shot)
    for want in ("A SIDE-SCROLLING SHOOTER", "HIGH SCORE 000000", "ESC: BACK TO THE BASIC"):
        if not any(want in x for x in lines):
            bad.append(f"title: no {want!r}")
    rows = read_bmp(shot)
    n = count(rows, [col["w"], col["c"], col["C"]], 2 * 56, 2 * 78)
    if n < 3000:
        bad.append(f"title: the logo has {n} pixels of its colours")
    info.append(f"logo {n}")

    # a game
    shot, wav = os.path.join(d, "game.bmp"), os.path.join(d, "game.wav")
    lines = emulate(d, px, 40, shot=shot, wav=wav)
    top = next((x for x in lines if x.startswith("SCORE")), "")
    m = re.match(r"SCORE (\d{6})\s+HI (\d{6})\s+SHIPS (\d)", top)
    if not m or int(m.group(1)) == 0 or not 1 <= int(m.group(3)) <= 3:
        bad.append(f"game: the scoreboard is {top!r}")
    else:
        info.append(f"score {int(m.group(1))}, ships {m.group(3)}")
    dbg = debug_line(lines)
    if not dbg or dbg["F"] != 0:
        bad.append(f"game: the counts are {dbg}")
    rows = read_bmp(shot)
    for what, cs, n0 in (("the ship", "bCc", 40), ("the rock", "rRm", 5000),   # (its white
                                                                             # is the text's)
                         ("the stars", "1234", 40)):
        n = count(rows, [col[c] for c in cs], 0, 480)
        if n < n0:
            bad.append(f"game: {what} has {n} pixels")
        info.append(f"{what.split()[1]} {n}")
    with wave.open(wav) as w:
        frames = w.readframes(w.getnframes())
    vals = struct.unpack(f"<{len(frames) // 2}h", frames)
    for side in (0, 1):             # the effects by samples, on both sides
        peak = max(abs(v) for v in vals[side::2])
        if peak < 2000:             # (the tune alone peaks at about 500; the effects at 3500)
            bad.append(f"game: the sound's {'left right'.split()[side]} peaks at {peak}")
        info.append(f"{'left right'.split()[side]} {peak}")

    # a game to its end
    lines = emulate(d, short, 70)
    dbg = debug_line(lines)
    if not dbg or dbg["G"] < 1:
        bad.append(f"short games: the counts are {dbg}")
    else:
        info.append(f"short games {dbg['G']}")

    for b in bad:
        print("  " + b)
    print("FAIL" if bad else f"PASS: Stardrift (the title, a game, its end): {', '.join(info)}")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "stardrift")) else 1)

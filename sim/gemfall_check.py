"""Gemfall (test "gemfall"): the game of sw/games/gemfall, one executable for
every board, run with --exec on the emulator, playing its demonstration by
itself.

  - the title, on the Tang Nano 9K at 4 s: its texts, the logo's gems;
  - built with -D DEBUG and FRAMES=1800 (the game held at its frame 1800,
    30 s): the same screen and picture on the Xyloni and the Tang Nano 9K and
    20K (but the frames dropped, which each board has its own), the scoreboard with
    points, rock, dirt and gems in the picture; the sound (on the 9K) loud
    in the title's tune and in the game's effects;
  - built with LIVES=1 and LAPSE=48 (one life, a careless pilot), on the
    Tang Nano 20K at 70 s: at least one game played to its end.

  python sim/gemfall_check.py
"""
import os
import re
import struct
import subprocess
import sys
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
GAME = os.path.join(ROOT, "sw", "games", "gemfall")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

BOARDS = ("xyloni", "tang9k", "tang20k")
HOLD = 1800                     # the frame the game is held at


def emulate(d, board, px, seconds, shot=None, wav=None):
    """The board's emulator running px; the text screen's lines"""
    import emu
    exe = emu.build(quiet=True)
    path = emu.machine_path(board)
    args = emu.prepare(path, os.path.join(d, "machine_" + board), sd=False)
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


def count(rows, colour, y0, y1):
    """Pixels of that text colour (0-15) in rows y0..y1 - 1"""
    import pixart
    rgb = pixart.text_rgb(colour)
    return sum(1 for y in range(y0, y1) for px in rows[y] if px == rgb)


def debug_line(lines):
    """The counts of -D DEBUG: {"G": games, "R", "E", "T": deaths, "L": level, ...}"""
    for x in lines:
        m = re.match(r"G(\d+) R(\d+) E(\d+) T(\d+) L(\d+) N(\d+) F(\d+)", x)
        if m:
            return dict(zip("GRETLNF", map(int, m.groups())))
    return None


def peak(vals):
    return max((abs(v) for v in vals), default=0)

def same_pictures(d, prefix, bad):
    """The boards' pictures of the held game, all but the bottom line (the
    frames dropped): the user-defined characters do not show in the text"""
    first = read_bmp(os.path.join(d, f"{prefix}_{BOARDS[0]}.bmp"))[:29 * 16]
    for board in BOARDS[1:]:
        rows = read_bmp(os.path.join(d, f"{prefix}_{board}.bmp"))[:29 * 16]
        if rows != first:
            y = next(i for i, (a, b) in enumerate(zip(first, rows)) if a != b)
            bad.append(f"game: {board}'s picture is not the {BOARDS[0]}'s (from its row {y})")


def game_build(game):
    """The game's build.py, by its path (every game has one: not just "build")"""
    import importlib.util
    spec = importlib.util.spec_from_file_location(
        os.path.basename(game) + "_build", os.path.join(game, "build.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def check(d):
    import asm11
    import images
    build = game_build(GAME)
    os.makedirs(d, exist_ok=True)
    asm11.tool("cc11")
    images.build("xyloni")                      # (with cc11's run-time)
    out = os.path.join(d, "art")
    px = build.build(os.path.join(d, "gemfall.px"), [], quiet=True, out=out)
    held = build.build(os.path.join(d, "held.px"), ["DEBUG", f"FRAMES={HOLD}"], quiet=True,
                       out=out)
    short = build.build(os.path.join(d, "short.px"), ["DEBUG", "LIVES=1", "LAPSE=48"],
                        quiet=True, out=out)
    bad, info = [], []

    # the title
    shot = os.path.join(d, "title.bmp")
    lines = emulate(d, "tang9k", px, 4, shot=shot)
    for want in ("DIG FOR GEMS UNDER THE FALLING ROCKS", "HIGH SCORE 000000",
                 "ESC: BACK TO THE BASIC"):
        if not any(want in x for x in lines):
            bad.append(f"title: no {want!r}")
    n = count(read_bmp(shot), 11, 3 * 16, 8 * 16)          # (the logo's rows 3-7)
    if n < 2000:
        bad.append(f"title: the logo has {n} pixels of the gems' colour")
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
    lines = screens["tang9k"]
    m = re.match(r".(\d\d)\s+CAVE (\d\d)\s+(\d{6})\s+TIME (\d{3})", lines[0] if lines else "")
    if not m or int(m.group(3)) == 0:
        bad.append(f"game: the scoreboard is {lines[0] if lines else None!r}")
    else:
        info.append(f"cave {int(m.group(2))}, score {int(m.group(3))}")
    dbg = debug_line(lines)
    if not dbg or dbg["N"] == 0:
        bad.append(f"game: the counts are {dbg}")
    rows = read_bmp(os.path.join(d, "game_tang9k.bmp"))
    for what, colour, n0 in (("rock", 7, 3000), ("dirt", 4, 20000), ("gems", 11, 300)):
        n = count(rows, colour, 16, 29 * 16)
        if n < n0:
            bad.append(f"game: the {what} has {n} pixels")
        info.append(f"{what} {n}")
    with wave.open(os.path.join(d, "game.wav")) as w:
        rate, ch = w.getframerate(), w.getnchannels()
        vals = struct.unpack(f"<{w.getnframes() * ch}h", w.readframes(w.getnframes()))[::ch]
    t0 = next((i for i, v in enumerate(vals) if v), len(vals))     # (the sound's start)
    tune = peak(vals[t0:t0 + 5 * rate])
    play = peak(vals[t0 + 9 * rate:t0 + 30 * rate])
    for what, p in (("the title's tune", tune), ("the game", play)):
        if p < 3000:
            bad.append(f"sound: {what} peaks at {p}")
    info.append(f"tune {tune}, effects {play}")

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
          f"PASS: Gemfall (the title, the same game on {len(BOARDS)} boards, its end): "
          f"{', '.join(info)}")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "gemfall")) else 1)

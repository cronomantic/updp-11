"""cc11's optimizer on the games (test "games_opt", docs/cc11.md section 8):
each game of sw/games built by cc11 with -O0 (the generator without the
optimizer), the default and -Os, run on the emulator, playing by itself.

  - the text games (Gemfall, Crosstide, Salvo, Deepkeep), built with -D DEBUG
    and FRAMES=1800 (held at their frame 1800, 30 s), at 45 s; Stardrift,
    built with -D DEBUG, at 40 s; all on the Tang Nano 20K, the fastest;
  - the builds of a game give the same text screen (but the frames dropped,
    which each build has its own) and the same picture.

-O0 only for Gemfall and Crosstide, at 150 s (slower, their frames lag; on
the Tang Nano 9K Crosstide's play then parts, as its pilot sees the frames
dropped): with -O0 Deepkeep and Stardrift do not fit in the memory, and
Salvo's 41 KB of code would put libsys in page 5, libsys's window into the
extra memory (ld11 refuses it: it did not start). The others are compared
with -O and -Os.

A game plays by its frames, the same whatever the code's speed: a
difference is the code the optimizer made doing something else (it found
logo[r][c] taking the address of the outer access from the inner one, which
the other tests of cc11 did not). The frames dropped are printed for each
build: a measure of their speed.

  python sim/games_opt_check.py [GAME...]
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(ROOT, "tools"))

import gemfall_check  # noqa: E402  (game_build, read_bmp, emulate)

TEXT = ["gemfall", "crosstide", "salvo", "deepkeep", "coil", "rebound"]
GAMES = TEXT + ["stardrift"]
WITH_O0 = ["gemfall", "crosstide"]              # (the others too big with -O0)
BUILDS = [("O0", ["-O0"]), ("O", []), ("Os", ["-Os"])]
FRAME = re.compile(r"F(\d+)")
ROWS = 29 * 16                  # (the picture but its bottom line: the frames dropped)


def dropped(lines):
    """The frames dropped of -D DEBUG's line (G... F<n>), or None"""
    for x in lines:
        if re.match(r"G\d+", x):
            m = FRAME.search(x)
            return int(m.group(1)) if m else None
    return None


def run_game(d, game):
    """(bad, info) of one game"""
    build = gemfall_check.game_build(os.path.join(ROOT, "sw", "games", game))
    os.makedirs(d, exist_ok=True)
    board = "tang20k"
    if game in TEXT:
        seconds, defines = 45, ["DEBUG", "FRAMES=1800"]
    else:
        seconds, defines = 40, ["DEBUG"]
    out = os.path.join(d, "art")
    res = {}
    for name, flags in BUILDS:
        if name == "O0" and game not in WITH_O0:
            continue
        px = build.build(os.path.join(d, name + ".px"), defines, quiet=True, out=out, flags=flags)
        shot = os.path.join(d, name + ".bmp")
        # (-O0 is slow: its frames lag, held later; 150 s reaches frame 1800)
        lines = gemfall_check.emulate(d, board, px, 150 if name == "O0" else seconds, shot=shot)
        res[name] = (os.path.getsize(px), lines, gemfall_check.read_bmp(shot)[:ROWS])
    bad = []
    names = [n for n, _ in BUILDS if n in res]
    ref = names[0]
    text0 = [FRAME.sub("F", x) for x in res[ref][1]]
    for name in names[1:]:
        text = [FRAME.sub("F", x) for x in res[name][1]]
        if text != text0:
            k = next((i for i, (a, b) in enumerate(zip(text0, text)) if a != b), min(len(text0), len(text)))
            bad.append(f"{game}: the screen with -{name} is not -{ref}'s (line {k})")
        elif res[name][2] != res[ref][2]:
            y = next(i for i, (a, b) in enumerate(zip(res[ref][2], res[name][2])) if a != b)
            bad.append(f"{game}: the picture with -{name} is not -{ref}'s (from its row {y})")
    if not any(x.strip() for x in res[ref][1]):
        bad.append(f"{game}: an empty screen")
    info = ", ".join(f"-{n} {res[n][0]} bytes" + (f" {dropped(res[n][1])} dropped"
                                                  if dropped(res[n][1]) is not None else "")
                     for n in names)
    return bad, f"{game} ({board}): {info}"


def check(d, games=None):
    import asm11
    import images
    asm11.tool("cc11")
    for b in ("tang9k", "tang20k"):            # (cc11's run-time of the boards)
        images.build(b)
    bad = []
    for game in games or GAMES:
        b, info = run_game(os.path.join(d, game), game)
        print(("FAIL  " if b else "ok    ") + info, flush=True)
        bad += b
    for b in bad:
        print("  " + b)
    print("FAIL" if bad else f"PASS: the games with -O0, -O and -Os: the same screens ({len(games or GAMES)} games)")
    return not bad


if __name__ == "__main__":
    sys.exit(0 if check(os.path.join(HERE, "build", "games_opt"), sys.argv[1:] or None) else 1)

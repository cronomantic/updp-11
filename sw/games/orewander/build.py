"""Builds Orewander (docs/orewander.md): its art (tools/pixart.py) and the
executable (cc11), for the boards with a GPU (--needs gpu).

  python sw/games/orewander/build.py [-o FILE.px] [-D NAME[=VALUE]]...

The executable goes to build/games/orewander/orewander.px unless -o names
another. -D passes a macro to cc11:
  DEBUG       the bottom line shows the games, the ore, the cans, the tiles
              driven and the frames dropped
  FRAMES=n    the game stops at frame n and holds its screen until Esc
  FUEL=n      the fuel at the start (400)
  REFILL=n    a can's fuel (100), 4 less for each can before it, down to a third
  LAPSE=n     the autopilot lapses (cans + 2) times in n tiles (600)
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
COMMON = os.path.join(ROOT, "sw", "games", "common")
STARDRIFT = os.path.join(ROOT, "sw", "games", "stardrift")      # (its gpu.c)
CC11 = os.path.join(ROOT, "toolchain", "build", "cc11" + (".exe" if os.name == "nt" else ""))
SOURCES = ["orewander.c", "world.c", "pilot.c"]

sys.path.insert(0, os.path.join(ROOT, "tools"))
import pixart  # noqa: E402


def build(px=None, defines=(), png=None, quiet=False, out=None, flags=()):
    """Builds it, the generated art in out (build/games/orewander by default);
    returns the executable's path (raises on an error)."""
    out = out or os.path.join(ROOT, "build", "games", "orewander")
    os.makedirs(out, exist_ok=True)
    px = px or os.path.join(out, "orewander.px")
    art = ["--png", png] if png else []
    with open(os.devnull, "w") as null:
        stdout, sys.stdout = sys.stdout, null if quiet else sys.stdout
        try:
            if pixart.main([os.path.join(HERE, "art.txt"), "-o", os.path.join(out, "art")] + art):
                raise RuntimeError("pixart failed")
        finally:
            sys.stdout = stdout
    cmd = [CC11] + list(flags) + ["--board", "tang20k", "--needs", "gpu", "-I", out, "-I", HERE,
                                  "-I", COMMON, "-I", STARDRIFT, "-o", px]
    cmd += [f"-D{d}" for d in defines]
    cmd += [os.path.join(HERE, s) for s in SOURCES]
    cmd += [os.path.join(COMMON, "textgame.c"), os.path.join(STARDRIFT, "gpu.c"),
            os.path.join(out, "art.c")]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(f"cc11 failed:\n{r.stdout}{r.stderr}")
    if not quiet:
        print(f"{px}: {os.path.getsize(px)} bytes")
    return px


def main(argv=None):
    ap = argparse.ArgumentParser(description="Builds Orewander.")
    ap.add_argument("-o", "--output", help="the executable (.px)")
    ap.add_argument("-D", dest="defines", action="append", default=[], metavar="NAME[=VALUE]")
    ap.add_argument("--png", help="a picture of the sheet")
    a = ap.parse_args(argv)
    try:
        build(a.output, a.defines, a.png)
    except RuntimeError as e:
        print(e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

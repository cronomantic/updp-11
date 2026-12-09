"""Builds Stardrift: its art (tools/pixart.py) and the executable (cc11).

Usage:
  python sw/games/stardrift/build.py [-o FILE.px] [-D NAME=VALUE]... [--png SHEET.png]

The executable goes to build/games/stardrift/stardrift.px unless -o names
another; the generated art.c and art.h go to build/games/stardrift. -D passes
a macro to cc11:
  DEBUG       the line above the bottom shows the games played, the deaths by
              cause, the level and the frames dropped
  FRAMES=n    the game ends after n frames
  LIVES=n     ships a game (3)
  LAPSE=n     the autopilot lapses (level + 2) times in n frames (2048)
"""

import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
OUT = os.path.join(ROOT, "build", "games", "stardrift")
CC11 = os.path.join(ROOT, "toolchain", "build", "cc11" + (".exe" if os.name == "nt" else ""))
SOURCES = ["stardrift.c", "terrain.c", "player.c", "pilot.c", "enemy.c", "sfx.c", "gpu.c"]

sys.path.insert(0, os.path.join(ROOT, "tools"))
import pixart  # noqa: E402


def build(px=None, defines=(), png=None, quiet=False, out=OUT, flags=()):
    """Builds it, the generated art in out, with cc11's options flags (-O0,
    -Os) if any; returns the executable's path (raises on an error)."""
    os.makedirs(out, exist_ok=True)
    px = px or os.path.join(out, "stardrift.px")
    art = ["--png", png] if png else []
    if pixart.main([os.path.join(HERE, "art.txt"), "-o", os.path.join(out, "art")] + art):
        raise RuntimeError("pixart failed")
    cmd = [CC11] + list(flags) + ["--board", "tang20k", "--needs", "gpu,audio", "-I", out, "-I", HERE,
           "-o", px] + [f"-D{d}" for d in defines]
    cmd += [os.path.join(HERE, s) for s in SOURCES] + [os.path.join(out, "art.c")]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(f"cc11 failed:\n{r.stdout}{r.stderr}")
    if not quiet:
        print(f"{px}: {os.path.getsize(px)} bytes")
    return px


def main(argv=None):
    ap = argparse.ArgumentParser(description="Builds Stardrift.")
    ap.add_argument("-o", dest="px")
    ap.add_argument("-D", dest="defines", action="append", default=[])
    ap.add_argument("--png")
    a = ap.parse_args(argv)
    try:
        build(a.px, a.defines, a.png)
    except (RuntimeError, OSError) as e:
        print(f"build: {e}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

"""Builds Reel (docs/reel.md): build/demos/reel/reel.px, for the boards with
a GPU (the Tang Nano 20K and the Tang Primer 20K: --needs gpu).

  python sw/demos/reel/build.py [-o FILE.px] [-D NAME[=VALUE]]...

-D passes a macro to cc11:
  DEBUG       the line of the frame shown also has the frames shown (S) and
              the screen's frames dropped (F)
  SHOWN=n     the film stops after its n-th frame shown, and holds until Esc
  REEL=n      the frames wanted (64)
"""
import argparse
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
COMMON = os.path.join(ROOT, "sw", "games", "common")
CC11 = os.path.join(ROOT, "toolchain", "build", "cc11" + (".exe" if os.name == "nt" else ""))


def build(px=None, defines=(), quiet=False, flags=()):
    """Builds it; returns the executable's path (raises on an error)."""
    out = os.path.join(ROOT, "build", "demos", "reel")
    os.makedirs(out, exist_ok=True)
    px = px or os.path.join(out, "reel.px")
    cmd = [CC11] + list(flags) + ["--board", "tang20k", "--needs", "gpu", "-I", COMMON,
                                  "-o", px] + [f"-D{d}" for d in defines]
    cmd += [os.path.join(HERE, "reel.c"), os.path.join(COMMON, "textgame.c")]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(f"cc11 failed:\n{r.stdout}{r.stderr}")
    if not quiet:
        print(f"{px}: {os.path.getsize(px)} bytes")
    return px


def main(argv=None):
    ap = argparse.ArgumentParser(description="Builds Reel.")
    ap.add_argument("-o", "--output", help="the executable (.px)")
    ap.add_argument("-D", dest="defines", action="append", default=[], metavar="NAME[=VALUE]")
    a = ap.parse_args(argv)
    try:
        build(a.output, a.defines)
    except RuntimeError as e:
        print(e, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

"""Builds a text-screen game (sw/games/<game>): its art.txt into C tables
(tools/pixart.py), then the executable with cc11, with the common library
(textgame.c) and, by default, for every board: no --needs, so the loader
takes it on the Tang Nano 9K and 20K and the Tang Primer 20K alike.

A game's build.py calls build() with its sources, and main() for its command
line: -o FILE.px names the executable, -D NAME[=VALUE] passes a macro to
cc11 (again for more), --png PICTURE draws the characters.
"""
import argparse
import contextlib
import io
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
CC11 = os.path.join(ROOT, "toolchain", "build", "cc11" + (".exe" if os.name == "nt" else ""))
BOARD = "tang9k"                # (the libraries of the board with the least)

sys.path.insert(0, os.path.join(ROOT, "tools"))
import pixart  # noqa: E402


def build(game_dir, sources, px=None, defines=(), png=None, quiet=False, out=None, flags=(), banks=()):
    """Builds it, the generated art in out (build/games/<game> by default),
    with cc11's options flags (-O0, -Os) if any; banks: the files whose code
    goes to bank 1, 2... (cc11 --bank), a list of each, textgame.c among them;
    returns the executable's path (raises on an error)."""
    name = os.path.basename(os.path.normpath(game_dir))
    out = out or os.path.join(ROOT, "build", "games", name)
    os.makedirs(out, exist_ok=True)
    px = px or os.path.join(out, name + ".px")
    art = ["--png", png] if png else []
    said = io.StringIO()
    with contextlib.redirect_stdout(said) if quiet else contextlib.nullcontext():
        if pixart.main([os.path.join(game_dir, "art.txt"), "-o", os.path.join(out, "art")] + art):
            raise RuntimeError("pixart failed")
    cmd = [CC11] + list(flags) + ["--board", BOARD, "-I", out, "-I", game_dir, "-I", HERE, "-o", px]
    cmd += [f"-D{d}" for d in defines]
    path = {s: os.path.join(game_dir, s) for s in sources}
    path["textgame.c"] = os.path.join(HERE, "textgame.c")
    cmd += [p for s, p in path.items() if not any(s in b for b in banks)] + [os.path.join(out, "art.c")]
    for n, b in enumerate(banks, 1):
        cmd += ["--bank", str(n)] + [path[s] for s in b]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode:
        raise RuntimeError(f"cc11 failed:\n{r.stdout}{r.stderr}")
    if not quiet:
        print(f"{px}: {os.path.getsize(px)} bytes")
    return px


def main(game_dir, sources, argv=None):
    ap = argparse.ArgumentParser(description=f"Builds {os.path.basename(game_dir)}.")
    ap.add_argument("-o", "--output", help="the executable (.px)")
    ap.add_argument("-D", dest="defines", action="append", default=[], metavar="NAME[=VALUE]")
    ap.add_argument("--png", help="a picture of the characters")
    a = ap.parse_args(argv)
    try:
        build(game_dir, sources, a.output, a.defines, a.png)
    except RuntimeError as e:
        print(e, file=sys.stderr)
        return 1
    return 0

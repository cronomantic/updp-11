"""Builds Salvo (sw/games/common/gamebuild.py): build/games/salvo/salvo.px,
for every board.

  python sw/games/salvo/build.py [-o FILE.px] [-D NAME[=VALUE]]...
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "common"))
import gamebuild  # noqa: E402

SOURCES = ["salvo.c", "field.c", "terrain.c", "tanks.c", "shell.c", "gunner.c"]
# with -O0 the code does not fit under libsys's window: in banks of 8 KB; salvo.c (9 KB) stays
O0_BANKS = [["field.c", "terrain.c"], ["shell.c"], ["tanks.c", "gunner.c"]]


def build(px=None, defines=(), png=None, quiet=False, out=None, flags=()):
    return gamebuild.build(HERE, SOURCES, px, defines, png, quiet, out, flags,
                           O0_BANKS if "-O0" in flags else ())


if __name__ == "__main__":
    sys.exit(gamebuild.main(HERE, SOURCES))

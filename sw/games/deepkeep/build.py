"""Builds Deepkeep (sw/games/common/gamebuild.py): build/games/deepkeep/deepkeep.px,
for every board.

  python sw/games/deepkeep/build.py [-o FILE.px] [-D NAME[=VALUE]]...
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "common"))
import gamebuild  # noqa: E402

SOURCES = ["deepkeep.c", "floor.c", "hero.c", "pilot.c", "monsters.c"]


def build(px=None, defines=(), png=None, quiet=False, out=None, flags=()):
    return gamebuild.build(HERE, SOURCES, px, defines, png, quiet, out, flags)


if __name__ == "__main__":
    sys.exit(gamebuild.main(HERE, SOURCES))

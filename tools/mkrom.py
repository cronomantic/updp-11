"""Assembles a program and generates the initialization files of a ROM.

Usage:
  python tools/mkrom.py source.s base words output
    base      ROM address (octal, or hex with 0x), e.g. 174000
    words     ROM size in words, e.g. 512
    output    prefix: <output>_lo.hex and <output>_hi.hex are written

Each file has one line per word (low byte / high byte in hex), in the
format updp11_wb_ram expects ($readmemh). Complains if the program does not
fit in the ROM.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asm11 import Assembler, parse_number  # noqa: E402


def build(src_path, base, words, out_prefix, include_dirs=()):
    text = open(src_path, encoding="utf-8").read()
    asm = Assembler(include_dirs)
    image, sym = asm.run(text, src_path)
    asm.write_listing(out_prefix + ".lst")
    rom = [0] * words
    used = 0
    for a, w in image.items():
        off = (a - base) // 2
        if not 0 <= off < words:
            raise SystemExit(f"{src_path}: word at {a:06o} ({a:04X}) outside the ROM")
        rom[off] = w
        used = max(used, off + 1)
    with open(out_prefix + "_lo.hex", "w") as lo, open(out_prefix + "_hi.hex", "w") as hi:
        for w in rom:
            lo.write(f"{w & 0xFF:02x}\n")
            hi.write(f"{w >> 8:02x}\n")
    return used, sym


if __name__ == "__main__":
    src, base, words, out = sys.argv[1:5]
    used, _ = build(src, parse_number(base), int(words), out)
    print(f"{src}: {used} of {words} words -> {out}_lo.hex, {out}_hi.hex")

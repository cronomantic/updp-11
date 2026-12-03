"""Firmware image for the flash of a board (sw/monitor/xyloni.s).

The ROM reads it from the flash on CS1 of the SPI, at the address of the SoC
description ([flash] firmware: 0x200000 on the Xyloni, FL_FW; 0 on the Tang
Nano 9K):
  +0  FW_MAG (050165, "uP")      +6  entry point
  +2  load address                +10 sum of the words (modulo 2^16)
  +4  number of words             +12 the words
All in 16-bit words, low byte first.

  image(words, entry) -> bytes   (words: {address: word}, contiguous or not:
                                   gaps between the first and last are filled with 0)
  layout(board) -> Layout         the flash of socs/<board>.toml: size, firmware,
                                   first slot and slots (the files of the firmware)
"""
import os
from collections import namedtuple

FL_FW = 0x200000                # the Xyloni's
FW_MAG = 0o050165
BOARDS = ("xyloni", "tang9k", "tang20k", "primer20k")   # the boards with a flash ([flash] in their description)

Layout = namedtuple("Layout", "size fw slots nslots")


def layout(board="xyloni"):
    import socgen
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
    s = socgen.Soc(os.path.join(root, "socs", board + ".toml"))
    if not s.flash:
        raise ValueError(f"{board}: its description has no [flash]")
    return Layout(s.fl_size, s.fl_fw, s.fl_slots, s.fl_nslots)


def image(words, entry):
    if not words:
        raise ValueError("empty firmware")
    lo, hi = min(words), max(words)
    data = [words.get(a, 0) for a in range(lo, hi + 2, 2)]
    head = [FW_MAG, lo, len(data), entry, sum(data) & 0xFFFF]
    out = bytearray()
    for w in head + data:
        out += bytes((w & 0xFF, w >> 8))
    return bytes(out)

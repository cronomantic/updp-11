"""Firmware image for the Xyloni flash (sw/monitor/xyloni.s).

The Xyloni ROM reads it from the configuration flash, at FL_FW (0x200000):
  +0  FW_MAG (050165, "uP")      +6  entry point
  +2  load address                +10 sum of the words (modulo 2^16)
  +4  number of words             +12 the words
All in 16-bit words, low byte first.

  image(words, entry) -> bytes   (words: {address: word}, contiguous or not:
                                   gaps between the first and last are filled with 0)
"""

FL_FW = 0x200000
FW_MAG = 0o050165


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

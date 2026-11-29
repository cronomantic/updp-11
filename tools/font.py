"""Converts the 8x8 font (sw/font/font8x8.txt) into the character ROM.

Usage:
  python tools/font.py [font.txt] [-o output.hex] [--png sample.png]

The font is text: for each character, a line "hex_code name" and 8 rows of
8 dots ('#' on, '.' off), top to bottom; the leftmost dot is bit 7. Lines
starting with ';' are comments; missing characters come out blank.

Output: 2,048 bytes in hexadecimal, one per line (character x 8 + row), for
$readmemh and the updp11_vga block RAM. With --png, a sample of the 256
characters in a 16 x 16 grid (each dot, 3 x 3 pixels).
"""
import argparse
import os
import struct
import sys
import zlib

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
FONT = os.path.join(ROOT, "sw", "font", "font8x8.txt")


class FontError(Exception):
    pass


def read(path=FONT):
    """Returns (2,048 bytes, {code: name})."""
    data = bytearray(2048)
    names = {}
    lines = open(path, encoding="utf-8").read().splitlines()
    i = 0
    while i < len(lines):
        ln = lines[i].strip()
        i += 1
        if not ln or ln.startswith(";"):
            continue
        head = ln.split(None, 1)
        try:
            code = int(head[0], 16)
        except ValueError:
            raise FontError(f"line {i}: expected \"code name\": {ln}") from None
        if not 0 <= code <= 255 or code in names:
            raise FontError(f"line {i}: code {head[0]} invalid or duplicate")
        names[code] = head[1] if len(head) > 1 else ""
        for r in range(8):
            if i >= len(lines):
                raise FontError(f"character {code:02X}: missing rows")
            row = lines[i].strip()
            i += 1
            if len(row) != 8 or set(row) - {"#", "."}:
                raise FontError(f"line {i}: a row is 8 '#' or '.': {row!r}")
            data[code * 8 + r] = int(row.replace("#", "1").replace(".", "0"), 2)
    return bytes(data), names


def png(path, data, scale=3, gap=2):
    """Sample of the 256 characters in a 16 x 16 grid (grayscale)."""
    cw = 8 * scale + gap
    w = h = 16 * cw + gap
    img = [[96] * w for _ in range(h)]
    for c in range(256):
        ox, oy = gap + (c % 16) * cw, gap + (c // 16) * cw
        for r in range(8):
            bits = data[c * 8 + r]
            for x in range(8):
                v = 255 if bits & (0x80 >> x) else 0
                for dy in range(scale):
                    for dx in range(scale):
                        img[oy + r * scale + dy][ox + x * scale + dx] = v
    raw = b"".join(b"\x00" + bytes(row) for row in img)

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 0, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


def write_hex(path, data):
    with open(path, "w", newline="\n") as f:
        f.write("".join(f"{b:02x}\n" for b in data))


def main(argv=None):
    ap = argparse.ArgumentParser(description="8x8 font -> character ROM")
    ap.add_argument("font", nargs="?", default=FONT)
    ap.add_argument("-o", "--output", help="hex file (default: font.hex next to the font)")
    ap.add_argument("--png", help="sample of the 256 characters")
    a = ap.parse_args(argv)
    try:
        data, names = read(a.font)
    except FontError as e:
        sys.exit(f"{a.font}: {e}")
    out = a.output or os.path.join(os.path.dirname(a.font), "font.hex")
    write_hex(out, data)
    print(f"{a.font}: {len(names)} characters -> {out}")
    if a.png:
        png(a.png, data)
        print(f"sample: {a.png}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

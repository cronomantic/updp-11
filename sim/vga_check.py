"""Check of the VGA output (test "vga", tb_updp11_vga.v).

gen(dir): the font (sw/font/font8x8.txt) in dir/font.hex.
check(dir): takes the syncs from vga_samples.txt ({hs, vs, r, g, b} per pixel,
two frames) and checks the 640x480 at 60 Hz timing (800-pixel line, 96-pixel
pulse; 525-line frame, 2-line pulse; both active low); rebuilds the frame from
them (back porches of 48 pixels and 33 lines) and compares it pixel by pixel
with what the font, the user characters (vga_user.txt: codes C0-FF, with UCH
set) and vga_screen.txt should give; outside the visible area, black. Leaves
a capture in dir/vga.png. (The file names are the ones tb_updp11_vga.v writes.)
"""
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import font  # noqa: E402

W, H, HT, VT = 640, 480, 800, 525
HSW, HBP, VSW, VBP = 96, 48, 2, 33

# CGA-like palette in 2-bit RGB (the one in updp11_vga.v)
PAL = [0b000000, 0b000010, 0b001000, 0b001010, 0b100000, 0b100010, 0b100100, 0b101010,
       0b010101, 0b010111, 0b011101, 0b011111, 0b110101, 0b110111, 0b111101, 0b111111]


def gen(d):
    os.makedirs(d, exist_ok=True)
    data, _ = font.read()
    font.write_hex(os.path.join(d, "font.hex"), data)
    return []


def falling(sig):
    return [i for i in range(1, len(sig)) if sig[i - 1] and not sig[i]]


def png(path, img):
    raw = b"".join(b"\x00" + bytes(v for p in row for v in
                                   (((p >> 4) & 3) * 85, ((p >> 2) & 3) * 85, (p & 3) * 85))
                   for row in img)

    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


def check(d):
    try:
        s = [int(x, 16) for x in open(os.path.join(d, "vga_samples.txt")).read().split()]
        scr = [int(x, 16) for x in open(os.path.join(d, "vga_screen.txt")).read().split()]
    except OSError as e:
        print(f"FAIL: VGA: {e}")
        return False
    glyphs, _ = font.read()
    # User characters (UCH set during the capture): codes C0-FF, from the RAM
    up = os.path.join(d, "vga_user.txt")
    user = [int(x, 16) for x in open(up).read().split()] if os.path.isfile(up) else None
    hs = [(v >> 7) & 1 for v in s]
    vs = [(v >> 6) & 1 for v in s]
    rgb = [v & 0o77 for v in s]
    errs = []

    hf = falling(hs)
    if len(hf) < 600 or any(b - a != HT for a, b in zip(hf, hf[1:])):
        errs.append("line period is not 800")
    elif any(hs[i:i + HSW] != [0] * HSW or hs[i + HSW] != 1 for i in hf[:-1]):
        errs.append("horizontal sync pulse is not 96")
    vf = falling(vs)
    if len(vf) < 1 or (len(vf) > 1 and vf[1] - vf[0] != HT * VT):
        errs.append("frame period is not 525 lines")
    if errs:
        print("FAIL: VGA: " + "; ".join(errs))
        return False
    v0 = vf[0]
    if vs[v0:v0 + VSW * HT] != [0] * (VSW * HT) or vs[v0 + VSW * HT] != 1:
        print("FAIL: VGA: vertical sync pulse is not 2 lines")
        return False
    # The vertical sync falls at the start of a line: each line starts 96 + 48
    # pixels after the horizontal sync of the previous one falls
    if any((h + HSW + HBP - v0) % HT for h in hf):
        print("FAIL: VGA: the horizontal sync does not fall 144 pixels before each line")
        return False
    top = v0 + (VSW + VBP) * HT                 # first visible line
    if top + VT * HT > len(s):
        print("FAIL: VGA: there is no whole frame after the vertical sync")
        return False
    img = [[0] * W for _ in range(H)]
    bad = 0
    first = None
    for y in range(H):
        base = top + y * HT
        for x in range(W):
            i = base + x
            if i >= len(rgb):
                print("FAIL: VGA: missing samples")
                return False
            got = rgb[i]
            img[y][x] = got
            w = scr[(y // 16) * 40 + x // 16]
            code, col = w & 0xFF, w >> 8
            if user is not None and code >= 0xC0:
                row = user[(code - 0xC0) * 8 + (y % 16) // 2]
            else:
                row = glyphs[code * 8 + (y % 16) // 2]
            dot = (row >> (7 - (x % 16) // 2)) & 1
            want = PAL[(col & 15) if dot else (col >> 4)]
            if got != want:
                bad += 1
                if first is None:
                    first = (x, y, got, want)
    # Outside the visible area: black
    dark = 0
    for y in range(VT):
        for x in range(HT):
            if y < H and x < W:
                continue
            i = top + y * HT + x
            if i < len(rgb) and rgb[i] != 0:
                dark += 1
    png(os.path.join(d, "vga.png"), img)
    if bad or dark:
        msg = []
        if bad:
            x, y, got, want = first
            msg.append(f"{bad} pixels differ (the first at {x},{y}: {got:02o}, "
                       f"expected {want:02o})")
        if dark:
            msg.append(f"{dark} pixels lit outside the visible area")
        print("FAIL: VGA: " + "; ".join(msg))
        return False
    print(f"PASS: VGA 640x480 at 60 Hz, 40x30 characters: {W * H} pixels match; "
          f"capture in {os.path.join(d, 'vga.png')}")
    return True

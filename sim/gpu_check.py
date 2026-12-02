"""Check of the GPU's picture (test "gpu", tb_updp11_gpu.v).

gen(dir): the font (sw/font/font8x8.txt) in dir/font.hex.
check(dir): rebuilds three frames from gpu_frames.txt ({hs, vs, r, g, b} per
pixel, from a vertical sync), with the VGA's geometry (as sim/vga_check.py),
and compares every pixel with what the VRAM, the palette and the text over it
(what tb_updp11_gpu.v put in them) should give: the text where it is not
transparent (its background TCOL with TRN), else the bitmap from (DISPX, DISPY),
each pixel doubled; black outside the visible area. Leaves dir/gpu_<n>.png.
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
# the text's colours (updp11_vga), 2 bits a component
CGA = [0b000000, 0b000010, 0b001000, 0b001010, 0b100000, 0b100010, 0b100100, 0b101010,
       0b010101, 0b010111, 0b011101, 0b011111, 0b110101, 0b110111, 0b111101, 0b111111]
# (DISPX, DISPY, TCOL) of each dumped frame
FRAMES = [(3, 5, 0), (3, 5, 0), (8, 2, 8)]


def vram(x, y):
    return ((x * 7) ^ (y * 13) ^ (x >> 3)) & 0xFF


def palette(i):
    return (i * 0x9E37 + 0x1234) & 0x7FFF


def screen(i):
    k = i % 5
    bg = (0, 0, 8, 1, 6)[k]
    return 0x20 + (i * 7) % 95, (bg << 4) | (i % 16)


def c2(c6):
    """2-bit components to 24-bit RGB (each repeated)."""
    out = 0
    for sh in (4, 2, 0):
        v = (c6 >> sh) & 3
        out = (out << 8) | (v * 0x55)
    return out


def c15(p):
    out = 0
    for sh in (10, 5, 0):
        v = (p >> sh) & 31
        out = (out << 8) | ((v << 3) | (v >> 2))
    return out


def gen(d):
    os.makedirs(d, exist_ok=True)
    data, _ = font.read()
    font.write_hex(os.path.join(d, "font.hex"), data)
    return []


def falling(sig):
    return [i for i in range(1, len(sig)) if sig[i - 1] and not sig[i]]


def png(path, img):
    raw = b"".join(b"\x00" + bytes(v for p in row for v in ((p >> 16) & 255, (p >> 8) & 255, p & 255))
                   for row in img)

    def chunk(t, dd):
        return struct.pack(">I", len(dd)) + t + dd + struct.pack(">I", zlib.crc32(t + dd) & 0xFFFFFFFF)

    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", W, H, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


def check(d):
    try:
        s = [int(x, 16) for x in open(os.path.join(d, "gpu_frames.txt")).read().split()]
    except OSError as e:
        print(f"FAIL: gpu: {e}")
        return False
    glyphs, _ = font.read()
    hs = [(v >> 25) & 1 for v in s]
    vs = [(v >> 24) & 1 for v in s]
    rgb = [v & 0xFFFFFF for v in s]
    vf = falling(vs)
    hf = falling(hs)
    if len(vf) < 3 or any(b - a != HT * VT for a, b in zip(vf, vf[1:])):
        print(f"FAIL: gpu: {len(vf)} vertical syncs, or not 525 lines apart")
        return False
    if any((h + HSW + HBP - vf[0]) % HT for h in hf):
        print("FAIL: gpu: the horizontal sync does not fall 144 pixels before each line")
        return False
    ok = True
    for f, (dx, dy, tcol) in enumerate(FRAMES):
        top = vf[f] + (VSW + VBP) * HT
        if top + VT * HT > len(rgb) + (VSW + VBP) * HT:
            print(f"FAIL: gpu: frame {f} is not whole")
            return False
        img = [[0] * W for _ in range(H)]
        bad, dark, first = 0, 0, None
        ntext = nbmp = 0
        for y in range(H):
            for x in range(W):
                got = rgb[top + y * HT + x]
                img[y][x] = got
                code, col = screen((y // 16) * 40 + x // 16)
                row = glyphs[code * 8 + (y % 16) // 2]
                dot = (row >> (7 - (x % 16) // 2)) & 1
                bg = col >> 4
                if not dot and bg == tcol:
                    want = c15(palette(vram(dx + x // 2, dy + y // 2)))
                    nbmp += 1
                else:
                    want = c2(CGA[(col & 15) if dot else bg])
                    ntext += 1
                if got != want:
                    bad += 1
                    if first is None:
                        first = (x, y, got, want)
        for y in range(VT):
            for x in range(HT):
                if y < H and x < W:
                    continue
                i = top + y * HT + x
                if i < len(rgb) and rgb[i] != 0:
                    dark += 1
        png(os.path.join(d, f"gpu_{f}.png"), img)
        if bad or dark:
            msg = []
            if bad:
                x, y, got, want = first
                msg.append(f"{bad} pixels differ (the first at {x},{y}: {got:06x}, expected {want:06x})")
            if dark:
                msg.append(f"{dark} pixels lit outside the visible area")
            print(f"FAIL: gpu frame {f}: " + "; ".join(msg))
            ok = False
        else:
            print(f"frame {f}: DISPX {dx}, DISPY {dy}, TCOL {tcol}: {W * H} pixels match "
                  f"({nbmp} of the bitmap, {ntext} of the text)")
    if ok:
        print(f"PASS: gpu picture, 3 frames; captures in {os.path.join(d, 'gpu_0.png')} ...")
    return ok

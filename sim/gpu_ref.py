"""Reference model of the GPU's blitter (updp11_gpu), and random command streams.

The VRAM: 2 MB, a two-dimensional space of 2048 x 1024 bytes (pixel x, y is
byte y * 2048 + x); reads of a source row go on linearly (a row past x 2047
continues on the next line), destinations are clipped to the CLIP rectangle
(inclusive, after a reset the whole VRAM) and their x and y are signed 16-bit
numbers; source x and y are unsigned (11 and 10 bits).

Commands: a header word (bits 7-0 the code, 15-8 options) and its parameters:
  00 NOP
  01 CLIP x0, y0, x1, y1
  02 FILL x, y, w, h, colour
  03 BLIT sx, sy, dx, dy, w, h         options: 8 T (colour 0 transparent),
                                        9 FH (horizontal flip), 10 FV (vertical)
  04 LINE x0, y0, x1, y1, colour       (Bresenham, both ends)
  05 PSET x, y, colour
  06 TILEMAP mx, my, sx, sy, dx, dy, w, h, ox, oy   option 8: tiles of 16 x 16
        (else 8 x 8); the map: 16-bit entries (low byte first) from (mx, my),
        a row of the map per VRAM line; entry: 9-0 tile, 10 FH, 11 FV, 12 T;
        tile n is at (sx + (n % 32) * ts, sy + (n / 32) * ts) in the sheet;
        (ox, oy): where the rectangle (dx, dy, w, h) starts in the map, in pixels
  07 WRITE x, y, w, h, then h * ceil(w / 2) words: the pixels, two a word,
        low byte first, each row starting on a word
  08 DMAIN a0, a1, x, y, w, h: w x h bytes from the CPU's RAM at physical
        address (a1 & 127) << 16 | a0, one row after the other, to the VRAM at
        (x, y) (destination, clipped)
  09 DMAOUT a0, a1, x, y, w, h: the VRAM's rectangle (x, y unsigned, as a
        BLIT's source) to the RAM, the same way (not clipped)
  0A SHOW x, y                         (the screen from the next retrace)
  0B WAITVBL
  0C FENCE label
  other codes: as NOP
Each row is read whole before it is written (BLIT within one area: rows top to
bottom).
"""
import random

NPAR = {0: 0, 1: 4, 2: 5, 3: 6, 4: 5, 5: 3, 6: 10, 7: 4, 8: 6, 9: 6, 10: 2, 11: 0, 12: 1}


def s16(v):
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


class GPURef:
    def __init__(self, vram=None, ram=None):
        self.v = bytearray(vram) if vram is not None else bytearray(2 << 20)
        self.ram = bytearray(ram) if ram is not None else bytearray(8 << 20)   # the CPU's
        self.ram_mask = len(self.ram) - 1
        self.clip = (0, 0, 2047, 1023)
        self.disp = (0, 0)
        self.fence = 0

    # ---- primitives
    def put(self, x, y, c, clip):
        x0, y0, x1, y1 = clip
        if x0 <= x <= x1 and y0 <= y <= y1:
            self.v[y * 2048 + x] = c & 0xFF

    def row(self, lin, w):
        return [self.v[(lin + j) & 0x1FFFFF] for j in range(w)]

    def blit(self, sx, sy, dx, dy, w, h, t, fh, fv, clip):
        for i in range(h):
            si = h - 1 - i if fv else i
            src = self.row(((sy + si) & 1023) * 2048 + sx, w)
            for j in range(w):
                c = src[w - 1 - j if fh else j]
                if t and c == 0:
                    continue
                self.put(dx + j, dy + i, c, clip)

    def line(self, x0, y0, x1, y1, c):
        dx, sx = abs(x1 - x0), 1 if x0 < x1 else -1
        dy, sy = -abs(y1 - y0), 1 if y0 < y1 else -1
        err = dx + dy
        while True:
            self.put(x0, y0, c, self.clip)
            if x0 == x1 and y0 == y1:
                break
            e2 = 2 * err
            if e2 >= dy:
                err += dy
                x0 += sx
            if e2 <= dx:
                err += dx
                y0 += sy

    # ---- a command stream (16-bit words)
    def run(self, words):
        i = 0
        while i < len(words):
            hdr = words[i]
            op, opt = hdr & 0xFF, hdr >> 8
            n = NPAR.get(op, 0)
            p = words[i + 1:i + 1 + n]
            i += 1 + n
            if op == 1:
                self.clip = (p[0] & 2047, p[1] & 1023, p[2] & 2047, p[3] & 1023)
            elif op == 2:
                x, y = s16(p[0]), s16(p[1])
                for yy in range(y, y + p[3]):
                    for xx in range(x, x + p[2]):
                        self.put(xx, yy, p[4], self.clip)
            elif op == 3:
                self.blit(p[0] & 2047, p[1] & 1023, s16(p[2]), s16(p[3]), p[4], p[5],
                          opt & 1, opt & 2, opt & 4, self.clip)
            elif op == 4:
                self.line(s16(p[0]), s16(p[1]), s16(p[2]), s16(p[3]), p[4])
            elif op == 5:
                self.put(s16(p[0]), s16(p[1]), p[2], self.clip)
            elif op == 6:
                self.tilemap(p, 16 if opt & 1 else 8)
            elif op == 7:
                x, y, w, h = s16(p[0]), s16(p[1]), p[2], p[3]
                per = (w + 1) // 2
                data = words[i:i + h * per]
                i += h * per
                for yy in range(h):
                    for j in range(w):
                        wd = data[yy * per + j // 2]
                        self.put(x + j, y + yy, (wd >> (8 * (j & 1))) & 0xFF, self.clip)
            elif op == 8:
                a, x, y, w, h = ((p[1] & 127) << 16) | p[0], s16(p[2]), s16(p[3]), p[4], p[5]
                for yy in range(h):
                    for j in range(w):
                        self.put(x + j, y + yy, self.ram[(a + yy * w + j) & self.ram_mask], self.clip)
            elif op == 9:
                a, x, y, w, h = ((p[1] & 127) << 16) | p[0], p[2] & 2047, p[3] & 1023, p[4], p[5]
                for yy in range(h):
                    src = self.row(((y + yy) & 1023) * 2048 + x, w)
                    for j in range(w):
                        self.ram[(a + yy * w + j) & self.ram_mask] = src[j]
            elif op == 10:
                self.disp = (p[0] & 2047, p[1] & 1023)
            elif op == 12:
                self.fence = p[0]

    def tilemap(self, p, ts):
        mx, my, sx, sy = p[0] & 2047, p[1] & 1023, p[2] & 2047, p[3] & 1023
        dx, dy, w, h, ox, oy = s16(p[4]), s16(p[5]), p[6], p[7], p[8], p[9]
        if w == 0 or h == 0:
            return
        cx0, cy0, cx1, cy1 = self.clip
        clip = (max(cx0, dx), max(cy0, dy), min(cx1, dx + w - 1), min(cy1, dy + h - 1))
        for r in range(oy // ts, (oy + h - 1) // ts + 1):
            for c in range(ox // ts, (ox + w - 1) // ts + 1):
                a = (((my + r) & 1023) * 2048 + mx + 2 * c) & 0x1FFFFF
                e = self.v[a] | (self.v[(a + 1) & 0x1FFFFF] << 8)
                n = e & 1023
                self.blit((sx + (n % 32) * ts) & 2047, (sy + (n // 32) * ts) & 1023,
                          dx + c * ts - ox, dy + r * ts - oy, ts, ts,
                          e & 0x1000, e & 0x400, e & 0x800, clip)


# ---------------------------------------------------------------- random streams
def stream(seed, n, dma=False, dma_lo=0):
    """n random commands (as words) over the area x 0-639, y 0-479 of the VRAM, with
    sources and maps in the same area, coordinates past the edges and clips."""
    rnd = random.Random(seed)
    w = []

    def xy(lo=-40, hix=680, hiy=520):
        return rnd.randint(lo, hix) & 0xFFFF, rnd.randint(lo, hiy) & 0xFFFF

    for _ in range(n):
        k = rnd.choice("CFFBBBBLLPTTWNSEDO" if dma else "CFFBBBBLLPTTWNSE")
        if k == "C":
            x0, y0 = rnd.randint(0, 600), rnd.randint(0, 440)
            if rnd.random() < 0.3:
                w += [1, 0, 0, 2047, 1023]
            else:
                w += [1, x0, y0, x0 + rnd.randint(0, 300), y0 + rnd.randint(0, 200)]
        elif k == "F":
            x, y = xy()
            w += [2, x, y, rnd.randint(0, 200), rnd.randint(0, 60), rnd.randint(0, 255)]
        elif k == "B":
            x, y = xy()
            opt = rnd.randint(0, 7)
            bw = rnd.choice([1, 2, 3, 5, 8, 16, 17, 32, 64, rnd.randint(1, 330)])
            bh = rnd.choice([1, 8, 16, rnd.randint(1, 40)])
            w += [3 | (opt << 8), rnd.randint(0, 600), rnd.randint(0, 460), x, y, bw, bh]
        elif k == "L":
            w += [4, *xy(), *xy(), rnd.randint(0, 255)]
        elif k == "P":
            w += [5, *xy(), rnd.randint(0, 255)]
        elif k == "T":
            ts = rnd.choice([8, 16])
            x, y = xy()
            w += [6 | ((ts == 16) << 8), rnd.randint(0, 500), rnd.randint(0, 400),
                  rnd.randint(0, 300), rnd.randint(0, 200), x, y,
                  rnd.randint(1, 120), rnd.randint(1, 60), rnd.randint(0, 40), rnd.randint(0, 40)]
        elif k == "W":
            x, y = xy()
            ww, hh = rnd.randint(1, 40), rnd.randint(1, 8)
            w += [7, x, y, ww, hh] + [rnd.getrandbits(16) for _ in range(hh * ((ww + 1) // 2))]
        elif k == "N":
            w += [rnd.choice([0, 0x55, 0x0D, 0xFF])]
        elif k == "S":
            w += [10, rnd.randint(0, 2047), rnd.randint(0, 1023)]
        elif k == "E":
            w += [12, rnd.getrandbits(16)]
        elif k == "D":                  # DMAIN from the first 1 MB of the RAM
            x, y = xy()
            a = rnd.randint(dma_lo, (1 << 20) - 4000)
            w += [8, a & 0xFFFF, a >> 16, x, y, rnd.randint(1, 70), rnd.randint(1, 40)]
        elif k == "O":                  # DMAOUT to it
            a = rnd.randint(dma_lo, (1 << 20) - 4000)
            w += [9, a & 0xFFFF, a >> 16, rnd.randint(0, 600), rnd.randint(0, 460),
                  rnd.randint(1, 70), rnd.randint(1, 40)]
    # a WRITE of the widest rows (2048: its words were once counted from 11 bits,
    # none taken), then a FENCE and a SHOW that come out wrong if they are not
    w += [1, 0, 0, 2047, 1023, 7, 0, rnd.randint(0, 470), 2048, 2]
    w += [rnd.getrandbits(16) for _ in range(2048)]
    w += [12, rnd.getrandbits(16), 10, rnd.randint(0, 2047), rnd.randint(0, 1023)]
    return w

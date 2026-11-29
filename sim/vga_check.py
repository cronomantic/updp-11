"""Comprobación de la salida VGA (prueba "vga", tb_updp11_vga.v).

gen(dir): la fuente (sw/fuente/fuente8x8.txt) en dir/fuente.hex.
check(dir): de vga_muestras.txt ({hs, vs, r, g, b} por píxel, dos cuadros) saca
las sincronías y comprueba la temporización de 640x480 a 60 Hz (línea de 800,
pulso de 96; cuadro de 525 líneas, pulso de 2; las dos activas a 0); reconstruye
el cuadro desde ellas (pórticos traseros de 48 píxeles y 33 líneas) y lo compara
píxel a píxel con lo que deben dar la fuente, los caracteres de usuario
(vga_usuario.txt: los códigos C0-FF, con UCH a 1) y vga_pantalla.txt; fuera de la zona
visible, negro. Deja una captura en dir/vga.png.
"""
import os
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import fuente  # noqa: E402

W, H, HT, VT = 640, 480, 800, 525
HSW, HBP, VSW, VBP = 96, 48, 2, 33

# Paleta tipo CGA en RGB de 2 bits (la de updp11_vga.v)
PAL = [0b000000, 0b000010, 0b001000, 0b001010, 0b100000, 0b100010, 0b100100, 0b101010,
       0b010101, 0b010111, 0b011101, 0b011111, 0b110101, 0b110111, 0b111101, 0b111111]


def gen(d):
    os.makedirs(d, exist_ok=True)
    data, _ = fuente.leer()
    fuente.escribir_hex(os.path.join(d, "fuente.hex"), data)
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
        s = [int(x, 16) for x in open(os.path.join(d, "vga_muestras.txt")).read().split()]
        scr = [int(x, 16) for x in open(os.path.join(d, "vga_pantalla.txt")).read().split()]
    except OSError as e:
        print(f"FAIL: VGA: {e}")
        return False
    font, _ = fuente.leer()
    # Caracteres de usuario (UCH a 1 durante la captura): los códigos C0-FF, de la RAM
    up = os.path.join(d, "vga_usuario.txt")
    user = [int(x, 16) for x in open(up).read().split()] if os.path.isfile(up) else None
    hs = [(v >> 7) & 1 for v in s]
    vs = [(v >> 6) & 1 for v in s]
    rgb = [v & 0o77 for v in s]
    errs = []

    hf = falling(hs)
    if len(hf) < 600 or any(b - a != HT for a, b in zip(hf, hf[1:])):
        errs.append("periodo de línea distinto de 800")
    elif any(hs[i:i + HSW] != [0] * HSW or hs[i + HSW] != 1 for i in hf[:-1]):
        errs.append("pulso de sincronía horizontal distinto de 96")
    vf = falling(vs)
    if len(vf) < 1 or (len(vf) > 1 and vf[1] - vf[0] != HT * VT):
        errs.append("periodo de cuadro distinto de 525 líneas")
    if errs:
        print("FAIL: VGA: " + "; ".join(errs))
        return False
    v0 = vf[0]
    if vs[v0:v0 + VSW * HT] != [0] * (VSW * HT) or vs[v0 + VSW * HT] != 1:
        print("FAIL: VGA: pulso de sincronía vertical distinto de 2 líneas")
        return False
    # La sincronía vertical baja al empezar una línea: cada línea empieza 96 + 48
    # píxeles después de que baje la horizontal de la anterior
    if any((h + HSW + HBP - v0) % HT for h in hf):
        print("FAIL: VGA: la sincronía horizontal no cae 144 píxeles antes de cada línea")
        return False
    top = v0 + (VSW + VBP) * HT                 # primera línea visible
    if top + VT * HT > len(s):
        print("FAIL: VGA: no hay un cuadro entero tras la sincronía vertical")
        return False
    img = [[0] * W for _ in range(H)]
    bad = 0
    first = None
    for y in range(H):
        base = top + y * HT
        for x in range(W):
            i = base + x
            if i >= len(rgb):
                print("FAIL: VGA: faltan muestras")
                return False
            got = rgb[i]
            img[y][x] = got
            w = scr[(y // 16) * 40 + x // 16]
            code, col = w & 0xFF, w >> 8
            if user is not None and code >= 0xC0:
                row = user[(code - 0xC0) * 8 + (y % 16) // 2]
            else:
                row = font[code * 8 + (y % 16) // 2]
            dot = (row >> (7 - (x % 16) // 2)) & 1
            want = PAL[(col & 15) if dot else (col >> 4)]
            if got != want:
                bad += 1
                if first is None:
                    first = (x, y, got, want)
    # Fuera de la zona visible: negro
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
            msg.append(f"{bad} píxeles distintos (el primero en {x},{y}: {got:02o}, "
                       f"esperado {want:02o})")
        if dark:
            msg.append(f"{dark} píxeles encendidos fuera de la zona visible")
        print("FAIL: VGA: " + "; ".join(msg))
        return False
    print(f"PASS: VGA 640x480 a 60 Hz, 40x30 caracteres: {W * H} píxeles iguales; "
          f"captura en {os.path.join(d, 'vga.png')}")
    return True

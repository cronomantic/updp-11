"""Convierte la fuente de 8x8 (sw/fuente/fuente8x8.txt) en la ROM de caracteres.

Uso:
  python tools/fuente.py [fuente.txt] [-o salida.hex] [--png muestra.png]

La fuente es texto: por cada carácter, una línea «código_hex nombre» y 8 filas de
8 puntos ('#' encendido, '.' apagado), de arriba abajo; el punto de la izquierda
es el bit 7. Las líneas que empiezan por ';' son comentarios; los caracteres que
faltan salen en blanco.

Salida: 2.048 bytes en hexadecimal, uno por línea (carácter x 8 + fila), para
$readmemh y la RAM de bloques de updp11_vga. Con --png, una muestra de los 256
caracteres en una rejilla de 16 x 16 (cada punto, 3 x 3 píxeles).
"""
import argparse
import os
import struct
import sys
import zlib

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
FUENTE = os.path.join(ROOT, "sw", "fuente", "fuente8x8.txt")


class FuenteError(Exception):
    pass


def leer(path=FUENTE):
    """Devuelve (bytes de 2.048, {código: nombre})."""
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
            raise FuenteError(f"línea {i}: se esperaba «código nombre»: {ln}") from None
        if not 0 <= code <= 255 or code in names:
            raise FuenteError(f"línea {i}: código {head[0]} no válido o repetido")
        names[code] = head[1] if len(head) > 1 else ""
        for r in range(8):
            if i >= len(lines):
                raise FuenteError(f"carácter {code:02X}: faltan filas")
            row = lines[i].strip()
            i += 1
            if len(row) != 8 or set(row) - {"#", "."}:
                raise FuenteError(f"línea {i}: fila de 8 '#' o '.': {row!r}")
            data[code * 8 + r] = int(row.replace("#", "1").replace(".", "0"), 2)
    return bytes(data), names


def png(path, data, scale=3, gap=2):
    """Muestra de los 256 caracteres en una rejilla de 16 x 16 (escala de grises)."""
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


def escribir_hex(path, data):
    with open(path, "w", newline="\n") as f:
        f.write("".join(f"{b:02x}\n" for b in data))


def main(argv=None):
    ap = argparse.ArgumentParser(description="Fuente de 8x8 -> ROM de caracteres")
    ap.add_argument("fuente", nargs="?", default=FUENTE)
    ap.add_argument("-o", "--salida", help="fichero hex (por defecto, fuente.hex junto a la fuente)")
    ap.add_argument("--png", help="muestra de los 256 caracteres")
    a = ap.parse_args(argv)
    try:
        data, names = leer(a.fuente)
    except FuenteError as e:
        sys.exit(f"{a.fuente}: {e}")
    out = a.salida or os.path.join(os.path.dirname(a.fuente), "fuente.hex")
    escribir_hex(out, data)
    print(f"{a.fuente}: {len(names)} caracteres -> {out}")
    if a.png:
        png(a.png, data)
        print(f"muestra: {a.png}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

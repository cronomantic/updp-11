"""Ensambla un programa y genera los ficheros de inicialización de una ROM.

Uso:
  python tools/mkrom.py fuente.s base palabras salida
    base      dirección de la ROM (octal, o hex con 0x), p. ej. 172000
    palabras  tamaño de la ROM en palabras, p. ej. 512
    salida    prefijo: se escriben <salida>_lo.hex y <salida>_hi.hex

Cada fichero tiene una línea por palabra (byte bajo / byte alto en hex), en el
formato que espera updp11_wb_ram ($readmemh). Avisa si el programa se sale de
la ROM.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from asm11 import Assembler, parse_number  # noqa: E402


def build(src_path, base, words, out_prefix, include_dirs=()):
    text = open(src_path, encoding="utf-8").read()
    image, sym = Assembler(include_dirs).run(text, src_path)
    rom = [0] * words
    used = 0
    for a, w in image.items():
        off = (a - base) // 2
        if not 0 <= off < words:
            raise SystemExit(f"{src_path}: palabra en {a:06o} ({a:04X}) fuera de la ROM")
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
    print(f"{src}: {used} de {words} palabras -> {out}_lo.hex, {out}_hi.hex")

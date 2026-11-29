"""Imagen del firmware para la flash de la Xyloni (sw/monitor/xyloni.s).

La ROM de la Xyloni lee en la flash de configuración, en FL_FW (0x200000):
  +0  FW_MAG (050165, "uP")      +6  entrada
  +2  dirección de carga          +10 suma de las palabras (módulo 2^16)
  +4  número de palabras          +12 las palabras
Todo en palabras de 16 bits, byte bajo primero.

  imagen(words, entry) -> bytes   (words: {dirección: palabra}, contiguas o no:
                                   se rellena con 0 entre la primera y la última)
"""

FL_FW = 0x200000
FW_MAG = 0o050165


def imagen(words, entry):
    if not words:
        raise ValueError("firmware vacío")
    lo, hi = min(words), max(words)
    data = [words.get(a, 0) for a in range(lo, hi + 2, 2)]
    head = [FW_MAG, lo, len(data), entry, sum(data) & 0xFFFF]
    out = bytearray()
    for w in head + data:
        out += bytes((w & 0xFF, w >> 8))
    return bytes(out)

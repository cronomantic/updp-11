"""Tablas del teclado PS/2 (juego 2) para el firmware de la Xyloni.

Genera sw/firmware/keymaps.s: para cada distribución, tablas de 128 bytes indexadas
por el código de exploración (00-7F), con el carácter que da la tecla sola, con
mayúsculas y (la española) con AltGr. Los caracteres son los de la consola
(docs/firmware.md): ASCII, las letras del español en 10-1F y los controles 00-0F.
Dos valores especiales en la española: FE tilde muerta y FD diéresis muerta.

  python tools/keyboard.py          (escribe sw/firmware/keymaps.s)
"""
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
OUT = os.path.join(ROOT, "sw", "firmware", "keymaps.s")

# Letras del español en la fuente (sw/font/font8x8.txt)
ES = {"á": 0x10, "é": 0x11, "í": 0x12, "ó": 0x13, "ú": 0x14, "ñ": 0x15, "Ñ": 0x16, "ü": 0x17,
      "¿": 0x18, "¡": 0x19, "ª": 0x1A, "º": 0x1B, "ç": 0x1C, "Ç": 0x1D, "€": 0x1E, "π": 0x1F}
AGUDA, DIERESIS = 0xFE, 0xFD

LETRAS = {0x15: "q", 0x1D: "w", 0x24: "e", 0x2D: "r", 0x2C: "t", 0x35: "y", 0x3C: "u",
          0x43: "i", 0x44: "o", 0x4D: "p", 0x1C: "a", 0x1B: "s", 0x23: "d", 0x2B: "f",
          0x34: "g", 0x33: "h", 0x3B: "j", 0x42: "k", 0x4B: "l", 0x1A: "z", 0x22: "x",
          0x21: "c", 0x2A: "v", 0x32: "b", 0x31: "n", 0x3A: "m"}

# Teclas iguales en las dos: retroceso, tabulador, Intro, espacio y el teclado numérico
COMUNES = {0x66: "\x08", 0x0D: "\x09", 0x5A: "\x0d", 0x29: " ",
           0x70: "0", 0x69: "1", 0x72: "2", 0x7A: "3", 0x6B: "4", 0x73: "5", 0x74: "6",
           0x6C: "7", 0x75: "8", 0x7D: "9", 0x71: ".", 0x7C: "*", 0x7B: "-", 0x79: "+"}

# Distribución estadounidense: código -> (sola, mayúsculas)
US = {0x0E: "`~", 0x16: "1!", 0x1E: "2@", 0x26: "3#", 0x25: "4$", 0x2E: "5%", 0x36: "6^",
      0x3D: "7&", 0x3E: "8*", 0x46: "9(", 0x45: "0)", 0x4E: "-_", 0x55: "=+", 0x54: "[{",
      0x5B: "]}", 0x5D: "\\|", 0x4C: ";:", 0x52: "'\"", 0x41: ",<", 0x49: ".>", 0x4A: "/?",
      0x61: "<>"}

# Distribución española: código -> (sola, mayúsculas, AltGr); None = nada
ESP = {0x0E: ("º", "ª", "\\"), 0x16: ("1", "!", "|"), 0x1E: ("2", '"', "@"),
       0x26: ("3", None, "#"), 0x25: ("4", "$", "~"), 0x2E: ("5", "%", "€"),
       0x36: ("6", "&", None), 0x3D: ("7", "/", None), 0x3E: ("8", "(", None),
       0x46: ("9", ")", None), 0x45: ("0", "=", None), 0x4E: ("'", "?", None),
       0x55: ("¡", "¿", None), 0x54: ("`", "^", "["), 0x5B: ("+", "*", "]"),
       0x52: (AGUDA, DIERESIS, "{"), 0x5D: ("ç", "Ç", "}"), 0x4C: ("ñ", "Ñ", None),
       0x41: (",", ";", None), 0x49: (".", ":", None), 0x4A: ("-", "_", None),
       0x61: ("<", ">", None), 0x24: (None, None, "€")}


def code(c):
    if c is None:
        return 0
    if isinstance(c, int):
        return c
    return ES.get(c, ord(c))


def tablas():
    us_n, us_s = [0] * 128, [0] * 128
    es_n, es_s, es_a = [0] * 128, [0] * 128, [0] * 128
    for k, c in COMUNES.items():
        for t in (us_n, us_s, es_n, es_s):
            t[k] = code(c)
    for k, c in LETRAS.items():
        us_n[k] = es_n[k] = code(c)
        us_s[k] = es_s[k] = code(c.upper())
    for k, (n, s) in US.items():
        us_n[k], us_s[k] = code(n), code(s)
    for k, (n, s, a) in ESP.items():
        if n is not None or s is not None:
            es_n[k], es_s[k] = code(n), code(s)
        es_a[k] = code(a)
    return {"TK_USN": us_n, "TK_USS": us_s, "TK_ESN": es_n, "TK_ESS": es_s, "TK_ESA": es_a}


def main():
    out = ["; keymaps.s - Tablas del teclado PS/2 (juego 2) para la consola de la Xyloni",
           ";",
           "; GENERADO por tools/keyboard.py: no editar a mano. Cada tabla, 128 bytes",
           "; indexados por el código de exploración: TK_USN/TK_USS estadounidense",
           "; (sola, mayúsculas); TK_ESN/TK_ESS/TK_ESA española (sola, mayúsculas,",
           "; AltGr). 0 = nada; FE tilde muerta, FD diéresis muerta.", ""]
    for name, t in tablas().items():
        out.append(f"{name.lower()}:")
        for i in range(0, 128, 16):
            out.append("        .byte " + ", ".join(f"{b:o}" for b in t[i:i + 16]))
    out.append("        .even")
    with open(OUT, "w", encoding="utf-8", newline="\n") as f:
        f.write("\n".join(out) + "\n")
    print(f"escrito: {os.path.relpath(OUT, ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

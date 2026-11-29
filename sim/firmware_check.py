"""El firmware de la Xyloni (sw/firmware/) en el SoC de la placa (sim/tb/tb_firmware.v).

gen(dir): ensambla la ROM de la placa y el firmware (su imagen va a fw.hex, para
la flash), y escribe en teclas.hex lo que se teclea: códigos de exploración del
juego 2 con la distribución española. check(dir): lee pantalla.txt (el volcado
de la pantalla) y compara las filas con lo esperado.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import firmware  # noqa: E402
import fuente  # noqa: E402
import mkrom  # noqa: E402
import socgen  # noqa: E402
import teclado  # noqa: E402
from asm11 import Assembler  # noqa: E402

SOC = os.path.join(ROOT, "socs", "xyloni.toml")
ROM = os.path.join(ROOT, "sw", "monitor", "xyloni.s")
FW = os.path.join(ROOT, "sw", "firmware", "firmware.s")
INC = os.path.join(ROOT, "sw", "socs", "xyloni")

SHIFT, ALTGR_E0, CAPS = 0x12, 0x11, 0x58
ENTER, BACKSPACE = 0x5A, 0x66
LEFT, RIGHT, SUPR, INSERT = 0x6B, 0x74, 0x71, 0x70      # con E0


def sources():
    return socgen.Soc(SOC).rtl_files() + ["sim/tb/sram_23aa02m.v", "sim/tb/spi_flash_model.v",
                                          "sim/tb/tb_firmware.v"]


# ------------------------------------------------------------ teclear
def tecla(code, ext=False):
    p = [0xE0] if ext else []
    return p + [code] + p + [0xF0, code]


def con(mod, inner, ext=False):
    p = [0xE0] if ext else []
    return p + [mod] + inner + p + [0xF0, mod]


def texto(s):
    """Bytes del teclado para escribir s con la distribución española."""
    t = teclado.tablas()
    n, sh, ag = t["TK_ESN"], t["TK_ESS"], t["TK_ESA"]
    agudas = {"á": "a", "é": "e", "í": "i", "ó": "o", "ú": "u"}
    out = []
    for ch in s:
        if ch in agudas:
            out += tecla(0x52) + texto(agudas[ch])
            continue
        c = teclado.code(ch)
        if c in n:
            out += tecla(n.index(c))
        elif c in sh:
            out += con(SHIFT, tecla(sh.index(c)))
        elif c in ag:
            out += con(ALTGR_E0, tecla(ag.index(c)), ext=True)
        else:
            raise ValueError(f"no sé teclear {ch!r}")
    return out


LARGA = "0123456789" * 4 + "abcde"
P = 'PRINT "'

GUION = (texto(P + 'hola"') + tecla(ENTER)
         + texto(P + 'ñé!@"') + tecla(ENTER)
         + texto(P + "abc") + tecla(LEFT, True) + tecla(LEFT, True) + tecla(SUPR, True)
         + tecla(ENTER)
         + texto(P + LARGA + '"') + tecla(ENTER)
         + texto(P + 'Hola"') + tecla(ENTER)
         + texto(P) + tecla(CAPS) + texto("abc") + tecla(CAPS) + texto('d"') + tecla(ENTER))

LISTO = "Listo."
ESPERADO = ["uPDP-11 BASIC",
            None,                       # "NNNNN bytes libres"
            LISTO,
            P + 'hola"', "hola", LISTO,
            P + 'ñé!@"', "ñé!@", LISTO,
            P + "ac", "ac", LISTO,
            (P + LARGA + '"')[:40], (P + LARGA + '"')[40:], LARGA[:40], LARGA[40:], LISTO,
            P + 'Hola"', "Hola", LISTO,
            P + 'ABCd"', "ABCd", LISTO]

# (fila, columna, color)
COLORES = [(0, 0, 0x1E), (4, 0, 0x1F)]


def gen(d):
    os.makedirs(d, exist_ok=True)
    mkrom.build(ROM, 0o174000, 512, os.path.join(d, "rom"), [INC])
    asm = Assembler([INC])
    words, _ = asm.run(open(FW, encoding="utf-8").read(), FW)
    img = firmware.imagen(words, asm.entry)
    with open(os.path.join(d, "fw.hex"), "w", newline="\n") as f:
        f.write("".join(f"{b:02x}\n" for b in img))
    with open(os.path.join(d, "teclas.hex"), "w", newline="\n") as f:
        f.write("".join(f"{b:02x}\n" for b in GUION))
    data, _ = fuente.leer()
    fuente.escribir_hex(os.path.join(d, "fuente.hex"), data)
    print(f"firmware: {len(img) - 10} bytes; {len(GUION)} bytes de teclado")
    return []


def leer(d):
    ch = [[0] * 40 for _ in range(30)]
    co = [[0] * 40 for _ in range(30)]
    for line in open(os.path.join(d, "pantalla.txt")):
        f, c, a, b = line.split()
        ch[int(f)][int(c)] = int(a, 16)
        co[int(f)][int(c)] = int(b, 16)
    return ch, co


def fila_texto(row):
    inv = {v: k for k, v in teclado.ES.items()}
    s = "".join(inv.get(c, chr(c)) for c in row)
    return s.rstrip(" ")


def check(d):
    path = os.path.join(d, "pantalla.txt")
    if not os.path.isfile(path):
        print("FAIL: no hay volcado de la pantalla")
        return False
    ch, co = leer(d)
    ok = True
    for i, want in enumerate(ESPERADO):
        got = fila_texto(ch[i])
        if want is None:
            if not got.endswith(" bytes libres"):
                print(f"FAIL: fila {i}: {got!r}")
                ok = False
            continue
        if got != want:
            print(f"FAIL: fila {i}: {got!r}, esperaba {want!r}")
            ok = False
    for i in range(len(ESPERADO) + 1, 30):
        if fila_texto(ch[i]):
            print(f"FAIL: fila {i} no está en blanco: {fila_texto(ch[i])!r}")
            ok = False
    for f, c, want in COLORES:
        if co[f][c] != want:
            print(f"FAIL: color de ({f}, {c}): {co[f][c]:02X}, esperaba {want:02X}")
            ok = False
    if ok:
        print("PASS: firmware (consola y BASIC)")
    return ok

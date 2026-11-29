"""Arranque de la Xyloni desde la flash (sim/tb/tb_soc_flash.v).

gen(dir): ensambla la ROM de la placa (sw/monitor/xyloni.s), el firmware de
prueba (sim/tests_soc/firmware.s) y el escritor de la flash (sw/flash/escritor.s)
con los parámetros puestos (JEDEC ID; grabar 600 bytes en 0x280000); sus
imágenes (tools/firmware.py) van a fw.hex, fw_id.hex y fw_gr.hex. Escribe la
fuente de la pantalla.
check(dir): la consola de cada arranque dice lo que debe.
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
from asm11 import Assembler  # noqa: E402

SOC = os.path.join(ROOT, "socs", "xyloni.toml")
ROM = os.path.join(ROOT, "sw", "monitor", "xyloni.s")
FW = os.path.join(ROOT, "sim", "tests_soc", "firmware.s")
ESC = os.path.join(ROOT, "sw", "flash", "escritor.s")
INC = os.path.join(ROOT, "sw", "socs", "xyloni")


def sources():
    return socgen.Soc(SOC).rtl_files() + ["sim/tb/sram_23aa02m.v", "sim/tb/spi_flash_model.v",
                                          "sim/tb/tb_soc_flash.v"]


def put(d, name, img):
    with open(os.path.join(d, name), "w", newline="\n") as f:
        f.write("".join(f"{b:02x}\n" for b in img))


def gen(d):
    os.makedirs(d, exist_ok=True)
    used, _ = mkrom.build(ROM, 0o174000, 512, os.path.join(d, "rom"), [INC])
    print(f"xyloni.s: {used} de 512 palabras en la ROM")
    words, _ = Assembler([INC]).run(open(FW, encoding="utf-8").read(), FW)
    put(d, "fw.hex", firmware.imagen(words, 0o1000))

    # El escritor como firmware, con los parámetros puestos
    words, sym = Assembler([INC]).run(open(ESC, encoding="utf-8").read(), ESC)
    w = dict(words)
    w[sym["P_OP"]] = 1
    put(d, "fw_id.hex", firmware.imagen(w, sym["INICIO"]))
    w = dict(words)
    buf = 0o4000
    data = [(i * 7 + 3) & 0xFF for i in range(600)]
    for i in range(0, len(data), 2):
        w[buf + i] = data[i] | (data[i + 1] << 8)
    w.update({sym["P_OP"]: 2, sym["P_AHI"]: 0x28, sym["P_ALO"]: 0, sym["P_LEN"]: len(data),
              sym["P_BUF"]: buf})
    put(d, "fw_gr.hex", firmware.imagen(w, sym["INICIO"]))

    data, _ = fuente.leer()
    fuente.escribir_hex(os.path.join(d, "fuente.hex"), data)
    return []


WANT = {
    1: ["firmware"],
    2: ["No hay firmware en la flash", "uPDP-11 monitor"],
    3: ["Firmware: la suma no cuadra", "uPDP-11 monitor"],
    4: ["BTN2: sin firmware", "uPDP-11 monitor"],
}


def check(d):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    parts = {}
    for chunk in out.split("\n#")[1:]:
        n, _, rest = chunk.partition("\n")
        parts[int(n)] = rest
    ok = True
    for n, wants in WANT.items():
        got = parts.get(n, "")
        if not all(w in got for w in wants) or (n == 1 and "monitor" in got):
            print(f"FAIL: arranque {n}: {got.strip()!r}")
            ok = False
    if ok:
        print("PASS: arranque desde la flash")
    return ok

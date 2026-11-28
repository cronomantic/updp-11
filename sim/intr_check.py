"""Diagnóstico de interrupciones (sw/diag/interrupciones.s) en el SoC.

gen(dir): ensambla el monitor (ROM) y el diagnóstico, que se precarga en la RAM
de bloques del SoC (ram_lo.hex, ram_hi.hex) y se lanza con "G 1000" desde el
monitor. check(dir): la consola dice "bien" y la CPU acaba en HALT.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
from asm11 import assemble  # noqa: E402
import mkrom  # noqa: E402

PROG = os.path.join(ROOT, "sw", "diag", "interrupciones.s")
MONITOR = os.path.join(ROOT, "sw", "monitor", "monitor.s")


def gen(d):
    os.makedirs(d, exist_ok=True)
    mkrom.build(MONITOR, 0o172000, 512, os.path.join(d, "monitor"))
    words, _ = assemble(open(PROG, encoding="utf-8").read())
    lo, hi = [0] * 4096, [0] * 4096
    for a, w in words.items():
        lo[a // 2], hi[a // 2] = w & 0xFF, w >> 8
    for name, v in (("ram_lo.hex", lo), ("ram_hi.hex", hi)):
        with open(os.path.join(d, name), "w", newline="\n") as f:
            f.write("".join(f"{x:02x}\n" for x in v))
    with open(os.path.join(d, "soc_input.txt"), "w", newline="\n") as f:
        f.write("G 1000\n")
    print(f"interrupciones: {len(words)} palabras -> {d}")
    return ["+ram_lo=ram_lo.hex", "+ram_hi=ram_hi.hex"]


def check(d):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    if "bien: 10 pruebas" in out:
        print("PASS: diagnóstico de interrupciones, 10 pruebas")
        return True
    print("FAIL: diagnóstico de interrupciones")
    print(out[-600:])
    return False

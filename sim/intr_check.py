"""Interrupt diagnostic (sw/diag/interrupts.s) on the SoC.

gen(dir): assembles the monitor (ROM) and the diagnostic, which is preloaded
into the SoC's block RAM (ram_lo.hex, ram_hi.hex) and started with "G 1000"
from the monitor. check(dir): the console says "ok" and the CPU ends in HALT.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
from asm11 import assemble  # noqa: E402
import mkrom  # noqa: E402

PROG = os.path.join(ROOT, "sw", "diag", "interrupts.s")
MONITOR = os.path.join(ROOT, "sw", "monitor", "monitor.s")


def gen(d):
    os.makedirs(d, exist_ok=True)
    mkrom.build(MONITOR, 0o174000, 512, os.path.join(d, "monitor"))
    words, _ = assemble(open(PROG, encoding="utf-8").read())
    lo, hi = [0] * 4096, [0] * 4096
    for a, w in words.items():
        lo[a // 2], hi[a // 2] = w & 0xFF, w >> 8
    for name, v in (("ram_lo.hex", lo), ("ram_hi.hex", hi)):
        with open(os.path.join(d, name), "w", newline="\n") as f:
            f.write("".join(f"{x:02x}\n" for x in v))
    with open(os.path.join(d, "soc_input.txt"), "w", newline="\n") as f:
        f.write("G 1000\n")
    print(f"interrupts: {len(words)} words -> {d}")
    return ["+ram_lo=ram_lo.hex", "+ram_hi=ram_hi.hex"]


def check(d):
    path = os.path.join(d, "soc_output.txt")
    out = open(path, encoding="latin-1").read() if os.path.isfile(path) else ""
    if "ok: 10 tests" in out:
        print("PASS: interrupt diagnostic, 10 tests")
        return True
    print("FAIL: interrupt diagnostic")
    print(out[-600:])
    return False

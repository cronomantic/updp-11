"""Pruebas dirigidas del core: programas en ensamblador (sim/tests/*.s).

Cada programa empieza en 001000 (0200), con R0..R6 y PSW a cero, y acaba en
HALT. Se ejecuta en el core (tb_updp11_core.v con +devices=1) y se compara en
lockstep con el modelo ISA (lockstep.py), incluida la memoria final.

Además, cada programa declara resultados esperados que se comprueban contra
el modelo (y por tanto contra el core):
  ; EXPECT <dirección o símbolo> <valor>
Números en octal, o en hexadecimal con 0x. Así un error que compartieran el
core y el modelo tampoco pasaría.

Dispositivos del testbench (ver tb_updp11_core.v): memoria inexistente en
177000-177377 (FE00-FEFF) y generador de interrupciones en 177400 (FF00).
"""
import glob
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "model"))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
sys.path.insert(0, HERE)
import pdp11_isa  # noqa: E402
from asm11 import Assembler  # noqa: E402
from lockstep import compare, compare_memory  # noqa: E402

TESTS = os.path.join(HERE, "tests")
START = 0o1000
NXM = (0o177000, 0o177400)


def tests():
    return sorted(glob.glob(os.path.join(TESTS, "*.s")))


def load(path):
    text = open(path, encoding="utf-8").read()
    asm = Assembler()
    words, sym = asm.run(text)
    mem = bytearray(65536)
    for a, w in words.items():
        mem[a] = w & 0xFF
        mem[a + 1] = w >> 8
    expects = []
    for m in re.finditer(r";\s*EXPECT\s+(\S+)\s+(\S+)", text):
        expects.append((m.group(1), asm.expr(m.group(1)), asm.expr(m.group(2))))
    return mem, expects


def model(mem):
    cpu = pdp11_isa.CPU(odd_trap=True, nxm=NXM)
    cpu.mem[:] = mem
    cpu.r[7] = START
    return cpu


def gen(d):
    os.makedirs(d, exist_ok=True)
    for k, path in enumerate(tests()):
        mem, _ = load(path)
        with open(os.path.join(d, f"prog_{k}.hex"), "w") as f:
            for a in range(0, 65536, 2):
                f.write(f"{mem[a] | (mem[a + 1] << 8):04x}\n")
        with open(os.path.join(d, f"prog_{k}.init"), "w") as f:
            f.write(" ".join(["0000"] * 8) + "\n")
    print(f"{len(tests())} programas dirigidos -> {d}")


def check(d):
    bad = 0
    for k, path in enumerate(tests()):
        name = os.path.basename(path)
        mem, expects = load(path)
        tpath = os.path.join(d, f"trace_{k}.txt")
        cpu = model(mem)
        msg, n = compare(cpu, tpath)
        if msg is None:
            msg = compare_memory(cpu, os.path.join(d, f"mem_{k}.out"))
        if msg is None:
            for label, addr, value in expects:
                got = cpu.mem[addr] | (cpu.mem[addr + 1] << 8)
                if got != value:
                    msg = (f"EXPECT {label} ({addr:04X}): {got:04X} ({got:06o}), "
                           f"esperado {value:04X} ({value:06o})")
                    break
        status = ""
        for line in open(tpath):
            if line.startswith("S "):
                status = line[2:].strip()
        if msg:
            bad += 1
            print(f"ERROR {name}: {msg}")
        else:
            print(f"ok    {name}: {n} eventos, {len(expects)} EXPECT; {status}")
    if bad:
        print(f"FAIL: {bad} de {len(tests())} programas")
        return False
    print(f"PASS: {len(tests())} programas dirigidos")
    return True


if __name__ == "__main__":
    if sys.argv[1] == "gen":
        gen(sys.argv[2])
    else:
        sys.exit(0 if check(sys.argv[2]) else 1)

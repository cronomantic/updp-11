"""Vectores para la unidad EIS (tb_updp11_eis.v), calculados con el modelo.

Cada línea: op hi lo src2 res_hi res_lo cc (hex). hi:lo es R:R|1 (o R con
R impar: el mismo valor en los dos), src2 el operando. Casos aleatorios y de
borde: cero, -1, 100000, 77777, desbordamientos de DIV, cuentas 0, 15, 16, 31,
32, 33, 63...
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "model"))
from pdp11_isa import eis_calc  # noqa: E402

N_RAND = 30000
EDGE = [0, 1, 2, 0x7FFF, 0x8000, 0x8001, 0xFFFF, 0xFFFE, 0x00FF, 0xFF00, 0x4000, 0xC000]


def gen(path, seed=4321):
    rnd = random.Random(seed)
    cases = []
    for op in range(4):
        for hi in EDGE:
            for lo in (0, 1, 0x7FFF, 0x8000, 0xFFFF):
                for s2 in EDGE + list(range(0o40, 0o44)) + [15, 16, 17, 31, 32, 33, 63]:
                    cases.append((op, hi, lo, s2))
    for _ in range(N_RAND):
        op = rnd.randrange(4)
        hi, lo, s2 = rnd.randrange(65536), rnd.randrange(65536), rnd.randrange(65536)
        if op == 1 and rnd.random() < 0.6:      # DIV que no desborda casi siempre
            s2 = rnd.randrange(1, 65536)
            q = rnd.randrange(-0x8000, 0x8000)
            d = s2 - 0x10000 if s2 & 0x8000 else s2
            r = rnd.randrange(abs(d))
            v = q * d + (r if (q * d) >= 0 else -r)
            hi, lo = (v >> 16) & 0xFFFF, v & 0xFFFF
        if op in (2, 3) and rnd.random() < 0.7:
            s2 = (s2 & ~0o77) | rnd.randrange(64)
        if rnd.random() < 0.05:
            lo = hi                             # registro impar
        cases.append((op, hi, lo, s2))
    with open(path, "w") as f:
        for op, hi, lo, s2 in cases:
            h, lw, cc = eis_calc(op, hi, lo, s2)
            f.write(f"{op:x} {hi:04x} {lo:04x} {s2:04x} {h:04x} {lw:04x} {cc:x}\n")
    print(f"{len(cases)} vectores -> {path}")


if __name__ == "__main__":
    gen(sys.argv[1])

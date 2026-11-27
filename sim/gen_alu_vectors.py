"""Genera los vectores de prueba de la ALU a partir del modelo de referencia.

Formato de cada línea (hex, 72 bits):
  op[7:0] byte[3:0] a[15:0] b[15:0] cc_in[3:0] y[15:0] cc_out[3:0] cc_we[3:0]
"""
import os
import random
import sys

sys.path.insert(0, os.path.join(os.path.dirname(__file__), "..", "model"))
from alu_ref import OPS, WORD_ONLY, alu  # noqa: E402

EDGES = [
    0x0000, 0x0001, 0x0002, 0x007E, 0x007F, 0x0080, 0x0081, 0x00FE, 0x00FF,
    0x0100, 0x0101, 0x017F, 0x0180, 0x7FFE, 0x7FFF, 0x8000, 0x8001, 0x80FF,
    0xFF00, 0xFF7F, 0xFF80, 0xFFFE, 0xFFFF, 0x5555, 0xAAAA, 0x1234,
]


def vectors(seed=1, n_random=3000):
    rnd = random.Random(seed)
    for op, name in enumerate(OPS):
        bytes_ = (0,) if name in WORD_ONLY else (0, 1)
        if name == "CCOP":
            a_vals = list(range(32))
            b_vals = [0x0000, 0x1234, 0xFFFF]
        else:
            a_vals = EDGES
            b_vals = EDGES
        for byte in bytes_:
            for a in a_vals:
                for b in b_vals:
                    for cc in (0b0000, 0b0001, 0b1000, 0b1001, 0b0110, 0b1111):
                        yield op, byte, a, b, cc
            for _ in range(n_random):
                yield (op, byte, rnd.randrange(0x10000), rnd.randrange(0x10000),
                       rnd.randrange(16))


def main(path):
    count = 0
    with open(path, "w") as f:
        for op, byte, a, b, cc in vectors():
            y, cco, we = alu(op, byte, a, b, cc)
            f.write(f"{op:02x}{byte:01x}{a:04x}{b:04x}{cc:01x}{y:04x}{cco:01x}{we:01x}\n")
            count += 1
    print(f"{count} vectores -> {path}")
    return count


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "alu_vectors.hex")

"""Check of the GPU's blitter (tests "blit" and "blit2", tb_updp11_blit.v).

gen(dir, seed): the font (the VGA's, for the bench), a random VRAM
(blit_vram.hex: 524288 words, low byte first) and a random command stream
(blit_cmds.hex, sim/gpu_ref.stream). check(dir, seed): runs the same stream on
the reference (sim/gpu_ref.py) and compares the whole VRAM the bench dumped
(blit_out.hex), and FENCE, DISPX and DISPY (blit_regs.txt).
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import font  # noqa: E402
import gpu_ref  # noqa: E402

NCMD = 300


def vram0(seed):
    rnd = random.Random(seed * 7919)
    return bytes(rnd.getrandbits(8) for _ in range(2 << 20))


def words4(x):
    """The four bytes of a dumped word, low first (None: X or Z in the simulation)."""
    return [int(x[6 - 2 * k:8 - 2 * k], 16) if all(c in "0123456789abcdefABCDEF"
                                                   for c in x[6 - 2 * k:8 - 2 * k]) else None
            for k in range(4)]


def ram0(seed):
    rnd = random.Random(seed * 104729)
    return bytes(rnd.getrandbits(8) for _ in range(1 << 20))


def gen(d, seed, dma=False):
    os.makedirs(d, exist_ok=True)
    r = ram0(seed)
    with open(os.path.join(d, "blit_ram.hex"), "w") as f:
        for i in range(0, len(r), 2):
            f.write(f"{r[i] | (r[i + 1] << 8):04x}\n")
    data, _ = font.read()
    font.write_hex(os.path.join(d, "font.hex"), data)
    v = vram0(seed)
    with open(os.path.join(d, "blit_vram.hex"), "w") as f:
        for i in range(0, len(v), 4):
            f.write(f"{int.from_bytes(v[i:i + 4], 'little'):08x}\n")
    words = gpu_ref.stream(seed, NCMD, dma)
    with open(os.path.join(d, "blit_cmds.hex"), "w") as f:
        f.write("".join(f"{w:04x}\n" for w in words))
    return []


def check(d, seed, dma=False):
    words = gpu_ref.stream(seed, NCMD, dma)
    ref = gpu_ref.GPURef(vram0(seed), ram0(seed))
    ref.run(words)
    try:
        out = [words4(x) for x in open(os.path.join(d, "blit_out.hex")).read().split()]
        regs = dict(line.split() for line in open(os.path.join(d, "blit_regs.txt")))
    except OSError as e:
        print(f"FAIL: blit: {e}")
        return False
    got = []
    for w in out:
        got += [-1 if b is None else b for b in w]
    bad = [i for i in range(len(got)) if got[i] != ref.v[i]]
    ok = True
    if bad:
        i = bad[0]
        print(f"FAIL: blit: {len(bad)} VRAM bytes differ (the first at x {i % 2048}, y {i // 2048}: "
              f"{got[i] & 0xFF:02x}{' (X)' if got[i] < 0 else ''}, expected {ref.v[i]:02x})")
        ok = False
    try:
        rout = [words4("0000" + x) for x in open(os.path.join(d, "blit_ramout.hex")).read().split()]
    except OSError as e:
        print(f"FAIL: blit: {e}")
        return False
    gram = []
    for wd in rout:
        gram += [-1 if b is None else b for b in wd[:2]]
    rbad = [i for i in range(len(gram)) if gram[i] != ref.ram[i]]
    if rbad:
        i = rbad[0]
        print(f"FAIL: blit: {len(rbad)} RAM bytes differ (the first at {i:06x}: "
              f"{gram[i] & 0xFF:02x}, expected {ref.ram[i]:02x})")
        ok = False
    for k, want in (("fence", ref.fence), ("dispx", ref.disp[0]), ("dispy", ref.disp[1])):
        if int(regs[k]) != want:
            print(f"FAIL: blit: {k} {regs[k]}, expected {want}")
            ok = False
    if ok:
        changed = sum(1 for a, b in zip(vram0(seed), ref.v) if a != b)
        ops = {}
        i = 0
        while i < len(words):
            op = words[i] & 0xFF
            ops[op] = ops.get(op, 0) + 1
            i += 1 + gpu_ref.NPAR.get(op, 0)
            if op == 7:
                i += words[i - 1] * ((words[i - 2] + 1) // 2)
        names = {1: "CLIP", 2: "FILL", 3: "BLIT", 4: "LINE", 5: "PSET", 6: "TILEMAP", 7: "WRITE",
                 8: "DMAIN", 9: "DMAOUT", 10: "SHOW", 12: "FENCE"}
        summary = ", ".join(f"{ops[k]} {names.get(k, 'other')}" for k in sorted(ops))
        print(f"PASS: blit: the 2 MB of VRAM match the reference ({changed} bytes drawn; {summary})")
    return ok

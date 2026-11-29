"""The project's own diagnostics (tools/diag.py) on the core, in lockstep with the model.

gen(dir): one program per group (prog_<k>.hex, prog_<k>.init) for
tb_updp11_core.v, with the range 170000-171777 unmapped (bus error) and the
console status (177564) set to "ready": in the testbench the console is plain
memory. check(dir): each trace matches the model instruction by instruction,
the program ends in HALT and leaves R0 = 0 (all cases passed).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "model"))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
sys.path.insert(0, HERE)
import pdp11_isa  # noqa: E402
import diag  # noqa: E402
from lockstep import compare  # noqa: E402

START = 0o1000


def image(name):
    words, n = diag.program(name)
    mem = bytearray(65536)
    for a, w in words.items():
        mem[a], mem[a + 1] = w & 0xFF, w >> 8
    mem[diag.XCSR] = 0o200
    return mem, n


def gen(d):
    os.makedirs(d, exist_ok=True)
    for k, name in enumerate(diag.GROUPS):
        mem, _ = image(name)
        with open(os.path.join(d, f"prog_{k}.hex"), "w") as f:
            for a in range(0, 65536, 2):
                f.write(f"{mem[a] | (mem[a + 1] << 8):04x}\n")
        with open(os.path.join(d, f"prog_{k}.init"), "w") as f:
            f.write(" ".join(["0000"] * 6 + ["0600", "00e0"]) + "\n")    # SP = 003000
    print(f"{len(diag.GROUPS)} diagnostic groups -> {d}")
    return ["+dir=" + d.replace("\\", "/"), f"+n={len(diag.GROUPS)}",
            f"+nxm_lo={diag.NXM[0]:o}", f"+nxm_hi={diag.NXM[1]:o}"]


def check(d):
    bad = 0
    for k, name in enumerate(diag.GROUPS):
        mem, n = image(name)
        cpu = pdp11_isa.CPU(psw_mmio=True, odd_trap=True, nxm=diag.NXM, eis=True)
        cpu.mem[:] = mem
        cpu.r[6], cpu.r[7], cpu.psw = 0o3000, START, 0o340
        msg, steps = compare(cpu, os.path.join(d, f"trace_{k}.txt"), max_steps=5_000_000)
        if msg is None and not cpu.halted:
            msg = "does not reach HALT"
        if msg is None and cpu.r[0] != 0:
            msg = f"case {cpu.r[0]} fails"
        if msg:
            bad += 1
            print(f"ERROR {name}: {msg}")
        else:
            print(f"ok    {name}: {n} cases, {steps} instructions in lockstep")
    if bad:
        print(f"FAIL: {bad} of {len(diag.GROUPS)} groups")
        return False
    print(f"PASS: {len(diag.GROUPS)} diagnostic groups on the core")
    return True

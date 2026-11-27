"""Ejecutor de pruebas del uPDP-11 (Icarus Verilog).

Uso:
  python sim/run.py            # todas
  python sim/run.py alu        # solo las indicadas
"""
import os
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
SIM = os.path.join(ROOT, "sim")
BUILD = os.path.join(SIM, "build")
CORE = os.path.join(ROOT, "rtl", "core")
# Prueba por prefijo: "wb" ejecuta wb_arb2_1, wb_arb2_2...

sys.path.insert(0, SIM)


def prep_alu():
    import gen_alu_vectors
    path = os.path.join(BUILD, "alu_vectors.hex")
    gen_alu_vectors.main(path)
    return ["+vectors=" + path.replace("\\", "/")]


ARB = ["rtl/core/updp11_wb_arb2.v", "sim/tb/tb_updp11_wb_arb2.v"]
ARB_TOP = "tb_updp11_wb_arb2"

# nombre -> (top, fuentes, preparación opcional, argumentos extra de iverilog)
TESTS = {
    "alu": ("tb_alu", ["rtl/core/updp11_alu.v", "sim/tb/tb_alu.v"], prep_alu, []),
    "regfile": ("tb_regfile", ["rtl/core/updp11_regfile.v", "sim/tb/tb_regfile.v"], None, []),
    "wb_arb2_1": (ARB_TOP, ARB, None, [f"-P{ARB_TOP}.MAX_OUT=1"]),
    "wb_arb2_2": (ARB_TOP, ARB, None, [f"-P{ARB_TOP}.MAX_OUT=2"]),
    "wb_arb2_4": (ARB_TOP, ARB, None, [f"-P{ARB_TOP}.MAX_OUT=4"]),
}


def run(name):
    top, srcs, prep, extra = TESTS[name]
    os.makedirs(BUILD, exist_ok=True)
    out = os.path.join(BUILD, name + ".vvp")
    cmd = ["iverilog", "-g2005", "-Wall", "-Wno-timescale", "-DSIMULATION",
           "-I", CORE, "-s", top, "-o", out] + extra
    cmd += [os.path.join(ROOT, s) for s in srcs]
    comp = subprocess.run(cmd, capture_output=True, text=True)
    if comp.returncode != 0:
        print(comp.stdout + comp.stderr)
        return False
    if comp.stderr.strip():
        print(comp.stderr.strip())
    args = prep() if prep else []
    res = subprocess.run(["vvp", "-n", out] + args, capture_output=True, text=True, cwd=BUILD)
    text = res.stdout.strip()
    print(text)
    return "PASS" in text and "FAIL" not in text


def main():
    names = []
    for arg in sys.argv[1:] or list(TESTS):
        match = [t for t in TESTS if t == arg or t.startswith(arg)]
        if not match:
            print(f"Prueba desconocida: {arg} (hay: {', '.join(TESTS)})")
            return 2
        names += [m for m in match if m not in names]
    results = {}
    for n in names:
        print(f"== {n}")
        results[n] = run(n)
    print()
    for n, ok in results.items():
        print(f"{'OK  ' if ok else 'FALLA'} {n}")
    return 0 if all(results.values()) else 1


if __name__ == "__main__":
    sys.exit(main())

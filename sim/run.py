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

sys.path.insert(0, SIM)


def prep_alu():
    import gen_alu_vectors
    path = os.path.join(BUILD, "alu_vectors.hex")
    gen_alu_vectors.main(path)
    return ["+vectors=" + path.replace("\\", "/")]


# nombre -> (top, fuentes, preparación opcional)
TESTS = {
    "alu": ("tb_alu", ["rtl/core/updp11_alu.v", "sim/tb/tb_alu.v"], prep_alu),
    "regfile": ("tb_regfile", ["rtl/core/updp11_regfile.v", "sim/tb/tb_regfile.v"], None),
}


def run(name):
    top, srcs, prep = TESTS[name]
    os.makedirs(BUILD, exist_ok=True)
    out = os.path.join(BUILD, name + ".vvp")
    cmd = ["iverilog", "-g2005", "-Wall", "-Wno-timescale", "-I", CORE, "-s", top, "-o", out]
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
    names = sys.argv[1:] or list(TESTS)
    results = {}
    for n in names:
        if n not in TESTS:
            print(f"Prueba desconocida: {n} (hay: {', '.join(TESTS)})")
            return 2
        print(f"== {n}")
        results[n] = run(n)
    print()
    for n, ok in results.items():
        print(f"{'OK  ' if ok else 'FALLA'} {n}")
    return 0 if all(results.values()) else 1


if __name__ == "__main__":
    sys.exit(main())

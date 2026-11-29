"""Programas en C (tools/cc.py, GCC pdp11-aout) en el modelo y en el core.

gen(dir): genera sw/c/build/pruebas/aritmetica.c (operaciones de 8, 16 y 32 bits
y lecturas y escrituras de long por puntero,
con y sin signo, con operandos al azar y resultados calculados aquí) y compila
ella y sw/c/pruebas/*.c con EIS (-m40) y sin EIS (-m10). Cada programa
autocomprobable va al testbench del core (prog_<k>.hex, sin dispositivos: la
consola es memoria y 177564 está a "listo").
check(dir): cada programa acaba con exit 0 en el modelo (sin EIS, en un modelo
sin EIS: así una instrucción EIS colada se notaría) y en el core, en lockstep
con el modelo.
"""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, os.path.join(ROOT, "model"))
sys.path.insert(0, os.path.join(ROOT, "tools"))
sys.path.insert(0, HERE)
import pdp11_isa  # noqa: E402
import cc  # noqa: E402
from lockstep import compare  # noqa: E402

PRUEBAS = os.path.join(ROOT, "sw", "c", "pruebas")
GEN = os.path.join(ROOT, "sw", "c", "build", "pruebas")
SEED = 1102
N_OPS = 450


def s8(v):
    v &= 0xFF
    return v - 0x100 if v & 0x80 else v


def s16(v):
    v &= 0xFFFF
    return v - 0x10000 if v & 0x8000 else v


def s32(v):
    v &= 0xFFFFFFFF
    return v - 0x100000000 if v & 0x80000000 else v


def cdiv(a, b):
    q = abs(a) // abs(b)
    return q if (a < 0) == (b < 0) else -q


def cmod(a, b):
    return a - cdiv(a, b) * b


def edge(rnd, bits):
    e = [0, 1, 2, 3, 7, 10, 255, 256, (1 << (bits - 1)) - 1, 1 << (bits - 1), (1 << bits) - 1,
         (1 << bits) - 2, 1000, 12345 & ((1 << bits) - 1)]
    return rnd.choice(e) if rnd.random() < 0.4 else rnd.getrandbits(bits)


def gen_arith(path, seed=SEED, n=N_OPS):
    rnd = random.Random(seed)
    lines = ["/* aritmetica.c - generado por sim/c_check.py: no editar */",
             "#include <stdio.h>", "static int k;",
             "static int f(long got, long want) { k++; if (got != want) {",
             '  printf("FALLO %d: %ld, esperado %ld\\n", k, got, want); return 1; } return 0; }',
             "int main(void) {"]
    types = [("int", 16, True), ("unsigned", 16, False), ("long", 32, True), ("unsigned long", 32, False),
             ("signed char", 8, True), ("unsigned char", 8, False)]
    sx = {8: s8, 16: s16, 32: s32}
    for _ in range(n):
        t, bits, signed = rnd.choice(types)
        mask = (1 << bits) - 1
        op = rnd.choice(["+", "-", "*", "/", "%", "<<", ">>", "&", "|", "^", "*", "/",
                         "<", "<=", ">", ">=", "==", "!=", ">>k", "<<k", "bit"])
        a, b = edge(rnd, bits) & mask, edge(rnd, bits) & mask
        sa = sx[bits](a) if signed else a
        sb = sx[bits](b) if signed else b
        expr = None
        if op in ("/", "%"):
            if sb == 0 or (signed and sa == -(1 << (bits - 1)) and sb == -1):
                sb = b = 7
            r = cdiv(sa, sb) if op == "/" else cmod(sa, sb)
        elif op == "bit":                   # (a & (1 << k)) != 0, con k constante
            kk = rnd.randrange(bits)
            r = int(bool(a & (1 << kk)))
            expr = f"(a & {1 << kk}{'L' if bits == 32 else ''}) != 0"
        elif op in (">>k", "<<k"):          # cuenta constante
            kk = rnd.randrange(bits)
            if op == "<<k":
                if signed and sa < 0:
                    sa = a = a & (mask >> 1)
                r = sa << kk
            else:
                r = (sa >> kk) if signed else (a >> kk)
            expr = f"a {op[:2]} {kk}"
        elif op in ("<<", ">>"):
            sb = b = rnd.randrange(bits)
            if op == "<<":
                r = (sa << sb) & mask
            else:
                r = (sa >> sb) if signed else (a >> sb)
            if op == "<<" and signed:
                if sa < 0:
                    sa = a = a & (mask >> 1)                   # sin desbordar con signo
                r = (sa << sb) & mask
        elif op in ("<", "<=", ">", ">=", "==", "!="):
            if rnd.random() < 0.3:                                    # palabra alta igual
                b = (a & ~0xFFFF & mask) | rnd.getrandbits(16) if bits == 32 else a
                sb = sx[bits](b) if signed else b
            r = int({"<": sa < sb, "<=": sa <= sb, ">": sa > sb, ">=": sa >= sb,
                     "==": sa == sb, "!=": sa != sb}[op])
        else:
            r = {"+": sa + sb, "-": sa - sb, "*": sa * sb, "&": a & b, "|": a | b, "^": a ^ b}[op]
        r &= mask
        if signed:
            r = sx[bits](r)
        suf = "L" if bits == 32 else ""
        uns = "U" if not signed else ""
        lit = lambda v: f"({t})({v}{uns}{suf})" if v >= 0 else f"({t})({v}{suf})"   # noqa: E731
        if expr is None:
            expr = f"a {op} b"
        lines.append(f"  {{ volatile {t} a = {lit(sa)}, b = {lit(sb)};"
                     f" if (f((long)({t})({expr}), (long)({t}){lit(r)})) return k; }}")
    for _ in range(60):                                   # (long)int * int: MUL con 32 bits
        a, b = s16(edge(rnd, 16)), s16(edge(rnd, 16))
        lines.append(f"  {{ volatile int a = {a}, b = {b};"
                     f" if (f((long)a * b, {a * b}L)) return k; }}")
    for _ in range(40):                                   # long por puntero: carga e índice, escritura
        t = rnd.choice(["long", "unsigned long"])
        v = rnd.getrandbits(32)
        lit = f"({t})({s32(v)}L)" if t == "long" else f"({t})({v}UL)"
        j = rnd.randrange(4)
        lines.append(f"  {{ static {t} v[4]; {t} *volatile pp = v; v[{j}] = {lit};"
                     f" if (f((long)pp[{j}], (long){lit})) return k;"
                     f" pp[{3 - j}] = {lit}; if (f((long)v[{3 - j}], (long){lit})) return k; }}")
    lines += ['  printf("bien: %d operaciones\\n", k);', "  return 0;", "}"]
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", newline="\n") as f:
        f.write("\n".join(lines) + "\n")


def programs():
    """[(nombre, fuente, eis)]"""
    src = [os.path.join(GEN, "aritmetica.c")] + sorted(
        os.path.join(PRUEBAS, f) for f in os.listdir(PRUEBAS) if f.endswith(".c"))
    return [(f"{os.path.splitext(os.path.basename(s))[0]}_{'eis' if e else 'sineis'}", s, e)
            for s in src for e in (True, False)]


def image(words):
    mem = bytearray(65536)
    for a, w in words.items():
        mem[a], mem[a + 1] = w & 0xFF, w >> 8
    mem[0o177564] = 0o200                                 # consola "lista"
    return mem


def gen(d):
    os.makedirs(d, exist_ok=True)
    gen_arith(os.path.join(GEN, "aritmetica.c"))
    progs = programs()
    for k, (name, src, eis) in enumerate(progs):
        out = os.path.join(cc.BUILD, "obj", name)
        words = cc.load_srec(cc.compile_program([src], out, eis))
        mem = image(words)
        with open(os.path.join(d, f"prog_{k}.hex"), "w") as f:
            for a in range(0, 65536, 2):
                f.write(f"{mem[a] | (mem[a + 1] << 8):04x}\n")
        with open(os.path.join(d, f"prog_{k}.init"), "w") as f:
            f.write(" ".join(["0000"] * 7 + ["00e0"]) + "\n")
        with open(os.path.join(d, f"prog_{k}.name"), "w") as f:
            f.write(name)
    print(f"{len(progs)} programas en C -> {d}")
    return ["+dir=" + d.replace("\\", "/"), f"+n={len(progs)}"]


def check(d):
    bad = 0
    progs = programs()
    for k, (name, src, eis) in enumerate(progs):
        words = cc.load_srec(os.path.join(cc.BUILD, "obj", name + ".srec"))
        r0, out, steps = cc.run_model(words, eis=eis)
        msg = None if r0 == 0 else f"en el modelo: exit {r0}: {out.strip()[-120:]}"
        if msg is None:
            cpu = pdp11_isa.CPU(psw_mmio=True, odd_trap=True, eis=True)
            cpu.mem[:] = image(words)
            cpu.r[7], cpu.psw = cc.START, 0o340
            m, n = compare(cpu, os.path.join(d, f"trace_{k}.txt"), max_steps=5_000_000)
            if m is None and not cpu.halted:
                m = "el core no llega al HALT"
            if m is None and cpu.r[0] != 0:
                m = f"exit {cpu.r[0]} en el core"
            msg = f"en el core: {m}" if m else None
        if msg:
            bad += 1
            print(f"ERROR {name}: {msg}")
        else:
            print(f"ok    {name}: {out.strip().splitlines()[-1]} ({steps} instrucciones)")
    if bad:
        print(f"FAIL: {bad} de {len(progs)} programas en C")
        return False
    print(f"PASS: {len(progs)} programas en C en el modelo y en el core")
    return True

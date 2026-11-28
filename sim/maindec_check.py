"""Diagnósticos MAINDEC-11 Tests 1-13 en el core, en lockstep con el modelo.

Las cintas no están en el repositorio (copyright de DEC): se bajan con
"python tools/maindec.py descargar". Si faltan, la prueba avisa y pasa.

Cada test corre en tb_updp11_core.v (sin dispositivos) un número fijo de
ciclos (MAX_CYC del testbench) y se compara instrucción a instrucción con el
modelo. Los tests no acaban nunca (vuelven a empezar), así que se exige que el
core no haya parado (un fallo de un test es un HALT) y que haya completado al
menos MIN_LAPS vueltas.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "model"))
sys.path.insert(0, os.path.join(HERE, "..", "tools"))
import pdp11_isa  # noqa: E402
import maindec  # noqa: E402
from lockstep import compare, parse_trace  # noqa: E402

MIN_LAPS = 3


def available():
    return all(os.path.isfile(maindec.path(t)) for t, _ in maindec.TESTS)


def gen(d):
    os.makedirs(d, exist_ok=True)
    if not available():
        print("AVISO: faltan las cintas MAINDEC (python tools/maindec.py descargar)")
        return 0
    for k, (tid, _) in enumerate(maindec.TESTS):
        start, words = maindec.load(tid)
        with open(os.path.join(d, f"prog_{k}.hex"), "w") as f:
            for a in range(0, 65536, 2):
                f.write(f"{words.get(a, 0):04x}\n")
        with open(os.path.join(d, f"prog_{k}.init"), "w") as f:
            f.write(" ".join(["0000"] * 7 + ["00e0"]) + "\n")
    return len(maindec.TESTS)


def check(d):
    if not available():
        print("AVISO: faltan las cintas MAINDEC; no se comprueba nada")
        return True
    bad = 0
    for k, (tid, name) in enumerate(maindec.TESTS):
        start, words = maindec.load(tid)
        class Cpu(pdp11_isa.CPU):          # cuenta las vueltas mientras sigue al core
            laps = 0

            def step(self):
                if self.r[7] == start:
                    self.laps += 1
                super().step()

        cpu = Cpu()
        for a, w in words.items():
            cpu.mem[a] = w & 0xFF
            cpu.mem[a + 1] = w >> 8
        cpu.r[7] = start
        cpu.psw = 0o340
        tpath = os.path.join(d, f"trace_{k}.txt")
        events, status = parse_trace(tpath)
        msg, n = compare(cpu, tpath, max_steps=10_000_000, allow_running=True)
        laps = cpu.laps - 1                     # la primera pasada por el arranque no cuenta
        if msg is None and status.get("halted"):
            msg = "el core paró (HALT: el test encontró un fallo)"
        if msg is None and laps < MIN_LAPS:
            msg = f"solo {laps} vueltas"
        if msg:
            bad += 1
            print(f"ERROR {tid} ({name}): {msg}")
        else:
            print(f"ok    {tid} {name}: {laps} vueltas, {n} instrucciones comparadas")
    if bad:
        print(f"FAIL: {bad} de {len(maindec.TESTS)} tests")
        return False
    print(f"PASS: {len(maindec.TESTS)} tests MAINDEC-11")
    return True

"""Prueba de tools/cargar.py contra el monitor real ejecutándose en el modelo ISA.

El binario de sw/monitor/monitor.s corre en model/pdp11_isa.py con una consola
DL11 emulada; un puerto serie falso conecta esa consola con cargar.Monitor.
Se comprueba: cargar y verificar sw/ejemplos/hola.s y ejecutarlo; cargar un
programa de varios tramos y cientos de palabras; y que la verificación
detecta un error de transmisión.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..")
sys.path.insert(0, os.path.join(ROOT, "model"))
sys.path.insert(0, os.path.join(ROOT, "tools"))
import pdp11_isa  # noqa: E402
import cargar  # noqa: E402
from asm11 import assemble  # noqa: E402

RCSR, RBUF, XCSR, XBUF = 0o177560, 0o177562, 0o177564, 0o177566


class ConsoleCPU(pdp11_isa.CPU):
    """Modelo ISA con una DL11 por sondeo: transmisión siempre lista."""

    def __init__(self):
        super().__init__()
        self.inq = bytearray()
        self.out = bytearray()
        self.rdone = False
        self.rbuf = 0
        self.idle = 0           # lecturas de RCSR sin dato

    def rb(self, a):
        a &= 0xFFFF
        if a == RCSR:
            if not self.rdone and self.inq:
                self.rbuf = self.inq.pop(0)
                self.rdone = True
            if not self.rdone:
                self.idle += 1
            return 0o200 if self.rdone else 0
        if a == RBUF:
            self.rdone = False
            return self.rbuf
        if a == XCSR:
            return 0o200
        return super().rb(a)

    def wb(self, a, v):
        if (a & 0xFFFF) == XBUF:
            self.out.append(v & 0x7F)
            return
        super().wb(a, v)

    def rw(self, a):
        if (a & 0xFFFE) in (RCSR, RBUF, XCSR, XBUF):
            return self.rb(a)
        return super().rw(a)


class FakePort:
    """Puerto serie falso: escribir alimenta la consola; leer ejecuta el modelo."""

    def __init__(self, cpu, corrupt=None):
        self.cpu = cpu
        self.corrupt = corrupt          # función bytes -> bytes (errores de línea)

    def write(self, data):
        if self.corrupt:
            data = self.corrupt(data)
        self.cpu.inq.extend(data)

    def read(self, n):
        cpu = self.cpu
        cpu.idle = 0
        steps = 0
        while not cpu.out and not cpu.halted and steps < 200000:
            if cpu.idle > 3 and not cpu.inq:
                break                   # el monitor espera teclado
            cpu.step()
            steps += 1
        data = bytes(cpu.out[:n])
        del cpu.out[:n]
        return data


def boot():
    cpu = ConsoleCPU()
    mon_path = os.path.join(ROOT, "sw", "monitor", "monitor.s")
    mon, _ = assemble(open(mon_path, encoding="utf-8").read(), mon_path)
    for a, w in mon.items():
        cpu.mem[a] = w & 0xFF
        cpu.mem[a + 1] = w >> 8
    cpu.r[7] = 0o174000
    cpu.psw = 0o340
    return cpu


def check():
    ok = True

    # 1. hola.s: cargar, verificar, ejecutar
    cpu = boot()
    mon = cargar.Monitor(FakePort(cpu), timeout=5)
    mon.sync()
    words, entry = cargar.assemble(os.path.join(ROOT, "sw", "ejemplos", "hola.s"))
    cargar.load(mon, words, verify=True, log=lambda s: None)
    mon.go(entry)
    out = mon._until(cargar.PROMPT, 5).decode("latin-1")
    if "Hola desde el uPDP-11" not in out or entry != 0o1000:
        print(f"FAIL hola.s: entrada {entry:o}, salida {out!r}")
        ok = False
    else:
        print(f"ok   hola.s: {len(words)} palabras, entrada {entry:06o}, ejecutado")

    # 2. Varios tramos y cientos de palabras (líneas D múltiples, E por bloques)
    src = "        . = 2000\n" + "".join(f"        .word {(k * 0o1234 + 7) & 0o177777:o}\n"
                                        for k in range(300))
    src += "        . = 10000\n        .word 1, 2, 3\n        .end\n"
    words, _ = assemble(src)
    cpu = boot()
    mon = cargar.Monitor(FakePort(cpu), timeout=5)
    mon.sync()
    cargar.load(mon, words, verify=True, log=lambda s: None)
    mem_ok = all((cpu.mem[a] | (cpu.mem[a + 1] << 8)) == w for a, w in words.items())
    if not mem_ok:
        print("FAIL varios tramos: la memoria no coincide")
        ok = False
    else:
        print(f"ok   varios tramos: {len(words)} palabras depositadas y verificadas")

    # 3. Un error de transmisión (una cifra cambiada) lo detecta la verificación
    hits = {"n": 0}

    def corrupt(data):
        if data.startswith(b"D ") and hits["n"] == 0:
            hits["n"] += 1
            i = data.rfind(b"7")
            if i > 2:
                data = data[:i] + b"6" + data[i + 1:]
        return data

    words, _ = cargar.assemble(os.path.join(ROOT, "sw", "ejemplos", "hola.s"))
    cpu = boot()
    mon = cargar.Monitor(FakePort(cpu, corrupt), timeout=5)
    mon.sync()
    try:
        cargar.load(mon, words, verify=True, log=lambda s: None)
        print("FAIL error de transmisión: la verificación no lo ha visto")
        ok = False
    except cargar.LoadError as e:
        print(f"ok   error de transmisión detectado: {e}")

    print("PASS" if ok else "FAIL")
    return ok


if __name__ == "__main__":
    sys.exit(0 if check() else 1)

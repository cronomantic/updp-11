"""Diagnósticos MAINDEC-11 de DEC (Tests 1-13, cintas D0AA-D0MA de 1970).

Son software de DEC con copyright y no van en el repositorio: este script los
descarga de PCjs (https://www.pcjs.org/software/dec/pdp11/tapes/diag/) a
sw/diag/maindec/. Allí cada cinta es un JSON con los bytes de la cinta (formato
de cargador absoluto) empaquetados en palabras.

Cada test arranca en 200, hace sonar la campana (BEL por la consola) cada vez
que completa una vuelta y para en un HALT si encuentra un fallo.

  python tools/maindec.py descargar           baja las 13 cintas
  python tools/maindec.py modelo [IDs]        las ejecuta en el modelo ISA (unas vueltas)
  python tools/maindec.py placa [IDs] [-p COMn] [-n BELS]
                                              las carga y ejecuta en la placa
                                              por la interfaz de depuración
IDs: d0aa ... d0ma o 1 ... 13 (por defecto, todas).
"""
import argparse
import os
import re
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, ".."))
DIR = os.path.join(ROOT, "sw", "diag", "maindec")
URL = "https://www.pcjs.org/software/dec/pdp11/tapes/diag/{id}/MAINDEC-11-{ID}-PB.json"

TESTS = [("d0aa", "Test 1: saltos"), ("d0ba", "Test 2: saltos condicionales"),
         ("d0ca", "Test 3: unarias"), ("d0da", "Test 4: unarias y binarias"),
         ("d0ea", "Test 5: rotaciones y desplazamientos"), ("d0fa", "Test 6: comparaciones"),
         ("d0ga", "Test 7: comparaciones (no)"), ("d0ha", "Test 8: MOV"),
         ("d0ia", "Test 9: BIS, BIC y BIT"), ("d0ja", "Test 10: ADD"),
         ("d0ka", "Test 11: SUB"), ("d0la", "Test 12: JMP"),
         ("d0ma", "Test 13: JSR, RTS, RTI")]

XCSR, XBUF = 0o177564, 0o177566
BEL = 0o007             # los tests la escriben como 207 (bit 7 a 1): se mira sin él


def bells_in(data):
    return sum(1 for b in data if b & 0x7F == BEL)


def path(tid):
    return os.path.join(DIR, f"MAINDEC-11-{tid.upper()}-PB.json")


def download():
    import urllib.request
    os.makedirs(DIR, exist_ok=True)
    for tid, name in TESTS:
        p = path(tid)
        if os.path.isfile(p):
            continue
        url = URL.format(id=tid, ID=tid.upper())
        with urllib.request.urlopen(url, timeout=30) as r:
            data = r.read()
        open(p, "wb").write(data)
        print(f"{tid}: {len(data)} bytes ({name})")


def load(tid):
    """(dirección de arranque, {dirección: palabra}) a partir de la cinta.

    En el JSON de PCjs, "words" son los bytes de la cinta empaquetados de dos en
    dos (el primero en el byte bajo). La cinta está en formato de cargador
    absoluto: guía de ceros y bloques 001 000, longitud (2 bytes, incluye estos
    6 de cabecera), dirección (2), datos, suma (1 byte: todo el bloque suma 0).
    Un bloque sin datos da la dirección de arranque.
    """
    s = open(path(tid), encoding="utf-8").read()
    body = s.split('"words"', 1)[1]
    tape = bytearray()
    for w in re.findall(r"0x[0-9A-Fa-f]+", body):
        v = int(w, 16)
        tape += bytes([v & 0xFF, v >> 8])
    mem = {}
    start = None
    i = 0
    while i < len(tape):
        if tape[i] != 1:
            i += 1
            continue
        if tape[i + 1] != 0:
            raise ValueError(f"{tid}: bloque mal formado en el byte {i}")
        n = tape[i + 2] | (tape[i + 3] << 8)
        addr = tape[i + 4] | (tape[i + 5] << 8)
        blk = tape[i:i + n + 1]
        if sum(blk) & 0xFF:
            raise ValueError(f"{tid}: suma del bloque en {addr:06o} mal")
        data = tape[i + 6:i + n]
        if not data:
            start = addr
            break
        for k, b in enumerate(data):
            mem[addr + k] = b
        i += n + 1
    if start is None or start & 1:
        start = int(re.search(r'"exec"\s*:\s*(0x[0-9A-Fa-f]+|\d+)', s).group(1), 0)
    words = {}
    for a, b in mem.items():
        w = a & 0xFFFE
        words[w] = words.get(w, 0) | (b << (8 if a & 1 else 0))
    return start, words


def select(args):
    if not args:
        return [t for t, _ in TESTS]
    out = []
    for a in args:
        a = a.lower()
        if a.isdigit():
            out.append(TESTS[int(a) - 1][0])
        elif any(a == t for t, _ in TESTS):
            out.append(a)
        else:
            raise SystemExit(f"test desconocido: {a}")
    return out


# ---------------------------------------------------------------- modelo
def run_model(tid, passes=3, max_steps=5_000_000):
    """Ejecuta en el modelo. Una campana cuesta decenas de miles de vueltas (en
    Python, demasiado): aquí cada vuelta se cuenta al volver a la dirección de
    arranque sin haber parado. Un fallo acaba en HALT."""
    sys.path.insert(0, os.path.join(ROOT, "model"))
    import pdp11_isa

    class Cpu(pdp11_isa.CPU):
        def __init__(self):
            super().__init__()
            self.out = bytearray()

        def rb(self, a):
            if (a & 0xFFFF) == XCSR:
                return 0o200                    # transmisión siempre lista
            return super().rb(a)

        def rw(self, a):
            if (a & 0xFFFE) == XCSR:
                return 0o200
            return super().rw(a)

        def wb(self, a, v):
            if (a & 0xFFFF) == XBUF:
                self.out.append(v & 0x7F)
                return
            super().wb(a, v)

        def ww(self, a, v):
            if (a & 0xFFFE) == XBUF:
                self.out.append(v & 0x7F)
                return
            super().ww(a, v)

    start, words = load(tid)
    cpu = Cpu()
    for a, w in words.items():
        cpu.mem[a] = w & 0xFF
        cpu.mem[a + 1] = w >> 8
    cpu.r[7] = start
    cpu.psw = 0o340
    steps = laps = 0
    while not cpu.halted and laps < passes and steps < max_steps:
        cpu.step()
        steps += 1
        if cpu.r[7] == start:
            laps += 1
    return laps, cpu.halted, cpu.r[7], steps


# ---------------------------------------------------------------- placa
def run_board(dbg, tid, bells=2, timeout=600.0, log=None):
    """Carga y ejecuta en la placa; cuenta las campanas por la consola.

    Devuelve (campanas, parada, PC, segundos). Cada 5 s sin campanas mira si la
    CPU se ha parado (un fallo del test es un HALT)."""
    start, words = load(tid)
    t_load = time.time()
    dbg.halt()
    # Periféricos sin interrupciones (un programa anterior pudo dejarlas)
    for a in (0o177546, 0o177560, 0o177564):
        dbg.wmem(a, 0)
    # Los 4K del test, con ceros donde la cinta no escribe (menos el cargador)
    dbg.wmem_block((a, words.get(a, 0)) for a in range(0, 0o17500, 2))
    dbg.wreg(8, 0o340)
    dbg.wreg(6, 0o17500)
    dbg.wreg(7, start)
    if log:
        log(f"cargado en {time.time() - t_load:.1f} s")
    dbg.run()
    dbg.exit()                                  # la consola vuelve: llegan las campanas
    ser = dbg.ser
    n, t0, check = 0, time.time(), time.time() + 5
    while n < bells and time.time() - t0 < timeout:
        k = bells_in(ser.read(64))
        if k and log:
            log(f"campana {n + k} a los {time.time() - t0:.1f} s")
        n += k
        if time.time() > check:
            check = time.time() + 5
            dbg.enter()
            st = dbg.status()
            if st.halted:
                return n, True, st.value, time.time() - t0
            dbg.exit()
    dbg.enter()
    st = dbg.status()
    halted, pc = st.halted, st.value
    if not halted:
        dbg.halt()
    return n, halted, pc, time.time() - t0


def main():
    ap = argparse.ArgumentParser(description="Diagnósticos MAINDEC-11 Tests 1-13")
    ap.add_argument("orden", choices=["descargar", "modelo", "placa"])
    ap.add_argument("tests", nargs="*")
    ap.add_argument("-p", "--port")
    ap.add_argument("-n", "--bells", type=int, default=2, help="placa: campanas que esperar")
    ap.add_argument("--passes", type=int, default=3, help="modelo: vueltas que esperar")
    o = ap.parse_args()
    if o.orden == "descargar":
        download()
        return
    missing = [t for t, _ in TESTS if not os.path.isfile(path(t))]
    if missing:
        raise SystemExit("faltan cintas: python tools/maindec.py descargar")
    names = dict(TESTS)
    bad = 0
    if o.orden == "modelo":
        for tid in select(o.tests):
            t = time.time()
            n, halted, pc, steps = run_model(tid, o.passes)
            ok = n >= o.passes and not halted
            bad += not ok
            print(f"{tid} {names[tid]:38} {'bien' if ok else 'FALLA'}: {n} vueltas, "
                  f"{steps} instrucciones{f', HALT en {pc:06o}' if halted else ''} "
                  f"({time.time() - t:.1f} s)")
    else:
        sys.path.insert(0, HERE)
        import updp11dbg
        port = o.port
        if not port:
            import cargar
            port = cargar.find_port()
        with updp11dbg.Debugger(port) as d:
            for tid in select(o.tests):
                print(f"{tid} {names[tid]}:", flush=True)
                n, halted, pc, secs = run_board(d, tid, o.bells,
                                                log=lambda m: print("    " + m, flush=True))
                ok = n >= o.bells and not halted
                bad += not ok
                print(f"{tid} {names[tid]:38} {'bien' if ok else 'FALLA'}: {n} campanas en "
                      f"{secs:.1f} s{f', HALT en {pc:06o}' if halted else ''}")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
